-- El puesto manda (2026-12-18): de turno, solo el teléfono del puesto trabaja; otro teléfono es rechazado (aviso
-- amarillo) salvo que el del puesto haya callado y el otro reporte dentro del sitio. Sin turno gana el que entra y
-- las otras sesiones se cierran. Vuelta sin datos = aviso amarillo. Llave vieja pasa a la estable. APK viejo (sin identidad) sigue igual. Se deshace al final. Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  ka uuid := gen_random_uuid(); kb uuid := gen_random_uuid(); kold uuid := gen_random_uuid(); knew uuid := gen_random_uuid();
  sa uuid := gen_random_uuid(); sb uuid := gen_random_uuid(); s2a uuid := gen_random_uuid(); s2b uuid := gen_random_uuid();
  r text := ''; n int; j jsonb; uid uuid; e text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Puesto Manda');
  foreach uid in array array[sup, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup PM', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda PM', null, 'puestomanda1'),
    (g2, co, 'guard', 'Guarda Libre', null, 'puestomanda2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa PM', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita PM');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '1 hour');
  insert into auth.sessions (id, user_id) values (sa, g), (sb, g), (s2a, g2), (s2b, g2);

  -- Teléfono A (el del puesto) manda el primer latido: queda como el del turno
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sa)::text, true);
  set local role authenticated;
  j := public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false, ka);
  r := r || 'P1 el primer teléfono queda con el turno: ' || case when (j ->> 'stored')::boolean then 'ok' else 'FALLA ' || j::text end;

  -- Teléfono B, con A vivo: rechazado aunque esté dentro del sitio
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sb)::text, true);
  j := public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false, kb);
  r := r || ' | P2 otro teléfono con el del puesto vivo: rechazado: ' || case when (j ->> 'other_phone')::boolean and not (j ->> 'stored')::boolean then 'ok' else 'FALLA ' || j::text end;
  j := public.guard_phone_claim(kb);
  r := r || ' | P3 al abrir la app, B sabe que está en otro teléfono: ' || case when j ->> 'state' = 'other_phone' then 'ok' else 'FALLA ' || j::text end;
  begin
    perform public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null, 14.6, -90.5, null, null, now(), kb, 10);
    r := r || ' | P4 B no inicia turno: FALLA(pasó)';
  exception when others then
    r := r || ' | P4 B no inicia turno: ' || case when sqlerrm like 'Está de turno en otro teléfono%' then 'ok' else 'FALLA ' || sqlerrm end;
  end;
  reset role;
  select count(*) into n from public.alerts where guard_id = g and title = 'Guarda en otro teléfono' and severity = 'yellow';
  r := r || ' | P5 un solo aviso amarillo al supervisor: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from auth.sessions where user_id = g;
  r := r || ' | P6 de turno no se cierra ninguna sesión: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;

  -- A calla 7 min; B reporta FUERA del sitio: sigue rechazado
  update public.guard_beats set received_at = now() - interval '7 minutes' where guard_id = g;
  update private.guard_duty_phone set since = now() - interval '7 minutes' where guard_id = g;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sb)::text, true);
  set local role authenticated;
  j := public.guard_beat(gen_random_uuid(), now(), 14.7, -90.6, 10, 80, false, '{}'::jsonb, false, kb);
  r := r || ' | P7 A calló pero B está fuera del sitio: rechazado: ' || case when (j ->> 'other_phone')::boolean then 'ok' else 'FALLA ' || j::text end;
  -- B dentro del sitio con GPS: toma el turno
  j := public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false, kb);
  r := r || ' | P8 A calló y B está dentro: toma el turno: ' || case when (j ->> 'stored')::boolean and (j ->> 'taken_over')::boolean then 'ok' else 'FALLA ' || j::text end;
  -- Ahora A es el "otro"
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sa)::text, true);
  j := public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false, ka);
  r := r || ' | P9 el viejo ya no trabaja el turno: ' || case when (j ->> 'other_phone')::boolean then 'ok' else 'FALLA ' || j::text end;
  -- APK viejo sin identidad: igual que antes
  j := public.guard_beat(gen_random_uuid(), now(), 14.6, -90.5, 10, 80, false, '{}'::jsonb, false);
  r := r || ' | P10 APK viejo sin identidad sigue igual: ' || case when (j ->> 'stored')::boolean then 'ok' else 'FALLA ' || j::text end;
  reset role;
  select count(*) into n from public.alerts where guard_id = g and title = 'Guarda siguió el turno en otro teléfono';
  r := r || ' | P11 aviso de cambio de teléfono: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;

  -- Sin turno: gana el que entra y la otra sesión se cierra
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated', 'session_id', s2b)::text, true);
  set local role authenticated;
  j := public.guard_phone_claim(kb);
  reset role;
  r := r || ' | P12 sin turno gana el que entra: ' || case when j ->> 'state' = 'ok' then 'ok' else 'FALLA ' || j::text end;
  select count(*) into n from auth.sessions where user_id = g2;
  r := r || ' | P13 la sesión del otro teléfono se cerró: ' || case when n = 1 and exists (select 1 from auth.sessions where id = s2b) then 'ok' else 'FALLA ' || n end;
  -- Otra persona no puede usarlo
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated', 'session_id', gen_random_uuid())::text, true);
  set local role authenticated;
  j := public.guard_phone_claim(ka);
  reset role;
  r := r || ' | P14 un supervisor no cierra sesiones de nadie: ' || case when (select count(*) from auth.sessions where user_id in (g, g2)) = 3 then 'ok' else 'FALLA' end;

  -- Recuperación: el teléfono del puesto (kb) vuelve sin datos: sigue el turno y avisa en amarillo
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sb)::text, true);
  set local role authenticated;
  j := public.guard_phone_claim(kb, true);
  reset role;
  r := r || ' | P15 vuelve sin datos y sigue el turno: ' || case when j ->> 'state' = 'ok' and (j ->> 'since') is not null then 'ok' else 'FALLA ' || j::text end;
  select count(*) into n from public.alerts where guard_id = g and title = 'Teléfono del guarda se reinició' and severity = 'yellow';
  r := r || ' | P16 aviso amarillo de posible pérdida: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;

  -- Transición de llave: el registro aprobado con la llave vieja pasa a la estable, una sola vez
  insert into public.company_phones (company_id, phone_key, label, status) values (co, kold, 'Teléfono garita', 'approved');
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated', 'session_id', sb)::text, true);
  set local role authenticated;
  j := public.phone_key_link(knew, kold);
  r := r || ' | P17 la llave vieja pasa a la estable: ' || case when (j ->> 'linked')::int = 1 then 'ok' else 'FALLA ' || j::text end;
  j := public.phone_check(knew, s);
  r := r || ' | P18 el teléfono sigue aprobado con la llave estable: ' || case when j ->> 'status' = 'approved' then 'ok' else 'FALLA ' || j::text end;
  j := public.phone_key_link(knew, kold);
  r := r || ' | P19 repetir no hace nada: ' || case when (j ->> 'linked')::int = 0 then 'ok' else 'FALLA ' || j::text end;
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated', 'session_id', gen_random_uuid())::text, true);
  set local role authenticated;
  begin
    perform public.phone_key_link(gen_random_uuid(), knew);
    r := r || ' | P20 un supervisor no cambia llaves: FALLA(pasó)';
  exception when others then
    r := r || ' | P20 un supervisor no cambia llaves: ok';
  end;
  reset role;

  raise exception 'RESULTADO: %', r;
end $$;
