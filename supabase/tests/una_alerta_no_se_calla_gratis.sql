-- Una alerta no se calla gratis (diseño del 24 dic, migración 20261224233700). Frases 2, 3 y 4 de la sección 9 del
-- diagnóstico "otros fallos lógicos": un texto no evita que suba; ningún toque sin compromiso con hora la calla en el
-- teléfono de otro; una roja abierta sube aunque tenga más de 12 horas. Y la escalera: supervisor, monitoreo,
-- administrador, con los dos tiempos de la empresa. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
-- Entra como la persona, con su sesión (la web la necesita para anotarse como página abierta).
create function pg_temp.as_user(p uuid, p_session uuid default null) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated', 'session_id', p_session)::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- Teléfono con la app y sesión viva. Devuelve la sesión.
create function pg_temp.phone(p_user uuid, p_co uuid) returns uuid language plpgsql as $f$
declare s uuid := gen_random_uuid();
begin
  insert into auth.sessions (id, user_id) values (s, p_user);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (p_user, p_co, 'ficha-' || s, s);
  return s;
end $f$;
create function pg_temp.al(p_co uuid, p_site uuid, p_sev text, p_title text) returns uuid language plpgsql as $f$
declare a uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, source, source_id, severity, title, detail)
  values (a, p_co, p_site, 'other', gen_random_uuid(), p_sev, p_title, 'detalle');
  return a;
end $f$;
-- Aviso de un puesto (los que se juntan en un solo caso).
create function pg_temp.ap(p_co uuid, p_site uuid, p_post uuid, p_guard uuid, p_src text, p_sev text, p_title text) returns uuid language plpgsql as $f$
declare a uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (a, p_co, p_site, p_post, p_guard, p_src, gen_random_uuid(), p_sev, p_title, 'detalle');
  return a;
end $f$;
-- A quiénes se les puso un aviso de esta alerta o pánico que cumpla la condición (nombres en orden).
create function pg_temp.who(p_subject uuid, p_where text) returns text language plpgsql as $f$
declare v text;
begin
  execute format($q$select coalesce(string_agg(p.full_name, ',' order by p.full_name), '') from public.push_outbox o
                    join public.profiles p on p.id = o.user_id where o.subject_id = %L and %s$q$, p_subject, p_where) into v;
  return v;
end $f$;
-- Hace como si el último sonido hubiera sido hace N minutos.
create function pg_temp.ago(p_subject uuid, p_min int) returns void language sql as $f$
  update private.alarm_rings set last_ring_at = now() - make_interval(mins => p_min) where subject_id = p_subject $f$;

-- Lo que hace alguien (como esa persona): 'ok' o 'RECHAZA <código>'. Sirve también donde la función todavía no existe.
create function pg_temp.haz(u uuid, q text) returns text language plpgsql as $f$
begin
  perform pg_temp.as_user(u);
  execute 'select ' || q;
  reset role;
  return 'ok';
exception when others then
  reset role;
  return 'RECHAZA ' || sqlstate;
end $f$;
-- Una pregunta a la base que puede no existir en el código anterior: devuelve nulo en vez de romper la prueba.
create function pg_temp.dime(q text) returns text language plpgsql as $f$
declare v text;
begin
  execute q into v;
  return v;
exception when undefined_function or undefined_column or undefined_table then return null;
end $f$;
-- En qué paso va: supervisor, monitoreo o admin.
create function pg_temp.paso(p uuid) returns text language sql as $f$
  select coalesce(pg_temp.dime(format('select private.alert_step(a) from public.alerts a where a.id = %L', p)),
                  (select case when a.case_state = 'escalated' then 'admin' else 'supervisor' end from public.alerts a where a.id = p)) $f$;
create function pg_temp.est(p uuid) returns text language sql as $f$
  select private.alert_status(a) || '/' || a.severity || case when private.alarm_repeats(a) then '/suena' else '/callada' end
    from public.alerts a where a.id = p $f$;
-- El paso en que va empezó hace N minutos.
create function pg_temp.hace(p uuid, n int) returns void language plpgsql as $f$
begin
  update public.alerts set created_at = now() - make_interval(mins => n) where id = p;
  begin execute format('update public.alerts set step_at = now() - make_interval(mins => %s) where id = %L and step_at is not null', n, p);
  exception when undefined_column then null; end;
end $f$;

-- Lo que cuentan los tableros, leídos como el administrador: tarjeta Supervisores, ficha del supervisor, Sitios (sin atender y
-- burbuja de por atender) y lo que lleva la fila de la alerta.
create function pg_temp.tablero(p_adm uuid, p_sup uuid, p_site uuid) returns jsonb language plpgsql as $f$
declare t jsonb; f jsonb; n int; b int; h boolean;
begin
  perform pg_temp.as_user(p_adm);
  t := public.supervisors_status();
  f := public.supervisor_file(p_sup);
  select q.unanswered into n from public.sites_attention() q where q.site_id = p_site;
  select sum((x ->> 'pending_alerts')::int) into b from jsonb_array_elements(public.supervisor_overview()) x where x ->> 'id' = p_site::text;
  select (public.alert_card(a) ->> 'held')::boolean into h from public.alerts a where a.site_id = p_site and a.title = 'Roja del tablero';
  reset role;
  return jsonb_build_object('burbuja', b, 'frenada', h, 'tarjeta', t #>> '{supervisors,0,unanswered}', 'ficha', f ->> 'unanswered_now',
    'lista', f #>> '{pending,0,title}', 'respondio', f ->> 'answered_by_him', 'sitios', n);
end $f$;

do $$
declare
  j jsonb;
  s3 uuid := gen_random_uuid();
  co3 uuid := gen_random_uuid();
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s_solo uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  adm uuid; sup uuid; sup2 uuid; mon uuid; g uuid; adm2 uuid; mon2 uuid;
  a uuid; b uuid; c uuid; d uuid; e uuid; f uuid; h uuid; k uuid; o uuid;
  r text := ''; n int; v text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Escalera'), (co2, 'Empresa sin monitoreo despierto'), (co3, 'Empresa de los tableros');
  adm := pg_temp.mk('company_admin', co, 'Admin');
  sup := pg_temp.mk('supervisor', co, 'Sahir');
  sup2 := pg_temp.mk('supervisor', co, 'Supervisor 2');
  mon := pg_temp.mk('monitoreo', co, 'Monitoreo');
  g := pg_temp.mk('guard', co, 'Pedro', 'pedroescalera');
  adm2 := pg_temp.mk('company_admin', co2, 'Admin 2');
  mon2 := pg_temp.mk('monitoreo', co2, 'Monitoreo dormido');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio E', 14.6, -90.5), (s_solo, co, 'Sitio sin supervisor', 14.6, -90.5),
    (s2, co2, 'Sitio de la otra', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  perform pg_temp.phone(adm, co); perform pg_temp.phone(sup, co); perform pg_temp.phone(sup2, co); perform pg_temp.phone(mon, co);
  perform pg_temp.phone(adm2, co2); -- monitoreo de la otra empresa no tiene teléfono ni página abierta

  -- ══ A. Frase 3: ningún toque sin compromiso con hora calla una roja en el teléfono de otro ══
  a := pg_temp.al(co, s, 'red', 'Roja con Entendido');
  r := pg_temp.t(r, 'A0 [C201] nace con los supervisores del sitio y no le suena a monitoreo ni al administrador',
    pg_temp.paso(a) = 'supervisor' and pg_temp.who(a, 'true') = 'Sahir,Supervisor 2');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L)', a, 'ack'));
  r := pg_temp.t(r, 'A1 [C202] Sahir toca "Entendido": la alerta sigue roja, nueva y sonando', v = 'ok' and pg_temp.est(a) = 'nueva/red/suena');
  perform pg_temp.ago(a, 6);
  n := private.alarm_repeat_tick();
  r := pg_temp.t(r, 'A2 [C203] a los 5 min le vuelve a sonar al otro supervisor y ya no a Sahir',
    pg_temp.who(a, $q$o.dedupe_key like 'alert_ring:%'$q$) = 'Supervisor 2');
  v := pg_temp.haz(sup2, format('public.alert_respond(%L, %L)', a, 'calling'));
  r := pg_temp.t(r, 'A3 [C204] "Lo llamo ahora" del otro supervisor tampoco la frena', pg_temp.est(a) = 'nueva/red/suena');
  v := pg_temp.haz(adm, format('public.alert_respond(%L, %L)', a, 'help'));
  r := pg_temp.t(r, 'A4 [C205] "Envío apoyo" del administrador tampoco', pg_temp.est(a) = 'nueva/red/suena');
  perform pg_temp.hace(a, 9);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'A5 [C206] con dos "Entendido" y nadie comprometido, a los 8 min sube a monitoreo', pg_temp.paso(a) = 'monitoreo');
  perform pg_temp.ago(a, 6);
  n := private.alarm_repeat_tick();
  r := pg_temp.t(r, 'A6 a monitoreo le suena aunque los supervisores hayan dicho "Entendido"',
    pg_temp.who(a, $q$o.dedupe_key like 'alert_ring:%' and o.created_at >= now()$q$) like '%Monitoreo%'
    or pg_temp.who(a, $q$o.dedupe_key like 'case_auto:%'$q$) = 'Monitoreo');
  v := pg_temp.haz(mon, format('public.alert_respond(%L, %L)', a, 'on_way'));
  r := pg_temp.t(r, 'A7 [C207] el "voy" de monitoreo (no va en persona) vale como "la vi": no frena', pg_temp.est(a) = 'nueva/red/suena');
  r := pg_temp.t(r, 'A8 [C208] todo quedó escrito en el caso con su nombre',
    (select count(*) from public.alert_messages m where m.alert_id = a and m.kind in ('ack', 'calling', 'help', 'on_way')) = 4);

  -- ══ B. Frase 2: escribir en el chat de una roja no evita que suba al siguiente ══
  b := pg_temp.al(co, s, 'red', 'Roja con mensaje');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L)', b, 'text', 'ya lo estoy viendo'));
  perform pg_temp.hace(b, 9);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'B1 [C209] el supervisor escribió "ya lo estoy viendo" y a los 8 min sube igual', v = 'ok' and pg_temp.paso(b) = 'monitoreo');
  c := pg_temp.al(co, s, 'red', 'Roja con mensaje del guarda');
  perform pg_temp.hace(c, 9);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (co, c, s, g, 'Pedro', 'guard', 'text', 'sigo aquí');
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'B2 [C210] un mensaje del guarda no vuelve a empezar la cuenta', pg_temp.paso(c) = 'monitoreo');

  -- ══ C. Frase 4: una roja abierta sube al siguiente aunque tenga más de 12 horas ══
  d := pg_temp.al(co, s, 'red', 'Roja vieja');
  perform pg_temp.hace(d, 13 * 60);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'C1 [C219] roja de 13 horas sin nadie comprometido: sube', pg_temp.paso(d) = 'monitoreo');

  -- ══ D. La escalera: supervisor, monitoreo y al final el administrador, cada paso con su tiempo ══
  e := pg_temp.al(co, s, 'red', 'Roja que nadie atiende');
  perform pg_temp.hace(e, 7);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D1 antes de 8 min sigue con los supervisores', pg_temp.paso(e) = 'supervisor');
  perform pg_temp.hace(e, 9);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D2 [C212] a los 8 min pasa a monitoreo, no al administrador',
    pg_temp.paso(e) = 'monitoreo' and pg_temp.who(e, $q$o.dedupe_key like 'case_auto:%'$q$) = 'Monitoreo'
    and (select case_state = 'open' from public.alerts where id = e));
  r := pg_temp.t(r, 'D3 el caso dice que pasó a monitoreo',
    exists (select 1 from public.alert_messages m where m.alert_id = e and m.body like 'Supervisor sin responder:%Pasó a monitoreo.'));
  perform pg_temp.hace(e, 9);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D4 [C213] monitoreo tiene sus 10 min: a los 9 el administrador todavía no la oye', pg_temp.paso(e) = 'monitoreo');
  perform pg_temp.hace(e, 11);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D5 [C214] a los 10 min de monitoreo pasa al administrador, y le suena',
    pg_temp.paso(e) = 'admin' and pg_temp.who(e, $q$o.dedupe_key like 'case_auto:%'$q$) = 'Admin,Monitoreo'
    and exists (select 1 from public.alert_messages m where m.alert_id = e and m.body like 'Monitoreo sin responder:%Pasó al administrador.'));
  perform pg_temp.ago(e, 6);
  n := private.alarm_repeat_tick();
  r := pg_temp.t(r, 'D6 [C215] ya arriba, la repetición le suena a los tres pasos',
    pg_temp.who(e, $q$o.dedupe_key like 'alert_ring:%'$q$) = 'Admin,Monitoreo,Sahir,Supervisor 2');
  -- El reloj pasa cada minuto: si cada paso contara desde que lo vio, al administrador le sonaría a los 20 y no a los 18.
  f := pg_temp.al(co, s, 'red', 'Roja vista medio minuto tarde');
  update public.alerts set created_at = now() - interval '8 minutes 30 seconds', step_at = null where id = f;
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D10 [C216] el paso de monitoreo corre desde que tocaba (minuto 8), no desde que lo vio el reloj: al administrador, 18 desde que nació',
    (select monitor_at is not null and step_at = created_at + interval '8 minutes' from public.alerts where id = f));
  f := pg_temp.al(co, s, 'red', 'Roja vista una hora tarde');
  update public.alerts set created_at = now() - interval '1 hour', step_at = null where id = f;
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D11 [C217] si el reloj estuvo parado, monitoreo tiene su tiempo: no se le descuenta más de un minuto',
    (select monitor_at is not null and case_state = 'open' and step_at = now() - interval '1 minute' from public.alerts where id = f));
  f := pg_temp.al(co, s, 'orange', 'Naranja que nadie atiende');
  perform pg_temp.hace(f, 15);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D7 la naranja espera el doble: a los 15 min sigue con los supervisores', pg_temp.paso(f) = 'supervisor');
  perform pg_temp.hace(f, 17);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'D8 [C218] y a los 16 pasa a monitoreo', pg_temp.paso(f) = 'monitoreo');

  -- ══ E. Solo un compromiso con nombre y hora la frena para todos; si no cumple, vuelve a sonar ══
  h := pg_temp.al(co, s, 'red', 'Roja con compromiso');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, null, %L)', h, 'on_way', now() + interval '20 minutes'));
  r := pg_temp.t(r, 'E1 [C230] Sahir dice "voy, llego en 20": queda tomada y callada para todos', v = 'ok' and pg_temp.est(h) = 'tomada/yellow/callada');
  v := pg_temp.haz(sup2, format('public.alert_respond(%L, %L)', h, 'ack'));
  r := pg_temp.t(r, 'E2 [C231] el "Entendido" de otro no deshace el compromiso', pg_temp.est(h) = 'tomada/yellow/callada');
  perform pg_temp.hace(h, 30);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'E3 [C232] con el compromiso vigente no sube', pg_temp.paso(h) = 'supervisor');
  update public.alerts set attend_eta = now() - interval '1 minute' where id = h;
  n := private.attend_tick();
  r := pg_temp.t(r, 'E4 [C233] no llegó a su hora: vuelve a rojo y suena a supervisores y monitoreo, todavía no al administrador',
    pg_temp.est(h) = 'tomada_vencida/red/suena' and pg_temp.paso(h) = 'monitoreo'
    and pg_temp.who(h, $q$o.title like '🔴 Vuelve a rojo%'$q$) = 'Monitoreo,Sahir,Supervisor 2');
  r := pg_temp.t(r, 'E5 [C234] el caso lo dice, con el tiempo que le queda a monitoreo',
    exists (select 1 from public.alert_messages m where m.alert_id = h
             and m.body like 'Vuelve a rojo: Sahir dijo que llegaba a las %Si nadie se compromete en 10 minutos, pasa al administrador.'));
  perform pg_temp.hace(h, 11);
  -- (el paso de monitoreo corre desde la caída: se pone su reloj 11 min atrás y el administrador ya la oye)
  v := pg_temp.haz(sup2, format('public.alert_respond(%L, %L, null, %L)', h, 'on_way', now() + interval '10 minutes'));
  r := pg_temp.t(r, 'E6 [C235] otro supervisor se compromete: vuelve a quedar tomada y callada', pg_temp.est(h) = 'tomada/yellow/callada');
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'E7 y con ese compromiso no sube aunque el tiempo de monitoreo ya pasó', pg_temp.paso(h) = 'monitoreo');
  update public.alerts set attend_eta = now() - interval '1 minute' where id = h;
  n := private.attend_tick();
  r := pg_temp.t(r, 'E8 [C236] segunda vez que un compromiso se cae en la misma alerta: sube al administrador de una vez',
    pg_temp.paso(h) = 'admin' and pg_temp.who(h, $q$o.title like '🔴 Vuelve a rojo%' and o.created_at >= now()$q$) like 'Admin,%'
    and exists (select 1 from public.alert_messages m where m.alert_id = h and m.body like '%Es la segunda vez%pasó al administrador.'));

  -- ══ F. La llamada que confirma: frena 15 min, una sola vez, y el teléfono lo comprueba ══
  k := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (k, co, s, g, 'presence', gen_random_uuid(), 'red', 'Sin señales del guarda', 'detalle');
  v := pg_temp.haz(mon, format('public.alert_respond(%L, %L)', h, 'call_ok'));
  r := pg_temp.t(r, 'F1 [C245] la llamada no vale en una alerta que el teléfono no puede comprobar', v = 'RECHAZA 22023');
  v := pg_temp.haz(mon, format('public.alert_respond(%L, %L)', k, 'call_ok'));
  r := pg_temp.t(r, 'F2 [C246] monitoreo marca "Hablé con él: está en el puesto": frena para todos', v = 'ok' and pg_temp.est(k) = 'tomada/yellow/callada');
  r := pg_temp.t(r, 'F3 el caso dice quién llamó y hasta qué hora espera al teléfono',
    exists (select 1 from public.alert_messages m where m.alert_id = k and m.body like 'Monitoreo habló con Pedro: dice que está en el puesto.%'));
  r := pg_temp.t(r, 'F4 [C247] frena 15 minutos', (select attend_eta between now() + interval '14 minutes' and now() + interval '16 minutes' from public.alerts where id = k));
  update public.alerts set attend_eta = now() - interval '1 minute' where id = k;
  n := private.attend_tick();
  r := pg_temp.t(r, 'F5 [C248] el teléfono no reportó: vuelve a rojo, suena y lo dice',
    pg_temp.est(k) = 'tomada_vencida/red/suena'
    and exists (select 1 from public.alert_messages m where m.alert_id = k and m.body like 'Vuelve a rojo: Monitoreo confirmó por llamada a las %el teléfono de Pedro no ha reportado%'));
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L)', k, 'call_ok'));
  r := pg_temp.t(r, 'F6 [C249] la llamada vale una sola vez por alerta', v = 'RECHAZA 22023');

  -- ══ N. Sin internet, confirmado por llamada (N9): quien llamó elige cuánto esperar, hasta 60 min, con comentario ══
  k := gen_random_uuid(); o := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (k, co, s, g, 'presence', gen_random_uuid(), 'red', 'Sin señales del guarda', 'detalle'),
         (o, co, s, g, 'presence', gen_random_uuid(), 'red', 'Guarda fuera del puesto', 'detalle');
  c := gen_random_uuid(); d := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (c, co, s, g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'detalle'),
         (d, co, s, g, 'panic', gen_random_uuid(), 'red', 'PÁNICO de Pedro', 'detalle');
  r := pg_temp.t(r, 'N1 [C251] sin comentario: no se guarda y la alerta sigue sonando',
    pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', '  ', now() + interval '45 minutes')) = 'RECHAZA 22023'
    and pg_temp.est(k) = 'nueva/red/suena');
  r := pg_temp.t(r, 'N2 [C252] más de 60 minutos, una hora pasada o sin hora: no se guarda',
    pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', 'Sin saldo', now() + interval '62 minutes')) = 'RECHAZA 22023'
    and pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', 'Sin saldo', now() - interval '1 minute')) = 'RECHAZA 22023'
    and pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L)', k, 'call_no_data', 'Sin saldo')) = 'RECHAZA 22023'
    and pg_temp.est(k) = 'nueva/red/suena');
  r := pg_temp.t(r, 'N3 [C253] no vale si el guarda está fuera del puesto, en un puesto vacío ni en un pánico',
    pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', o, 'call_no_data', 'Sin saldo', now() + interval '45 minutes')) = 'RECHAZA 22023'
    and pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', c, 'call_no_data', 'Sin saldo', now() + interval '45 minutes')) = 'RECHAZA 22023'
    and pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', d, 'call_no_data', 'Sin saldo', now() + interval '45 minutes')) = 'RECHAZA 22023');
  r := pg_temp.t(r, 'N4 [C254] el guarda no puede marcarlo por su cuenta',
    pg_temp.haz(g, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', 'Sin saldo', now() + interval '45 minutes')) = 'RECHAZA 42501');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', 'Se queda en el sitio, le recargo saldo', now() + interval '45 minutes'));
  r := pg_temp.t(r, 'N5 [C255] con motivo, tiempo y comentario: amarilla y callada para todos, con la hora elegida', v = 'ok' and pg_temp.est(k) = 'tomada/yellow/callada'
    and (select attend_eta between now() + interval '44 minutes' and now() + interval '46 minutes' and attend_name = 'Sahir' from public.alerts where id = k));
  r := pg_temp.t(r, 'N6 [C256] la alerta no queda cerrada: ni resuelta ni por decidir', (select resolved_at is null and case_state = 'open' and not review_pending from public.alerts where id = k));
  r := pg_temp.t(r, 'N7 [C257] el caso guarda el comentario, y dice por qué se espera y hasta qué hora',
    exists (select 1 from public.alert_messages m where m.alert_id = k and m.author_id = sup and m.body = 'Se queda en el sitio, le recargo saldo')
    and exists (select 1 from public.alert_messages m where m.alert_id = k and m.kind = 'timeline'
                 and m.body like 'Sahir habló con Pedro: dice que está en el puesto, pero se quedó sin internet. Se espera a su teléfono hasta las %'));
  perform pg_temp.hace(k, 40);
  n := private.case_escalate_tick(); n := private.attend_tick();
  r := pg_temp.t(r, 'N8 [C258] a los 40 minutos sigue esperando: no suena ni sube, aunque ya pasaron los dos tiempos',
    pg_temp.est(k) = 'tomada/yellow/callada' and pg_temp.paso(k) = 'supervisor' and pg_temp.who(k, $q$o.title like '🔴 Vuelve a rojo%'$q$) = '');
  update public.alerts set attend_eta = now() - interval '1 minute' where id = k;
  n := private.attend_tick();
  r := pg_temp.t(r, 'N9 [C261] se cumplió el tiempo sin señal: vuelve a rojo y suena a supervisores y monitoreo, no al administrador',
    pg_temp.est(k) = 'tomada_vencida/red/suena' and pg_temp.paso(k) = 'monitoreo'
    and pg_temp.who(k, $q$o.title like '🔴 Vuelve a rojo%'$q$) = 'Monitoreo,Sahir,Supervisor 2');
  r := pg_temp.t(r, 'N10 [C262] el aviso dice el motivo y qué toca hacer',
    exists (select 1 from public.alert_messages m where m.alert_id = k
             and m.body like 'Vuelve a rojo: Sahir confirmó por llamada a las % que Pedro está en el puesto sin internet, y a las % su teléfono sigue sin reportar. Vaya usted o mande a alguien al puesto.%'));
  r := pg_temp.t(r, 'N11 [C263] no se renueva: la llamada vale una vez por alerta, con o sin ese motivo',
    pg_temp.haz(sup2, format('public.alert_respond(%L, %L, %L, %L)', k, 'call_no_data', 'Otra hora más', now() + interval '30 minutes')) = 'RECHAZA 22023'
    and pg_temp.haz(mon, format('public.alert_respond(%L, %L)', k, 'call_ok')) = 'RECHAZA 22023');
  perform pg_temp.hace(k, 11);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'N12 [C264] y si nadie se compromete, pasa al administrador al cumplirse el tiempo de monitoreo', pg_temp.paso(k) = 'admin');
  o := gen_random_uuid();
  insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail)
  values (o, co, s, g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'detalle');
  v := pg_temp.haz(mon, format('public.alert_respond(%L, %L, %L, %L)', o, 'call_no_data', 'Sin datos', now() + interval '60 minutes'));
  r := pg_temp.t(r, 'N13 [C265] monitoreo también puede, y 60 minutos justos valen', v = 'ok' and pg_temp.est(o) = 'tomada/yellow/callada');

  -- ══ G. Los dos tiempos los pone el administrador, con mínimo y máximo que hace cumplir el servidor ══
  r := pg_temp.t(r, 'G1 [C222] 4 minutos: rechazado', pg_temp.haz(adm, 'public.set_alert_steps(4, 10)') = 'RECHAZA 22023');
  r := pg_temp.t(r, 'G2 [C223] 61 minutos: rechazado', pg_temp.haz(adm, 'public.set_alert_steps(10, 61)') = 'RECHAZA 22023');
  r := pg_temp.t(r, 'G3 [C224] el supervisor no los cambia', pg_temp.haz(sup, 'public.set_alert_steps(10, 10)') = 'RECHAZA 42501');
  v := pg_temp.haz(adm, 'public.set_alert_steps(20, 25)');
  r := pg_temp.t(r, 'G4 [C225] 20 y 25: aceptado, queda anotado en la bitácora',
    v = 'ok'
    and pg_temp.dime(format('select alert_step_sup_minutes || %L || alert_step_mon_minutes from public.companies where id = %L', '/', co)) = '20/25'
    and exists (select 1 from public.audit_log l where l.company_id = co and l.action = 'alert_steps_set'));
  r := pg_temp.t(r, 'G5 [C226] por la puerta vieja tampoco entra un valor fuera de rango (240)', pg_temp.haz(adm, 'public.set_alert_escalation(240)') = 'RECHAZA 22023');
  perform pg_temp.as_user(adm);
  begin
    update public.companies set alert_escalation_minutes = 240 where id = co;
    v := 'entró';
  exception when insufficient_privilege then v := 'rechazado'; end;
  reset role;
  r := pg_temp.t(r, 'G6 [C227] ni escribiendo directo en la tabla', v = 'rechazado');
  o := pg_temp.al(co, s, 'red', 'Roja con tiempos nuevos');
  perform pg_temp.hace(o, 19);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'G7 con 20 min, a los 19 sigue con los supervisores', pg_temp.paso(o) = 'supervisor');
  perform pg_temp.hace(o, 21);
  n := private.case_escalate_tick();
  r := pg_temp.t(r, 'G8 [C228] y a los 20 pasa a monitoreo', pg_temp.paso(o) = 'monitoreo');

  -- ══ H. Un paso sin nadie se salta ══
  a := pg_temp.al(co, s_solo, 'red', 'Roja en sitio sin supervisor');
  r := pg_temp.t(r, 'H1 [C220] sitio sin supervisor: nace con monitoreo, no con el administrador',
    pg_temp.paso(a) = 'monitoreo' and pg_temp.who(a, 'true') = 'Monitoreo');
  b := pg_temp.al(co2, s2, 'red', 'Roja sin supervisor ni monitoreo despierto');
  r := pg_temp.t(r, 'H2 [C221] sin supervisor y con monitoreo sin teléfono ni página: llega al administrador al nacer',
    pg_temp.paso(b) = 'admin' and pg_temp.who(b, 'true') like '%Admin 2%');

  -- ══ I. El pánico no entra en esta escalera ══
  r := pg_temp.t(r, 'I1 [C273] el pánico no sigue la escalera nueva (su motor no cambia)',
    pg_temp.dime(format('select private.alert_climbs(x)::text from (select (jsonb_populate_record(null::public.alerts, %L)).*) x',
      jsonb_build_object('source', 'panic', 'severity', 'red', 'title', 'Pánico'))) = 'false');

  -- ══ J. Los tableros: lo escrito no es "atendida"; solo lo que frena la alerta (N1) ══
  adm := pg_temp.mk('company_admin', co3, 'Admin 3');
  sup := pg_temp.mk('supervisor', co3, 'Supervisor 3');
  mon := pg_temp.mk('monitoreo', co3, 'Monitoreo 3');
  g := pg_temp.mk('guard', co3, 'Guarda 3', 'guardatablero');
  insert into public.sites (id, company_id, name, lat, lng) values (s3, co3, 'Sitio T', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s3, co3);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s3, co3);
  perform pg_temp.phone(adm, co3); perform pg_temp.phone(sup, co3); perform pg_temp.phone(mon, co3);
  a := pg_temp.al(co3, s3, 'red', 'Roja del tablero');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, %L)', a, 'text', 'ok'));
  -- El interruptor apagado es el camino que tenía su propia copia de la regla.
  insert into public.company_alert_engine (company_id, new_engine) values (co3, false)
  on conflict (company_id) do update set new_engine = false;
  j := pg_temp.tablero(adm, sup, s3);
  r := pg_temp.t(r, 'J1 [C281] el supervisor escribió "ok": en la tarjeta Supervisores la alerta sigue sin atender', v = 'ok' and j ->> 'tarjeta' = '1');
  r := pg_temp.t(r, 'J2 [C282] en su ficha también, y sale en la lista; el dato de quién respondió primero se conserva',
    j ->> 'ficha' = '1' and j ->> 'lista' = 'Roja del tablero' and j ->> 'respondio' = '1');
  r := pg_temp.t(r, 'J3 [C283] en el tablero de Sitios también', j ->> 'sitios' = '1');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L)', a, 'ack'));
  j := pg_temp.tablero(adm, sup, s3);
  r := pg_temp.t(r, 'J8 [C290] toca "Entendido" con el interruptor apagado: sigue en la burbuja de por atender y la fila lo dice (sin freno)',
    v = 'ok' and j ->> 'burbuja' = '1' and j ->> 'frenada' = 'false');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at) values (co3, s3, g, now() - interval '1 hour', now() + interval '4 hours');
  insert into public.supervisor_activity (user_id, company_id, last_seen_at) values (sup, co3, now() - interval '3 hours')
  on conflict (user_id) do update set last_seen_at = excluded.last_seen_at;
  update public.alert_messages set created_at = now() - interval '3 hours' where author_id = sup;
  n := private.supervisor_idle_tick();
  select x.id, x.detail into o, v from public.alerts x where x.company_id = co3 and x.title like 'Supervisor sin actividad%';
  r := pg_temp.t(r, 'J4 [C284] el aviso de supervisor sin actividad la nombra como motivo y la enlaza, aunque haya escrito "ok"',
    v like '%Nadie se ha comprometido con la alerta %Roja del tablero en Sitio T.' and v not like '%#?%'
    and exists (select 1 from public.alerts x where x.id = o and x.related_alert_id = a));
  r := pg_temp.t(r, 'J5 [C285] ese aviso les suena a los mismos de siempre: el propio supervisor, monitoreo y administrador',
    pg_temp.who(o, 'true') = 'Admin 3,Monitoreo 3,Supervisor 3');
  update public.alerts set case_state = 'closed', closed_at = now() where id = o;
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, null, %L)', a, 'on_way', now() + interval '10 minutes'));
  j := pg_temp.tablero(adm, sup, s3);
  r := pg_temp.t(r, 'J6 [C286] se compromete con hora: deja de contar en todos los tableros y la fila lo dice',
    v = 'ok' and j ->> 'burbuja' = '0' and j ->> 'frenada' = 'true' and j ->> 'tarjeta' = '0' and j ->> 'ficha' = '0' and j ->> 'sitios' = '0');
  update public.alerts set attend_eta = now() - interval '1 minute' where id = a;
  n := private.attend_tick();
  j := pg_temp.tablero(adm, sup, s3);
  r := pg_temp.t(r, 'J7 [C287] no llegó a su hora: vuelve a contar en todos',
    j ->> 'burbuja' = '1' and j ->> 'frenada' = 'false' and j ->> 'tarjeta' = '1' and j ->> 'ficha' = '1' and j ->> 'sitios' = '1');

  -- ══ K. Un aviso que repite lo mismo no rompe el compromiso de otro (private.alert_one_case) ══
  s3 := gen_random_uuid(); d := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng) values (s3, co, 'Sitio con puesto', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s3, co), (sup2, s3, co);
  insert into public.site_posts (id, company_id, site_id, name) values (d, co, s3, 'Garita');
  a := pg_temp.ap(co, s3, d, g, 'relief', 'red', 'Puesto sin guarda');
  v := pg_temp.haz(sup, format('public.site_cover_open(p_site => %L, p_covered_by => null, p_until => now() + interval ''4 hours'', p_note => ''voy'', p_eta => now() + interval ''30 minutes'', p_post => %L)', s3, d));
  n := (select count(*) from public.push_outbox o where o.subject_id = a);
  b := pg_temp.ap(co, s3, d, sup2, 'late_start', 'red', 'El puesto sigue sin guarda (30 min)');
  r := pg_temp.t(r, 'K1 [C293] Sahir va en camino y a tiempo: la roja de los 30 min no devuelve el caso a rojo, no cambia su título ni suena',
    v = 'ok' and pg_temp.est(a) = 'tomada/yellow/callada' and (select x.title = 'Puesto sin guarda' from public.alerts x where x.id = a)
    and not exists (select 1 from public.alerts x where x.id = b)
    and (select count(*) from public.push_outbox o where o.subject_id = a) = n);
  r := pg_temp.t(r, 'K2 [C294] pero queda escrita en el historial del caso',
    exists (select 1 from public.alert_messages m where m.alert_id = a and m.body like 'El puesto sigue sin guarda (30 min)%'));
  update public.shift_cover_eta e set eta = now() - interval '6 minutes' where e.event_id in (select x.id from public.shift_events x where x.site_id = s3);
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'K3 [C295] Sahir no llegó a su hora: el caso vuelve a rojo y suena',
    pg_temp.est(a) = 'tomada_vencida/red/suena' and (select count(*) from public.push_outbox o where o.subject_id = a) > n);
  delete from public.shift_cover_eta e where e.event_id in (select x.id from public.shift_events x where x.site_id = s3);
  update public.alerts set reviewed_at = now() where id = a;
  a := pg_temp.ap(co, s3, d, g, 'relief', 'red', 'El relevo no llegó (1 hora sin decisión)');
  v := pg_temp.haz(sup, format('public.alert_respond(%L, %L, null, %L::timestamptz)', a, 'on_way', now() + interval '20 minutes'));
  n := (select count(*) from public.push_outbox o where o.subject_id = a);
  b := pg_temp.ap(co, s3, d, sup2, 'late_start', 'red', 'El relevo no llegó (30 min): Pedro sigue en el puesto');
  r := pg_temp.t(r, 'K4 [C296] Sahir atiende una roja con hora: otra roja del mismo hecho tampoco la devuelve a rojo ni suena',
    v = 'ok' and pg_temp.est(a) = 'tomada/yellow/callada' and (select count(*) from public.push_outbox o where o.subject_id = a) = n);
  b := pg_temp.ap(co, s3, d, g, 'relief', 'red', 'Puesto sin guarda');
  r := pg_temp.t(r, 'K5 [C297] se va Pedro y el puesto queda solo: eso es peor que lo que Sahir atendía, y sí suena',
    (select x.title = 'Puesto sin guarda' and x.severity = 'red' from public.alerts x where x.id = a)
    and (select count(*) from public.push_outbox o where o.subject_id = a) > n);
  update public.alerts set reviewed_at = now() where id = a;
  a := pg_temp.ap(co, s3, d, g, 'relief', 'orange', 'El relevo no llegó');
  n := (select count(*) from public.push_outbox o where o.subject_id = a);
  b := pg_temp.ap(co, s3, d, sup2, 'late_start', 'red', 'El relevo no llegó (30 min): Pedro sigue en el puesto');
  r := pg_temp.t(r, 'K6 [C298] nadie lo lleva y el hecho se agrava: el caso sube a rojo y suena, como siempre',
    pg_temp.est(a) = 'nueva/red/suena' and (select count(*) from public.push_outbox o where o.subject_id = a) > n);

  raise exception E'\nINFORME:%', r;
end $$;
