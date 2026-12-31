-- Pruebas: aprobar teléfono desde la alerta "Registro no aceptado" (1 a 5 veces, permanente, rechazar).
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
  u_admin uuid; u_admin2 uuid; u_guard uuid; u_sup uuid; u_super uuid;
  k1 uuid := gen_random_uuid(); k_any uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  al1 uuid; al2 uuid; al3 uuid; al4 uuid; r text := ''; j jsonb; h record; n int;
  lat double precision := 14.6; lng double precision := -90.5;
begin
  insert into public.companies (id, name, phones_required) values (c1, 'Empresa Perm Uno', true), (c2, 'Empresa Perm Dos', false);
  u_admin := pg_temp.mk('company_admin', c1, 'Admin Perm');
  -- Con teléfono y sesión viva: sin dónde recibir, el aviso subiría de inmediato (PR 2 del plan).
  with ses as (insert into auth.sessions (id, user_id) values (gen_random_uuid(), u_admin) returning id)
  insert into public.device_tokens (user_id, company_id, token, session_id) select u_admin, c1, 'ficha-' || u_admin, id from ses;
  u_admin2 := pg_temp.mk('company_admin', c2, 'Admin Perm Ajeno');
  u_guard := pg_temp.mk('guard', c1, 'Guarda Perm', 'guardaperm');
  u_sup := pg_temp.mk('supervisor', c1, 'Supervisor Perm');
  u_super := pg_temp.mk('super_admin', null, 'Super Perm');
  insert into public.sites (id, company_id, name, lat, lng, status) values (s1, c1, 'Sitio Perm', 14.6, -90.5, 'approved');
  insert into public.guard_sites (guard_id, site_id, company_id) values (u_guard, s1, c1);
  insert into public.site_posts (id, company_id, site_id, name) values (k1, c1, s1, 'Garita');
  perform pg_temp.con_turno(u_guard, k1);

  -- El guarda con teléfono no registrado: el servidor rechaza y su teléfono reporta la alerta.
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P1 sin permiso no inicia turno', pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$, gen_random_uuid(), s1, lat, lng, k_any), '22023'));
  al1 := public.report_rejected_op(gen_random_uuid(), s1, 'shift_start', 'Inicio de turno', 'teléfono no registrado', now());
  al2 := public.report_rejected_op(gen_random_uuid(), s1, 'shift_start', 'Inicio de turno', 'teléfono no registrado', now());
  al3 := public.report_rejected_op(gen_random_uuid(), s1, 'shift_start', 'Inicio de turno', 'teléfono no registrado', now());
  al4 := public.report_rejected_op(gen_random_uuid(), s1, 'random_check', 'Otra cosa', 'sin motivo', now());
  r := pg_temp.t(r, 'P1b la alerta existe', al1 is not null and al4 is not null);

  -- Quién puede decidir.
  r := pg_temp.t(r, 'P2 el guarda no decide', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 1)$q$, al1), '42501'));
  reset role;
  perform pg_temp.as_user(u_sup);
  r := pg_temp.t(r, 'P2b el supervisor no decide', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 1)$q$, al1), '42501'));
  r := pg_temp.t(r, 'P2c el supervisor no ve la info', pg_temp.fails(format('select public.phone_grant_info(%L)', al1), '42501'));
  reset role;
  perform pg_temp.as_user(u_admin2);
  r := pg_temp.t(r, 'P2d el admin de otra empresa no decide', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 1)$q$, al1), '42501'));
  reset role;

  -- Admin: info y validaciones.
  perform pg_temp.as_user(u_admin);
  j := public.phone_grant_info(al1);
  r := pg_temp.t(r, 'P3 la info dice que aplica, con nombre y sin pedido pendiente',
    (j ->> 'applies') = 'true' and (j ->> 'guard_name') = 'Guarda Perm' and (j ->> 'has_pending_phone') = 'false');
  r := pg_temp.t(r, 'P3b otra alerta no aplica', (public.phone_grant_info(al4) ->> 'applies') = 'false');
  r := pg_temp.t(r, 'P3c decidir sobre otra alerta falla', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 1)$q$, al4), '22023'));
  r := pg_temp.t(r, 'P3d 6 veces no vale', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 6)$q$, al1), '22023'));
  r := pg_temp.t(r, 'P3e 0 veces no vale', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 0)$q$, al1), '22023'));
  r := pg_temp.t(r, 'P3f permanente sin pedido de teléfono falla', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'permanent')$q$, al1), '22023'));
  reset role;
  r := pg_temp.t(r, 'P3g los intentos fallidos no dejaron nada',
    (select count(*) from public.phone_grants where company_id = c1) = 0
    and (select case_state <> 'closed' and resolved_at is null from public.alerts where id = al1));

  -- 2 veces.
  perform pg_temp.as_user(u_admin);
  j := public.phone_grant_decide(al1, 'uses', 2);
  reset role;
  r := pg_temp.t(r, 'P4 la alerta quedó cerrada como justificada con nota',
    (select case_state from public.alerts where id = al1) = 'closed'
    and (select case_outcome from public.alerts where id = al1) = 'justified'
    and (select case_note from public.alerts where id = al1) like '%2 veces%' and (select case_note from public.alerts where id = al1) like '%Admin Perm%');
  r := pg_temp.t(r, 'P4b queda en la bitácora (quién, cuántas, para quién)',
    exists (select 1 from public.audit_log where company_id = c1 and action = 'phone_grant_uses' and detail like u_guard::text || ':2:%' and actor = u_admin));
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'P4c no se decide dos veces', pg_temp.fails(format($q$select public.phone_grant_decide(%L, 'uses', 1)$q$, al1), '22023'));
  reset role;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P5 phone_check: ya no exige registro', (public.phone_check(k_any, s1) ->> 'required') = 'false');
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_any);
  r := pg_temp.t(r, 'P5b primer uso: inicia turno', h.r_id is not null);
  reset role;
  r := pg_temp.t(r, 'P5b2 recibir puesto justo después (misma llegada) es gratis y no gasta otro uso',
    private.phone_grant_ok(c1, u_guard, true) and (select sum(uses_left) from public.phone_grants where alert_id = al1) = 1);
  -- Pasan 1 h: ahora recibir el puesto SÍ gasta un uso.
  update public.phone_grants set last_used_at = now() - interval '1 hour' where alert_id = al1;
  perform pg_temp.as_user(u_guard);
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_any);
  r := pg_temp.t(r, 'P5c segundo uso: inicia turno', h.r_id is not null);
  reset role;
  update public.phone_grants set last_used_at = now() - interval '1 hour' where alert_id = al1;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P5d tercer intento: vuelve a pedir (22023)', pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$, gen_random_uuid(), s1, lat, lng, k_any), '22023'));
  r := pg_temp.t(r, 'P5e phone_check vuelve a exigir', (public.phone_check(k_any, s1) ->> 'required') = 'true');
  -- Reenviar el MISMO registro (cola) no gasta otro uso.
  reset role;
  perform pg_temp.as_user(u_admin);
  perform public.phone_grant_decide(al2, 'uses', 1);
  reset role;
  perform pg_temp.as_user(u_guard);
  declare cid uuid := gen_random_uuid(); h1 record; h2 record;
  begin
    select * into h1 from public.record_verification(cid, s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_any);
    select * into h2 from public.record_verification(cid, s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k_any);
    r := pg_temp.t(r, 'P6 reenviar el mismo registro no gasta otro uso', h1.r_id = h2.r_id);
  end;
  reset role;
  r := pg_temp.t(r, 'P6b el permiso de 1 vez quedó en 0', (select sum(uses_left) from public.phone_grants where id in (select id from public.phone_grants where alert_id = al2)) = 0);
  -- Un permiso vencido no sirve.
  update public.phone_grants set uses_left = 1, expires_at = now() - interval '1 hour', last_used_at = null where alert_id = al2;
  perform pg_temp.as_user(u_guard);
  r := pg_temp.t(r, 'P7 permiso vencido no sirve', pg_temp.fails(format($q$select * from public.record_verification(%L, %L, null, 'shift_start', 'password_fallback', null, null, %s, %s, 'x', null, now(), %L)$q$, gen_random_uuid(), s1, lat, lng, k_any), '22023'));
  -- Permanente: el guarda pide registro y el admin lo aprueba desde la alerta.
  perform public.phone_request(k3, null);
  reset role;
  perform pg_temp.as_user(u_super);
  j := public.phone_grant_info(al3);
  r := pg_temp.t(r, 'P8 el súper admin ve la opción con pedido pendiente', (j ->> 'applies') = 'true' and (j ->> 'has_pending_phone') = 'true');
  perform public.phone_grant_decide(al3, 'permanent');
  reset role;
  r := pg_temp.t(r, 'P8b el teléfono quedó aprobado y la alerta cerrada',
    (select status from public.company_phones where phone_key = k3 and company_id = c1) = 'approved'
    and (select case_state from public.alerts where id = al3) = 'closed'
    and exists (select 1 from public.audit_log where company_id = c1 and action = 'phone_approved' and actor = u_super));
  perform pg_temp.as_user(u_guard);
  select * into h from public.record_verification(gen_random_uuid(), s1, null, 'shift_start', 'password_fallback', null, null, lat, lng, 'x', null, now(), k3);
  r := pg_temp.t(r, 'P8c con el teléfono aprobado inicia turno', h.r_id is not null);
  reset role;

  -- Rechazar.
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
  values (c1, s1, u_guard, 'other', gen_random_uuid(), 'orange', 'Registro no aceptado: Inicio de turno', 'Motivo: teléfono no registrado', 'registro_no_aceptado')
  returning id into al4;
  perform pg_temp.as_user(u_admin);
  perform public.phone_grant_decide(al4, 'reject', 1, 'no lo conozco');
  reset role;
  r := pg_temp.t(r, 'P9 rechazar cierra con nota y queda en bitácora',
    (select case_state from public.alerts where id = al4) = 'closed'
    and (select case_note from public.alerts where id = al4) like '%rechazado%'
    and exists (select 1 from public.audit_log where company_id = c1 and action = 'phone_grant_rejected'));
  r := pg_temp.t(r, 'P9b rechazar no da permiso', (select count(*) from public.phone_grants where alert_id = al4) = 0);

  -- Nadie lee la tabla directo.
  perform pg_temp.as_user(u_admin);
  r := pg_temp.t(r, 'P10 el admin no lee los permisos directo', pg_temp.fails('select count(*) from public.phone_grants', '42501'));
  reset role;

  raise exception E'\nINFORME:\n%', r;
end $$;
