-- Prueba: qué urge y qué puesto es se contestan en un solo lugar (public.alert_card) e igual para administrador, supervisor y
-- monitoreo. Casos exactos de la falla del 2026-12-22: puesto ya cubierto que seguía en "Urgente", y dos "Puesto sin guarda"
-- iguales con dos puestos solos. Se deshace sola (INFORME).
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.ve(u uuid, al uuid) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select a.alert_card into j from public.alerts a where a.id = al;
  execute 'reset role';
  return j;
end $f$;
create function pg_temp.al(co uuid, s uuid, p uuid, g uuid, sev text, tit text, src text default 'relief') returns uuid language plpgsql as $f$
declare i uuid := gen_random_uuid();
begin
  insert into public.alerts (id, company_id, site_id, post_id, guard_id, source, source_id, severity, title)
  values (i, co, s, p, g, src, gen_random_uuid(), sev, tit);
  return i;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); s uuid := gen_random_uuid(); p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid(); p5 uuid := gen_random_uuid();
  u uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; fila public.alerts%rowtype; sv text; v text; subidas uuid[] := '{}'; j jsonb; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Urge'), (co2, 'Empresa Ajena');
  insert into public.company_alert_engine (company_id, new_engine) values (co, true), (co2, true)
    on conflict (company_id) do update set new_engine = true;
  foreach u in array array[adm, sup, mon, ajeno, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email) values
    (adm, co, 'company_admin', 'Admin', adm || '@prueba.invalid'), (sup, co, 'supervisor', 'Sup', sup || '@prueba.invalid'),
    (mon, co, 'monitoreo', 'Mon', mon || '@prueba.invalid'), (ajeno, co2, 'company_admin', 'Ajeno', ajeno || '@prueba.invalid');
  insert into public.profiles (id, company_id, role, full_name, username) values (g, co, 'guard', 'Guarda', 'g' || left(replace(g::text, '-', ''), 12));
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio Urge', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p1, co, s, 'Garita'), (p2, co, s, 'Portón'),
    (p3, co, s, 'Caseta'), (p4, co, s, 'Bodega'), (p5, co, s, 'Rampa');  -- un puesto por caso: dos avisos del mismo puesto se juntan en uno
  -- El supervisor tiene dónde oír: si no, toda roja sube al administrador al nacer.
  insert into auth.sessions (id, user_id) values (sup, sup);
  insert into public.device_tokens (user_id, company_id, token, session_id) values (sup, co, 'ficha-' || sup, sup);

  -- ===== Dos puestos solos =====
  a1 := pg_temp.al(co, s, p1, null, 'red', 'Puesto sin guarda');
  a2 := pg_temp.al(co, s, p2, null, 'red', 'Puesto sin guarda');
  r := pg_temp.t(r, 'P1 dos puestos solos: cada fila dice su puesto, a los tres roles',
    (select bool_and(pg_temp.ve(x, a1) ->> 'post' = 'Garita' and pg_temp.ve(x, a2) ->> 'post' = 'Portón') from unnest(array[adm, sup, mon]) x));
  r := pg_temp.t(r, 'P2 sola y sin tomar: actuar ya, en rojo',
    pg_temp.ve(sup, a1) ->> 'group' = 'actuar_ya' and pg_temp.ve(sup, a1) ->> 'color' = 'rojo');
  a3 := pg_temp.al(co, s, p3, null, 'orange', 'Relevo sin entrega · Caseta');
  r := pg_temp.t(r, 'P3 el título ya dice el puesto: no se repite; naranja sin tomar va en hoy',
    pg_temp.ve(adm, a3) ->> 'post' is null and pg_temp.ve(adm, a3) ->> 'group' = 'hoy');
  a4 := pg_temp.al(co, s, p1, g, 'red', 'Pánico', 'other');
  r := pg_temp.t(r, 'P4 una alerta que no es del puesto no lo agrega', pg_temp.ve(adm, a4) ->> 'post' is null);
  r := pg_temp.t(r, 'P5 otra empresa no ve la fila', pg_temp.ve(ajeno, a1) is null);
  select * into fila from public.alerts where id = a1;
  perform set_config('request.jwt.claims', json_build_object('sub', ajeno, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.alert_card(fila);
  execute 'reset role';
  r := pg_temp.t(r, 'P6 pedirla a mano con una fila ajena no entrega el puesto', j ->> 'post' is null);

  -- ===== El puesto ya tiene guarda y solo falta decidir =====
  a5 := pg_temp.al(co, s, p4, g, 'red', 'Puesto sin guarda');
  perform private.fault_to_decide(a5, 'Llegó el relevo.', 'Guarda Dos');
  r := pg_temp.t(r, 'D1 caso abierto y cubierto: por decidir y no rojo, para los tres, aunque nació roja',
    (select severity = 'red' from public.alerts where id = a5)
    and (select bool_and(pg_temp.ve(x, a5) ->> 'group' = 'por_decidir' and pg_temp.ve(x, a5) ->> 'color' <> 'rojo') from unnest(array[adm, sup, mon]) x));
  a6 := pg_temp.al(co, s, p5, g, 'red', 'Puesto sin guarda');
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = a6;
  r := pg_temp.t(r, 'D2 pasada al administrador y sin cubrir: actuar ya, en rojo',
    pg_temp.ve(adm, a6) ->> 'group' = 'actuar_ya' and pg_temp.ve(adm, a6) ->> 'color' = 'rojo');
  perform private.fault_to_decide(a6, 'Llegó el relevo.', 'Guarda Dos');
  r := pg_temp.t(r, 'D3 pasada al administrador y ya cubierta: por decidir y no rojo',
    pg_temp.ve(adm, a6) ->> 'group' = 'por_decidir' and pg_temp.ve(adm, a6) ->> 'color' <> 'rojo');
  r := pg_temp.t(r, 'D4 por decidir es lo mismo haya subido o no: mismo grupo, mismo color, y las dos suman al administrador',
    pg_temp.ve(adm, a5) - 'post' = pg_temp.ve(adm, a6) - 'post'
    and (select sum(por_decidir) = 2 from private.alert_counts(co, 'admin', adm)));
  r := pg_temp.t(r, 'D5 al supervisor y a monitoreo no les suma lo que falta decidir',
    (select coalesce(sum(por_decidir), 0) = 0 from private.alert_counts(co, 'supervisor', sup))
    and (select coalesce(sum(por_decidir), 0) = 0 from private.alert_counts(co, 'monitoreo', mon)));

  -- F12: la del guarda (fuera del puesto) no la cubre nadie: pasada al administrador, solo falta decidir su falta.
  a4 := pg_temp.al(co, s, p1, g, 'orange', 'Guarda fuera del puesto', 'presence');
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = a4;
  v := pg_temp.ve(adm, a4) ->> 'group';
  perform private.fault_to_decide(a4, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".', null);
  r := pg_temp.t(r, 'D6 la del guarda, pasada al administrador, era urgente (' || v || ') y al faltar solo la decisión queda por decidir, sin rojo, para los tres',
    v = 'actuar_ya'
    and (select bool_and(pg_temp.ve(x, a4) ->> 'group' = 'por_decidir' and pg_temp.ve(x, a4) ->> 'color' <> 'rojo'
                         and not (pg_temp.ve(x, a4) ->> 'rings')::boolean) from unnest(array[adm, sup, mon]) x));
  r := pg_temp.t(r, 'D7 [C272] una pasada al administrador que sigue urgente no se tapa: roja, naranja o vencida van en actuar ya; con alguien en camino, en curso',
    (select string_agg(private.alert_group(z), ',' order by v.n) from (values
        (1, '{"severity":"red"}'), (2, '{"severity":"orange"}'), (3, '{"severity":"red","attend_state":"tarde"}'),
        (4, '{"attend_state":"en_camino"}'), (5, '{"review_pending":false}')) v(n, j)
      cross join lateral jsonb_populate_record(null::public.alerts, '{"case_state":"escalated","severity":"yellow","review_pending":true,"source":"presence","title":"Guarda fuera del puesto"}'::jsonb || v.j::jsonb) z)
    = 'actuar_ya,actuar_ya,actuar_ya,en_curso,actuar_ya');

  -- ===== El resto del ciclo =====
  update public.alerts set cover_state = 'en_camino', cover_name = 'Sup' where id = a1;
  r := pg_temp.t(r, 'C1 alguien va en camino: en curso', pg_temp.ve(adm, a1) ->> 'group' = 'en_curso');
  update public.alerts set cover_state = 'tarde' where id = a1;
  r := pg_temp.t(r, 'C2 no llegó a la hora: vuelve a actuar ya, en rojo',
    pg_temp.ve(adm, a1) ->> 'group' = 'actuar_ya' and pg_temp.ve(adm, a1) ->> 'color' = 'rojo');
  -- 24 dic: "Entendido" solo queda anotado; no cambia el estado ni el color de la fila.
  update public.alerts set response_kind = 'ack', response_name = 'Sup', response_at = now() where id = a2;
  r := pg_temp.t(r, 'C3 "Entendido" no la baja: sigue en actuar ya, en rojo',
    pg_temp.ve(sup, a2) ->> 'group' = 'actuar_ya' and pg_temp.ve(sup, a2) ->> 'color' = 'rojo');
  a3 := pg_temp.al(co, s, p1, g, 'yellow', 'Aviso menor', 'other');
  r := pg_temp.t(r, 'C4 amarilla: cuando se pueda', pg_temp.ve(sup, a3) ->> 'group' = 'cuando_se_pueda');
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = a3;
  r := pg_temp.t(r, 'C4b si se la pasan al administrador, actuar ya', pg_temp.ve(adm, a3) ->> 'group' = 'actuar_ya');
  r := pg_temp.t(r, 'C4c y suma a su número, en rojo; en Sitios cuenta como pasada sin respuesta',
    (select sum(con_admin) = 1 from private.alert_counts(co, 'admin', adm))
    and (select escalated = 1 from public.sites_attention() q where q.site_id = s));
  update public.alerts set case_state = 'closed' where id = a5;
  r := pg_temp.t(r, 'C5 cerrada: sin grupo', pg_temp.ve(adm, a5) ->> 'group' is null);
  r := pg_temp.t(r, 'C6 las rojas del número del administrador son exactamente las rojas que se pintan y cuentan',
    (select coalesce(sum(numero_rojo), 0) from private.alert_counts(co, 'admin', adm))
    = (select count(*) from public.alerts q where q.company_id = co and private.alert_status_color(q) = 'rojo' and private.alert_group(q) = 'actuar_ya'));

  r := pg_temp.t(r, 'C7 el número del administrador es lo que ve en Urgente, Para hoy y Por decidir',
    (select sum(numero) from private.alert_counts(co, 'admin', adm))
    = (select count(*) from public.alerts q where q.company_id = co and private.alert_group(q) in ('actuar_ya', 'hoy', 'por_decidir')));
  update public.alerts set attend_state = 'en_camino', attend_orig_sev = 'red', severity = 'yellow', case_state = 'escalated',
         escalated_auto = true, escalated_at = now() where id = a2;
  r := pg_temp.t(r, 'C8 subió sola y después alguien va en camino: en curso, en amarillo, y no suma como pasada',
    pg_temp.ve(adm, a2) ->> 'group' = 'en_curso' and pg_temp.ve(adm, a2) ->> 'color' = 'amarillo'
    and (select sum(con_admin) = 1 from private.alert_counts(co, 'admin', adm)));
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (co, a2, s, g, 'Guarda', 'guard', 'text', 'Hola');
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := pg_temp.t(r, 'P7 el aviso de mensaje nuevo dice el puesto', (select title = 'Puesto sin guarda · Portón' from public.alert_unread() where alert_id = a2));
  execute 'reset role';
  -- ===== Ya subida: la pantalla del supervisor y monitoreo dice lo mismo que su alarma =====
  -- Se hace sonar el reloj de verdad y se compara, alerta por alerta y persona por persona, con lo que trae su tarjeta.
  update public.alerts set case_state = 'closed' where company_id = co and case_state <> 'closed' and id not in (a1, a2);
  foreach sv in array array['red', 'red_camino', 'red_tarde', 'red_vieja', 'red_decidir', 'orange', 'yellow'] loop
    u := pg_temp.al(co, s, null, null, split_part(sv, '_', 1), 'Caso ' || sv, 'other');
    update public.alerts set case_state = 'escalated', escalated_at = now(),
           created_at = now() - case when sv = 'red_vieja' then interval '25 hours' else interval '30 minutes' end,
           attend_state = case sv when 'red_camino' then 'en_camino' when 'red_tarde' then 'tarde' end,
           review_pending = sv = 'red_decidir', cover_state = case when sv = 'red_decidir' then 'cubierto' end
     where id = u;
    subidas := subidas || u;
  end loop;
  update private.alarm_rings set last_ring_at = now() - interval '10 minutes' where subject_id = any (subidas);
  delete from public.push_outbox where subject_id = any (subidas);
  perform private.alarm_repeat_tick();
  r := pg_temp.t(r, 'S1 el reloj hizo sonar solo la roja sin atender y la que venció',
    (select string_agg(distinct q.title, ',' order by q.title) = 'Caso red,Caso red_tarde'
       from public.push_outbox o join public.alerts q on q.id = o.subject_id where o.subject_id = any (subidas) and o.dedupe_key like 'alert_ring:%'));
  r := pg_temp.t(r, 'S2 supervisor y monitoreo: en rojo si y solo si les sonó',
    (select count(*) = 14 and bool_and((pg_temp.ve(x, y) ->> 'rings')::boolean
              = exists (select 1 from public.push_outbox o where o.subject_id = y and o.user_id = x and o.dedupe_key like 'alert_ring:%'))
       from unnest(array[sup, mon]) x, unnest(subidas) y));
  r := pg_temp.t(r, 'S3 lo que les suena trae color rojo',
    (select bool_and(pg_temp.ve(x, y) ->> 'color' = 'rojo') from unnest(array[sup, mon]) x, unnest(subidas) y
      where (pg_temp.ve(x, y) ->> 'rings')::boolean));
  r := pg_temp.t(r, 'S4 nada de lo que ya subió suma al número del supervisor ni de monitoreo',
    (select coalesce(sum(numero), 0) from private.alert_counts(co, 'supervisor', sup))
      = (select count(*) from public.alerts q where q.company_id = co and q.case_state = 'open' and private.alert_group(q) in ('actuar_ya', 'hoy'))
    and (select coalesce(sum(numero), 0) from private.alert_counts(co, 'monitoreo', mon))
      = (select count(*) from public.alerts q where q.company_id = co and q.case_state = 'open' and private.alert_group(q) in ('actuar_ya', 'hoy')));
  u := pg_temp.al(co, s, null, null, 'red', 'PÁNICO', 'panic');
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = u;
  r := pg_temp.t(r, 'S5 un pánico sin atender que subió nunca se pone gris', (pg_temp.ve(sup, u) ->> 'rings')::boolean);
  -- La tarjeta contesta las cerradas por un atajo (velocidad): no puede decir algo distinto que las dueñas.
  r := pg_temp.t(r, 'V1 abiertas y cerradas: la tarjeta dice el mismo grupo y color que las dueñas, y una cerrada no trae puesto',
    (select count(*) filter (where q.case_state = 'closed') > 0 and count(*) filter (where q.case_state <> 'closed') > 0
            and bool_and(public.alert_card(q) ->> 'group' is not distinct from private.alert_group(q)
                         and public.alert_card(q) ->> 'color' = private.alert_status_color(q)
                         and (q.case_state <> 'closed' or public.alert_card(q) ->> 'post' is null))
       from public.alerts q where q.company_id = co));
  update public.site_posts set name = 'Puesto' where id = p1;
  r := pg_temp.t(r, 'P8 un puesto cuyo nombre ya es parte del título también se dice', pg_temp.ve(sup, a1) ->> 'post' = 'Puesto');

  -- ===== Interruptor apagado: la regla de siempre, pero el puesto sí se dice =====
  update public.company_alert_engine set new_engine = false where company_id = co;
  j := pg_temp.ve(adm, a2);
  r := pg_temp.t(r, 'M1 motor apagado: sin grupo ni color; el puesto sí', j ->> 'group' is null and j ->> 'color' is null and j ->> 'post' = 'Portón');

  raise exception E'\nINFORME:%', r;
end $$;
