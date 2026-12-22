-- Prueba (contrato de turnos v1.7, R16 y R17 + avisos de configuración). Turno doble: el mismo guarda encadena dos turnos en el
-- mismo puesto. Supervisor que cubre: cuenta como el guarda del puesto hasta que se va. Con dos puestos, con cada persona que
-- puede llegar, repitiendo la misma acción, y antes y después de que nazca la alerta. Se deshace sola (INFORME). Todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.recibe(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'reception', '[]'::jsonb);
  execute 'reset role';
end $f$;
create function pg_temp.inicia(u uuid, s uuid, p_lat double precision) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_verification(gen_random_uuid(), s, null, 'shift_start', 'password_fallback', null, null, p_lat, -90.5, null, null, now());
  execute 'reset role';
end $f$;
create function pg_temp.libre(p_shift uuid) returns boolean language sql as $f$
  select exists (select 1 from public.shift_events e where e.event = 'cover_ended' and e.shift_id = p_shift) $f$;
create function pg_temp.cierra(adm uuid, s uuid, g uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(adm);
  j := public.duty_close_by_admin((public.duty_close_preview(s, g) ->> 'reception_id')::uuid, 'Se fue sin entregar');
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.sonidos(a uuid) returns int language sql as $f$
  select coalesce((select ring_count from private.alarm_rings where subject_id = a), 0) $f$;
create function pg_temp.motor(a uuid) returns text language sql as $f$ select private.alert_status(x) from public.alerts x where x.id = a $f$;
-- Un sitio: A tenía la Garita (su turno terminó hace p_min) y B debía entrar entonces al puesto p_b. C y D, libres.
create function pg_temp.sitio(co uuid, sup uuid, p_min int, p_dos boolean, out s uuid, out garita uuid, out porton uuid,
                              out a uuid, out b uuid, out c uuid, out d uuid) language plpgsql as $f$
declare u uuid; t0 timestamptz := now() - make_interval(mins => p_min);
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); porton := gen_random_uuid();
  a := gen_random_uuid(); b := gen_random_uuid(); c := gen_random_uuid(); d := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  if p_dos then insert into public.site_posts (id, company_id, site_id, name) values (porton, co, s, 'Portón'); else porton := null; end if;
  foreach u in array array[a, b, c, d] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username)
    values (u, co, 'guard', 'Guarda ' || case u when a then 'A' when b then 'B' when c then 'C' else 'D' end, 'g' || left(replace(u::text, '-', ''), 12));
    insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  end loop;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, garita, a, t0 - interval '8 hours', t0),
    (co, s, coalesce(porton, garita), b, t0, t0 + interval '8 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, garita, 'reception', a, t0 - interval '8 hours', t0 - interval '8 hours');
end $f$;
create function pg_temp.rojas(p uuid) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.post_id = p and a.severity = 'red' and private.relief_case_open(a) $f$;
create function pg_temp.vacias(p uuid) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.post_id = p and a.title = 'Puesto sin guarda' and private.relief_case_open(a) and a.severity = 'red' $f$;
create function pg_temp.turno(s uuid, g uuid) returns uuid language sql as $f$
  select id from public.shifts where site_id = s and guard_id = g and ends_at > now() order by starts_at limit 1 $f$;
-- A termina su turno hace p_min y empieza otro en el puesto p2 (null = sin puesto en el turno). B no tiene turno.
create function pg_temp.doble(co uuid, sup uuid, p_min int, p_dos boolean, p_otro boolean default false, p_sin boolean default false,
                              out s uuid, out garita uuid, out porton uuid, out a uuid, out b uuid, out c uuid, out t1 uuid, out t2 uuid) language plpgsql as $f$
declare x record;
begin
  x := pg_temp.sitio(co, sup, p_min, p_dos);
  s := x.s; garita := x.garita; porton := x.porton; a := x.a; b := x.b; c := x.c;
  select id into t1 from public.shifts where site_id = s and guard_id = a;
  select id into t2 from public.shifts where site_id = s and guard_id = b;
  update public.shifts set guard_id = a, post_id = case when p_sin then null when p_otro then porton else garita end where id = t2;
end $f$;
create function pg_temp.late(g uuid, s uuid, p_min int) returns void language sql as $f$
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site)
  select g, st.company_id, s, now() - make_interval(mins => p_min), now() - make_interval(mins => p_min), true from public.sites st where st.id = s $f$;
create function pg_temp.cubre(quien uuid, p_shift uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  perform public.shift_cover(p_shift, null, null, 'Voy yo', case when (select starts_at from public.shifts where id = p_shift) <= now() then now() + interval '10 minutes' end);
  execute 'reset role';
end $f$;
create function pg_temp.llega(quien uuid, p_shift uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.shift_cover_arrive(p_shift, 14.6, -90.5);
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.seva(quien uuid, p_shift uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.shift_cover_leave(p_shift);
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.latido(quien uuid, p_lat double precision) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.guard_beat(gen_random_uuid(), now(), p_lat, -90.5, 10);
  execute 'reset role';
  return j;
end $f$;
-- El tiempo pasa: lo que hizo quien cubre (llegar, irse, salir) ocurrió p_min antes de now(), que en esta prueba no avanza
-- (least: algunas horas se guardan con el reloj real, y en una máquina lenta quedarían en el futuro).
create function pg_temp.pasan(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.shift_events set happened_at = least(happened_at, now()) - make_interval(mins => p_min), cover_from = cover_from - make_interval(mins => p_min)
   where site_id = p_site and event in ('covered', 'cover_arrived', 'cover_ended');
  update private.cover_presence set outside_since = outside_since - make_interval(mins => p_min), last_fix_at = last_fix_at - make_interval(mins => p_min),
         happened_at = happened_at - make_interval(mins => p_min) where site_id = p_site;
  update public.post_handovers set created_at = least(created_at, now()) - make_interval(mins => p_min) where site_id = p_site;
end $f$;
create function pg_temp.ticks() returns void language plpgsql as $f$
begin
  perform private.relief_tick(); perform private.start_tick(); perform private.shift_end_tick(); perform private.post_short_tick();
end $f$;
create function pg_temp.entrega(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, 'delivery', '[]'::jsonb);
  execute 'reset role';
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid();
  co2 uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  uid uuid; x record; y record; j jsonb; n int; r text := ''; ca uuid; al public.alerts%rowtype; v text; q record;
begin
  insert into public.companies (id, name) values (co, 'Empresa Turno Doble'), (co2, 'Otra Empresa');
  foreach uid in array array[adm, sup, sup2, ajeno, mon] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values
    (adm, co, 'company_admin', 'Admin Doble', adm || '@prueba.invalid'), (sup, co, 'supervisor', 'Sahir', sup || '@prueba.invalid'),
    (sup2, co, 'supervisor', 'Otro Supervisor', sup2 || '@prueba.invalid'), (ajeno, co2, 'supervisor', 'Ajeno', ajeno || '@prueba.invalid'),
    (mon, co, 'monitoreo', 'Monitoreo', mon || '@prueba.invalid');
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);

  -- ============================== TURNO DOBLE ==============================
  -- D1: a los 12 min sin confirmar, con su teléfono reportando: naranja que dice qué falta; nunca roja
  x := pg_temp.doble(co, sup, 12, true);
  perform pg_temp.late(x.a, x.s, 1);
  perform private.start_tick();
  select * into al from public.alerts where site_id = x.s;
  r := pg_temp.t(r, 'D1a no confirma: naranja en su puesto, y dice que sigue ahí',
    al.severity = 'orange' and al.post_id = x.garita and al.detail like '%no ha tocado "Sigo en el puesto"%');
  r := pg_temp.t(r, 'D1b el teléfono del guarda se lo recordó, una vez',
    (select count(*) from public.push_outbox where user_id = x.a and kind = 'stay_confirm') = 1);
  perform private.start_tick();
  r := pg_temp.t(r, 'D1c repetir el reloj no repite el recordatorio ni la alerta', (select count(*) from public.push_outbox where user_id = x.a and kind = 'stay_confirm') = 1
    and (select count(*) from public.alerts where site_id = x.s) = 1);
  x := pg_temp.doble(co, sup, 40, true);
  perform pg_temp.late(x.a, x.s, 1);
  perform private.start_tick(); perform private.relief_tick(); perform private.shift_end_tick();
  r := pg_temp.t(r, 'D1d a los 40 min sigue sin haber roja', pg_temp.rojas(x.garita) = 0 and (select count(*) from public.alerts where site_id = x.s) = 1);
  -- D2: confirma con la naranja ya nacida
  perform pg_temp.como(x.a);
  j := public.guard_context() -> 'stay';
  reset role;
  r := pg_temp.t(r, 'D2a la app sabe qué turno confirmar', jsonb_array_length(j) = 1 and j -> 0 ->> 'shift_id' = x.t2::text and j -> 0 ->> 'post_id' = x.garita::text);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D2b "Sigo en el puesto" cierra la naranja', (select resolved_at is not null from public.alerts where site_id = x.s));
  select * into q from public.shift_log where shift_id = x.t2;
  r := pg_temp.t(r, 'D2c el turno queda como doble, a tiempo y sin minutos de tarde', q.double_shift and q.status = 'a_tiempo' and q.late_minutes = 0);
  r := pg_temp.t(r, 'D2d el primero no es doble', (select not double_shift from public.shift_log where shift_id = x.t1));
  perform pg_temp.como(x.a);
  j := public.guard_context() -> 'stay';
  reset role;
  r := pg_temp.t(r, 'D2e ya no se le vuelve a pedir', jsonb_array_length(j) = 0);
  perform private.start_tick();
  r := pg_temp.t(r, 'D2f y no nace nada más', (select count(*) from public.alerts where site_id = x.s) = 1);
  perform pg_temp.como(adm);
  r := pg_temp.t(r, 'D2g el administrador lo ve', (select double_shift from public.shift_log where shift_id = x.t2));
  reset role;
  -- D3: confirma antes de que nazca la alerta
  x := pg_temp.doble(co, sup, 3, false);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  perform private.start_tick();
  r := pg_temp.t(r, 'D3 confirma a los 3 min: ninguna alerta', not exists (select 1 from public.alerts where site_id = x.s and source = 'late_start'));
  -- D4: su teléfono ya no reporta: no se sabe si sigue ahí
  x := pg_temp.doble(co, sup, 40, true);
  perform pg_temp.late(x.a, x.s, 20);
  perform private.start_tick();
  r := pg_temp.t(r, 'D4 no confirma y su teléfono calló hace 20 min: la roja sí sale, y no afirma que sigue ahí', pg_temp.rojas(x.garita) = 1
    and exists (select 1 from public.alerts where site_id = x.s and severity = 'red' and title = 'El puesto sigue sin guarda (30 min)' and detail not like '%igue en el puesto desde%'));
  -- D5: el segundo turno es en OTRO puesto: no es turno doble
  x := pg_temp.doble(co, sup, 40, true, p_otro => true);
  perform pg_temp.late(x.a, x.s, 1);
  perform pg_temp.como(x.a);
  j := public.guard_context() -> 'stay';
  reset role;
  perform private.start_tick();
  r := pg_temp.t(r, 'D5a su segundo turno es en el Portón: no se le ofrece "Sigo en el puesto" y el Portón solo da roja',
    jsonb_array_length(j) = 0 and pg_temp.rojas(x.porton) = 1);
  x := pg_temp.doble(co, sup, 40, true, p_sin => true);
  perform pg_temp.late(x.a, x.s, 1);
  perform private.start_tick();
  r := pg_temp.t(r, 'D5b el turno no dice puesto: vale el que tiene, sin roja', (select count(*) = 1 and bool_and(severity = 'orange' and post_id = x.garita) from public.alerts where site_id = x.s));
  -- D6: otra persona inicia turno: no confirma el de A
  x := pg_temp.doble(co, sup, 12, false);
  perform pg_temp.late(x.a, x.s, 1);
  perform pg_temp.inicia(x.c, x.s, 14.6);
  r := pg_temp.t(r, 'D6 C inicia turno: el de A sigue sin confirmar', private.shift_state(x.t2) ->> 'state' = 'sin_llegada');
  -- D7: no es doble si el primero no tuvo llegada, o si pasaron más de 2 h
  x := pg_temp.doble(co, sup, 12, false);
  update public.shifts set starts_at = starts_at - interval '3 hours', ends_at = ends_at - interval '3 hours' where id = x.t1;
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D7 con 3 h entre un turno y otro no es turno doble', (select not double_shift from public.shift_log where shift_id = x.t2));

  -- D11 (revisión, M2): un hueco de 90 min entre los dos turnos, con él en el puesto: no falta ningún relevo
  insert into public.company_shift_rules (company_id, strict_end) values (co, true) on conflict (company_id) do update set strict_end = true;
  x := pg_temp.doble(co, sup, 70, false);
  update public.shifts set starts_at = now() + interval '20 minutes' where id = x.t2;
  perform pg_temp.late(x.a, x.s, 0);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'D11a 70 min dentro del hueco y sigue ahí: ninguna alerta', not exists (select 1 from public.alerts where site_id = x.s));
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.b, now() - interval '70 minutes', now() + interval '20 minutes');
  perform private.relief_tick();
  r := pg_temp.t(r, 'D11b pero si a esa hora le tocaba a B y no llegó, sí', exists (select 1 from public.alerts where site_id = x.s and title like 'El relevo no llegó%'));
  x := pg_temp.doble(co, sup, 70, false);
  update public.shifts set starts_at = now() + interval '20 minutes' where id = x.t2;
  perform pg_temp.late(x.a, x.s, 20);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'D11c y si en el hueco su teléfono calla, "Puesto sin guarda"', pg_temp.vacias(x.garita) = 1);
  update public.company_shift_rules set strict_end = false where company_id = co;

  -- D10: el primero está por terminar y el guarda vuelve a tocar algo (iniciar o recibir): eso es del turno que corre
  foreach v in array array['mismo puesto', 'sin puesto en el turno'] loop
    x := pg_temp.doble(co, sup, 12, false, p_sin => v <> 'mismo puesto');
    update public.shifts set starts_at = now() + interval '1 minute' where id = x.t2;
    update public.shifts set starts_at = now() - interval '3 hours', ends_at = now() + interval '1 minute' where id = x.t1;
    perform pg_temp.inicia(x.a, x.s, 14.6);
    perform pg_temp.recibe(x.a, x.garita);
    perform pg_temp.como(x.a);
    j := public.guard_context() -> 'stay';
    reset role;
    r := pg_temp.t(r, 'D10a ' || v || ': un minuto antes no confirma por adelantado, y la app ya sabe que sigue', jsonb_array_length(j) = 1 and j -> 0 ->> 'shift_id' = x.t2::text);
    update public.shifts set starts_at = starts_at - interval '1 hour', ends_at = ends_at - interval '1 hour' where id = x.t1;
    update public.shifts set starts_at = starts_at - interval '1 hour' where id = x.t2;
    update public.post_handovers set created_at = created_at - interval '1 hour' where site_id = x.s;
    perform pg_temp.inicia(x.a, x.s, 14.6);
    r := pg_temp.t(r, 'D10b ' || v || ': ya empezado, el toque sí es del segundo: turno doble', (select double_shift and late_minutes = 0 from public.shift_log where shift_id = x.t2));
  end loop;
  x := pg_temp.doble(co, sup, 12, true, p_otro => true);
  update public.shifts set starts_at = now() + interval '1 minute' where id = x.t2;
  update public.shifts set starts_at = now() - interval '3 hours', ends_at = now() + interval '1 minute' where id = x.t1;
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D10c el siguiente es en otro puesto: como siempre, vale para el que empieza', private.shift_facts(x.t2) ->> 'server_at' is not null);

  -- D8: el supervisor iba a cubrir el segundo turno de A y A confirma → queda libre (antes de llegar y ya en el sitio)
  x := pg_temp.doble(co, sup, 12, true);
  perform private.start_tick();
  perform pg_temp.cubre(sup, x.t2);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D8a A confirma con el supervisor en camino: queda libre', pg_temp.libre(x.t2));
  x := pg_temp.doble(co, sup, 5, true);
  perform pg_temp.cubre(sup, x.t2);
  j := pg_temp.llega(sup, x.t2);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D8b A confirma con el supervisor ya ahí (sin alerta nacida): queda libre', pg_temp.libre(x.t2));
  -- ya había confirmado; lo cubren (se enfermó); repetir el toque no libera
  x := pg_temp.doble(co, sup, 12, true);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  update public.shift_events set happened_at = now() - interval '10 minutes' where shift_id = x.t2 and event = 'arrival';
  perform pg_temp.cubre(sup, x.t2);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'D8c A ya había confirmado antes de que lo cubrieran: repetirlo no libera a nadie', not pg_temp.libre(x.t2));
  -- la hora del aviso manda (p_cover_at): A recibió hace 1 h, dentro de las 2 h del turno de B
  x := pg_temp.sitio(co, sup, 10, true);
  update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
  update public.post_handovers set created_at = now() - interval '1 hour' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  r := pg_temp.t(r, 'D9a A recibió hace 1 h: para el turno de B sí cuenta como llegada', private.is_relief_for(x.a, x.garita, (select starts_at from public.shifts where id = uid)));
  perform pg_temp.cubre(sup, uid);
  perform pg_temp.inicia(x.a, x.s, 14.6);
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'D9b pero el supervisor avisó después: A repitiendo no lo libera', not pg_temp.libre(uid));
  perform pg_temp.inicia(x.c, x.s, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'D9c C, que llega ahora, sí', pg_temp.libre(uid));

  -- ============================== SUPERVISOR QUE CUBRE ==============================
  -- S1: B no llegó, el supervisor llega y después A entrega: no suena "Puesto sin guarda" con él ahí
  x := pg_temp.sitio(co, sup, 5, true);
  update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.entrega(x.a, x.garita);
  perform pg_temp.pasan(x.s, 8);
  perform private.relief_tick(); perform private.shift_end_tick(); perform private.start_tick(); perform private.post_short_tick();
  r := pg_temp.t(r, 'S1a A entregó hace 8 min con el supervisor ahí: ninguna alerta de puesto', not exists (select 1 from public.alerts where site_id = x.s and source in ('relief', 'late_start')));
  r := pg_temp.t(r, 'S1b cuenta como el guarda del puesto, y solo de ese', (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita))
    and not exists (select 1 from private.post_guards(x.porton)));
  j := pg_temp.llega(sup, uid);
  r := pg_temp.t(r, 'S1c tocar "Llegué" otra vez no cambia nada', (j ->> 'already')::boolean and (select count(*) from private.post_cover(x.garita)) = 1);
  -- S2: "Me voy" sin relevo
  j := pg_temp.seva(sup, uid);
  r := pg_temp.t(r, 'S2a "Me voy" dice que el puesto queda solo', (j ->> 'alone')::boolean and pg_temp.libre(uid));
  perform private.relief_tick();
  r := pg_temp.t(r, 'S2b antes de 5 min no suena', pg_temp.vacias(x.garita) = 0);
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick(); perform private.relief_tick(); perform private.start_tick(); perform private.shift_end_tick();
  select * into al from public.alerts where post_id = x.garita and title = 'Puesto sin guarda';
  r := pg_temp.t(r, 'S2c a los 5 min suena "Puesto sin guarda", una sola roja, dice quién lo cubría y no culpa a un guarda',
    pg_temp.rojas(x.garita) = 1 and pg_temp.vacias(x.garita) = 1 and al.detail like 'Garita: Sahir lo cubría%' and al.guard_id is null);
  r := pg_temp.t(r, 'S2d el supervisor también la oye', exists (select 1 from public.push_outbox where user_id = sup and dedupe_key like 'alert:' || al.id || '%'));
  j := pg_temp.seva(sup, uid);
  r := pg_temp.t(r, 'S2e tocar "Me voy" otra vez no hace nada', (select count(*) from public.shift_events where shift_id = uid and event = 'cover_ended') = 1);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'S2f C recibe: deja de sonar', pg_temp.rojas(x.garita) = 0);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S2g y no vuelve a nacer', pg_temp.rojas(x.garita) = 0);

  -- S3: se va con el relevo ya en el puesto
  x := pg_temp.sitio(co, sup, 40, false);
  uid := pg_temp.turno(x.s, x.b);
  perform private.start_tick();
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  r := pg_temp.t(r, 'S3a la roja ya nacida se apaga al llegar el supervisor', pg_temp.rojas(x.garita) = 0);
  perform pg_temp.recibe(x.b, x.garita);
  r := pg_temp.t(r, 'S3b B recibe sin mandar ubicación ni haber iniciado: el supervisor deja de contar y queda libre', pg_temp.libre(uid) and not exists (select 1 from private.post_cover(x.garita)));
  j := pg_temp.seva(sup, uid);
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S3c toca "Me voy" con B ahí: no queda solo y no suena', not (j ->> 'alone')::boolean and pg_temp.rojas(x.garita) = 0);

  -- S4: sale del perímetro, vuelve, y sale otra vez
  x := pg_temp.sitio(co, sup, 5, true);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 6);
  j := pg_temp.latido(sup, 14.7);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S4a sale del perímetro: recién salido no suena', (j ->> 'on_post')::boolean and not (j ->> 'inside')::boolean and pg_temp.rojas(x.porton) = 0);
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S4b a los 5 min suena en su puesto y no en el otro', pg_temp.vacias(x.porton) = 1);
  j := pg_temp.latido(sup, 14.6);
  r := pg_temp.t(r, 'S4c vuelve al sitio: deja de sonar', pg_temp.rojas(x.porton) = 0 and (select bool_and(counts) from private.post_guards(x.porton)));
  perform private.relief_tick();
  r := pg_temp.t(r, 'S4d y con él ahí no renace', pg_temp.rojas(x.porton) = 0);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 7);  -- otro minuto que la primera salida: aquí el reloj de la base no avanza
  perform private.relief_tick();
  r := pg_temp.t(r, 'S4e sale otra vez: otra roja', pg_temp.vacias(x.porton) = 1 and (select count(*) from public.alerts where post_id = x.porton and title = 'Puesto sin guarda') = 2);
  perform pg_temp.pasan(x.s, 30);
  perform private.relief_tick();
  j := pg_temp.latido(sup, 14.7);
  r := pg_temp.t(r, 'S4f a los 30 min sin volver la cobertura termina, sin otra roja, y su teléfono deja de reportar ubicación',
    pg_temp.libre(uid) and pg_temp.vacias(x.porton) = 1 and not (j ->> 'on_post')::boolean and not (j ->> 'stored')::boolean);
  r := pg_temp.t(r, 'S4g queda en la bitácora del sitio y en el historial', exists (select 1 from public.site_log where site_id = x.s and body like 'Sahir dejó de cubrir%')
    and exists (select 1 from public.audit_log where company_id = co and action = 'shift_cover_left'));
  -- una ubicación falsa o imprecisa no prueba que salió ni que está
  x := pg_temp.sitio(co, sup, 5, false);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.como(sup);
  j := public.guard_beat(gen_random_uuid(), now(), 14.7, -90.5, 900);
  reset role;
  r := pg_temp.t(r, 'S4h con 900 m de error no se dice que salió', (select outside_since is null from private.cover_presence where user_id = sup));

  -- S5: dos puestos. Cubre el Portón; la Garita sola suena igual
  x := pg_temp.sitio(co, sup, 5, true);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  update public.shifts set ends_at = now() + interval '1 hour' where site_id = x.s and guard_id = x.a;
  perform pg_temp.entrega(x.a, x.garita);
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S5a el supervisor en el Portón no tapa la Garita sola', pg_temp.vacias(x.garita) = 1 and pg_temp.rojas(x.porton) = 0);
  -- se pasa a cubrir la Garita: el Portón queda sin él
  perform pg_temp.como(sup);
  ca := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Paso a la Garita', p_post => x.garita);
  reset role;
  r := pg_temp.t(r, 'S5b mientras no marque llegada sigue contando en el Portón', (select bool_or(counts) from private.post_guards(x.porton)) and not coalesce((select bool_or(counts) from private.post_guards(x.garita)), false));
  j := pg_temp.llega(sup, ca);
  r := pg_temp.t(r, 'S5c llega a la Garita: apaga esa roja y deja el Portón', pg_temp.rojas(x.garita) = 0 and pg_temp.libre(uid) and private.cover_open((select id from public.shift_events where shift_id = ca and event = 'covered')));
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S5d y a los 5 min suena el Portón, no la Garita', pg_temp.vacias(x.porton) = 1 and pg_temp.rojas(x.garita) = 0);
  j := pg_temp.seva(sup, ca);

  -- S6: cobertura sin turno cargado: a los 30 min de B no nace "El relevo no llegó: Sahir sigue"
  x := pg_temp.sitio(co, sup, 12, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  perform pg_temp.como(sup);
  ca := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Lo cubro', p_post => x.garita);
  reset role;
  j := pg_temp.llega(sup, ca);
  update public.shifts set starts_at = starts_at - interval '20 minutes' where site_id = x.s and guard_id = x.b;
  perform private.start_tick(); perform private.relief_tick();
  r := pg_temp.t(r, 'S6a con el supervisor cubriendo no hay roja por el turno de B; su falta queda en naranja', pg_temp.rojas(x.garita) = 0
    and (select count(*) from public.alerts where site_id = x.s and guard_id = x.b and severity = 'orange') = 1);
  j := pg_temp.seva(sup, ca);
  r := pg_temp.t(r, 'S6b al irse, su turno de cobertura se cancela', (select cancelled from public.shifts where id = ca));
  perform pg_temp.pasan(x.s, 6);
  perform private.relief_tick(); perform private.start_tick();
  r := pg_temp.t(r, 'S6c y el puesto solo da UNA roja', pg_temp.rojas(x.garita) = 1);

  -- S7: silencio del teléfono
  x := pg_temp.sitio(co, sup, 5, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  j := pg_temp.latido(sup, 14.6);
  perform pg_temp.pasan(x.s, 45);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S7a en la web (o con el APK anterior) el silencio no se toma como que se fue', pg_temp.rojas(x.garita) = 0);
  update private.cover_presence set by_phone = true where user_id = sup;
  perform private.relief_tick();
  r := pg_temp.t(r, 'S7b el teléfono que reporta solo calló 45 min: sí', pg_temp.vacias(x.garita) = 1);
  -- pasada la hora que cubría, sigue contando mientras reporte
  x := pg_temp.sitio(co, sup, 60, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 40);
  update public.shifts set ends_at = now() - interval '20 minutes' where id = uid;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.c, now() - interval '20 minutes', now() + interval '8 hours');
  j := pg_temp.latido(sup, 14.6);
  perform private.relief_tick(); perform private.start_tick();
  r := pg_temp.t(r, 'S7c terminó la hora que cubría, C no llega y él sigue ahí: sin "Puesto sin guarda"', (j ->> 'on_post')::boolean and pg_temp.rojas(x.garita) = 0);
  perform pg_temp.pasan(x.s, 16);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S7d y si deja de reportar, suena', pg_temp.vacias(x.garita) = 1);

  -- S8: el administrador manda a C a relevar al supervisor: sigue contando hasta que C recibe
  x := pg_temp.sitio(co, sup, 5, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  update public.shift_events set happened_at = happened_at - interval '1 minute' where shift_id = uid;
  perform pg_temp.como(adm);
  ca := public.site_cover_open(p_site => x.s, p_covered_by => x.c, p_until => now() + interval '4 hours', p_note => 'Va C a relevarlo', p_post => x.garita);
  reset role;
  r := pg_temp.t(r, 'S8a con C en camino el supervisor sigue contando', (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita)));
  perform pg_temp.inicia(x.c, x.s, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'S8b C recibe: el supervisor queda libre', not exists (select 1 from private.post_cover(x.garita)) and pg_temp.libre(uid));

  -- S13 (revisión, F1): recibir ESE puesto termina la cobertura, con o sin ubicación y a la hora que sea. Quien cubría se va sin tocar
  -- nada, el guarda entrega más tarde: el puesto está solo y tiene que sonar.
  foreach v in array array['sin GPS', 'a 150 m', 'dentro del sitio'] loop
    x := pg_temp.sitio(co, sup, 40, true);
    update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
    update public.post_handovers set kind = 'delivery' where site_id = x.s;
    uid := pg_temp.turno(x.s, x.b);
    perform pg_temp.cubre(sup, uid);
    j := pg_temp.llega(sup, uid);
    perform pg_temp.pasan(x.s, 5);
    if v <> 'sin GPS' then perform pg_temp.inicia(x.c, x.s, case v when 'a 150 m' then 14.60135 else 14.6 end); end if;
    perform pg_temp.recibe(x.c, x.porton);
    r := pg_temp.t(r, 'S13a C recibe OTRO puesto ' || v || ': quien cubre la Garita sigue', not pg_temp.libre(uid));
    perform pg_temp.recibe(x.c, x.garita);
    r := pg_temp.t(r, 'S13b C recibe la Garita ' || v || ': la cobertura termina', pg_temp.libre(uid) and not exists (select 1 from private.post_cover(x.garita)));
    perform pg_temp.pasan(x.s, 60);
    perform pg_temp.entrega(x.c, x.garita);
    perform pg_temp.pasan(x.s, 10);
    perform pg_temp.ticks();
    r := pg_temp.t(r, 'S13c una hora después C entrega y se va (' || v || '): suena, una sola vez', pg_temp.vacias(x.garita) = 1);
  end loop;
  -- el relevo normal: C recibe pasada la hora del turno que se cubría; horas después C se va y su teléfono calla
  x := pg_temp.sitio(co, sup, 300, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 60);
  update public.shifts set ends_at = now() - interval '3 minutes' where id = uid;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.c, now() - interval '3 minutes', now() + interval '4 hours') returning id into ca;
  j := pg_temp.latido(sup, 14.6);
  perform pg_temp.inicia(x.c, x.s, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  j := pg_temp.latido(sup, 14.6);
  r := pg_temp.t(r, 'S13d C recibe 3 min después de la hora: el supervisor queda libre y su teléfono se calla', pg_temp.libre(uid) and (j ->> 'off_turn')::boolean);
  j := pg_temp.seva(sup, uid);
  update public.shifts set starts_at = starts_at - interval '5 hours', ends_at = ends_at - interval '5 hours' where site_id = x.s;
  update public.shifts set ends_at = now() - interval '20 minutes' where id = ca;
  perform pg_temp.pasan(x.s, 240);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.garita, x.d, now() - interval '20 minutes', now() + interval '8 hours');
  perform pg_temp.late(x.c, x.s, 18);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S13e C termina y calla: UNA roja, y no habla del supervisor que se fue hace 4 h', pg_temp.rojas(x.garita) = 1
    and not exists (select 1 from public.alerts where site_id = x.s and detail like '%Sahir%'));
  -- había un guarda en el puesto cuando el supervisor se fue: lo que pase después no es de él
  x := pg_temp.sitio(co, sup, 20, false);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.late(x.a, x.s, 0);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.seva(sup, uid);
  perform pg_temp.pasan(x.s, 40);
  update public.shifts set starts_at = starts_at - interval '40 minutes', ends_at = ends_at - interval '40 minutes' where site_id = x.s;
  update public.guard_presence set last_beat_at = now() - interval '20 minutes' where guard_id = x.a;
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S13f A seguía ahí cuando el supervisor se fue y calló después: una roja, y no culpa al supervisor', pg_temp.rojas(x.garita) = 1
    and not exists (select 1 from public.alerts where site_id = x.s and detail like '%Sahir%'));

  -- S14 (revisión, F2): llega antes de que empiece el turno que cubre: cuenta desde que llega
  x := pg_temp.sitio(co, sup, -60, true);
  update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.entrega(x.a, x.garita);
  perform pg_temp.pasan(x.s, 8);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S14a llegó una hora antes y A entrega: cuenta, no suena nada', (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita)) and pg_temp.rojas(x.garita) = 0);
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 10);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S14b sale del perímetro antes de que empiece el turno: suena', pg_temp.vacias(x.garita) = 1);
  j := pg_temp.latido(sup, 14.6);
  perform pg_temp.recibe(x.b, x.garita);
  r := pg_temp.t(r, 'S14c vuelve, y B recibe antes de su hora: se apaga y el supervisor queda libre', pg_temp.rojas(x.garita) = 0 and pg_temp.libre(uid));
  -- la roja ya había nacido y su llegada anticipada la apagó
  x := pg_temp.sitio(co, sup, -60, true);
  update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.entrega(x.a, x.garita);
  perform pg_temp.pasan(x.s, 8);
  perform pg_temp.ticks();
  n := pg_temp.vacias(x.garita);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  r := pg_temp.t(r, 'S14d la roja que ya sonaba se apaga con su llegada anticipada', n = 1 and pg_temp.rojas(x.garita) = 0);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 10);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S14e y si después se va, vuelve a sonar', pg_temp.vacias(x.garita) = 1);
  -- va en camino a cubrir un turno de la noche: que otro reciba horas antes no lo libera
  x := pg_temp.sitio(co, sup, -240, true);
  update public.shifts set post_id = x.garita where site_id = x.s and guard_id = x.b;
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.cubre(sup, uid);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'S14f anotado para dentro de 4 h: C recibe ahora y la cobertura de la noche sigue en pie', not pg_temp.libre(uid));

  -- S15 (revisión, F4): el teléfono calla, suena, y vuelve la señal
  x := pg_temp.sitio(co, sup, 60, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  j := pg_temp.latido(sup, 14.6);
  update private.cover_presence set by_phone = true where user_id = sup;
  perform pg_temp.pasan(x.s, 31);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S15a a los 31 min de silencio suena, pero la cobertura no termina todavía', pg_temp.vacias(x.garita) = 1 and not pg_temp.libre(uid));
  perform pg_temp.pasan(x.s, 20);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S15b a los 51 min, la misma roja', pg_temp.vacias(x.garita) = 1 and not pg_temp.libre(uid) and (select count(*) from public.alerts where post_id = x.garita and title = 'Puesto sin guarda') = 1);
  j := pg_temp.latido(sup, 14.6);
  r := pg_temp.t(r, 'S15c vuelve la señal y nunca se fue: se apaga y sigue contando', (j ->> 'stored')::boolean and pg_temp.rojas(x.garita) = 0
    and (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita)));
  update private.cover_presence set by_phone = true where user_id = sup;
  perform pg_temp.pasan(x.s, 61);
  perform pg_temp.ticks();
  j := pg_temp.latido(sup, 14.6);
  r := pg_temp.t(r, 'S15d calla otra vez una hora: 30 min para darlo por ido y 30 más para volver. Ahí sí termina', pg_temp.libre(uid) and (j ->> 'off_turn')::boolean and pg_temp.vacias(x.garita) = 1);
  -- mientras a él se le da por ido, otro supervisor puede ir a cubrir ese puesto
  x := pg_temp.sitio(co, sup, 60, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup2, x.s, co);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 6);
  perform pg_temp.ticks();
  n := pg_temp.vacias(x.garita);
  perform pg_temp.como(sup2);
  ca := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy yo', p_post => x.garita);
  reset role;
  j := pg_temp.llega(sup2, ca);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S15e otro supervisor llega mientras: se apaga y no renace', n = 1 and pg_temp.rojas(x.garita) = 0);

  -- S16 (M3): puesto de dos guardas: si quien se va es el supervisor, falta uno, pero no se culpa a nadie
  x := pg_temp.sitio(co, sup, 60, false);
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = x.garita;
  update public.shifts set ends_at = now() + interval '5 hours' where site_id = x.s and guard_id = x.a;
  perform pg_temp.late(x.a, x.s, 0);
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 1);
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 7);
  perform private.post_short_tick();
  update private.post_short set since = now() - interval '11 minutes' where post_id = x.garita;
  perform private.post_short_tick();
  select * into al from public.alerts where post_id = x.garita and title = 'Falta un guarda en el puesto';
  r := pg_temp.t(r, 'S16 falta uno de dos: naranja sin guarda a quien culpar, dice que el supervisor se fue', al.severity = 'orange' and al.guard_id is null
    and al.detail like '%Sahir lo cubría y ya no está desde las%' and al.detail not like '%No entregó%');

  -- S17 (M5): el turno no dice puesto y el sitio tiene varios: no cuenta en ninguno, y la franja lo dice
  x := pg_temp.sitio(co, sup, 5, true);
  update public.shifts set post_id = null where site_id = x.s and guard_id = x.b;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.como(sup);
  j := public.my_cover_active();
  reset role;
  r := pg_temp.t(r, 'S17 sin puesto en el turno: lo dice en vez de prometer que cuenta', exists (select 1 from jsonb_array_elements(j) e where e ->> 'shift_id' = uid::text and (e ->> 'post_missing')::boolean)
    and not exists (select 1 from private.post_cover(x.garita)) and not exists (select 1 from private.post_cover(x.porton)));
  j := pg_temp.seva(sup, uid);

  -- S18 (2.ª revisión, G1): la llegada vale desde 2 h antes del turno. Con el turno de mañana, estar hoy en el sitio no cuenta
  foreach n in array array[1200, 121] loop
    x := pg_temp.sitio(co, sup, -n, false);
    update public.shifts set starts_at = now() - interval '1 hour', ends_at = now() + interval '1 hour' where site_id = x.s and guard_id = x.a;
    update public.post_handovers set created_at = now() - interval '1 hour', happened_at = now() - interval '1 hour' where site_id = x.s;
    uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
    perform pg_temp.cubre(sup, uid);
    j := pg_temp.llega(sup, uid);
    r := pg_temp.t(r, 'S18a faltan ' || n || ' min: "Llegué" no se acepta y dice desde cuándo', not (j ->> 'ok')::boolean and j ->> 'message' like '%desde las%'
      and (j ->> 'arrive_from')::timestamptz = (select starts_at - interval '2 hours' from public.shifts where id = uid) and not exists (select 1 from private.post_cover(x.garita)));
    perform pg_temp.como(sup);
    r := pg_temp.t(r, 'S18b ' || n || ' min: el botón sabe desde cuándo se puede', exists (select 1 from jsonb_array_elements(public.my_cover_pending()) e
      where e ->> 'shift_id' = uid::text and (e ->> 'arrive_from')::timestamptz > now()));
    reset role;
    perform pg_temp.entrega(x.a, x.garita);
    perform pg_temp.pasan(x.s, 10);
    perform pg_temp.ticks();
    r := pg_temp.t(r, 'S18c ' || n || ' min: A entrega hoy y el puesto queda solo: suena', pg_temp.vacias(x.garita) = 1);
    r := pg_temp.t(r, 'S18d ' || n || ' min: y la cobertura anotada sigue en pie', not pg_temp.libre(uid));
  end loop;
  x := pg_temp.sitio(co, sup, -119, false);
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  r := pg_temp.t(r, 'S18e faltan 119 min: se acepta y cuenta', (j ->> 'ok')::boolean and (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita)));
  -- la misma pregunta al avisar: "cubro el turno de mañana" no pone en camino lo que suena hoy
  x := pg_temp.sitio(co, sup, -1200, false);
  update public.shifts set starts_at = now() - interval '1 hour', ends_at = now() + interval '1 hour' where site_id = x.s and guard_id = x.a;
    update public.post_handovers set created_at = now() - interval '1 hour', happened_at = now() - interval '1 hour' where site_id = x.s;
  perform pg_temp.entrega(x.a, x.garita);
  perform pg_temp.pasan(x.s, 10);
  perform pg_temp.ticks();
  n := pg_temp.vacias(x.garita);
  uid := (select id from public.shifts where site_id = x.s and guard_id = x.b);
  perform pg_temp.cubre(sup, uid);
  r := pg_temp.t(r, 'S18f "Voy a cubrir" el turno de mañana no apaga la roja de hoy', n = 1 and pg_temp.vacias(x.garita) = 1);

  -- S19 (2.ª revisión, G2): cancelan el turno que está cubriendo. Él sigue en el puesto
  x := pg_temp.sitio(co, sup, 40, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.pasan(x.s, 10);
  update public.site_posts set cover_from = '00:00', cover_to = '23:59' where id = x.garita;
  perform pg_temp.como(adm);
  update public.shifts set cancelled = true where id = uid;
  reset role;
  perform pg_temp.ticks();
  perform pg_temp.como(sup);
  j := public.my_cover_active();
  reset role;
  r := pg_temp.t(r, 'S19a cancelan el turno de B con él ahí: no suena, cuenta y conserva su franja', (select cancelled from public.shifts where id = uid) and pg_temp.rojas(x.garita) = 0
    and (select bool_or(counts and guard_id = sup) from private.post_guards(x.garita)) and exists (select 1 from jsonb_array_elements(j) e where e ->> 'shift_id' = uid::text));
  j := pg_temp.latido(sup, 14.7);
  perform pg_temp.pasan(x.s, 6);
  perform pg_temp.ticks();
  r := pg_temp.t(r, 'S19b si después sale del sitio, suena', pg_temp.vacias(x.garita) = 1);
  j := pg_temp.latido(sup, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'S19c vuelve, y C recibe: queda libre', pg_temp.libre(uid) and pg_temp.rojas(x.garita) = 0);
  -- cancelado cuando iba en camino: ya no tiene que ir
  x := pg_temp.sitio(co, sup, 5, false);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  update public.shifts set cancelled = true where id = uid;
  begin j := pg_temp.llega(sup, uid); v := 'aceptó'; exception when others then v := sqlerrm; reset role; end;
  r := pg_temp.t(r, 'S19d cancelado cuando iba en camino: no se marca llegada, y dice por qué', v like 'La administración canceló este turno%');

  -- S9: el administrador también puede cubrir, y otro supervisor no puede irse por él
  x := pg_temp.sitio(co, sup, 5, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(adm, uid);
  j := pg_temp.llega(adm, uid);
  perform pg_temp.pasan(x.s, 8);
  perform private.relief_tick();
  r := pg_temp.t(r, 'S9a cubre el administrador: cuenta igual', pg_temp.rojas(x.garita) = 0 and (select bool_or(counts and guard_id = adm) from private.post_guards(x.garita)));
  n := 0;
  foreach ca in array array[sup, ajeno, x.c] loop
    begin j := pg_temp.seva(ca, uid); exception when insufficient_privilege then n := n + 1; reset role; end;
  end loop;
  r := pg_temp.t(r, 'S9b nadie más (otro supervisor, otra empresa, un guarda) puede tocar "Me voy" por él', n = 3 and not pg_temp.libre(uid));
  perform pg_temp.como(ajeno);
  r := pg_temp.t(r, 'S9c otra empresa no ve nada suyo', public.my_cover_active() = '[]'::jsonb);
  perform pg_temp.como(adm);
  j := public.my_cover_active();
  reset role;
  r := pg_temp.t(r, 'S9d él sí ve su franja, y que está solo', jsonb_array_length(j) = 1 and (j -> 0 ->> 'alone')::boolean and j -> 0 ->> 'post_name' = 'Garita');

  -- S10: la administración cierra el turno de A con el supervisor ahí: el puesto no queda solo
  x := pg_temp.sitio(co, sup, 20, false);
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  j := pg_temp.cierra(adm, x.s, x.a);
  r := pg_temp.t(r, 'S10 cerrar el turno de A no hace sonar "Puesto sin guarda"', not (j ->> 'empty')::boolean and pg_temp.rojas(x.garita) = 0);

  -- S11: la tarjeta de relevo ("Voy a cubrir yo") es la misma cobertura: cuenta al llegar, no al tocarla
  foreach v in array array['con turno de B', 'sin turno de B'] loop
    x := pg_temp.sitio(co, sup, 20, false);
    if v = 'sin turno de B' then update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b; end if;
    update public.site_posts set cover_from = '00:00', cover_to = '23:59' where id = x.garita;
    perform pg_temp.como(sup);
    perform public.relief_decide(x.garita, 'supervisor');
    j := public.my_cover_pending();
    reset role;
    r := pg_temp.t(r, 'S11a ' || v || ': queda en camino y se le pide marcar llegada', jsonb_array_length(j) >= 1 and j @> jsonb_build_array(jsonb_build_object('site_id', x.s)));
    perform pg_temp.entrega(x.a, x.garita);
    perform pg_temp.pasan(x.s, 6);
    perform private.relief_tick();
    r := pg_temp.t(r, 'S11b ' || v || ': A se va y él no ha llegado: suena', pg_temp.vacias(x.garita) = 1);
    select (e ->> 'shift_id')::uuid into uid from jsonb_array_elements(j) e where e ->> 'site_id' = x.s::text;
    j := pg_temp.llega(sup, uid);
    perform private.relief_tick();
    r := pg_temp.t(r, 'S11c ' || v || ': llega: deja de sonar', pg_temp.rojas(x.garita) = 0);
    j := pg_temp.seva(sup, uid);
  end loop;

  -- S12: la llave del teléfono. Solo mientras cubre, y nunca sirve para el pánico
  n := 0;
  perform pg_temp.como(sup);
  begin v := public.panic_ticket_issue(gen_random_uuid()); exception when insufficient_privilege then n := 1; end;
  reset role;
  r := pg_temp.t(r, 'S12a sin cubrir no hay llave', n = 1);
  x := pg_temp.sitio(co, sup, 5, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  uid := pg_temp.turno(x.s, x.b);
  perform pg_temp.cubre(sup, uid);
  j := pg_temp.llega(sup, uid);
  perform pg_temp.como(sup);
  v := public.panic_ticket_issue(gen_random_uuid());
  reset role;
  set local role anon;
  j := public.guard_beat_ticket(v, gen_random_uuid(), now(), 14.6, -90.5, 10);
  n := 0;
  begin
    perform public.trigger_panic_ticket(p_ticket => v, p_id => gen_random_uuid(), p_site_id => x.s, p_post_id => null, p_lat => 14.6, p_lng => -90.5, p_happened_at => now());
  exception when insufficient_privilege then n := 1;
  end;
  reset role;
  r := pg_temp.t(r, 'S12b cubriendo, su teléfono reporta solo con la llave', (j ->> 'stored')::boolean and (select by_phone and inside_site from private.cover_presence where user_id = sup));
  r := pg_temp.t(r, 'S12c con esa llave no se puede mandar un pánico', n = 1);
  r := pg_temp.t(r, 'S12d no aparece como guarda en ningún tablero de teléfonos', not exists (select 1 from public.guard_presence where guard_id = sup) and not exists (select 1 from public.guard_beats where guard_id = sup));
  j := pg_temp.seva(sup, uid);
  set local role anon;
  j := public.guard_beat_ticket(v, gen_random_uuid(), now(), 14.6, -90.5, 10);
  reset role;
  r := pg_temp.t(r, 'S12e al irse, el teléfono recibe la orden de callarse', (j ->> 'off_turn')::boolean and not (j ->> 'on_post')::boolean);

  -- ============================== AVISOS DE CONFIGURACIÓN ==============================
  delete from public.push_outbox;
  insert into public.sites (id, company_id, name, lat, lng) values (gen_random_uuid(), co, 'Sitio Sin Números', 14.6, -90.5) returning id into uid;
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, uid, co);
  perform private.emergency_gap_tick();
  select * into al from public.alerts where site_id = uid;
  r := pg_temp.t(r, 'C1 "Sitio sin números": naranja, avisa al administrador y no al supervisor', al.severity = 'orange'
    and (select array_agg(user_id) = array[adm] from public.push_outbox where data ->> 'alert_id' = al.id::text));
  update public.alerts set created_at = now() - interval '3 hours' where id = al.id;
  perform private.emergency_gap_tick(); perform private.case_escalate_tick(); perform private.alarm_repeat_tick();
  r := pg_temp.t(r, 'C2 a las 3 h no se repitió ni subió', (select count(*) from public.push_outbox where data ->> 'alert_id' = al.id::text) = 1
    and (select case_state from public.alerts where id = al.id) = 'open');
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone) values (co, uid, 'police', 'PNC', '110'), (co, uid, 'fire', 'Bomberos', '122');
  r := pg_temp.t(r, 'C3 al cargar los números se cierra al momento, sin esperar al reloj', (select reviewed_at is not null from public.alerts where id = al.id));
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict do nothing;
  update public.companies set monitoring_required = true where id = co;
  perform private.monitor_gap_tick();
  update public.monitor_gaps set started_at = now() - interval '6 minutes' where company_id = co;
  perform private.monitor_gap_tick();
  select * into al from public.alerts where company_id = co and title = 'Sin monitoreo';
  update public.alerts set created_at = now() - interval '3 hours' where id = al.id;
  perform private.monitor_gap_tick(); perform private.case_escalate_tick(); perform private.alarm_repeat_tick();
  r := pg_temp.t(r, 'C4 "Sin monitoreo": naranja, un solo aviso y solo al administrador', al.severity = 'orange'
    and (select array_agg(user_id) = array[adm] from public.push_outbox where data ->> 'alert_id' = al.id::text));
  insert into public.monitor_shifts (company_id, user_id, via) values (co, mon, 'role');
  perform private.monitor_gap_tick();
  r := pg_temp.t(r, 'C5 vuelve monitoreo: se cierra sola con nota', (select reviewed_at is not null and review_note like 'Ya hay monitoreo%' from public.alerts where id = al.id));
  update public.monitor_shifts set ended_at = now() where company_id = co;
  perform private.monitor_gap_tick();
  update public.monitor_gaps set started_at = now() - interval '6 minutes' where company_id = co and ended_at is null;
  perform private.monitor_gap_tick();
  update public.alerts set reviewed_at = now(), review_outcome = 'justified', case_state = 'closed' where company_id = co and title = 'Sin monitoreo';
  n := (select count(*) from public.alerts where company_id = co and title = 'Sin monitoreo');
  perform private.monitor_gap_tick();
  r := pg_temp.t(r, 'C6 otro hueco de monitoreo avisa otra vez; si lo cierran sin que nadie entre, no se repite', n = 2 and (select count(*) from public.alerts where company_id = co and title = 'Sin monitoreo') = 2);
  -- (revisión, F3) el administrador cierra "Sitio sin números" sin cargarlos
  insert into public.sites (id, company_id, name, lat, lng) values (gen_random_uuid(), co, 'Sitio Cerrado Sin Cargar', 14.6, -90.5) returning id into uid;
  perform private.emergency_gap_tick();
  for i in 1..2 loop
    update public.alerts set reviewed_at = now(), review_outcome = 'justified', case_state = 'closed' where site_id = uid;
    perform private.emergency_gap_tick();
  end loop;
  r := pg_temp.t(r, 'C7a lo cierran dos veces sin cargar los números: sigue siendo un solo aviso', (select count(*) from public.alerts where site_id = uid) = 1);
  insert into public.site_emergency_numbers (company_id, site_id, kind, label, phone) values (co, uid, 'police', 'PNC', '110'), (co, uid, 'fire', 'Bomberos', '122');
  update public.site_emergency_numbers set active = false where site_id = uid and kind = 'fire';
  perform private.emergency_gap_tick();
  r := pg_temp.t(r, 'C7b se completaron y volvieron a faltar: es otra falta, otro aviso', (select count(*) from public.alerts where site_id = uid) = 2);
  raise exception E'\nINFORME:%', r;
end $$;
