-- Un puesto vacío que necesita guarda siempre tiene alerta (contrato de turnos v2.1, R19 y H5). Repite lo que pasó en un sitio el
-- 22/12: el guarda se fue sin entregar, una persona cerró la roja, el sistema liberó el puesto y nadie volvió a avisar en 9 horas.
-- Se recorre cada forma de quedar vacío: sin entregar, ausente pasada su hora, entregado sin relevo, se fue quien cubría, salida
-- a mitad de turno y el puesto sin turno donde nunca ha entrado nadie. now() no avanza dentro de la prueba: "pasan N minutos" corre hacia atrás lo ya ocurrido.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'v' || left(replace(u::text, '-', ''), 12) end);
  return u;
end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
-- Un sitio con un puesto de 8 horas que pide guarda todo el día, su supervisor y dos guardas (A y B).
create function pg_temp.sitio(co uuid, sup uuid, out s uuid, out p uuid, out a uuid, out b uuid) language plpgsql as $f$
begin
  s := gen_random_uuid(); p := gen_random_uuid();
  a := pg_temp.mk('guard', co, 'Guarda A'); b := pg_temp.mk('guard', co, 'Guarda B');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co), (b, s, co);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (p, co, s, 'Garita', 8);
end $f$;
create function pg_temp.mueve(p_post uuid, p_kind text, g uuid, p_min int) returns uuid language sql as $f$
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  select sp.company_id, sp.site_id, sp.id, p_kind, g, now() - make_interval(mins => p_min), now() - make_interval(mins => p_min)
    from public.site_posts sp where sp.id = p_post returning id $f$;
-- Lo último que dijo el teléfono: hace p_beat minutos, y fuera del sitio desde hace p_out (null = adentro).
create function pg_temp.telefono(g uuid, p_site uuid, p_beat int, p_out int default null) returns void language sql as $f$
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m, outside_since, perms)
  select g, st.company_id, st.id, now() - make_interval(mins => p_beat), now() - make_interval(mins => p_beat), 14.6, -90.5, p_out is null,
         case when p_out is null then 5 else 400 end, now() - make_interval(mins => p_out), '{"location":"ok","gps_on":true,"notifications":true,"battery_ok":true}'
    from public.sites st where st.id = p_site
  on conflict (guard_id) do update set happened_at = excluded.happened_at, last_beat_at = excluded.last_beat_at, inside_site = excluded.inside_site,
     distance_m = excluded.distance_m, outside_since = excluded.outside_since, no_gps_since = null $f$;
-- Pasan p_min minutos. p_todo = false: solo para las alertas (lo del puesto ya es viejo y no cambia nada que lo sea más).
create function pg_temp.pasan(p_site uuid, p_min int, p_todo boolean default true) returns void language plpgsql as $f$
declare d interval := make_interval(mins => p_min);
begin
  set local session_replication_role = replica;  -- solo se corre el reloj: ningún disparador tiene que reaccionar
  update public.alerts set created_at = created_at - d, closed_at = closed_at - d, reviewed_at = reviewed_at - d, resolved_at = resolved_at - d,
         step_since = step_since - d, escalated_at = escalated_at - d, first_response_at = first_response_at - d where site_id = p_site;
  update public.alert_messages set created_at = created_at - d where site_id = p_site;
  update public.shift_cover_eta t set eta = t.eta - d, broken_at = t.broken_at - d, moved_at = t.moved_at - d, asked_eta = t.asked_eta - d
    from public.shift_events e where e.id = t.event_id and e.site_id = p_site and p_todo;
  if p_todo then
    update public.post_handovers set created_at = created_at - d, happened_at = happened_at - d where site_id = p_site;
    update public.post_holder_ends set ended_at = ended_at - d where site_id = p_site;
    update public.guard_presence set happened_at = happened_at - d, last_beat_at = last_beat_at - d, outside_since = outside_since - d where site_id = p_site;
    update public.shift_events set happened_at = happened_at - d, created_at = created_at - d, cover_from = cover_from - d where site_id = p_site;
    update private.cover_presence set happened_at = happened_at - d, last_fix_at = last_fix_at - d, outside_since = outside_since - d where site_id = p_site;
  end if;
  set local session_replication_role = origin;
end $f$;
-- Una vuelta de todos los relojes, como en el servidor.
create function pg_temp.vuelta(p_site uuid) returns void language plpgsql as $f$
begin
  perform private.presence_check(g.guard_id) from public.guard_presence g where g.site_id = p_site;
  perform private.shift_rules_tick();
  perform private.relief_tick();
  perform private.cover_arrival_tick();
  perform private.alert_ladder_tick();  -- el único que sube, repite y dice que alguien no llegó
end $f$;
create function pg_temp.recepcion(p_post uuid) returns uuid language sql as $f$
  select h.id from public.post_handovers h where h.post_id = p_post and h.kind = 'reception' order by h.created_at desc limit 1 $f$;
create function pg_temp.abiertas(p_post uuid) returns int language sql as $f$
  select count(*)::int from public.alerts a where a.post_id = p_post and a.title = 'Puesto sin guarda' and a.severity = 'red' and private.relief_case_open(a)
     and private.alert_unattended(a) $f$;  -- con alguien que va a tiempo, o ya cubierta y solo por decidir, no cuenta
create function pg_temp.roja(p_post uuid) returns public.alerts language sql as $f$
  select a from public.alerts a where a.post_id = p_post and a.title = 'Puesto sin guarda' order by private.relief_case_open(a) desc, a.created_at desc limit 1 $f$;
create function pg_temp.fuera(g uuid) returns public.alerts language sql as $f$
  select a from public.alerts a where a.guard_id = g and a.source = 'presence' and a.title = 'Guarda fuera del puesto' order by a.created_at desc limit 1 $f$;
create function pg_temp.sin_turno(p_post uuid) returns public.alerts language sql as $f$
  select a from public.alerts a where a.post_id = p_post and a.title = 'Puesto sin turno programado' order by a.created_at desc limit 1 $f$;
-- Latidos sueltos del guarda, dentro del sitio, hace tantos minutos cada uno.
create function pg_temp.latidos(g uuid, p_site uuid, p_mins int[]) returns void language sql as $f$
  insert into public.guard_beats (id, company_id, guard_id, site_id, happened_at, received_at, inside_site)
  select gen_random_uuid(), st.company_id, g, st.id, now() - make_interval(mins => m), now() - make_interval(mins => m), true
    from public.sites st, unnest(p_mins) m where st.id = p_site $f$;
-- Lo que dice el teléfono de quien cubre (supervisor), ahora.
create function pg_temp.cubre_reporta(u uuid, p_dentro boolean) returns void language sql as $f$
  select private.cover_beat_store(u, now(), case when p_dentro then 14.6 else 14.61 end, -90.5, 10, false, true) $f$;
-- Una persona cierra todo lo abierto del puesto, como hace el administrador en la pantalla.
create function pg_temp.cierra(quien uuid, p_post uuid) returns void language plpgsql as $f$
declare v uuid;
begin
  for v in select a.id from public.alerts a where a.post_id = p_post and a.case_state <> 'closed' loop
    perform pg_temp.como(quien);
    perform public.case_close(v, 'justified', null, 'Ya lo vi');
    execute 'reset role';
  end loop;
end $f$;
create function pg_temp.tiempo(quien uuid, p_site uuid, p_kind text, p_o int, p_r int) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  perform public.set_site_alert_timing(p_site, p_kind, p_o, p_r);
  execute 'reset role';
  return 'aceptado';
exception when others then
  return sqlstate;
end $f$;

-- Un sitio con dos puestos, A en la Garita y B en el Portón (p_otro).
create function pg_temp.dos_puestos(co uuid, sup uuid, out p_otro uuid, out s uuid, out p uuid, out a uuid, out b uuid) language plpgsql as $f$
begin
  select z.s, z.p, z.a, z.b into s, p, a, b from pg_temp.sitio(co, sup) z;
  p_otro := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (p_otro, co, s, 'Portón', 8);
  perform pg_temp.mueve(p, 'reception', a, 2 * 60); perform pg_temp.mueve(p_otro, 'reception', b, 2 * 60);
end $f$;
-- "Cambiar de puesto" desde el teléfono (rotate_post).
create function pg_temp.cambia(g uuid, p_de uuid, p_a uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.como(g); perform public.rotate_post(gen_random_uuid(), p_de, '[]'::jsonb, p_a, '[]'::jsonb); execute 'reset role';
end $f$;
-- "Recibir otro puesto", que es lo que la app le ofrece a quien se lo quitaron; p_hace: lo tocó hace tantos minutos, sin señal.
create function pg_temp.recibe(g uuid, p_a uuid, p_hace int default 0) returns void language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), p_a, 'reception', '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
                                 p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
end $f$;
-- "Entregar" que se tocó sin señal hace p_hace minutos y entra ahora.
create function pg_temp.entrega(g uuid, p_a uuid, p_hace int) returns void language plpgsql as $f$
begin
  perform pg_temp.como(g);
  perform public.record_handover(gen_random_uuid(), p_a, 'delivery', '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
                                 p_clock => jsonb_build_object('age_s', p_hace * 60));
  execute 'reset role';
  -- El acta se anota con la hora verdadera y esta prueba mide con la de inicio: sin esto, "a los 5 min" depende de lo que haya tardado.
  update public.post_handovers set created_at = now() where actor_id = g and post_id = p_a and kind = 'delivery' and created_at > now();
end $f$;
do $$
declare
  co uuid := gen_random_uuid(); sup uuid; adm uuid; x record; r text := ''; a1 public.alerts%rowtype; a2 public.alerts%rowtype; v text; u uuid;
  c uuid; n int; n2 int; v_est text[]; c2 record; tf time; tt time;
begin
  insert into public.companies (id, name) values (co, 'Empresa Puesto Vacío');
  sup := pg_temp.mk('supervisor', co, 'Supervisor V'); adm := pg_temp.mk('company_admin', co, 'Admin V');

  -- Los dos tienen dónde recibir avisos (si no, todo sube al administrador al nacer).
  insert into auth.sessions (id, user_id) values (sup, sup), (adm, adm);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup), (adm, co, 'ficha-' || adm, adm);

  -- ══ A. El 22/12 completo: se fue sin entregar, cerraron la roja y el sistema liberó el puesto ══
  x := pg_temp.sitio(co, sup);
  r := pg_temp.t(r, 'A0 el puesto pide guarda a toda hora', private.post_needs_guard(x.p));
  perform pg_temp.mueve(x.p, 'reception', x.a, 9 * 60);
  perform pg_temp.telefono(x.a, x.s, 1, 25);           -- salió del sitio hace 25 min y su teléfono sigue reportando
  perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'A1 se fue sin entregar: sale la roja', pg_temp.abiertas(x.p) = 1);
  r := pg_temp.t(r, 'A2 el texto dice lo que pasó: está fuera del sitio, no "no reporta"',
    a1.detail like '%está fuera del sitio desde%' and a1.detail not like '%no reporta%');
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 29); perform pg_temp.telefono(x.a, x.s, 1, 54);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A3 a los 29 min de cerrarla todavía no vuelve', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.pasan(x.s, 2); perform pg_temp.telefono(x.a, x.s, 1, 56);
  perform pg_temp.vuelta(x.s);
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'A4 a los 31 min, con el puesto vacío, vuelve: una, nueva y ligada a la que cerraron',
    pg_temp.abiertas(x.p) = 1 and a2.id <> a1.id and a2.related_alert_id = a1.id);
  r := pg_temp.t(r, 'A5 y dice que la habían cerrado', a2.detail like '%Admin V%' and a2.detail like '%cerr%');
  r := pg_temp.t(r, 'A6 el supervisor recibe aviso de la nueva',
    a2.id <> a1.id and exists (select 1 from public.push_outbox o where o.user_id = sup and o.data ->> 'alert_id' = a2.id::text));
  perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A7 repetir el reloj no repite la alerta', pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p and a.title = 'Puesto sin guarda') = 2);
  -- La cierran otra vez y, antes de los 30 min, figura ausente (cumplió su horario y su teléfono está mudo). Su turno sigue abierto.
  perform pg_temp.pasan(x.s, 5 * 60 + 40);
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A8 (regla base 27) figura ausente, escrito, y su turno sigue abierto', exists (select 1 from private.post_people(x.p) g where g.guard_id = x.a and g.stale)
    and exists (select 1 from public.site_log l where l.post_id = x.p and l.body like '%su turno sigue abierto.'));
  r := pg_temp.t(r, 'A9 recién cerrada, quedar ausente no la adelanta', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.pasan(x.s, 31);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A10 ausente y cerrada hace 31 min: vuelve (el 22/12 calló 9 horas)', pg_temp.abiertas(x.p) = 1);
  -- La cierran por tercera vez: igual.
  perform pg_temp.cierra(sup, x.p);
  perform pg_temp.pasan(x.s, 31);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A11 la cierran otra vez y vuelve otra vez', pg_temp.abiertas(x.p) = 1);
  perform pg_temp.mueve(x.p, 'reception', x.b, 0);
  r := pg_temp.t(r, 'A12 alguien recibe el puesto: deja de sonar', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.telefono(x.b, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'A13 y con guarda en el puesto no nace otra', pg_temp.abiertas(x.p) = 0);

  -- ══ B. Quedar ausente deja viva la roja, y cierra la cuenta de "fuera del puesto" ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 13 * 60 + 40);
  perform pg_temp.telefono(x.a, x.s, 1, 50);
  perform pg_temp.vuelta(x.s);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, kind)
  select co, x.s, x.a, 'presence', gen_random_uuid(), 'red', 'Guarda fuera del puesto', 'Prueba: subida al administrador', now() - interval '40 minutes', 'fuera_del_puesto'
   where (pg_temp.fuera(x.a)).id is null;
  update public.alerts set case_state = 'escalated', escalated_at = now(), severity = 'red', reviewed_at = null, review_outcome = null where id = (pg_temp.fuera(x.a)).id;
  perform pg_temp.pasan(x.s, 55);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'B1 ausente, la roja del puesto sigue abierta y es una', pg_temp.abiertas(x.p) = 1
    and exists (select 1 from private.post_people(x.p) g where g.guard_id = x.a and g.stale)
    and not exists (select 1 from public.post_holder_ends e where e.post_id = x.p));
  a2 := pg_temp.fuera(x.a);
  r := pg_temp.t(r, 'B2 "Guarda fuera del puesto" ya subida: deja de sonar y queda la falta por decidir',
    a2.case_state = 'escalated' and a2.review_pending and not private.alert_unattended(a2)
    and private.alert_group(a2) = 'por_decidir');
  -- Una sin decidir: nadie la vuelve a hacer sonar cuando el guarda recibe otra vez el puesto.
  perform pg_temp.mueve(x.p, 'reception', x.a, 0);
  perform pg_temp.telefono(x.a, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'B3 el guarda volvió: no suena ni la del puesto ni la suya', pg_temp.abiertas(x.p) = 0 and not private.alert_unattended(pg_temp.fuera(x.a)));

  -- ══ C. Entregó y nadie llegó ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'C1 entregó y nadie llegó: roja', pg_temp.abiertas(x.p) = 1);
  perform pg_temp.cierra(adm, x.p); perform pg_temp.pasan(x.s, 31); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'C2 la cierran y sigue vacío: vuelve a los 30 min', pg_temp.abiertas(x.p) = 1);

  -- ══ D. Se fue quien cubría ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(sup);
  c := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy a cubrir', p_post => x.p);
  perform public.shift_cover_arrive(c, 14.6, -90.5);
  reset role;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'D1 mientras cubre no hay roja', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.pasan(x.s, 20);
  perform pg_temp.como(sup); perform public.shift_cover_leave(c); reset role;
  perform pg_temp.pasan(x.s, 6);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'D2 se fue y nadie llegó: roja', pg_temp.abiertas(x.p) = 1);
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 31, false);               -- la salida no se mueve: su llave lleva la hora y parecería otra salida
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'D3 la cierran y sigue vacío: vuelve a los 30 min', pg_temp.abiertas(x.p) = 1);

  -- ══ E. El guarda sale a mitad de turno (Isaac, 23 dic: naranja a los 6 min, roja "Puesto sin guarda" a los 10) ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 5);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E1 a los 5 min fuera, nada', (pg_temp.fuera(x.a)).id is null and pg_temp.abiertas(x.p) = 0);
  perform pg_temp.telefono(x.a, x.s, 0, 7);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E2 a los 7 min: naranja "Guarda fuera del puesto", sin roja', (pg_temp.fuera(x.a)).severity = 'orange' and pg_temp.abiertas(x.p) = 0);
  perform pg_temp.telefono(x.a, x.s, 0, 11);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E3 a los 11 min: roja "Puesto sin guarda"', pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).detail like '%está fuera del sitio desde%');
  r := pg_temp.t(r, 'E4 es un solo caso: la naranja pasó a la roja',
    (select count(*) from public.alerts a where a.site_id = x.s and private.relief_case_open(a)) = 1);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E5 otra vuelta no abre de nuevo la naranja',
    (select count(*) from public.alerts a where a.site_id = x.s and private.relief_case_open(a)) = 1 and pg_temp.abiertas(x.p) = 1);
  perform pg_temp.telefono(x.a, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6 vuelve al sitio: no queda nada sonando', (pg_temp.roja(x.p)).id is not null
    and not exists (select 1 from public.alerts a where a.site_id = x.s and private.alert_unattended(a)));
  r := pg_temp.t(r, 'E6b y como nadie la había subido, se cerró sola', not private.relief_case_open(pg_temp.roja(x.p)));
  -- Vuelve a salir: es otra ausencia, a su tiempo normal y sin esperar los 30 min.
  perform pg_temp.pasan(x.s, 20); perform pg_temp.telefono(x.a, x.s, 0, 11);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6c sale otra vez: otra roja, a los 10 min', pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p and a.title = 'Puesto sin guarda') = 2);
  -- La administración le cierra el turno con la roja abierta: es el mismo caso.
  perform pg_temp.como(adm);
  perform public.duty_close_by_admin(pg_temp.recepcion(x.p), 'Se fue sin avisar');
  reset role;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6d la administración le cierra el turno: sigue siendo un solo caso', pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p and private.relief_case_open(a)) = 1);
  -- La naranja ya la tenía el administrador cuando sale la roja: queda para decidir la falta, sin sonar.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 7); perform pg_temp.vuelta(x.s);
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = (pg_temp.fuera(x.a)).id;
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
  a2 := pg_temp.fuera(x.a);
  r := pg_temp.t(r, 'E6e la naranja que ya tenía el administrador queda por decidir y no suena', pg_temp.abiertas(x.p) = 1
    and a2.case_state = 'escalated' and a2.review_pending and not private.alert_unattended(a2) and a2.cover_state is null);
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = (pg_temp.roja(x.p)).id;
  perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'E6f vuelve y la roja ya la tenía el administrador: por decidir, sin sonar', private.relief_case_open(a1) and a1.review_pending
    and not exists (select 1 from public.alerts a where a.site_id = x.s and private.alert_unattended(a)));
  -- Y si se va otra vez mientras el administrador no ha decidido, esa vieja no la tapa.
  perform pg_temp.pasan(x.s, 20); perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6f2 sale otra vez con la anterior por decidir: nace otra roja que suena', pg_temp.abiertas(x.p) = 1
    and exists (select 1 from public.alerts a where a.post_id = x.p and a.id <> a1.id and private.alert_unattended(a)));
  -- El supervisor justifica la naranja ("hace una ronda por la calle") y el guarda sigue afuera.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 7); perform pg_temp.vuelta(x.s);
  perform pg_temp.como(sup);
  perform public.case_close((pg_temp.fuera(x.a)).id, 'justified', null, 'Hace una ronda por la calle');
  reset role;
  perform pg_temp.pasan(x.s, 10); perform pg_temp.telefono(x.a, x.s, 0, 17); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6i justificada por una persona: la roja no suena a los 10 min', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.pasan(x.s, 21); perform pg_temp.telefono(x.a, x.s, 0, 38); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6j a los 30 min sigue afuera: sale la roja y dice que la justificación venció', pg_temp.abiertas(x.p) = 1
    and (pg_temp.roja(x.p)).detail like 'La justificación de las%venció%' and (pg_temp.roja(x.p)).related_alert_id is not null);
  -- Entrega un puesto que ya estaba solo.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  perform pg_temp.mueve(x.p, 'delivery', x.a, 0);
  n := pg_temp.abiertas(x.p);
  perform pg_temp.pasan(x.s, 6); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6g entrega con la roja abierta: no se apaga ni nace otra', n = 1 and pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p) = 1);
  -- Alguien va en camino y todavía no llega: no suena otra.
  perform pg_temp.como(sup);
  perform public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy a cubrir', p_post => x.p);
  reset role;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6h va en camino: ni otra alerta ni suena', (select count(*) from public.alerts a where a.post_id = x.p) = 1
    and not private.alert_unattended(pg_temp.roja(x.p)));
  update public.shifts set cancelled = true where site_id = x.s and notes like 'Cobertura:%';
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E6h2 cancela y ya no va: la misma roja vuelve a sonar', pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p) = 1 and private.alert_unattended(pg_temp.roja(x.p)));
  -- Salió, reportó 4 min afuera y calló: no se sabe si volvió. Lo sigue "Sin señales".
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 8, 12);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E7 salió y calló antes de los 10 min: "Sin señales", no "Puesto sin guarda"', pg_temp.abiertas(x.p) = 0
    and exists (select 1 from public.alerts a where a.guard_id = x.a and a.title = 'Sin señales del guarda' and private.relief_case_open(a)));
  -- Con otro guarda en el puesto no queda vacío.
  x := pg_temp.sitio(co, sup);
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = x.p;
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60); perform pg_temp.mueve(x.p, 'reception', x.b, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.telefono(x.b, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'E8 si queda otro guarda, la de "fuera del puesto" sube a roja y no hay "Puesto sin guarda"',
    (pg_temp.fuera(x.a)).severity = 'red' and pg_temp.abiertas(x.p) = 0);

  -- ══ F. Los tiempos los cambia el administrador, por sitio; el servidor pone los límites ══
  x := pg_temp.sitio(co, sup);
  r := pg_temp.t(r, 'F1 de fábrica: fuera del puesto 6 y 10 min', (select orange_s = 360 and red_s = 600 from private.presence_rule('outside', x.s)));
  r := pg_temp.t(r, 'F2 fuera del puesto acepta 6 y 10', pg_temp.tiempo(adm, x.s, 'outside', 360, 600) = 'aceptado');
  r := pg_temp.t(r, 'F3 fuera del puesto no baja de 6 min', pg_temp.tiempo(adm, x.s, 'outside', 300, 600) = '22023');
  r := pg_temp.t(r, 'F4 ni pasa de 30', pg_temp.tiempo(adm, x.s, 'outside', 360, 1860) = '22023');
  r := pg_temp.t(r, 'F5 el plazo de una alerta cerrada no baja de 2 latidos', pg_temp.tiempo(adm, x.s, 'reopen', 300, 300) = '22023');
  r := pg_temp.t(r, 'F6 ni pasa de 60 min', pg_temp.tiempo(adm, x.s, 'reopen', 3660, 3660) = '22023');
  r := pg_temp.t(r, 'F7 el supervisor no lo cambia', pg_temp.tiempo(sup, x.s, 'reopen', 600, 600) = '42501');
  r := pg_temp.t(r, 'F8 el administrador lo pone en 6 min', pg_temp.tiempo(adm, x.s, 'reopen', 360, 360) = 'aceptado');
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s); perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 5); perform pg_temp.vuelta(x.s);
  n := pg_temp.abiertas(x.p);
  perform pg_temp.pasan(x.s, 2); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'F9 y con 6 min vuelve a los 7, no a los 5', n = 0 and pg_temp.abiertas(x.p) = 1);

  -- ══ G. Cuándo NO sale ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s); perform pg_temp.cierra(adm, x.p);
  update public.site_posts set guards_required = 0 where id = x.p;
  perform pg_temp.pasan(x.s, 31); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'G1 el puesto ya no pide guarda a esta hora: no vuelve', pg_temp.abiertas(x.p) = 0);
  x := pg_temp.sitio(co, sup);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'G2 un puesto donde nunca ha entrado nadie no abre "Puesto sin guarda"', pg_temp.abiertas(x.p) = 0);

  -- ══ H. Pide guarda, sin turno cargado y donde nunca ha entrado nadie (Isaac, 23 dic): naranja al administrador ══
  x := pg_temp.sitio(co, sup);
  update public.site_posts set created_at = now() - interval '10 minutes' where id = x.p;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H1 a los 10 min de existir, nada', not exists (select 1 from public.alerts a where a.post_id = x.p));
  update public.site_posts set created_at = now() - interval '16 minutes' where id = x.p;
  perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
  a1 := pg_temp.sin_turno(x.p);
  r := pg_temp.t(r, 'H2 a los 16 min: una naranja "Puesto sin turno programado"', a1.severity = 'orange'
    and (select count(*) from public.alerts a where a.post_id = x.p) = 1);
  r := pg_temp.t(r, 'H3 avisa al administrador y no al supervisor',
    exists (select 1 from public.push_outbox o where o.user_id = adm and o.data ->> 'alert_id' = a1.id::text)
    and not exists (select 1 from public.push_outbox o where o.user_id = sup and o.data ->> 'alert_id' = a1.id::text));
  perform pg_temp.pasan(x.s, 120); perform private.alert_ladder_tick(); 
  r := pg_temp.t(r, 'H4 es una sola vez: ni sube ni se repite', (select a.case_state = 'open' and a.severity = 'orange' from public.alerts a where a.id = a1.id));
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.p, x.a, now() - interval '2 minutes', now() + interval '8 hours');
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H5 con un turno en curso se apaga sola', a1.id is not null and not private.relief_case_open(pg_temp.sin_turno(x.p)));
  -- Con turno y sin llegar nadie: lo dice su propia alerta, no las dos.
  x := pg_temp.sitio(co, sup);
  update public.site_posts set created_at = now() - interval '2 hours' where id = x.p;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.p, x.a, now() - interval '40 minutes', now() + interval '8 hours');
  perform private.start_tick(); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H6 con turno sin iniciar: solo la de ese turno', (pg_temp.sin_turno(x.p)).id is null
    and exists (select 1 from public.alerts a where a.post_id = x.p and a.source = 'late_start'));
  -- Recibe alguien; y donde ya hubo gente manda "Puesto sin guarda".
  x := pg_temp.sitio(co, sup);
  update public.site_posts set created_at = now() - interval '2 hours' where id = x.p;
  perform pg_temp.vuelta(x.s);
  a1 := pg_temp.sin_turno(x.p);
  perform pg_temp.mueve(x.p, 'reception', x.a, 0); perform pg_temp.telefono(x.a, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H7 alguien recibe el puesto: se apaga sola', a1.id is not null and not private.relief_case_open(pg_temp.sin_turno(x.p)));
  perform pg_temp.pasan(x.s, 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 10); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H8 y si después queda vacío, sale solo la roja', pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.post_id = x.p and private.relief_case_open(a)) = 1);
  -- La cierra una persona sin cargar turno.
  x := pg_temp.sitio(co, sup);
  update public.site_posts set created_at = now() - interval '2 days' where id = x.p;
  perform pg_temp.vuelta(x.s); a1 := pg_temp.sin_turno(x.p); perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 23 * 60); perform pg_temp.vuelta(x.s);
  n := (select count(*) from public.alerts a where a.post_id = x.p);
  perform pg_temp.pasan(x.s, 61); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H9 cerrada sin arreglarlo: vuelve a las 24 h, no antes', n = 1 and (select count(*) from public.alerts a where a.post_id = x.p) = 2);
  -- El puesto no pide guarda.
  x := pg_temp.sitio(co, sup);
  update public.site_posts set created_at = now() - interval '2 days', guards_required = 0 where id = x.p;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'H10 si no pide guarda, nada', not exists (select 1 from public.alerts a where a.post_id = x.p));

  -- Nunca lo ha recibido nadie, pero ayer alguien lo cubrió y se fue (el supervisor, y el guarda enviado que nunca recibió).
  for v in select unnest(array['supervisor', 'guard']) loop
    x := pg_temp.sitio(co, sup);
    update public.site_posts set created_at = now() - interval '2 days' where id = x.p;
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.p, x.a, now() - interval '30 hours', now() - interval '20 hours') returning id into c;
    u := gen_random_uuid();
    insert into public.shift_events (id, company_id, site_id, shift_id, event, via, happened_at, actor_id, covered_by, cover_kind)
    values (u, co, x.s, c, 'covered', 'manual', now() - interval '29 hours', sup, case when v = 'guard' then x.b else sup end, v);
    insert into public.shift_events (company_id, site_id, shift_id, event, via, happened_at, actor_id, ref_id)
    values (co, x.s, c, 'cover_arrived', 'app', now() - interval '28 hours', case when v = 'guard' then x.b else sup end, u);
    if v = 'supervisor' then
      insert into public.shift_events (company_id, site_id, shift_id, event, via, happened_at, actor_id, ref_id) values (co, x.s, c, 'cover_ended', 'app', now() - interval '21 hours', sup, u);
    end if;
    update public.shift_events set created_at = happened_at where shift_id = c;  -- entraron ayer, no ahora
    perform pg_temp.vuelta(x.s);
    n := pg_temp.abiertas(x.p);
    perform pg_temp.cierra(adm, x.p); perform pg_temp.pasan(x.s, 5, false); perform pg_temp.vuelta(x.s);
    r := pg_temp.t(r, 'H11 solo lo han cubierto (' || v || ') y ayer se fue: roja, no "sin turno programado"', n = 1 and (pg_temp.sin_turno(x.p)).id is null);
  end loop;

  -- ══ I. Se va, vuelve y se va otra vez (segunda vuelta de la revisión) ══
  -- Turno vencido y el relevo cargado no llegó.
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.a, now() - interval '5 hours', now() - interval '16 minutes'), (co, x.s, x.p, x.b, now() - interval '16 minutes', now() + interval '8 hours');
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 12); perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  n := pg_temp.abiertas(x.p);
  r := pg_temp.t(r, 'I0 con el puesto solo, nada del caso dice que el guarda "sigue en el puesto"', a1.id is not null
    and not exists (select 1 from public.alert_messages m where m.alert_id = a1.id and m.body like '%sigue en el puesto%'));
  perform pg_temp.telefono(x.a, x.s, 0);
  perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
  select * into a2 from public.alerts a where a.id = a1.id;
  r := pg_temp.t(r, 'I1 vuelve y el relevo no ha llegado: el caso sigue y dice eso, no que el puesto está solo', n = 1 and private.relief_case_open(a2)
    and a2.title = 'El relevo no llegó' and a2.severity = 'orange' and a2.detail like '%Guarda A volvió y sigue en el puesto%');
  r := pg_temp.t(r, 'I2 y lo anota una sola vez', (select count(*) from public.alert_messages m where m.alert_id = a1.id and m.body like '%volvió al sitio%') = 1);
  n := coalesce((select k.ring_count from private.alarm_rings k where k.subject_id = a1.id), 0);
  perform pg_temp.telefono(x.a, x.s, 0, 7); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'I3 se va otra vez: el mismo caso vuelve a "Puesto sin guarda", rojo, y suena de nuevo', pg_temp.abiertas(x.p) = 1
    and (pg_temp.roja(x.p)).id = a1.id and (pg_temp.roja(x.p)).detail like '%está fuera del sitio desde%'
    and (select k.ring_count from private.alarm_rings k where k.subject_id = a1.id) > n);
  -- Vuelve otra vez y ahora la administración le cierra el turno: rojo, no naranja.
  perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  perform pg_temp.como(adm); perform public.duty_close_by_admin(pg_temp.recepcion(x.p), 'Terminó su turno'); reset role;
  r := pg_temp.t(r, 'I3b vuelve y la administración le cierra el turno: el mismo caso, rojo', pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).id = a1.id);
  -- Lo mismo en otro sitio, y el relevo cumple 30 min sin llegar.
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.a, now() - interval '5 hours', now() - interval '16 minutes'), (co, x.s, x.p, x.b, now() - interval '16 minutes', now() + interval '8 hours');
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 12); perform pg_temp.vuelta(x.s);
  -- El relevo cumple 30 min sin llegar con el guarda otra vez en el puesto: no dice que sigue solo, y al irse vuelve a decirlo.
  update public.shifts set ends_at = now() - interval '35 minutes' where site_id = x.s and guard_id = x.a;
  update public.shifts set starts_at = now() - interval '35 minutes' where site_id = x.s and guard_id = x.b;
  perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s); perform private.start_tick();
  r := pg_temp.t(r, 'I4 vuelve con el relevo 30 min tarde: rojo, y dice quién sigue en el puesto', pg_temp.abiertas(x.p) = 0
    and exists (select 1 from public.alerts a where a.post_id = x.p and private.relief_case_open(a) and a.severity = 'red'
                   and a.title = 'El relevo no llegó (30 min): Guarda A sigue en el puesto'));
  perform pg_temp.telefono(x.a, x.s, 0, 7); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'I5 y si se va, ya no dice que sigue en el puesto', pg_temp.abiertas(x.p) = 1
    and not exists (select 1 from public.alerts a where a.post_id = x.p and private.relief_case_open(a) and a.title like '%sigue en el puesto'));

  -- ══ J. Llega el guarda que mandaron a cubrir: cuenta igual que el supervisor (R17) ══
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(sup);
  c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Mando a B', p_post => x.p);
  perform pg_temp.como(x.b);
  perform public.shift_cover_arrive(c, 14.6, -90.5);
  reset role;
  perform pg_temp.telefono(x.b, x.s, 0);
  perform pg_temp.pasan(x.s, 12); perform pg_temp.telefono(x.b, x.s, 0); perform pg_temp.vuelta(x.s); perform private.start_tick();
  r := pg_temp.t(r, 'J1 llegó y todavía no recibe: no nace otra roja', pg_temp.abiertas(x.p) = 0 and (select count(*) from public.alerts a where a.site_id = x.s) = 1);
  perform pg_temp.telefono(x.b, x.s, 0, 6); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'J2 si se va sin recibir: roja a los 5 min', pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).detail like '%Guarda B lo cubría y ya no está%');
  perform pg_temp.telefono(x.b, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'J3 vuelve: deja de sonar', pg_temp.abiertas(x.p) = 0);
  perform pg_temp.pasan(x.s, 40); perform pg_temp.telefono(x.b, x.s, 31); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'J4 su teléfono calla 30 min: roja', pg_temp.abiertas(x.p) = 1);
  perform pg_temp.mueve(x.p, 'reception', x.b, 0); perform pg_temp.telefono(x.b, x.s, 0);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'J5 recibe el puesto: deja de sonar, y desde ahí lo tiene él una sola vez', pg_temp.abiertas(x.p) = 0
    and (select count(*) from private.post_guards(x.p)) = 1);

  -- ══ K. Cerrada por una persona, pero alguien volvió después: es otra ausencia, no vale el plazo ══
  x := pg_temp.sitio(co, sup);
  u := pg_temp.mk('supervisor', co, 'Supervisor K');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, x.s, co);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(u);
  c := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy a cubrir', p_post => x.p);
  perform public.shift_cover_arrive(c, 14.6, -90.5);
  reset role;
  perform pg_temp.pasan(x.s, 20); perform pg_temp.cubre_reporta(u, false);
  perform pg_temp.pasan(x.s, 6); perform pg_temp.cubre_reporta(u, false); perform pg_temp.vuelta(x.s);
  n := pg_temp.abiertas(x.p);
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 3); perform pg_temp.cubre_reporta(u, false); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K1 quien cubría salió, la cierran y sigue afuera: vale el plazo', n = 1 and pg_temp.abiertas(x.p) = 0);
  perform pg_temp.cubre_reporta(u, true); perform pg_temp.vuelta(x.s);
  perform pg_temp.pasan(x.s, 3); perform pg_temp.cubre_reporta(u, false);
  perform pg_temp.pasan(x.s, 6); perform pg_temp.cubre_reporta(u, false); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K2 volvió y salió otra vez: roja a los 5 min, sin esperar los 30, y no dice que "sigue sin guarda"', pg_temp.abiertas(x.p) = 1
    and (pg_temp.roja(x.p)).detail not like '%sigue sin guarda%');
  -- Iba en camino cuando la cerraron; llega, cubre y se va con el botón.
  x := pg_temp.sitio(co, sup);
  u := pg_temp.mk('supervisor', co, 'Supervisor K2');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, x.s, co);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(u);
  c := public.site_cover_open(p_site => x.s, p_covered_by => null, p_until => now() + interval '4 hours', p_note => 'Voy a cubrir', p_post => x.p);
  reset role;
  update public.alerts set severity = 'red', cover_state = null where post_id = x.p;  -- la cierran como roja, no como "ya va alguien"
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 3);
  perform pg_temp.como(u); perform public.shift_cover_arrive(c, 14.6, -90.5); reset role;
  perform pg_temp.pasan(x.s, 10);
  perform pg_temp.como(u); perform public.shift_cover_leave(c); reset role;
  perform pg_temp.pasan(x.s, 6); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K6 llegó después de que la cerraron y se fue: roja a los 5 min', pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).detail not like '%sigue sin guarda%');
  -- Lo mismo con el guarda que lo tiene: a mitad de turno.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s); perform pg_temp.cierra(adm, x.p);
  perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  perform pg_temp.pasan(x.s, 14); perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K3 el guarda volvió y salió otra vez: roja a los 10 min', pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).detail not like '%sigue sin guarda%');
  -- Y con el que había callado: volvió a reportar con regularidad y calló otra vez.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 9 * 60);
  perform pg_temp.telefono(x.a, x.s, 30); perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p); perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 20); perform pg_temp.latidos(x.a, x.s, array[15]); perform pg_temp.telefono(x.a, x.s, 15); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K4 un latido suelto después de cerrarla no es volver: vale el plazo', n = 1 and pg_temp.abiertas(x.p) = 0);
  perform pg_temp.latidos(x.a, x.s, array[12, 9]); perform pg_temp.telefono(x.a, x.s, 9); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'K5 volvió a reportar con regularidad y calló otra vez: roja', pg_temp.abiertas(x.p) = 1);

  -- ══ L. Lo que no debe pasar ══
  -- Callado y con el turno vencido, un latido suelto no apaga la roja; con regularidad, sí.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 9 * 60);
  perform pg_temp.telefono(x.a, x.s, 30); perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p);
  perform pg_temp.pasan(x.s, 10); perform pg_temp.latidos(x.a, x.s, array[0]); perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L1 un latido suelto no apaga la roja', n = 1 and pg_temp.abiertas(x.p) = 1);
  perform pg_temp.latidos(x.a, x.s, array[6, 3]); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L2 con tres seguidos, sí', pg_temp.abiertas(x.p) = 0);
  -- El puesto empieza a pedir guarda a una hora: 5 min de espera.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  update public.site_posts set cover_from = (now() at time zone private.photo_tz() - interval '3 minutes')::time, cover_to = (now() at time zone private.photo_tz() + interval '6 hours')::time where id = x.p;
  perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p);
  update public.site_posts set cover_from = (now() at time zone private.photo_tz() - interval '6 minutes')::time where id = x.p;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L3 a los 3 min de empezar el horario no suena; a los 6, sí', n = 0 and pg_temp.abiertas(x.p) = 1);
  -- Alguien ya va en camino por otro aviso del mismo puesto.
  x := pg_temp.sitio(co, sup);
  u := pg_temp.mk('supervisor', co, 'Supervisor L');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (u, x.s, co);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values (co, x.s, x.p, x.b, now() - interval '16 minutes', now() + interval '8 hours') returning id into c;
  perform pg_temp.mueve(x.p, 'reception', x.a, 5 * 60); perform pg_temp.telefono(x.a, x.s, 0);
  perform private.start_tick();
  perform pg_temp.como(u);
  perform public.shift_cover(p_shift => c, p_covered_by => null, p_from => now(), p_note => 'Voy a cubrir');
  reset role;
  perform pg_temp.mueve(x.p, 'delivery', x.a, 7);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L4 ya va alguien en camino por otro aviso: no suena otra', pg_temp.abiertas(x.p) = 0
    and exists (select 1 from public.alerts a where a.post_id = x.p and a.source = 'late_start' and a.cover_state = 'en_camino')
    and exists (select 1 from private.post_empty(x.p)));
  update public.shifts set cancelled = true where id = c;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L5 y si ya no va, suena', pg_temp.abiertas(x.p) = 1 and private.alert_unattended(pg_temp.roja(x.p)));
  -- Uno de dos cumplió, se fue sin entregar y no volvió: el puesto no queda solo, y su "fuera del puesto" ya no espera a nadie.
  x := pg_temp.sitio(co, sup);
  update public.site_posts set guards_required = 2, guards_on_duty = 2 where id = x.p;
  perform pg_temp.mueve(x.p, 'reception', x.a, 15 * 60); perform pg_temp.mueve(x.p, 'reception', x.b, 60);
  perform pg_temp.telefono(x.a, x.s, 1, 50); perform pg_temp.telefono(x.b, x.s, 0);
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, created_at, case_state, escalated_at, kind)
  values (co, x.s, x.a, 'presence', gen_random_uuid(), 'red', 'Guarda fuera del puesto', 'Prueba: la tiene el administrador', now() - interval '40 minutes', 'escalated', now() - interval '30 minutes', 'fuera_del_puesto');
  perform private.post_absent_tick();
  a2 := pg_temp.fuera(x.a);
  r := pg_temp.t(r, 'L6 (regla base 27) figura ausente: su "fuera del puesto" deja de sonar y queda por decidir, y su turno sigue abierto', a2.review_pending and not private.alert_unattended(a2)
    and private.alert_group(a2) = 'por_decidir' and not exists (select 1 from public.post_holder_ends e where e.post_id = x.p and e.guard_id = x.a));
  -- Una recepción tan vieja (más de 15 días) que ya nadie la cuenta: el puesto está solo.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 16 * 24 * 60); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L8 la última recepción tiene 16 días: roja', pg_temp.abiertas(x.p) = 1);
  -- El sitio apagó "Guarda fuera del puesto": no hay cómo saberlo a mitad de turno.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.como(adm); perform public.set_site_alert_timing(x.s, 'outside', 360, 600, false, 'Sitio sin GPS'); reset role;
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L9 con "fuera del puesto" apagada no hay roja a mitad de turno', pg_temp.abiertas(x.p) = 0);
  -- Suben los tiempos con la roja abierta.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60);
  perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  v := pg_temp.tiempo(adm, x.s, 'outside', 1200, 1800);
  perform pg_temp.telefono(x.a, x.s, 0, 21); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'L7 suben los tiempos con la roja abierta: no nace además la naranja', v = 'aceptado' and pg_temp.abiertas(x.p) = 1
    and (select count(*) from public.alerts a where a.site_id = x.s and private.relief_case_open(a)) = 1);

  -- ══ M. Recibe otro puesto sin entregar el primero ══
  x := pg_temp.sitio(co, sup);
  u := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (u, co, x.s, 'Portón', 8);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60); perform pg_temp.mueve(u, 'reception', x.a, 3); perform pg_temp.telefono(x.a, x.s, 0);
  perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p);
  perform pg_temp.pasan(x.s, 3); perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'M1 en el mismo sitio: roja a los 5 min en el que dejó, no en el que recibió', n = 0 and pg_temp.abiertas(x.p) = 1 and pg_temp.abiertas(u) = 0
    and (pg_temp.roja(x.p)).detail like '%recibió otro puesto%');
  x := pg_temp.sitio(co, sup);
  select o.p, o.s into u, c from pg_temp.sitio(co, sup) o;
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60); perform pg_temp.mueve(u, 'reception', x.a, 6);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'M2 en otro sitio: igual', pg_temp.abiertas(x.p) = 1 and pg_temp.abiertas(u) = 0);
  perform pg_temp.pasan(c, 10); insert into public.guard_sites (guard_id, site_id, company_id) values (x.a, c, co);
  perform pg_temp.telefono(x.a, c, 0, 7); perform pg_temp.vuelta(c); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'M3 y si sale del nuevo, su naranja es del nuevo: la roja del viejo no se la lleva', pg_temp.abiertas(x.p) = 1
    and private.relief_case_open(pg_temp.fuera(x.a)) and (pg_temp.fuera(x.a)).site_id = c);

  -- ══ N. Dos guardas se cambian de puesto dentro del sitio ("Cambiar de puesto" y "Recibir otro puesto") ══
  x := pg_temp.dos_puestos(co, sup); u := x.p_otro;
  perform pg_temp.cambia(x.a, x.p, u); perform pg_temp.pasan(x.s, 3); perform pg_temp.recibe(x.b, x.p);
  perform pg_temp.pasan(x.s, 20); perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.telefono(x.b, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'N1 el otro tarda 3 min: ninguna roja, y cada puesto con su guarda nuevo', pg_temp.abiertas(x.p) = 0 and pg_temp.abiertas(u) = 0
    and (select g.guard_id from private.post_guards(x.p) g where g.counts) = x.b and (select g.guard_id from private.post_guards(u) g where g.counts) = x.a);
  x := pg_temp.dos_puestos(co, sup); u := x.p_otro;
  perform pg_temp.cambia(x.a, x.p, u); perform pg_temp.pasan(x.s, 7); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'N2 el otro no se cambia: a los 5 min, roja solo en el que quedó sin nadie', pg_temp.abiertas(x.p) = 1 and pg_temp.abiertas(u) = 0);
  perform pg_temp.recibe(x.b, x.p);
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'N3 y cuando recibe, se cierra sola', not private.relief_case_open(a2) and not a2.review_pending);
  -- Se cambió a los 2 min, pero sin señal: el aviso entra 20 min después, con la roja ya en manos del administrador.
  x := pg_temp.dos_puestos(co, sup); u := x.p_otro;
  perform pg_temp.cambia(x.a, x.p, u); perform pg_temp.pasan(x.s, 22); perform pg_temp.vuelta(x.s);
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = (pg_temp.roja(x.p)).id;
  perform pg_temp.recibe(x.b, x.p, 20);
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'N4 se cambió a tiempo sin señal: se cierra sola y no queda falta por decidir',
    not private.relief_case_open(a2) and not a2.review_pending and a2.review_note like '%fue a tiempo%');
  -- De verdad tardó 22 min: eso lo decide el administrador, como siempre (R19).
  x := pg_temp.dos_puestos(co, sup); u := x.p_otro;
  perform pg_temp.cambia(x.a, x.p, u); perform pg_temp.pasan(x.s, 22); perform pg_temp.vuelta(x.s);
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = (pg_temp.roja(x.p)).id;
  perform pg_temp.recibe(x.b, x.p);
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'N5 si de verdad estuvo solo 22 min, lo decide el administrador', private.relief_case_open(a2) and a2.review_pending and a2.cover_state = 'cubierto');
  -- El puesto ya estaba solo antes de esa entrega: que el relevo reciba enseguida no borra lo anterior.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 2 * 60); perform pg_temp.telefono(x.a, x.s, 0, 11); perform pg_temp.vuelta(x.s);
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = (pg_temp.roja(x.p)).id;
  perform pg_temp.pasan(x.s, 1);
  perform pg_temp.como(x.a); perform public.record_handover(gen_random_uuid(), x.p, 'delivery', '[]'::jsonb); reset role;
  perform pg_temp.como(x.b); perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb); reset role;
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'N6 se había ido antes de entregar: sigue por decidir', private.relief_case_open(a2) and a2.review_pending);

  -- ══ O. El relevo programado (B) nunca llega y recibe otro guarda: la falta de B queda por decidir, haya o no señal (R15) ══
  -- quien: el que recibe. atraso: su aviso entra tantos minutos después. sube: el caso ya lo tenía el administrador. origen: el caso nació por el turno.
  for c2 in select * from (values
      ('O1 recibe otro a tiempo, con el aviso atrasado', 'otro', 47, true, 'puesto', true),
      ('O2 recibe otro con señal, sin haber subido', 'otro', 0, false, 'puesto', true),
      ('O3 recibe el programado a tiempo, con el aviso atrasado', 'programado', 47, true, 'puesto', false),
      ('O4 recibe otro a tiempo con el aviso atrasado, y el caso nació porque B no inició', 'otro', 47, true, 'turno', true),
      ('O5 lo cubre el supervisor, sin haber subido', 'supervisor', 0, false, 'puesto', true)) v(que, quien, atraso, sube, origen, por_decidir) loop
    x := pg_temp.sitio(co, sup);
    u := pg_temp.mk('guard', co, 'Guarda C'); insert into public.guard_sites (guard_id, site_id, company_id) values (u, x.s, co);
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, x.s, x.p, x.a, now() - interval '8 hours 50 minutes', now() - interval '50 minutes');
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, x.s, x.p, x.b, now() - interval '50 minutes', now() + interval '7 hours')
    returning id into c;
    perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60 + 50); perform pg_temp.mueve(x.p, 'delivery', x.a, 50);
    if c2.origen = 'turno' then
      perform private.start_tick(); perform pg_temp.vuelta(x.s);
    else
      perform pg_temp.vuelta(x.s); perform private.start_tick();
    end if;
    select a.* into a1 from public.alerts a where a.post_id = x.p and private.relief_case_open(a) order by a.created_at, a.id limit 1;
    update public.alerts set case_state = case when c2.sube then 'escalated' else 'open' end, escalated_at = case when c2.sube then now() end where id = a1.id;
    if c2.quien = 'supervisor' then
      insert into public.shift_events (id, company_id, site_id, shift_id, event, via, happened_at, actor_id, covered_by, covered_by_name, cover_kind, needs_arrival)
      values (gen_random_uuid(), co, x.s, c, 'covered', 'app', now(), sup, sup, 'Supervisor V', 'supervisor', true) returning id into u;
      insert into public.shift_events (company_id, site_id, shift_id, event, via, happened_at, actor_id, ref_id) values (co, x.s, c, 'cover_arrived', 'app', now(), sup, u);
      perform private.cover_fills_post(u);
    else
      perform pg_temp.como(case when c2.quien = 'otro' then u else x.b end);
      perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb, p_happened_at => now() - make_interval(mins => c2.atraso),
                                     p_clock => jsonb_build_object('age_s', c2.atraso * 60));
      reset role;
    end if;
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || case when c2.por_decidir then ': queda por decidir' else ': se cierra sola' end,
      a1.source = case c2.origen when 'turno' then 'late_start' else 'relief' end and a2.review_pending = c2.por_decidir
      and (c2.por_decidir or not private.relief_case_open(a2) and a2.review_note like '%fue a tiempo%') and not private.alert_unattended(a2));
  end loop;

  -- ══ P. El cruce con "Voy a cubrir" (R17), tercera vuelta de la revisión: quien iba deja de ir con el puesto ya cerrado, y al día
  --      siguiente el puesto pide guarda y sigue vacío. Un caso abierto pero callado no tapa la roja (R19). ══
  for c2 in select * from (values ('termina el turno de quien iba'), ('le cancelan la ida'), ('avisa "No puedo llegar"')) z(que) loop
    x := pg_temp.sitio(co, sup);
    select sp.cover_from, sp.cover_to into tf, tt from public.site_posts sp where sp.id = x.p;
    perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 6);
    perform pg_temp.vuelta(x.s);
    perform pg_temp.como(sup);
    c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p);
    reset role;
    perform pg_temp.vuelta(x.s);
    a1 := pg_temp.roja(x.p);
    -- El puesto cierra por hoy, y después Beto deja de ir.
    update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                                 cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.p;
    if c2.que like 'termina%' then
      update public.shifts set starts_at = now() - interval '10 minutes', ends_at = now() - interval '1 minute' where id = c;
    elsif c2.que like 'le cancelan%' then
      update public.shifts set cancelled = true where id = c;
    else
      perform pg_temp.como(x.b); perform public.cover_cant_arrive(c, 'averia'); reset role;
    end if;
    perform pg_temp.vuelta(x.s);
    a2 := pg_temp.roja(x.p);
    r := pg_temp.t(r, 'P1 ' || c2.que || ' con el puesto ya cerrado: el caso queda abierto, sin rojo y sin sonar (' || a2.severity || ' ' || coalesce(a2.cover_state, '-') || ')',
      a1.cover_state = 'en_camino' and not private.post_needs_guard(x.p) and a2.id = a1.id and private.relief_case_open(a2) and not private.alert_unattended(a2)
      and not private.alert_unattended(a2));
    -- Al día siguiente el puesto vuelve a pedir guarda y sigue vacío.
    update public.site_posts set cover_from = tf, cover_to = tt where id = x.p;
    perform pg_temp.pasan(x.s, 13 * 60);
    perform pg_temp.vuelta(x.s);
    a2 := pg_temp.roja(x.p);
    r := pg_temp.t(r, 'P2 ' || c2.que || ': al día siguiente pide guarda y sigue vacío: el mismo caso vuelve a sonar en su paso, sin saltarse a nadie (' || a2.severity || ' ' || a2.case_state || ')',
      pg_temp.abiertas(x.p) = 1 and a2.id = a1.id and (select count(*) from public.alerts a where a.post_id = x.p) = 1
      and private.alert_unattended(a2) and a2.step = 1 and a2.case_state = 'open'
      and exists (select 1 from public.alert_messages m where m.alert_id = a2.id and m.body = 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.')
      -- Suena de verdad: el aviso con sirena al supervisor del sitio, no solo el color.
      and exists (select 1 from public.push_outbox o where o.user_id = sup and o.dedupe_key like 'alert_ring:' || a2.id::text || ':%'
                     and o.title like '🔴 %Puesto sin guarda'));
    perform pg_temp.vuelta(x.s);
    r := pg_temp.t(r, 'P2b ' || c2.que || ': y no se repite el mensaje ni nace otra en la vuelta siguiente',
      (select count(*) from public.alerts a where a.post_id = x.p) = 1
      and (select count(*) from public.alert_messages m where m.alert_id = a2.id and m.body = 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.') = 1);
  end loop;

  -- "No puedo llegar" no es "lo cubría y se fue": nunca llegó (excepción de R17 aprobada por Isaac el 23 dic).
  -- Con el puesto ya cerrado y el caso cerrado por la administración, no nace ninguna roja.
  x := pg_temp.sitio(co, sup);
  select sp.cover_from, sp.cover_to into tf, tt from public.site_posts sp where sp.id = x.p;
  perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 6);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(sup);
  c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p);
  reset role;
  update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                               cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.p;
  perform pg_temp.como(x.b); perform public.cover_cant_arrive(c, 'averia'); reset role;
  perform pg_temp.vuelta(x.s);
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 37);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'P3 "No puedo llegar" con el puesto cerrado y el caso cerrado a mano: 37 min después no nace ninguna roja',
    not exists (select 1 from private.post_empty(x.p)) and pg_temp.abiertas(x.p) = 0 and (select count(*) from public.alerts a where a.post_id = x.p) = 1);
  -- En horario: la roja vuelve (R17), y lo que se dice del puesto es lo que pasó: se entregó y nadie lo recibió.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 6);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.como(sup);
  c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p);
  reset role;
  perform pg_temp.como(x.b); perform public.cover_cant_arrive(c, 'averia'); reset role;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'P4 "No puedo llegar" en horario: la roja vuelve, y el puesto no dice que Beto "lo cubría y ya no está" (' || coalesce((select e.reason from private.post_empty(x.p) e), '-') || ')',
    pg_temp.abiertas(x.p) = 1 and (select e.reason = 'delivered' and e.detail not like '%lo cubría%' from private.post_empty(x.p) e));
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 31);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'P4b la cierran y sigue vacío: la que vuelve a los 30 min dice que sigue sin guarda, que nadie va y quién la había cerrado',
    pg_temp.abiertas(x.p) = 1 and (pg_temp.roja(x.p)).detail like 'Garita sigue sin guarda y nadie va en camino. Admin V cerró esta alerta a las %. Mande a alguien.' and (pg_temp.roja(x.p)).detail not like '%lo cubría%');

  -- Con alguien en camino y a tiempo no suena otra, aunque una persona cierre el caso por el que iba (R19).
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 60);
  perform pg_temp.vuelta(x.s);
  perform pg_temp.tiempo(adm, x.s, 'reopen', 360, 360);
  perform pg_temp.como(sup);
  c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p,
                              p_eta => now() + interval '25 minutes');
  reset role;
  perform pg_temp.vuelta(x.s);
  perform pg_temp.cierra(adm, x.p);
  perform pg_temp.pasan(x.s, 8, false);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'P5 cierran el caso con Beto en camino y a tiempo: pasado el plazo no suena otra roja',
    exists (select 1 from private.post_on_way(x.s, x.p) o where not o.late) and pg_temp.abiertas(x.p) = 0
    and (select count(*) from public.alerts a where a.post_id = x.p) = 1);
  -- Si no llega a su hora, deja de contar: el puesto sigue vacío y vuelve la roja.
  update public.shift_cover_eta set eta = now() - interval '1 minute' where event_id in (select o.event_id from private.post_on_way(x.s, x.p) o);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'P5b Beto no llegó a su hora: vuelve la roja del puesto', pg_temp.abiertas(x.p) = 1);

  -- ══ Q. Quién falta todavía (private.case_missing_guard, R15): cuarta vuelta de la revisión. Cada condición de la regla tiene su caso:
  --      el aviso de 10 min, el de 30, "ya llegó", "le cancelaron el turno" y que quien llena el puesto no cuenta como faltante ══
  for c2 in select * from (values
      ('Q1 recibe otro a los 20 min del turno de B (solo existe el aviso de 10 min)', 20, 'nada', true),
      ('Q2 recibe otro y en el caso solo quedó el aviso de 30 min (el de 10 se cerró antes)', 50, 'cerrado10', true),
      ('Q3 B ya inició su turno (tarde) y el puesto lo recibe otro', 50, 'llego', false),
      ('Q4 a B le cancelaron el turno y el puesto lo recibe otro', 50, 'cancelado', false),
      ('Q5 el caso nació por el turno de B (a los 20 min, sin más avisos dentro) y recibe otro', 20, 'turno', true)) v(que, hace, caso, por_decidir) loop
    x := pg_temp.sitio(co, sup);
    u := pg_temp.mk('guard', co, 'Guarda C'); insert into public.guard_sites (guard_id, site_id, company_id) values (u, x.s, co);
    n := case c2.caso when 'cerrado10' then 20 else c2.hace end;
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, x.s, x.p, x.a, now() - make_interval(hours => 8, mins => n), now() - make_interval(mins => n));
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (co, x.s, x.p, x.b, now() - make_interval(mins => n), now() + interval '7 hours')
    returning id into c;
    perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60 + n);
    if c2.caso = 'cerrado10' then
      -- A sigue en el puesto: el aviso de 10 min nace solo, y el supervisor lo cierra. Media hora después A ya entregó y B sigue sin llegar.
      perform private.start_tick();
      update public.alerts set reviewed_at = now(), review_outcome = 'justified', review_note = 'Prueba: avisó que venía'
       where site_id = x.s and source = 'late_start' and source_id = md5(c::text || '|late')::uuid;
      perform pg_temp.pasan(x.s, 30);
      update public.shifts set starts_at = starts_at - interval '30 minutes', ends_at = ends_at - interval '30 minutes' where site_id = x.s;
      perform pg_temp.mueve(x.p, 'delivery', x.a, 45);
    else
      perform pg_temp.mueve(x.p, 'delivery', x.a, n);
    end if;
    if c2.caso = 'turno' then
      perform private.start_tick(); perform pg_temp.vuelta(x.s);
    else
      perform pg_temp.vuelta(x.s); perform private.start_tick();
    end if;
    select a.* into a1 from public.alerts a where a.post_id = x.p and private.relief_case_open(a) order by a.created_at, a.id limit 1;
    -- Lo que la prueba supone del caso, comprobado: qué avisos del turno de B quedaron dentro.
    r := pg_temp.t(r, c2.que || ': el caso lleva el aviso que toca',
      a1.case_state is distinct from 'escalated' and (c2.caso = 'turno' or not a1.review_pending)
      and case when c2.caso = 'turno'
            then a1.source = 'late_start' and a1.source_id = md5(c::text || '|late')::uuid
                 and not exists (select 1 from public.alert_merged g where g.case_alert = a1.id and g.source = 'late_start')
            else a1.source = 'relief' and exists (
                   select 1 from public.alert_merged g where g.case_alert = a1.id and g.source = 'late_start'
                      and g.source_id = md5(c::text || case c2.caso when 'cerrado10' then '|30' else '|late' end)::uuid) end
      and (c2.caso not in ('nada', 'cerrado10') or not exists (
             select 1 from public.alert_merged g where g.case_alert = a1.id and g.source = 'late_start'
                and g.source_id = md5(c::text || case c2.caso when 'cerrado10' then '|late' else '|30' end)::uuid)));
    if c2.caso = 'llego' then
      insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id)
      values (co, x.s, c, x.b, 'arrival', 'app', now() - interval '2 minutes', x.b);
    elsif c2.caso = 'cancelado' then
      update public.shifts set cancelled = true where id = c;
    end if;
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || ': la regla dice ' || case when c2.por_decidir then 'que B falta' else 'que no falta nadie' end || ', y quien llena el puesto no cuenta',
      private.relief_case_open(a2) and private.case_missing_guard(a2, u) = c2.por_decidir and not private.case_missing_guard(a2, x.b));
    perform pg_temp.como(u);
    perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb, p_happened_at => now(), p_clock => jsonb_build_object('age_s', 0));
    reset role;
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || case when c2.por_decidir then ': queda por decidir' else ': se cierra sola' end,
      a2.review_pending = c2.por_decidir and not private.alert_unattended(a2)
      and (c2.por_decidir or not private.relief_case_open(a2) and a2.review_note = 'Resuelta: llegó el relevo.'));
  end loop;


  -- Q6 Vuelve quien tenía el puesto, y el único turno sin iniciar del caso es el suyo (se quedó a doblar y no lo marcó): no falta nadie más.
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.a, now() - interval '8 hours 20 minutes', now() - interval '20 minutes');
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.a, now() - interval '20 minutes', now() + interval '7 hours 40 minutes');
  perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60 + 20);
  perform pg_temp.telefono(x.a, x.s, 0, 11);
  perform pg_temp.vuelta(x.s); perform private.start_tick(); perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'Q6 salió del sitio quien doblaba sin marcarlo: roja del puesto con el aviso de su turno dentro',
    a1.source = 'relief' and a1.case_state is distinct from 'escalated'
    and exists (select 1 from public.alert_merged g where g.case_alert = a1.id and g.source = 'late_start')
    and not private.case_missing_guard(a1, x.a) and private.case_missing_guard(a1, x.b));
  perform pg_temp.telefono(x.a, x.s, 0); perform pg_temp.vuelta(x.s);
  select * into a2 from public.alerts a where a.id = a1.id;
  r := pg_temp.t(r, 'Q6 vuelve: se cierra sola, porque quien faltaba es él mismo',
    not a2.review_pending and not private.relief_case_open(a2) and a2.review_note = 'Resuelta: Guarda A volvió al sitio.');

  -- Q7 Llega a cubrir el guarda cuyo turno sin iniciar está en el caso (A se fue antes de su hora y mandaron a B, que entraba después).
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.a, now() - interval '4 hours', now() - interval '20 minutes') returning id into c;
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id)
  values (co, x.s, c, x.a, 'arrival', 'app', now() - interval '4 hours', x.a);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.b, now() - interval '20 minutes', now() + interval '7 hours 40 minutes');
  perform pg_temp.mueve(x.p, 'reception', x.a, 4 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 50);
  perform pg_temp.vuelta(x.s); perform private.start_tick(); perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'Q7 puesto vacío y B sin iniciar su turno: roja del puesto con el aviso del turno de B dentro',
    a1.source = 'relief' and a1.case_state is distinct from 'escalated'
    and exists (select 1 from public.alert_merged g where g.case_alert = a1.id and g.source = 'late_start')
    and not private.case_missing_guard(a1, x.b) and private.case_missing_guard(a1, x.a));
  insert into public.shift_events (id, company_id, site_id, shift_id, event, via, happened_at, actor_id, covered_by, covered_by_name, cover_kind, needs_arrival)
  values (gen_random_uuid(), co, x.s, c, 'covered', 'app', now(), sup, x.b, 'Guarda B', 'guard', true) returning id into u;
  insert into public.shift_events (company_id, site_id, shift_id, event, via, happened_at, actor_id, ref_id)
  values (co, x.s, c, 'cover_arrived', 'app', now(), x.b, u);
  perform private.cover_fills_post(u);
  select * into a2 from public.alerts a where a.id = a1.id;
  r := pg_temp.t(r, 'Q7 B llega a cubrir: se cierra sola, porque quien faltaba es él mismo',
    not a2.review_pending and not private.relief_case_open(a2) and a2.review_note = 'Resuelta: lo cubre Guarda B, que está en el sitio.');

  -- ══ R. Atender "Puesto sin guarda" (diseño una-alerta-no-se-calla-gratis). "Entendido" y "Lo llamo ahora" callan solo el teléfono de
  --      quien toca: la roja sigue suya de nadie, y sube a su hora. "Voy en camino" no vale en un puesto vacío: se dice qué tocar ══
  for c2 in select * from (values ('R1 "Entendido"', 'ack'), ('R2 "Lo llamo ahora"', 'calling')) v(que, resp) loop
    x := pg_temp.sitio(co, sup);
    perform pg_temp.mueve(x.p, 'reception', x.a, 9 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 10);
    perform pg_temp.vuelta(x.s);
    -- Todo esto es una sola transacción, con una sola hora: quien la toca lo hace después de que empezó el paso.
    update public.alerts a set step_since = a.step_since - interval '1 second' where a.post_id = x.p;
    a1 := pg_temp.roja(x.p);
    perform pg_temp.como(sup); perform public.alert_respond(a1.id, c2.resp); reset role;
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || ': calla solo su teléfono; la roja sigue sin que nadie la lleve',
      a1.step = 1 and a2.step = 1 and a2.attend_state is null and pg_temp.abiertas(x.p) = 1 and private.alert_hold(a2, sup) is not null
      and private.alert_hold(a2, adm) is null);
    perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || ': antes de su hora no sube, y sigue siendo una sola alerta', a2.step = 1 and (select count(*) from public.alerts a where a.post_id = x.p) = 1);
    perform pg_temp.pasan(x.s, 30, false);
    perform pg_temp.vuelta(x.s); perform pg_temp.vuelta(x.s);
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || ': a su hora sube igual, y ahí ya no calla a nadie', a2.step > 1 and private.alert_hold(a2, sup) is null and pg_temp.abiertas(x.p) = 1);
  end loop;
  x := pg_temp.sitio(co, sup);
  perform pg_temp.mueve(x.p, 'reception', x.a, 9 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 10);
  perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p); v := null;
  begin
    perform pg_temp.como(sup); perform public.alert_respond(a1.id, 'on_way', null, now() + interval '25 minutes');
  exception when others then v := sqlerrm; end;
  reset role;
  select * into a2 from public.alerts a where a.id = a1.id;
  r := pg_temp.t(r, 'R3 "Voy en camino" en un puesto vacío: no se guarda y le dice qué tocar (' || coalesce(v, 'lo aceptó') || ')',
    v = 'Este puesto está sin guarda. Toque "Voy a cubrir" o mande a alguien.' and a2.attend_state is null and pg_temp.abiertas(x.p) = 1);

  -- ══ T. El puesto nuevo, que nadie ha recibido nunca (24 dic): con un turno cargado que ya empezó cuenta como vacío desde la hora de
  --      ese turno, igual que cualquier otro. Sin turno cargado se queda como estaba ("Puesto sin turno programado") ══
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.b, now() - interval '3 minutes', now() + interval '8 hours') returning id into c;
  perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p);
  update public.shifts set starts_at = now() - interval '6 minutes' where id = c;
  perform pg_temp.vuelta(x.s);
  a1 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'T1 puesto nuevo con turno cargado: a los 3 min no suena; a los 6, roja, y dice desde qué hora',
    n = 0 and pg_temp.abiertas(x.p) = 1 and a1.detail like '%el turno empezó a las%nadie ha recibido el puesto%');
  -- Pedro inicia su turno pero no recibe el puesto: sigue vacío.
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id)
  values (co, x.s, c, x.b, 'arrival', 'app', now(), x.b);
  perform pg_temp.telefono(x.b, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T2 inicia turno y no recibe el puesto: la roja sigue', pg_temp.abiertas(x.p) = 1 and exists (select 1 from private.post_empty(x.p)));
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T3 una sola, en cada vuelta', pg_temp.abiertas(x.p) = 1 and (select count(*) from public.alerts a where a.post_id = x.p and a.title = 'Puesto sin guarda') = 1);
  perform pg_temp.como(x.b);
  perform public.record_handover(gen_random_uuid(), x.p, 'reception', '[]'::jsonb);
  reset role;
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T4 recibe el puesto: deja de sonar', pg_temp.abiertas(x.p) = 0 and not exists (select 1 from private.post_empty(x.p)));
  -- Tiene otro puesto en la mano: el suyo, que nadie ha recibido nunca, está vacío.
  x := pg_temp.sitio(co, sup);
  u := gen_random_uuid();
  insert into public.site_posts (id, company_id, site_id, name, shift_hours) values (u, co, x.s, 'Portón', 8);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.b, now() - interval '6 minutes', now() + interval '8 hours');
  perform pg_temp.recibe(x.b, u);
  perform pg_temp.telefono(x.b, x.s, 0); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T5 el guarda del turno recibió otro puesto: el suyo, nuevo, tiene su roja', pg_temp.abiertas(x.p) = 1);
  -- Sin turno cargado, o con el turno cancelado: no hay roja de puesto vacío.
  x := pg_temp.sitio(co, sup);
  perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, cancelled)
  values (co, x.s, x.p, x.b, now() - interval '20 minutes', now() + interval '8 hours', true);
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T6 puesto nuevo sin turno, o con el turno cancelado: no nace "Puesto sin guarda"',
    n = 0 and pg_temp.abiertas(x.p) = 0 and not exists (select 1 from private.post_empty(x.p)));
  -- Un turno que ya terminó, o que todavía no empieza, no hace vacío al puesto nuevo (pedido del revisor, 6.ª vuelta).
  x := pg_temp.sitio(co, sup);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, x.s, x.p, x.b, now() - interval '9 hours', now() - interval '10 minutes'),
         (co, x.s, x.p, x.a, now() + interval '10 minutes', now() + interval '8 hours');
  perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'T7 puesto nuevo con un turno ya terminado y otro que aún no empieza: no cuenta como vacío ni nace "Puesto sin guarda"',
    pg_temp.abiertas(x.p) = 0 and not exists (select 1 from private.post_empty(x.p))
    and not exists (select 1 from public.alerts a where a.post_id = x.p and a.title = 'Puesto sin guarda'));

  -- ══ U. Vuelve el guarda de antes mientras alguien va en camino (R17): quien va sigue decidiendo y el caso no se cierra. Si ya
  --      nadie va (aunque la alerta todavía diga "en camino"), el caso se resuelve con su vuelta. Quién va lo dice private.post_on_way ══
  for c2 in select * from (values ('U1 Beto va en camino y a tiempo', true), ('U2 a Beto le cancelaron la ida y la alerta aún dice "en camino"', false)) z(que, va) loop
    x := pg_temp.sitio(co, sup);
    perform pg_temp.mueve(x.p, 'reception', x.a, 3 * 60);
    perform pg_temp.telefono(x.a, x.s, 0, 25); perform pg_temp.vuelta(x.s);
    perform pg_temp.como(sup);
    c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p);
    reset role;
    a1 := pg_temp.roja(x.p);
    if not c2.va then update public.shifts set cancelled = true where id = c; end if;
    -- A vuelve al sitio. Solo corre el reloj del puesto: el de las llegadas todavía no ha pasado.
    perform pg_temp.telefono(x.a, x.s, 0); perform private.presence_check(x.a); perform private.relief_tick();
    select * into a2 from public.alerts a where a.id = a1.id;
    r := pg_temp.t(r, c2.que || ', y vuelve quien tenía el puesto: ' || case when c2.va then 'el caso sigue abierto con Beto en camino' else 'el caso se resuelve con su vuelta' end,
      a1.cover_state = 'en_camino' and not exists (select 1 from private.post_empty(x.p))
      and exists (select 1 from private.post_on_way(x.s, x.p)) = c2.va
      and case when c2.va then private.relief_case_open(a2) and a2.cover_state = 'en_camino' and a2.review_note is null
               else not private.relief_case_open(a2) or a2.review_pending end);
  end loop;

  -- ══ V. Quién lleva la alerta. Un solo lugar lo contesta: private.alert_hold ══
  -- V1. Todo estado que la tabla admite está clasificado: si alguien suma uno, esta prueba obliga a decir si la lleva alguien o no.
  select array_agg(m[1] order by m[1]) into v_est
    from pg_constraint k, regexp_matches(pg_get_constraintdef(k.oid), '''(\w+)''::text', 'g') m
   where k.conrelid = 'public.alerts'::regclass and k.conname = 'alerts_attend_state_check';
  r := pg_temp.t(r, 'V1 los estados de atención que admite la tabla son los que private.alert_hold clasifica (' || array_to_string(v_est, ', ') || ')',
    v_est = array['a_distancia', 'cumplido', 'en_camino', 'en_sitio', 'tarde', 'tomada']);
  -- V2. Cada estado, con la hora por delante, vencida y sin hora. Calla quien dio una hora que no ha pasado, y lo ya cumplido.
  select count(*), count(*) filter (where (private.alert_hold(jsonb_populate_record(null::public.alerts, jsonb_build_object('source', 'other',
                 'case_state', 'open', 'severity', z.sev, 'attend_state', z.att, 'attend_eta', z.eta))) is not null)
               is distinct from coalesce(z.att = 'cumplido' or z.att in ('tomada', 'en_camino', 'en_sitio') and z.eta > now(), false))
    into n, n2
    from (select sev, att, eta from unnest(array['red', 'orange']) sev, unnest(v_est || array[null::text]) att,
                 unnest(array[null, now() + interval '5 minutes', now() - interval '5 minutes']) eta) z;
  r := pg_temp.t(r, 'V2 las ' || n || ' combinaciones de color, atención y hora contra alert_hold (distintas: ' || n2 || ')', n = 42 and n2 = 0);

  -- V3. El recorrido de F11: tocan "Entendido" o "Lo llamo ahora" en la roja, mandan a alguien, el puesto cierra y quien iba deja de ir.
  --     Al día siguiente el puesto pide guarda y sigue vacío: el mismo caso vuelve a rojo, suena y sube.
  for c2 in select * from (values
      ('"Lo llamo ahora" y le cancelan la ida', 'calling', false),
      ('"Entendido" y avisa "No puedo llegar"', 'ack', true)) z(que, resp, avisa) loop
    x := pg_temp.sitio(co, sup);
    select sp.cover_from, sp.cover_to into tf, tt from public.site_posts sp where sp.id = x.p;
    perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 6);
    perform pg_temp.vuelta(x.s);
    a1 := pg_temp.roja(x.p);
    perform pg_temp.como(sup);
    perform public.alert_respond(a1.id, c2.resp);
    reset role;
    perform pg_temp.como(sup);
    c := public.site_cover_open(p_site => x.s, p_covered_by => x.b, p_until => now() + interval '4 hours', p_note => 'Va Beto', p_post => x.p);
    reset role;
    perform pg_temp.vuelta(x.s);
    a1 := pg_temp.roja(x.p);
    -- El puesto cierra por hoy, y después Beto deja de ir.
    update public.site_posts set cover_from = ((now() + interval '3 hours') at time zone private.photo_tz())::time,
                                 cover_to = ((now() + interval '4 hours') at time zone private.photo_tz())::time where id = x.p;
    if c2.avisa then
      perform pg_temp.como(x.b); perform public.cover_cant_arrive(c, 'averia'); reset role;
    else
      update public.shifts set cancelled = true where id = c;
    end if;
    perform pg_temp.vuelta(x.s); perform private.alert_ladder_tick();
    a2 := pg_temp.roja(x.p);
    r := pg_temp.t(r, 'V3b ' || c2.que || ': mandan a Beto, el puesto cierra y Beto deja de ir: el caso queda abierto y callado (atención: '
                      || coalesce(a2.attend_state, '-') || ')',
      a1.id = a2.id and a1.cover_state = 'en_camino' and not private.post_needs_guard(x.p) and private.relief_case_open(a2)
      and not private.alert_unattended(a2) and a2.cover_state is null and not private.alert_unattended(a2));
    -- Al día siguiente el puesto vuelve a pedir guarda y sigue vacío.
    update public.site_posts set cover_from = tf, cover_to = tt where id = x.p;
    perform pg_temp.pasan(x.s, 13 * 60);
    perform pg_temp.vuelta(x.s); perform private.alert_ladder_tick();
    a2 := pg_temp.roja(x.p);
    r := pg_temp.t(r, 'V3c ' || c2.que || ': al día siguiente pide guarda y sigue vacío: el mismo caso vuelve a sonar en su paso, sin saltarse a nadie ('
                      || a2.severity || ' ' || a2.case_state || ')',
      pg_temp.abiertas(x.p) = 1 and a2.id = a1.id and (select count(*) from public.alerts a where a.post_id = x.p) = 1
      and private.alert_unattended(a2) and a2.step = 1 and a2.case_state = 'open'
      and (select count(*) from public.alert_messages m where m.alert_id = a2.id
              and m.body = 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.') = 1
      and exists (select 1 from public.push_outbox o where o.user_id = sup and o.dedupe_key like 'alert_ring:' || a2.id::text || ':%'
                     and o.title like '🔴 %Puesto sin guarda'));
    perform pg_temp.vuelta(x.s); perform private.alert_ladder_tick();
    r := pg_temp.t(r, 'V3d ' || c2.que || ': y no se repite ni nace otra en la vuelta siguiente',
      (select count(*) from public.alerts a where a.post_id = x.p) = 1
      and (select count(*) from public.alert_messages m where m.alert_id = a2.id and m.body = 'El problema sigue y nadie lo está atendiendo: vuelve a sonar.') = 1);
  end loop;

  -- ===== C9 y C13 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: lo que entra tarde =====
  -- Entregó hace 6 horas sin señal y entra ahora. La recepción del relevo viene un minuto detrás, en otro teléfono.
  x := pg_temp.sitio(co, sup); perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.entrega(x.a, x.p, 6 * 60);
  perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p); perform pg_temp.pasan(x.s, 1); perform pg_temp.recibe(x.b, x.p, 6 * 60);
  perform pg_temp.vuelta(x.s); perform pg_temp.pasan(x.s, 10); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'C9 la entrega entra 6 horas después y el relevo un minuto detrás: no suena nada', n = 0
    and not exists (select 1 from public.alerts a where a.post_id = x.p));
  x := pg_temp.sitio(co, sup); perform pg_temp.mueve(x.p, 'reception', x.a, 8 * 60); perform pg_temp.entrega(x.a, x.p, 6 * 60);
  perform pg_temp.pasan(x.s, 4); perform pg_temp.vuelta(x.s); n := pg_temp.abiertas(x.p); perform pg_temp.pasan(x.s, 2); perform pg_temp.vuelta(x.s);
  a2 := pg_temp.roja(x.p);
  r := pg_temp.t(r, 'C9 y si el relevo no entra: una roja a los 5 min de saberse, que dice la hora verdadera [' || n || ', ' || coalesce(a2.detail, 'nada') || ']',
    n = 0 and pg_temp.abiertas(x.p) = 1 and a2.detail like '%se entregó a las ' || private.hora(co, (select h.happened_at from public.post_handovers h where h.post_id = x.p and h.kind = 'delivery')) || ' %'
    and (select h.created_at - h.happened_at > interval '5 hours' from public.post_handovers h where h.post_id = x.p and h.kind = 'delivery'));
  -- Suena la roja y, 70 minutos después, entra que B lo había recibido 10 minutos antes de que sonara.
  x := pg_temp.sitio(co, sup); perform pg_temp.mueve(x.p, 'reception', x.a, 3 * 60); perform pg_temp.mueve(x.p, 'delivery', x.a, 20);
  perform pg_temp.vuelta(x.s); a1 := pg_temp.roja(x.p); n := pg_temp.abiertas(x.p); perform pg_temp.pasan(x.s, 70); perform pg_temp.recibe(x.b, x.p, 80);
  a2 := pg_temp.roja(x.p); perform pg_temp.vuelta(x.s);
  r := pg_temp.t(r, 'C13 entra que ya lo había recibido antes de que sonara: esa alerta se cierra y no nace otra',
    n = 1 and a1.id = a2.id and not private.relief_case_open(a2) and pg_temp.abiertas(x.p) = 0
    and (select g.since = now() - interval '80 minutes' from private.post_people(x.p) g where g.guard_id = x.b and g.counts));

  raise exception E'\nINFORME:%', r;
end $$;
