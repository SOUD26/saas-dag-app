-- Prueba: el pánico con carril propio (PR 4 del plan de arreglos, 2026-12-21).
-- Antes: (1) el guarda sin sitio elegido no podía mandar el pánico ("Primero elija su sitio"); (2) el pánico por la
-- llave del teléfono siempre decía "Llegó sin sesión"; no había carril propio que no dependa de la sesión;
-- (3) el SMS de respaldo solo conocía supervisores y administración (sin monitoreo ni compañeros); (4) el mismo
-- pánico enviado dos veces a la vez podía fallar. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
create function pg_temp.anon() returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('role', 'anon')::text, true);
  execute 'set local role anon';
end $f$;
create function pg_temp.code(q text) returns text language plpgsql as $f$
begin execute q; return 'sin error';
exception when others then return sqlstate; end $f$;
create function pg_temp.existe(f text) returns boolean language sql as $f$
  select exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = f) $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid();
  garita uuid := gen_random_uuid(); porton uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); mon uuid := gen_random_uuid(); mon2 uuid := gen_random_uuid();
  a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); sinsitio uuid := gen_random_uuid(); baja uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid();
  p5 uuid := gen_random_uuid(); quien uuid;
  uid uuid; r text := ''; v text; j jsonb; e record; n int;
  tk_a text := 'llave-de-prueba-a'; tk_b text := 'llave-de-prueba-b'; tk_baja text := 'llave-de-prueba-baja';
begin
  insert into public.companies (id, name) values (co, 'Empresa Carril');
  foreach uid in array array[adm, sup, mon, mon2, a, b, sinsitio, baja] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email, phone) values
    (adm, co, 'company_admin', 'Admin Carril', null, adm || '@prueba.invalid', '50200000001'),
    (sup, co, 'supervisor', 'Sup Carril', null, sup || '@prueba.invalid', '50200000002'),
    (mon, co, 'monitoreo', 'Mon Carril', null, mon || '@prueba.invalid', '50200000003'),
    (mon2, co, 'monitoreo', 'Mon Sin Telefono', null, mon2 || '@prueba.invalid', null),
    (a, co, 'guard', 'Guarda A', 'carrila', null, '50200000004'),
    (b, co, 'guard', 'Guarda B', 'carrilb', null, '50200000005'),
    (sinsitio, co, 'guard', 'Guarda Sin Sitio', 'carrilss', null, null),
    (baja, co, 'guard', 'Guarda Baja', 'carrilbaja', null, null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s, co, 'Casa', 14.6, -90.5, 100), (s2, co, 'Bodega', 14.6, -90.5, 100), (ajeno, co, 'Sitio de otro', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (a, s, co), (a, s2, co), (b, s, co), (baja, s, co);
  insert into public.site_posts (id, company_id, site_id, name, guards_required) values (garita, co, s, 'Garita', 1), (porton, co, s, 'Portón', 1);
  insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (co, s, garita, a, now() - interval '1 hour', now() + interval '7 hours'), (co, s, porton, b, now() - interval '1 hour', now() + interval '7 hours');
  insert into private.panic_tickets (token_hash, guard_id, company_id) values
    (encode(extensions.digest(tk_a, 'sha256'), 'hex'), a, co),
    (encode(extensions.digest(tk_b, 'sha256'), 'hex'), b, co),
    (encode(extensions.digest(tk_baja, 'sha256'), 'hex'), baja, co);
  -- B tiene Portón recibido: es compañero de A en Casa.
  perform pg_temp.como(b);
  perform public.record_handover(gen_random_uuid(), porton, 'reception', '[]'::jsonb);
  reset role;

  -- ===== 1. El pánico no depende de tener sitio elegido =====
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, null)', p1));
  reset role;
  select * into e from public.panic_events where id = p1;
  r := pg_temp.t(r, 'C1 guarda SIN sitio elegido: el pánico sale igual, al sitio de su turno (Casa)  [' || v || ']',
    e.site_id = s);
  perform pg_temp.como(a);
  v := pg_temp.code(format('select public.trigger_panic(%L, %L)', p2, ajeno));
  reset role;
  r := pg_temp.t(r, 'C2 guarda con un sitio que no es suyo elegido: no se rechaza, va a su sitio  [' || v || ']',
    (select site_id from public.panic_events where id = p2) = s);
  perform pg_temp.como(sinsitio);
  v := pg_temp.code(format('select public.trigger_panic(%L, null)', gen_random_uuid()));
  reset role;
  r := pg_temp.t(r, 'C3 guarda sin NINGÚN sitio asignado: ya no se rechaza, va por la persona (regla N3)  [' || v || ']', v = 'sin error');
  -- C25 de docs/disenos/entra-quien-tiene-turno.md: el pánico, reclamar el teléfono y cerrar sesión no preguntan si tiene turno.
  r := pg_temp.t(r, 'C25 quien no tiene turno en ningún lado manda su SOS, y ningún paso del pánico ni de la sesión pregunta por el turno',
    v = 'sin error' and not exists (select 1 from public.shifts x where x.guard_id = sinsitio)
    and not exists (select 1 from pg_proc p where p.pronamespace in ('public'::regnamespace, 'private'::regnamespace) and p.proname ~ '(panic|phone_claim|sign_?out|logout|session)'
                    and p.prosrc ~ '(post_entry|entry_gate|can_deliver)'));

  -- ===== 2. El carril propio del teléfono (llave, sin sesión) =====
  r := pg_temp.t(r, 'L0 existen panic_lane, panic_lane_state y panic_lane_info',
    pg_temp.existe('public.panic_lane') and pg_temp.existe('public.panic_lane_state') and pg_temp.existe('public.panic_lane_info'));
  if pg_temp.existe('public.panic_lane') then
    perform pg_temp.anon();
    j := public.panic_lane(tk_a, p3, null, null, 14.6, -90.5, now(), false);
    reset role;
    select * into e from public.panic_events where id = p3;
    r := pg_temp.t(r, 'L1 entra con la llave como visitante, sin sitio, y responde la hora en que el servidor lo recibió',
      e.id is not null and e.site_id = s and (j ->> 'received_at') is not null and j ->> 'site_name' = 'Casa');
    r := pg_temp.t(r, 'L2 con sesión viva NO dice "Llegó sin sesión" y queda anotado que entró por la llave',
      e.late_reason is null and e.via = 'llave'
      and (select detail from public.alerts where source = 'panic' and source_id = p3) not like '%sin sesión%');
    perform pg_temp.anon();
    j := public.panic_lane(tk_a, p3, null, null, 14.6, -90.5, now(), false);
    reset role;
    r := pg_temp.t(r, 'L3 el mismo pánico dos veces: "ya estaba", una sola alerta',
      (j ->> 'id')::uuid = p3 and (select count(*) from public.alerts where source = 'panic' and source_id = p3) = 1);
    perform pg_temp.anon();
    j := public.panic_lane(tk_a, p4, s2, null, null, null, now(), true);
    reset role;
    select * into e from public.panic_events where id = p4;
    r := pg_temp.t(r, 'L4 el teléfono dice que no tiene sesión: sí se anota "sin sesión"; respeta el sitio elegido (Bodega)',
      e.late_reason = 'sesion_cerrada' and e.site_id = s2);
    perform pg_temp.anon();
    j := public.panic_lane_state(tk_a, p3);
    r := pg_temp.t(r, 'L5 el teléfono pregunta con su llave: encontrado, sin atender',
      (j ->> 'found')::boolean and not (j ->> 'attended')::boolean);
    j := public.panic_lane_state(tk_b, p3);
    r := pg_temp.t(r, 'L6 con la llave de OTRO guarda no ve el pánico de A', not (j ->> 'found')::boolean);
    v := pg_temp.code(format('select public.panic_lane(%L, %L)', tk_baja, gen_random_uuid()));
    reset role;
    update public.profiles set active = false where id = baja;
    perform pg_temp.anon();
    v := pg_temp.code(format('select public.panic_lane(%L, %L)', tk_baja, gen_random_uuid()));
    reset role;
    r := pg_temp.t(r, 'L7 cuenta desactivada: el carril lo rechaza siempre  [' || v || ']', v = '42501');
    perform pg_temp.anon();
    v := pg_temp.code(format('select public.panic_lane(%L, %L)', 'llave-falsa', gen_random_uuid()));
    reset role;
    r := pg_temp.t(r, 'L8 llave falsa: rechazado  [' || v || ']', v = '42501');
    -- Tope contra una llave robada (5 con llave en 10 min): A ya lleva 2.
    perform pg_temp.anon();
    for n in 1..3 loop perform public.panic_lane(tk_a, gen_random_uuid()); end loop;
    v := pg_temp.code(format('select public.panic_lane(%L, %L)', tk_a, gen_random_uuid()));
    reset role;
    r := pg_temp.t(r, 'L9 tope de 5 pánicos con llave en 10 min (con o sin sesión)  [' || v || ']', v = '42501');
  end if;
  perform pg_temp.anon();
  v := pg_temp.code(format('select public.trigger_panic_ticket(%L, %L, %L)', tk_b, gen_random_uuid(), s));
  reset role;
  r := pg_temp.t(r, 'L10 APK anterior (trigger_panic_ticket) sigue igual: entra y se anota "sin sesión"  [' || v || ']',
    v = 'sin error' and exists (select 1 from public.panic_events where sender_id = b and late_reason = 'sesion_cerrada'));

  -- ===== 3. La cadena del SMS de respaldo =====
  if pg_temp.existe('private.panic_sms_chain') then
    r := pg_temp.t(r, 'S1 SMS del pánico de un guarda: supervisor, monitoreo, compañero y administración; nunca él',
      (select array_agg(c.user_id order by c.user_id) from private.panic_sms_chain(s, a) c)
        = (select array_agg(x order by x) from unnest(array[sup, mon, b, adm]) x));
    r := pg_temp.t(r, 'S2 la cadena del SMS es la misma gente que suena al reabrir (panic_audience reopen), menos quien no tiene teléfono',
      (select array_agg(c.user_id order by c.user_id) from private.panic_sms_chain(s, a) c)
        = (select array_agg(au.user_id order by au.user_id) from private.panic_audience(p1, 'reopen') au
            join public.profiles p on p.id = au.user_id where nullif(btrim(coalesce(p.phone, '')), '') is not null));
    r := pg_temp.t(r, 'S3 pánico del supervisor: sin compañeros guardas (como la sirena), con monitoreo y administración',
      (select array_agg(c.user_id order by c.user_id) from private.panic_sms_chain(s, sup) c)
        = (select array_agg(x order by x) from unnest(array[mon, adm]) x));
  else
    r := pg_temp.t(r, 'S0 existe private.panic_sms_chain', false);
  end if;
  perform pg_temp.como(sup);
  j := public.panic_sms_contacts(s);
  reset role;
  r := pg_temp.t(r, 'S4 la cola del supervisor (panic_sms_contacts) también incluye a monitoreo',
    exists (select 1 from jsonb_array_elements(j) c where c ->> 'phone' = '50200000003'));
  if pg_temp.existe('public.panic_lane_info') then
    perform pg_temp.como(a);
    j := public.panic_lane_info(null);
    reset role;
    r := pg_temp.t(r, 'S5 el guarda guarda en su teléfono su sitio y la cadena (para cuando no haya señal)',
      (j ->> 'site_id')::uuid = s and jsonb_array_length(j -> 'contacts') = 4);
    perform pg_temp.como(sup);
    v := pg_temp.code('select public.panic_lane_info(null)');
    reset role;
    r := pg_temp.t(r, 'S6 panic_lane_info es solo del guarda  [' || v || ']', v = '42501');
  end if;

  -- ===== 4. Quién atiende: la pantalla solo dice "va en camino" si no es monitoreo =====
  if exists (select 1 from information_schema.columns
              where table_schema = 'public' and table_name = 'panic_events' and column_name = 'attended_role') then
    insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
    values (p5, co, s, a, 'guard', 'Guarda', now());
    foreach quien in array array[mon, sup, adm] loop
      update public.panic_events set attended_by = quien, attended_name = 'X', attended_at = now() where id = p5;
      execute 'select attended_role::text from public.panic_events where id = $1' into v using p5;
      r := pg_temp.t(r, 'A1 queda el rol de quien atiende  [' || coalesce(v, 'nada') || ']',
        v = (select role::text from public.profiles where id = quien));
    end loop;
    update public.panic_events set attended_by = null, attended_name = null, attended_at = null where id = p5;
    execute 'select attended_role::text from public.panic_events where id = $1' into v using p5;
    r := pg_temp.t(r, 'A2 al reabrir (nadie lo atiende) el rol se borra', v is null);
  else
    r := pg_temp.t(r, 'A0 existe panic_events.attended_role', false);
  end if;

  insert into public.alerts (company_id, site_id, source, source_id, title, severity, kind)
  values (co, s, 'panic', p5, 'PÁNICO', 'red', 'panic');
  -- ===== 4b. El aviso al guarda: monitoreo atiende a distancia, supervisor y administración van =====
  foreach quien in array array[mon, sup, adm] loop
    update public.panic_events set attended_by = null, attended_name = null, attended_at = null where id = p5;
    delete from public.push_outbox where user_id = a;
    perform pg_temp.como(quien);
    perform public.attend_panic(p5);
    reset role;
    select string_agg(title || ' ' || body, ' / ') into v from public.push_outbox where user_id = a and kind = 'alert_response';
    r := pg_temp.t(r, 'M8 ' || case when quien = mon then 'monitoreo: el aviso no dice que alguien va' else 'quien va: el aviso dice que va' end
      || '  [' || coalesce(v, 'nada') || ']',
      v is not null and (v ~* 'va hacia usted|en camino') = (quien <> mon));
    -- La tarjeta de todos los roles sale de la alerta: monitoreo nunca queda "en camino", y nadie queda con hora de llegada: en un pánico no la promete nadie (#332).
    select a2.attend_state || case when a2.attend_eta is null then ' sin hora' else ' con hora' end || ', ' || private.alert_status(a2)
      into v from public.alerts a2 where a2.source = 'panic' and a2.source_id = p5;
    r := pg_temp.t(r, 'M9 la alerta dice quién va y quién atiende a distancia, y nunca vuelve a "nueva"  [' || coalesce(v, 'nada') || ']',
      v = case when quien = mon then 'a_distancia sin hora, tomada' else 'en_camino sin hora, tomada' end);
    if quien = mon then
      -- El reloj sigue: si nadie llega, vuelve a sonar, y el caso no dice que monitoreo iba a llegar.
      update public.panic_events set help_eta = now() - interval '1 minute' where id = p5;
      perform private.panic_help_tick();
      select m.body into v from public.alert_messages m join public.alerts a2 on a2.id = m.alert_id
       where a2.source_id = p5 and m.kind = 'escalated' order by m.created_at desc limit 1;
      r := pg_temp.t(r, 'M10 sin llegada el pánico vuelve a sonar y no dice que monitoreo llegaba  [' || coalesce(v, 'nada') || ']',
        v like '%a distancia%' and v not like '%iba en camino%'
        and (select attended_at is null and reopen_count = 1 from public.panic_events where id = p5));
    end if;
  end loop;

  -- ===== 5. A cuántos se les confirmó el SMS (lo cuenta el teléfono; lo ve quien abre el caso) =====
  if pg_temp.existe('public.panic_lane_sms') then
    -- p5 lo presionó el guarda A; la llave de B no puede hablar de él, ni una inventada, ni el supervisor.
    perform pg_temp.anon();
    v := pg_temp.code(format('select public.panic_lane_sms(%L, %L, 1, 3, now())', tk_b, p5));
    r := pg_temp.t(r, 'N1 la llave de otro guarda no anota en este pánico  [' || v || ']', v = '42501');
    v := pg_temp.code(format('select public.panic_lane_sms(%L, %L, 1, 3, now())', 'inventada', p5));
    r := pg_temp.t(r, 'N2 una llave inventada tampoco  [' || v || ']', v = '42501');
    v := pg_temp.code(format('select public.panic_sms_report(%L, 1, 3, now())', p5));
    r := pg_temp.t(r, 'N3 la puerta con sesión no se abre sin sesión  [' || v || ']', v = '42501');
    v := pg_temp.code(format('select public.panic_lane_sms(%L, %L, 4, 3, now())', tk_a, p5));
    r := pg_temp.t(r, 'N4 no pueden confirmar más de los que se mandaron  [' || v || ']', v = '22023');
    perform public.panic_lane_sms(tk_a, p5, 1, 3, now());
    reset role;
    perform pg_temp.como(sup);
    execute 'select sms_confirmed || ''/'' || sms_total from public.panic_events where id = $1' into v using p5;
    r := pg_temp.t(r, 'N5 el supervisor del sitio lee la cuenta  [' || coalesce(v, 'nada') || ']', v = '1/3');
    v := pg_temp.code(format('select public.panic_sms_report(%L, 3, 3, now())', p5));
    r := pg_temp.t(r, 'N6 solo quien presionó dice la cuenta  [' || v || ']', v = '42501');
    reset role;
    perform pg_temp.como(a);
    perform public.panic_sms_report(p5, 3, 3, now());
    perform public.panic_sms_report(p5, 2, 3, now());
    reset role;
    execute 'select sms_confirmed || ''/'' || sms_total from public.panic_events where id = $1' into v using p5;
    r := pg_temp.t(r, 'N7 la confirmación tardía sube la cuenta, y una respuesta cruzada no la baja  [' || v || ']', v = '3/3');

    -- ===== 6. Los que faltan, y la cuenta que baja (notas M1 y M2 de la revisión del PR 191) =====
    -- APK anterior (sin orden): dijo 1 de 3, y luego se supo que a dos no les había salido.
    update public.panic_events set sms_total = null, sms_confirmed = null, sms_at = null where id = p5;
    perform pg_temp.como(a);
    perform public.panic_sms_report(p5, 1, 3, now());
    perform public.panic_sms_report(p5, 1, 1, now());
    reset role;
    execute 'select sms_confirmed || ''/'' || sms_total from public.panic_events where id = $1' into v using p5;
    r := pg_temp.t(r, 'N8 el caso no se queda con más enviados de los que salieron  [' || v || ']', v = '1/1');
    if exists (select 1 from pg_attribute where attrelid = 'public.panic_events'::regclass and attname = 'sms_missing') then
      update public.panic_events set sms_total = null, sms_confirmed = null, sms_at = null where id = p5;
      perform pg_temp.anon();
      execute 'select public.panic_lane_sms($1, $2, 1, 1, now(), 1, 2, 1, 13)' using tk_a, p5;
      reset role;
      perform pg_temp.como(sup);
      execute 'select concat_ws(''/'', sms_confirmed, sms_total, sms_sending, sms_missing, sms_unknown) from public.panic_events where id = $1' into v using p5;
      r := pg_temp.t(r, 'N9 el caso sabe quién falta, a quién le está saliendo y de quién no se sabe, cada uno aparte  [' || v || ']', v = '1/1/1/2/1');
      reset role;
      perform pg_temp.anon();
      execute 'select public.panic_lane_sms($1, $2, 1, 3, now(), 0, 0, 0, 12)' using tk_a, p5; -- una cuenta vieja que llegó tarde
      execute 'select public.panic_lane_sms($1, $2, 1, 3, now())' using tk_a, p5; -- y una sin orden
      reset role;
      execute 'select concat_ws(''/'', sms_confirmed, sms_total, sms_sending, sms_missing, sms_unknown) from public.panic_events where id = $1' into v using p5;
      r := pg_temp.t(r, 'N10 una cuenta vieja no pisa a la última  [' || v || ']', v = '1/1/1/2/1');
      perform pg_temp.como(a);
      execute 'select public.panic_sms_report($1, 1, 2, now(), 0, 1, 0, 20)' using p5;
      execute 'select public.panic_sms_report($1, 0, 0, now(), 0, 3, 0, 21)' using p5;
      reset role;
      execute 'select concat_ws(''/'', sms_confirmed, sms_total, sms_sending, sms_missing, sms_unknown) from public.panic_events where id = $1' into v using p5;
      r := pg_temp.t(r, 'N11 la última manda aunque baje, también "no le salió a nadie"  [' || v || ']', v = '0/0/0/3/0');
      perform pg_temp.como(a);
      v := pg_temp.code(format('select public.panic_sms_report(%L, 0, 0, now(), 0, 0, 0, 30)', p5));
      r := pg_temp.t(r, 'N12 una cuenta de cero números no se acepta  [' || v || ']', v = '22023');
      reset role;
    else
      r := pg_temp.t(r, 'N9 el caso sabe cuántos faltan (panic_events.sms_missing)', false);
    end if;
  else
    r := pg_temp.t(r, 'N0 existe public.panic_lane_sms (el caso sabe a cuántos se les confirmó el SMS)', false);
  end if;

  raise exception E'\nINFORME:%', r;
end $$;
