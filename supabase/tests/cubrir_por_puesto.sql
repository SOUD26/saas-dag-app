-- Prueba (contrato de turnos R15): "Voy a cubrir" va por PUESTO, y "El puesto sigue sin guarda" es un hecho del puesto. Un sitio
-- con Garita y Portón, los dos solos: ir a uno nunca apaga la roja del otro. Se deshace sola (INFORME). Todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir dos_conexiones/comun/turnos.sql
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.recibe(u uuid, p uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.dale_turno(u, p);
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
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m) values (a, co, s, now(), now(), 14.6, -90.5, true, 0) on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  uid uuid; x record; tk record; al public.alerts%rowtype; al2 public.alerts%rowtype; j jsonb; n int; r text := ''; ca uuid; cb uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Caso Abierto');
  foreach uid in array array[adm, sup] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values
    (adm, co, 'company_admin', 'Admin Caso', adm || '@prueba.invalid'), (sup, co, 'supervisor', 'Sup Caso', sup || '@prueba.invalid');

  -- El supervisor tiene dónde oír: si no, toda roja sube al administrador al nacer y suena dos veces.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);

  -- ===== K1: Garita sola (A se fue) y Portón solo (B no llegó); el supervisor cubre el turno de B =====
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  select jsonb_object_agg(q ->> 'guard', q ->> 'post') into j from jsonb_array_elements(public.site_cover_shifts(x.s)) q;
  r := pg_temp.t(r, 'K1a la lista de turnos por cubrir dice el puesto', j ->> 'Guarda B' = 'Portón');
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  r := pg_temp.t(r, 'K1b va al Portón: ese queda en camino y la Garita sigue roja, sin nadie en camino',
    pg_temp.motor(cb) = 'tomada' and pg_temp.motor(ca) = 'nueva' and (select q.severity = 'red' and q.cover_state is null from public.alerts q where q.id = ca));
  perform pg_temp.como(sup);
  perform public.shift_cover_arrive(uid, 14.6, -90.5);
  reset role;
  r := pg_temp.t(r, 'K1c llega al Portón: ese queda cubierto y la Garita sigue roja', pg_temp.motor(cb) = 'por_decidir' and pg_temp.motor(ca) = 'nueva');
  -- C recibe la Garita: la cobertura del Portón no termina
  perform pg_temp.dale_turno(x.c, x.garita);
  perform pg_temp.como(x.c);
  perform public.record_handover(gen_random_uuid(), x.garita, 'reception', '[]'::jsonb, p_lat => 14.6, p_lng => -90.5);
  reset role;
  r := pg_temp.t(r, 'K1d un guarda recibe la Garita: la cobertura del Portón sigue',
    not exists (select 1 from public.shift_events e where e.event = 'cover_ended' and e.shift_id = uid) and pg_temp.motor(ca) = 'por_decidir');
  perform pg_temp.como(x.b);
  perform public.record_handover(gen_random_uuid(), x.porton, 'reception', '[]'::jsonb, p_lat => 14.6, p_lng => -90.5);
  reset role;
  r := pg_temp.t(r, 'K1e B recibe el Portón: ahora sí termina', exists (select 1 from public.shift_events e where e.event = 'cover_ended' and e.shift_id = uid));

  -- ===== K2: cobertura sin turno cargado, a la Garita =====
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  uid := public.site_cover_open(p_site => x.s, p_covered_by => x.d, p_until => now() + interval '4 hours', p_note => 'Va D',
                                p_eta => now() + interval '10 minutes', p_post => x.garita);
  reset role;
  r := pg_temp.t(r, 'K2a el turno de cobertura nace con su puesto y solo la Garita queda en camino',
    (select q.post_id = x.garita from public.shifts q where q.id = uid) and pg_temp.motor(ca) = 'tomada' and pg_temp.motor(cb) = 'nueva');
  -- una web o un APK anterior no manda el puesto: con dos puestos solos no se adivina
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  perform pg_temp.como(sup);
  uid := public.site_cover_open(p_site => x.s, p_covered_by => x.d, p_until => now() + interval '4 hours', p_note => 'Va D');
  reset role;
  r := pg_temp.t(r, 'K2b app anterior y dos puestos solos: ninguna roja se apaga',
    (select count(*) from public.alerts q where q.site_id = x.s and q.severity = 'red' and pg_temp.motor(q.id) = 'nueva') = 2);
  update public.guard_sites set post_id = x.garita where site_id = x.s and guard_id = x.d;
  r := pg_temp.t(r, 'K2e y no se supone que quien cubre va a su puesto de siempre', private.shift_post(uid) is null);
  -- con uno solo pidiendo guarda, ese es
  x := pg_temp.sitio(co, sup, 40, true);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  perform pg_temp.como(sup);
  uid := public.site_cover_open(p_site => x.s, p_covered_by => x.d, p_until => now() + interval '4 hours', p_note => 'Va D');
  reset role;
  r := pg_temp.t(r, 'K2c app anterior y un solo puesto solo: ese queda en camino', pg_temp.motor(ca) = 'tomada');
  begin
    perform pg_temp.como(sup);
    perform public.site_cover_open(p_site => x.s, p_covered_by => x.c, p_until => now() + interval '4 hours', p_note => 'Va C', p_post => gen_random_uuid());
    n := 0;
  exception when others then n := case when sqlerrm like '%no es de ese sitio%' then 1 else 0 end;
  end;
  reset role;
  r := pg_temp.t(r, 'K2d un puesto de otro sitio se rechaza', n = 1);

  -- ===== K3: B no llega y C recibe el puesto, sin que nadie cierre ningún turno =====
  x := pg_temp.sitio(co, sup, 20, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;  -- A entregó
  perform private.start_tick();
  perform pg_temp.recibe(x.c, x.garita);
  set local session_replication_role = replica;  -- el turno de B pudo cortarse al darle el puesto a otro
  update public.shifts set ends_at = ends_at - interval '15 minutes' where site_id = x.s and guard_id = x.a;
  update public.shifts set starts_at = starts_at - interval '15 minutes' where site_id = x.s and guard_id = x.b;
  set local session_replication_role = origin;
  perform private.start_tick();
  r := pg_temp.t(r, 'K3a a los 30 min no nace "El puesto sigue sin guarda" con C dentro; la falta de B sigue en su aviso',
    (select count(*) = 1 and bool_and(q.severity = 'orange' and q.guard_id = x.b) from public.alerts q where q.site_id = x.s and q.source = 'late_start'));
  x := pg_temp.sitio(co, sup, 40, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  perform private.start_tick();
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  r := pg_temp.t(r, 'K3b sin nadie en el puesto sí sale la roja a los 30 min', (select q.severity = 'red' from public.alerts q where q.id = cb));
  perform pg_temp.recibe(x.c, x.garita);
  perform private.start_tick();
  r := pg_temp.t(r, 'K3c C lo recibe: deja de sonar y la falta de B queda por decidir',
    pg_temp.motor(cb) = 'por_decidir' and (select count(*) from public.alerts q where q.site_id = x.s and q.severity = 'red' and private.relief_case_open(q)) = 0);

  -- ===== K4: A se quedó desde el turno anterior porque B no llegó =====
  x := pg_temp.sitio(co, sup, 40, false);
  perform private.start_tick();
  select * into al from public.alerts where site_id = x.s and guard_id = x.b;
  r := pg_temp.t(r, 'K4a la roja suena como siempre (naranja y roja), es del mismo tipo y dice quién sigue en el puesto',
    al.severity = 'red' and al.title = 'El relevo no llegó (30 min): Guarda A sigue en el puesto'
    and private.alert_kind(al) = 'puesto_sigue_sin_guarda' and pg_temp.sonidos(al.id) = 2);
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4b A recibe otra vez: no es el relevo, sigue roja', pg_temp.motor(al.id) = 'nueva');
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'K4c C lo releva: deja de sonar y la falta de B queda por decidir', pg_temp.motor(al.id) = 'por_decidir');
  x := pg_temp.sitio(co, sup, 40, false);
  perform private.start_tick();
  select * into al from public.alerts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(x.a);
  perform public.record_handover(gen_random_uuid(), x.garita, 'delivery', '[]'::jsonb);
  reset role;
  update public.post_handovers set created_at = now() - interval '6 minutes' where site_id = x.s and kind = 'delivery';
  update public.post_handovers set created_at = now() - interval '9 hours' where site_id = x.s and kind = 'reception';
  n := pg_temp.sonidos(al.id);
  perform private.relief_tick();
  r := pg_temp.t(r, 'K4d A entrega y se va: el mismo caso pasa a "Puesto sin guarda" y vuelve a sonar',
    (select q.title = 'Puesto sin guarda' and q.severity = 'red' from public.alerts q where q.id = al.id) and pg_temp.sonidos(al.id) = n + 1);

  -- A no se releva a sí mismo: el supervisor que va en camino sigue, por los dos caminos
  x := pg_temp.sitio(co, sup, 40, false);
  perform private.start_tick();
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'K4e A toca "Iniciar turno": el supervisor sigue en camino', not pg_temp.libre(uid) and pg_temp.motor(cb) = 'tomada');
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4f A recibe otra vez: el supervisor sigue en camino', not pg_temp.libre(uid) and pg_temp.motor(cb) = 'tomada');
  perform pg_temp.pasa_turno(uid, x.c);
  perform pg_temp.inicia(x.c, x.s, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'K4g C sí lo releva: el supervisor queda libre', pg_temp.libre(uid));

  -- A recibe otra vez ANTES de los 30 min: sigue siendo el de antes, la roja nace igual
  x := pg_temp.sitio(co, sup, 20, false);
  perform private.start_tick();
  perform pg_temp.recibe(x.a, x.garita);
  set local session_replication_role = replica;  -- el turno de B pudo cortarse al darle el puesto a otro
  update public.shifts set ends_at = ends_at - interval '15 minutes' where site_id = x.s and guard_id = x.a;
  update public.shifts set starts_at = starts_at - interval '15 minutes' where site_id = x.s and guard_id = x.b;
  set local session_replication_role = origin;
  perform private.start_tick();
  r := pg_temp.t(r, 'K4h A recibe otra vez antes de los 30 min: la roja sale igual y dice que sigue él',
    exists (select 1 from public.alerts q where q.site_id = x.s and q.guard_id = x.b and q.severity = 'red'
             and q.title = 'El relevo no llegó (30 min): Guarda A sigue en el puesto' and private.relief_case_open(q)));

  -- Cobertura avisada hace 6 h para un turno que empezó hace 10 min; A tomó el puesto en medio, hace 4 h
  x := pg_temp.sitio(co, sup, 10, false);
  insert into public.alerts (company_id, site_id, post_id, source, severity, title, detail, kind) values (co, x.s, x.garita, 'relief', 'red', 'Puesto sin guarda', 'Prueba', 'puesto_sin_guarda');
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  update public.shift_events set happened_at = now() - interval '6 hours', cover_from = now() - interval '10 minutes'
   where shift_id = uid and event = 'covered';
  update public.post_handovers set created_at = now() - interval '4 hours' where site_id = x.s;
  perform pg_temp.inicia(x.a, x.s, 14.6);
  r := pg_temp.t(r, 'K4i cobertura avisada antes: A inicia otra vez y no libera', not pg_temp.libre(uid));
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4j ni recibiendo otra vez', not pg_temp.libre(uid));
  perform pg_temp.pasa_turno(uid, x.c);
  perform pg_temp.inicia(x.c, x.s, 14.6);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'K4k y C sí lo releva', pg_temp.libre(uid));

  -- Desde cuándo tiene el puesto: recibir otra vez no empieza de nuevo; haberlo dejado, sí
  x := pg_temp.sitio(co, sup, 0, true);
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4l recibió hace 8 h y otra vez ahora: lo tiene desde hace 8 h',
    (select held_since from private.post_people(x.garita) where guard_id = x.a and reception_id is not null) = now() - interval '8 hours');
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at)
  select h.company_id, h.site_id, h.post_id, h.id, h.actor_id, 'abandoned', now() - interval '1 hour'
    from public.post_handovers h where h.site_id = x.s and h.created_at < now();
  perform hechos.recarga();  -- el cierre se anota una hora atrás, antes de que volviera a recibir
  r := pg_temp.t(r, 'K4m el sistema lo había sacado: lo tiene desde ahora', (select held_since from private.post_people(x.garita) where guard_id = x.a and reception_id is not null) >= now());
  x := pg_temp.sitio(co, sup, 0, true);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, x.s, x.garita, 'delivery', x.a, now() - interval '1 hour', now() - interval '1 hour');
  r := pg_temp.t(r, 'K4n entregó: no lo tiene', (select held_since from private.post_people(x.garita) where guard_id = x.a and reception_id is not null) is null);
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4o entregó y volvió a recibir: lo tiene desde ahora', (select held_since from private.post_people(x.garita) where guard_id = x.a and reception_id is not null) >= now());
  x := pg_temp.sitio(co, sup, 0, true);
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, x.s, x.porton, 'reception', x.a, now() - interval '1 hour', now() - interval '1 hour');
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'K4p se había pasado al otro puesto: lo tiene desde ahora', (select held_since from private.post_people(x.garita) where guard_id = x.a and reception_id is not null) >= now());

  -- ===== K5: iniciar turno no es recibir el puesto =====
  x := pg_temp.sitio(co, sup, 40, false);
  update public.post_handovers set kind = 'delivery' where site_id = x.s;
  perform private.start_tick();
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  perform pg_temp.inicia(x.b, x.s, 14.6);
  r := pg_temp.t(r, 'K5a B inicia y no recibe: la roja sigue', pg_temp.motor(cb) = 'nueva');
  perform pg_temp.recibe(x.b, x.garita);
  r := pg_temp.t(r, 'K5b B recibe: se resuelve', (select q.resolved_at is not null from public.alerts q where q.id = cb));

  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.inicia(x.b, x.s, 14.6);
  r := pg_temp.t(r, 'K5c B inicia y no recibe: quien va al Portón no queda libre ni el caso "Cubierto"',
    not pg_temp.libre(uid) and pg_temp.motor(cb) = 'tomada');
  begin
    perform pg_temp.como(x.b);
    perform public.record_handover(gen_random_uuid(), x.garita, 'reception', '[]'::jsonb);
    n := 0;
  exception when others then n := case when sqlerrm like 'Su turno es en Portón, no en Garita.%' then 1 else 0 end;
  end;
  reset role;
  r := pg_temp.t(r, 'K5d B intenta recibir la Garita, que no es su puesto: no entra y la cobertura del Portón sigue', n = 1 and not pg_temp.libre(uid) and pg_temp.motor(cb) = 'tomada');
  perform pg_temp.recibe(x.b, x.porton);
  r := pg_temp.t(r, 'K5e B recibe el Portón sin mandar ubicación, como hace la app: queda libre (el inicio ya lo ubicó en el sitio)', pg_temp.libre(uid));
  r := pg_temp.t(r, 'K5f y se dice qué pasó', exists (select 1 from public.shift_events e where e.event = 'cover_ended' and e.shift_id = uid
    and e.reason like '%Guarda B recibió Portón a las %'));

  -- nada lo ubica en el sitio, pero recibió el puesto: ese es el hecho (R17). La ubicación tiene su propio aviso
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.inicia(x.b, x.s, 14.9);
  r := pg_temp.t(r, 'K5g0 solo iniciar turno lejos no libera a nadie', not pg_temp.libre(uid));
  perform pg_temp.recibe(x.b, x.porton);
  r := pg_temp.t(r, 'K5g inició lejos del sitio (eso no basta) y recibe sin ubicación: la cobertura termina', pg_temp.libre(uid));

  -- la recepción trae ubicación, lejos: igual lo recibió
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  perform pg_temp.inicia(x.b, x.s, 14.6);
  perform pg_temp.como(x.b);
  perform public.record_handover(gen_random_uuid(), x.porton, 'reception', '[]'::jsonb, p_lat => 14.9, p_lng => -90.5);
  reset role;
  r := pg_temp.t(r, 'K5h inició en el sitio y recibe con ubicación lejos: la cobertura termina', pg_temp.libre(uid));

  -- ===== C14 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md: mandan a D a la Garita y después entra que C la había recibido antes =====
  for tk in select * from (values ('en camino', false), ('ya cubriendo', true)) q(caso, llego) loop
    x := pg_temp.sitio(co, sup, 40, true);
    perform private.start_tick();
    j := pg_temp.cierra(adm, x.s, x.a);
    perform pg_temp.con_turno(x.c, x.garita, '-40 minutes', '7 hours');
    select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
    perform pg_temp.como(sup);
    uid := public.site_cover_open(p_site => x.s, p_covered_by => x.d, p_until => now() + interval '4 hours', p_note => 'Va D',
                                  p_eta => now() + interval '10 minutes', p_post => x.garita);
    if tk.llego then perform pg_temp.como(x.d); perform public.shift_cover_arrive(uid, 14.6, -90.5); end if;
    reset role;
    n := (pg_temp.libre(uid))::int;
    perform pg_temp.como(x.c);
    perform public.record_handover(gen_random_uuid(), x.garita, 'reception', '[]'::jsonb, p_happened_at => now() - interval '30 minutes', p_clock => '{"age_s": 1800}');
    reset role;
    r := pg_temp.t(r, 'C14 D ' || tk.caso || ' y entra que C ya lo había recibido 30 min antes: D queda libre y avisado, y la roja deja de sonar ['
        || coalesce((select string_agg(o.title, ', ') from public.push_outbox o where o.user_id = x.d and o.dedupe_key like 'cover_off:%'), 'sin aviso') || ']',
      n = 0 and pg_temp.libre(uid) and pg_temp.motor(ca) = 'por_decidir'
      and exists (select 1 from public.push_outbox o where o.user_id = x.d and o.dedupe_key like 'cover_off:%')
      and (select g.since = now() - interval '30 minutes' from private.post_people(x.garita) g where g.guard_id = x.c and g.counts)
      and not exists (select 1 from private.post_people(x.garita) g where g.guard_id = x.d));
  end loop;

  raise exception E'\nINFORME:%', r;
end $$;
