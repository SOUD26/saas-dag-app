-- Qué contesta la puerta: private.note_verdict (docs/disenos/la-puerta-del-cuaderno.md), casos C7 a C9, C24 y C28.
-- Y lo que la app necesita de esa respuesta (docs/disenos/la-app-sube-por-la-puerta.md): casos C8, C25, C30, C46, C53, C63 y C64, al final.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
\ir dos_conexiones/comun/respuestas.sql
-- La base falla con una anotación mientras su texto lo pida: "falla <código>".
create function pg_temp.falla() returns trigger language plpgsql as $f$
begin
  if new.body like 'falla %' then raise exception 'la base falló' using errcode = split_part(new.body, ' ', 2); end if;
  return new;
end $f$;
create trigger falla_de_prueba before insert on public.site_log for each row execute function pg_temp.falla();
do $$
declare
  c latido.caso; h latido.caso; r text := ''; e text; j jsonb; j2 jsonb; k uuid; k2 uuid; k3 uuid; n int; q record; beto text; d jsonb; p text; tel uuid := gen_random_uuid();
begin
  -- ── C7: la tabla, y la puerta entera con cada código ──
  -- La lista dice qué hace hoy el teléfono. En la puerta lo que el teléfono descarta o guarda callado queda por revisar, salvo lo de cubrir, que no se aplica
  -- después (docs/disenos/aplicar-lo-que-no-entro.md, C11, C12 y C34). Lo que suena no cambia: lo que hoy suena, suena, y lo demás calla.
  for q in select x.*, case when x.pasa = 'falla' then null when x.grupo = 'guarda' and x.pasa in ('espera', 'no_aplicada') then 'por_revisar' else x.pasa end as puerta,
                  x.grupo = 'guarda' and x.pasa = 'no_aplicada' as sonaba from respuestas x loop
    e := coalesce(puerta.dice(format('select concat(x.answer, case when x.rings then '' y suena'' end) from private.note_verdict(%L, %L) x', q.grupo, q.codigo)), 'no existe');
    r := puerta.t(r, 'C7 (C11 y C34 de "Aplicar") ' || q.grupo || ' ' || q.codigo || ': ' || coalesce(q.puerta, 'falla la llamada') || case when q.sonaba then ' y suena' else '' end || ' (' || e || ')', e = concat(q.puerta, case when q.sonaba then ' y suena' end));
    e := coalesce(puerta.dice(format('select concat(x.answer, case when x.rings then '' y suena'' end) from private.note_verdict(%L, %L, null, true) x', q.grupo, q.codigo)), 'no existe');
    r := puerta.t(r, 'C7 (C11 de "Aplicar") ' || q.grupo || ' ' || q.codigo || ', al entrar a un puesto en el momento (' || e || ')', e = concat(case when q.puerta = 'por_revisar' then 'no_aplicada' else q.puerta end, case when q.sonaba then ' y suena' end));
  end loop;
  c := latido.caso();
  for q in select x.*, case when x.pasa in ('espera', 'no_aplicada') then 'por_revisar' else x.pasa end as puerta from respuestas x where grupo = 'guarda' loop
    k := gen_random_uuid(); select count(*) into n from public.alerts where company_id = c.co; j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k, 'falla ' || q.codigo), '1 minute');
    r := puerta.t(r, 'C7 por la puerta, una novedad que da ' || q.codigo || ' (' || coalesce(j ->> 'answer', '') || ')', case when q.pasa = 'falla' then j ->> 'code' = q.codigo and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0'
      else j ->> 'answer' = q.puerta and puerta.dice(format('select answer || tries from private.note_inbox where id = %L', k)) = q.puerta || '1' end
      and (select count(*) - n = case when q.pasa = 'no_aplicada' then 1 else 0 end from public.alerts where company_id = c.co));
  end loop;

  -- ── C8: sin asignación queda por revisar sin sonar, y entra cuando alguien lo aplica (R12) ──
  c := latido.caso(); beto := puerta.llave(c.g, tel); delete from public.post_handovers where actor_id = c.g; update public.guard_sites set active = false where guard_id = c.g;
  select count(*) into n from public.alerts where company_id = c.co; k := gen_random_uuid(); k2 := gen_random_uuid();
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '20 minutes', puerta.contador('20 minutes')); j2 := puerta.manda(null, beto, k2, 'log', puerta.novedad(c, k2), '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'C8 sin estar asignado: por revisar, con sesión y con llave, y no abre ninguna alerta (' || coalesce(j ->> 'reason', '') || ')', j ->> 'answer' = 'por_revisar' and j2 ->> 'answer' = 'por_revisar' and (select count(*) = n from public.alerts where company_id = c.co));
  r := puerta.t(r, 'C8 ... y se guarda completo, para poder aplicarlo', puerta.dice(format('select count(*) from private.note_inbox where id in (%L, %L) and body is not null', k, k2)) = '2');
  update public.guard_sites set active = true where guard_id = c.g;
  j := puerta.aplica(c.sup, k); j2 := puerta.aplica(c.sup, k2);
  r := puerta.t(r, 'C8 al asignarlo y aplicarlas entran las dos, con su hora', j ->> 'answer' = 'aplicada' and j2 ->> 'answer' = 'aplicada' and (select count(*) = 2 and bool_and(happened_at = now() - interval '20 minutes') from public.site_log where id in (k, k2)));

  -- ── C9: lo final no se repite; lo demás se intenta de nuevo ──
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k, 'Otro texto'), '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'C9 aplicada otra vez: la misma respuesta, sin hacer nada', j ->> 'answer' = 'aplicada' and puerta.dice(format('select tries from private.note_inbox where id = %L', k)) = '2' and (select count(*) = 1 from public.site_log where id = k));
  k := gen_random_uuid(); perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k, 'falla 22023'), '1 minute'); j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C9 por revisar otra vez: la misma respuesta y el mismo motivo', j ->> 'answer' = 'por_revisar' and j ->> 'reason' = 'la base falló' and not exists (select 1 from public.site_log where id = k));
  k := gen_random_uuid(); perform puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k, 'falla XX000'), '1 minute'); j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C9 una que falló se vuelve a intentar y entra', j ->> 'answer' = 'aplicada' and exists (select 1 from public.site_log where id = k));
  k2 := puerta.otro_guarda(c); j := puerta.manda(k2, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C9 el mismo id mandado por otra persona: no se acepta y no cambia nada', j ->> 'answer' = 'no_aplicada' and puerta.dice(format('select (person_id = %L and answer = ''aplicada'')::text from private.note_inbox where id = %L', c.g, k)) = 'true');
  k := gen_random_uuid(); perform puerta.como(c.g);
  begin execute 'select public.note_send($1, ''log'', null, now())' using k; e := 'entra'; exception when invalid_parameter_value then e := '22023'; when undefined_function then e := 'no existe'; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C9 sin datos no hay anotación (' || e || ')', e = '22023');
  k := gen_random_uuid(); j := puerta.manda(null, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C9 un visitante sin llave no entra', j ->> 'code' = '42501');

  -- ── C28: "Llegué" ──
  c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid();
  d := jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_entry', jsonb_build_object('id', k));
  j := puerta.manda(h.g, null, k, 'cover_arrive', d, '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'C28 sin llave del pánico: espera', j ->> 'answer' = 'espera' and not exists (select 1 from public.shift_events where shift_id = c.sh and event = 'cover_arrived'));
  k3 := gen_random_uuid(); j := puerta.manda(h.g, null, k3, 'cover_arrive', d || jsonb_build_object('p_ticket', h.tk, 'p_lat', 14.7, 'p_entry', jsonb_build_object('id', k3)), '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'C28 (C12 de "Aplicar") lejos: no aplicada, con el mensaje de hoy y sin alerta (' || coalesce(j ->> 'reason', '') || ')', j ->> 'answer' = 'no_aplicada' and length(j ->> 'reason') > 10
    and not exists (select 1 from public.alerts where company_id = c.co and kind = 'registro_no_guardado'));
  j := puerta.manda(h.g, null, k, 'cover_arrive', d || jsonb_build_object('p_ticket', h.tk), '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'C28 con ella: entra con la hora del toque', j ->> 'answer' = 'aplicada' and (select happened_at = now() - interval '5 minutes' from public.shift_events where shift_id = c.sh and event = 'cover_arrived'));
  c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid();
  insert into private.site_entry_qr (site_id, company_id, code) values (c.s, c.co, 'QRPUERTA' || upper(left(replace(c.s::text, '-', ''), 12)));
  update public.shifts set cancelled = true where id = c.sh;
  j := puerta.manda(h.g, null, k, 'cover_arrive', d || jsonb_build_object('p_shift', c.sh, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k, 'code', 'QRPUERTA' || upper(left(replace(c.s::text, '-', ''), 12)))), '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'C28 (C12 de "Aplicar") escaneó y el turno ya estaba cancelado: aplicada con su mensaje, no cuenta como llegada ni va a la lista (' || (j ->> 'answer') || ': ' || coalesce(j ->> 'reason', '') || ')', j ->> 'answer' = 'aplicada' and j ->> 'reason' like '%ya estaba cancelado%');
  e := '';
  for q in select format('%I.%I', n.nspname, x.relname) as t from pg_class x join pg_namespace n on n.oid = x.relnamespace where n.nspname in ('public', 'private') and x.relkind = 'r' loop
    execute format('select count(*) from %s t where to_jsonb(t)::text like %L', q.t, '%' || h.tk || '%') into n; if n > 0 then e := e || q.t || ' '; end if;
    execute format('select count(*) from %s t where to_jsonb(t)::text like %L', q.t, '%' || beto || '%') into n; if n > 0 then e := e || q.t || ' (cuaderno) '; end if;
  end loop;
  r := puerta.t(r, 'C28 ni la llave del pánico ni la del cuaderno quedan escritas en ninguna tabla (' || e || ')', e = '' and beto is not null);

  -- ── C24: la limpieza ──
  if to_regprocedure('private.note_cleanup()') is not null then
    c := latido.caso(); tel := gen_random_uuid(); perform puerta.llave(c.g, tel); perform puerta.llave(puerta.otro_guarda(c), tel); perform puerta.llave(puerta.otro_guarda(c), tel); perform puerta.llave(puerta.otro_guarda(c), tel);
    execute $x$ update private.note_keys k set closed_at = case o.n when 1 then now() - interval '31 days' when 2 then now() - interval '29 days' end, issued_at = case o.n when 3 then now() - interval '61 days' when 4 then now() - interval '59 days' else k.issued_at end
      from (select key_hash, row_number() over (order by key_hash) n from private.note_keys where phone_key = $1) o where o.key_hash = k.key_hash $x$ using tel;
    execute $x$ insert into private.note_inbox (id, person_id, company_id, kind, said_at, arrived_at, sure, answer, body, photo_bucket, photo_path)
      select gen_random_uuid(), $1, $2, v.k, now(), now() - v.hace, v.sure, v.a, '{"x":1}', 'photo_reports', $2 || '/' || $3 || '/' || v.k || '.jpg'
        from (values ('vieja', interval '91 days', true, 'no_aplicada'), ('nueva', '89 days', true, 'no_aplicada'), ('revisar', '400 days', false, 'por_revisar'), ('ok_segura', '91 days', true, 'aplicada'),
                     ('ok_dudosa', '91 days', false, 'aplicada'), ('ok_nueva', '89 days', true, 'aplicada'), ('usada', '91 days', true, 'no_aplicada')) v(k, hace, sure, a) $x$ using c.g, c.co, c.s;
    insert into public.site_log (id, company_id, site_id, category, body, happened_at, photo_path) values (gen_random_uuid(), c.co, c.s, 'incidente', 'Prueba', now(), c.co || '/' || c.s || '/usada.jpg');
  end if;
  r := puerta.t(r, 'C24 a los 90 días se borra la foto que ningún registro usa, aplicada o no, y ninguna otra', puerta.dice(format('select string_agg(split_part(path, ''/'', 3), '', '' order by path) from public.photo_cleanup_batch(500) where kind = ''note'' and path like %L', c.co || '%')) = 'ok_dudosa.jpg, ok_segura.jpg, vieja.jpg');
  if to_regprocedure('private.note_cleanup()') is not null then execute 'select private.note_cleanup()'; end if;
  r := puerta.t(r, 'C24 a los 90 días se vacía lo no aplicado ; lo aplicado con hora segura espera a que se borre su foto; lo demás se queda', puerta.dice(format('select string_agg(kind || case when body is null then '' vacía'' else '''' end, '', '' order by kind) from private.note_inbox where person_id = %L', c.g))
    = 'nueva, ok_dudosa, ok_nueva, ok_segura, revisar, usada vacía, vieja vacía');
  r := puerta.t(r, 'C24 las llaves, 30 días después de cerradas o vencidas', puerta.dice(format('select count(*) from private.note_keys where phone_key = %L', tel)) = '2');
  r := puerta.t(r, 'C24 la foto borrada queda marcada', puerta.dice(format('select public.photo_cleanup_done(''{}'', ''{}'', p_notes => array(select id from private.note_inbox where person_id = %L and kind in (''vieja'', ''ok_segura'', ''ok_dudosa'')))', c.g)) = '3'
    and puerta.dice(format('select count(*) from public.photo_cleanup_batch(500) where kind = ''note'' and path like %L', c.co || '%')) = '0');
  if to_regprocedure('private.note_cleanup()') is not null then execute 'select private.note_cleanup()'; end if;
  r := puerta.t(r, 'C24 y ya sin foto se borra lo aplicado con hora segura', puerta.dice(format('select string_agg(kind, '', '' order by kind) from private.note_inbox where person_id = %L and answer = ''aplicada''', c.g)) = 'ok_dudosa, ok_nueva');

  -- ── Lo que pide docs/disenos/la-app-sube-por-la-puerta.md. C8: la base guardó y la respuesta se perdió ──
  c := latido.caso(); perform puerta.modulos(c.co); k := gen_random_uuid(); d := jsonb_build_object('p_client_id', k, 'p_post_id', c.po, 'p_kind', 'delivery', 'p_items', '[]'::jsonb, 'p_orders_seen', true, '_label', 'Relevo');
  j := puerta.manda(c.g, null, k, 'handover', d, '5 minutes', puerta.contador('5 minutes')); j2 := puerta.manda(c.g, null, k, 'handover', d, '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'App C8 al repetir contesta lo mismo, con su detalle, y no queda dos veces (' || coalesce(j::text || ' / ' || j2::text, '') || ')', j ->> 'answer' = 'aplicada' and j = j2 and j ? 'result' and (select count(*) = 1 from public.post_handovers where client_id = k));

  -- ── C53: un registro no aceptado, y se pierde la respuesta ──
  k := gen_random_uuid(); d := jsonb_build_object('_damaged', true, '_site', c.s, '_label', 'Novedad');
  j := puerta.manda(c.g, null, k, 'log', d, '5 minutes'); j2 := puerta.manda(c.g, null, k, 'log', d, '5 minutes');
  r := puerta.t(r, 'App C53 al repetir sigue diciendo que se avisó, y el aviso es uno (' || coalesce(j2::text, '') || ')', j ->> 'answer' = 'no_aplicada' and j ->> 'told' = 'true' and j = j2 and (select count(*) = 1 from public.alerts where company_id = c.co and kind = 'registro_no_guardado'));

  -- ── C25: una llegada rechazada ──
  c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid(); k2 := gen_random_uuid();
  j := puerta.manda(h.g, null, k, 'cover_arrive', jsonb_build_object('p_shift', c.sh, 'p_lat', 14.7, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k)), '5 minutes', puerta.contador('5 minutes'));
  j2 := puerta.manda(h.g, null, k2, 'cover_photo', jsonb_build_object('path', concat_ws('/', c.co, c.s, k || '.jpg'), '_after', k, '_site', c.s), '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'App C25 la persona lee por qué, y queda con su hora y su foto (' || coalesce(j ->> 'reason', '') || ' / ' || coalesce(j2 ->> 'answer', '') || ' ' || coalesce(j2 ->> 'reason', '') || ')', j ->> 'answer' = 'no_aplicada' and length(j ->> 'reason') > 10
    and puerta.dice(format('select count(*) from private.note_inbox where id = %L and at = now() - interval ''5 minutes'' and body is not null', k)) = '1' and puerta.dice(format('select count(*) from private.note_inbox where photo_path like ''%%.jpg'' and after_id = %L and id = %L', k, k2)) = '1');

  -- ── C30: tenía abierto "Todavía no se guarda" desde la app vieja ──
  c := latido.caso(); k := gen_random_uuid(); perform puerta.como(c.g); perform public.report_rejected_op(k, c.s, 'log', 'Novedad', 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando', now() - interval '20 minutes', true); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  select count(*) into n from public.alerts where company_id = c.co and resolved_at is null and title like 'Todavía no se guarda%';
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k) || '{"_told": true}', '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'App C30 al entrar por la puerta se cierra solo (' || n || ')', j ->> 'answer' = 'aplicada' and n = 1 and not exists (select 1 from public.alerts where company_id = c.co and resolved_at is null and title like 'Todavía no se guarda%'));

  -- ── C46: un archivo dañado de un guarda con dos sitios ──
  c := latido.caso(); k := gen_random_uuid(); k2 := gen_random_uuid(); k3 := puerta.persona(c.co, 'supervisor', 'Mario');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (k2, c.co, 'Bodega', 14.6, -90.5, 100); insert into public.guard_sites (guard_id, site_id, company_id) values (c.g, k2, c.co); insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (k3, k2, c.co);
  j := puerta.manda(c.g, null, k, 'log', jsonb_build_object('_damaged', true, '_site', k2, '_label', 'Novedad'), '30 minutes', puerta.contador('30 minutes'));
  select title || ': ' || detail into e from public.alerts where company_id = c.co and kind = 'registro_no_guardado';
  r := puerta.t(r, 'App C46 sale con su clase y su hora (' || coalesce(e, 'no sale') || ')', e like 'No se guardó: Novedad%' and e like '%' || to_char((now() - interval '30 minutes') at time zone 'America/Guatemala', 'FMHH12:MI') || '%');
  e := ''; foreach p in array array[c.sup::text, k3::text] loop perform puerta.como(p::uuid); execute 'select count(*) from public.alerts where kind = ''registro_no_guardado''' into n; execute 'reset role'; perform set_config('request.jwt.claims', '{}', true); e := e || n || ' '; end loop;
  r := puerta.t(r, 'App C46 lo ve el supervisor de ese sitio y el del otro no (' || e || ')', e = '0 1 ');

  -- ── C63: un archivo dañado de cada clase ──
  for q in execute 'select kind, tells, roles from private.note_kinds() where not roles = array[''gate'']' loop
    c := latido.caso(); k := gen_random_uuid(); j := puerta.manda(c.g, null, k, q.kind, jsonb_build_object('_damaged', true, '_site', c.s, '_label', 'Registro'), '5 minutes');
    select count(*) into n from public.alerts where company_id = c.co;
    r := puerta.t(r, 'App C63 ' || q.kind || case when q.tells then ': avisa y lo dice' else ': no avisa a nadie y no dice que avisó' end || ' (' || coalesce(j::text, '') || ')', j ->> 'answer' = 'no_aplicada' and j ->> 'reason' = 'el archivo se dañó en el teléfono' and n = q.tells::int and (j ->> 'told' = 'true') = q.tells);
  end loop;

  -- ── C64: un registro no aceptado que no le avisa a nadie ──
  c := latido.caso(); k := gen_random_uuid(); k2 := puerta.otro_guarda(c, 'Eva'); delete from public.guard_sites where guard_id = k2;
  j := puerta.manda(k2, null, k, 'log', jsonb_build_object('_damaged', true, '_site', c.s, '_label', 'Novedad'), '5 minutes');
  r := puerta.t(r, 'App C64 si no hay a quién avisarle, la respuesta lo dice (' || coalesce(j::text, '') || ')', j ->> 'answer' = 'no_aplicada' and j ->> 'told' = 'false' and not exists (select 1 from public.alerts where company_id = c.co));

  -- ── C68: entra Ana mientras salía algo de Beto, con su dueño dicho ──
  c := latido.caso(); k := gen_random_uuid(); k2 := puerta.otro_guarda(c, 'Ana'); k3 := gen_random_uuid();
  j := puerta.manda(k2, null, k, 'log', puerta.novedad(c, k), '5 minutes', null, c.g);
  r := puerta.t(r, 'App C68 espera a su dueño y no escribe nada (' || coalesce(j::text, '') || ')', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k)) = '0' and not exists (select 1 from public.site_log where company_id = c.co and body = puerta.novedad(c, k) ->> 'p_body'));
  perform puerta.como(k2); execute 'select public.note_photo_open(p_id => $1, p_kind => ''patrol_photo'', p_data => ''{}'', p_said => now(), p_clock => null, p_key => null, p_owner => $2)' into j2 using k3, c.g; execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'App C68 su foto, igual (' || coalesce(j2::text, '') || ')', j2 ->> 'answer' = 'espera' and j2 ->> 'path' is null and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k3)) = '0');
  j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '5 minutes', null, c.g);
  r := puerta.t(r, 'App C68 y al volver él, entra a su nombre (' || coalesce(j::text, '') || ')', j ->> 'answer' = 'aplicada' and puerta.dice(format('select person_id from private.note_inbox where id = %L', k)) = c.g::text);

  -- ── C76: cada clase que lleva foto, sin su archivo en la base ──
  for q in execute 'select kind, tells, roles from private.note_kinds() where bucket is not null and not roles = array[''gate'']' loop
    c := latido.caso(); perform puerta.modulos(c.co); update public.sites set visitor_control = true where id = c.s; k := gen_random_uuid(); k2 := gen_random_uuid();
    if q.kind = 'report' then
      insert into public.photo_points (id, company_id, site_id, name) values (k2, c.co, c.s, 'Bodega');
      insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at) values (k, c.co, c.s, k2, 'scheduled', 'pending', now() - interval '30 minutes', now() + interval '30 minutes');
    end if;
    d := jsonb_build_object('path', concat_ws('/', c.co, c.s, k || '.jpg'), '_site', c.s, '_label', 'Foto', 'entry_id', k, 'p_log_id', k, 'p_verification_id', k, 'p_task', k, 'p_id', k2);
    j := puerta.manda(c.g, null, k2, q.kind, d, '20 minutes', puerta.contador('20 minutes')); j2 := puerta.manda(c.g, null, k2, q.kind, d, '20 minutes', puerta.contador('20 minutes'));
    select count(*) into n from public.alerts where company_id = c.co;
    r := puerta.t(r, 'App C76 ' || q.kind || ': no entra y dice por qué, igual al repetir, ' || case when q.tells then 'con un solo aviso' else 'sin aviso' end || ' (' || coalesce(j::text, '') || ')', j ->> 'answer' = 'no_aplicada' and j = j2
      and j ->> 'reason' like 'la foto%no llegó al sistema y ya no está en el teléfono%' and n = q.tells::int and not exists (select 1 from public.alerts where company_id = c.co and title not like 'No se guardó%'));
  end loop;
  begin perform private.note_do('gate_photo', jsonb_build_object('entry_id', k), now(), null, null, 'visitor_docs', 'no/está.jpg'); e := 'entró'; exception when others then e := sqlstate; end;
  r := puerta.t(r, 'App C76 gate_photo: la foto de la garita, igual (' || e || ')', e = 'FOTO1');
  -- Lo que ya había entrado sigue adentro: la visita sin foto, el inicio y la llegada.
  c := latido.caso(); perform puerta.modulos(c.co); update public.sites set visitor_control = true where id = c.s; k := gen_random_uuid(); k2 := gen_random_uuid();
  j := puerta.manda(c.g, null, k, 'entry', jsonb_build_object('p_id', k, 'p_site_id', c.s, 'p_data', '{"kind":"pedestrian","person_name":"Visita"}'::jsonb, '_label', 'Visita'), '20 minutes', puerta.contador('20 minutes'));
  j2 := puerta.manda(c.g, null, k2, 'photo', jsonb_build_object('entry_id', k, 'path', concat_ws('/', c.co, c.s, k || '.jpg'), '_after', k, '_site', c.s), '20 minutes', puerta.contador('20 minutes'));
  r := puerta.t(r, 'App C76 la visita entra y no queda con una foto que no existe (' || concat_ws(' ', j ->> 'answer', j2 ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and j2 ->> 'answer' = 'no_aplicada' and (select doc_photo_path is null from public.access_entries where id = k));
  k := gen_random_uuid(); k2 := gen_random_uuid(); d := puerta.inicio(c, k) || jsonb_build_object('p_photo_path', concat_ws('/', c.co, c.s, k || '.jpg'));
  j := puerta.manda(c.g, null, k, 'verification', d, '15 minutes', puerta.contador('15 minutes')); j2 := puerta.manda(c.g, null, k2, 'verif_photo', jsonb_build_object('path', d ->> 'p_photo_path', '_after', k, '_site', c.s), '15 minutes', puerta.contador('15 minutes'));
  r := puerta.t(r, 'App C76 el inicio sigue adentro (' || concat_ws(' ', j ->> 'answer', j2 ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and j2 ->> 'answer' = 'no_aplicada' and exists (select 1 from public.shift_verifications where client_id = k));
  c := latido.caso(); h := latido.va_en_camino(c); k := gen_random_uuid(); k2 := gen_random_uuid();
  j := puerta.manda(h.g, null, k, 'cover_arrive', jsonb_build_object('p_shift', c.sh, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, 'p_is_mocked', false, 'p_ticket', h.tk, 'p_entry', jsonb_build_object('id', k)), '5 minutes', puerta.contador('5 minutes'));
  j2 := puerta.manda(h.g, null, k2, 'cover_photo', jsonb_build_object('path', concat_ws('/', c.co, c.s, k || '.jpg'), '_after', k, '_site', c.s), '5 minutes', puerta.contador('5 minutes'));
  r := puerta.t(r, 'App C76 la llegada sigue adentro y a quien cubre se le dice (' || concat_ws(' ', j ->> 'answer', j2 ->> 'answer', j2 ->> 'reason') || ')', j ->> 'answer' = 'aplicada' and puerta.dice(format('select answer from private.note_inbox where id = %L', k)) = 'aplicada'
    and j2 ->> 'answer' = 'no_aplicada' and j2 ->> 'reason' = 'la foto de su llegada no llegó al sistema y ya no está en el teléfono. Su llegada sí quedó guardada. No tiene que hacer nada');

  raise exception E'\nINFORME qué contesta la puerta:%', r;
end $$;
