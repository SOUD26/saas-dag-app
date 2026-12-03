-- Tanda 2 (Isaac, 2026-12-03): módulos por empresa, activables por el súper admin (para vender la app por módulos).
-- * `modules`: catálogo corto. Turnos, alertas y pánico son el piso mínimo de seguridad: siempre incluidos.
-- * `company_modules` (ya existía): qué contrató cada empresa. Se le agrega quién lo cambió, cuándo y un vencimiento opcional.
-- * `private.module_on(empresa, módulo)`: LA pregunta única. `private.module_require(módulo)` la hace al empezar cada
--   función del módulo y rechaza en español si está apagado. Así apagar es de verdad, no solo esconder un botón.
-- * Las empresas que ya existen quedan con todo prendido (menos "ingresos", que sigue como estaba). Una empresa nueva
--   nace sin módulos de pago: el súper admin los prende.
-- * Apagar no borra nada: el historial queda; se detienen las tareas programadas y se cierran los avisos abiertos del
--   módulo con la nota "Módulo desactivado". Prenderlo de nuevo NO reabre nada viejo: solo cuentan los eventos y tareas nuevos.
-- Aditivo e idempotente.

create table if not exists public.modules (
  key text primary key,
  name text not null,
  description text not null,
  always_on boolean not null default false,
  sort_order int not null default 100
);
alter table public.modules enable row level security;
revoke all on public.modules from anon;
revoke insert, update, delete, truncate, references, trigger on public.modules from authenticated;
drop policy if exists modules_catalog_select on public.modules;
create policy modules_catalog_select on public.modules for select to authenticated using (true);

insert into public.modules (key, name, description, always_on, sort_order) values
  ('turnos',     'Turnos y llegadas',        'Turnos programados, inicio de turno, llegada tarde y faltas.', true, 10),
  ('alertas',    'Avisos y expedientes',     'Avisos rojo, naranja y amarillo con su expediente.', true, 20),
  ('panico',     'Botón de pánico',          'Pánico en dos olas con respaldo por mensaje. Nunca se apaga.', true, 30),
  ('fotos',      'Reportes con foto',        'Fotos de puntos pedidas al guarda al azar o por solicitud.', false, 40),
  ('rondas',     'Rondas con QR',            'Rondas de vigilancia con códigos QR en cada punto.', false, 50),
  ('monitoreo',  'Central de monitoreo',     'Operadores de monitoreo, relevo por código y alarma de "Sin monitoreo".', false, 60),
  ('ingresos',   'Control de visitas',       'Ingreso y salida de visitantes y vehículos, y garita.', false, 70),
  ('condominos', 'Condominios',              'Condóminos, invitaciones, pases de visita y permisos de obra.', false, 80)
on conflict (key) do update set name = excluded.name, description = excluded.description,
  always_on = excluded.always_on, sort_order = excluded.sort_order;

alter table public.company_modules add column if not exists updated_by uuid references public.profiles(id) on delete set null;
alter table public.company_modules add column if not exists updated_at timestamptz not null default now();
alter table public.company_modules add column if not exists expires_on date;

-- Lo que ya existe queda prendido (ingresos no se toca).
insert into public.company_modules (company_id, module, enabled)
select c.id, m.key, true from public.companies c cross join public.modules m
 where not m.always_on and m.key <> 'ingresos'
on conflict (company_id, module) do nothing;

create or replace function private.module_on(p_company uuid, p_module text)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce((select m.always_on from public.modules m where m.key = p_module), false)
      or exists (select 1 from public.company_modules cm
                  where cm.company_id = p_company and cm.module = p_module and cm.enabled
                    and (cm.expires_on is null or cm.expires_on >= private.gt_today()))
$$;
revoke all on function private.module_on(uuid, text) from public, anon, authenticated;

-- La revisión que cada función de un módulo hace al empezar (quien no tiene empresa, como el súper admin, pasa).
create or replace function private.module_require(p_module text)
returns void
language plpgsql stable security definer set search_path = ''
as $$
declare v_co uuid := coalesce(private.user_company(), private.monitor_company());
begin
  if v_co is null then return; end if;
  if not private.module_on(v_co, p_module) then
    raise exception 'Este módulo no está activo para su empresa. Pídalo a su proveedor.' using errcode = '42501';
  end if;
end $$;
revoke all on function private.module_require(text) from public, anon, authenticated;

-- Lo que la app lee una vez al entrar (y guarda para el modo sin señal).
create or replace function public.my_modules()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(m.key order by m.sort_order), '[]'::jsonb)
    from public.modules m
   where private.user_role() = 'super_admin'
      or private.module_on(coalesce(private.user_company(), private.monitor_company()), m.key)
$$;
revoke all on function public.my_modules() from public, anon;
grant execute on function public.my_modules() to authenticated;

-- Pantalla del súper admin: catálogo con el estado de la empresa.
create or replace function public.company_modules_list(p_company uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if private.user_role() is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'key', m.key, 'name', m.name, 'description', m.description, 'always_on', m.always_on,
             'enabled', m.always_on or coalesce(cm.enabled, false),
             'expires_on', cm.expires_on,
             'expired', cm.expires_on is not null and cm.expires_on < private.gt_today())
           order by m.sort_order)
      from public.modules m
      left join public.company_modules cm on cm.company_id = p_company and cm.module = m.key), '[]'::jsonb);
end $$;
revoke all on function public.company_modules_list(uuid) from public, anon;
grant execute on function public.company_modules_list(uuid) to authenticated;

-- Prender / apagar un módulo (solo el súper admin). Apagar cierra lo abierto de ese módulo; no borra historial.
create or replace function public.set_company_module(p_company uuid, p_module text, p_enabled boolean, p_expires_on date default null)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m public.modules%rowtype;
  v_note constant text := 'Módulo desactivado';
begin
  if private.user_role() is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into m from public.modules where key = p_module;
  if m.key is null then
    raise exception 'Ese módulo no existe.' using errcode = '22023';
  end if;
  if m.always_on then
    raise exception 'Ese módulo es parte del mínimo de seguridad y no se apaga.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.companies where id = p_company) then
    raise exception 'Esa empresa no existe.' using errcode = '22023';
  end if;

  insert into public.company_modules (company_id, module, enabled, updated_by, updated_at, expires_on)
  values (p_company, p_module, p_enabled, v_uid, now(), case when p_enabled then p_expires_on end)
  on conflict (company_id, module) do update
    set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now(), expires_on = excluded.expires_on;

  if not p_enabled and p_module <> 'ingresos' then
    if p_module = 'fotos' then
      update public.photo_tasks set status = 'cancelled', closed_at = now() where company_id = p_company and status = 'pending';
    elsif p_module = 'rondas' then
      update public.patrol_rounds set status = 'cancelled', closed_at = now() where company_id = p_company and status = 'pending';
    elsif p_module = 'monitoreo' then
      update public.monitor_gaps set ended_at = now() where company_id = p_company and ended_at is null;
    end if;
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
           case_note = v_note, closed_at = now(), closed_name = 'Sistema', closed_role = 'system',
           reviewed_at = coalesce(reviewed_at, now()), review_outcome = coalesce(review_outcome, 'justified')
     where company_id = p_company and case_state <> 'closed'
       and ((p_module = 'fotos' and source in ('photo', 'photo_gap'))
         or (p_module = 'rondas' and source = 'round')
         or (p_module = 'monitoreo' and source = 'other' and title = 'Sin monitoreo'));
  end if;

  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, v_uid, case when p_enabled then 'module_on' else 'module_off' end,
          p_module || coalesce(' · hasta ' || p_expires_on::text, ''));
end $$;
revoke all on function public.set_company_module(uuid, text, boolean, date) from public, anon;
grant execute on function public.set_company_module(uuid, text, boolean, date) to authenticated;

-- ---------- Que apagar sea de verdad ----------
-- 1) Las funciones del módulo revisan al empezar.
do $mig$
declare
  f record;
  d text;
  pos int;
  v_call text;
  v_n int := 0;
begin
  for f in
    select p.oid, p.proname,
           case
             when p.proname in ('photo_cannot_leave', 'photo_guard_tasks', 'photo_postpone', 'photo_request', 'photo_submit',
                                'save_photo_points', 'save_photo_settings') then 'fotos'
             when p.proname in ('patrol_guard_state', 'patrol_regenerate_code', 'patrol_scan', 'patrol_status',
                                'save_patrol_points', 'save_patrol_settings') then 'rondas'
             when p.proname in ('monitor_beat', 'monitor_code_create', 'monitor_code_redeem', 'monitor_cover_end',
                                'monitor_end', 'monitor_start', 'monitor_status', 'set_monitoring') then 'monitoreo'
             when p.proname in ('create_member_invite', 'save_visit_pass', 'cancel_visit_pass', 'request_works_permit',
                                'cancel_works_permit', 'review_works_permit', 'my_unit_activity', 'residents_overview',
                                'save_unit_member', 'set_unit_settings', 'site_works_permits', 'entry_resident_reply',
                                'deactivate_unit_member', 'unit_move_out') then 'condominos'
           end as modulo
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.prokind = 'f'
       and p.proname in ('photo_cannot_leave', 'photo_guard_tasks', 'photo_postpone', 'photo_request', 'photo_submit',
                         'save_photo_points', 'save_photo_settings', 'patrol_guard_state', 'patrol_regenerate_code',
                         'patrol_scan', 'patrol_status', 'save_patrol_points', 'save_patrol_settings',
                         'monitor_beat', 'monitor_code_create', 'monitor_code_redeem', 'monitor_cover_end',
                         'monitor_end', 'monitor_start', 'monitor_status', 'set_monitoring',
                         'create_member_invite', 'save_visit_pass', 'cancel_visit_pass', 'request_works_permit',
                         'cancel_works_permit', 'review_works_permit', 'my_unit_activity', 'residents_overview',
                         'save_unit_member', 'set_unit_settings', 'site_works_permits', 'entry_resident_reply',
                         'deactivate_unit_member', 'unit_move_out')
  loop
    d := pg_get_functiondef(f.oid);
    if position('private.module_require(' in d) > 0 then continue; end if;   -- ya aplicado
    pos := position(E'\nbegin\n' in d);
    if pos = 0 then
      raise exception 'public.% no tiene un begin esperado: revisar a mano', f.proname;
    end if;
    v_call := E'\nbegin\n  perform private.module_require(''' || f.modulo || E''');\n';
    d := substr(d, 1, pos - 1) || v_call || substr(d, pos + length(E'\nbegin\n'));
    execute d;
    v_n := v_n + 1;
  end loop;
  raise notice 'funciones con revisión de módulo: %', v_n;
end $mig$;

-- 2) Las tareas programadas dejan de generar avisos de módulos apagados.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.photo_tick()'::regprocedure);
  if position('module_on' in d) = 0 then
    if position('and ps.enabled)' in d) = 0 or position('where ps.enabled' in d) = 0 then
      raise exception 'photo_tick cambió: revisar a mano';
    end if;
    d := replace(d, 'and ps.enabled)', 'and ps.enabled and private.module_on(st.company_id, ''fotos''))');
    d := replace(d, 'where ps.enabled', 'where ps.enabled and private.module_on(st.company_id, ''fotos'')');
    execute d;
  end if;

  d := pg_get_functiondef('private.photo_schedule(uuid)'::regprocedure);
  if position('module_on' in d) = 0 then
    if position('and ps.enabled;' in d) = 0 then raise exception 'photo_schedule cambió: revisar a mano'; end if;
    d := replace(d, 'and ps.enabled;', 'and ps.enabled and private.module_on(st.company_id, ''fotos'');');
    execute d;
  end if;

  d := pg_get_functiondef('private.patrol_tick()'::regprocedure);
  if position('module_on' in d) = 0 then
    if position('and ps.enabled)' in d) = 0 or position('where ps.enabled' in d) = 0 then
      raise exception 'patrol_tick cambió: revisar a mano';
    end if;
    d := replace(d, 'and ps.enabled)', 'and ps.enabled and private.module_on(st.company_id, ''rondas''))');
    d := replace(d, 'where ps.enabled', 'where ps.enabled and private.module_on(st.company_id, ''rondas'')');
    execute d;
  end if;

  d := pg_get_functiondef('private.monitor_gap_tick()'::regprocedure);
  if position('module_on' in d) = 0 then
    if position('where active and monitoring_required loop' in d) = 0 then
      raise exception 'monitor_gap_tick cambió: revisar a mano';
    end if;
    d := replace(d, 'where active and monitoring_required loop',
                    'where active and monitoring_required and private.module_on(id, ''monitoreo'') loop');
    execute d;
  end if;
end $mig$;

-- ---------- Arreglo del tablero: un guarda que recibió el puesto sin turno hoy ya no muestra un turno viejo ----------
-- (Antes mostraba, junto al guarda de turno, la "falta" de ayer.) Solo cuenta el turno que se cruza con su permanencia.
do $mig$
declare d text;
begin
  d := pg_get_functiondef('private.guard_duty(uuid,uuid,timestamptz)'::regprocedure);
  if position('p_since - interval' in d) > 0 then return; end if;
  if position('and sh.starts_at <= now() + interval ''2 hours'' and sh.ends_at > now() - interval ''24 hours''' in d) = 0 then
    raise exception 'guard_duty cambió: revisar a mano';
  end if;
  d := replace(d, 'and sh.starts_at <= now() + interval ''2 hours'' and sh.ends_at > now() - interval ''24 hours''',
                  'and sh.starts_at <= now() + interval ''2 hours'' and sh.ends_at > now() - interval ''24 hours''
     and sh.ends_at > p_since - interval ''2 hours''');
  execute d;
end $mig$;
