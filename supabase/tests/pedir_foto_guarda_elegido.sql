-- Prueba: Pedir foto a un guarda elegido (permisos por rol, tiempo 1-30, tope del cliente, solo el elegido
-- la ve/sube/contesta, quien pidió ve su foto). Se corre DESPUÉS de aplicar 20261212200000. Todo se deshace (INFORME).
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, client_id, role, full_name, email, username)
  values (u, p_co, p_client, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || substr(u::text, 1, 8) end);
  return u;
end $f$;
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  cli uuid := gen_random_uuid(); cli2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); sx uuid := gen_random_uuid();
  po uuid := gen_random_uuid(); po2 uuid := gen_random_uuid();
  u_admin uuid; u_sup uuid; u_sup2 uuid; u_mon uuid; u_cli uuid; u_cli2 uuid; u_admin2 uuid;
  g1 uuid; g2 uuid; g3 uuid;
  f jsonb; tk uuid; tk2 uuid; tc uuid; n int;
  r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Foto'), (co2, 'Empresa Ajena Foto');
  insert into public.clients (id, company_id, name) values (cli, co, 'Cliente Foto'), (cli2, co, 'Otro Cliente');
  u_admin := pg_temp.mk('company_admin', co, 'Admin F');
  u_admin2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno F');
  u_sup := pg_temp.mk('supervisor', co, 'Sup F');
  u_sup2 := pg_temp.mk('supervisor', co, 'Sup Ajeno F');
  u_mon := pg_temp.mk('monitoreo', co, 'Monitoreo F');
  u_cli := pg_temp.mk('client', co, 'Cliente F', cli);
  u_cli2 := pg_temp.mk('client', co, 'Otro Cliente F', cli2);
  g1 := pg_temp.mk('guard', co, 'Carlos Garita');
  g2 := pg_temp.mk('guard', co, 'Marvin Parqueo');
  g3 := pg_temp.mk('guard', co, 'Ana Sin Llegar');
  insert into public.sites (id, company_id, name, lat, lng, client_id) values
    (s, co, 'Vista Verde', 14.6, -90.5, cli), (s2, co, 'Otro Sitio', 14.6, -90.5, cli2), (sx, co2, 'Sitio Ajeno', 14.6, -90.5, null);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u_sup, s, co), (u_sup2, s2, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s, co), (g2, s, co), (g3, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita'), (po2, co, s, 'Parqueo');
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Rampa');
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, po, g1, now() - interval '1 hour', now() + interval '6 hours'),
    (co, s, po2, g2, now() - interval '1 hour', now() + interval '6 hours'),
    (co, s, (select id from public.site_posts where site_id = s and name = 'Rampa'), g3, now() - interval '1 hour', now() + interval '6 hours');
  -- g1 recibió primero, g2 después (g2 = "último que recibió"); g3 tiene turno pero no ha llegado.
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
    (co, s, po, 'reception', g1, now() - interval '50 minutes'),
    (co, s, po2, 'reception', g2, now() - interval '40 minutes');
  insert into public.photo_settings (site_id, company_id, requests_per_day, request_minutes) values (s, co, 2, 12);

  -- Ventana del formulario
  perform pg_temp.as_user(u_cli);
  f := public.photo_request_form(s);
  reset role;
  r := pg_temp.t(r, 'F1 el cliente abre la ventana de SU sitio (tipo cliente, tiempo del sitio 12 min)',
       f->>'kind' = 'client' and (f->>'site_minutes')::int = 12);
  r := pg_temp.t(r, 'F2 ve los 2 guardas de turno con su puesto, y al que no ha llegado sin poder elegirlo',
       jsonb_array_length(f->'guards') = 3
       and exists (select 1 from jsonb_array_elements(f->'guards') x where x->>'name' = 'Carlos Garita' and x->>'post' = 'Garita' and (x->>'ready')::boolean)
       and exists (select 1 from jsonb_array_elements(f->'guards') x where x->>'name' = 'Ana Sin Llegar' and not (x->>'ready')::boolean));
  r := pg_temp.t(r, 'F3 al cliente solo le llega nombre y puesto (nada de teléfono ni ficha)',
       not exists (select 1 from jsonb_array_elements(f->'guards') x where x ? 'phone' or x ? 'since'));

  perform pg_temp.as_user(u_cli2);
  begin perform public.photo_request_form(s); r := pg_temp.t(r, 'F4 otro cliente NO ve los guardas de este sitio', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'F4 otro cliente NO ve los guardas de este sitio', true); end;
  reset role;

  perform pg_temp.as_user(g1);
  begin perform public.photo_request_form(s); r := pg_temp.t(r, 'F5 el guarda NO pide fotos', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'F5 el guarda NO pide fotos', true); end;
  reset role;

  perform pg_temp.as_user(u_admin2);
  begin perform public.photo_request_form(s); r := pg_temp.t(r, 'F6 admin de otra empresa NO pide', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'F6 admin de otra empresa NO pide', true); end;
  reset role;

  perform pg_temp.as_user(u_sup2);
  begin perform public.photo_request(s, null, 'Portón', null, null, g1, 5); r := pg_temp.t(r, 'F7 supervisor de otro sitio NO pide aquí', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'F7 supervisor de otro sitio NO pide aquí', true); end;
  reset role;

  -- Monitoreo ahora sí puede, con guarda elegido y tiempo propio
  perform pg_temp.as_user(u_mon);
  f := public.photo_request_form(s);
  tk := public.photo_request(s, null, 'Radio de la garita', null, 'que se vea encendido', g1, 5);
  reset role;
  r := pg_temp.t(r, 'M1 monitoreo pide foto (tipo personal)', f->>'kind' = 'staff');
  r := pg_temp.t(r, 'M2 la solicitud va al guarda elegido, marcado, con 5 min y a nombre de monitoreo',
       (select guard_id = g1 and guard_chosen and requested_by = u_mon
               and round(extract(epoch from expires_at - notify_at) / 60) = 5 from public.photo_tasks where id = tk));
  r := pg_temp.t(r, 'M3 queda en la bitácora de auditoría', exists (select 1 from public.audit_log where actor = u_mon and action = 'photo_requested'));

  perform pg_temp.as_user(u_admin);
  begin perform public.photo_request(s, null, 'Portón', null, null, g1, 31); r := pg_temp.t(r, 'T1 más de 30 min se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T1 más de 30 min se rechaza', true); end;
  begin perform public.photo_request(s, null, 'Portón', null, null, g1, 0); r := pg_temp.t(r, 'T2 0 min se rechaza', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T2 0 min se rechaza', true); end;
  begin perform public.photo_request(s, null, 'Portón', null, null, g3, 5); r := pg_temp.t(r, 'T3 un guarda que no ha recibido puesto NO se elige', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'T3 un guarda que no ha recibido puesto NO se elige', true); end;
  tk2 := public.photo_request(s, null, 'Parqueo', null, null, null, 30);
  reset role;
  r := pg_temp.t(r, 'T4 "cualquiera del turno" usa la regla de siempre (último que recibió) sin marcar',
       (select guard_id = g2 and not guard_chosen from public.photo_tasks where id = tk2));

  -- Cliente: tiempo del sitio y tope diario (las del personal no gastan su tope)
  perform pg_temp.as_user(u_cli);
  tc := public.photo_request(s, null, 'Entrada principal', null, null, g2, 1);
  reset role;
  r := pg_temp.t(r, 'C1 el cliente pide al guarda elegido; su tiempo es el del sitio (12), no el que mande',
       (select guard_id = g2 and guard_chosen and requested_by = u_cli
               and round(extract(epoch from expires_at - notify_at) / 60) = 12 from public.photo_tasks where id = tc));
  perform pg_temp.as_user(u_cli);
  perform public.photo_request(s, null, 'Parqueo', null, null, null, null);
  begin perform public.photo_request(s, null, 'Bodega', null, null, null, null); r := pg_temp.t(r, 'C2 tercera del cliente en el día: tope de 2', false);
  exception when sqlstate '22023' then r := pg_temp.t(r, 'C2 tercera del cliente en el día: tope de 2', true); end;
  f := public.photo_request_form(s);
  r := pg_temp.t(r, 'C3 la ventana le dice que no le quedan solicitudes hoy', (f->>'client_left')::int = 0);
  begin perform public.photo_request(s2, null, 'Bodega', null, null, null, null); r := pg_temp.t(r, 'C4 el cliente NO pide en un sitio que no es suyo', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'C4 el cliente NO pide en un sitio que no es suyo', true); end;
  reset role;
  perform pg_temp.as_user(u_sup);
  perform public.photo_request(s, null, 'Bodega', null, null, g1, 10);
  reset role;
  r := pg_temp.t(r, 'C5 el supervisor sigue pidiendo aunque el cliente llegó a su tope', true);

  -- Solo el guarda elegido la ve y la contesta
  update public.photo_tasks set notify_at = now() - interval '1 second' where site_id = s;
  perform pg_temp.as_user(g2);
  f := public.photo_guard_tasks(s);
  r := pg_temp.t(r, 'G1 otro guarda NO ve la solicitud hecha a Carlos',
       not exists (select 1 from jsonb_array_elements(f->'tasks') x where (x->>'id')::uuid = tk));
  r := pg_temp.t(r, 'G2 pero sí ve la de "cualquiera del turno" y la suya',
       exists (select 1 from jsonb_array_elements(f->'tasks') x where (x->>'id')::uuid = tk2)
       and exists (select 1 from jsonb_array_elements(f->'tasks') x where (x->>'id')::uuid = tc));
  r := pg_temp.t(r, 'G3 otro guarda NO puede subir la foto de Carlos',
       not private.can_upload_photo_report(co::text || '/' || s::text || '/' || tk::text || '.jpg'));
  reset role;
  perform pg_temp.as_user(g1);
  f := public.photo_guard_tasks(s);
  r := pg_temp.t(r, 'G4 Carlos sí la ve y puede subirla',
       exists (select 1 from jsonb_array_elements(f->'tasks') x where (x->>'id')::uuid = tk)
       and private.can_upload_photo_report(co::text || '/' || s::text || '/' || tk::text || '.jpg'));
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  begin
    update public.photo_tasks set status = 'cannot_leave', done_by = g2, done_at = now() where id = tk;
    r := pg_temp.t(r, 'G5 la base no deja que otro guarda conteste "no puedo"', false);
  exception when sqlstate '42501' then r := pg_temp.t(r, 'G5 la base no deja que otro guarda conteste "no puedo"', true); end;
  perform set_config('request.jwt.claims', '{}', true);

  -- Aviso al guarda elegido aunque no sea el último que recibió
  delete from public.push_outbox where company_id = co;
  update public.photo_tasks set notified_at = null where id = tk;
  perform private.photo_notify_one(tk);
  r := pg_temp.t(r, 'N1 el aviso al teléfono le llega a Carlos, no al último que recibió',
       exists (select 1 from public.push_outbox where company_id = co and user_id = g1 and dedupe_key = 'photo:' || tk)
       and not exists (select 1 from public.push_outbox where company_id = co and user_id = g2 and dedupe_key = 'photo:' || tk));

  -- Quien pidió ve sus solicitudes y su foto; nadie más ve las ajenas
  update public.photo_tasks set status = 'done', done_by = g2, done_at = now(),
         photo_path = co::text || '/' || s::text || '/' || tc::text || '.jpg' where id = tc;
  perform pg_temp.as_user(u_cli);
  f := public.my_photo_requests(s);
  r := pg_temp.t(r, 'V1 el cliente ve solo SUS solicitudes (2), con guarda y estado',
       jsonb_array_length(f) = 2 and exists (select 1 from jsonb_array_elements(f) x where (x->>'id')::uuid = tc
                                                and x->>'guard' = 'Marvin Parqueo' and x->>'status' = 'done'));
  r := pg_temp.t(r, 'V2 el cliente puede abrir la foto de su solicitud',
       private.can_view_photo_report(co::text || '/' || s::text || '/' || tc::text || '.jpg'));
  r := pg_temp.t(r, 'V3 pero no la foto de una solicitud de monitoreo',
       not private.can_view_photo_report(co::text || '/' || s::text || '/' || tk::text || '.jpg'));
  reset role;
  perform pg_temp.as_user(u_mon);
  r := pg_temp.t(r, 'V4 monitoreo ve su solicitud y su foto, no las del cliente',
       jsonb_array_length(public.my_photo_requests(s)) = 1
       and not private.can_view_photo_report(co::text || '/' || s::text || '/' || tc::text || '.jpg'));
  reset role;
  perform pg_temp.as_user(u_admin);
  select count(*) into n from public.photo_tasks where site_id = s and kind = 'request';
  reset role;
  r := pg_temp.t(r, 'V5 el administrador ve todas las solicitudes del sitio (auditoría)', n = 5);
  r := pg_temp.t(r, 'V6 "quién la pidió" nombra a monitoreo y al cliente',
       private.photo_asker(tk) like '%(monitoreo)' and private.photo_asker(tc) like '%(cliente)');

  raise exception 'INFORME%', r;
end $$;
