-- Latido del servicio de turno (2026-12-21, PR 5 del plan de arreglos). El latido entra sin sesión con la llave del
-- teléfono; trae la versión de la app y, si el servicio revivió, desde cuándo estuvo dormido: sueño largo (6 min o
-- más) o 3 en una hora = aviso naranja al supervisor "Sin señales · teléfono" (uno por guarda, sitio y día). El pedido
-- de registro lleva la lista de preparación: con algo faltando no se pide ni se aprueba. La versión se lee en la
-- ficha del guarda. Se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); po uuid := gen_random_uuid(); po1 uuid := gen_random_uuid(); po2 uuid := gen_random_uuid();
  ka uuid := gen_random_uuid(); kb uuid := gen_random_uuid(); k2 uuid := gen_random_uuid(); k3 uuid := gen_random_uuid();
  tk text; tk2 text; tk3 text;
  r text := ''; n int; j jsonb; uid uuid; e text; ok boolean; al public.alerts%rowtype; pid uuid;
  listo jsonb := '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true,"bg_location":true,"full_screen":true,"overlay":true,"autostart":true,"miui":true}';
begin
  -- El aviso es uno por DÍA local y la prueba reparte cortes en la última hora: corrida poco después de medianoche, caían en
  -- dos días y fallaba con razón. Aquí el día local se fija para que ahora sea siempre cerca del mediodía (se deshace al final).
  execute format('create or replace function private.photo_tz() returns text language sql immutable set search_path to '''' as %L',
                 format('select %L::text', 'Etc/GMT' || to_char(extract(hour from now() at time zone 'UTC')::int - 12, 'SGFM99')));
  insert into public.companies (id, name) values (co, 'Empresa Latido Servicio'), (co2, 'Otra Empresa Latido');
  foreach uid in array array[adm, adm2, sup, g, g2, g3] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin LS', adm || '@prueba.invalid', null),
    (adm2, co2, 'company_admin', 'Admin Otra', adm2 || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup LS', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'latidoserv1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'latidoserv2'),
    (g3, co, 'guard', 'Guarda Tres', null, 'latidoserv3');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa LS', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co), (g3, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita LS'), (po1, co, s, 'Portón LS'), (po2, co, s, 'Bodega LS');  -- cada turno en el suyo (regla base 1)
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, po1, g, now() - interval '1 hour 30 minutes', now() + interval '6 hours'),
    (co, s, po2, g2, now() - interval '1 hour 30 minutes', now() + interval '6 hours');

  -- Cada guarda pide su llave del teléfono (con sesión), como al abrir su pantalla
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  tk := public.panic_ticket_issue(ka);
  -- L1 el camino con sesión sigue igual (web y APK anteriores)
  j := public.guard_beat(gen_random_uuid(), now() - interval '80 minutes', 14.6, -90.5, 10::real, 90, false,
                         '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'::jsonb, false, ka);
  reset role;
  r := r || ' | L1 con sesión sigue guardando: ' || case when (j ->> 'stored')::boolean then 'ok' else 'FALLA ' || j::text end;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  tk2 := public.panic_ticket_issue(k2);
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g3, 'role', 'authenticated')::text, true);
  set local role authenticated;
  tk3 := public.panic_ticket_issue(k3);
  reset role;

  -- L2 sin sesión (visitante) con la llave: cuenta, guarda la versión y dice qué falta
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '70 minutes', 14.6, -90.5, 10::real, 88, false,
                                listo || '{"autostart":false}'::jsonb, false, ka, '2810', null);
  reset role;
  r := r || ' | L2 con llave y sin sesión cuenta y trae la versión: ' || case when (j ->> 'stored')::boolean
       and (select app_build from public.guard_presence where guard_id = g) = '2810'
       and j -> 'missing' = '["inicio automático"]'::jsonb then 'ok' else 'FALLA ' || j::text end;

  -- L3 llave inventada o vacía: rechazado
  ok := true;
  set local role anon;
  begin perform public.guard_beat_ticket('no-existe', gen_random_uuid(), now()); ok := false; exception when insufficient_privilege then null; end;
  begin perform public.guard_beat_ticket('', gen_random_uuid(), now()); ok := false; exception when insufficient_privilege then null; end;
  -- y el camino con sesión no se abre al visitante
  begin perform public.guard_beat(gen_random_uuid(), now()); ok := false; exception when insufficient_privilege then null; end;
  reset role;
  r := r || ' | L3 llave falsa o vacía rechazada; el visitante no usa el camino con sesión: ' || case when ok then 'ok' else 'FALLA' end;

  -- L4 la llave nació en el teléfono A: aunque quien llama diga "soy el B", el latido cuenta para el A
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '65 minutes', 14.6, -90.5, 10::real, 88, false, listo, false, kb, '2810', null);
  reset role;
  r := r || ' | L4 la llave manda sobre el teléfono declarado: ' || case when (j ->> 'stored')::boolean
       and (select phone_key from public.guard_beats where guard_id = g order by happened_at desc limit 1) = ka then 'ok' else 'FALLA ' || j::text end;

  -- L5 sueño corto (4 min): se anota, no avisa
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '50 minutes', 14.6, -90.5, 10::real, 87, false, listo, false, ka, '2810',
                                now() - interval '54 minutes');
  reset role;
  select count(*) into n from public.alerts where guard_id = g and title = 'Sin señales · teléfono';
  r := r || ' | L5 sueño corto se anota sin avisar: ' || case when n = 0
       and (select slept_s from public.guard_beats where guard_id = g order by happened_at desc limit 1) between 230 and 250 then 'ok' else 'FALLA' end;

  -- L6 sueño largo (20 min) con batería: aviso naranja al supervisor, con el sitio, el guarda y los pasos
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '10 minutes', 14.6, -90.5, 10::real, 83, false,
                                listo || '{"autostart":false}'::jsonb, false, ka, '2810', now() - interval '30 minutes');
  reset role;
  select * into al from public.alerts where guard_id = g and title = 'Sin señales · teléfono';
  r := r || ' | L6 sueño largo avisa en naranja con sitio, guarda, batería y qué le falta: ' || case when al.severity = 'orange' and al.site_id = s
       and al.detail like 'La app SaaS-DAG dejó de funcionar en el teléfono de Casa LS (Guarda Uno) con el turno abierto.%'
       and al.detail not ilike '%durm%' and al.detail not ilike '%falla del guarda%' and al.detail not ilike '%no fue%'
       and al.detail like '%Sin funcionar de %' and al.detail like '%batería 83 %%'
       and al.detail like '%Le falta: inicio automático.%' and al.detail like '%(20 min)%' then 'ok' else 'FALLA ' || coalesce(al.detail, 'sin alerta') end;
  select count(*) into n from public.push_outbox where user_id = sup and kind = 'alert' and created_at >= now();
  r := r || ' | L7 el supervisor del sitio recibe el aviso: ' || case when n >= 1 then 'ok' else 'FALLA ' || n end;

  -- L8 otro sueño largo el mismo día: se suma al mismo aviso (no abre otro)
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '1 minute', 14.6, -90.5, 10::real, 82, false, listo, false, ka, '2810',
                                now() - interval '9 minutes');
  reset role;
  select count(*), max(detail) into n, e from public.alerts where guard_id = g and title = 'Sin señales · teléfono';
  r := r || ' | L8 el segundo sueño del día se suma al mismo aviso: ' || case when n = 1 and e like '%(20 min)%' and e like '%(8 min)%' then 'ok' else 'FALLA ' || n || ' ' || coalesce(e, '') end;

  -- L9 tres sueños cortos en una hora: también avisa
  set local role anon;
  perform public.guard_beat_ticket(tk2, gen_random_uuid(), now() - interval '50 minutes', 14.6, -90.5, 10::real, 70, false, listo, false, k2, '2810', now() - interval '53 minutes');
  perform public.guard_beat_ticket(tk2, gen_random_uuid(), now() - interval '40 minutes', 14.6, -90.5, 10::real, 70, false, listo, false, k2, '2810', now() - interval '43 minutes');
  reset role;
  select count(*) into n from public.alerts where guard_id = g2 and title = 'Sin señales · teléfono';
  set local role anon;
  perform public.guard_beat_ticket(tk2, gen_random_uuid(), now() - interval '30 minutes', 14.6, -90.5, 10::real, 70, false, listo, false, k2, '2810', now() - interval '33 minutes');
  reset role;
  r := r || ' | L9 tres sueños cortos en una hora avisan (dos no): ' || case when n = 0
       and (select count(*) from public.alerts where guard_id = g2 and title = 'Sin señales · teléfono') = 1 then 'ok' else 'FALLA' end;

  -- L10 "dormido desde" imposible (del futuro) no se cree
  set local role anon;
  perform public.guard_beat_ticket(tk2, gen_random_uuid(), now() - interval '20 minutes', 14.6, -90.5, 10::real, 70, false, listo, false, k2, '2810', now() + interval '1 hour');
  reset role;
  r := r || ' | L10 un "dormido desde" del futuro no cuenta: ' || case when
       (select slept_s from public.guard_beats where guard_id = g2 order by happened_at desc limit 1) is null then 'ok' else 'FALLA' end;

  -- L11 cuenta desactivada: su llave ya no manda latidos
  update public.profiles set active = false where id = g2;
  ok := false;
  set local role anon;
  begin perform public.guard_beat_ticket(tk2, gen_random_uuid(), now()); exception when insufficient_privilege then ok := true; end;
  reset role;
  r := r || ' | L11 cuenta desactivada no manda latidos con su llave: ' || case when ok then 'ok' else 'FALLA' end;

  -- L12 pedir el registro con el teléfono sin preparar: no sale y dice qué falta
  perform set_config('request.jwt.claims', json_build_object('sub', g3, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := false;
  begin
    perform public.phone_request(k3, null, listo || '{"bg_location":false,"battery_ok":false}'::jsonb);
  exception when invalid_parameter_value then
    get stacked diagnostics e = message_text;
    ok := e = 'Falta preparar este teléfono: batería sin límite, ubicación todo el tiempo';
  end;
  reset role;
  r := r || ' | L12 sin preparar no se puede pedir el registro y dice qué falta: ' || case when ok
       and not exists (select 1 from public.company_phones where phone_key = k3) then 'ok' else 'FALLA ' || coalesce(e, '') end;

  -- L13 preparado: el pedido sale y la lista del administrador lo muestra preparado
  set local role authenticated;
  e := public.phone_request(k3, null, listo);
  reset role;
  select id into pid from public.company_phones where phone_key = k3;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.phones_list(co) x where x.id = pid and x.ready_known and x.ready_missing = '{}'::text[];
  reset role;
  r := r || ' | L13 preparado se pide y el administrador lo ve preparado: ' || case when e = 'pending' and n = 1 then 'ok' else 'FALLA' end;

  -- L14 el teléfono dejó de estar preparado antes de aprobarlo (lo dice su latido): no se aprueba
  update public.company_phones set ready = listo || '{"autostart":false}'::jsonb where id = pid;
  ok := false;
  set local role authenticated;
  begin perform public.phone_decide(pid, true, null); exception when invalid_parameter_value then ok := true; end;
  select count(*) into n from public.phones_list(co) x where x.id = pid and x.ready_missing = array['inicio automático'];
  reset role;
  r := r || ' | L14 teléfono sin preparar no se aprueba y la lista dice qué falta: ' || case when ok and n = 1
       and (select status from public.company_phones where id = pid) = 'pending' then 'ok' else 'FALLA' end;

  -- L15 ya preparado: se aprueba. Y el pedido de una app anterior (sin lista) se aprueba como siempre
  update public.company_phones set ready = listo where id = pid;
  set local role authenticated;
  perform public.phone_decide(pid, true, null);
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  e := public.phone_request(kb);
  reset role;
  select f.id into uid from public.company_phones f where f.phone_key = kb;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.phone_decide(uid, true, null);
  reset role;
  r := r || ' | L15 preparado se aprueba; el pedido de una app anterior sigue aprobándose: ' || case when
       (select count(*) from public.company_phones where phone_key in (k3, kb) and status = 'approved') = 2 then 'ok' else 'FALLA' end;

  -- L16 el latido pone al día la preparación del teléfono registrado
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, s, po, g3, now() - interval '1 hour', now() + interval '6 hours');
  set local role anon;
  perform public.guard_beat_ticket(tk3, gen_random_uuid(), now() - interval '2 minutes', 14.6, -90.5, 10::real, 60, false,
                                   listo || '{"notifications":false}'::jsonb, false, k3, '2811', null,
                                   'Xiaomi 23021RAA2Y', '13');
  reset role;
  r := r || ' | L16 el latido actualiza la preparación del teléfono registrado: ' || case when
       (select ready ->> 'notifications' from public.company_phones where id = pid) = 'false' then 'ok' else 'FALLA' end;

  -- L17 ficha del guarda: el administrador y el supervisor del sitio leen la versión; otra empresa y el guarda no
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_app_info(g3);
  reset role;
  ok := j ->> 'app_build' = '2811' and j ->> 'phone_model' = 'Xiaomi 23021RAA2Y' and j ->> 'android' = '13'
        and (select phone_model || '/' || android from public.guard_beats where guard_id = g3 order by happened_at desc limit 1) = 'Xiaomi 23021RAA2Y/13'
        and j -> 'missing' = '["avisos"]'::jsonb and j ->> 'phone_label' is not null;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  ok := ok and public.guard_app_info(g3) ->> 'app_build' = '2811';
  reset role;
  foreach uid in array array[adm2, g] loop
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin perform public.guard_app_info(g3); ok := false; exception when insufficient_privilege then null; end;
    reset role;
  end loop;
  r := r || ' | L17 la versión se lee en la ficha (admin y supervisor del sitio; nadie más): ' || case when ok then 'ok' else 'FALLA ' || coalesce(j::text, '') end;

  -- L18 el aviso ya se revisó y la app vuelve a dejar de funcionar ese día: se abre OTRO (no se pierde el rastro).
  -- L19 de paso: el teléfono lo dice la llave; lo que mande quien llama (k2) no cuenta.
  update public.alerts set reviewed_at = now() where guard_id = g and title = 'Sin señales · teléfono';
  set local role anon;
  j := public.guard_beat_ticket(tk, gen_random_uuid(), now() - interval '20 seconds', 14.6, -90.5, 10::real, 80, false, listo, false, k2, '2810',
                                now() - interval '8 minutes');
  reset role;
  select count(*) into n from public.alerts where guard_id = g and title = 'Sin señales · teléfono';
  r := r || ' | L18 tras revisarlo, otro cierre abre un aviso nuevo: ' || case when n = 2 and exists (
         select 1 from public.alerts a where a.guard_id = g and a.title = 'Sin señales · teléfono' and a.reviewed_at is null
            and a.detail not like '%(20 min)%' and a.detail like '%Sin funcionar de %') then 'ok' else 'FALLA ' || n end;
  r := r || ' | L19 el teléfono del latido es el de la llave, no el que diga quien llama: ' || case when
       (select phone_key from public.guard_beats where guard_id = g order by happened_at desc limit 1) = ka then 'ok' else 'FALLA' end;

  -- L20 el turno se termina en el servidor: contesta off_turn y no guarda nada: con eso el servicio se apaga solo
  update public.shifts set starts_at = now() - interval '3 hours', ends_at = now() - interval '2 hours' where guard_id = g3;
  select count(*) into n from public.guard_beats where guard_id = g3;
  set local role anon;
  j := public.guard_beat_ticket(tk3, gen_random_uuid(), now() - interval '10 seconds', 14.6, -90.5, 10::real, 60, false, listo, false, k3, '2811', null);
  reset role;
  r := r || ' | L20 fuera de turno contesta off_turn y no guarda la ubicación: ' || case when (j ->> 'off_turn')::boolean and not (j ->> 'stored')::boolean
       and (select count(*) from public.guard_beats where guard_id = g3) = n then 'ok' else 'FALLA ' || j::text end;

  -- L21 'on_post' dice si el guarda tiene el puesto recibido ahora: sí al recibirlo, no cuando el relevo lo recibe
  update public.shifts set starts_at = now() - interval '1 hour', ends_at = now() + interval '6 hours' where guard_id = g3;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g3, now() - interval '50 minutes');
  set local role anon;
  j := public.guard_beat_ticket(tk3, gen_random_uuid(), now() - interval '8 seconds', 14.6, -90.5, 10::real, 60, false, listo, false, k3, '2811', null);
  reset role;
  ok := (j ->> 'stored')::boolean and (j ->> 'on_post')::boolean;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '5 seconds');
  set local role anon;
  j := public.guard_beat_ticket(tk3, gen_random_uuid(), now() - interval '2 seconds', 14.6, -90.5, 10::real, 60, false, listo, false, k3, '2811', null);
  reset role;
  r := r || ' | L21 on_post: sí con el puesto recibido, no cuando el relevo lo recibe: ' || case when ok and (j ->> 'on_post') = 'false' then 'ok' else 'FALLA ' || j::text end;

  raise exception 'INFORME latido del servicio:%', r;
end $$;
