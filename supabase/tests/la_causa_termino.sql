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

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid(); s uuid := gen_random_uuid(); po uuid := gen_random_uuid();
  r text := ''; uid uuid; al uuid; al0 uuid; j jsonb; n int;
  apagado jsonb := jsonb_build_object('v', 1, 'reason', 'apagado_a_mano', 'from', now() - interval '19 minutes', 'battery', 37);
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
  j := pg_temp.vuelve(g, apagado);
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
    (select x.phone_reason = 'apagado_a_mano' and x.phone_battery = 37 and x.phone_model = 'Xiaomi Prueba' and x.phone_build = '900'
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
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'B1 coincide: cerrada por el sistema, sin número, sin falta y sin pasar al administrador',
    j ->> 'verdict' = 'coincide'
    and (select a.case_state = 'closed' and a.closed_role = 'system' and a.case_no is null and a.case_outcome = 'justified'
                and a.escalated_at is null and a.fault_type is null
           from public.alerts a where a.id = al));
  r := pg_temp.t(r, 'B2 la nota dice lo que dijo el guarda junto a lo que registró el teléfono',
    (select a.review_note like 'Resuelta sola: sin señal de %El guarda dijo: se apagó el teléfono.%El teléfono registró: apagado o reiniciado a mano, batería 37 %. Coincide.'
       from public.alerts a where a.id = al));
  j := pg_temp.responde(g, al, 'sin_cobertura');
  r := pg_temp.t(r, 'B3 responder dos veces no cambia nada (idempotente)',
    j ->> 'already' = 'true' and (select x.guard_reason = 'apagado' from public.alert_returns x where x.alert_id = al));
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.alert_return_info(al);
  reset role;
  r := pg_temp.t(r, 'B4 el supervisor ve en la tarjeta la duración, la respuesta y el dato del teléfono',
    j ->> 'state' = 'coincide' and (j ->> 'minutes')::int = 20 and j -> 'guard' ->> 'label' = 'se apagó el teléfono'
    and j -> 'phone' ->> 'reason' = 'apagado_a_mano' and (j ->> 'mismatch')::boolean = false);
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
  r := pg_temp.t(r, 'C2 una nueva pérdida de señal no borra lo que se preguntó y se respondió en ese caso',
    (select private.alert_cause_resume(al)) = false
    and (select x.verdict = 'revisar' from public.alert_returns x where x.alert_id = al and x.superseded_at is null));

  -- ===== D. El guarda no responde: la escalera se descongela =====
  al := pg_temp.corte(g, co, s, 22);
  j := pg_temp.vuelve(g, apagado);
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
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'D5 tercera vez en 7 días: aunque coincida queda como caso "se repite" para el administrador',
    j ->> 'verdict' = 'repetido'
    and (select a.case_state = 'escalated' from public.alerts a where a.id = al)
    and exists (select 1 from public.alert_messages m where m.alert_id = al and m.body like 'Se repite: 3 veces sin señal en 7 días%'));

  -- ===== E. Un solo caso "se repite" por ventana =====
  al := pg_temp.corte(g, co, s, 23);
  j := pg_temp.vuelve(g, apagado);
  j := pg_temp.responde(g, al, 'apagado');
  r := pg_temp.t(r, 'E1 la cuarta, ya avisado el administrador, se cierra sola',
    j ->> 'verdict' = 'coincide' and (select a.case_state = 'closed' and a.case_no is null from public.alerts a where a.id = al));

  -- ===== F. El teléfono cerró la app: no se pregunta nada =====
  al := pg_temp.corte(g, co, s, 24);
  delete from public.push_outbox where company_id = co and kind = 'que_paso';
  j := pg_temp.vuelve(g, jsonb_build_object('v', 1, 'reason', 'app_cerrada', 'from', now() - interval '19 minutes'));
  r := pg_temp.t(r, 'F1 app cerrada por el teléfono: se cierra sola sin preguntarle al guarda y dice que no es su falla',
    (select a.case_state = 'closed' and a.case_no is null and a.review_note like '%no es falla del guarda%' from public.alerts a where a.id = al)
    and not exists (select 1 from public.push_outbox o where o.user_id = g and o.kind = 'que_paso'));

  -- ===== G. App anterior (no manda su dato): congelada, sin pregunta, se cierra al reportar con regularidad =====
  al := pg_temp.corte(g, co, s, 25);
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
    not private.return_mismatch('apagado', 'apagado_a_mano', 50) and not private.return_mismatch('apagado', 'apagado_brusco', 50)
    and not private.return_mismatch('sin_bateria', 'sin_bateria', 2) and not private.return_mismatch('sin_bateria', 'apagado_brusco', 8)
    and private.return_mismatch('sin_bateria', 'apagado_brusco', 60) and private.return_mismatch('sin_bateria', 'apagado_a_mano', 60)
    and not private.return_mismatch('sin_cobertura', 'sin_internet', 50) and private.return_mismatch('sin_cobertura', 'modo_avion', 50)
    and private.return_mismatch('sin_cobertura', 'apagado_a_mano', 50) and private.return_mismatch('otro', 'sin_internet', 50)
    and not private.return_mismatch('sin_cobertura', null, null) and not private.return_mismatch('otro', 'app_cerrada', 50));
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

  raise exception E'\nINFORME:%', r;
end $$;
