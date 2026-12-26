-- Núcleo nuevo de alertas, pasos 0 y 1 (contrato único v2, aprobado y congelado por Isaac el 2026-12-17).
-- NADA de esto cambia lo que se ve en pantalla ni lo que suena: todo queda EN SOMBRA.
--   Paso 0: la escalera en sombra del pánico pasa a los tiempos REALES (supervisor y monitoreo al instante, admin a 2 min).
--   Paso 1: catálogo de tipos de alerta con los valores de HOY, interruptor por empresa "motor nuevo de alertas"
--           (apagado para todas) y la función única de estado y conteo (alert_status / alert_counts), que nadie lee aún.
-- No toca: pánico (motor, tiempos, pantallas, botón nativo), inicio de sesión, rondas, teléfonos, APK, relojes viejos.
-- Las alertas viejas NO se cierran aquí: el 2026-12-17 no había ninguna abierta de más de 48 h (ver informe del PR).

-- ───────────────────────── Paso 0: sombra del pánico ─────────────────────────
-- Un paso puede sonar JUNTO con el anterior (mismo grupo): así se describe "supervisor y monitoreo a la vez".
alter table public.alert_alarm_steps
  add column if not exists parallel boolean not null default false;
comment on column public.alert_alarm_steps.parallel is
  'Suena al mismo tiempo que el paso anterior (mismo grupo). El grupo dura lo que su paso más largo.';

-- Pánico real (send-panic-push + panic_admin_tick): supervisor y monitoreo al instante; admin a los 2 min si nadie atendió.
-- Si falta supervisor o monitoreo, el otro sigue y el admin igual entra a los 2 min; si faltan los dos, admin al instante.
update public.alert_alarm_steps set minutes = 2, parallel = false where kind = 'panic' and step = 1;  -- supervisor
update public.alert_alarm_steps set minutes = 2, parallel = true  where kind = 'panic' and step = 2;  -- monitoreo, a la vez
update public.alert_alarm_steps set minutes = null, parallel = false where kind = 'panic' and step = 3; -- admin

-- Dónde está la alarma ahora: TODOS los pasos del grupo que está sonando (uno o varios a la vez).
-- Salta los niveles que no existen (sitio sin supervisor, empresa sin monitoreo). Resuelta o cerrada: sin alarma.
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
    select s.step, s.audience, s.parallel,
           coalesce(t.minutes, s.minutes) as minutes
      from public.alert_alarm_steps s
      left join public.site_alert_timing t on t.site_id = a.site_id and t.kind = s.kind and t.step = s.step
     where s.kind = v_kind
       and (s.audience <> 'supervisor' or exists (select 1 from public.supervisor_sites ss where ss.site_id = a.site_id))
       and (s.audience <> 'monitoreo' or exists (select 1 from public.profiles p
                                                  where p.company_id = a.company_id and p.role::text = 'monitoreo' and p.active))
  ), grouped as (
    select v.*, sum(case when v.parallel then 0 else 1 end) over (order by v.step) as grp
      from avail v
  ), groups as (
    select g.grp,
           case when bool_or(g.minutes is null) then null else max(g.minutes) end as minutes
      from grouped g group by g.grp
  ), timed as (
    select gr.grp, gr.minutes,
           a.created_at + coalesce(sum(gr.minutes) over (order by gr.grp rows between unbounded preceding and 1 preceding), 0)
                          * interval '1 minute' as started
      from groups gr
  ), cur as (
    select t.* from timed t
     where t.minutes is null or now() < t.started + t.minutes * interval '1 minute'
     order by t.grp limit 1
  )
  select g.step, g.audience, c.started,
         case when c.minutes is null then null else c.started + c.minutes * interval '1 minute' end
    from cur c join grouped g on g.grp = c.grp
   order by g.step;
end $$;
revoke all on function private.alert_alarm_plan(uuid) from public, anon, authenticated;

-- Reloj de la sombra: anota TODOS los pasos que están sonando (antes solo el primero). Sigue sin sonar nada.
create or replace function private.alert_ladder_tick()
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  a record;
begin
  for a in
    select al.id from public.alerts al
     where al.source in ('panic', 'relief') and al.resolved_at is null and al.reviewed_at is null
       and al.created_at > now() - interval '7 days'
  loop
    insert into public.alert_ladder_shadow (alert_id, kind, step, audience, step_started_at, due_at)
    select a.id, private.alert_kind(al), p.step, p.audience, p.step_started_at, p.due_at
      from public.alerts al, private.alert_alarm_plan(a.id) p
     where al.id = a.id
    on conflict (alert_id, step) do nothing;
  end loop;
end $$;
revoke all on function private.alert_ladder_tick() from public, anon, authenticated;

-- ───────────────────────── Paso 1: catálogo de tipos (valores de HOY) ─────────────────────────
-- Nivel "fábrica" del contrato (§2). Empresa y sitio vienen en el paso 2, con su panel y su bitácora.
alter table public.alert_rules
  add column if not exists enabled boolean not null default true,      -- activa
  add column if not exists level text,                                 -- nivel con que nace hoy
  add column if not exists can_disable boolean not null default true,  -- falso = protege al guarda, nunca se apaga
  add column if not exists timer_label text,                           -- qué mide el tiempo principal del tipo
  add column if not exists today_min numeric,                          -- ese tiempo HOY (minutos)
  add column if not exists floor_min numeric,                          -- piso de fábrica del contrato (el admin no baja de aquí)
  add column if not exists super_floor_min numeric,                    -- hasta dónde lo baja el súper admin (pruebas)
  add column if not exists max_min numeric,                            -- máximo; no lo cambia nadie
  add column if not exists sort int not null default 100;

do $$ begin
  alter table public.alert_rules add constraint alert_rules_level_check check (level in ('red', 'orange', 'yellow'));
exception when duplicate_object then null; end $$;
do $$ begin
  -- Las 4 que protegen la vida del guarda no se pueden apagar (contrato §2).
  alter table public.alert_rules add constraint alert_rules_protected_on
    check (can_disable or enabled);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.alert_rules add constraint alert_rules_floor_order
    check (super_floor_min is null or floor_min is null or super_floor_min <= floor_min);
exception when duplicate_object then null; end $$;
do $$ begin
  alter table public.alert_rules add constraint alert_rules_floor_max
    check (floor_min is null or max_min is null or floor_min <= max_min);
exception when duplicate_object then null; end $$;

-- Pánico y puesto sin guarda ya existían (sombra): se completan.
update public.alert_rules set level = 'red', can_disable = false, sort = 1,
       timer_label = 'Llega al admin si nadie atiende', today_min = 2, floor_min = 0, super_floor_min = 0, max_min = 5
 where kind = 'panic';
update public.alert_rules set level = 'red', can_disable = false, sort = 2,
       timer_label = 'Puesto solo antes de la alerta roja', today_min = 10, floor_min = 5, super_floor_min = 1, max_min = 30
 where kind = 'puesto_sin_guarda';

-- Tipos que hoy nacen en la base (fuente + título). seen_by = los 3 roles: hoy ninguno filtra por tipo.
-- today_min sale del código de hoy (presence_limits, start_tick, case_escalate_tick, photo_tick); null = no tiene tiempo propio.
insert into public.alert_rules
  (kind, label, seen_by, born_after_min, alarm, enabled, level, can_disable, timer_label, today_min, floor_min, super_floor_min, max_min, sort)
values
  ('sin_senales',             'Sin señales del guarda',            array['supervisor','monitoreo','admin'], 6,  true,  true, 'orange', false, 'Sin latido antes de la alerta naranja', 6, 4, 2, 30, 3),
  ('puesto_sigue_sin_guarda', 'El puesto sigue sin guarda (30 min)', array['supervisor','monitoreo','admin'], 30, true,  true, 'red',    false, 'Minutos sin que nadie reciba el puesto', 30, 5, 1, 60, 4),
  ('no_inicio_turno',         'El guarda no ha iniciado su turno', array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  'Gracia del turno (por turno, 10 de fábrica)', 10, 5, 1, 60, 5),
  ('fuera_del_puesto',        'Guarda fuera del puesto',           array['supervisor','monitoreo','admin'], 10, true,  true, 'orange', true,  'Fuera del perímetro antes de la naranja', 10, 2, 1, 30, 6),
  ('sin_ubicacion',           'Guarda sin ubicación',              array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  'Sin GPS antes de la naranja', 0.5, null, null, 30, 7),
  ('relevo_sin_entrega',      'Relevo sin entrega',                array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 8),
  ('relevo_no_llego',         'El relevo no llegó',                array['supervisor','monitoreo','admin'], 60, true,  true, 'red',    true,  'Minutos sin decisión sobre el relevo', 60, null, null, null, 9),
  ('foto_pedida',             'Foto pedida',                       array['supervisor','monitoreo','admin'], 0,  false, true, 'yellow', true,  'Plazo para tomar la foto', null, 10, 1, 60, 10),
  ('foto_no_tomada',          'El guarda no pudo tomar la foto',   array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 11),
  ('verificacion_inicio',     'Inicio de turno con observación',   array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 12),
  ('registro_no_aceptado',    'Registro no aceptado',              array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 13),
  ('incidente',               'Incidente reportado',               array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 14),
  ('supervisor_sin_actividad','Supervisor sin actividad',          array['supervisor','monitoreo','admin'], 30, true,  true, 'orange', true,  'Minutos sin actividad del supervisor', 30, null, null, null, 15),
  ('sin_monitoreo',           'Sin monitoreo',                     array['supervisor','monitoreo','admin'], 0,  true,  true, 'red',    true,  null, null, null, null, null, 16),
  ('sitio_sin_emergencia',    'Sitio sin números de emergencia',   array['supervisor','monitoreo','admin'], 0,  true,  true, 'red',    true,  null, null, null, null, null, 17),
  ('ubicacion_imprecisa',     'Ubicación imprecisa',               array['supervisor','monitoreo','admin'], 0,  false, true, 'yellow', true,  null, null, null, null, null, 18),
  ('telefono_no_molestar',    'Teléfono sin permiso «No molestar»',array['supervisor','monitoreo','admin'], 0,  false, true, 'yellow', true,  null, null, null, null, null, 19),
  ('permiso_obra',            'Permiso de obra por aprobar',       array['supervisor','monitoreo','admin'], 0,  false, true, 'yellow', true,  null, null, null, null, null, 20),
  ('otro',                    'Otra alerta',                       array['supervisor','monitoreo','admin'], 0,  true,  true, 'orange', true,  null, null, null, null, null, 99)
on conflict (kind) do nothing;

-- Escalera de HOY para lo que no es pánico (case_escalate_tick): supervisor y monitoreo la ven al nacer; pasa al admin
-- a los 15 min (naranja, alert_escalation_minutes de fábrica) o a los 8 min (roja: la mitad, mínimo 5).
-- Puesto sin guarda conserva su escalera en sombra ya acordada (15 / 10 / admin).
insert into public.alert_alarm_steps (kind, step, audience, minutes, parallel)
select r.kind, s.step, s.audience,
       case when s.step = 3 then null when r.level = 'red' then 8 else 15 end,
       s.step = 2
  from public.alert_rules r
 cross join (values (1, 'supervisor'), (2, 'monitoreo'), (3, 'admin')) s(step, audience)
 where r.alarm and r.kind not in ('panic', 'puesto_sin_guarda')
on conflict (kind, step) do nothing;

-- Qué tipo es cada alerta. ÚNICO lugar donde se decide (por fuente y título, como hoy). Nunca devuelve vacío.
create or replace function private.alert_kind(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.source = 'panic' then 'panic'
    when a.source = 'relief' and a.title = 'Puesto sin guarda' then 'puesto_sin_guarda'
    when a.source = 'relief' then 'relevo_no_llego'
    when a.source = 'late_start' and a.title like 'El puesto sigue sin guarda%' then 'puesto_sigue_sin_guarda'
    when a.source = 'late_start' then 'no_inicio_turno'
    when a.source = 'presence' and a.title = 'Sin señales del guarda' then 'sin_senales'
    when a.source = 'presence' and a.title = 'Guarda fuera del puesto' then 'fuera_del_puesto'
    when a.source = 'presence' then 'sin_ubicacion'
    when a.source = 'handover' then 'relevo_sin_entrega'
    when a.source = 'photo' and a.title like 'Foto pedida%' then 'foto_pedida'
    when a.source = 'photo' then 'foto_no_tomada'
    when a.source = 'verification' then 'verificacion_inicio'
    when a.source = 'works' then 'permiso_obra'
    when a.title like 'Registro no aceptado%' then 'registro_no_aceptado'
    when a.title like 'Incidente reportado%' or a.title like 'Parte del incidente%' then 'incidente'
    when a.title like 'Supervisor sin actividad%' then 'supervisor_sin_actividad'
    when a.title = 'Sin monitoreo' then 'sin_monitoreo'
    when a.title = 'Sitio sin números de emergencia' then 'sitio_sin_emergencia'
    when a.title = 'Ubicación imprecisa' then 'ubicacion_imprecisa'
    when a.title like 'Teléfono sin permiso%' then 'telefono_no_molestar'
    else 'otro'
  end
$$;
revoke all on function private.alert_kind(public.alerts) from public, anon, authenticated;

-- ───────────────────────── Interruptor por empresa ─────────────────────────
-- "Motor nuevo de alertas": APAGADO para todas. Apagado = todo como hoy. Solo el súper admin lo cambia
-- (no hay política de escritura: ni el admin de la empresa puede tocarlo desde la app).
create table if not exists public.company_alert_engine (
  company_id uuid primary key references public.companies(id) on delete cascade,
  new_engine boolean not null default false,
  changed_by uuid,
  changed_at timestamptz not null default now(),
  note text
);
alter table public.company_alert_engine enable row level security;
revoke all on public.company_alert_engine from anon, authenticated;
grant select on public.company_alert_engine to authenticated;
drop policy if exists company_alert_engine_select on public.company_alert_engine;
create policy company_alert_engine_select on public.company_alert_engine for select to authenticated
  using ((select private.user_role()) = 'super_admin' or private.is_admin_of(company_id));

create or replace function private.new_alert_engine(p_company uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select coalesce((select e.new_engine from public.company_alert_engine e where e.company_id = p_company), false) $$;
revoke all on function private.new_alert_engine(uuid) from public, anon, authenticated;

-- El catálogo sigue cerrado a la app (como desde el 2026-12-05): el panel del paso 2 lo abrirá con su función.

-- ───────────────────────── Paso 1: estado único (EN SOMBRA) ─────────────────────────
-- Nivel con que nació la alerta (las respuestas de hoy la repintan amarilla y guardan el original en attend_orig_sev).
create or replace function private.alert_level(a public.alerts)
returns text language sql immutable set search_path = ''
as $$ select coalesce(a.attend_orig_sev, a.severity) $$;
revoke all on function private.alert_level(public.alerts) from public, anon, authenticated;

-- Estado de una alerta según el contrato v2 §3. Lee las columnas de hoy sin borrar ninguna:
--   attend_state / cover_state / response_kind / case_state / resolved_at / reviewed_at / review_pending.
-- REGLA DE ORO: caso cerrado = 'cerrada', diga lo que diga cualquier otra columna.
-- "Entendido" del APK (response_kind ack) = Recibido: NO cambia el estado (la alerta sigue por atender).
-- OJO: hoy "Entendido", "Lo llamo" y "Necesito ayuda" ponen attend_state = 'tomada' y pintan la alerta amarilla
-- (severity = yellow, el nivel original queda en attend_orig_sev). Para el contrato eso es "Recibido": NO es tomada.
-- Solo "Voy en camino" (on_way) o cubrir en camino cuentan como compromiso.
-- Valores: cerrada · por_decidir · resuelta · en_sitio · tomada_vencida · tomada · cuando_se_pueda · nueva
create or replace function private.alert_status(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open' then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'tarde' or a.attend_state = 'tarde' then 'tomada_vencida'
    when a.cover_state = 'en_camino' or a.attend_state = 'en_camino'
         or (a.attend_state = 'tomada' and a.response_kind = 'on_way') then 'tomada'
    when private.alert_level(a) = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$$;
revoke all on function private.alert_status(public.alerts) from public, anon, authenticated;

-- Dueño: 'admin' si se la pasaron (escalada); si no, la cadena (supervisor / monitoreo). Cerrada: nadie.
create or replace function private.alert_owner(a public.alerts)
returns text language sql immutable set search_path = ''
as $$ select case when a.case_state = 'closed' then null when a.case_state = 'escalated' then 'admin' else 'cadena' end $$;
revoke all on function private.alert_owner(public.alerts) from public, anon, authenticated;

-- Color en pantalla del motor nuevo (nombre propio: private.alert_color ya existe y es de la sombra anterior; severity se queda como nivel con que nació).
create or replace function private.alert_status_color(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case private.alert_status(a)
    when 'cerrada' then 'gris'
    when 'resuelta' then 'verde'
    when 'por_decidir' then 'naranja'
    when 'en_sitio' then 'amarillo'
    when 'tomada' then 'amarillo'
    when 'cuando_se_pueda' then 'amarillo'
    when 'tomada_vencida' then 'rojo'
    else case when private.alert_level(a) = 'orange' then 'naranja' else 'rojo' end
  end
$$;
revoke all on function private.alert_status_color(public.alerts) from public, anon, authenticated;

-- Conteo único por rol (contrato §9; decisiones de Isaac del 2026-12-16). SIN ventanas de tiempo: lo abierto cuenta.
--   por_atender     = rojas/naranjas que nadie tomó (o compromiso vencido), en manos de la cadena.
--   con_admin       = sin tomar pero ya pasadas al admin.  · en_curso = tomadas o con alguien en el sitio.
--   cuando_se_pueda = amarillas sin tomar.                 · por_decidir = el guarda llegó, falta decidir la falta (admin).
--   numero          = la burbuja roja. Supervisor/monitoreo: por_atender. Admin: por_atender + con_admin + por_decidir.
-- Visibilidad: supervisor = sus sitios (supervisor_sites); monitoreo = sitios activos aprobados de la empresa;
-- admin = toda la empresa. Y el tipo debe incluir el rol en alert_rules.seen_by.
-- p_user solo hace falta para el supervisor. Una fila por sitio (site_id vacío = alertas sin sitio, solo admin).
create or replace function private.alert_counts(p_company uuid, p_role text, p_user uuid default null)
returns table (site_id uuid, por_atender int, con_admin int, en_curso int, cuando_se_pueda int, por_decidir int, numero int)
language sql stable security definer set search_path = ''
as $$
  with vis as (
    select a.site_id, private.alert_status(a) as st, private.alert_owner(a) as ow
      from public.alerts a
      left join public.alert_rules r on r.kind = private.alert_kind(a)
     where a.company_id = p_company
       and a.case_state <> 'closed'
       and p_role = any (coalesce(r.seen_by, array['supervisor', 'monitoreo', 'admin']))
       and case p_role
             when 'admin' then true
             when 'supervisor' then exists (select 1 from public.supervisor_sites ss
                                             where ss.site_id = a.site_id and ss.supervisor_id = p_user)
             when 'monitoreo' then exists (select 1 from public.sites s
                                            where s.id = a.site_id and s.active and s.status = 'approved')
             else false
           end
  ), c as (
    select v.site_id,
           count(*) filter (where v.st in ('nueva', 'tomada_vencida') and v.ow = 'cadena')::int as por_atender,
           count(*) filter (where v.st in ('nueva', 'tomada_vencida') and v.ow = 'admin')::int as con_admin,
           count(*) filter (where v.st in ('tomada', 'en_sitio'))::int as en_curso,
           count(*) filter (where v.st = 'cuando_se_pueda')::int as cuando_se_pueda,
           count(*) filter (where v.st = 'por_decidir' and p_role = 'admin')::int as por_decidir
      from vis v group by v.site_id
  )
  select c.site_id, c.por_atender, c.con_admin, c.en_curso, c.cuando_se_pueda, c.por_decidir,
         case when p_role = 'admin' then c.por_atender + c.con_admin + c.por_decidir else c.por_atender end
    from c
$$;
revoke all on function private.alert_counts(uuid, text, uuid) from public, anon, authenticated;
