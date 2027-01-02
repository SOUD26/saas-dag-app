-- Lo que se guarda para después (private.note_kinds, docs/disenos/la-puerta-del-cuaderno.md): casos C1 y C30. Que nada cambie para el
-- guarda ni la garita es también el C30 de docs/disenos/aplicar-lo-que-no-entro.md. Cada clase entra primero por su función de
-- siempre, como la llama hoy el teléfono, se deshace, y entra otra vez por la puerta: tiene que quedar lo mismo en todas las tablas de la empresa.
-- Y un teléfono sin actualizar sigue igual que hoy: el C31 de docs/disenos/la-app-sube-por-la-puerta.md, y el C83.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
\ir dos_conexiones/comun/turnos.sql
-- Todo lo que hay de esa empresa, sin los números al azar ni las horas de reloj corrido (posteriores al inicio de la transacción).
create function pg_temp.todo(p_co uuid) returns text language plpgsql as $f$
declare q record; v text; x text; res text := ''; mio jsonb;
begin
  for q in select format('%I.%I', n.nspname, c.relname) as t, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
             join pg_attribute a on a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped
            where n.nspname in ('public', 'private') and c.relkind = 'r' and c.relname not in ('note_inbox', 'note_keys', 'companies') order by 1 loop
    execute format('select string_agg(x, E''\n'' order by x) from (select regexp_replace((to_jsonb(t) - array[''id'', ''seq'', ''rev''])::text, ''[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}|[0-9a-f]{32}'', ''#'', ''g'') as x from %s t where company_id = $1) y', q.t)
      into v using p_co;
    if v is not null then res := res || E'\n' || q.relname || E'\n' || v; end if;
  end loop;
  -- "Ya no vaya" cerrado: su tabla no dice la empresa.
  select string_agg(s.site_id || ' ' || (e.off_closed_at is not null), E'\n') into v from public.shift_cover_eta e join public.shift_events s on s.id = e.event_id where s.company_id = p_co;
  res := res || coalesce(E'\nshift_cover_eta\n' || v, '');
  for x in select distinct m[1] from regexp_matches(res, '(\d{4}-\d\d-\d\dT[0-9:.]+\+00:00)', 'g') m loop
    if x::timestamptz >= now() and x::timestamptz < now() + interval '5 minutes' then res := replace(res, x, 'AHORA'); end if;
  end loop;
  return res;
end $f$;
-- La función de siempre, con los parámetros del teléfono.
create function pg_temp.directo(p_fn text, d jsonb) returns void language plpgsql as $f$
declare q text;
begin
  select 'select public.' || p_fn || '(' || string_agg(format(case when format_type(a.t, null) = 'jsonb' then '%I => nullif($1 -> %L, ''null'')' else '%I => ($1 ->> %L)::' || format_type(a.t, null) end, a.n, a.n), ', ') || ')' into q
    from pg_proc p, unnest(p.proargnames[1:p.pronargs], p.proargtypes::oid[]) as a(n, t)
   where p.pronamespace = 'public'::regnamespace and p.proname = p_fn and d ? a.n;
  if (select count(*) from jsonb_object_keys(d)) <> (select count(*) from pg_proc p, unnest(p.proargnames[1:p.pronargs]) n where p.pronamespace = 'public'::regnamespace and p.proname = p_fn and d ? n) then
    raise exception 'la función % no tiene alguno de %', p_fn, d;
  end if;
  execute q using d;
end $f$;

do $$
declare
  c latido.caso; h latido.caso; r text := ''; e text; e2 text; j jsonb; d jsonb; u uuid; k uuid; k2 uuid; pt uuid; tk uuid; al uuid; dev uuid; gs uuid; gk uuid; fn text; antes text; por_fn text; por_puerta text; vistas text[] := '{}'; q record; x record; ph text; b text; hace interval; ses text;
begin
  for q in select * from (values
      ('verification', 'record_verification'), ('handover', 'record_handover'), ('rotate', 'rotate_post'), ('entry', 'register_entry'), ('exit', 'register_exit'), ('log', 'add_log_entry'),
      ('incident', 'submit_incident_report'), ('evidence', 'record_location_evidence'), ('patrol_scan', 'patrol_scan'), ('report_cannot', 'photo_cannot_leave'), ('alert_reply', 'alert_reply'),
      ('fault_reply', 'fault_reply'), ('return_answer', 'guard_return_answer'), ('consequence_answer', 'case_consequence_answer'), ('clock_jump', 'report_clock_jump'),
      ('gate_entry', 'gate_register_entry'), ('gate_exit', 'gate_register_exit'), ('photo', 'set_entry_photo'), ('gate_photo', 'gate_set_entry_photo'), ('log_photo', 'set_log_photo'), ('verif_photo', null),
      ('report', 'photo_submit'), ('patrol_photo', 'patrol_photo'), ('cover_arrive', 'shift_cover_arrive'), ('cover_cant', 'cover_cant_arrive'), ('cover_delay', 'cover_delay'), ('cover_photo', null), ('no_entry', 'guard_no_entry'), ('cover_off_close', 'my_cover_off_close')) v(kind, fn) loop
    c := latido.caso(); u := c.g; k := gen_random_uuid(); pt := gen_random_uuid(); tk := gen_random_uuid(); fn := q.fn; b := null; hace := '1 hour'; ph := null;
    perform puerta.modulos(c.co); update public.sites set visitor_control = true where id = c.s;
    insert into public.photo_points (id, company_id, site_id, name) values (pt, c.co, c.s, 'Bodega');
    insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at) values (tk, c.co, c.s, pt, 'scheduled', 'pending', now() - interval '90 minutes', now() + interval '30 minutes');
    insert into public.patrol_points (id, company_id, site_id, name, code) values (pt, c.co, c.s, 'Portón', 'PUERTA' || upper(left(replace(pt::text, '-', ''), 12)));
    -- Una alerta suya con respuesta por dar: "¿Qué pasó?", una falta por decidir y una consecuencia.
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, kind, review_pending, resolved_at)
    values (c.co, c.s, c.g, 'presence', gen_random_uuid(), 'orange', 'Sin señales del guarda', 'Prueba', 'sin_senales', true, now() - interval '2 hours') returning id into al;
    insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at, can_ask) values (al, c.co, c.s, c.g, 'sin_senales', now() - interval '3 hours', now() - interval '2 hours', true);
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, state) values (al, c.co, c.s, c.g, 'verbal', 'Prueba', 'notified');
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, outcome) values (c.co, al, c.s, c.g, 'closed', 'fault');
    -- La garita: un aparato con su portero.
    dev := gen_random_uuid(); gk := gen_random_uuid(); gs := gen_random_uuid(); k2 := gen_random_uuid();
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (dev, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', dev || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.devices (id, company_id, site_id, label, kind, auth_user_id) values (dev, c.co, c.s, 'Garita', 'gate', dev);
    insert into public.gatekeepers (id, company_id, site_id, full_name, pin_hash) values (gk, c.co, c.s, 'Portero', 'x');
    insert into public.gate_sessions (id, company_id, site_id, device_id, gatekeeper_id) values (gs, c.co, c.s, dev, gk);
    ph := c.co || '/' || c.s || '/' || k || '.jpg';
    case q.kind
    when 'verification' then delete from public.post_handovers where site_id = c.s;
      d := jsonb_build_object('p_client_id', k, 'p_site_id', c.s, 'p_device_id', null, 'p_face_score', null, 'p_matched_guard_id', null, 'p_kind', 'shift_start', 'p_method', 'password_fallback', 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_fallback_reason', 'prueba', 'p_photo_path', ph, 'p_phone_key', c.k);
    when 'handover' then d := jsonb_build_object('p_client_id', k, 'p_post_id', c.po, 'p_kind', 'delivery', 'p_items', '[]'::jsonb, 'p_shift_id', c.sh, 'p_orders_seen', true); hace := '10 minutes';
    when 'rotate' then insert into public.site_posts (id, company_id, site_id, name) values (k2, c.co, c.s, 'Portón'); perform pg_temp.sigue_en(c.g, k2, '10 minutes'); hace := '10 minutes';
      d := jsonb_build_object('p_client_id', k, 'p_from_post', c.po, 'p_from_items', '[]'::jsonb, 'p_to_post', k2, 'p_to_items', '[]'::jsonb, 'p_orders_seen', true, 'p_shift_id', c.sh);
    when 'entry' then d := jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_post_id', c.po, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb);
    when 'exit', 'photo' then perform puerta.como(c.g); perform public.register_entry(k, c.s, null, '{"kind":"pedestrian","person_name":"Visita"}', now() - interval '80 minutes'); execute 'reset role';
      d := case q.kind when 'exit' then jsonb_build_object('p_id', k) else jsonb_build_object('entry_id', k) end; b := 'visitor_docs';
    when 'log' then d := jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_post_id', c.po, 'p_category', 'novedad', 'p_body', 'La puerta');
    when 'log_photo' then perform puerta.como(c.g); perform public.add_log_entry(k, c.s, null, 'incidente', 'Se metió alguien', now() - interval '70 minutes'); execute 'reset role'; d := jsonb_build_object('p_log_id', k); b := 'incident_photos';
    when 'incident' then d := jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_panic_id', null, 'p_data', '{"what":"Se metió un perro"}'::jsonb);
    when 'evidence' then d := jsonb_build_object('p_id', k, 'p_kind', 'log', 'p_ref_id', k2, 'p_site_id', c.s, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false);
    when 'patrol_scan' then d := jsonb_build_object('p_id', k, 'p_code', 'PUERTA' || upper(left(replace(pt::text, '-', ''), 12)), 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false);
    when 'patrol_photo' then d := jsonb_build_object('p_id', k, 'p_point', pt, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false); b := 'patrol_photos';
    when 'report_cannot' then d := jsonb_build_object('p_task', tk, 'p_note', 'Solo en garita');
    when 'report' then d := jsonb_build_object('p_task', tk, 'p_lat', 14.6, 'p_lng', -90.5, 'p_issue', 'Vidrio roto'); b := 'photo_reports'; ph := c.co || '/' || c.s || '/' || tk || '.jpg';
    when 'alert_reply', 'fault_reply' then d := jsonb_build_object('p_id', k, 'p_alert_id', al, 'p_body', 'Me quedé sin batería'); hace := '0';
    when 'return_answer' then d := jsonb_build_object('p_alert', al, 'p_reason', 'otro', 'p_note', 'Se cayó la red');
    when 'consequence_answer' then d := jsonb_build_object('p_id', k, 'p_alert_id', al, 'p_action', 'disagree', 'p_comment', 'No fue mi culpa'); hace := '0';
    when 'clock_jump' then d := jsonb_build_object('p_id', k, 'p_since', now() - interval '2 hours', 'p_offset_s', 900);
    when 'gate_entry' then u := dev; d := jsonb_build_object('p_id', k, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb, 'p_session_id', gs);
    when 'gate_exit', 'gate_photo' then u := dev; perform puerta.como(dev); perform public.gate_register_entry(k, '{"kind":"pedestrian","person_name":"Visita"}', gs, now() - interval '80 minutes'); execute 'reset role';
      d := case q.kind when 'gate_exit' then jsonb_build_object('p_id', k, 'p_session_id', gs) else jsonb_build_object('entry_id', k) end; b := 'visitor_docs';
    when 'verif_photo' then b := 'incident_photos'; d := jsonb_build_object('p_verification_id', k);
    when 'cover_photo' then b := 'incident_photos'; d := '{}';
    when 'no_entry' then u := puerta.otro_guarda(c, 'Eva'); hace := '5 minutes';
      d := jsonb_build_object('p_client_id', k, 'p_site_id', c.s, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10);
    else
      h := latido.va_en_camino(c); u := h.g; hace := '5 minutes';
      d := case q.kind when 'cover_arrive' then jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k, 'at', now() - hace))
                       when 'cover_off_close' then jsonb_build_object('p_event', (select id from public.shift_events where shift_id = c.sh and event = 'covered'))
                       when 'cover_cant' then jsonb_build_object('p_shift', c.sh, 'p_reason', 'averia', 'p_note', 'Se quedó el carro')
                       else jsonb_build_object('p_id', k, 'p_shift', c.sh, 'p_eta', now() + interval '25 minutes', 'p_note', 'Tráfico') end;
    end case;
    if b is not null then insert into storage.objects (bucket_id, name) values (b, ph) on conflict do nothing; end if;
    -- Por la puerta, la foto pedida va con el id de su anotación, no con el del pedido: es lo único que cambia.
    if q.kind = 'report' then insert into storage.objects (bucket_id, name) values (b, c.co || '/' || c.s || '/' || k || '.jpg'); end if;
    perform set_config('request.jwt.claims', '{}', true);
    antes := pg_temp.todo(c.co); por_fn := null; e := 'entra'; e2 := '';

    -- Por la función de siempre, como la llama el teléfono. Se deshace.
    begin
      if fn is not null then
        j := case when q.kind in ('photo', 'gate_photo') then jsonb_build_object('p_entry_id', k, 'p_path', ph) when q.kind = 'log_photo' then d || jsonb_build_object('p_path', ph) else d end;
        j := j || case when exists (select 1 from pg_proc p where p.proname = fn and p.pronamespace = 'public'::regnamespace and 'p_happened_at' = any (p.proargnames)) then jsonb_build_object('p_happened_at', now() - hace) else '{}' end
               || case when exists (select 1 from pg_proc p where p.proname = fn and p.pronamespace = 'public'::regnamespace and 'p_clock' = any (p.proargnames)) then jsonb_build_object('p_clock', puerta.contador(hace)) else '{}' end;
        perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
        begin perform pg_temp.directo(fn, j); exception when others then e := sqlerrm; end;
        perform set_config('request.jwt.claims', '{}', true);
      end if;
      por_fn := pg_temp.todo(c.co);
      raise exception 'deshacer' using errcode = 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;

    -- Por la puerta: con su sesión, y los que llevan llave, con ella.
    foreach ses in array case when q.kind like 'gate%' then array['sesión'] else array['sesión', 'llave'] end loop
      begin
        j := puerta.manda(u, case when ses = 'llave' then puerta.llave(u, c.k) end, case when d ? 'p_verification_id' or b is not null and q.kind not in ('patrol_photo', 'report') then gen_random_uuid() else k end, q.kind,
          d || jsonb_build_object('path', ph, 'local_path', '/x.jpg', '_label', 'Prueba', '_site', c.s), hace, puerta.contador(hace));
        por_puerta := pg_temp.todo(c.co); if q.kind = 'report' then por_puerta := replace(por_puerta, k || '.jpg', tk || '.jpg'); end if;
        e2 := e2 || ses || ' ' || (j ->> 'answer') || coalesce(' ' || nullif(j ->> 'reason', ''), '') || case when por_puerta = por_fn then ' igual; ' else ' DISTINTO; ' end;
        if por_puerta <> por_fn then
          for x in select l from (select regexp_split_to_table(por_puerta, E'\n') l except select regexp_split_to_table(por_fn, E'\n')) z limit 3 loop raise notice '% puerta: %', q.kind, left(x.l, 900); end loop;
          for x in select l from (select regexp_split_to_table(por_fn, E'\n') l except select regexp_split_to_table(por_puerta, E'\n')) z limit 3 loop raise notice '% directo: %', q.kind, left(x.l, 900); end loop;
        end if;
        raise exception 'deshacer' using errcode = 'ZZ001';
      exception when sqlstate 'ZZ001' then null; end;
    end loop;
    r := puerta.t(r, 'C1 ' || q.kind || ': lo mismo que por su función (' || e || '; ' || e2 || ')', e = 'entra' and e2 like 'sesión aplicada%igual;%' and e2 not like '%DISTINTO%' and (q.kind like 'gate%' or e2 like '%llave aplicada%')
      and (fn is null or por_fn <> antes));
    vistas := vistas || q.kind;
  end loop;

  r := puerta.t(r, 'C1 la lista de la base tiene estas clases y ninguna más', puerta.dice('select string_agg(kind, '','' order by kind) from private.note_kinds()') = (select string_agg(v, ',' order by v) from unnest(vistas) v));
  r := puerta.t(r, 'C1 y private.note_do las tiene escritas todas', puerta.dice('select string_agg(k.kind, '','') from private.note_kinds() k where pg_get_functiondef(''private.note_do''::regproc) !~ (''when [^\n]*'''''' || k.kind || '''''''')') is null
    and puerta.dice('select 1') = '1' and puerta.dice('select count(*) from private.note_kinds()') = '29');
  -- C83 (docs/disenos/la-app-sube-por-la-puerta.md): detrás de un registro, en la misma llamada, solo entra lo que private.note_kinds dice que cuelga.
  e := null;
  for q in select nk.kind, nk.behind = 'cuelga' as cuelga from private.note_kinds() nk loop
    begin perform private.note_do(q.kind, '{}', now(), null, null, null, null, p_hangs => true); e2 := 'entra'; exception when others then e2 := sqlerrm; end;
    if (e2 = 'esa clase no cuelga de otra') = coalesce(q.cuelga, false) then e := concat_ws(', ', e, q.kind || ': ' || e2); end if;
  end loop;
  r := puerta.t(r, 'C83 en la misma llamada que su registro solo entra lo que le cuelga' || coalesce(' (' || e || ')', ''), e is null);
  k := gen_random_uuid(); c := latido.caso();
  j := puerta.manda(c.g, null, k, 'panic', '{}', '0');
  r := puerta.t(r, 'C1 una clase que no está (también el pánico): no aplicada', j ->> 'answer' = 'no_aplicada');
  k := gen_random_uuid(); j := puerta.manda(c.sup, null, k, 'log', puerta.novedad(c, k), '0');
  r := puerta.t(r, 'C1 y una que no es de su rol, tampoco', j ->> 'answer' = 'no_aplicada' and not exists (select 1 from public.site_log where id = k));

  -- ── C30: la garita ──
  dev := gen_random_uuid(); k := gen_random_uuid();
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (dev, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', dev || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.devices (id, company_id, site_id, label, kind, auth_user_id) values (dev, c.co, c.s, 'Garita', 'gate', dev);
  perform puerta.como(dev);
  begin execute 'select public.note_key_issue($1, now(), null)' using dev; e := 'entra'; exception when insufficient_privilege then e := 'no'; when undefined_function then e := 'no existe'; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C30 la garita no puede pedir llave (' || e || ')', e = 'no');
  j := puerta.manda(dev, null, k, 'gate_entry', jsonb_build_object('p_id', k, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb, 'p_session_id', k), '10 minutes');
  r := puerta.t(r, 'C30 un "no" suyo no abre ninguna alerta (' || coalesce(j ->> 'reason', '') || ')', j ->> 'answer' = 'por_revisar' and not exists (select 1 from public.alerts where company_id = c.co));

  raise exception E'\nINFORME lo que se guarda para después:%', r;
end $$;
