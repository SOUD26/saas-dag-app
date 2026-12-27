-- La alarma se repite hasta que alguien atienda, sube si nadie tiene dónde recibir, y la web escucha
-- (PR 2 y 3 del plan de arreglos, migración 20261221153700). Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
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
create function pg_temp.al(p_co uuid, p_site uuid, p_sev text, p_title text, p_kind text) returns uuid language plpgsql as $f$
declare a uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, source, source_id, severity, title, detail, kind)
  values (a, p_co, p_site, 'other', gen_random_uuid(), p_sev, p_title, 'detalle', p_kind);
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

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s_solo uuid := gen_random_uuid();
  adm uuid; sup uuid; mon uuid; g uuid; adm2 uuid;
  ses_sup uuid; ses_web uuid := gen_random_uuid(); ses_adm uuid;
  a0 uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid;
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  r text := ''; n int; k int; j jsonb; v text;
begin
  insert into public.companies (id, name, alert_escalation_minutes) values (co, 'Empresa Repite', 10), (co2, 'Empresa Ajena', 10);
  adm := pg_temp.mk('company_admin', co, 'Admin');
  sup := pg_temp.mk('supervisor', co, 'Supervisor');
  mon := pg_temp.mk('monitoreo', co, 'Monitoreo');
  g := pg_temp.mk('guard', co, 'Guarda', 'guardarepite');
  adm2 := pg_temp.mk('company_admin', co2, 'Admin Ajeno');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio R', 14.6, -90.5), (s_solo, co, 'Sitio sin supervisor', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);

  -- ══ 1. Nadie tiene dónde recibir: el caso lo dice una vez, y suena cuando alguien se conecta ══
  r := pg_temp.t(r, 'U1 sin teléfono ni página abierta, nadie "tiene dónde recibir"', not private.can_hear(sup) and not private.can_hear(adm));
  a0 := pg_temp.al(co, s, 'red', 'Roja sin nadie', p_kind => 'otro');
  a5 := pg_temp.al(co, s_solo, 'orange', 'Naranja en sitio sin supervisor', p_kind => 'otro');
  perform private.alert_ladder_tick(); perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'U2 siguen abiertas y no se dice que le sonaron a alguien',
    (select count(*) from public.alerts where id in (a0, a5) and case_state = 'open' and step is null) = 2 and pg_temp.who(a0, 'true') = '' and pg_temp.who(a5, 'true') = '');
  r := pg_temp.t(r, 'U3 el caso dice que nadie puede recibirla, una sola vez',
    (select count(*) from public.alert_messages m where m.alert_id = a0 and m.body like 'Nadie tiene dónde recibir esta alerta%') = 1);
  ses_adm := pg_temp.phone(adm, co);
  perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'U4 se conecta el administrador: le suena en esa vuelta, y queda con él',
    pg_temp.who(a0, 'true') = 'Admin,Monitoreo,Supervisor' and (select step = 3 and case_state = 'escalated' from public.alerts where id = a0));
  r := pg_temp.t(r, 'U5 también la del sitio sin supervisor', pg_temp.who(a5, 'true') = 'Admin,Monitoreo');
  delete from public.device_tokens where session_id = ses_adm; delete from auth.sessions where id = ses_adm;
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id in (a0, a5);

  -- ══ 2. Con teléfono: no sube sola, y la roja se repite cada 5 min ══
  ses_sup := pg_temp.phone(sup, co);
  r := pg_temp.t(r, 'R1 con teléfono y sesión viva sí tiene dónde recibir', private.can_hear(sup));
  a1 := pg_temp.al(co, s, 'red', 'Roja que se repite', p_kind => 'otro');
  r := pg_temp.t(r, 'R2 nace abierta (no sube sola) y avisa solo al supervisor',
    (select case_state = 'open' from public.alerts where id = a1) and pg_temp.who(a1, 'true') = 'Supervisor');
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R3 antes de 5 min no repite', pg_temp.who(a1, $q$o.dedupe_key like 'alert_ring:%'$q$) = '');
  perform pg_temp.ago(a1, 6);
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R4 a los 5 min vuelve a sonar al supervisor (vez 1)',
    pg_temp.who(a1, $q$o.dedupe_key like 'alert_ring:%' and o.data ->> 'ring' = '1' and o.title like '🔴 Sin atender hace%'$q$) = 'Supervisor');
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R5 el reloj no repite dos veces seguidas', (select count(*) from public.push_outbox where subject_id = a1 and dedupe_key like 'alert_ring:%') = 1);
  perform pg_temp.ago(a1, 6);
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R6 y otra vez a los 10 min (vez 2)', (select count(*) from public.push_outbox where subject_id = a1 and dedupe_key like 'alert_ring:%') = 2);
  r := pg_temp.t(r, 'R7 los avisos repetidos reemplazan al anterior en el teléfono (misma llave de aviso)',
    (select count(distinct o.data ->> 'notice_key') from public.push_outbox o where o.subject_id = a1) = 1);

  -- Sube por plazo: 8 minutos en el supervisor y 10 en monitoreo. Quien ya la oía la sigue oyendo.
  perform pg_temp.phone(mon, co); ses_adm := pg_temp.phone(adm, co);
  update public.alerts set step_since = now() - interval '8 minutes' where id = a1;
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R8 a los 8 min pasa a monitoreo, y el caso dice por qué; a la administración todavía no',
    (select step = 2 and case_state = 'open' from public.alerts where id = a1)
    and exists (select 1 from public.alert_messages m where m.alert_id = a1 and m.body = 'Nadie la atendió en 8 minutos. Le toca a monitoreo.')
    and pg_temp.who(a1, $q$o.title like '⏱ Nadie la atendió: %'$q$) = 'Monitoreo,Supervisor');
  select count(*) into k from public.push_outbox where subject_id = a1;
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R9 subir cuenta como sonido: no repite en el mismo minuto', (select count(*) from public.push_outbox where subject_id = a1) = k);
  update public.alerts set step_since = now() - interval '10 minutes' where id = a1;
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R9b a los 10 min más pasa a la administración', (select step = 3 and case_state = 'escalated' and escalated_auto from public.alerts where id = a1));
  perform pg_temp.ago(a1, 6);
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R10 ya arriba, la repetición suena a supervisor, administrador y monitoreo',
    pg_temp.who(a1, $q$o.dedupe_key like 'alert_ring:%' and o.title like '🔴 Sin atender hace%' and o.data ->> 'ring' = '5'$q$) = 'Admin,Monitoreo,Supervisor');

  -- Alguien la toma con su hora: deja de sonar. Si no llega a su hora, vuelve.
  update public.alerts set attend_state = 'en_camino', attend_how = 'va', attend_by = sup, attend_name = 'Supervisor', attend_eta = now() + interval '5 minutes' where id = a1;
  perform pg_temp.ago(a1, 6);
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R11 con alguien en camino deja de repetir', n = 0);
  update public.alerts set attend_eta = now() - interval '1 minute' where id = a1;
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R12 no llegó a su hora: vuelve a sonar', n = 1 and (select attend_state = 'tarde' from public.alerts where id = a1));
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id = a1;
  perform pg_temp.ago(a1, 6);
  r := pg_temp.t(r, 'R13 resuelta ya no suena', private.alert_ladder_tick() = 0);
  delete from public.device_tokens where user_id in (adm, mon); delete from auth.sessions where user_id in (adm, mon);

  -- Un caso naranja que SUBE a rojo (mismo hecho, un solo caso) suena como roja en ese momento, por el camino de siempre
  declare
    m1 uuid; m2 uuid;
  begin
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
    values (co, s, g, 'late_start', gen_random_uuid(), 'orange', 'El guarda no ha iniciado su turno', 'Sitio R: debía entrar', 'no_inicio_turno')
    returning id into m1;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
    values (co, s, g, 'late_start', gen_random_uuid(), 'red', 'El puesto sigue sin guarda (30 min)', 'Sitio R: confirme si viene', 'puesto_sigue_sin_guarda');
    r := pg_temp.t(r, 'M1 el segundo aviso del mismo hecho no crea otra alerta: sube la primera a roja',
      (select severity = 'red' and title = 'El puesto sigue sin guarda (30 min)' and case_state = 'open' from public.alerts where id = m1)
      and (select count(*) from public.alerts where site_id = s and source = 'late_start') = 1);
    r := pg_temp.t(r, 'M2 al subir a roja le suena al supervisor como roja (con su texto, no "sin atender")',
      pg_temp.who(m1, $q$o.dedupe_key like 'alert_ring:%' and o.data ->> 'sev' = 'red' and o.data ? 'ring' and o.title = '🔴 El puesto sigue sin guarda (30 min)'$q$) = 'Supervisor');
    r := pg_temp.t(r, 'M3 y ya no existe el aviso aparte que no sonaba en la web',
      not exists (select 1 from public.push_outbox o where o.dedupe_key like 'case_up:%'));
    update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id = m1;
    -- Sin nadie que reciba, la subida a roja pasa de inmediato a la administración
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
    values (co, s_solo, g, 'late_start', gen_random_uuid(), 'yellow', 'Aviso amarillo', 'x', 'viejo_inicio') returning id into m2;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind)
    values (co, s_solo, g, 'late_start', gen_random_uuid(), 'red', 'El puesto sigue sin guarda (30 min)', 'x', 'puesto_sigue_sin_guarda');
    r := pg_temp.t(r, 'M4 sube a roja sin nadie que reciba: sigue abierta, y el caso lo dice',
      (select severity = 'red' and case_state = 'open' and step is null from public.alerts where id = m2)
      and exists (select 1 from public.alert_messages m where m.alert_id = m2 and m.body like 'Nadie tiene dónde recibir esta alerta%'));
    update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id = m2;
  end;

  a2 := pg_temp.al(co, s, 'orange', 'Naranja', p_kind => 'otro');
  perform pg_temp.ago(a2, 60);
  r := pg_temp.t(r, 'R14 una naranja no se repite', private.alert_ladder_tick() = 0);
  a3 := pg_temp.al(co, s, 'red', 'Roja de ayer', p_kind => 'otro');
  update public.alerts set created_at = now() - interval '25 hours' where id = a3;
  perform pg_temp.ago(a3, 60);
  r := pg_temp.t(r, 'R15 una roja de ayer que nadie lleva sigue sonando: no se calla sola', private.alert_ladder_tick() = 1);
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id in (a2, a3);

  -- El supervisor se queda sin teléfono con una roja abierta: no espera sus minutos, sube al siguiente que pueda oír
  a4 := pg_temp.al(co, s, 'red', 'Roja y el supervisor cierra sesión', p_kind => 'otro');
  delete from auth.sessions where id = ses_sup; perform pg_temp.phone(mon, co);
  n := private.alert_ladder_tick();
  r := pg_temp.t(r, 'R16 el paso se quedó sin nadie: sube en esa vuelta, y el caso dice por qué',
    (select step = 2 and case_state = 'open' from public.alerts where id = a4) and pg_temp.who(a4, $q$o.title like '⏱%'$q$) = 'Monitoreo,Supervisor'
    and exists (select 1 from public.alert_messages m where m.alert_id = a4 and m.body = 'Quien debía atenderla no tiene dónde recibirla. Le toca a monitoreo.'));
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id = a4;
  delete from public.device_tokens where user_id = mon; delete from auth.sessions where user_id = mon;

  -- ══ 3. La web escucha ══
  insert into auth.sessions (id, user_id) values (ses_web, sup);
  perform pg_temp.as_user(sup, ses_web);
  j := public.web_listen(false, false);
  reset role;
  r := pg_temp.t(r, 'W1 página abierta sin sonido ni permiso NO cuenta como "tiene dónde recibir"', not private.can_hear(sup));
  perform pg_temp.as_user(sup, ses_web);
  j := public.web_listen(true, false);
  r := pg_temp.t(r, 'W2 la franja sabe que este navegador suena', (public.my_push_status() ->> 'web_here')::boolean);
  reset role;
  r := pg_temp.t(r, 'W3 página abierta que suena sí cuenta', private.can_hear(sup));
  a0 := pg_temp.al(co, s, 'red', 'Roja para la web', p_kind => 'otro');
  r := pg_temp.t(r, 'W4 con la página del supervisor sonando, la roja no sube sola', (select case_state = 'open' from public.alerts where id = a0));
  perform pg_temp.as_user(sup, ses_web);
  j := public.web_listen(true, false);
  select x into j from jsonb_array_elements(j -> 'rings') x where x #>> '{data,alert_id}' = a0::text;
  r := pg_temp.t(r, 'W5 la página recibe lo que le toca sonar (la roja nueva, marcada como roja)',
    j ->> 'kind' = 'alert' and j #>> '{data,sev}' = 'red' and j #>> '{data,ring}' = '0');
  perform public.web_heard(array[(j ->> 'id')::uuid]);
  j := public.web_listen(true, false);
  r := pg_temp.t(r, 'W6 lo que ya sonó no se vuelve a entregar',
    not exists (select 1 from jsonb_array_elements(j -> 'rings') x where x #>> '{data,alert_id}' = a0::text));
  reset role;
  perform pg_temp.as_user(adm);
  j := public.alert_rings(a0);
  r := pg_temp.t(r, 'W7 el caso dice a quién se avisó y que sonó en su página',
    jsonb_array_length(j) = 1 and j #>> '{0,name}' = 'Supervisor' and (j #>> '{0,web}')::boolean and j #>> '{0,state}' = 'ok');
  v := (public.company_push_status() -> 0)::text;
  r := pg_temp.t(r, 'W8 "Quién recibe avisos" cuenta la página abierta del supervisor',
    exists (select 1 from jsonb_array_elements(public.company_push_status()) x where x ->> 'name' = 'Supervisor' and (x ->> 'web')::boolean));
  reset role;
  perform pg_temp.as_user(adm2);
  r := pg_temp.t(r, 'W9 el administrador de otra empresa no ve a quién se avisó', public.alert_rings(a0) = '[]'::jsonb);
  reset role;
  perform pg_temp.as_user(g);
  r := pg_temp.t(r, 'W10 el guarda no se anota como página que escucha', public.web_listen(true, true) -> 'rings' = '[]'::jsonb
    and not exists (select 1 from public.web_listeners w where w.user_id = g));
  reset role;
  update public.web_listeners set last_seen = now() - interval '2 minutes' where session_id = ses_web;
  r := pg_temp.t(r, 'W11 página cerrada (sin señal de vida hace 2 min) deja de contar', not private.can_hear(sup));
  update public.alerts set resolved_at = now(), resolved_name = 'Prueba' where id = a0;
  update public.push_outbox set last_error = 'sin teléfono registrado', tries = 1 where subject_id = a1 and user_id = adm;
  perform pg_temp.as_user(adm);
  r := pg_temp.t(r, 'W12 el caso dice quién NO tenía dónde recibir',
    exists (select 1 from jsonb_array_elements(public.alert_rings(a1)) x where x ->> 'name' = 'Admin' and x ->> 'state' = 'nowhere'));
  reset role;

  -- ══ 4. Pánico: en la cola, sube, se repite y el reabierto suena a todos ══
  ses_sup := pg_temp.phone(sup, co);
  perform pg_temp.as_user(g);
  perform public.trigger_panic(p1, s, null, 14.6, -90.5, now());
  reset role;
  r := pg_temp.t(r, 'P1 el pánico entra a la cola: supervisor y monitoreo al instante, administración todavía no',
    pg_temp.who(p1, $q$o.kind = 'panic'$q$) = 'Monitoreo,Supervisor'
    and (select escalated_at is null and push_sent_at is not null from public.panic_events where id = p1));
  r := pg_temp.t(r, 'P2 el aviso lleva lo que la sirena del teléfono necesita',
    (select o.data ->> 'event_id' = p1::text and o.data ->> 'sender_name' = 'Guarda' and o.data ->> 'site_name' = 'Sitio R'
       from public.push_outbox o where o.subject_id = p1 and o.user_id = sup and o.kind = 'panic'));
  update public.panic_events set created_at = now() - interval '3 minutes', happened_at = now() - interval '3 minutes' where id = p1;
  n := private.panic_admin_tick();
  r := pg_temp.t(r, 'P3 a los 2 min sin atender sube a la administración',
    (select escalated_at is not null from public.panic_events where id = p1)
    and pg_temp.who(p1, $q$o.dedupe_key like 'panic_esc:%'$q$) = 'Admin');
  r := pg_temp.t(r, 'P4 subir no cuenta dos veces', private.panic_admin_tick() = 0);
  perform pg_temp.ago(p1, 6);
  n := private.panic_admin_tick();
  r := pg_temp.t(r, 'P5 a los 5 min sin atender vuelve a sonar a supervisor, monitoreo y administración',
    pg_temp.who(p1, $q$o.kind = 'panic' and o.data ->> 'ring' = '2'$q$) = 'Admin,Monitoreo,Supervisor');
  set local role service_role;
  select count(*) into n from public.push_outbox_tokens(array(select o.id from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic' and o.user_id = sup));
  reset role;
  r := pg_temp.t(r, 'F1 sin atender, la sirena pendiente del supervisor sí tiene a qué teléfono ir', n >= 1);
  perform pg_temp.as_user(sup, ses_sup);
  perform public.attend_panic(p1, now() + interval '8 minutes');
  reset role;
  set local role service_role;
  select count(*) into n from public.push_outbox_tokens(array(select o.id from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic'));
  reset role;
  r := pg_temp.t(r, 'F2 atendido: un reintento de la sirena pendiente ya no va a ningún teléfono', n = 0);
  r := pg_temp.t(r, 'F3 y las sirenas sin entregar quedan vencidas, con el motivo escrito',
    not exists (select 1 from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic' and o.sent_at is null and o.expires_at > now())
    and exists (select 1 from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic' and o.last_error like 'ya no hizo falta%'));
  perform pg_temp.as_user(adm);
  r := pg_temp.t(r, 'F4 el caso lo dice como "ya no hizo falta", no como fallo',
    exists (select 1 from jsonb_array_elements(public.alert_rings((select id from public.alerts where source = 'panic' and source_id = p1))) x where x ->> 'state' = 'moot'));
  reset role;
  r := pg_temp.t(r, 'P6 atendido: se calla la sirena de los demás, no la de quien atendió',
    pg_temp.who(p1, $q$o.kind = 'panic_attended'$q$) = 'Admin,Monitoreo');
  perform pg_temp.ago(p1, 6);
  r := pg_temp.t(r, 'P7 atendido ya no se repite', private.panic_admin_tick() = 0);
  update public.panic_events set help_eta = now() - interval '1 minute' where id = p1;
  n := private.panic_help_tick();
  r := pg_temp.t(r, 'P8 nadie marcó llegada: vuelve a sonar a TODOS (antes solo a la administración)',
    n = 1 and pg_temp.who(p1, $q$o.kind = 'panic' and o.data ->> 'ring' = '3' and o.body like 'La ayuda no marcó llegada%'$q$) = 'Admin,Monitoreo,Supervisor');
  set local role service_role;
  select count(*) into n from public.push_outbox_tokens(array(select o.id from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic' and o.data ->> 'ring' = '3' and o.user_id = sup));
  reset role;
  r := pg_temp.t(r, 'F5 reabierto: la sirena nueva sí sale', n >= 1);
  delete from auth.sessions where id = ses_sup; -- el supervisor cerró sesión con la sirena sonando
  update public.alerts set case_state = 'closed', closed_at = now(), closed_name = 'Admin', case_outcome = 'justified', reviewed_at = now(), review_outcome = 'justified'
   where source = 'panic' and source_id = p1;
  r := pg_temp.t(r, 'P9 al cerrarse se avisa a todos para apagar la sirena',
    (select closed_at is not null from public.panic_events where id = p1)
    and pg_temp.who(p1, $q$o.kind = 'panic_closed'$q$) = 'Admin,Monitoreo,Supervisor');
  set local role service_role;
  select count(*) into n from public.push_outbox_tokens(array(select o.id from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic_closed'));
  r := pg_temp.t(r, 'P10 el apagado llega también a los teléfonos cuya sesión ya terminó (los dos del supervisor)', n = 2);
  select count(*) into n from public.push_outbox_tokens(array(select o.id from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic'));
  r := pg_temp.t(r, 'P11 pero ese teléfono ya no recibe alarmas nuevas', n = 0);
  reset role;

  -- Nadie tiene dónde recibir: la administración entra desde el primer segundo
  perform pg_temp.as_user(g);
  perform public.trigger_panic(p2, s, null, 14.6, -90.5, now());
  reset role;
  r := pg_temp.t(r, 'P12 sin supervisor ni monitoreo que reciban, la administración suena desde el primer segundo',
    pg_temp.who(p2, $q$o.kind = 'panic'$q$) = 'Admin,Monitoreo,Supervisor'
    and (select escalated_at is not null from public.panic_events where id = p2));
  -- El primer aviso no se pudo encolar (fallo al nacer): el reloj lo vuelve a intentar
  delete from public.push_outbox where subject_id = p2;
  delete from private.alarm_rings where subject_id = p2;
  update public.panic_events set push_sent_at = null where id = p2;
  n := private.panic_admin_tick();
  r := pg_temp.t(r, 'P13 si el primer aviso no llegó a la cola, el reloj de 30 s lo reintenta',
    pg_temp.who(p2, $q$o.kind = 'panic'$q$) = 'Admin,Monitoreo,Supervisor');
  perform pg_temp.as_user(adm);
  r := pg_temp.t(r, 'P14 el caso del pánico dice a quién se avisó',
    jsonb_array_length(public.alert_rings((select id from public.alerts where source = 'panic' and source_id = p2))) = 3);
  reset role;

  raise exception E'\nINFORME:%', r;
end $$;
