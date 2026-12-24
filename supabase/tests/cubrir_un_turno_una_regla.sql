-- Prueba (contrato de turnos R17): "¿se puede cubrir ESTE TURNO ahora?" tiene una sola dueña, private.shift_cover_refusal.
-- Falla que la originó (22 dic, fallas-pantalla-pr199-206, punto 6): durante la primera hora después de terminar un turno, la
-- lista de "qué se puede cubrir" lo ofrecía (terminado hace menos de 1 h), quien guarda lo rechazaba ("Este turno ya terminó")
-- y la app lo elegía sola: "Voy a cubrir" no guardaba. El tablero del supervisor ofrecía "Cubrir turno" con otra copia más.
-- Lo que vigila, sin importar cómo esté escrita la regla: TODO lo que la lista ofrece se puede guardar, y NADA que se pueda
-- guardar queda fuera de la lista. Con el turno terminado se ofrece el puesto, que sí guarda, y la roja pasa a amarillo.
-- Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.motor(a uuid) returns text language sql as $f$ select private.alert_status(x) from public.alerts x where x.id = a $f$;
create function pg_temp.ticks() returns void language plpgsql as $f$
begin
  perform private.shift_rules_tick(); perform private.relief_tick(); perform private.start_tick();
end $f$;
-- Un sitio con la Garita, dos guardas (A y B) y el supervisor.
create function pg_temp.sitio(co uuid, sup uuid, out s uuid, out garita uuid, out a uuid, out b uuid) language plpgsql as $f$
declare u uuid;
begin
  s := gen_random_uuid(); garita := gen_random_uuid(); a := gen_random_uuid(); b := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  foreach u in array array[a, b] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username)
    values (u, co, 'guard', 'Guarda ' || case u when a then 'A' else 'B' end, 'g' || left(replace(u::text, '-', ''), 12));
    insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  end loop;
end $f$;
-- Turno de g en el puesto p: empezó hace p_ini min y termina hace p_fin min (negativo = todavía corre o no empieza).
-- p_recibe = a los cuántos minutos de empezar recibió el puesto (null = nunca llegó; más de 10 = llegó tarde).
create function pg_temp.turno(co uuid, s uuid, p uuid, g uuid, p_ini int, p_fin int, p_recibe int) returns uuid language plpgsql as $f$
declare v uuid;
begin
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, p, g, now() - make_interval(mins => p_ini), now() - make_interval(mins => p_fin)) returning id into v;
  if p_recibe is not null then
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
    values (co, s, p, 'reception', g, now() - make_interval(mins => p_ini - p_recibe), now() - make_interval(mins => p_ini - p_recibe));
  end if;
  return v;
end $f$;
-- El teléfono de g dejó de reportar hace p_min.
create function pg_temp.calla(co uuid, s uuid, g uuid, p_min int) returns void language sql as $f$
  insert into public.guard_presence (guard_id, site_id, company_id, last_beat_at, happened_at, inside_site)
  values (g, s, co, now() - make_interval(mins => p_min), now() - make_interval(mins => p_min), true) $f$;
create function pg_temp.opciones(quien uuid, s uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.site_cover_options(s);
  execute 'reset role';
  return j;
end $f$;
-- ¿Guardaría "cubrir este turno" ahora? Lo intenta de verdad y lo deshace. null = sí guarda; si no, lo que le diría a la persona.
create function pg_temp.no_guarda(quien uuid, p_shift uuid) returns text language plpgsql as $f$
begin
  perform pg_temp.como(quien);
  begin
    perform public.shift_cover(p_shift, null, null, 'Voy yo', now() + interval '10 minutes');
    raise exception 'DESHACER';
  exception when others then
    execute 'reset role';
    return case when sqlerrm = 'DESHACER' then null else sqlerrm end;
  end;
end $f$;
-- Lo que la lista ofrece y no guarda (null = todo lo ofrecido guarda).
create function pg_temp.ofrecidos_que_no_guardan(quien uuid, s uuid) returns text language sql as $f$
  select string_agg(format('turno de %s (%s): %s', q ->> 'guard', q ->> 'state', pg_temp.no_guarda(quien, (q ->> 'shift_id')::uuid)), ' | ')
    from jsonb_array_elements(pg_temp.opciones(quien, s) -> 'shifts') q
   where pg_temp.no_guarda(quien, (q ->> 'shift_id')::uuid) is not null $f$;
-- Lo que guarda y la lista no ofrece (null = no se le escapa nada).
create function pg_temp.guardan_y_no_se_ofrecen(quien uuid, s uuid) returns text language sql as $f$
  select string_agg(sh.id::text, ' | ')
    from public.shifts sh
   where sh.site_id = s and pg_temp.no_guarda(quien, sh.id) is null
     and not exists (select 1 from jsonb_array_elements(pg_temp.opciones(quien, s) -> 'shifts') q where (q ->> 'shift_id')::uuid = sh.id) $f$;
-- Los guardas que "debían llegar" según los contactos de la alerta.
create function pg_temp.debian(quien uuid, p_alert uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform pg_temp.como(quien);
  j := public.alert_contacts(p_alert) -> 'due';
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.cuantos(j jsonb, k text) returns int language sql as $f$ select jsonb_array_length(j -> k) $f$;
-- "Voy a cubrir" el puesto desde su alerta. p_guarda = a quién manda (null = va quien lo toca).
create function pg_temp.cubre_puesto(quien uuid, s uuid, p uuid, p_guarda uuid default null) returns uuid language plpgsql as $f$
declare v uuid;
begin
  -- Lo que esa persona cubría en otro sitio de esta prueba ya terminó (una persona no cubre dos sitios a la vez).
  update public.shifts set cancelled = true where guard_id = coalesce(p_guarda, quien) and site_id <> s and notes like 'Cobertura:%';
  perform pg_temp.como(quien);
  v := public.site_cover_open(p_site => s, p_covered_by => p_guarda, p_until => now() + interval '4 hours', p_note => 'Voy a cubrir',
                              p_eta => now() + interval '10 minutes', p_post => p);
  execute 'reset role';
  return v;
end $f$;
-- La alerta de puesto solo de este sitio (la roja que el supervisor abre).
create function pg_temp.alerta(s uuid) returns public.alerts language sql as $f$
  select a from public.alerts a where a.site_id = s and a.source in ('relief', 'late_start') and private.relief_case_open(a)
   order by (a.severity = 'red') desc, a.created_at desc limit 1 $f$;
-- Pasan p_min minutos para lo que alguien cubre en este sitio.
create function pg_temp.pasan(p_site uuid, p_min int) returns void language plpgsql as $f$
begin
  update public.shift_events set happened_at = least(happened_at, now()) - make_interval(mins => p_min), cover_from = cover_from - make_interval(mins => p_min)
   where site_id = p_site and event in ('covered', 'cover_arrived', 'cover_ended');
  update private.cover_presence set outside_since = outside_since - make_interval(mins => p_min), last_fix_at = last_fix_at - make_interval(mins => p_min),
         happened_at = happened_at - make_interval(mins => p_min) where site_id = p_site;
  update public.post_handovers set created_at = least(created_at, now()) - make_interval(mins => p_min) where site_id = p_site; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  uid uuid; x record; al public.alerts%rowtype; j jsonb; r text := ''; v text; t1 uuid; t2 uuid; cob uuid; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cubrir Un Turno');
  foreach uid in array array[adm, sup] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values
    (adm, co, 'company_admin', 'Admin Cubrir', adm || '@prueba.invalid'), (sup, co, 'supervisor', 'Sahir', sup || '@prueba.invalid');
  -- El supervisor tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);

  -- ===== N1: el guarda terminó hace 20 min, no entregó y dejó de reportar (había llegado tarde). Nadie más está programado =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.a, 500, 20, 30);
  perform pg_temp.calla(co, x.s, x.a, 21);
  perform pg_temp.ticks();
  al := pg_temp.alerta(x.s);
  r := pg_temp.t(r, 'N1a sale la roja "Puesto sin guarda"', al.title = 'Puesto sin guarda' and al.severity = 'red' and al.post_id = x.garita);
  v := pg_temp.ofrecidos_que_no_guardan(sup, x.s);
  r := pg_temp.t(r, 'N1b todo turno que la lista ofrece se puede guardar' || coalesce(' (' || v || ')', ''), v is null);
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'N1c con el turno terminado no se ofrece el turno: se ofrece el puesto', pg_temp.cuantos(j, 'shifts') = 0
    and pg_temp.cuantos(j, 'posts') = 1 and j -> 'posts' -> 0 ->> 'name' = 'Garita');
  r := pg_temp.t(r, 'N1d el tablero del supervisor no ofrece "Cubrir turno" sobre el turno terminado',
    private.site_punctuality(x.s) ->> 'shift_id' = t1::text and not (private.site_punctuality(x.s) ->> 'can_cover')::boolean);
  v := pg_temp.no_guarda(sup, t1);
  r := pg_temp.t(r, 'N1e pedir el turno terminado se rechaza y dice que se cubre el puesto', v like 'Este turno ya terminó.%puesto%');
  cob := pg_temp.cubre_puesto(sup, x.s, x.garita);
  al := pg_temp.alerta(x.s);
  r := pg_temp.t(r, 'N1f "Voy a cubrir" se guarda y la roja pasa a amarillo, en camino', cob is not null and al.severity = 'yellow'
    and al.cover_state = 'en_camino' and al.cover_by = sup and pg_temp.motor(al.id) = 'tomada');

  -- ===== N2: turno doble. El 1.º terminó hace 20 min (llegó tarde), el 2.º corre y no lo ha confirmado; su teléfono calla =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.a, 500, 20, 30);
  t2 := pg_temp.turno(co, x.s, x.garita, x.a, 20, -460, null);
  perform pg_temp.calla(co, x.s, x.a, 21);
  perform pg_temp.ticks();
  v := pg_temp.ofrecidos_que_no_guardan(sup, x.s);
  r := pg_temp.t(r, 'N2a turno doble: todo turno que la lista ofrece se puede guardar' || coalesce(' (' || v || ')', ''), v is null);
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'N2b se ofrece solo el turno que corre, no el que ya terminó', pg_temp.cuantos(j, 'shifts') = 1
    and j -> 'shifts' -> 0 ->> 'shift_id' = t2::text);
  v := pg_temp.guardan_y_no_se_ofrecen(sup, x.s);
  r := pg_temp.t(r, 'N2c nada que se pueda guardar queda fuera de la lista' || coalesce(' (' || v || ')', ''), v is null);
  perform pg_temp.como(sup);
  perform public.shift_cover(t2, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  al := pg_temp.alerta(x.s);
  r := pg_temp.t(r, 'N2d cubrir el turno que corre se guarda y su alerta queda en camino', al.cover_state = 'en_camino' and al.cover_shift = t2);
  -- quien ya va en camino vuelve a guardar (cambia su hora): no se le rechaza
  r := pg_temp.t(r, 'N2e quien ya va en camino puede guardar otra vez', pg_temp.no_guarda(sup, t2) is null);
  -- Con alguien en camino el turno sigue en la lista, diciendo quién va: otro no lo cubre encima sin confirmar el
  -- reemplazo (supabase/tests/quien_va_en_camino.sql).
  r := pg_temp.t(r, 'N2f y ese turno sigue en la lista, diciendo quién va; otra persona no lo cubre encima sin confirmar',
    pg_temp.opciones(sup, x.s) -> 'shifts' -> 0 ->> 'state' = 'cubierto_camino'
    and pg_temp.opciones(adm, x.s) -> 'shifts' -> 0 -> 'on_way' ->> 'name' = 'Sahir'
    and pg_temp.no_guarda(adm, t2) like 'Sahir ya va en camino%');
  -- llega quien cubre: el turno queda cubierto y ya no se ofrece ni se guarda otra vez (la lista de estados de la dueña)
  perform pg_temp.como(sup);
  perform public.shift_cover_arrive(t2, (select lat from public.sites where id = x.s), (select lng from public.sites where id = x.s));
  reset role;
  r := pg_temp.t(r, 'N2g llegó quien cubre: el turno queda cubierto', private.shift_state(t2) ->> 'state' = 'cubierto');
  r := pg_temp.t(r, 'N2h un turno ya cubierto no se vuelve a ofrecer', pg_temp.cuantos(pg_temp.opciones(adm, x.s), 'shifts') = 0);
  r := pg_temp.t(r, 'N2i ni se guarda otra vez, y dice por qué', pg_temp.no_guarda(adm, t2) like 'Este turno ya no se puede cubrir (estado: cubierto)%');

  -- ===== N3: nadie llegó. A los 40 min del turno sale la roja; el turno termina sin que nadie llegue =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.b, 40, -10, null);
  perform pg_temp.ticks();
  al := pg_temp.alerta(x.s);
  -- Desde el PR 216 el puesto con turno cargado que nadie recibió ya tiene su roja "Puesto sin guarda" a los 5 min
  -- (R19): el aviso de los 30 min no abre otra, se suma a ese mismo caso. Vale cualquiera de las dos formas.
  r := pg_temp.t(r, 'N3a sale la roja de los 30 min', al.severity = 'red' and (al.title like 'El puesto sigue sin guarda (30 min)%'
    or al.title = 'Puesto sin guarda' and exists (select 1 from public.alert_merged m where m.case_alert = al.id
      and m.source = 'late_start' and m.source_id = md5(t1::text || '|30')::uuid)));
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'N3b mientras el turno corre se ofrece el turno, y guarda', pg_temp.cuantos(j, 'shifts') = 1
    and pg_temp.ofrecidos_que_no_guardan(sup, x.s) is null and pg_temp.guardan_y_no_se_ofrecen(sup, x.s) is null);
  r := pg_temp.t(r, 'N3c el tablero y los contactos de la alerta dicen lo mismo: se puede cubrir',
    (private.site_punctuality(x.s) ->> 'can_cover')::boolean
    and (select bool_and((q ->> 'can_cover')::boolean) and count(*) = 1 from jsonb_array_elements(pg_temp.debian(adm, al.id)) q));
  update public.shifts set starts_at = now() - interval '500 minutes', ends_at = now() - interval '20 minutes' where id = t1;
  perform pg_temp.ticks();
  v := pg_temp.ofrecidos_que_no_guardan(sup, x.s);
  r := pg_temp.t(r, 'N3d el turno terminó hace 20 min: todo lo que la lista ofrece se puede guardar' || coalesce(' (' || v || ')', ''), v is null);
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'N3e se ofrece el puesto', pg_temp.cuantos(j, 'shifts') = 0 and pg_temp.cuantos(j, 'posts') = 1);
  r := pg_temp.t(r, 'N3f el tablero ya no ofrece "Cubrir turno" sobre el turno terminado', not (private.site_punctuality(x.s) ->> 'can_cover')::boolean);
  -- manda a un guarda (A) en vez de ir él
  cob := pg_temp.cubre_puesto(sup, x.s, x.garita, x.a);
  al := pg_temp.alerta(x.s);
  r := pg_temp.t(r, 'N3g mandar a un guarda también se guarda y la roja pasa a amarillo', cob is not null and al.severity = 'yellow'
    and al.cover_state = 'en_camino' and al.cover_by = x.a);

  -- ===== N4: lo mismo que N3, pero lo cubre el administrador =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.b, 40, -10, null);
  perform pg_temp.ticks();
  update public.shifts set starts_at = now() - interval '500 minutes', ends_at = now() - interval '20 minutes' where id = t1;
  r := pg_temp.t(r, 'N4a para el administrador también: lo ofrecido guarda y se ofrece el puesto', pg_temp.ofrecidos_que_no_guardan(adm, x.s) is null
    and pg_temp.cuantos(pg_temp.opciones(adm, x.s), 'posts') = 1);
  cob := pg_temp.cubre_puesto(adm, x.s, x.garita);
  al := pg_temp.alerta(x.s);
  r := pg_temp.t(r, 'N4b el administrador cubre el puesto: se guarda y queda en camino', cob is not null and al.cover_state = 'en_camino' and al.cover_by = adm);

  -- ===== N5: quien cubría toca "Me voy". La roja que nace no tiene guarda, y se puede cubrir desde ella =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.b, 40, -400, null);
  perform pg_temp.ticks();
  cob := pg_temp.cubre_puesto(sup, x.s, x.garita);
  perform pg_temp.como(sup);
  perform public.shift_cover_arrive(cob, 14.6, -90.5);
  j := public.shift_cover_leave(cob);
  reset role;
  perform pg_temp.pasan(x.s, 6);
  perform pg_temp.ticks(); perform pg_temp.ticks();
  select a.* into al from public.alerts a where a.site_id = x.s and a.title = 'Puesto sin guarda' and private.relief_case_open(a) and a.severity = 'red'
   order by a.created_at desc limit 1;
  r := pg_temp.t(r, 'N5a a los 5 min de "Me voy" hay una roja de ese puesto', al.id is not null and al.post_id = x.garita);
  v := pg_temp.ofrecidos_que_no_guardan(adm, x.s);
  j := pg_temp.opciones(adm, x.s);
  r := pg_temp.t(r, 'N5b desde esa roja se puede cubrir: lo ofrecido guarda y el puesto está en la lista' || coalesce(' (' || v || ')', ''),
    v is null and exists (select 1 from jsonb_array_elements(j -> 'posts') q where q ->> 'id' = x.garita::text));
  uid := pg_temp.cubre_puesto(adm, x.s, x.garita);
  r := pg_temp.t(r, 'N5c otra persona la cubre: se guarda y la roja pasa a amarillo', uid is not null
    and (select a.severity = 'yellow' and a.cover_state = 'en_camino' and a.cover_by = adm from public.alerts a where a.id = al.id));

  -- ===== N6: lo que NO cambia =====
  x := pg_temp.sitio(co, sup);
  t1 := pg_temp.turno(co, x.s, x.garita, x.a, 60, -420, 0);     -- A en su puesto, a tiempo
  t2 := pg_temp.turno(co, x.s, x.garita, x.b, -420, -900, null); -- B entra en 7 h
  perform pg_temp.calla(co, x.s, x.a, 1);
  perform pg_temp.ticks();
  j := pg_temp.opciones(sup, x.s);
  r := pg_temp.t(r, 'N6a puesto atendido: no se ofrece nada y el tablero no ofrece cubrir', pg_temp.cuantos(j, 'shifts') = 0 and pg_temp.cuantos(j, 'posts') = 0
    and not (private.site_punctuality(x.s) ->> 'can_cover')::boolean);
  r := pg_temp.t(r, 'N6b sin alerta no se cubre, y lo dice', pg_temp.no_guarda(sup, t1) like 'Ahí no hay ninguna alerta de puesto sin guarda%');
  r := pg_temp.t(r, 'N6c un turno que no ha empezado no se cubre, y lo dice', pg_temp.no_guarda(sup, t2) like 'Ese turno todavía no empieza.%');
  update public.shifts set cancelled = true where id = t1;
  r := pg_temp.t(r, 'N6d un turno cancelado no se cubre', pg_temp.no_guarda(sup, t1) is not null);
  r := pg_temp.t(r, 'N6e un guarda no puede preguntar ni cubrir', pg_temp.no_guarda(x.b, t2) like 'no autorizado%');

  raise exception E'\nINFORME:%', r;
end $$;
