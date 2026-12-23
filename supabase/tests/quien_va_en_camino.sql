-- Prueba (contrato de turnos R17, reglas del 23 dic): con alguien EN CAMINO a un puesto nadie le pasa por encima sin
-- confirmar; "No puedo llegar" devuelve la roja al instante; monitoreo manda a un guarda pero no va él.
-- Cómo estaba: ganaba el último que tocaba "Voy a cubrir". Con Pedro en camino, otro supervisor mandaba a Juan sin
-- enterarse y a Pedro nadie le avisaba: seguía viendo "Va a cubrir" y a su hora salía "Dijo que cubría y no ha llegado".
-- Quien no podía llegar no tenía cómo decirlo: había que esperar a que venciera su hora. Monitoreo no podía mandar a nadie.
-- Por rol: administración, supervisor del sitio, supervisor de OTRO sitio, monitoreo, monitoreo de otra empresa y guarda.
-- Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.motor(a uuid) returns text language sql as $f$ select private.alert_status(x) from public.alerts x where x.id = a $f$;
create function pg_temp.persona(u uuid, co uuid, p_rol text, p_nombre text) returns void language plpgsql as $f$
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (u, co, p_rol::app_role, p_nombre, 'u' || left(replace(u::text, '-', ''), 12), u || '@prueba.invalid');
  -- Tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (u, u);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
end $f$;
-- Un sitio con la Garita SIN GUARDA: el turno de A terminó hace 20 min, no entregó y su teléfono calla. Pedro y Juan son
-- guardas de la empresa a quienes se puede mandar. Lo supervisan sup y sup2.
create function pg_temp.vacio(co uuid, sup uuid, sup2 uuid, out s uuid, out garita uuid, out a uuid, out pedro uuid, out juan uuid,
                              out alerta uuid) language plpgsql as $f$
declare u uuid;
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); a := gen_random_uuid(); pedro := gen_random_uuid(); juan := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  foreach u in array array[a, pedro, juan] loop
    perform pg_temp.persona(u, co, 'guard', case u when a then 'Guarda A' when pedro then 'Pedro' else 'Juan' end);
  end loop;
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, garita, a, now() - interval '500 minutes', now() - interval '20 minutes');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', a, now() - interval '470 minutes', now() - interval '470 minutes');
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
  values (a, s, co, now() - interval '21 minutes', now() - interval '21 minutes', true);
  perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
  select x.id into alerta from public.alerts x where x.site_id = s and x.source in ('relief', 'late_start') and private.relief_case_open(x)
   order by (x.severity = 'red') desc, x.created_at desc limit 1;
end $f$;
-- Manda a p_guarda (null = va quien lo toca) a cubrir el puesto. Devuelve null si guardó; si no, "CÓDIGO|pista|mensaje".
create function pg_temp.manda(quien uuid, s uuid, p uuid, p_guarda uuid, p_reemplaza boolean default false) returns text language plpgsql as $f$
declare v_code text; v_hint text; v_msg text;
begin
  perform pg_temp.como(quien);
  begin
    perform public.site_cover_open(p_site => s, p_covered_by => p_guarda, p_until => now() + interval '4 hours', p_note => 'Lo mando yo',
                                   p_eta => now() + interval '10 minutes', p_post => p, p_replace => p_reemplaza);
    execute 'reset role';
    return null;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_hint = pg_exception_hint, v_msg = message_text;
    execute 'reset role';
    return v_code || '|' || coalesce(v_hint, '') || '|' || v_msg;
  end;
end $f$;
create function pg_temp.opciones(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    j := public.site_cover_options(s);
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
-- Lo que esa persona tiene "Va a cubrir" en este sitio.
create function pg_temp.pendientes(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  select coalesce(jsonb_agg(e), '[]'::jsonb) into j from jsonb_array_elements(public.my_cover_pending()) e where e ->> 'site_id' = s::text;
  execute 'reset role';
  return j;
end $f$;
-- "No puedo llegar". Devuelve lo que contesta el servidor o {"error": ...}.
create function pg_temp.no_llego(quien uuid, p_shift uuid, p_motivo text, p_nota text default null) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  begin
    j := public.cover_cant_arrive(p_shift, p_motivo, p_nota);
  exception when others then
    j := jsonb_build_object('error', sqlerrm);
  end;
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.avisos(quien uuid, p_llave text) returns int language sql as $f$
  select count(*)::int from public.push_outbox o where o.user_id = quien and o.dedupe_key like p_llave $f$;
-- Pasan p_min minutos para lo que alguien cubre en este sitio.
create function pg_temp.pasan(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.shift_events set happened_at = happened_at - make_interval(mins => p_min), cover_from = cover_from - make_interval(mins => p_min)
   where site_id = p_site and event in ('covered', 'cover_arrived', 'cover_ended');
  update public.shift_cover_eta t set eta = t.eta - make_interval(mins => p_min)
   where t.event_id in (select e.id from public.shift_events e where e.site_id = p_site);
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); sup3 uuid := gen_random_uuid();
  mon uuid := gen_random_uuid(); mon2 uuid := gen_random_uuid();
  x record; al public.alerts%rowtype; j jsonb; r text := ''; v text; t1 uuid; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa En Camino'), (co2, 'Otra Empresa En Camino');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true), (co2, 'monitoreo', true) on conflict do nothing;
  perform pg_temp.persona(adm, co, 'company_admin', 'Admin Camino');
  perform pg_temp.persona(sup, co, 'supervisor', 'Sahir');
  perform pg_temp.persona(sup2, co, 'supervisor', 'Segundo Supervisor');
  perform pg_temp.persona(sup3, co, 'supervisor', 'Supervisor De Otro Sitio');
  perform pg_temp.persona(mon, co, 'monitoreo', 'Mónica Monitoreo');
  perform pg_temp.persona(mon2, co2, 'monitoreo', 'Monitoreo Ajeno');

  -- ===== C1: el supervisor manda a Pedro. Nadie le pasa por encima sin confirmar =====
  x := pg_temp.vacio(co, sup, sup2);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1a nace la roja "Puesto sin guarda" y el puesto se ofrece sin nadie en camino', al.severity = 'red'
    and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1b mandar a Pedro guarda y la alerta queda en camino, a su nombre' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.pedro and al.severity = 'yellow');
  j := pg_temp.opciones(sup2, x.s) -> 'posts' -> 0 -> 'on_way';
  r := pg_temp.t(r, 'C1c la lista dice quién va, quién lo mandó y que el otro supervisor del sitio puede cambiarlo',
    j ->> 'name' = 'Pedro' and j ->> 'sent_name' = 'Sahir' and (j ->> 'can_replace')::boolean and not (j ->> 'mine')::boolean);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C1d el segundo que manda sin confirmar es rechazado y se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|replace|Pedro ya va en camino%' and al.cover_by = x.pedro);
  r := pg_temp.t(r, 'C1e ese rechazo no dejó nada: Juan no va a ningún lado y Pedro sigue yendo',
    pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1
    and not exists (select 1 from public.shifts sh where sh.site_id = x.s and sh.guard_id = x.juan));
  v := pg_temp.manda(adm, x.s, x.garita, null);
  r := pg_temp.t(r, 'C1f tampoco la administración yendo ella misma, sin confirmar', v like 'CV001|replace|Pedro ya va en camino%');
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C1g mandar otra vez al mismo que ya va no lo duplica (' || coalesce(v, 'guardó') || ')',
    v is not null and v not like 'CV001%' and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1);
  r := pg_temp.t(r, 'C1h un supervisor de otro sitio no puede mandar ni preguntar',
    pg_temp.manda(sup3, x.s, x.garita, x.juan, true) like '42501|%' and pg_temp.opciones(sup3, x.s) ->> 'error' like 'no autorizado%');
  r := pg_temp.t(r, 'C1i un guarda tampoco', pg_temp.manda(x.juan, x.s, x.garita, x.juan, true) like '42501|%');

  -- ===== C2: "Cambiar a quien va", confirmado =====
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan, true);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C2a confirmado, guarda: ahora va Juan' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.juan and al.cover_name = 'Juan');
  r := pg_temp.t(r, 'C2b a Pedro ya no le sale "Va a cubrir" y su turno de cobertura quedó cancelado',
    pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb
    and not exists (select 1 from public.shifts sh where sh.site_id = x.s and sh.guard_id = x.pedro and not sh.cancelled));
  r := pg_temp.t(r, 'C2c a Pedro se le avisa una vez que ya no vaya', pg_temp.avisos(x.pedro, 'cover_off:%') = 1
    and exists (select 1 from public.push_outbox o where o.user_id = x.pedro and o.dedupe_key like 'cover_off:%'
                   and o.title like '%Ya no vaya a%' and o.body like 'Va Juan en su lugar. Lo cambió Segundo Supervisor.%'));
  r := pg_temp.t(r, 'C2d queda escrito en la bitácora del sitio y en la auditoría quién lo cambió',
    exists (select 1 from public.site_log l where l.site_id = x.s and l.body like 'Pedro ya no va a cubrir%Segundo Supervisor mandó a Juan%')
    and exists (select 1 from public.audit_log l where l.action = 'shift_cover_stood_down' and l.target_user = x.pedro and l.actor = sup2));
  r := pg_temp.t(r, 'C2e solo va uno: Juan', (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan
    and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1);
  -- Pasa la hora de Pedro: no sale ninguna alerta contra él (ya no iba).
  perform pg_temp.pasan(x.s, 70);
  perform private.cover_arrival_tick();
  r := pg_temp.t(r, 'C2f vencida la hora, no sale "Dijo que cubría y no ha llegado" contra Pedro',
    not exists (select 1 from public.alerts a where a.site_id = x.s and a.title = 'Dijo que cubría y no ha llegado'));

  -- ===== C3: quien iba no llegó a su hora: la roja vuelve, el botón vuelve y mandar a otro no pide confirmación =====
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C3a Juan no llegó a su hora: la alerta vuelve a rojo y a sonar', al.severity = 'red' and al.cover_state = 'tarde'
    and pg_temp.motor(al.id) = 'tomada_vencida' and private.alarm_repeats(al));
  r := pg_temp.t(r, 'C3b el puesto se ofrece otra vez sin nadie en camino', pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C3c mandar a otro guarda sin confirmar' || coalesce(' (' || v || ')', ''), v is null and al.cover_by = x.pedro and al.cover_state = 'en_camino');
  r := pg_temp.t(r, 'C3d al que no llegó se le avisa que ya no vaya y deja de salirle "Va a cubrir"',
    pg_temp.avisos(x.juan, 'cover_off:%') = 1 and pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb);

  -- ===== C4: "No puedo llegar" =====
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  r := pg_temp.t(r, 'C4a otra persona no puede decir "no puedo llegar" por Pedro', pg_temp.no_llego(x.juan, t1, 'averia') ->> 'error' like 'Usted no va en camino%');
  r := pg_temp.t(r, 'C4b "otro" sin escribir el motivo no se acepta', pg_temp.no_llego(x.pedro, t1, 'otro') ->> 'error' like 'Diga por qué%'
    and pg_temp.no_llego(x.pedro, t1, 'cualquiera') ->> 'error' like 'Diga por qué%');
  n := (select count(*) from public.alerts a where a.site_id = x.s);
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C4c Pedro avisa: la alerta vuelve a rojo al instante, sin esperar su hora (' || j::text || ')',
    (j ->> 'ok')::boolean and al.severity = 'red' and al.cover_state = 'tarde' and pg_temp.motor(al.id) = 'tomada_vencida' and private.alarm_repeats(al));
  r := pg_temp.t(r, 'C4d suena con el motivo a los supervisores de ese sitio, no al de otro sitio',
    exists (select 1 from public.push_outbox o where o.user_id = sup and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
               and o.title like '%Pedro no puede llegar: Accidente o avería%')
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Pedro no puede llegar%')
    and pg_temp.avisos(sup3, '%' || x.alerta || '%') = 0 and pg_temp.avisos(sup3, 'cover%') = 0);
  r := pg_temp.t(r, 'C4e queda escrito en el caso y en la bitácora, con el motivo',
    exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Pedro avisó%no puede llegar%Accidente o avería%')
    and exists (select 1 from public.site_log l where l.site_id = x.s and l.body like 'Pedro avisó%no puede llegar%'));
  r := pg_temp.t(r, 'C4f no es una falta automática: no nace ninguna alerta ni falta contra Pedro',
    (select count(*) from public.alerts a where a.site_id = x.s) = n
    and not exists (select 1 from public.shift_events e where e.site_id = x.s and e.outcome = 'fault'));
  r := pg_temp.t(r, 'C4g a Pedro ya no le sale "Va a cubrir" y el puesto se ofrece otra vez',
    pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb and pg_temp.opciones(sup, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  n := (select count(*) from public.push_outbox);
  j := pg_temp.no_llego(x.pedro, t1, 'averia');
  r := pg_temp.t(r, 'C4h repetirlo (sale de la cola sin señal) no hace nada ni vuelve a sonar', (j ->> 'already')::boolean
    and (select count(*) from public.push_outbox) = n);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C4i se manda a otro sin confirmar nada' || coalesce(' (' || v || ')', ''), v is null
    and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan);
  r := pg_temp.t(r, 'C4j a Pedro, que ya había avisado, no se le manda "ya no vaya"', pg_temp.avisos(x.pedro, 'cover_off:%') = 0);
  -- Juan llega: ya no puede decir "no puedo llegar".
  t1 := (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, ref_id)
  select e.company_id, e.site_id, e.shift_id, e.guard_id, 'cover_arrived', 'app', now(), e.id
    from public.shift_events e where e.shift_id = t1 and e.event = 'covered';
  r := pg_temp.t(r, 'C4k quien ya llegó no puede decir "no puedo llegar": se le dice que use "Me voy"',
    pg_temp.no_llego(x.juan, t1, 'emergencia') ->> 'error' like 'Usted ya marcó su llegada%');

  -- El supervisor iba él mismo y no puede llegar: le suena al otro supervisor del sitio.
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  t1 := (pg_temp.pendientes(sup, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(sup, t1, 'otro', 'Se me ponchó la llanta');
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C4l el supervisor que iba él mismo avisa: roja otra vez y le suena al otro supervisor, con su motivo (' || j::text || ')',
    al.severity = 'red' and al.cover_state = 'tarde'
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Sahir no puede llegar: Se me ponchó la llanta%'));

  -- ===== C5: monitoreo manda a un guarda, no va él =====
  x := pg_temp.vacio(co, sup, sup2);
  j := pg_temp.opciones(mon, x.s);
  r := pg_temp.t(r, 'C5a monitoreo ve qué se puede cubrir en un sitio de su empresa y la lista de guardas',
    j ->> 'sender' = 'monitor' and jsonb_array_length(j -> 'posts') = 1);
  perform pg_temp.como(mon);
  n := jsonb_array_length(public.site_cover_candidates(x.s));
  reset role;
  perform pg_temp.como(sup);
  r := pg_temp.t(r, 'C5b es la misma lista de guardas que ve el supervisor', n = jsonb_array_length(public.site_cover_candidates(x.s)) and n >= 3);
  reset role;
  v := pg_temp.manda(mon, x.s, x.garita, null);
  r := pg_temp.t(r, 'C5c monitoreo no puede ir él mismo (' || coalesce(v, 'guardó') || ')', v like '%Monitoreo no cubre en persona%');
  v := pg_temp.manda(mon, x.s, x.garita, x.pedro);
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C5d monitoreo manda a Pedro: guarda, en camino, y queda anotado quién lo mandó' || coalesce(' (' || v || ')', ''),
    v is null and al.cover_state = 'en_camino' and al.cover_by = x.pedro and al.response_name = 'Mónica Monitoreo'
    and exists (select 1 from public.shift_events e where e.site_id = x.s and e.event = 'covered' and e.covered_by = x.pedro
                   and e.actor_id = mon and e.actor_role = 'monitor'));
  perform pg_temp.como(sup);
  r := pg_temp.t(r, 'C5e el supervisor del sitio lo ve en su fila: en camino, Pedro',
    exists (select 1 from public.alerts a where a.id = x.alerta and a.cover_state = 'en_camino' and a.cover_name = 'Pedro'));
  reset role;
  v := pg_temp.manda(sup, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C5f gana el primero: al supervisor que manda después se le dice quién va', v like 'CV001|replace|Pedro ya va en camino%');
  v := pg_temp.manda(mon, x.s, x.garita, x.juan, true);
  r := pg_temp.t(r, 'C5g monitoreo puede cambiar al que mandó monitoreo' || coalesce(' (' || v || ')', ''), v is null
    and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro, true);
  r := pg_temp.t(r, 'C5h el supervisor del sitio puede cambiar al que mandó monitoreo' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.manda(mon, x.s, x.garita, x.juan, true);
  r := pg_temp.t(r, 'C5i monitoreo NO puede quitar al que mandó el supervisor, ni confirmando (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|no|Pedro ya va en camino%lo mandó Sahir%' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.pedro);
  r := pg_temp.t(r, 'C5j y la lista se lo dice: no puede cambiarlo',
    not (pg_temp.opciones(mon, x.s) -> 'posts' -> 0 -> 'on_way' ->> 'can_replace')::boolean);
  -- Pedro no puede llegar: monitoreo ya puede mandar a otro.
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(x.pedro, t1, 'emergencia');
  v := pg_temp.manda(mon, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C5k si quien va avisa que no puede llegar, monitoreo manda a otro' || coalesce(' (' || v || ')', ''), v is null);
  -- A quien mandó monitoreo y no puede llegar: monitoreo se entera aunque la alerta no le suene.
  t1 := (pg_temp.pendientes(x.juan, x.s) -> 0 ->> 'shift_id')::uuid;
  j := pg_temp.no_llego(x.juan, t1, 'averia');
  r := pg_temp.t(r, 'C5l si no puede llegar a quien mandó monitoreo, monitoreo recibe el aviso', pg_temp.avisos(mon, 'cover_cant:%') = 1);
  r := pg_temp.t(r, 'C5m monitoreo de otra empresa no puede mandar ni preguntar',
    pg_temp.manda(mon2, x.s, x.garita, x.pedro) like '42501|%' and pg_temp.opciones(mon2, x.s) ->> 'error' like 'no autorizado%');
  update public.company_modules set enabled = false where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C5n con el módulo de monitoreo apagado, monitoreo no manda', pg_temp.manda(mon, x.s, x.garita, x.pedro) like '42501|%');
  update public.company_modules set enabled = true where company_id = co and module = 'monitoreo';

  -- ===== C6: cubrir el TURNO que corre (no el puesto) sigue las mismas reglas =====
  x := pg_temp.vacio(co, sup, sup2);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.a, now() - interval '20 minutes', now() + interval '460 minutes') returning id into t1;
  perform private.shift_rules_tick(); perform private.start_tick();
  perform pg_temp.como(sup);
  perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.pasan(x.s, 1);  -- lo mandaron hace un minuto (en la prueba todo ocurre en el mismo instante)
  perform pg_temp.como(sup2);
  begin
    perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes');
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C6a cubrir el turno con Pedro en camino, sin confirmar: rechazado (' || v || ')', v like 'CV001|Pedro ya va en camino%');
  perform pg_temp.como(sup2);
  perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes', true);
  reset role;
  r := pg_temp.t(r, 'C6b confirmado: va Juan, el turno queda cubierto por él y a Pedro se le avisa',
    (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.juan and private.shift_state(t1) ->> 'state' = 'cubierto_camino'
    and private.shift_facts(t1) ->> 'covered_by' = x.juan::text
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb and pg_temp.avisos(x.pedro, 'cover_off:%') >= 1
    and exists (select 1 from public.audit_log l where l.action = 'shift_cover_stood_down' and l.target_user = x.pedro and l.actor = sup2));
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'C6c la lista de turnos también dice quién va', j -> 'shifts' -> 0 -> 'on_way' ->> 'name' = 'Juan');

  -- ===== C7 a C11: tercera vuelta del revisor (PR 213). Cada una fallaba con el commit 26c64d5. =====

  -- C7: "No puedo llegar" entra cuando su hora YA venció (se accidentó sin señal): igual suena con el motivo y queda en el caso.
  x := pg_temp.vacio(co, sup, sup2);
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  t1 := (pg_temp.pendientes(x.pedro, x.s) -> 0 ->> 'shift_id')::uuid;
  perform pg_temp.pasan(x.s, 70);
  perform private.cover_arrival_tick();
  select * into al from public.alerts where id = x.alerta;
  r := pg_temp.t(r, 'C7a pasó su hora: la alerta ya está en rojo "no llegó"', al.severity = 'red' and al.cover_state = 'tarde');
  j := pg_temp.no_llego(x.pedro, t1, 'averia', 'choqué');
  r := pg_temp.t(r, 'C7b el aviso que entra tarde suena con el motivo a los supervisores del sitio (' || j::text || ')',
    (j ->> 'ok')::boolean and j ->> 'already' is null
    and exists (select 1 from public.push_outbox o where o.user_id = sup2 and o.dedupe_key like 'alert_ring:' || x.alerta || ':%'
                   and o.title like '%Pedro no puede llegar: Accidente o avería%'));
  r := pg_temp.t(r, 'C7c y el motivo queda en el caso, no solo en la bitácora',
    exists (select 1 from public.alert_messages m where m.alert_id = x.alerta and m.body like '%Pedro avisó%no puede llegar%choqué%')
    and pg_temp.pendientes(x.pedro, x.s) = '[]'::jsonb);

  -- C8: puesto de DOS guardas, vacío (R6): se manda a los dos sin quitar a nadie; con el cupo lleno, el tercero pide confirmar.
  x := pg_temp.vacio(co, sup, sup2);
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  v := pg_temp.manda(sup, x.s, x.garita, x.pedro);
  r := pg_temp.t(r, 'C8a con un lugar libre, la lista no pide cambiar a nadie', v is null
    and pg_temp.opciones(sup2, x.s) -> 'posts' -> 0 -> 'on_way' = 'null'::jsonb);
  perform pg_temp.pasan(x.s, 1);
  v := pg_temp.manda(sup2, x.s, x.garita, x.juan);
  r := pg_temp.t(r, 'C8b puesto de dos: mandar al segundo no quita al primero' || coalesce(' (' || v || ')', ''), v is null
    and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1 and jsonb_array_length(pg_temp.pendientes(x.juan, x.s)) = 1
    and pg_temp.avisos(x.pedro, 'cover_off:%') = 0 and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);
  perform pg_temp.pasan(x.s, 1);
  v := pg_temp.manda(sup, x.s, x.garita, null);
  r := pg_temp.t(r, 'C8c cupo lleno: el tercero no entra sin confirmar y se le dice quién va (' || coalesce(v, 'guardó') || ')',
    v like 'CV001|replace|Juan ya va en camino%' and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);
  v := pg_temp.manda(sup, x.s, x.garita, null, true);
  r := pg_temp.t(r, 'C8d confirmado: sale el último que mandaron y el otro sigue' || coalesce(' (' || v || ')', ''), v is null
    and jsonb_array_length(pg_temp.pendientes(x.pedro, x.s)) = 1 and pg_temp.pendientes(x.juan, x.s) = '[]'::jsonb
    and pg_temp.avisos(x.juan, 'cover_off:%') = 1 and pg_temp.avisos(x.pedro, 'cover_off:%') = 0
    and (select count(*) from private.post_on_way(x.s, x.garita)) = 2);

  -- C9: tarjeta de relevo, dos personas tocan "Voy a cubrir yo": a la segunda se le dice quién va; confirmando, la reemplaza.
  x := pg_temp.vacio(co, sup, sup2);
  perform pg_temp.como(adm);
  perform public.relief_decide(x.garita, 'supervisor', 'voy yo');
  reset role;
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(sup2);
  begin
    perform public.relief_decide(x.garita, 'supervisor', 'voy yo');
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C9a relevo: al segundo que toca "Voy a cubrir yo" se le dice quién va (' || v || ')',
    v like 'CV001|Admin Camino ya va en camino%' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = adm);
  r := pg_temp.t(r, 'C9b y la bitácora no dice que el segundo va a cubrir',
    not exists (select 1 from public.site_log l where l.site_id = x.s and l.body like '%Segundo Supervisor va a cubrir el puesto%'));
  perform pg_temp.como(sup2);
  begin
    perform public.relief_decide(x.garita, 'supervisor', 'voy yo', true);
    v := 'guardó';
  exception when others then
    v := sqlstate || '|' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C9c confirmando, la segunda persona reemplaza a la primera y a esta se le avisa (' || v || ')',
    v = 'guardó' and (select o.user_id from private.post_on_way(x.s, x.garita) o) = sup2 and pg_temp.avisos(adm, 'cover_off:%') = 1
    and (select array_agg(c.covering_id) from public.shift_coverages c where c.post_id = x.garita and c.kind = 'supervisor' and c.ended_at is null) = array[sup2]);

  -- C10: un "No puedo llegar" guardado sin señal entra después de que lo cambiaron y lo VOLVIERON a mandar: no tumba el envío nuevo.
  x := pg_temp.vacio(co, sup, sup2);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.garita, x.a, now() - interval '20 minutes', now() + interval '460 minutes') returning id into t1;
  perform private.shift_rules_tick(); perform private.start_tick();
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes'); reset role;
  perform pg_temp.pasan(x.s, 30);
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.juan, null, 'Lo mando yo', now() + interval '10 minutes', true); reset role;
  perform pg_temp.pasan(x.s, 5);
  perform pg_temp.como(sup); perform public.shift_cover(t1, x.pedro, null, 'Lo mando yo', now() + interval '10 minutes', true); reset role;
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(x.pedro);
  j := public.cover_cant_arrive(t1, 'averia', null, now() - interval '20 minutes');
  reset role;
  r := pg_temp.t(r, 'C10a el aviso de hace 20 min era del envío anterior: no tumba el de ahora (' || j::text || ')',
    (j ->> 'already')::boolean and (select o.user_id from private.post_on_way(x.s, x.garita) o) = x.pedro);
  perform pg_temp.como(x.pedro);
  j := public.cover_cant_arrive(t1, 'averia', null, now());
  reset role;
  r := pg_temp.t(r, 'C10b uno de ahora sí cuenta (' || j::text || ')',
    j ->> 'already' is null and not exists (select 1 from private.post_on_way(x.s, x.garita)));

  -- C11: guardar una cobertura no queda abierto a cualquiera (al cambiarle la firma había perdido el cierre de permisos).
  r := pg_temp.t(r, 'C11 private.shift_cover_do no la puede llamar un usuario directamente',
    not has_function_privilege('authenticated', 'private.shift_cover_do(uuid,uuid,timestamptz,text,boolean,timestamptz,boolean)', 'execute')
    and not has_function_privilege('anon', 'private.shift_cover_do(uuid,uuid,timestamptz,text,boolean,timestamptz,boolean)', 'execute'));

  raise exception E'\nINFORME:%', r;
end $$;
