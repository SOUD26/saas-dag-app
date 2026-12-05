-- Monitoreo en la primera ola del pánico y alarma de "sin monitoreo".

-- Quién de monitoreo debe recibir el pánico: los de turno; si no hay nadie de turno, todos los operadores activos (nunca silencio).
create or replace function public.panic_monitor_ids(p_company uuid)
returns table (user_id uuid, on_duty boolean)
language sql stable security definer set search_path = ''
as $$
  with duty as (select d as id from private.monitor_on_duty(p_company) d)
  select p.id, true from public.profiles p
   where p.id in (select id from duty) and p.active
  union all
  select p.id, false from public.profiles p
   where p.company_id = p_company and p.role = 'monitoreo' and p.active
     and not exists (select 1 from duty)
$$;
revoke all on function public.panic_monitor_ids(uuid) from public, anon, authenticated;
grant execute on function public.panic_monitor_ids(uuid) to service_role;

-- El teléfono del guarda también manda el SMS de respaldo a monitoreo (ola 1)
do $do$
declare
  d text := pg_get_functiondef('public.guard_context()'::regprocedure);
  n text;
begin
  n := regexp_replace(d, 'union all(\s+)select ad\.full_name',
    $r$union all select mo.full_name, mo.phone, 1
                                 from public.profiles mo
                                where mo.company_id = s.company_id and mo.active and mo.role = 'monitoreo'
                                  and mo.phone is not null
                                  and (mo.id in (select private.monitor_on_duty(s.company_id))
                                       or not exists (select 1 from private.monitor_on_duty(s.company_id)))
                               union all\1select ad.full_name$r$);
  if n = d then raise exception 'no se pudo ampliar guard_context'; end if;
  execute n;
end $do$;

-- ---------------------------------------------------------------------------
-- Huecos de monitoreo: empresa con monitoreo exigido y nadie de turno
create table public.monitor_gaps (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references public.companies(id),
  started_at timestamptz not null default now(),
  warned_at timestamptz,
  alerted_at timestamptz,
  ended_at timestamptz
);
create unique index monitor_gaps_open on public.monitor_gaps (company_id) where ended_at is null;
alter table public.monitor_gaps enable row level security;
create policy monitor_gaps_select on public.monitor_gaps for select to authenticated
  using (private.is_admin_of(company_id) or company_id = (select private.monitor_company()));
revoke all on public.monitor_gaps from anon;
revoke insert, update, delete, truncate, references, trigger on public.monitor_gaps from authenticated;

-- Cada 30 s: abre, avisa (2 min) y alarma al administrador (5 min); cierra cuando alguien toma el turno.
create or replace function private.monitor_gap_tick() returns int
language plpgsql security definer set search_path = ''
as $$
declare
  c record;
  g public.monitor_gaps%rowtype;
  u uuid;
  n int := 0;
begin
  for c in select id, name from public.companies where active and monitoring_required loop
    begin
      select * into g from public.monitor_gaps where company_id = c.id and ended_at is null;
      if exists (select 1 from private.monitor_on_duty(c.id)) then
        if found then
          update public.monitor_gaps set ended_at = now() where id = g.id;
          insert into public.monitor_events (company_id, kind, detail)
          values (c.id, 'gap_closed', round(extract(epoch from now() - g.started_at) / 60)::text || ' min');
        end if;
      else
        if not found then
          insert into public.monitor_gaps (company_id) values (c.id);
          insert into public.monitor_events (company_id, kind) values (c.id, 'gap_open');
          n := n + 1;
        else
          if g.warned_at is null and g.started_at < now() - interval '2 minutes' then
            update public.monitor_gaps set warned_at = now() where id = g.id;
            for u in select id from public.profiles
                      where company_id = c.id and role = 'monitoreo' and active loop
              perform private.push_enqueue(u, c.id, 'monitor_gap', '¿Sigue ahí, monitoreo?',
                'No hay nadie de turno en monitoreo. Inicie turno o confirme su presencia.',
                'gap_warn:' || g.id::text || ':' || u::text, jsonb_build_object('gap_id', g.id), interval '30 minutes');
            end loop;
          end if;
          if g.alerted_at is null and g.started_at < now() - interval '5 minutes' then
            update public.monitor_gaps set alerted_at = now() where id = g.id;
            -- Alerta roja sin sitio: llega a los administradores por el mismo aviso de alertas
            insert into public.alerts (company_id, source, source_id, severity, title, detail)
            values (c.id, 'other', g.id, 'red', 'Sin monitoreo',
                    'Nadie está de turno en monitoreo desde hace más de 5 minutos. Los pánicos van a supervisores y administración.');
          end if;
        end if;
      end if;
    exception when others then
      raise warning 'monitor_gap_tick %: %', c.id, sqlerrm;
    end;
  end loop;
  return n;
end $$;
revoke all on function private.monitor_gap_tick() from public, anon, authenticated;

select cron.schedule('monitor-gap', '30 seconds', 'select private.monitor_gap_tick()');
