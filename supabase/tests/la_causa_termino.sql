-- La causa terminó (2026-12-21, caso real #324 de Seguridad Guatemala): cuando el teléfono vuelve, la escalera se congela,
-- se le pregunta al guarda, el teléfono pone su dato y solo pasa a caso si no coincide, se repite o el guarda no responde.
-- A1-A4 reproducen la falla: con el código anterior la alerta pasaba sola al administrador con el teléfono ya de vuelta.
-- Se deshace al final. Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

-- Un corte: p_min minutos sin latidos (cada corte con otra duración: la llave de la alerta lleva la hora en que empezó). Deja atrás lo anterior (como si fuera otro día) y devuelve la alerta que nace.
create function pg_temp.corte(g uuid, co uuid, s uuid, p_min int default 20) returns uuid language plpgsql as $f$
declare v uuid;
begin
  update public.alerts set case_state = 'closed' where guard_id = g and source = 'presence' and case_state <> 'closed';
  update public.alerts set created_at = now() - interval '2 hours' where guard_id = g and source = 'presence';
  update public.guard_beats set received_at = received_at - interval '3 hours' where guard_id = g;
  insert into public.guard_beats (id, guard_id, company_id, site_id, received_at, happened_at)
  values (gen_random_uuid(), g, co, s, now() - make_interval(mins => p_min), now() - make_interval(mins => p_min));
  update public.guard_presence set last_beat_at = now() - make_interval(mins => p_min) where guard_id = g;
  perform private.presence_tick();
  select a.id into v from public.alerts a
   where a.guard_id = g and a.source = 'presence' and a.title = 'Sin señales del guarda' and a.case_state <> 'closed'
   order by a.created_at desc limit 1;
  -- La alerta salió hace 16 minutos y nadie la atendió: a la escalera (15 min) ya le toca subirla.
  update public.alerts set created_at = now() - interval '16 minutes' where id = v;
  return v;
end $f$;

-- El teléfono vuelve: un latido por el camino real (private.guard_beat_store), con o sin el dato del teléfono.
create function pg_temp.vuelve(g uuid, p_power jsonb) returns jsonb language sql as $f$
  select private.guard_beat_store(g, gen_random_uuid(), now(), 14.6, -90.5, 10::real, 37, false,
    '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'::jsonb, false, null, '900', null, 'Xiaomi Prueba', '16', p_power) $f$;

-- Teléfono con la app y sesión viva (sin él, la alerta sube sola al nacer porque nadie la puede recibir).
create function pg_temp.phone(p_user uuid, p_co uuid) returns void language plpgsql as $f$
declare s uuid := gen_random_uuid();
begin
  insert into auth.sessions (id, user_id) values (s, p_user);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (p_user, p_co, 'ficha-' || s, s);
end $f$;

create function pg_temp.responde(g uuid, p_alert uuid, p_reason text, p_note text default null) returns jsonb language plpgsql as $f$
declare v jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  v := public.guard_return_answer(p_alert, p_reason, p_note, now());
  reset role;
  return v;
end $f$;

-- La comparación con un motivo que sí cubre todo el corte.
create function pg_temp.chk(g text, p text, b int) returns text language plpgsql as $f$
begin
  return private.return_check(g, p, b, now() - interval '20 minutes', now(), now() - interval '19 minutes', now() - interval '1 minute');
end $f$;

do $$
declare
  mon uuid := gen_random_uuid(); quien uuid; solo boolean; cod text;
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  r text := ''; uid uuid; al uuid; al0 uuid; j jsonb; n int;
  apagado jsonb := jsonb_build_object('v', 1, 'reason', 'apagado_a_mano', 'from', now() - interval '19 minutes', 'to', now() - interval '1 minute', 'battery', 37);
  sin_bat jsonb := jsonb_build_object('v', 1, 'reason', 'sin_bateria', 'from', now() - interval '19 minutes', 'to', now() - interval '1 minute', 'battery', 2);
  c1 uuid; c2 uuid; k text; ti text; fila public.alerts%rowtype;
begin
  insert into public.companies (id, name) values (co, 'Empresa Causa');
  insert into public.company_alert_engine (company_id, new_engine) values (co, true)
  on conflict (company_id) do update set new_engine = true;
  foreach uid in array array[adm, sup, g, g2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin Causa', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Sup Causa', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Causa', null, 'causa1'),
    (g2, co, 'guard', 'Guarda Viejo', null, 'causa2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio Causa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  perform pg_temp.phone(sup, co);
  perform pg_temp.phone(adm, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (po, co, s, 'Garita Causa');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co, s, g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g, now() - interval '1 hour');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (g, co, s, now(), now(), 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}');

  -- ===== A. El caso #324: el teléfono vuelve y a la escalera ya le tocaba subir =====
  al := pg_temp.corte(g, co, s);
  r := pg_temp.t(r, 'A0 sale "Sin señales", abierta y sin número (la alerta no está mal)',
    al is not null and (select private.alert_status(a) = 'nueva' and a.case_state = 'open' and a.case_no is null from public.alerts a where a.id = al));
  j := pg_temp.vuelve(g, sin_bat);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'A1 [falla #324] el teléfono volvió: la escalera NO la pasa al administrador',
    (select a.case_state = 'open' and a.escalated_at is null from public.alerts a where a.id = al));
  r := pg_temp.t(r, 'A2 [falla #324] no recibe número de caso', (select a.case_no is null from public.alerts a where a.id = al));
  r := pg_temp.t(r, 'A3 [falla #324] al administrador y a monitoreo no les llega nada',
    not exists (select 1 from public.push_outbox o where o.company_id = co and o.dedupe_key like 'case_auto:' || al || '%'));
  r := pg_temp.t(r, 'A4 queda gris "volvió sola": no cuenta para el supervisor ni para el administrador',
    (select private.alert_status(a) = 'volvio_sola' and private.alert_status_color(a) = 'gris' and private.alert_cause_over(a)
       from public.alerts a where a.id = al)
    and coalesce((select sum(numero) from private.alert_counts(co, 'supervisor', sup)), 0) = 0
    and coalesce((select sum(numero) from private.alert_counts(co, 'admin', adm)), 0) = 0);
  r := pg_temp.t(r, 'A5 el texto dice desde cuándo, hasta cuándo y cuánto duró (no cambia con cada latido)',
    (select a.detail like 'Sitio Causa: Guarda Causa · sin señal de % a % (20 min) · volvió sola.' from public.alerts a where a.id = al));
  j := pg_temp.vuelve(g, '{"v":1}');
  r := pg_temp.t(r, 'A5b otro latido no cambia el texto ni la hora en que volvió',
    (select a.detail like '%(20 min) · volvió sola.' and a.cause_ended_at = now() from public.alerts a where a.id = al)
    and (select count(*) = 1 from public.alert_returns x where x.alert_id = al));
  r := pg_temp.t(r, 'A6 al guarda se le pregunta una vez, con aviso al teléfono y plazo de 10 minutos',
    (select count(*) = 1 from public.push_outbox o where o.user_id = g and o.kind = 'que_paso')
    and (select x.ask_until = now() + interval '10 minutes' from public.alert_returns x where x.alert_id = al));
  r := pg_temp.t(r, 'A7 el dato del teléfono queda anotado (motivo, batería, modelo, versión)',
    (select x.phone_reason = 'sin_bateria' and x.phone_battery = 2 and x.phone_model = 'Xiaomi Prueba' and x.phone_build = '900'
       from public.alert_returns x where x.alert_id = al));
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.guard_return_pending();
  reset role;
  r := pg_temp.t(r, 'A8 el guarda ve su pregunta pendiente', jsonb_array_length(j) = 1 and (j -> 0 ->> 'alert_id')::uuid = al);
  -- la alarma que se repite tampoco la toca (aunque fuera roja)
  update public.alerts set severity = 'red', created_at = now() - interval '40 minutes' where id = al;
  delete from public.push_outbox where company_id = co and kind = 'alert';
  n := private.alarm_repeat_tick();
  r := pg_temp.t(r, 'A9 congelada no vuelve a sonar aunque sea roja',
    not exists (select 1 from public.push_outbox o where o.company_id = co and o.kind = 'alert'));
  update public.alerts set severity = 'orange', created_at = now() - interval '16 minutes' where id = al;

  -- ===== B. El guarda responde y coincide con el teléfono: se cierra sola, sin número =====
  j := pg_temp.responde(g, al, 'sin_bateria');
  r := pg_temp.t(r, 'B1 coincide: cerrada por el sistema, sin número, sin falta y sin pasar al administrador',
    j ->> 'verdict' = 'coincide'
    and (select a.case_state = 'closed' and a.closed_role = 'system' and a.case_no is null and a.case_outcome = 'justified'
                and a.escalated_at is null and a.fault_type is null
           from public.alerts a where a.id = al));
  r := pg_temp.t(r, 'B2 la nota dice lo que dijo el guarda junto a lo que registró el teléfono',
    (select a.review_note like 'Resuelta sola: sin señal de %El guarda dijo: se quedó sin batería.%El teléfono registró: se quedó sin batería, de % a %, batería 2 %. Coincide.'
       from public.alerts a where a.id = al));
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'B3 responder dos veces no cambia nada (idempotente)',
    j ->> 'already' = 'true' and (select x.guard_reason = 'sin_bateria' from public.alert_returns x where x.alert_id = al));
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.alert_return_info(al);
  reset role;
  r := pg_temp.t(r, 'B4 el supervisor ve en la tarjeta la duración, la respuesta y el dato del teléfono',
    j ->> 'state' = 'coincide' and (j ->> 'minutes')::int = 20 and j -> 'guard' ->> 'label' = 'se quedó sin batería'
    and j -> 'phone' ->> 'reason' = 'sin_bateria' and (j ->> 'mismatch')::boolean = false);
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.alert_return_info(al);
  reset role;
  r := pg_temp.t(r, 'B5 otro guarda no ve nada de esa alerta', j is null);
  al0 := al;

  -- ===== C. No coincide: pasa a caso con número =====
  al := pg_temp.corte(g, co, s, 21);
  j := pg_temp.vuelve(g, apagado);
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'C1 dijo "sin cobertura" y el teléfono registró "apagado a mano": Revisar, pasa al administrador con número',
    j ->> 'verdict' = 'revisar'
    and (select a.case_state = 'escalated' and a.case_no is not null and not private.alert_cause_over(a) from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.author_role = 'system' and m.body like 'Revisar: lo que dijo el guarda no coincide%'));
  perform private.alert_cause_resume(al);
  r := pg_temp.t(r, 'C2 si la señal se pierde otra vez, el caso sigue abierto y se reactiva; lo preguntado y respondido queda guardado',
    (select a.case_state = 'escalated' and a.cause_ended_at is null and private.alert_status(a) = 'nueva' from public.alerts a where a.id = al)
    and (select x.verdict = 'revisar' and x.guard_reason = 'sin_cobertura' and x.superseded_at is not null from public.alert_returns x where x.alert_id = al));

  -- ===== D. El guarda no responde: la escalera se descongela =====
  al := pg_temp.corte(g, co, s, 22);
  j := pg_temp.vuelve(g, sin_bat);
  delete from public.push_outbox where company_id = co and kind = 'alert';
  n := private.alert_return_tick();
  r := pg_temp.t(r, 'D1 dentro del plazo sigue congelada',
    (select private.alert_cause_over(a) from public.alerts a where a.id = al)
    and not exists (select 1 from public.push_outbox o where o.company_id = co and o.kind = 'alert'));
  update public.alert_returns set ask_until = now() - interval '1 second' where alert_id = al;
  n := private.alert_return_tick();
  r := pg_temp.t(r, 'D2 venció el plazo: ya no está congelada, vuelve a contar y le suena al supervisor "el guarda no responde"',
    (select not private.alert_cause_over(a) and private.alert_status(a) = 'nueva' and a.cause_ended_at is not null
       from public.alerts a where a.id = al)
    and exists (select 1 from public.push_outbox o where o.user_id = sup and o.kind = 'alert' and o.title like '%El guarda no responde%'));
  n := private.alert_return_tick();
  r := pg_temp.t(r, 'D3 no vuelve a sonar por lo mismo en la siguiente vuelta',
    (select count(*) = 1 from public.push_outbox o where o.user_id = sup and o.kind = 'alert' and o.title like '%El guarda no responde%'));
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D4 y la escalera sigue: pasa al administrador con número',
    (select a.case_state = 'escalated' and a.case_no is not null from public.alerts a where a.id = al));
  -- Responde tarde y coincide, pero ya van 3 en 7 días: queda como caso "se repite"
  j := pg_temp.responde(g, al, 'sin_bateria');
  r := pg_temp.t(r, 'D5 tercera vez en 7 días: aunque coincida queda como caso "se repite" para el administrador',
    j ->> 'verdict' = 'repetido'
    and (select a.case_state = 'escalated' from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like 'Se repite: 3 veces sin señal en 7 días%'));

  -- ===== E. Después de la tercera, ninguna se esconde =====
  c1 := al;
  delete from public.push_outbox where company_id = co;
  -- corte() cierra lo anterior: aquí el caso "se repite" tiene que seguir abierto (de otro día, con su dueño).
  al := pg_temp.corte(g, co, s, 23);
  update public.alerts set case_state = 'escalated', reviewed_at = null, review_outcome = null, closed_at = null where id = c1;
  j := pg_temp.vuelve(g, sin_bat || jsonb_build_object('from', now() - interval '22 minutes'));
  j := pg_temp.responde(g, al, 'sin_bateria');
  r := pg_temp.t(r, 'E1 la cuarta, con el caso "se repite" abierto: se suma a ese caso (contador, nota y aviso) y no abre otro',
    j ->> 'verdict' = 'repetido'
    and (select a.repeat_count = 1 and a.case_state = 'escalated' from public.alerts a where a.id = c1)
    and exists (select 1 from public.alert_messages m where m.alert_id = c1 and m.body like 'Se repitió otra vez: 4 veces%')
    and exists (select 1 from public.push_outbox o where o.user_id = adm and o.title like '%Se repitió otra vez%')
    and (select a.case_state = 'closed' and a.case_no is null and a.related_alert_id = c1 and a.review_note like 'Se sumó al caso #%' from public.alerts a where a.id = al));
  al := pg_temp.corte(g, co, s, 26);   -- cierra el caso anterior
  j := pg_temp.vuelve(g, sin_bat || jsonb_build_object('from', now() - interval '25 minutes'));
  j := pg_temp.responde(g, al, 'sin_bateria');
  r := pg_temp.t(r, 'E2 la quinta, con ese caso ya cerrado: abre otro con número',
    j ->> 'verdict' = 'repetido' and (select a.case_state = 'escalated' and a.case_no is not null from public.alerts a where a.id = al));

  -- ===== F. El teléfono nunca exonera solo =====
  al := pg_temp.corte(g, co, s, 24);
  delete from public.push_outbox where company_id = co and kind = 'que_paso';
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'app_cerrada', 'from', now() - interval '23 minutes'));
  r := pg_temp.t(r, 'F1 la app se cerró: no se cierra la alerta, se le pregunta al guarda y no dice que no es su falla',
    (select a.case_state = 'open' from public.alerts a where a.id = al)
    and exists (select 1 from public.push_outbox o where o.user_id = g and o.kind = 'que_paso')
    and not exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like '%no es falla%'));
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'F2 y conteste lo que conteste, queda para que lo revise una persona',
    j ->> 'verdict' = 'sin_comprobar' and (select a.case_state = 'escalated' and a.case_no is not null from public.alerts a where a.id = al));
  al := pg_temp.corte(g, co, s, 55);
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'apagado_a_mano', 'from', now() - interval '2 minutes', 'to', now() - interval '1 minute', 'battery', 60));
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'F3 55 min de corte y apagado solo el último minuto (modo avión y reinicio): Revisar, no coincide',
    j ->> 'verdict' = 'revisar' and (select a.case_state = 'escalated' from public.alerts a where a.id = al));
  al := pg_temp.corte(g, co, s, 56);
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'apagado_a_mano', 'from', now() - interval '55 minutes', 'to', now() - interval '53 minutes', 'battery', 60));
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'F4 apagado solo los primeros 2 min de 56 (encendió y siguió sin reportar): Revisar', j ->> 'verdict' = 'revisar');
  al := pg_temp.corte(g, co, s, 27);
  j := pg_temp.vuelve(g, '{"v":1}');
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'F5 sin dato del teléfono: "sin comprobar" y queda para revisar, nunca "coincide"',
    j ->> 'verdict' = 'sin_comprobar'
    and (select a.case_state = 'escalated' and a.case_no is not null from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like 'Sin comprobar:%Sin dato del teléfono.%'));
  al := pg_temp.corte(g, co, s, 28);
  j := pg_temp.vuelve(g, null);
  r := pg_temp.t(r, 'F6 un teléfono con la app nueva que esta vez no manda su dato no pasa por "app anterior": se le pregunta',
    (select x.asked_at is not null from public.alert_returns x where x.alert_id = al));
  j := pg_temp.responde(g, al, 'apagado');
  -- entregar el puesto no borra la pregunta ni el caso
  al := pg_temp.corte(g, co, s, 29);
  j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '28 minutes'));
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'delivery', g, now());
  r := pg_temp.t(r, 'F7a el guarda ya entregó el puesto', private.guard_duty_now(g) is null);
  n := private.presence_tick();
  r := pg_temp.t(r, 'F7 entregar el puesto sin contestar no cierra la alerta', (select a.case_state = 'open' and a.reviewed_at is null from public.alerts a where a.id = al));
  update public.alert_returns set ask_until = now() - interval '1 second' where alert_id = al;
  n := private.presence_tick();
  r := pg_temp.t(r, 'F8 y al vencer el plazo sube igual como "el guarda no responde"',
    exists (select 1 from public.push_outbox o where o.user_id = sup and o.title like '%El guarda no responde%' and o.dedupe_key like 'alert_ring:' || al || '%'));
  delete from public.post_handovers where actor_id = g and kind = 'delivery';
  delete from public.guard_beats where guard_id = g and power is not null;   -- G: nunca mandó el dato

  -- ===== G. App anterior (no manda su dato): congelada, sin pregunta, se cierra al reportar con regularidad =====
  al := pg_temp.corte(g, co, s, 25);
  delete from public.push_outbox where company_id = co and kind = 'que_paso';
  j := pg_temp.vuelve(g, null);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'G1 app anterior: también se congela, pero no se le pregunta',
    (select private.alert_cause_over(a) and a.case_state = 'open' from public.alerts a where a.id = al)
    and not exists (select 1 from public.push_outbox o where o.user_id = g and o.kind = 'que_paso')
    and (select x.asked_at is null from public.alert_returns x where x.alert_id = al));
  -- G2: la señal se pierde otra vez antes de cerrarse
  update public.guard_presence set last_beat_at = now() - interval '30 minutes' where guard_id = g;
  n := private.presence_tick();
  r := pg_temp.t(r, 'G2 si la señal se pierde otra vez, deja de estar congelada y es la misma alerta',
    (select not private.alert_cause_over(a) and a.cause_ended_at is null and a.case_state = 'open'
            and a.detail like '%sin reporte desde las%' from public.alerts a where a.id = al)
    and (select count(*) = 1 from public.alert_returns x where x.alert_id = al and x.superseded_at is not null)
    and (select count(*) = 1 from public.alerts a where a.guard_id = g and a.source = 'presence' and a.case_state <> 'closed'));
  j := pg_temp.vuelve(g, null);
  insert into public.guard_beats (id, guard_id, company_id, site_id, received_at, happened_at)
  select gen_random_uuid(), g, co, s, now() - make_interval(mins => m), now() - make_interval(mins => m) from unnest(array[3, 6]) m;
  n := private.presence_tick();
  r := pg_temp.t(r, 'G3 con latidos regulares se cierra sola, sin número',
    (select a.case_state = 'closed' and a.closed_role = 'system' and a.case_no is null
            and a.review_note like 'Resuelta sola: sin señal de %' from public.alerts a where a.id = al));

  -- ===== H. Guarda sin ubicación: se cierra sola por el mismo camino, con su duración =====
  update public.alerts set case_state = 'closed' where guard_id = g and source = 'presence' and case_state <> 'closed';
  update public.alerts set created_at = now() - interval '2 hours' where guard_id = g and source = 'presence';
  update public.guard_presence set no_gps_since = now() - interval '5 minutes', last_beat_at = now() where guard_id = g;
  n := private.presence_tick();
  select a.id into al from public.alerts a where a.guard_id = g and a.title = 'Guarda sin ubicación' and a.case_state <> 'closed';
  update public.guard_presence set no_gps_since = null where guard_id = g;
  n := private.presence_tick();
  r := pg_temp.t(r, 'H1 "Guarda sin ubicación": al reactivar se cierra sola, con desde y hasta, sin pregunta',
    al is not null
    and (select a.case_state = 'closed' and a.cause_ended_at is not null and a.review_note like 'Resuelta sola: sin ubicación de % a %' from public.alerts a where a.id = al)
    and (select x.verdict = 'sin_pregunta' from public.alert_returns x where x.alert_id = al));

  -- ===== I. La regla de comparación =====
  r := pg_temp.t(r, 'I1 qué coincide y qué no',
    pg_temp.chk('apagado', 'apagado_a_mano', 50) = 'a_mano' and pg_temp.chk('apagado', 'sin_bateria', 2) = 'coincide' and pg_temp.chk('apagado', 'apagado_brusco', 50) = 'sin_comprobar'
    and pg_temp.chk('sin_bateria', 'sin_bateria', 2) = 'coincide' and pg_temp.chk('sin_bateria', 'apagado_brusco', 8) = 'sin_comprobar'
    and pg_temp.chk('sin_bateria', 'apagado_brusco', 60) = 'revisar' and pg_temp.chk('sin_bateria', 'apagado_a_mano', 60) = 'revisar'
    and pg_temp.chk('sin_cobertura', 'sin_internet', 50) = 'coincide' and pg_temp.chk('sin_cobertura', 'modo_avion', 50) = 'revisar'
    and pg_temp.chk('sin_cobertura', 'apagado_a_mano', 50) = 'revisar' and pg_temp.chk('otro', 'sin_internet', 50) = 'revisar'
    and pg_temp.chk('sin_cobertura', null, null) = 'sin_comprobar' and pg_temp.chk('otro', 'app_cerrada', 50) = 'revisar'
    and pg_temp.chk('apagado', 'app_cerrada', 50) = 'revisar' and pg_temp.chk('sin_cobertura', 'modo_avion', 50) = 'revisar'
    and not exists (select 1 from unnest(array['apagado','sin_bateria','sin_cobertura','otro']) x, unnest(array['app_cerrada','apagado_brusco','modo_avion']) y
                     where pg_temp.chk(x, y, 3) = 'coincide'));
  r := pg_temp.t(r, 'I2 "otro" exige que el guarda escriba qué pasó',
    (select count(*) = 0 from public.alert_returns x where x.guard_reason = 'otro'));
  begin
    j := pg_temp.responde(g, al0, 'otro', '  ');
    r := pg_temp.t(r, 'I3 "otro" sin texto se rechaza', false);
  exception when sqlstate '22023' then
    reset role;
    r := pg_temp.t(r, 'I3 "otro" sin texto se rechaza', true);
  end;
  r := pg_temp.t(r, 'I4 lo que manda el teléfono se limpia: motivo desconocido o corte del futuro no cuentan',
    private.power_clean('{"reason":"otra_cosa","from":"2026-01-01T00:00:00Z"}', now()) = '{"v":1}'
    and private.power_clean(jsonb_build_object('reason', 'sin_internet', 'from', now() + interval '1 hour'), now()) = '{"v":1}'
    and private.power_clean(null, now()) is null
    and private.power_clean(jsonb_build_object('reason', 'sin_internet', 'from', now() - interval '9 minutes', 'fails', 4, 'battery', 250), now())
        = jsonb_build_object('v', 1, 'reason', 'sin_internet', 'from', now() - interval '9 minutes', 'fails', 4));

  -- ===== J. Una sola función por nombre (los APK que no mandan p_power siguen entrando) =====
  r := pg_temp.t(r, 'J1 guard_beat_ticket y guard_beat_store existen una sola vez',
    (select count(*) = 1 from pg_proc p join pg_namespace x on x.oid = p.pronamespace where x.nspname = 'public' and p.proname = 'guard_beat_ticket')
    and (select count(*) = 1 from pg_proc p join pg_namespace x on x.oid = p.pronamespace where x.nspname = 'private' and p.proname = 'guard_beat_store'));

  -- Otro guarda sigue en el puesto: aquí se prueba la alerta de este guarda. Si quedara vacío sería "Puesto sin guarda" (R19).
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = po;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, po, 'reception', g2, now() - interval '1 hour');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, battery_pct, inside_site, perms)
  values (g2, co, s, now(), now(), 14.6, -90.5, 80, true, '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}')
  on conflict (guard_id) do update set last_beat_at = now(), inside_site = true;
  -- ===== K. La causa que vuelve reactiva la alerta, aunque la tenga el administrador (las tres causas) =====
  insert into auth.sessions (id, user_id) select gen_random_uuid(), adm;
  foreach k in array array['silent', 'outside', 'gps'] loop
    update public.alerts set case_state = 'closed' where guard_id = g and source = 'presence' and case_state <> 'closed';
    update public.alerts set created_at = now() - interval '2 hours' where guard_id = g and source = 'presence';
    delete from public.alert_returns where guard_id = g;
    if k = 'silent' then al := pg_temp.corte(g, co, s, 30);
    else
      update public.guard_presence set last_beat_at = now(), no_gps_since = case when k = 'gps' then now() - interval '35 minutes' end,
        outside_since = case when k = 'outside' then now() - interval '35 minutes' end, distance_m = 2000 where guard_id = g;
      n := private.presence_tick();
    end if;
    select t.title into ti from private.presence_rule(k, s) t;
    select a.id into al from public.alerts a where a.guard_id = g and a.title = ti and a.case_state <> 'closed';
    update public.alerts set case_state = 'escalated', escalated_auto = false, escalated_at = now(), escalated_name = 'Sup Causa' where id = al;
    if k = 'silent' then
      j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '29 minutes'));
      j := pg_temp.responde(g, al, 'apagado');
    else
      update public.guard_presence set no_gps_since = null, outside_since = null where guard_id = g;
      n := private.presence_tick();
    end if;
    r := pg_temp.t(r, 'K1 ' || k || ': pasada a mano y la causa terminó: sigue abierta y contando para el administrador',
      (select a.case_state = 'escalated' and private.alert_status(a) <> 'volvio_sola' from public.alerts a where a.id = al)
      and coalesce((select sum(numero) from private.alert_counts(co, 'admin', adm)), 0) >= 1);
    delete from public.push_outbox where company_id = co;
    update public.guard_presence set last_beat_at = case when k = 'silent' then now() - interval '31 minutes' else now() end,
      no_gps_since = case when k = 'gps' then now() - interval '25 minutes' end,
      outside_since = case when k = 'outside' then now() - interval '25 minutes' end where guard_id = g;
    n := private.presence_tick();
    r := pg_temp.t(r, 'K2 ' || k || ': vuelve a pasar: misma alerta, activa, y le suena al administrador',
      (select private.alert_status(a) = 'nueva' and a.cause_ended_at is null from public.alerts a where a.id = al)
      and exists (select 1 from public.push_outbox o where o.user_id = adm and o.kind = 'alert' and o.title like '%Volvió a pasar%')
      and (select count(*) = 1 from public.alerts a where a.guard_id = g and a.title = ti and a.case_state <> 'closed'));
    n := private.presence_tick();
    r := pg_temp.t(r, 'K3 ' || k || ': no vuelve a sonar por lo mismo en la siguiente vuelta',
      (select count(*) = 1 from public.push_outbox o where o.user_id = adm and o.title like '%Volvió a pasar%'));
  end loop;
  update public.guard_presence set no_gps_since = null, outside_since = null, last_beat_at = now() where guard_id = g;
  delete from public.alert_returns where guard_id = g;

  -- K4: había subido sola, el teléfono estuvo de vuelta 2 latidos (la vieron en gris) y se volvió a ir sin que el guarda
  -- contestara. No queda otro escalón que avise: suena. (Un solo latido suelto no suena: despertar_guarda.sql W5b y W6.)
  update public.alerts set created_at = now() - interval '2 hours' where guard_id = g and source = 'presence';
  al := pg_temp.corte(g, co, s, 33);
  update public.alerts set case_state = 'escalated', escalated_auto = true, escalated_at = now(), escalated_name = 'Sistema' where id = al;
  j := pg_temp.vuelve(g, apagado);
  j := pg_temp.vuelve(g, '{"v": 1}');
  delete from public.push_outbox where company_id = co;
  update public.guard_presence set last_beat_at = now() - interval '18 minutes' where guard_id = g;
  n := private.presence_tick();
  r := pg_temp.t(r, 'K4 ya había subido, volvió de verdad y se fue otra vez: activa y suena una vez',
    (select a.cause_ended_at is null and not a.cause_hold from public.alerts a where a.id = al)
    and (select count(*) = 1 from public.push_outbox o where o.user_id = adm and o.title like '%Volvió a pasar%'));
  update public.guard_presence set last_beat_at = now() where guard_id = g;
  delete from public.alert_returns where guard_id = g;

  -- ===== M. La subió el RELOJ y ya la tiene el administrador: la señal que vuelve y la respuesta del guarda no la cierran =====
  foreach k in array array['silent', 'outside', 'gps'] loop
    update public.alerts set case_state = 'closed' where guard_id = g and source = 'presence' and case_state <> 'closed';
    update public.alerts set created_at = now() - interval '2 hours' where guard_id = g and source = 'presence';
    delete from public.alert_returns where guard_id = g;
    if k = 'silent' then al := pg_temp.corte(g, co, s, 54);
    else
      update public.guard_presence set last_beat_at = now(), no_gps_since = case when k = 'gps' then now() - interval '54 minutes' end,
        outside_since = case when k = 'outside' then now() - interval '54 minutes' end, distance_m = 2000 where guard_id = g;
      n := private.presence_tick();
    end if;
    select t.title into ti from private.presence_rule(k, s) t;
    select a.id into al from public.alerts a where a.guard_id = g and a.title = ti and a.case_state <> 'closed';
    update public.alerts set created_at = now() - interval '16 minutes' where id = al;
    n := private.case_escalate_tick();
    r := pg_temp.t(r, 'M0 ' || k || ': nadie la atendió: el reloj la sube con número',
      (select a.case_state = 'escalated' and a.escalated_auto and a.case_no is not null from public.alerts a where a.id = al));
    if k = 'silent' then
      -- Datos móviles apagados a mano se ven igual que no tener cobertura: el guarda y el teléfono "coinciden".
      j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'sin_internet', 'from', now() - interval '53 minutes', 'battery', 60, 'fails', 18));
      j := pg_temp.responde(g, al, 'sin_cobertura');
      r := pg_temp.t(r, 'M1 silent: se le preguntó igual, coincide, y las dos versiones quedan en el caso',
        j ->> 'verdict' = 'coincide'
        and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like '%El guarda dijo:%El teléfono registró:%'));
    else
      update public.guard_presence set no_gps_since = null, outside_since = null where guard_id = g;
      n := private.presence_tick();
    end if;
    n := private.presence_tick();
    r := pg_temp.t(r, 'M2 ' || k || ': sigue abierta, con su número y contando para el administrador: solo la cierra una persona',
      (select a.case_state = 'escalated' and a.reviewed_at is null and a.case_no is not null
              and private.alert_status(a) not in ('volvio_sola', 'cerrada') from public.alerts a where a.id = al)
      and coalesce((select sum(numero) from private.alert_counts(co, 'admin', adm)), 0) >= 1);
  end loop;
  -- Entregar el puesto tampoco la cierra: private.alert_return_holds pregunta a la misma dueña (F7).
  update public.guard_presence set no_gps_since = null, outside_since = null, last_beat_at = now() where guard_id = g;
  delete from public.alert_returns where guard_id = g;

  -- ===== L. El supervisor sí respondió ("Lo llamo ahora", "Voy en camino"): al volver la señal, su plazo no la sube =====
  foreach k in array array['tomada', 'en_camino', 'en_sitio'] loop
    al := pg_temp.corte(g, co, s, 6 + length(k));
    update public.alerts set attend_state = k, attend_by = sup, attend_name = 'Sup Causa', attend_since = now() - interval '12 minutes',
      attend_eta = now() + interval '1 minute', first_response_at = now() - interval '12 minutes' where id = al;
    j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - make_interval(mins => 5 + length(k))));
    update public.alerts set attend_eta = now() - interval '1 second' where id = al;
    delete from public.push_outbox where company_id = co;
    n := private.attend_tick();
    r := pg_temp.t(r, 'L1 ' || k || ': vence el plazo con la causa terminada: no pasa a rojo, ni al administrador, ni recibe número',
      (select a.case_state = 'open' and a.case_no is null and a.severity = 'orange' and a.attend_state = k from public.alerts a where a.id = al)
      and not exists (select 1 from public.push_outbox o where o.company_id = co));
    if k = 'tomada' then
      update public.alert_returns set ask_until = now() - interval '1 second' where alert_id = al;
      n := private.alert_return_tick(); n := private.attend_tick();
      r := pg_temp.t(r, 'L2 si el guarda no contesta, el plazo vencido vuelve a contar y sube',
        (select a.case_state = 'escalated' and a.attend_state = 'tarde' from public.alerts a where a.id = al));
    end if;
    delete from public.alert_returns where guard_id = g;
  end loop;
  al := pg_temp.corte(g, co, s, 50);
  j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '49 minutes'));
  r := pg_temp.t(r, 'L3 la dueña de subir se niega con la causa terminada, la llame quien la llame',
    private.alert_auto_escalate(al, 'x', 'x', 'x') = false and (select a.case_state = 'open' from public.alerts a where a.id = al));

  -- ===== N. Apagado A MANO en turno (Isaac, 2026-12-22): nunca se cierra sola, lo decide el administrador =====
  delete from public.alert_returns where guard_id = g;
  al := pg_temp.corte(g, co, s, 17);
  delete from public.push_outbox where company_id = co;
  j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '16 minutes'));
  r := pg_temp.t(r, 'N0 mientras se espera la respuesta: gris para todos y no cuenta, igual para supervisor y administrador',
    (select private.alert_status(a) = 'volvio_sola' and private.alert_status_color(a) = 'gris' from public.alerts a where a.id = al)
    and coalesce((select sum(numero) from private.alert_counts(co, 'supervisor', sup)), 0)
      = coalesce((select sum(numero) from private.alert_counts(co, 'admin', adm)), 0));
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'N1 el guarda admite "se apagó": NO se cierra sola, va al administrador con número y dice que decida si es falta',
    j ->> 'verdict' = 'a_mano'
    and (select a.case_state = 'escalated' and a.case_no is not null and a.reviewed_at is null and a.fault_type is null from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like 'A mano:%Decida si es falta%')
    and exists (select 1 from public.push_outbox o where o.user_id = adm and o.title like '%Cortado a mano%'));
  n := private.presence_tick();
  r := pg_temp.t(r, 'N2 ni el reloj ni los latidos regulares la cierran después', (select a.case_state = 'escalated' and a.reviewed_at is null from public.alerts a where a.id = al));
  -- No contesta
  delete from public.alert_returns where guard_id = g;
  al := pg_temp.corte(g, co, s, 19);
  update public.alerts set created_at = now() where id = al;   -- a la escalera todavía no le toca
  j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '18 minutes'));
  update public.alert_returns set ask_until = now() - interval '1 second' where alert_id = al;
  delete from public.push_outbox where company_id = co;
  n := private.alert_return_tick();
  r := pg_temp.t(r, 'N3 no contesta: le suena al supervisor para que lo llame y pasa de una vez al administrador con número',
    (select a.case_state = 'escalated' and a.case_no is not null from public.alerts a where a.id = al)
    and exists (select 1 from public.push_outbox o where o.user_id = sup and o.title like '%El guarda no responde%')
    and (select count(*) = 1 from public.push_outbox o where o.user_id = adm and o.kind = 'alert'));
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'N4 y si contesta tarde "se apagó", sigue siendo del administrador',
    j ->> 'verdict' = 'a_mano' and (select a.case_state = 'escalated' and a.reviewed_at is null from public.alerts a where a.id = al));
  -- Lo apagó, volvió, se cortó otra vez y ese segundo corte sí coincide
  delete from public.alert_returns where guard_id = g;
  al := pg_temp.corte(g, co, s, 18);
  j := pg_temp.vuelve(g, apagado || jsonb_build_object('from', now() - interval '17 minutes'));
  perform private.alert_cause_resume(al);
  perform private.alert_cause_end(al, now() - interval '8 minutes', now());
  update public.alert_returns set can_ask = true, asked_at = now(), ask_until = now() + interval '5 minutes', phone_at = now(),
    phone_reason = 'sin_internet', phone_from = now() - interval '8 minutes' where alert_id = al and superseded_at is null;
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'N5 un segundo corte que sí coincide no borra que antes lo apagaron a mano: también la decide el administrador',
    j ->> 'verdict' = 'a_mano' and (select a.case_state = 'escalated' and a.reviewed_at is null from public.alerts a where a.id = al));

  -- Modo avión, o datos y Wi-Fi apagados: también son a mano, diga lo que diga el guarda
  foreach k in array array['modo_avion', 'datos_apagados'] loop
    delete from public.alert_returns where guard_id = g;
    al := pg_temp.corte(g, co, s, 34 + length(k));
    j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', k, 'from', now() - interval '20 minutes', 'to', now() - interval '1 minute', 'battery', 60));
    j := pg_temp.responde(g, al, case when k = 'modo_avion' then 'otro' else 'sin_cobertura' end, 'Lo puse para ahorrar');
    r := pg_temp.t(r, 'N6 ' || k || ': queda el motivo del teléfono y va al administrador con número, nunca se cierra sola',
      j ->> 'verdict' = case when k = 'modo_avion' then 'a_mano' else 'revisar' end
      and (select x.phone_reason = k from public.alert_returns x where x.alert_id = al)
      and (select a.case_state = 'escalated' and a.case_no is not null and a.reviewed_at is null from public.alerts a where a.id = al));
  end loop;
  -- Datos apagados con el Wi-Fi encendido y sin red: ni acusa ni se cierra sola
  delete from public.alert_returns where guard_id = g;
  al := pg_temp.corte(g, co, s, 41);
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'sin_datos', 'from', now() - interval '40 minutes', 'battery', 60, 'fails', 9));
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'N8 solo los datos apagados + "no había señal": sin comprobar, queda para una persona y lo dice  [' || coalesce(j ->> 'verdict', 'nada') || ']',
    j ->> 'verdict' = 'sin_comprobar' and not private.alert_cut_by_hand(al)
    and (select a.case_state = 'escalated' and a.reviewed_at is null from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like '%datos móviles apagados%'));
  r := pg_temp.t(r, 'N9 quien dice "se apagó" con el teléfono encendido y sin datos: no coincide', pg_temp.chk('apagado', 'sin_datos', 50) = 'revisar');

  -- ===== P. Un corte a mano SOLO lo cierra el administrador: en pausa, sin respuesta y ya subida (revisión del PR 193, F1) =====
  insert into auth.users (id, email) values (mon, 'mon.causa@example.com');
  insert into public.profiles (id, role, full_name, active, company_id, email) values (mon, 'monitoreo', 'Mon Causa', true, co, 'mon.causa@example.com')
    on conflict (id) do update set role = 'monitoreo', full_name = 'Mon Causa', active = true, company_id = co;
  foreach k in array array['pausa', 'sin respuesta', 'subida'] loop
    delete from public.alert_returns where guard_id = g;
    -- Lo que justifica una persona vale 30 min: se envejece para que salga una alerta nueva.
    update public.alerts set closed_at = now() - interval '2 hours', reviewed_at = now() - interval '2 hours' where guard_id = g and closed_at is not null;
    al := pg_temp.corte(g, co, s, case k when 'pausa' then 52 when 'subida' then 57 else 58 end);
    j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'modo_avion', 'from', now() - make_interval(mins => case k when 'pausa' then 51 when 'subida' then 56 else 57 end), 'to', now(), 'battery', 60));
    if k = 'subida' then j := pg_temp.responde(g, al, 'otro', 'Lo puse un rato'); end if;
    if k = 'sin respuesta' then
      update public.alert_returns set ask_until = now() - interval '1 second' where alert_id = al;
      n := private.alert_return_tick();
    end if;
    foreach quien in array array[sup, mon, adm] loop
      ti := case quien when sup then 'supervisor' when mon then 'monitoreo' else 'administrador' end;
      perform set_config('request.jwt.claims', json_build_object('sub', quien, 'role', 'authenticated')::text, true);
      execute 'set local role authenticated';
      begin
        select x.alert_admin_only into solo from public.alerts x where x.id = al;
        perform public.case_close(al, 'justified', null, 'Cierre de prueba');
        cod := 'cerrada';
      exception when others then cod := sqlstate || ' ' || sqlerrm;
      end;
      reset role;
      r := pg_temp.t(r, 'P1 ' || k || ', ' || ti || ': ' || case when quien = adm then 'la cierra' else 'rechazado, y la pantalla lo sabe' end || '  [' || cod || ']',
        cod = case when quien = adm then 'cerrada' else '42501 este caso solo lo cierra el administrador' end and solo
        and (select (a.case_state = 'closed') = (quien = adm) from public.alerts a where a.id = al));
    end loop;
  end loop;
  -- Lo que sube el reloj sin corte a mano lo sigue pudiendo cerrar el supervisor, como siempre.
  delete from public.alert_returns where guard_id = g;
  update public.alerts set closed_at = now() - interval '2 hours', reviewed_at = now() - interval '2 hours' where guard_id = g and closed_at is not null;
  al := pg_temp.corte(g, co, s, 36);
  update public.alerts set case_state = 'escalated', escalated_auto = true, escalated_at = now(), escalated_name = 'Sistema' where id = al;
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select x.alert_admin_only into solo from public.alerts x where x.id = al;
  perform public.case_close(al, 'justified', null, 'Lo llamé, todo bien');
  reset role;
  r := pg_temp.t(r, 'P2 sin corte a mano, lo que subió el reloj lo cierra también el supervisor', not solo and (select a.case_state = 'closed' from public.alerts a where a.id = al));

  -- ===== Q. Cerraron la alerta con el teléfono todavía apagado y después se supo que fue a mano (2.ª revisión del PR 193, F3) =====
  foreach quien in array array[sup, mon, adm] loop
    ti := case quien when sup then 'supervisor' when mon then 'monitoreo' else 'administrador' end;
    delete from public.alert_returns where guard_id = g;
    update public.alerts set closed_at = now() - interval '2 hours', reviewed_at = now() - interval '2 hours' where guard_id = g and closed_at is not null;
    al := pg_temp.corte(g, co, s, case quien when sup then 45 when mon then 46 else 47 end);
    perform set_config('request.jwt.claims', json_build_object('sub', quien, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    perform public.case_close(al, 'justified', null, 'Fui y todo bien');
    reset role;
    delete from public.push_outbox where company_id = co;
    j := jsonb_build_object('v', 1, 'reason', 'modo_avion', 'from', now() - interval '44 minutes', 'to', now(), 'battery', 60);
    perform pg_temp.vuelve(g, j);
    perform pg_temp.vuelve(g, j);  -- el teléfono puede repetir el dato en otro latido
    n := private.presence_tick(); n := private.alert_return_tick();
    if quien = adm then
      r := pg_temp.t(r, 'Q3 la cerró el administrador: ya lo decidió, no nace nada ni avisa',
        not exists (select 1 from public.alerts a where a.related_alert_id = al)
        and not exists (select 1 from public.push_outbox o where o.company_id = co and o.kind = 'alert'));
    else
      r := pg_temp.t(r, 'Q1 la cerró ' || ti || ' y el teléfono volvió con modo avión: UN caso ligado, con número, del administrador, y le avisa una vez',
        (select count(*) = 1 and bool_and(a.case_state = 'escalated' and a.case_no is not null and a.alert_admin_only and a.severity = 'orange'
                                          and a.detail like '%ya la había cerrado%') from public.alerts a where a.related_alert_id = al)
        and (select count(*) = 1 from public.push_outbox o where o.user_id = adm and o.title like '%Cortado a mano%')
        and not exists (select 1 from public.push_outbox o where o.user_id = sup and o.kind = 'alert'));
      r := pg_temp.t(r, 'Q2 ' || ti || ': la vieja sigue cerrada como la dejó, con una nota, y el caso trae lo que registró el teléfono',
        (select a.case_state = 'closed' and a.closed_by = quien from public.alerts a where a.id = al)
        and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like 'El teléfono volvió después de cerrarla%')
        and (select x.phone_reason = 'modo_avion' and x.verdict = 'a_mano' from public.alert_returns x join public.alerts a on a.id = x.alert_id where a.related_alert_id = al));
    end if;
  end loop;
  -- Un corte a mano de OTRO momento no cuenta contra una alerta ya cerrada; y lo que no es a mano, tampoco.
  foreach k in array array['modo_avion', 'sin_internet'] loop
    delete from public.alert_returns where guard_id = g;
    update public.alerts set case_state = 'closed', closed_at = now() - interval '2 hours', reviewed_at = now() - interval '2 hours' where guard_id = g;
    al := pg_temp.corte(g, co, s, case k when 'modo_avion' then 53 else 49 end);
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
    perform public.case_close(al, 'justified', null, 'Lo llamé, todo bien');
    reset role;
    if k = 'modo_avion' then
      insert into public.guard_beats (id, guard_id, company_id, site_id, received_at, happened_at)
      values (gen_random_uuid(), g, co, s, now() - interval '12 minutes', now() - interval '12 minutes');
    end if;
    j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', k, 'from', now() - interval '10 minutes', 'to', now(), 'battery', 60));
    r := pg_temp.t(r, 'Q4 ' || case k when 'modo_avion' then 'el corte a mano fue después, ya con señal de vuelta' else 'se quedó sin internet, no fue a mano' end || ': no nace nada',
      not exists (select 1 from public.alerts a where a.related_alert_id = al));
  end loop;
  update public.alerts set closed_at = now() - interval '2 hours', reviewed_at = now() - interval '2 hours' where guard_id = g and closed_at is not null;
  al := pg_temp.corte(g, co, s, 38);
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'modo_avion', 'from', now() - interval '37 minutes', 'to', now(), 'battery', 60));

  r := pg_temp.t(r, 'N7 el ahorro de batería se ve en lo que le falta al teléfono, pero no impide aprobarlo',
    private.guard_phone_warnings('{"power_save":true}') = array['ahorro de batería encendido'] and private.guard_perms_missing('{"power_save":true}') = '{}');

  -- ===== O. La lista trae lo que se sabe del regreso, con las mismas reglas de quién ve la alerta =====
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := pg_temp.t(r, 'O1 la columna de la lista dice lo mismo que la tarjeta abierta',
    (select a.alert_return_card = public.alert_return_info(al) and (a.alert_return_card ->> 'by_hand')::boolean from public.alerts a where a.id = al));
  reset role;
  select a.* into fila from public.alerts a where a.id = al;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := pg_temp.t(r, 'O2 pedirla a mano con una fila ajena no entrega nada', public.alert_return_card(fila) is null);
  reset role;

  -- ===== S. "Sin internet, confirmado por llamada" (N9): el teléfono vuelve antes de la hora elegida =====
  delete from public.alert_returns where guard_id = g;
  al := pg_temp.corte(g, co, s, 39);
  r := pg_temp.t(r, 'S1 [C250] antes de llamar, la alerta dice que no se sabe la causa',
    (select a.detail like '%No se sabe la causa: llame al guarda.' from public.alerts a where a.id = al));
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.alert_respond(al, 'call_no_data', 'Se queda, le recargo saldo', now() + interval '60 minutes');
  reset role;
  r := pg_temp.t(r, 'S1b al marcarlo, el detalle deja de decir que no se sabe la causa, sin esperar al reloj',
    (select a.detail like '%Contestó la llamada: se quedó sin internet.' and a.detail not like '%No se sabe%' from public.alerts a where a.id = al));
  delete from public.push_outbox where company_id = co;
  n := private.presence_tick(); n := private.presence_tick(); n := private.case_escalate_tick(); n := private.attend_tick();
  r := pg_temp.t(r, 'S2 mientras se espera, sigue la misma alerta amarilla, callada, y ya dice la causa',
    (select a.severity = 'yellow' and private.alert_status(a) = 'tomada' and a.detail like '%Contestó la llamada: se quedó sin internet.'
       from public.alerts a where a.id = al)
    and (select count(*) = 1 from public.alerts a where a.guard_id = g and a.source = 'presence' and a.case_state <> 'closed')
    and not exists (select 1 from public.push_outbox o where o.company_id = co and o.kind = 'alert'));
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'sin_internet', 'from', now() - interval '38 minutes', 'to', now(), 'battery', 60));
  r := pg_temp.t(r, 'S3 [C259] el teléfono vuelve a reportar: la causa termina sola, sin esperar la hora',
    (select private.alert_status(a) = 'volvio_sola' and private.alert_cause_over(a) from public.alerts a where a.id = al));
  update public.alerts set attend_eta = now() - interval '1 minute' where id = al;
  n := private.attend_tick(); n := private.case_escalate_tick();
  r := pg_temp.t(r, 'S4 [C260] y al llegar la hora elegida no vuelve a rojo ni suena',
    (select a.severity = 'yellow' and private.alert_status(a) = 'volvio_sola' and a.case_state = 'open' from public.alerts a where a.id = al)
    and not exists (select 1 from public.push_outbox o where o.company_id = co and o.kind = 'alert' and o.user_id <> g));

  raise exception E'\nINFORME:%', r;
end $$;
