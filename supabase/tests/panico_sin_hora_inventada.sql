-- En un pánico nadie promete una hora de llegada (falla 82; docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md, C9 a C13 y C29).
-- El plazo de 10 minutos para volver a sonar sigue, por dentro: lo que se dice es desde qué hora va esa persona.
-- Se corre sobre una copia de la réplica y se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
-- C9, C13 y C29 salen en FALLA con la base de antes; C10, C11 y C12 salen "ok" en las dos: es lo que no puede cambiar.
-- Beto pide auxilio; Ana es la supervisora, Carlos monitoreo, Julia la administración y Pedro un compañero del sitio.
\set ON_ERROR_STOP on
create function pg_temp.t(r text, n text, ok boolean, d text default '') returns text language sql as $f$
  select r || E'\n' || n || ': ' || case when coalesce(ok, false) then 'ok' else 'FALLA  [' || coalesce(d, 'nulo') || ']' end $f$;
create function pg_temp.sesion(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
-- Pasan los minutos para ese pánico: todas sus horas y las de sus avisos se corren hacia atrás, y dan la vuelta todos sus relojes.
create function pg_temp.pasa(e uuid, m int) returns void language plpgsql as $f$
declare d interval := make_interval(mins => m);
begin
  perform set_config('session_replication_role', 'replica', true);
  update public.panic_events set created_at = created_at - d, attended_at = attended_at - d, help_eta = help_eta - d,
    escalated_at = escalated_at - d, reopened_at = reopened_at - d where id = e;
  update public.alerts set created_at = created_at - d, attend_eta = attend_eta - d, attend_since = attend_since - d where source_id = e;
  update public.push_outbox set created_at = created_at - d;
  update private.alarm_rings set last_ring_at = last_ring_at - d;
  perform set_config('session_replication_role', 'origin', true);
  perform private.panic_help_tick(); perform private.panic_escalate_tick(); perform private.panic_admin_tick(); perform private.alert_ladder_tick();
end $f$;
-- A quién le sonó ese pánico en este momento, y cómo está su alerta.
create function pg_temp.suena(e uuid) returns text language sql as $f$
  select coalesce((select string_agg(distinct p.full_name, ' ' order by p.full_name) from public.push_outbox o join public.profiles p on p.id = o.user_id
     where o.kind = 'panic' and o.data ->> 'event_id' = e::text and o.created_at = now()), 'nadie') $f$;
create function pg_temp.estado(e uuid) returns text language sql as $f$
  select concat_ws(' ', a.severity, coalesce(a.attend_state, 'nueva'), a.case_state, private.alert_status(a), case when private.alert_unattended(a) then 'suelta' else 'tomada' end)
    from public.alerts a where a.source_id = e $f$;
create function pg_temp.aviso(p uuid) returns text language sql as $f$
  select o.title || ' ' || o.body from public.push_outbox o where o.user_id = p and o.kind = 'alert_response' order by o.created_at desc limit 1 $f$;
create function pg_temp.caso(e uuid) returns text language sql as $f$
  select string_agg(m.body, ' / ' order by m.created_at, m.body) from public.alert_messages m join public.alerts a on a.id = m.alert_id where a.source_id = e $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); garita uuid := gen_random_uuid();
  ana uuid := gen_random_uuid(); otra uuid := gen_random_uuid(); carlos uuid := gen_random_uuid(); julia uuid := gen_random_uuid();
  beto uuid := gen_random_uuid(); pedro uuid := gen_random_uuid();
  e uuid := gen_random_uuid(); en_ruta uuid := gen_random_uuid(); a uuid; u uuid; r text := ''; v text; w text; k text; desde text; hasta text; modo text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Sin Hora');
  foreach u in array array[ana, otra, carlos, julia, beto, pedro] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (ana, co, 'supervisor', 'Ana', ana || '@prueba.invalid', null), (otra, co, 'supervisor', 'Olga', otra || '@prueba.invalid', null),
    (carlos, co, 'monitoreo', 'Carlos', carlos || '@prueba.invalid', null), (julia, co, 'company_admin', 'Julia', julia || '@prueba.invalid', null),
    (beto, co, 'guard', 'Beto', null, 'sh' || left(beto::text, 8)), (pedro, co, 'guard', 'Pedro', null, 'sh' || left(pedro::text, 8));
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ana, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (beto, s, co), (pedro, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, garita, 'reception', beto, now() - interval '1 hour');
  foreach u in array array[ana, otra, carlos, julia, pedro] loop
    insert into auth.sessions (id, user_id) values (u, u);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
  end loop;
  desde := private.hora(co, now()); hasta := private.hora(co, now() + interval '10 minutes');

  perform pg_temp.sesion(beto);
  perform public.trigger_panic(e, s, garita, 14.6, -90.5, now());
  reset role;
  k := (select o.data ->> 'answer_key' from public.push_outbox o where o.user_id = ana and o.kind = 'panic' and o.data ->> 'event_id' = e::text limit 1);

  -- ═══ C9: Ana toca "voy", en la app y con el teléfono bloqueado. Nadie lee una hora de llegada.
  foreach modo in array array['en la app', 'con el teléfono bloqueado'] loop
    begin
      if modo = 'en la app' then perform pg_temp.sesion(ana); perform public.attend_panic(e);
      else perform set_config('request.jwt.claims', '{"role": "anon"}', true); set local role anon; perform public.panic_answer(e, k, 'attend'); end if;
      reset role;
      v := pg_temp.aviso(beto);
      r := pg_temp.t(r, 'C9 ' || modo || ': a Beto le dice desde qué hora va, sin hora de llegada',
        v = '🚨 Ayuda en camino Ana va hacia usted desde las ' || desde || '. Mantenga la calma.', v);
      v := pg_temp.caso(e);
      r := pg_temp.t(r, 'C9 ' || modo || ': el caso dice desde cuándo va y cuándo vuelve a sonar',
        v like '%Ayuda en camino: Ana, desde las ' || desde || '. Si nadie marca "Llegué al sitio" antes de las ' || hasta || ', el pánico vuelve a sonar.%' and v !~ 'llega a', v);
      select to_jsonb(x) ->> 'attend_eta' into v from public.alerts x where x.source_id = e;
      r := pg_temp.t(r, 'C9 ' || modo || ': la alerta queda sin hora de llegada', v is null, v);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then reset role; end;
  end loop;

  -- ═══ C10: a quién le suena, a qué hora y cómo queda la alerta, igual que antes de este cambio.
  begin
    v := pg_temp.suena(e) || ' · ' || pg_temp.estado(e);
    r := pg_temp.t(r, 'C10 antes de "voy" suena a supervisión y monitoreo', v = 'Ana Carlos · red nueva open nueva tomada', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;
  begin
    perform pg_temp.sesion(ana); perform public.attend_panic(e); reset role;
    v := pg_temp.estado(e); perform pg_temp.pasa(e, 9);
    r := pg_temp.t(r, 'C10 con "voy", a los 9 minutos no le suena a nadie y sigue tomada', pg_temp.suena(e) = 'nadie' and pg_temp.estado(e) = v and v = 'red en_camino open tomada tomada', v || ' · ' || pg_temp.suena(e) || ' · ' || pg_temp.estado(e));
    perform pg_temp.pasa(e, 1);
    v := pg_temp.suena(e) || ' · ' || pg_temp.estado(e) || ' · ' || (select concat_ws(' ', reopen_count, attended_at is null, help_eta is null, escalated_at = now(), reopened_at = now()) from public.panic_events where id = e);
    r := pg_temp.t(r, 'C10 a los 10 minutos sin "Llegué" vuelve a sonar a los mismos de hoy, y la administración se suma', v = 'Ana Carlos Julia · red tarde escalated tomada_vencida tomada · 1 t t t t', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;
  -- ═══ C10 y C11: qué dice el caso cuando vuelve a sonar; Carlos a distancia no cambia ni una palabra, y nunca dice que alguien va.
  begin
    perform pg_temp.sesion(ana); perform public.attend_panic(e); reset role; perform pg_temp.pasa(e, 11);
    v := pg_temp.caso(e);
    r := pg_temp.t(r, 'C10 el caso dice desde cuándo iba Ana, no que prometió una hora', v like '%El pánico vuelve a sonar: Ana iba en camino desde las '
      || private.hora(co, now() - interval '11 minutes') || ' y a las ' || private.hora(co, now() - interval '1 minute') || ' nadie había marcado "Llegué al sitio".%' and v !~ 'dijo que|llega a', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;
  begin
    perform pg_temp.sesion(carlos); perform public.attend_panic(e); reset role;
    v := pg_temp.aviso(beto);
    r := pg_temp.t(r, 'C11 el aviso a Beto', v = '🚨 Ya lo atienden Carlos atiende su pánico a distancia, desde monitoreo. Póngase a salvo y llame si puede.', v);
    w := pg_temp.estado(e); perform pg_temp.pasa(e, 11); v := pg_temp.caso(e);
    r := pg_temp.t(r, 'C11 y el caso', w = 'red a_distancia open tomada tomada'
      and v like '%Monitoreo lo atiende a distancia: Carlos. Si nadie marca "Llegué al sitio" antes de las ' || hasta || ', el pánico vuelve a sonar.%'
      and v like '%El pánico vuelve a sonar: Carlos lo atendía a distancia y a las ' || private.hora(co, now() - interval '1 minute') || ' nadie había marcado "Llegué al sitio".%'
      and v !~ 'en camino|llega a', w || ' · ' || v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;

  -- ═══ C12: en las demás alertas la hora sí la promete una persona, y se sigue diciendo.
  begin
    insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, garita, 'delivery', beto, now() - interval '20 minutes');
    insert into public.alerts (company_id, site_id, post_id, source, severity, title, detail, kind)
    values (co, s, garita, 'relief', 'red', 'Puesto sin guarda', 'Se entregó y nadie lo recibió', 'puesto_sin_guarda') returning id into a;
    perform pg_temp.sesion(ana); perform public.site_cover_open(p_site => s, p_covered_by => pedro, p_until => now() + interval '10 hours', p_note => 'Lo mando yo', p_post => garita, p_eta => now() + interval '10 minutes'); reset role;
    select string_agg(m.body, ' / ') into v from public.alert_messages m where m.alert_id = a;
    select v || ' · ' || (x.attend_eta = now() + interval '10 minutes') into v from public.alerts x where x.id = a;
    r := pg_temp.t(r, 'C12 "Puesto sin guarda" sigue diciendo a qué hora llega', v like '%llega a las ' || hasta || '%' and v like '%· true', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;

  -- ═══ C13: el SOS por la persona no tiene sitio: "Llegué" a secas.
  begin
    perform pg_temp.sesion(otra); perform public.trigger_panic(en_ruta, null, null, 14.7, -90.6, now()); reset role;
    perform pg_temp.sesion(ana); perform public.attend_panic(en_ruta); reset role;
    v := pg_temp.aviso(otra);
    r := pg_temp.t(r, 'C13 a Olga le dice desde qué hora va', v = '🚨 Ayuda en camino Ana va hacia usted desde las ' || desde || '. Mantenga la calma.', v);
    perform pg_temp.pasa(en_ruta, 11); v := pg_temp.caso(en_ruta);
    r := pg_temp.t(r, 'C13 y el caso dice "Llegué", no "Llegué al sitio"', v like '%desde las ' || desde || '. Si nadie marca "Llegué" antes de las%'
      and v like '%nadie había marcado "Llegué".%' and v not like '%Llegué al sitio%', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then reset role; end;

  -- ═══ C29: una sola función, sin hora, con los permisos de antes.
  select string_agg(p.oid::regprocedure || ' ' || p.prosecdef || ' ' || has_function_privilege('authenticated', p.oid, 'execute') || ' ' || has_function_privilege('anon', p.oid, 'execute')
      || ' ' || exists (select 1 from aclexplode(p.proacl) x where x.grantee = 0), ', ') into v
    from pg_proc p where p.proname = 'attend_panic' and p.pronamespace = 'public'::regnamespace;
  r := pg_temp.t(r, 'C29 attend_panic existe una sola vez, sin hora, solo para quien entró a la app', v = 'attend_panic(uuid) true true false false', v);
  raise exception 'INFORME:%', r;
end $$;
