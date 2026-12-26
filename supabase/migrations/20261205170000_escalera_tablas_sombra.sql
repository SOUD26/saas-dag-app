-- Escalera única de alertas, entrega 2 (EN SOMBRA): las reglas se escriben UNA vez en tablas y un reloj único
-- calcula qué haría la alarma. Todavía NO suena nada, NO cambia ninguna alerta y NO hay ningún cambio en pantalla.
-- Contrato: reglas-de-negocio-alertas.md (Isaac, 2026-12-05).
--   * La ALERTA la ven todos los roles con permiso desde que nace (alert_rules.seen_by). No escala.
--   * La ALARMA es lo único que escala: supervisor -> monitoreo -> administración (alert_alarm_steps).
--     Si falta un nivel (el sitio no tiene supervisor, la empresa no tiene monitoreo) se salta al siguiente.
--   * Los tiempos son los del tipo; un sitio puede tener los suyos (site_alert_timing).
-- Por ahora solo hay reglas para los dos tipos ya confirmados por Isaac (puesto sin guarda y pánico).
-- Los demás tipos se agregan, uno por entrega, cuando se migren (E6).

create table if not exists public.alert_rules (
  kind text primary key check (kind ~ '^[a-z_]+$'),
  label text not null,
  seen_by text[] not null check (seen_by <@ array['supervisor', 'monitoreo', 'admin']::text[] and cardinality(seen_by) > 0),
  born_after_min int not null default 0 check (born_after_min >= 0),  -- minutos de la condición antes de que nazca la alerta
  alarm boolean not null default true
);

create table if not exists public.alert_alarm_steps (
  kind text not null references public.alert_rules(kind) on delete cascade,
  step int not null check (step >= 1),
  audience text not null check (audience in ('supervisor', 'monitoreo', 'admin')),
  minutes int check (minutes > 0),  -- cuánto suena en este nivel antes de pasar al siguiente; vacío = hasta que alguien resuelva
  primary key (kind, step)
);

create table if not exists public.site_alert_timing (
  site_id uuid not null references public.sites(id) on delete cascade,
  kind text not null,
  step int not null,
  minutes int not null check (minutes > 0),
  primary key (site_id, kind, step),
  foreign key (kind, step) references public.alert_alarm_steps(kind, step) on delete cascade
);

-- Lo que el reloj único habría hecho (solo-agregar). En sombra no suena nada: solo se compara con lo que hacen los relojes viejos.
create table if not exists public.alert_ladder_shadow (
  id bigint generated always as identity primary key,
  alert_id uuid not null references public.alerts(id),
  kind text not null,
  step int not null,
  audience text not null,
  step_started_at timestamptz not null,
  due_at timestamptz,
  computed_at timestamptz not null default now(),
  unique (alert_id, step)
);

alter table public.alert_rules enable row level security;
alter table public.alert_alarm_steps enable row level security;
alter table public.site_alert_timing enable row level security;
alter table public.alert_ladder_shadow enable row level security;
revoke all on public.alert_rules, public.alert_alarm_steps, public.site_alert_timing, public.alert_ladder_shadow from anon, authenticated;

insert into public.alert_rules (kind, label, seen_by, born_after_min, alarm) values
  ('puesto_sin_guarda', 'Puesto sin guarda', array['supervisor', 'monitoreo', 'admin'], 10, true),
  ('panic', 'Pánico', array['supervisor', 'monitoreo', 'admin'], 0, true)
on conflict (kind) do nothing;

insert into public.alert_alarm_steps (kind, step, audience, minutes) values
  ('puesto_sin_guarda', 1, 'supervisor', 15),
  ('puesto_sin_guarda', 2, 'monitoreo', 10),
  ('puesto_sin_guarda', 3, 'admin', null),
  ('panic', 1, 'supervisor', 2),
  ('panic', 2, 'monitoreo', 2),
  ('panic', 3, 'admin', null)
on conflict (kind, step) do nothing;

-- Qué regla le toca a una alerta. Único lugar donde se decide (hoy por origen y título; en la entrega 3 la alerta
-- guardará su tipo y esto se reemplaza por esa columna).
create or replace function private.alert_kind(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.source = 'panic' then 'panic'
    when a.source = 'relief' and a.title = 'Puesto sin guarda' then 'puesto_sin_guarda'
  end
$$;

-- Dónde estaría la alarma de esa alerta ahora: nivel, a quién suena, desde cuándo y hasta cuándo.
-- Salta los niveles que no existen (sitio sin supervisor, empresa sin monitoreo). Una alerta ya resuelta no tiene alarma.
-- Todavía no considera "Cubro yo con hora" ni la llegada con GPS (eso llega al migrar el tipo, entrega 3).
create or replace function private.alert_alarm_plan(p_alert uuid)
returns table (step int, audience text, step_started_at timestamptz, due_at timestamptz)
language plpgsql stable security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_kind text;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null then return; end if;
  v_kind := private.alert_kind(a);
  if v_kind is null
     or not coalesce((select r.alarm from public.alert_rules r where r.kind = v_kind), false)
     or private.alert_state(a) in ('resuelta', 'caso_cerrado') then
    return;
  end if;

  return query
  with avail as (
    select s.step, s.audience,
           coalesce(t.minutes, s.minutes) as minutes
      from public.alert_alarm_steps s
      left join public.site_alert_timing t on t.site_id = a.site_id and t.kind = s.kind and t.step = s.step
     where s.kind = v_kind
       and (s.audience <> 'supervisor' or exists (select 1 from public.supervisor_sites ss where ss.site_id = a.site_id))
       and (s.audience <> 'monitoreo' or exists (select 1 from public.profiles p
                                                  where p.company_id = a.company_id and p.role::text = 'monitoreo' and p.active))
  ), timed as (
    select v.step, v.audience, v.minutes,
           a.created_at + coalesce(sum(v.minutes) over (order by v.step rows between unbounded preceding and 1 preceding), 0)
                          * interval '1 minute' as started
      from avail v
  )
  select t.step, t.audience, t.started,
         case when t.minutes is null then null else t.started + t.minutes * interval '1 minute' end
    from timed t
   where t.minutes is null or now() < t.started + t.minutes * interval '1 minute'
   order by t.step
   limit 1;
end $$;
revoke all on function private.alert_alarm_plan(uuid) from public, anon, authenticated;
revoke all on function private.alert_kind(public.alerts) from public, anon, authenticated;

-- El reloj único (sombra): cada minuto anota el nivel al que habría pasado la alarma. Solo escribe cuando cambia el nivel.
create or replace function private.alert_ladder_tick()
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a record;
  p record;
begin
  for a in
    select al.id from public.alerts al
     where al.source in ('panic', 'relief') and al.resolved_at is null and al.reviewed_at is null
       and al.created_at > now() - interval '7 days'
  loop
    select * into p from private.alert_alarm_plan(a.id);
    if p.step is null then continue; end if;
    insert into public.alert_ladder_shadow (alert_id, kind, step, audience, step_started_at, due_at)
    select a.id, private.alert_kind(al), p.step, p.audience, p.step_started_at, p.due_at
      from public.alerts al where al.id = a.id
    on conflict (alert_id, step) do nothing;
  end loop;
end $$;
revoke all on function private.alert_ladder_tick() from public, anon, authenticated;

do $mig$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron')
     and not exists (select 1 from cron.job where jobname = 'alert-ladder-shadow') then
    perform cron.schedule('alert-ladder-shadow', '* * * * *', 'select private.alert_ladder_tick()');
  end if;
end $mig$;
