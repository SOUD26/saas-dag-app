-- Prueba (contrato de turnos R15): el administrador cierra el turno abandonado cuando YA había un caso del puesto
-- (el relevo no inició, "No entregó el puesto", una persona ya lo cerró). El puesto queda solo: siempre hay un caso rojo
-- abierto que dice la verdad, suena una vez más y se cierra al llegar el relevo. Se deshace sola (INFORME). Todo "ok".
\ir dos_conexiones/comun/mover_los_hechos.sql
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
-- Un sitio con: A en el puesto (su turno terminó hace p_min minutos) y B que debía entrar entonces y no inició.
create function pg_temp.sitio(co uuid, sup uuid, p_min int, out s uuid, out p uuid, out a uuid, out b uuid, out c uuid) language plpgsql as $f$
declare u uuid;
begin
  s := gen_random_uuid(); p := gen_random_uuid(); a := gen_random_uuid(); b := gen_random_uuid(); c := gen_random_uuid();
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || left(s::text, 4), 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p, co, s, 'Portón');
  foreach u in array array[a, b, c] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username)
    values (u, co, 'guard', case u when a then 'Guarda A' when b then 'Guarda B' else 'Guarda C' end, 'g' || left(replace(u::text, '-', ''), 12));
    insert into public.guard_sites (guard_id, site_id, company_id) values (u, s, co);
  end loop;
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (co, s, p, a, now() - make_interval(mins => p_min) - interval '8 hours', now() - make_interval(mins => p_min)),
    (co, s, p, b, now() - make_interval(mins => p_min), now() - make_interval(mins => p_min) + interval '8 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at, happened_at)
  values (co, s, p, 'reception', a, now() - make_interval(mins => p_min) - interval '8 hours', now() - make_interval(mins => p_min) - interval '8 hours');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, lat, lng, inside_site, distance_m) values (a, co, s, now(), now(), 14.6, -90.5, true, 0) on conflict (guard_id) do update set site_id = excluded.site_id, last_beat_at = now(), happened_at = now(), inside_site = true, outside_since = null;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid();
  uid uuid; x record; al public.alerts%rowtype; al2 public.alerts%rowtype; j jsonb; n int; r text := ''; ra uuid;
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

  -- ===== N: B no inició hace 40 min (ya roja) y A se fue =====
  x := pg_temp.sitio(co, sup, 40);
  perform private.start_tick();
  select * into al from public.alerts where site_id = x.s and source = 'late_start';
  r := pg_temp.t(r, 'N0 antes: una roja "El relevo no llegó", con A todavía ahí, a nombre de quien no inició',
    al.severity = 'red' and al.title = 'El relevo no llegó (30 min): Guarda A sigue en el puesto' and al.guard_id = x.b);
  n := pg_temp.sonidos(al.id);
  j := pg_temp.cierra(adm, x.s, x.a);
  select * into al2 from public.alerts where id = al.id;
  r := pg_temp.t(r, 'N1 ese caso pasa a "Puesto sin guarda" y nombra a quien se fue, con el motivo',
    al2.title = 'Puesto sin guarda' and al2.severity = 'red' and al2.detail like '%Guarda A%Cerrado por admin: Se fue sin entregar%');
  r := pg_temp.t(r, 'N2 vuelve a sonar exactamente una vez', pg_temp.sonidos(al.id) = n + 1);
  r := pg_temp.t(r, 'N3 la web recibe lo que pasó: solo y con roja abierta', (j ->> 'empty')::boolean and j ->> 'alert' = 'red');
  r := pg_temp.t(r, 'N4 lo que decía antes queda en su historial',
    exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like 'Antes decía: %Guarda B%'));
  r := pg_temp.t(r, 'N5 un solo caso rojo del puesto; la falta de A queda por decidir en el suyo, no a nombre de B',
    (select count(*) from public.alerts q where q.site_id = x.s and q.severity = 'red' and q.case_state <> 'closed') = 1
    and (select count(*) from public.alerts q where q.site_id = x.s and q.guard_id = x.a and q.title = 'No entregó el puesto'
           and private.alert_status(q) = 'por_decidir') = 1);
  perform pg_temp.recibe(x.c, x.p);
  select * into al2 from public.alerts where id = al.id;
  r := pg_temp.t(r, 'N6 lo recibe un tercero: el caso deja de estar activo', al2.resolved_at is not null);
  r := pg_temp.t(r, 'N7 y la falta de quien no llegó no se perdona sola: sigue por revisar', al2.review_pending and al2.case_state <> 'closed');
  perform private.start_tick(); perform private.relief_tick(); perform private.shift_end_tick();
  r := pg_temp.t(r, 'N8 con el puesto cubierto los relojes no abren otra roja',
    not exists (select 1 from public.alerts q where q.site_id = x.s and q.severity = 'red' and private.relief_case_open(q)));

  -- ===== O: lo mismo a los 20 min (todavía naranja) =====
  x := pg_temp.sitio(co, sup, 20);
  perform private.start_tick();
  select * into al from public.alerts where site_id = x.s and source = 'late_start';
  n := pg_temp.sonidos(al.id);
  j := pg_temp.cierra(adm, x.s, x.a);
  select * into al2 from public.alerts where id = al.id;
  r := pg_temp.t(r, 'O1 de naranja sube a roja "Puesto sin guarda" con el texto de ahora y suena UNA vez',
    al.severity = 'orange' and al2.severity = 'red' and al2.title = 'Puesto sin guarda' and al2.detail like '%Nadie tiene el puesto%'
    and pg_temp.sonidos(al.id) = n + 1 and j ->> 'alert' = 'red');
  perform pg_temp.recibe(x.c, x.p);
  update public.shifts set ends_at = ends_at - interval '15 minutes' where site_id = x.s and guard_id = x.a;
  update public.shifts set starts_at = starts_at - interval '15 minutes' where site_id = x.s and guard_id = x.b;
  perform private.start_tick();
  r := pg_temp.t(r, 'O2 lo recibe un tercero: se resuelve, y a los 30 min no nace "El puesto sigue sin guarda"',
    (select q.resolved_at is not null from public.alerts q where q.id = al.id)
    and not exists (select 1 from public.alerts q where q.site_id = x.s and q.severity = 'red' and private.relief_case_open(q)));

  -- ===== Y: ya había una amarilla "No entregó el puesto" (fin de turno estricto) =====
  x := pg_temp.sitio(co, sup, 20);
  insert into public.company_shift_rules (company_id, strict_end) values (co, true)
  on conflict (company_id) do update set strict_end = true;
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  insert into public.guard_presence (guard_id, site_id, company_id, happened_at, last_beat_at, inside_site) values (x.a, x.s, co, now(), now(), true)
  on conflict do nothing;
  perform private.shift_end_tick();
  select * into al from public.alerts where site_id = x.s and title = 'No entregó el puesto';
  n := pg_temp.sonidos(al.id);
  j := pg_temp.cierra(adm, x.s, x.a);
  select * into al2 from public.alerts where id = al.id;
  r := pg_temp.t(r, 'Y1 sube a roja, ya no dice "sigue sin entregar" y suena UNA vez',
    al.detail like '%Sigue sin entregar%' and al2.severity = 'red' and al2.title = 'Puesto sin guarda'
    and al2.detail not like '%Sigue sin entregar%' and al2.detail like '%Cerrado por admin%' and pg_temp.sonidos(al.id) = n + 1);
  r := pg_temp.t(r, 'Y2 y sigue siendo un solo caso', (select count(*) from public.alerts q where q.site_id = x.s) = 1);

  -- ===== P: una persona ya había cerrado la roja y después el administrador cierra el turno =====
  x := pg_temp.sitio(co, sup, 60);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  select id into ra from public.post_handovers where actor_id = x.a;
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, x.s, x.p, x.a, 'relief', md5(ra::text || '|left')::uuid, 'red', 'Puesto sin guarda', 'Portón: ya no reporta.', 'puesto_sin_guarda') returning id into uid;
  update public.alerts set reviewed_at = now(), reviewed_by = adm, review_outcome = 'justified', review_note = 'Lo revisé' where id = uid;
  j := pg_temp.cierra(adm, x.s, x.a);
  select * into al from public.alerts where site_id = x.s and id <> uid;
  r := pg_temp.t(r, 'P1 el puesto queda solo: nace otra roja y suena; la cerrada no se reabre',
    j ->> 'alert' = 'red' and al.severity = 'red' and al.title = 'Puesto sin guarda' and private.relief_case_open(al)
    and pg_temp.sonidos(al.id) = 1 and (select q.case_state from public.alerts q where q.id = uid) = 'closed');
  perform pg_temp.recibe(x.c, x.p);
  r := pg_temp.t(r, 'P2 y esa también deja de sonar al llegar el relevo; queda por decidir la falta',
    (select private.alert_status(q) from public.alerts q where q.id = al.id) = 'por_decidir');

  -- ===== Q: igual, pero queda otro guarda: el caso ya decidido no vuelve =====
  x := pg_temp.sitio(co, sup, 60);
  update public.shifts set cancelled = true where site_id = x.s and guard_id = x.b;
  update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = x.p;
  perform pg_temp.recibe(x.c, x.p);
  select id into ra from public.post_handovers where actor_id = x.a;
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (co, x.s, x.p, x.a, 'relief', md5(ra::text || '|noentrego')::uuid, 'yellow', 'No entregó el puesto', 'Portón.', 'puesto_no_entregado') returning id into uid;
  update public.alerts set reviewed_at = now(), reviewed_by = adm, review_outcome = 'justified', review_note = 'Lo revisé' where id = uid;
  j := pg_temp.cierra(adm, x.s, x.a);
  r := pg_temp.t(r, 'Q1 la web sabe que ese caso ya estaba cerrado y no se inventa otro',
    not (j ->> 'empty')::boolean and j ->> 'alert' = 'closed' and (select count(*) from public.alerts q where q.site_id = x.s) = 1);

  -- ===== H: abre la app al día siguiente =====
  update public.post_holder_ends set ended_at = now() - interval '20 hours' where guard_id = x.a;
  update public.post_handovers set created_at = now() - interval '28 hours' where actor_id = x.a;
  perform pg_temp.como(x.a);
  r := pg_temp.t(r, 'H1 20 h después su teléfono todavía sabe que lo cerró la administración', public.guard_duty_ended() ->> 'post_id' = x.p::text);
  reset role;

  -- ===== J: otro guarda recibió el puesto lleno (reemplazo), o el sistema lo liberó: también sabe por qué =====
  x := pg_temp.sitio(co, sup, 5);
  perform pg_temp.recibe(x.c, x.p);
  perform pg_temp.como(x.a);
  j := public.guard_duty_ended();
  r := pg_temp.t(r, 'J1 al reemplazado se le dice quién lo recibió, no que lo cerró la administración',
    j ->> 'reason' = 'displaced' and j ->> 'by' = 'Guarda C' and j ->> 'post_id' = x.p::text);
  perform pg_temp.como(x.c);
  r := pg_temp.t(r, 'J2 quien tiene el puesto no recibe ningún aviso', public.guard_duty_ended() is null);
  reset role;
  update public.post_holder_ends set reason = 'abandoned', by_guard_id = null where guard_id = x.a;
  perform pg_temp.como(x.a);
  r := pg_temp.t(r, 'J3 si el sistema liberó el puesto, también', public.guard_duty_ended() ->> 'reason' = 'abandoned');
  reset role;

  raise exception E'\nINFORME:%', r;
end $$;
