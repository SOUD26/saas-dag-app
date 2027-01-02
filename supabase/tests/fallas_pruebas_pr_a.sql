-- Prueba PR A de las fallas de las pruebas reales (2026-12-15):
-- candado también al recibir puesto, respuesta a caso cerrado guardada, caso cerrado sin "mensaje nuevo",
-- pánico rojo hasta la llegada y casos abiertos por sitio. Se deshace sola (termina con el INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
\ir dos_conexiones/comun/turnos.sql
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

create function pg_temp.t(r text, label text, ok boolean) returns text language sql as $f$
  select r || E'\n' || label || ': ' || case when ok then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g1 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  k_bad uuid := gen_random_uuid(); k_ok uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); al uuid; al2 uuid; msg uuid := gen_random_uuid();
  r text := ''; uid uuid; err text; res jsonb; sev text; n int; rec record;
begin
  insert into public.companies (id, name, phones_required) values (co, 'Empresa PR A', true);
  foreach uid in array array[sup, g1] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup PR A', sup || '@prueba.invalid', null),
    (g1, co, 'guard', 'Guarda PR A', null, 'pra1');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio PR A', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p1, co, s, 'Entrada'), (p2, co, s, 'Parqueo');
  insert into public.company_phones (company_id, phone_key, label, status) values
    (co, k_bad, 'Pendiente', 'pending'), (co, k_ok, 'Aprobado', 'approved');

  -- ── 1) Candado al recibir el puesto ──
  perform pg_temp.con_turno(g1, p1);
  perform pg_temp.as_user(g1);
  begin
    perform public.record_handover(gen_random_uuid(), p1, 'reception', '[]'::jsonb, null, null, null, false, null, null,
                                   now(), k_bad);
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C1 teléfono no aprobado no puede recibir el puesto (sitio exige registrados)', err like '22023%teléfono no registrado%');
  r := pg_temp.t(r, 'C2 y no quedó recepción', not exists (select 1 from public.post_handovers where actor_id = g1));

  perform pg_temp.as_user(g1);
  begin
    perform public.record_handover(gen_random_uuid(), p1, 'reception', '[]'::jsonb, null, null, null, false, null, null,
                                   now() - interval '20 minutes', k_bad);
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C3 lo que llega atrasado (sin señal) no se rechaza, igual que el inicio', err = 'sin error');

  perform pg_temp.as_user(g1);
  perform public.record_handover(gen_random_uuid(), p1, 'delivery', '[]'::jsonb, null, null, null, false, null, null, now(), k_bad);
  reset role;
  r := pg_temp.t(r, 'C4 entregar el puesto nunca se bloquea',
                 exists (select 1 from public.post_handovers where actor_id = g1 and kind = 'delivery'));

  perform pg_temp.turno_en(g1, p2);
  perform pg_temp.as_user(g1);
  begin
    perform public.record_handover(gen_random_uuid(), p2, 'reception', '[]'::jsonb, null, null, null, false, null, null, now(), k_ok);
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C5 teléfono aprobado sí recibe el puesto', err = 'sin error');

  -- Llamada sin clave (cambiar de puesto estando de turno / app vieja): igual que antes.
  perform pg_temp.turno_en(g1, p1);
  perform pg_temp.as_user(g1);
  begin
    perform public.record_handover(gen_random_uuid(), p1, 'reception', '[]'::jsonb, null, null, null, false, null, null, now());
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C6 sin clave (rotación) se acepta como antes', err = 'sin error');

  -- Sitio sin exigencia: cualquier teléfono recibe.
  update public.companies set phones_required = false where id = co;
  perform pg_temp.turno_en(g1, p2);
  perform pg_temp.as_user(g1);
  begin
    perform public.record_handover(gen_random_uuid(), p2, 'reception', '[]'::jsonb, null, null, null, false, null, null, now(), k_bad);
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'C7 sin candado encendido cualquier teléfono recibe', err = 'sin error');

  -- ── 2) Respuesta a un caso ya cerrado ──
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, kind)
  values (co, s, g1, 'other', 'orange', 'Caso de prueba PR A', 'otro') returning id into al;
  update public.alerts set case_state = 'closed', case_outcome = 'justified', closed_at = now() where id = al;
  perform pg_temp.as_user(g1);
  begin
    res := public.alert_reply(al, 'Todo en orden', msg);
    err := 'sin error';
  exception when others then err := sqlstate || ' ' || sqlerrm;
  end;
  reset role;
  r := pg_temp.t(r, 'R1 responder a un caso cerrado ya no da error', err = 'sin error');
  r := pg_temp.t(r, 'R2 y avisa al teléfono que el caso estaba cerrado', coalesce((res ->> 'closed')::boolean, false));
  r := pg_temp.t(r, 'R3 la respuesta quedó en el expediente marcada "después del cierre"',
                 exists (select 1 from public.alert_messages where id = msg and body = 'Después del cierre: Todo en orden'));
  r := pg_temp.t(r, 'R4 el caso sigue cerrado', (select case_state from public.alerts where id = al) = 'closed');
  perform pg_temp.as_user(g1);
  res := public.alert_reply(al, 'Todo en orden', msg);
  reset role;
  r := pg_temp.t(r, 'R5 repetir el envío (misma id) no duplica',
                 (select count(*) from public.alert_messages where alert_id = al and author_role = 'guard') = 1);

  -- ── 3) Caso cerrado sin "mensaje nuevo" ──
  perform pg_temp.as_user(sup);
  select count(*) into n from public.alert_unread() u where u.alert_id = al;
  reset role;
  r := pg_temp.t(r, 'U1 un caso cerrado no cuenta como mensaje nuevo', n = 0);
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, kind)
  values (co, s, g1, 'other', 'orange', 'Caso abierto PR A', 'otro') returning id into al2;
  perform pg_temp.as_user(g1);
  perform public.alert_reply(al2, 'Aquí estoy', gen_random_uuid());
  reset role;
  perform pg_temp.as_user(sup);
  select count(*) into n from public.alert_unread() u where u.alert_id = al2;
  reset role;
  r := pg_temp.t(r, 'U2 un caso abierto sí cuenta su mensaje nuevo', n = 1);

  -- ── 4) Pánico rojo hasta que llega la ayuda ──
  perform pg_temp.as_user(g1);
  perform public.trigger_panic(e1, s, p1, 14.6, -90.5, now());
  reset role;
  perform pg_temp.as_user(sup);
  perform public.attend_panic(e1);
  reset role;
  select severity into sev from public.alerts where source = 'panic' and source_id = e1;
  r := pg_temp.t(r, 'P1 "Voy en camino" deja el pánico en ROJO (no baja a amarillo)', sev = 'red');
  r := pg_temp.t(r, 'P2 y queda "en camino"', (select attend_state from public.alerts where source = 'panic' and source_id = e1) = 'en_camino');
  perform pg_temp.as_user(sup);
  res := public.panic_arrive(e1, 14.6, -90.5);
  reset role;
  select severity into sev from public.alerts where source = 'panic' and source_id = e1;
  r := pg_temp.t(r, 'P3 con "Llegué al sitio" pasa a naranja (revisar hoy)', (res ->> 'ok')::boolean and sev = 'orange');

  -- ── 5) Casos abiertos por sitio ──
  update public.alerts set case_state = 'escalated', escalated_at = now() where id = al2;
  perform pg_temp.as_user(sup);
  select * into rec from public.sites_attention() x where x.site_id = s;
  reset role;
  r := pg_temp.t(r, 'S1 la tarjeta del sitio sabe que hay casos abiertos', coalesce(rec.open_cases, 0) >= 2);
  r := pg_temp.t(r, 'S2 y cuántos tiene el administrador', coalesce(rec.held, 0) = 1);
  r := pg_temp.t(r, 'S3 el caso cerrado no cuenta como abierto',
                 coalesce(rec.open_cases, 0) = (select count(*) from public.alerts where site_id = s and case_state in ('open', 'escalated') and reviewed_at is null));

  raise exception E'\nINFORME:%', r;
end $$;
