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
  u uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; fila public.alerts%rowtype; j jsonb; r text := '';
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

  -- ===== El resto del ciclo =====
  update public.alerts set cover_state = 'en_camino', cover_name = 'Sup' where id = a1;
  r := pg_temp.t(r, 'C1 alguien va en camino: en curso', pg_temp.ve(adm, a1) ->> 'group' = 'en_curso');
  update public.alerts set cover_state = 'tarde' where id = a1;
  r := pg_temp.t(r, 'C2 no llegó a la hora: vuelve a actuar ya, en rojo',
    pg_temp.ve(adm, a1) ->> 'group' = 'actuar_ya' and pg_temp.ve(adm, a1) ->> 'color' = 'rojo');
  update public.alerts set attend_state = 'tomada', attend_orig_sev = 'red', severity = 'yellow', response_kind = 'ack' where id = a2;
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
