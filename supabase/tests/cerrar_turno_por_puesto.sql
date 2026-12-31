-- Prueba (contrato de turnos R15): el caso y su cierre van por PUESTO. Un sitio con Garita y Portón: lo que pasa en uno nunca
-- apaga la alerta del otro, y la falta de quien se fue queda por decidir aunque llegue el relevo. Se deshace sola (INFORME).
\ir dos_conexiones/comun/cupo_de_dos.sql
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

-- Un acta con su implemento, tocada [p_min] minutos antes de ahora y guardada en este momento.
create function pg_temp.acta(u uuid, p uuid, k text, p_min int, p_estado text default 'ok') returns void language plpgsql as $f$
declare v_items jsonb := (select jsonb_agg(jsonb_build_object('implement_id', id, 'status', p_estado)) from public.site_implements where post_id = p);
begin
  perform pg_temp.como(u);
  perform public.record_handover(gen_random_uuid(), p, k, v_items,
    p_happened_at => now() - make_interval(mins => p_min), p_clock => jsonb_build_object('age_s', p_min * 60));
  execute 'reset role';
end $f$;
create function pg_temp.sin_entrega(p uuid) returns text language sql as $f$
  select coalesce(string_agg(g.full_name, ', ' order by x.created_at), 'nadie') from public.alerts x join public.profiles g on g.id = x.related_guard_id
   where x.post_id = p and x.kind = 'relevo_sin_entrega' $f$;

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

  -- ===== G1: B no llegó al Portón; A se fue de la Garita; C recibe la Garita =====
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  n := pg_temp.sonidos(cb);
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  r := pg_temp.t(r, 'G1a dos puestos solos, dos casos rojos, cada uno con su puesto; el del Portón no cambia ni vuelve a sonar',
    (select q.post_id = x.porton and q.severity = 'red' and q.title like 'El puesto sigue sin guarda%' from public.alerts q where q.id = cb)
    and (select q.post_id = x.garita and q.severity = 'red' and q.title = 'Puesto sin guarda' from public.alerts q where q.id = ca)
    and pg_temp.sonidos(cb) = n and pg_temp.sonidos(ca) = 1);
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'G1b C recibe la Garita: la roja del Portón sigue abierta y activa',
    (select private.relief_case_open(q) and q.severity = 'red' from public.alerts q where q.id = cb) and pg_temp.motor(cb) = 'nueva');
  r := pg_temp.t(r, 'G1c y la de la Garita dejó de sonar', (select q.resolved_at is not null from public.alerts q where q.id = ca));

  -- ===== G2: igual, pero B llega y recibe el Portón =====
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  perform pg_temp.recibe(x.b, x.porton);
  r := pg_temp.t(r, 'G2a B recibe el Portón: la Garita sigue sola y su roja sigue abierta',
    exists (select 1 from public.alerts q where q.site_id = x.s and q.post_id = x.garita and q.severity = 'red'
              and q.title = 'Puesto sin guarda' and private.relief_case_open(q)));
  r := pg_temp.t(r, 'G2b y el aviso de B queda resuelto, con su llegada tarde por decidir',
    (select pg_temp.motor(q.id) = 'por_decidir' from public.alerts q where q.site_id = x.s and q.guard_id = x.b));

  -- ===== G2 con un solo puesto: B inicia turno pero no recibe =====
  x := pg_temp.sitio(co, sup, 40, false);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  perform private.late_start_close(x.b, x.s, now());
  perform private.late_start_close(x.b, x.s, now());
  r := pg_temp.t(r, 'G2c un solo puesto, un solo caso: B inicia turno sin recibir y la roja sigue, con la nota una sola vez',
    (select private.relief_case_open(q) and q.title = 'Puesto sin guarda' from public.alerts q where q.id = cb)
    and (select count(*) from public.alert_messages m where m.alert_id = cb and m.body like 'El guarda inició turno%') = 1);
  perform pg_temp.recibe(x.b, x.garita);
  r := pg_temp.t(r, 'G2d B recibe el puesto: termina, y quedan por decidir su tardanza y la falta de A, cada una en su caso',
    pg_temp.motor(cb) = 'por_decidir'
    and (select pg_temp.motor(q.id) = 'por_decidir' from public.alerts q where q.site_id = x.s and q.guard_id = x.a));

  -- ===== G3: la falta de quien se fue la decide una persona =====
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s;
  perform pg_temp.recibe(x.c, x.garita);
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  select * into al from public.alerts where id = ca;
  r := pg_temp.t(r, 'G3a llega el relevo: deja de sonar pero no se perdona sola; queda por decidir, a nombre de A y con número',
    pg_temp.motor(ca) = 'por_decidir' and al.case_state = 'open' and al.guard_id = x.a and al.case_no is not null and al.case_outcome is null);
  r := pg_temp.t(r, 'G3b al administrador le suma en su número',
    (select c.por_decidir = 1 from private.alert_counts(co, 'admin', adm, x.s) c));
  perform pg_temp.recibe(x.d, x.garita);
  r := pg_temp.t(r, 'G3c llega otro más: sigue por decidir', pg_temp.motor(ca) = 'por_decidir');
  perform pg_temp.como(adm);
  perform public.case_close(ca, 'fault', 'off_site', 'Se fue sin avisar');
  reset role;
  r := pg_temp.t(r, 'G3d el administrador la registra como falta', (select q.case_outcome = 'fault' and q.closed_by = adm from public.alerts q where q.id = ca));

  -- Quedaba otro guarda en el puesto y después llega un tercero
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.garita;
  perform pg_temp.recibe(x.c, x.garita);
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  perform pg_temp.recibe(x.d, x.garita);
  r := pg_temp.t(r, 'G3e quedaba otro guarda y llega un tercero: la falta de A sigue por decidir',
    pg_temp.motor(ca) = 'por_decidir' and not (j ->> 'empty')::boolean and j ->> 'alert' = 'open');

  -- Nadie atendió y ya había subido al administrador
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s;
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true, escalated_name = 'Sistema', step = 3, step_since = now() where id = ca;
  perform pg_temp.recibe(x.c, x.garita);
  r := pg_temp.t(r, 'G3f ya había subido al administrador: sigue en su bandeja como cubierta, sin sonar',
    pg_temp.motor(ca) = 'por_decidir' and (select q.review_pending and private.alert_color(q) = 'yellow' and q.cover_name = 'Guarda C' from public.alerts q where q.id = ca));
  j := pg_temp.cierra(adm, x.s, x.c);
  select * into al from public.alerts where site_id = x.s and guard_id = x.c and title = 'Puesto sin guarda';
  r := pg_temp.t(r, 'G3g C también se va: nace otra roja que suena; no se esconde en el caso ya cubierto',
    al.id <> ca and al.severity = 'red' and pg_temp.motor(al.id) = 'nueva' and pg_temp.sonidos(al.id) = 1 and j ->> 'alert' = 'red');

  -- ===== G4: el supervisor cubre el turno de B: el caso pasa a nombre de B y la falta de A no se pierde =====
  x := pg_temp.sitio(co, sup, 5, false);
  j := pg_temp.cierra(adm, x.s, x.a);
  update public.shifts set ends_at = ends_at - interval '15 minutes' where site_id = x.s and guard_id = x.a;
  update public.shifts set starts_at = starts_at - interval '15 minutes' where site_id = x.s and guard_id = x.b;
  perform private.start_tick();
  select id into ca from public.alerts where site_id = x.s;
  r := pg_temp.t(r, 'G4a A se fue y luego B no llega al mismo puesto: un solo caso', (select count(*) from public.alerts q where q.site_id = x.s) = 1);
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  perform public.shift_cover_arrive(uid, 14.6, -90.5);
  reset role;
  r := pg_temp.t(r, 'G4b el supervisor llega: la ausencia de B y la falta de A quedan por decidir, cada una en su caso',
    (select q.guard_id = x.b and q.review_pending from public.alerts q where q.id = ca)
    and (select count(*) from public.alerts q where q.site_id = x.s and q.guard_id = x.a and pg_temp.motor(q.id) = 'por_decidir') = 1);

  -- ===== G5: A vuelve y recibe otra vez =====
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s;
  perform pg_temp.recibe(x.a, x.garita);
  r := pg_temp.t(r, 'G5 A vuelve y recibe: el puesto ya no está solo (deja de sonar) y su falta sigue por decidir', pg_temp.motor(ca) = 'por_decidir');

  -- ===== G7: su entrega, hecha sin señal, llega después del cierre =====
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s;
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id) values (co, x.s, x.garita, 'delivery', x.a);
  r := pg_temp.t(r, 'G7 la entrega tardía de A no apaga la roja (sigue sin nadie) ni perdona su falta; queda anotada',
    pg_temp.motor(ca) = 'nueva' and (select q.severity = 'red' from public.alerts q where q.id = ca)
    and exists (select 1 from public.alert_messages m where m.alert_id = ca and m.body like '%registró la entrega%'));

  -- ===== H1: ya había subido, el administrador tocó "Entendido", y llega el relevo =====
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s;
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true, escalated_name = 'Sistema', step = 3, step_since = now() - interval '1 minute' where id = ca;
  perform pg_temp.como(adm);
  perform public.alert_respond(ca, 'ack');
  reset role;
  r := pg_temp.t(r, 'H1a "Entendido" no la toma: calla solo su teléfono, y menos de una hora',
    (select q.attend_state is null and private.alert_hold(q) is null and private.alert_hold(q, adm) between now() + interval '50 minutes' and now() + interval '1 hour'
       from public.alerts q where q.id = ca));
  perform pg_temp.recibe(x.c, x.garita);
  update public.alert_messages set created_at = created_at - interval '2 hours' where alert_id = ca;
  update public.alerts set step_since = step_since - interval '2 hours' where id = ca;
  update private.alarm_rings set last_ring_at = last_ring_at - interval '2 hours' where subject_id = ca;
  n := pg_temp.sonidos(ca);
  perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'H1b pasa la hora con el puesto ocupado: sigue cubierta y no le vuelve a sonar a nadie',
    pg_temp.motor(ca) = 'por_decidir' and (select private.alert_color(q) = 'yellow' from public.alerts q where q.id = ca) and pg_temp.sonidos(ca) = n);
  -- y sin relevo le vuelve a sonar
  x := pg_temp.sitio(co, sup, 60, false);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into cb from public.alerts where site_id = x.s;
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true, escalated_name = 'Sistema', step = 3, step_since = now() where id = cb;
  perform pg_temp.como(adm);
  perform public.alert_respond(cb, 'ack');
  reset role;
  update public.alert_messages set created_at = created_at - interval '2 hours' where alert_id = cb;
  update public.alerts set step_since = step_since - interval '2 hours' where id = cb;
  update private.alarm_rings set last_ring_at = last_ring_at - interval '2 hours' where subject_id = cb;
  n := pg_temp.sonidos(cb);
  perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'H1c si nadie recibe el puesto, le vuelve a sonar', pg_temp.motor(cb) = 'nueva' and pg_temp.sonidos(cb) = n + 1);

  -- ===== H2: la Garita ya está cubierta y el supervisor va al Portón, pero no llega =====
  x := pg_temp.sitio(co, sup, 40, true);
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  select id into ca from public.alerts where site_id = x.s and guard_id = x.a;
  select id into cb from public.alerts where site_id = x.s and guard_id = x.b;
  update public.alerts set case_state = 'escalated', escalated_at = now(), escalated_auto = true, escalated_name = 'Sistema', step = 3, step_since = now() where id = ca;
  perform pg_temp.recibe(x.c, x.garita);
  select id into uid from public.shifts where site_id = x.s and guard_id = x.b;
  perform pg_temp.como(sup);
  perform public.shift_cover(uid, null, null, 'Voy yo', now() + interval '10 minutes');
  reset role;
  r := pg_temp.t(r, 'H2a va al Portón: el Portón queda en camino y la Garita sigue cubierta',
    pg_temp.motor(cb) = 'tomada' and pg_temp.motor(ca) = 'por_decidir');
  update public.shift_cover_eta set eta = now() - interval '1 minute' where event_id = (select q.cover_event from public.alerts q where q.id = cb);
  perform private.alert_ladder_tick();
  r := pg_temp.t(r, 'H2b no llega: vuelve a rojo el Portón, la Garita no',
    pg_temp.motor(cb) = 'tomada_vencida' and pg_temp.motor(ca) = 'por_decidir' and (select private.alert_color(q) = 'yellow' from public.alerts q where q.id = ca));

  -- ===== G6: un turno sin puesto en un sitio con dos: no se adivina =====
  x := pg_temp.sitio(co, sup, 40, true);
  -- Un turno viejo, de antes de que la base exigiera el puesto.
  set local session_replication_role = replica;
  update public.shifts set post_id = null where site_id = x.s and guard_id = x.b;
  set local session_replication_role = origin;
  perform private.start_tick();
  j := pg_temp.cierra(adm, x.s, x.a);
  perform pg_temp.recibe(x.c, x.garita);
  select * into al from public.alerts where site_id = x.s and guard_id = x.b;
  r := pg_temp.t(r, 'G6a no se sabe a qué puesto iba B: un solo caso de B, aparte, y no lo apaga quien recibe la Garita',
    al.post_id is null and al.severity = 'red' and private.relief_case_open(al)
    and (select count(*) from public.alerts q where q.site_id = x.s and q.guard_id = x.b) = 1);
  x := pg_temp.sitio(co, sup, 40, true);
  update public.guard_sites set post_id = x.porton where site_id = x.s and guard_id = x.b;
  update public.shifts set post_id = null where site_id = x.s and guard_id = x.b; -- se guarda sin decir puesto: la base pone el fijo
  perform private.start_tick();
  r := pg_temp.t(r, 'G6b el turno se guardó sin decir puesto: si el guarda tiene uno fijo en el sitio, ese es', (select q.post_id = x.porton from public.alerts q where q.site_id = x.s));

  -- ===== G8: la entrega de quien ya no tenía el puesto no libra a quien lo tiene ahora (docs/disenos/la-estancia-guarda-la-hora-del-toque.md, C20 y C21) =====
  for tk in select * from (values ('lo cierra la administración', true, false, 'delivery', 30, 'Guarda A, Guarda B'), ('lo relevan', false, false, 'delivery', 30, 'Guarda A, Guarda B'),
      ('entregó antes del relevo y entra después', false, false, 'delivery', 45, 'Guarda A, Guarda B'),
      ('hay un inventario en medio', false, false, 'inventory', 30, 'Guarda A, Guarda B'), ('quien lo tiene sí entrega', false, true, 'delivery', 30, 'Guarda A')) q(caso, cerrado, entrega, papel, hace, quien) loop
    x := pg_temp.sitio(co, sup, 60, false);
    insert into public.site_implements (company_id, site_id, post_id, type_id, label) select co, x.s, x.garita, id, 'Uno' from public.implement_types where tracking <> 'count' and not needs_weapon_license order by sort_order, name limit 1;
    if tk.cerrado then j := pg_temp.cierra(adm, x.s, x.a); end if;
    perform pg_temp.acta(x.b, x.garita, 'reception', 40);
    perform pg_temp.acta(case tk.papel when 'inventory' then sup else x.a end, x.garita, tk.papel, tk.hace, case when tk.hace = 45 then 'damaged' else 'ok' end);
    if tk.hace = 45 then
      r := pg_temp.t(r, 'G8 su entrega vieja dice "dañado" y entra después: queda escrita y no pisa lo que ya revisó el relevo',
        (select status = 'ok' from public.site_implements where post_id = x.garita)
        and exists (select 1 from public.post_handovers h join public.post_handover_items i on i.handover_id = h.id where h.actor_id = x.a and h.kind = 'delivery' and i.status = 'damaged'));
    end if;
    if tk.entrega then perform pg_temp.acta(x.b, x.garita, 'delivery', 11); end if;
    perform pg_temp.acta(x.c, x.garita, 'reception', 10);
    r := pg_temp.t(r, 'G8 ' || tk.caso || ': C recibe y "Relevo sin entrega" es por quien lo tenía [' || pg_temp.sin_entrega(x.garita) || ']', pg_temp.sin_entrega(x.garita) = tk.quien);
  end loop;

  raise exception E'\nINFORME:%', r;
end $$;
