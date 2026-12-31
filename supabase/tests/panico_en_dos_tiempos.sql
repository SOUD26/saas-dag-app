-- Prueba: el pánico en dos tiempos (PR 6 del plan de arreglos, falla H-06, 2026-12-23).
-- Antes: private.panic_create hacía todo en una operación; el aviso a los compañeros (lo caro) y el número de caso (un
-- candado compartido) iban dentro de ella y cualquier espera deshacía el pánico entero.
-- Ahora: primer tiempo = pánico + aviso a la cadena + alerta + bitácora, y se confirma solo. Segundo tiempo = compañeros
-- + número de caso si faltó, en OTRA transacción: la dispara private.panic_finish_kick (pg_net → public.panic_finish_call)
-- y, de respaldo, el reloj. Aquí pg_net es un anotador (net.llamadas): pg_temp.segundo hace la llamada que pg_net haría.
-- Lo que necesita conexiones separadas (cuándo se confirma y cuándo ve otra conexión cada aviso, candado ocupado,
-- llamada cortada) está en dos_conexiones/panico_con_la_base_ocupada.sh.
-- D5 y las partes con la numeración ocupada son el caso C15 de docs/disenos/numero-de-caso.md.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.anon() returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
end $f$;
create function pg_temp.code(q text) returns text language plpgsql as $f$
begin execute q; return 'sin error';
exception when others then return sqlstate; end $f$;
-- Cuántas sirenas de este pánico tiene esa persona en la cola.
create function pg_temp.sirenas(ev uuid, u uuid) returns int language sql as $f$
  select count(*)::int from public.push_outbox o where o.subject_id = ev and o.kind = 'panic' and o.user_id = u $f$;
-- Cuántas veces se disparó el segundo tiempo de este pánico.
create function pg_temp.disparos(ev uuid) returns int language sql as $f$
  select count(*)::int from net.llamadas l where l.url like '%/rest/v1/rpc/panic_finish_call' and l.body ->> 'p_event' = ev::text $f$;
-- Hace la llamada que pg_net haría con el último disparo: sin sesión (anon) y con su boleto.
create function pg_temp.segundo(ev uuid) returns boolean language plpgsql as $f$
declare v_t uuid; v_ok boolean;
begin
  select (l.body ->> 'p_ticket')::uuid into v_t from net.llamadas l
   where l.url like '%/rest/v1/rpc/panic_finish_call' and l.body ->> 'p_event' = ev::text order by l.id desc limit 1;
  perform pg_temp.anon();
  v_ok := public.panic_finish_call(v_t, ev);
  reset role;
  return v_ok;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); garita uuid := gen_random_uuid(); porton uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); baja uuid := gen_random_uuid();
  co2 uuid := gen_random_uuid(); otro uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid(); p6 uuid := gen_random_uuid(); p7 uuid := gen_random_uuid(); p8 uuid := gen_random_uuid();
  uid uuid; r text := ''; v text; n int; n2 int; al public.alerts%rowtype; ok boolean; p9 uuid := gen_random_uuid(); p10 uuid := gen_random_uuid();
  tk_a text := 'llave-dos-tiempos-a';
begin
  insert into public.companies (id, name) values (co, 'Empresa Dos Tiempos'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, mon, a, b, baja, otro] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email, phone) values
    (adm, co, 'company_admin', 'Admin Tiempos', null, adm || '@prueba.invalid', '50200000001'),
    (sup, co, 'supervisor', 'Sup Tiempos', null, sup || '@prueba.invalid', '50200000002'),
    (mon, co, 'monitoreo', 'Mon Tiempos', null, mon || '@prueba.invalid', '50200000003'),
    (a, co, 'guard', 'Guarda A', 'tiemposa', null, '50200000004'),
    (b, co, 'guard', 'Guarda B', 'tiemposb', null, '50200000005'),
    (baja, co, 'guard', 'Guarda Baja', 'tiemposbaja', null, null),
    (otro, co2, 'guard', 'Guarda Ajeno', 'tiemposajeno', null, null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co), (b, s, co), (baja, s, co);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (garita, co, s, 'Garita', 1), (porton, co, s, 'Portón', 1);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, garita, a, now() - interval '1 hour', now() + interval '7 hours'), (co, s, porton, b, now() - interval '1 hour', now() + interval '7 hours');
  insert into private.panic_tickets (token_hash, guard_id, company_id)
  values (encode(extensions.digest(tk_a, 'sha256'), 'hex'), a, co);
  -- B tiene Portón recibido: es compañero de A en Casa.
  perform pg_temp.como(b);
  perform public.record_handover(gen_random_uuid(), porton, 'reception', '[]'::jsonb);
  reset role;
  -- Motor nuevo encendido, como en Seguridad Guatemala: el pánico nace con número de caso.
  insert into public.company_alert_engine (company_id, new_engine) values (co, true)
  on conflict (company_id) do update set new_engine = true;

  -- ===== 1. En condiciones normales: el primer tiempo deja lo esencial y dispara el segundo =====
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p1, s));
  reset role;
  select * into al from public.alerts where source = 'panic' and source_id = p1;
  r := pg_temp.t(r, 'N1 el pánico queda guardado  [' || v || ']', exists (select 1 from public.panic_events where id = p1));
  r := pg_temp.t(r, 'N2 una sola alerta, roja y con número de caso desde el primer tiempo',
    (select count(*) from public.alerts where source = 'panic' and source_id = p1) = 1 and al.severity = 'red' and al.case_no is not null);
  r := pg_temp.t(r, 'N3 sonó a la cadena: supervisor del sitio y monitoreo, una sirena cada uno',
    pg_temp.sirenas(p1, sup) = 1 and pg_temp.sirenas(p1, mon) = 1);
  r := pg_temp.t(r, 'N3b el primer tiempo no calcula ni hace sonar a los compañeros: lo deja anotado y dispara el segundo, una vez',
    pg_temp.sirenas(p1, b) = 0 and exists (select 1 from private.panic_todo where event_id = p1 and peers_at is null)
    and pg_temp.disparos(p1) = 1);
  r := pg_temp.t(r, 'N7 quedó en la bitácora de cambios y en la del sitio, una vez',
    (select count(*) from public.audit_log where action = 'panic_triggered' and detail like p1::text || '%') = 1
    and (select count(*) from public.site_log where site_id = s and category = 'panico') = 1);
  ok := pg_temp.segundo(p1);
  r := pg_temp.t(r, 'N4 el segundo tiempo (la llamada del disparo) hace sonar al compañero, una sola sirena y con los datos de compañero',
    ok and pg_temp.sirenas(p1, b) = 1
    and (select o.data ->> 'peer' from public.push_outbox o where o.subject_id = p1 and o.user_id = b) = '1');
  r := pg_temp.t(r, 'N5 cadena y compañeros son la MISMA vez (una sola en "A quién se avisó")',
    (select g.ring_count from private.alarm_rings g where g.subject_id = p1) = 1
    and (select count(distinct o.data ->> 'ring') from public.push_outbox o where o.subject_id = p1 and o.kind = 'panic') = 1);
  r := pg_temp.t(r, 'N6 no le quedó nada pendiente', not exists (select 1 from private.panic_todo where event_id = p1));
  r := pg_temp.t(r, 'N8 a quien lo envió no le suena', pg_temp.sirenas(p1, a) = 0);
  -- El reintento de un pánico ya completo contesta y no trabaja ni dispara nada.
  select count(*) into n from public.push_outbox where subject_id = p1;
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p1, s));
  reset role;
  r := pg_temp.t(r, 'N9 reintento de un pánico completo: contesta, sin avisos nuevos y sin disparo nuevo  [' || v || ']',
    v = 'sin error' and (select count(*) from public.push_outbox where subject_id = p1) = n and pg_temp.disparos(p1) = 1);

  -- ===== 2. A quién le suena, por partes: la suma es la de siempre =====
  r := pg_temp.t(r, 'A1 la cadena no trae compañeros y los compañeros no traen a la cadena',
    not exists (select 1 from private.panic_audience(p1, 'first', 'cadena') x where x.peer or x.user_id = b)
    and (select array_agg(x.user_id) from private.panic_audience(p1, 'first', 'companeros') x) = array[b]);
  r := pg_temp.t(r, 'A2 cadena + compañeros = todos (la regla de siempre, sin repetir a nadie)',
    (select array_agg(x.user_id order by x.user_id) from private.panic_audience(p1, 'first') x)
    = (select array_agg(u order by u) from (select x.user_id u from private.panic_audience(p1, 'first', 'cadena') x
                                             union all select x.user_id from private.panic_audience(p1, 'first', 'companeros') x) q));
  -- Un supervisor que además es compañero del sitio cuenta una vez, en la cadena.
  r := pg_temp.t(r, 'A3 sin el tercer dato, la respuesta es la de antes (quien llamaba con dos datos no cambia)',
    (select count(*) from private.panic_audience(p1, 'reopen')) = (select count(*) from private.panic_audience(p1, 'reopen', 'todos')));

  -- ===== 3. El disparo no llegó: lo termina el respaldo, sin repetir nada =====
  -- (a) Los compañeros no sonaron: el reloj.
  perform pg_temp.como(a);
  perform public.trigger_panic(p2, s);
  reset role;
  select count(*) into n from public.push_outbox where subject_id = p2;
  n2 := private.panic_finish_tick();
  r := pg_temp.t(r, 'M1 el disparo no llegó: el reloj hace sonar al compañero', n2 = 1 and pg_temp.sirenas(p2, b) = 1);
  r := pg_temp.t(r, 'M2 ... con el mismo número de vez, sin volver a sonar a la cadena',
    (select count(*) from public.push_outbox where subject_id = p2) = n + 1
    and (select g.ring_count from private.alarm_rings g where g.subject_id = p2) = 1
    and pg_temp.sirenas(p2, sup) = 1 and pg_temp.sirenas(p2, mon) = 1);
  r := pg_temp.t(r, 'M3 ... y ya no le queda nada pendiente', not exists (select 1 from private.panic_todo where event_id = p2));
  select count(*) into n from public.push_outbox where subject_id = p2;
  ok := private.panic_finish(p2) and not pg_temp.segundo(p2);
  r := pg_temp.t(r, 'M4 terminarlo otra vez no hace nada, y el disparo que llega tarde tampoco',
    ok is not null and (select count(*) from public.push_outbox where subject_id = p2) = n);

  -- (b) La alerta nació sin número (la numeración estaba ocupada) y el disparo no llegó.
  perform pg_temp.como(a);
  perform public.trigger_panic(p3, s);
  reset role;
  update public.alerts set case_no = null where source = 'panic' and source_id = p3;
  select count(*) into n from public.push_outbox where subject_id = p3;
  -- Reintento del teléfono a los pocos segundos: contesta y no trabaja (no pone número ni avisa ni dispara de nuevo).
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p3, s));
  reset role;
  r := pg_temp.t(r, 'M5 reintento con el segundo tiempo recién disparado: contesta sin trabajar y sin disparar otra vez  [' || v || ']',
    v = 'sin error' and pg_temp.disparos(p3) = 1 and pg_temp.sirenas(p3, b) = 0
    and (select case_no from public.alerts where source = 'panic' and source_id = p3) is null);
  -- Reintento cuando ya lleva más de 5 s a medias: contesta igual de rápido y vuelve a disparar el segundo tiempo.
  update private.panic_todo set created_at = now() - interval '10 seconds' where event_id = p3;
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p3, s));
  reset role;
  r := pg_temp.t(r, 'M5b reintento con más de 5 s a medias: contesta sin trabajar y dispara el segundo tiempo de nuevo  [' || v || ']',
    v = 'sin error' and pg_temp.disparos(p3) = 2 and pg_temp.sirenas(p3, b) = 0);
  ok := pg_temp.segundo(p3);
  select * into al from public.alerts where source = 'panic' and source_id = p3;
  r := pg_temp.t(r, 'M6 ese disparo le pone el número y hace sonar al compañero; sigue siendo una sola alerta',
    ok and al.case_no is not null and pg_temp.sirenas(p3, b) = 1
    and (select count(*) from public.alerts where source = 'panic' and source_id = p3) = 1
    and (select count(*) from public.push_outbox where subject_id = p3) = n + 1);
  r := pg_temp.t(r, 'M7 ... el número no se repite en la empresa',
    (select count(*) from public.alerts x where x.company_id = co and x.case_no = al.case_no) = 1);
  r := pg_temp.t(r, 'M8 ... y ya no le queda nada pendiente', not exists (select 1 from private.panic_todo where event_id = p3));

  -- (c) Con la llave del teléfono (el camino del guarda): igual.
  perform pg_temp.anon();
  perform public.panic_lane(tk_a, p4);
  reset role;
  update private.panic_todo set created_at = now() - interval '10 seconds' where event_id = p4;
  perform pg_temp.anon();
  v := pg_temp.code(format('select public.panic_lane(%L, %L)', tk_a, p4));
  reset role;
  r := pg_temp.t(r, 'M9 con la llave: guardado y con la cadena sonando; el reintento contesta y vuelve a disparar  [' || v || ']',
    v = 'sin error' and pg_temp.sirenas(p4, sup) = 1 and pg_temp.sirenas(p4, b) = 0 and pg_temp.disparos(p4) = 2);
  ok := pg_temp.segundo(p4);
  r := pg_temp.t(r, 'M9b ... y ese disparo hace sonar al compañero, una vez',
    ok and pg_temp.sirenas(p4, b) = 1 and not exists (select 1 from private.panic_todo where event_id = p4));

  -- (d) Alguien ya lo atiende cuando llega el segundo tiempo: a los compañeros ya no se les enciende una sirena.
  perform pg_temp.como(a);
  perform public.trigger_panic(p5, s);
  reset role;
  perform pg_temp.como(sup);
  v := pg_temp.code(format('select public.attend_panic(%L)', p5));
  reset role;
  ok := pg_temp.segundo(p5);
  r := pg_temp.t(r, 'M10 atender un pánico a medias funciona y queda en su alerta  [' || v || ']',
    (select attended_by from public.panic_events where id = p5) = sup
    and (select attend_state from public.alerts where source = 'panic' and source_id = p5) is not null);
  r := pg_temp.t(r, 'M11 ... y al terminarlo no se le enciende la sirena al compañero',
    ok and pg_temp.sirenas(p5, b) = 0 and not exists (select 1 from private.panic_todo where event_id = p5));

  -- (e) La cadena nunca sonó (el aviso falló al guardar): el segundo tiempo le hace sonar a todos, una vez.
  perform pg_temp.como(a);
  perform public.trigger_panic(p8, s);
  reset role;
  delete from public.push_outbox o where o.subject_id = p8;
  delete from private.alarm_rings g where g.subject_id = p8;
  update public.panic_events set push_sent_at = null where id = p8;
  ok := private.panic_finish(p8);
  r := pg_temp.t(r, 'M12 la cadena nunca sonó: el segundo tiempo hace sonar a supervisor, monitoreo y compañero, una vez y en la misma vez',
    ok and pg_temp.sirenas(p8, sup) = 1 and pg_temp.sirenas(p8, mon) = 1 and pg_temp.sirenas(p8, b) = 1
    and (select g.ring_count from private.alarm_rings g where g.subject_id = p8) = 1
    and (select push_sent_at from public.panic_events where id = p8) is not null);

  -- (f) El reloj con varios a medias: primero los avisos de todos y al final los números.
  perform pg_temp.como(a);
  perform public.trigger_panic(p9, s);
  perform public.trigger_panic(p10, s);
  reset role;
  update public.alerts set case_no = null where source = 'panic' and source_id in (p9, p10);
  n2 := private.panic_finish_tick();
  r := pg_temp.t(r, 'M13 el reloj termina dos a medias en una vuelta: compañero y número a cada uno, números distintos',
    n2 = 2 and pg_temp.sirenas(p9, b) = 1 and pg_temp.sirenas(p10, b) = 1
    and (select count(distinct case_no) from public.alerts where source = 'panic' and source_id in (p9, p10)) = 2
    and not exists (select 1 from private.panic_todo where event_id in (p9, p10)));
  -- Solo una parte: los avisos no ponen número y el número no avisa.
  r := pg_temp.t(r, 'M14 el reloj pide el número de último: la función que termina lo tiene después de los avisos',
    (select position('panic_ring' in p.prosrc) < position('next_case_no' in p.prosrc) from pg_proc p
      where p.pronamespace = 'private'::regnamespace and p.proname = 'panic_finish'));

  -- ===== 4. Los rechazos de siempre =====
  update public.profiles set active = false where id = baja;
  insert into public.audit_log (company_id, actor, action, target_user) values (co, adm, 'user_deactivated', baja);
  perform pg_temp.como(baja);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p6, s));
  reset role;
  r := pg_temp.t(r, 'R1 cuenta desactivada: rechazado, sin pánico y sin pendiente  [' || v || ']',
    v <> 'sin error' and not exists (select 1 from public.panic_events where id = p6)
    and not exists (select 1 from private.panic_todo where event_id = p6));
  perform pg_temp.como(otro);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p1, s));
  reset role;
  r := pg_temp.t(r, 'R2 otra persona no puede "reintentar" un pánico ajeno  [' || v || ']', v = '42501');
  perform pg_temp.como(a);
  v := pg_temp.code(format('select private.panic_finish(%L)', p1))
       || '/' || pg_temp.code('select private.panic_finish_tick()')
       || '/' || pg_temp.code('select count(*) from private.panic_todo');
  reset role;
  r := pg_temp.t(r, 'R3 nadie con sesión toca el segundo tiempo ni su lista  [' || v || ']', v = '42501/42501/42501');
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.panic_finish_call(%L, %L)', gen_random_uuid(), p1))
       || '/' || pg_temp.code(format('select private.panic_finish_kick(%L)', p1));
  reset role;
  r := pg_temp.t(r, 'R4 la puerta del disparo y el disparo no son para una sesión  [' || v || ']', v = '42501/42501');
  -- Sin sesión y con un boleto inventado no hace nada; el boleto bueno sirve una sola vez y solo para su pánico.
  perform pg_temp.como(a);
  perform public.trigger_panic(p6, s);
  reset role;
  select (l.body ->> 'p_ticket')::uuid into uid from net.llamadas l where l.body ->> 'p_event' = p6::text order by l.id desc limit 1;
  perform pg_temp.anon();
  ok := not public.panic_finish_call(gen_random_uuid(), p6) and not public.panic_finish_call(uid, p1)
        and not public.panic_finish_call(null, null) and not public.panic_finish_call(null, p6) and not public.panic_finish_call(uid, null);
  reset role;
  r := pg_temp.t(r, 'R5 sin boleto, con boleto inventado o de otro pánico: contesta falso y no hace nada (ni gasta el boleto bueno)',
    ok and pg_temp.sirenas(p6, b) = 0 and exists (select 1 from private.panic_todo where event_id = p6 and tries = 0 and last_error is null)
       and exists (select 1 from private.push_tickets k where k.token = uid));
  perform pg_temp.anon();
  ok := public.panic_finish_call(uid, p6);
  n := case when public.panic_finish_call(uid, p6) then 1 else 0 end;
  reset role;
  r := pg_temp.t(r, 'R6 el boleto bueno termina su pánico y no sirve dos veces', ok and n = 0 and pg_temp.sirenas(p6, b) = 1);

  -- ===== 5. SOS en ruta (supervisor): mismo corte =====
  perform pg_temp.como(sup);
  v := pg_temp.code(format('select public.panic_route(%L)', p7));
  reset role;
  select * into al from public.alerts where source = 'panic' and source_id = p7;
  r := pg_temp.t(r, 'S1 SOS en ruta: en el primer tiempo queda guardado, con alerta numerada y sonando a monitoreo y administración  [' || v || ']',
    al.case_no is not null and al.site_id is null and pg_temp.sirenas(p7, mon) = 1 and pg_temp.sirenas(p7, adm) = 1);
  n := (select count(*) from public.push_outbox where subject_id = p7);
  ok := pg_temp.segundo(p7);
  r := pg_temp.t(r, 'S2 ... su segundo tiempo no tiene compañeros a quien sonar y no deja nada pendiente',
    ok and (select count(*) from public.push_outbox where subject_id = p7) = n
    and not exists (select 1 from private.panic_todo where event_id = p7));

  -- ===== 6. Reloj, plazo y dueñas =====
  r := pg_temp.t(r, 'D1 su revisión corre cada 20 s, en el reloj de lo urgente',
    exists (select 1 from cron.job j join private.clock_steps s on s.clock = j.jobname and s.step = 'panic_finish_tick'
             where j.jobname = 'reloj-urgente' and j.active and j.schedule = '20 seconds' and j.command = 'call private.clock_lap(''reloj-urgente'')'));
  r := pg_temp.t(r, 'D2 el pánico con la llave del teléfono declara 8 s de plazo (las dos puertas)',
    (select count(*) from pg_proc p where p.pronamespace = 'public'::regnamespace
        and p.proname in ('panic_lane', 'trigger_panic_ticket') and p.proconfig @> array['statement_timeout=8s']) = 2);
  select string_agg(n.nspname || '.' || p.proname, ', ') into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~* '(insert\s+into|update|delete\s+from)\s+private\.panic_todo'
     and n.nspname || '.' || p.proname not in ('private.panic_create', 'private.panic_finish');
  r := pg_temp.t(r, 'D3 solo panic_create anota lo que falta y solo panic_finish lo termina' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(n.nspname || '.' || p.proname, ', ') into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~* 'numeracion_casos|company_case_counter'
     and n.nspname || '.' || p.proname <> 'private.next_case_no';
  r := pg_temp.t(r, 'D4 el candado y el contador de la numeración siguen teniendo una sola dueña' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'D6 el primer tiempo no llama al segundo: panic_create y las puertas solo lo disparan',
    not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname in ('public', 'private') and p.prosrc ~ 'panic_finish\s*\('
                   and p.proname not in ('panic_finish', 'panic_finish_call', 'panic_finish_tick')));
  r := pg_temp.t(r, 'D7 la puerta del disparo tiene plazo propio (8 s) y no espera más de 2 s por un candado',
    (select p.proconfig @> array['statement_timeout=8s', 'lock_timeout=2s'] from pg_proc p
      where p.pronamespace = 'public'::regnamespace and p.proname = 'panic_finish_call'));
  -- Desde docs/disenos/numero-de-caso.md, lo que no es pánico recibe su número al final de la acción (numero_de_caso.sql y numero_ocupado.sh).
  r := pg_temp.t(r, 'D5 y C15 al nacer solo el pánico pide número, y sin esperar',
    (select count(*) from pg_proc p where p.proname = 'alert_assign_case_no' and p.prosrc ~ 'new\.source = ''panic''' and p.prosrc ~ 'next_case_no\(new\.company_id, false\)') = 1);

  raise exception 'INFORME%', r;
end $$;
