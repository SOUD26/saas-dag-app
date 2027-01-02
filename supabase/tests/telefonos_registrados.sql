-- Pruebas: teléfonos registrados + interruptor "Solo teléfonos de la empresa". Datos propios; se deshace sola (INFORME).
\ir dos_conexiones/comun/turnos.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- true si la llamada falla con ese código
create function pg_temp.fails(q text, code text) returns boolean language plpgsql as $f$
begin execute q; return false;
exception when others then return sqlstate = code; end $f$;

do $$
declare
  c1 uuid := gen_random_uuid(); c2 uuid := gen_random_uuid(); s1 uuid := gen_random_uuid();
  u_admin uuid; u_admin2 uuid; u_guard uuid; u_guard2 uuid; u_sup uuid; u_super uuid;
  k1 uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k_other uuid := gen_random_uuid();
  ph uuid; ph2 uuid; r text := ''; j jsonb; st text; n bigint; h record; lat double precision; lng double precision;
begin
  insert into public.companies (id, name) values (c1, 'Empresa Tel Uno'), (c2, 'Empresa Tel Dos');
  u_admin := pg_temp.mk('company_admin', c1, 'Admin Tel');
  u_admin2 := pg_temp.mk('company_admin', c2, 'Admin Tel Ajeno');
  u_guard := pg_temp.mk('guard', c1, 'Guarda Tel', 'guardatel');
  u_guard2 := pg_temp.mk('guard', c2, 'Guarda Tel Ajeno', 'guardatel2');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor Tel');
  u_super := pg_temp.mk('super_admin', null, 'Super Tel');
  insert into public.sites (id, company_id, name, lat, lng, status) values (s1, c1, 'Sitio Tel', 14.6, -90.5, 'approved');
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s1, c1);
  lat := 14.6; lng := -90.5;

  r := pg_temp.t(r, 'T1 por defecto el interruptor está apagado', (select phones_required from public.companies where id = c1) = false);

  -- Guarda: consulta y pide registro.
  perform pg_temp.as_user(u_guard);
  j := public.phone_check(k1);
  r := pg_temp.t(r, 'T2 teléfono desconocido: sin estado, no exigido', (j ->> 'required') = 'false' and (j -> 'status') = 'null'::jsonb);
  st := public.phone_request(k1, null);
  r := pg_temp.t(r, 'T3 pedir registro queda pendiente', st = 'pending');
  st := public.phone_request(k1, 'otro nombre');
  r := pg_temp.t(r, 'T3b pedir otra vez no duplica ni cambia', st = 'pending');
  reset role;
  r := pg_temp.t(r, 'T3c una sola fila', (select count(*) from public.company_phones where company_id = c1) = 1);
  r := pg_temp.t(r, 'T3d nombre por defecto con el del guarda', (select label from public.company_phones where phone_key = k1) = 'Teléfono de Guarda Tel');

  -- Nadie lee la tabla directo.
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'T4 el guarda no lee la tabla directo', pg_temp.fails('select count(*) from public.company_phones', '42501'));
  reset role;
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'T4b el admin tampoco la lee directo', pg_temp.fails('select count(*) from public.company_phones', '42501'));
  reset role;

  -- Permisos de las funciones del admin.
  select id into ph from public.company_phones where phone_key = k1;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'T5 el guarda no aprueba', pg_temp.fails(format('select public.phone_decide(%L, true)', ph), '42501'));
  r := pg_temp.t(r, 'T5b el guarda no ve la lista', pg_temp.fails(format('select * from public.phones_list(%L)', c1), '42501'));
  r := pg_temp.t(r, 'T5c el guarda no mueve el interruptor', pg_temp.fails(format('select public.set_phones_required(%L, true)', c1), '42501'));
  reset role;
  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'T6 el supervisor no aprueba', pg_temp.fails(format('select public.phone_decide(%L, true)', ph), '42501'));
  reset role;
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'T7 el admin de otra empresa no aprueba', pg_temp.fails(format('select public.phone_decide(%L, true)', ph), '42501'));
  r := pg_temp.t(r, 'T7b ni ve la lista', pg_temp.fails(format('select * from public.phones_list(%L)', c1), '42501'));
  r := pg_temp.t(r, 'T7c ni mueve el interruptor', pg_temp.fails(format('select public.set_phones_required(%L, true)', c1), '42501'));
  reset role;
  perform pg_temp.as_user(u_guard2);
  r := pg_temp.t(r, 'T7d el guarda de otra empresa no ve el teléfono de la mía', (public.phone_check(k1) -> 'status') = 'null'::jsonb);
  reset role;

  -- Admin ve el pendiente y enciende el interruptor.
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.phones_list(c1) where status = 'pending' and requested_by_name = 'Guarda Tel';
  r := pg_temp.t(r, 'T8 el admin ve el pedido con el nombre de quien lo pidió', n = 1);
  perform public.set_phones_required(c1, true);
  reset role;
  r := pg_temp.t(r, 'T8b interruptor encendido y en bitácora',
    (select phones_required from public.companies where id = c1)
    and exists (select 1 from public.audit_log where company_id = c1 and action = 'phones_required_set' and detail = 'true'));

  -- Interruptor encendido: inicio de turno.
  insert into public.site_posts (company_id, site_id, name) values (c1, s1, 'Garita');
  perform pg_temp.le_toca(u_guard, (select sp.id from public.site_posts sp where sp.site_id = s1 limit 1));
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'T9 teléfono pendiente: NO inicia turno (22023)',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, lat, lng, k1), '22023'));
  r := pg_temp.t(r, 'T9b sin identificador tampoco (APK viejo)',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now())$q$,
      gen_random_uuid(), s1, lat, lng), '22023'));
  r := pg_temp.t(r, 'T9c teléfono ajeno inventado tampoco',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, lat, lng, k_other), '22023'));
  -- Lo que NO se bloquea: revisión al azar, lo atrasado (sin señal).
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now() - interval '40 minutes', k_other);
  r := pg_temp.t(r, 'T10 lo que llegó atrasado (sin señal) no se rechaza', h.r_id is not null);
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'random_check', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_other);
  r := pg_temp.t(r, 'T10b la revisión al azar no se bloquea', h.r_id is not null);
  reset role;

  -- Aprobar.
  perform pg_temp.as_user(u_admin);
  perform public.phone_decide(ph, true, 'Teléfono Garita 1');
  reset role;
  r := pg_temp.t(r, 'T11 aprobado con nombre y bitácora',
    (select status from public.company_phones where id = ph) = 'approved'
    and (select label from public.company_phones where id = ph) = 'Teléfono Garita 1'
    and exists (select 1 from public.audit_log where company_id = c1 and action = 'phone_approved'));
  perform pg_temp.as_user(u_guard);
  j := public.phone_check(k1);
  r := pg_temp.t(r, 'T12 el guarda ve su teléfono aprobado', (j ->> 'status') = 'approved' and (j ->> 'required') = 'true');
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k1);
  r := pg_temp.t(r, 'T13 teléfono aprobado: inicia turno', h.r_id is not null);
  reset role;

  -- Dar de baja.
  perform pg_temp.as_user(u_admin);
  perform public.phone_decide(ph, false);
  reset role;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'T14 dado de baja: ya no inicia turno',
    pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$,
      gen_random_uuid(), s1, lat, lng, k1), '22023'));
  st := public.phone_request(k1, null);
  r := pg_temp.t(r, 'T15 uno dado de baja que pide otra vez queda pendiente', st = 'pending');
  reset role;
  r := pg_temp.t(r, 'T15b la baja quedó en la bitácora', exists (select 1 from public.audit_log where company_id = c1 and action = 'phone_revoked'));

  -- Un aprobado que vuelve a pedir sigue aprobado.
  perform pg_temp.as_user(u_admin);
  perform public.phone_decide(ph, true);
  reset role;
  perform pg_temp.as_user(u_guard);
  st := public.phone_request(k1, null);
  r := pg_temp.t(r, 'T16 un aprobado que pide otra vez sigue aprobado', st = 'approved');
  reset role;

  -- Interruptor apagado: todo igual que hoy, con cualquier teléfono.
  perform pg_temp.as_user(u_super);
  perform public.set_phones_required(c1, false);
  reset role;
  perform pg_temp.as_user(u_guard);
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_other);
  r := pg_temp.t(r, 'T17 el súper admin apaga el interruptor y todo teléfono inicia turno', h.r_id is not null);
  reset role;

  -- La empresa de al lado no se afecta.
  r := pg_temp.t(r, 'T18 la otra empresa sigue apagada', (select phones_required from public.companies where id = c2) = false);

  -- Sin sesión no hay nada.
  perform set_config('request.jwt.claims', '{}', true);
  execute 'set local role anon';
  r := pg_temp.t(r, 'T19 anónimo no llama funciones de teléfonos', pg_temp.fails(format('select public.phone_check(%L)', k1), '42501'));
  reset role;

  raise exception E'\nINFORME:\n%', r;
end $$;
