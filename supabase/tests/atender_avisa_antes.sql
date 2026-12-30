-- Atender desde la pantalla bloqueada (docs/disenos/atender-avisa-antes-de-callar.md): la alarma trae una llave y con ella el
-- teléfono registra quién contestó, sin sesión. Se corre sobre una copia de la réplica y se deshace sola (termina en error
-- con el INFORME). Esperado: todo "ok". Beto pide auxilio; Ana es la supervisora, Carlos monitoreo, Julia la administración y
-- Pedro un compañero del sitio.
\set ON_ERROR_STOP on
create function pg_temp.t(r text, n text, ok boolean, d text default '') returns text language sql as $f$
  select r || E'\n' || n || ': ' || case when coalesce(ok, false) then 'ok' else 'FALLA  [' || coalesce(d, 'nulo') || ']' end $f$;
create function pg_temp.sesion(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;
-- La llave que le llegó a esa persona en la última alarma de ese pánico: la del aviso, no una calculada aquí.
create function pg_temp.llave(p uuid, e uuid) returns text language sql as $f$
  select o.data ->> 'answer_key' from public.push_outbox o where o.user_id = p and o.kind = 'panic' and o.data ->> 'event_id' = e::text order by o.created_at desc, o.dedupe_key desc limit 1 $f$;
-- El teléfono contesta: sin sesión, por la puerta pública. Devuelve la respuesta, o "código texto" si la rechaza.
create function pg_temp.contesta(e uuid, k text, a text default 'attend') returns text language plpgsql as $f$
declare v text;
begin
  perform set_config('request.jwt.claims', '{"role": "anon"}', true);
  begin
    execute 'set local role anon';
    v := public.panic_answer(e, k, a)::text;
    execute 'reset role';
  exception when others then v := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  return v;
end $f$;
-- Todo lo que se ve al atender: el pánico, su alerta, lo escrito en el caso y cada aviso con su persona y su texto. Sin códigos.
create function pg_temp.foto(e uuid) returns text language sql as $f$
  select concat_ws(E'\n',
    (select concat_ws('|', x.attended_by, x.attended_name, x.attended_at, x.help_eta, x.closed_at) from public.panic_events x where x.id = e),
    (select concat_ws('|', a.severity, a.attend_state, a.attend_by, a.attend_name, a.attend_eta, a.case_state) from public.alerts a where a.source_id = e),
    (select string_agg(m.kind || ' ' || m.body, ' / ' order by m.kind, m.body) from public.alert_messages m join public.alerts a on a.id = m.alert_id where a.source_id = e),
    (select string_agg(concat_ws('|', o.user_id, o.kind, o.title, o.body, o.expires_at, o.last_error), ' / ' order by o.user_id, o.kind, o.dedupe_key) from public.push_outbox o),
    (select string_agg(concat_ws('|', l.actor, l.action, l.target_user), ' / ' order by l.action) from public.audit_log l where l.detail = e::text and l.action <> 'panic_answer_locked')) $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); garita uuid := gen_random_uuid(); patio uuid := gen_random_uuid();
  ana uuid := gen_random_uuid(); carlos uuid := gen_random_uuid(); julia uuid := gen_random_uuid(); beto uuid := gen_random_uuid(); pedro uuid := gen_random_uuid();
  e uuid := gen_random_uuid(); otro uuid := gen_random_uuid(); u uuid; r text := ''; v text; w text; k text; kp text; n int; antes text; j jsonb;
  mal text; claims text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Atender');
  foreach u in array array[ana, carlos, julia, beto, pedro] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (ana, co, 'supervisor', 'Ana', ana || '@prueba.invalid', null), (carlos, co, 'monitoreo', 'Carlos', carlos || '@prueba.invalid', null),
    (julia, co, 'company_admin', 'Julia', julia || '@prueba.invalid', null),
    (beto, co, 'guard', 'Beto', null, 'at' || left(beto::text, 8)), (pedro, co, 'guard', 'Pedro', null, 'at' || left(pedro::text, 8));
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ana, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (beto, s, co), (pedro, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita'), (patio, co, s, 'Patio');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
    (co, s, garita, 'reception', beto, now() - interval '1 hour'), (co, s, patio, 'reception', pedro, now() - interval '1 hour');
  foreach u in array array[ana, carlos, julia, pedro] loop
    insert into auth.sessions (id, user_id) values (u, u);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (u, co, 'ficha-' || u, u);
  end loop;
  perform pg_temp.sesion(beto);
  perform public.trigger_panic(e, s, garita, 14.6, -90.5, now());
  reset role;
  perform private.panic_ring(e, 'peers');
  k := pg_temp.llave(ana, e); kp := pg_temp.llave(pedro, e);

  -- ═══ La alarma lleva la llave y el rol
  select string_agg(concat_ws(' ', p.full_name, o.data ->> 'answer_role', length(o.data ->> 'answer_key')), ', ' order by p.full_name) into v
    from public.push_outbox o join public.profiles p on p.id = o.user_id where o.kind = 'panic';
  r := pg_temp.t(r, 'C1 cada alarma lleva la llave y el rol de quien la recibe', v = 'Ana supervisor 101, Carlos monitoreo 101, Pedro guard 101', v);

  -- ═══ C1 y C2: Ana atiende bloqueada. Queda igual que si atendiera desde la app, y además en la bitácora.
  begin
    perform pg_temp.sesion(ana); perform public.attend_panic(e); reset role;
    antes := pg_temp.foto(e);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    j := pg_temp.contesta(e, k)::jsonb;
    r := pg_temp.t(r, 'C1 Ana atiende sin sesión: contesta "registrado", que ella va, y a quién', j = '{"result": "registrado", "sender_name": "Beto", "goes": true}', j::text);
    v := pg_temp.foto(e);
    r := pg_temp.t(r, 'C2 queda igual que desde la app: el pánico, el caso, los avisos y la bitácora', v = antes, v || E'\n--- desde la app ---\n' || antes);
    r := pg_temp.t(r, 'C2 a Beto le llega "Ayuda en camino", el caso dice desde cuándo va Ana, y la sirena sin entregar ya no sale',
      v like '%Ayuda en camino%Ana va hacia usted%' and v like '%timeline Ayuda en camino: Ana, desde las%'
      and not exists (select 1 from public.push_outbox o where o.kind = 'panic' and o.expires_at > now()), v);
    r := pg_temp.t(r, 'C2 a los demás les llega "Pánico atendido"', exists (select 1 from public.push_outbox where kind = 'panic_attended' and user_id = carlos));

    -- ═══ C6, C33 y C43: el teléfono repite porque se perdió la respuesta, o porque Ana tocó REINTENTAR.
    antes := pg_temp.foto(e);
    r := pg_temp.t(r, 'C6 C33 repetir contesta que sí otra vez', pg_temp.contesta(e, k)::jsonb = j and pg_temp.contesta(e, k)::jsonb = j);
    r := pg_temp.t(r, 'C6 C33 y no repite el aviso a Beto ni el renglón del caso', pg_temp.foto(e) = antes);
    select count(*) into n from public.audit_log where action = 'panic_answer_locked' and actor = ana and target_user = beto and company_id = co and detail = e::text;
    r := pg_temp.t(r, 'C43 la respuesta desde la pantalla bloqueada queda en la bitácora una sola vez', n = 1, n::text);

    -- ═══ C10: a Carlos le sonaba todavía y toca después que Ana.
    v := pg_temp.contesta(e, pg_temp.llave(carlos, e));
    r := pg_temp.t(r, 'C10 "ya lo atiende Ana", y sigue siendo ella', v::jsonb = '{"result": "otro", "attended_name": "Ana"}' and pg_temp.foto(e) = antes, v);

    -- ═══ C18: Ana no marca llegada, vuelve a sonar y puede atender otra vez con la llave de esa alarma.
    update public.panic_events set help_eta = now() - interval '1 minute' where id = e;
    update public.alerts set attend_eta = now() - interval '1 minute' where source_id = e;
    perform private.panic_help_tick();
    r := pg_temp.t(r, 'C18 vuelve a sonar con la llave', (select attended_at is null and reopen_count = 1 from public.panic_events where id = e) and length(pg_temp.llave(ana, e)) = 101);
    v := pg_temp.contesta(e, pg_temp.llave(ana, e));
    r := pg_temp.t(r, 'C18 y Ana atiende otra vez', v::jsonb ->> 'result' = 'registrado' and (select attended_by = ana from public.panic_events where id = e), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C8: la puerta no usa la sesión de la app: ni la mira ni la necesita.
  begin
    perform set_config('request.jwt.claims', '', true);
    set local role anon;
    j := public.panic_answer(e, k, 'attend');
    reset role;
    r := pg_temp.t(r, 'C8 con el permiso de entrada vencido, queda registrado igual', j ->> 'result' = 'registrado', j::text);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C24: la conexión no queda hablando a nombre de Ana, ni cuando se registra ni cuando se rechaza.
  begin
    claims := json_build_object('role', 'anon', 'x', 'lo de antes')::text;
    perform set_config('request.jwt.claims', claims, true);
    perform public.panic_answer(e, k, 'attend');
    r := pg_temp.t(r, 'C24 después de registrar, la conexión queda como estaba', current_setting('request.jwt.claims') = claims and auth.uid() is null, current_setting('request.jwt.claims'));
    delete from public.supervisor_sites where supervisor_id = ana;
    begin perform public.panic_answer(e, k, 'attend'); exception when insufficient_privilege then null; end;
    r := pg_temp.t(r, 'C24 después de un rechazo, también', current_setting('request.jwt.claims') = claims, current_setting('request.jwt.claims'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C19: Carlos atiende a distancia.
  begin
    v := pg_temp.contesta(e, pg_temp.llave(carlos, e));
    w := pg_temp.foto(e);
    r := pg_temp.t(r, 'C19 monitoreo queda "a distancia" y a Beto nunca se le dice que va', v::jsonb = '{"result": "registrado", "sender_name": "Beto", "goes": false}'
      and w like '%|a_distancia|%' and w like '%atiende su pánico a distancia%' and w !~ 'va hacia usted', v || w);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C20 y C43: "VOY" de Pedro.
  begin
    v := pg_temp.contesta(e, kp, 'coming') || pg_temp.contesta(e, kp, 'coming');
    r := pg_temp.t(r, 'C20 Pedro dice "voy": queda registrado', v = repeat('{"goes": true, "result": "registrado", "sender_name": "Beto"}', 2)
      and (select count(*) = 1 from public.panic_responders where event_id = e and user_id = pedro), v);
    r := pg_temp.t(r, 'C20 y el aviso a los demás no se frena: el pánico sigue sin atender',
      (select attended_at is null and closed_at is null from public.panic_events where id = e) and exists (select 1 from public.push_outbox where user_id = ana and kind = 'panic' and expires_at > now()));
    r := pg_temp.t(r, 'C43 su respuesta también queda una sola vez en la bitácora', (select count(*) = 1 from public.audit_log where action = 'panic_answer_locked' and actor = pedro));
    v := pg_temp.contesta(e, kp, 'attend');
    r := pg_temp.t(r, 'C20 con su llave Pedro no puede atender, solo decir "voy"', v = '42501 no autorizado', v);
    v := pg_temp.contesta(e, k, 'coming');
    r := pg_temp.t(r, 'C20 y Ana no puede decir "voy" de compañera', v = '42501 no autorizado', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C9 y C42: sin teléfono con sesión, o de baja, la llave no sirve y nada cambia.
  antes := pg_temp.foto(e);
  begin
    update public.device_tokens set session_id = null where user_id = ana;
    v := pg_temp.contesta(e, k);
    r := pg_temp.t(r, 'C9 Ana cerró su sesión: rechazado y nada cambia', v = '42501 no autorizado' and pg_temp.foto(e) = antes, v);
    r := pg_temp.t(r, 'C42 sin teléfono ni página no puede oír', not private.can_hear(ana) and not private.has_live_phone(ana));
    insert into public.web_listeners (session_id, user_id, company_id, sound, last_seen) values (ana, ana, co, true, now());
    v := pg_temp.contesta(e, k);
    r := pg_temp.t(r, 'C42 con solo una página web abierta puede oír, pero la llave no sirve', v = '42501 no autorizado' and private.can_hear(ana) and not private.has_live_phone(ana), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;
  begin
    r := pg_temp.t(r, 'C42 con su teléfono puede oír', private.can_hear(ana) and private.has_live_phone(ana));
    update public.profiles set active = false where id = ana;
    -- La baja cierra sus sesiones; aquí se le deja una para probar que la cuenta activa se mira aparte.
    insert into auth.sessions (id, user_id) values (ana, ana) on conflict do nothing;
    insert into public.device_tokens (user_id, company_id, token, session_id) values (ana, co, 'otra-' || ana, ana);
    v := pg_temp.contesta(e, k);
    r := pg_temp.t(r, 'C9 Ana está de baja: rechazado', v = '42501 no autorizado' and (select attended_at is null from public.panic_events where id = e), v);
    r := pg_temp.t(r, 'C42 y de baja no puede oír aunque su teléfono siga con sesión', not private.can_hear(ana));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C11: ya se cerró.
  begin
    update public.panic_events set closed_at = now() where id = e;
    antes := pg_temp.foto(e);
    v := pg_temp.contesta(e, k) || pg_temp.contesta(e, kp, 'coming');
    r := pg_temp.t(r, 'C11 caso cerrado: lo dice a los dos y no toca nada', v = repeat('{"result": "cerrado"}', 2) and pg_temp.foto(e) = antes
      and not exists (select 1 from public.panic_responders where event_id = e), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C22: llaves que no son, todas con el mismo rechazo.
  antes := pg_temp.foto(e); mal := '';
  foreach v in array array[null, '', 'x', ana::text, ana || '.', ana || '.' || repeat('0', 64), julia || substr(k, 37), replace(k, left(k, 36), upper(left(k, 36))), k || '0', ' ' || k, private.panic_answer_key(otro, ana)] loop
    w := pg_temp.contesta(e, v);
    if w is distinct from '42501 no autorizado' then mal := mal || '[' || coalesce(v, 'nula') || ' > ' || coalesce(w, 'nulo') || '] '; end if;
  end loop;
  r := pg_temp.t(r, 'C22 llave falsa, incompleta, de otra persona o de otro pánico: el mismo rechazo', mal = '' and pg_temp.foto(e) = antes, mal);
  r := pg_temp.t(r, 'C22 la llave de este pánico no sirve en otro', pg_temp.contesta(otro, k) = '42501 no autorizado');
  v := concat_ws(' / ', pg_temp.contesta(null, null, null), pg_temp.contesta(e, null, 'close'), pg_temp.contesta(e, julia || '.' || repeat('0', 64), null));
  r := pg_temp.t(r, 'C22 sin llave buena no se contesta otra cosa, ni a la llamada vacía', v = concat_ws(' / ', '42501 no autorizado', '42501 no autorizado', '42501 no autorizado'), v);
  v := pg_temp.contesta(e, k, 'close');
  r := pg_temp.t(r, 'C22 la llave no sirve para otra cosa', v like '22023%' and pg_temp.foto(e) = antes, v);

  -- ═══ C23: ya no es supervisora del sitio. Lo decide attend_panic.
  begin
    delete from public.supervisor_sites where supervisor_id = ana;
    v := pg_temp.contesta(e, k);
    r := pg_temp.t(r, 'C23 Ana ya no lleva ese sitio: rechazada', v = '42501 no autorizado' and (select attended_at is null from public.panic_events where id = e), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═══ C25: la alarma no depende de la llave ni del rol. Suena a los mismos, y lo que falta va vacío.
  foreach w in array array['falta el secreto', 'la llave da error', 'falta el rol'] loop
    begin
      if w = 'falta el secreto' then delete from private.panic_answer_secret;
      elsif w = 'la llave da error' then drop table private.panic_answer_secret;
      else alter table public.profiles alter column role drop not null; update public.profiles set role = null where id = ana; end if;
      n := private.panic_ring(e, 'repeat');
      select string_agg(p.full_name || ' ' || (o.data ->> 'answer_key' <> '')::text || ' ' || (o.data ->> 'answer_role' <> '')::text, ', ' order by p.full_name) into v
        from public.push_outbox o join public.profiles p on p.id = o.user_id where o.kind = 'panic' and o.data ->> 'ring' = '2';
      r := pg_temp.t(r, 'C25 ' || w || ': la alarma les suena a todos', n = 3 and v = case w
        when 'falta el secreto' then 'Ana false true, Carlos false true, Pedro false true'
        when 'la llave da error' then 'Ana false false, Carlos false false, Pedro false false'
        else 'Ana true false, Carlos true true, Pedro true true' end, n || ' ' || v);
      if w = 'falta el secreto' then
        r := pg_temp.t(r, 'C25 sin secreto no vale ninguna llave, tampoco una vacía', pg_temp.contesta(e, k) = '42501 no autorizado' and pg_temp.contesta(e, '') = '42501 no autorizado');
      end if;
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- ═══ C43: nadie con cuenta calcula la llave ni lee el secreto.
  select string_agg(x || ' ' || f, ', ') into v from unnest(array['anon', 'authenticated', 'service_role']) x,
    unnest(array['private.panic_answer_key(uuid, uuid)', 'private.has_live_phone(uuid)']) f where has_function_privilege(x, f, 'execute');
  r := pg_temp.t(r, 'C43 nadie con cuenta puede calcular la llave', v is null, v);
  select string_agg(x, ', ') into v from unnest(array['anon', 'authenticated', 'service_role']) x
   where has_table_privilege(x, 'private.panic_answer_secret', 'select, insert, update, delete');
  r := pg_temp.t(r, 'C43 ni leer el secreto, que es uno solo y largo', v is null and (select count(*) = 1 and min(length(secret)) = 64 from private.panic_answer_secret), v);
  begin
    perform pg_temp.sesion(carlos);
    select count(*) into n from public.push_outbox where user_id <> carlos and data ? 'answer_key';
    v := n::text;
  exception when insufficient_privilege then v := '0'; end;
  reset role;
  r := pg_temp.t(r, 'C43 ni leer la llave de otra persona en los avisos', v = '0', v);

  raise exception E'\nINFORME:%', r;
end $$;
