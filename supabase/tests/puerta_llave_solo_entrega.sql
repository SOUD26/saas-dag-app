-- La llave del cuaderno solo entrega (docs/disenos/la-puerta-del-cuaderno.md): casos C14, C15 y C31. Todo pasa en una transacción y se deshace al
-- final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
-- Cuántos renglones hay de esa empresa en cada tabla.
create function pg_temp.renglones(p_co uuid) returns text language plpgsql as $f$
declare q record; n int; res text := '';
begin
  for q in select format('%I.%I', n.nspname, c.relname) as t from pg_class c join pg_namespace n on n.oid = c.relnamespace join pg_attribute a on a.attrelid = c.oid and a.attname = 'company_id' and not a.attisdropped
            where n.nspname in ('public', 'private') and c.relkind = 'r' order by 1 loop
    execute format('select count(*) from %s where company_id = $1', q.t) into n using p_co; res := res || q.t || n || ' ';
  end loop;
  return res;
end $f$;
do $$
declare
  c latido.caso; o latido.caso; h latido.caso; r text := ''; e text; j jsonb; k uuid; k2 uuid; llave text; juan uuid; q record; n int; antes text; v text; pt uuid; tk uuid; d jsonb; vistas int := 0; ruta text; cliente uuid; otro uuid; juan2 uuid;
begin
  c := latido.caso(); juan := puerta.otro_guarda(c); llave := puerta.llave(c.g, c.k); perform puerta.modulos(c.co);

  -- ── C14: contra todas las funciones abiertas a visitantes, puesta en cada texto que reciban ──
  e := '';
  for q in select p.oid, p.proname, (select string_agg(coalesce(case format_type(a.t, null) when 'text' then quote_literal(llave) when 'uuid' then quote_literal(case when a.n like '%site%' then c.s when a.n like '%post%' then c.po else c.g end)
             when 'timestamp with time zone' then 'now()' when 'jsonb' then '''[]''' when 'boolean' then 'false' else '1' end || '::' || format_type(a.t, null), 'null'), ', ' order by a.i) from unnest(p.proargtypes::oid[], p.proargnames[1:p.pronargs]) with ordinality a(t, n, i)) as args
             from pg_proc p where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute') and p.prorettype <> 'trigger'::regtype and p.proname not in ('note_send', 'note_photo_open') loop
    antes := pg_temp.renglones(c.co); perform puerta.como(null); vistas := vistas + 1;
    begin execute format('select to_jsonb(x)::text from public.%I(%s) x', q.proname, q.args) into v; exception when others then v := null; end;
    execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    if pg_temp.renglones(c.co) <> antes then e := e || q.proname || ' escribe; '; end if;
    if v ~ (c.g || '|' || c.s || '|' || c.co || '|Beto|Casa') then e := e || q.proname || ' lee: ' || v || '; '; end if;
  end loop;
  r := puerta.t(r, 'C14 en ninguna de las ' || vistas || ' funciones abiertas a visitantes lee ni escribe (' || e || ')', e = '' and vistas >= 9 and llave is not null);
  e := '';
  for q in select format('%I.%I', n.nspname, x.relname) as t from pg_class x join pg_namespace n on n.oid = x.relnamespace where n.nspname in ('public', 'private', 'storage') and x.relkind in ('r', 'v', 'm') loop
    perform set_config('request.jwt.claims', json_build_object('role', 'anon', 'key', llave)::text, true); execute 'set local role anon';
    begin execute format('select count(*) from %s', q.t) into n; exception when others then n := 0; end;
    execute 'reset role'; if n > 0 and q.t not in ('public.countries', 'storage.buckets') then e := e || q.t || ' '; end if;
  end loop;
  perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C14 ni lee ninguna tabla (' || e || ')', e = '' and llave is not null);
  o := latido.caso(); h := latido.va_en_camino(o); v := puerta.llave(h.g, h.k); k := gen_random_uuid();
  j := puerta.manda(null, v, k, 'cover_delay', jsonb_build_object('p_id', k, 'p_shift', o.sh, 'p_eta', now() + interval '25 minutes', 'p_note', 'Tráfico'), '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C14 con la llave contesta solo si entró y por qué (' || j::text || ')', j ->> 'answer' = 'aplicada' and j - 'answer' - 'reason' = '{}');
  k := gen_random_uuid(); j := puerta.manda(c.g, null, k, 'log', puerta.novedad(c, k), '1 minute');
  r := puerta.t(r, 'C14 con la sesión devuelve además lo que contestó la función', j ->> 'result' = k::text);
  r := puerta.t(r, 'C14 y la sesión de quien llamó no cambia', puerta.dice('select current_setting(''request.jwt.claims'')') = '{}' and puerta.dice('select current_setting(''saas.note'', true)') = '');

  -- ── C15: cada llave, en su carril ──
  k := gen_random_uuid(); j := puerta.manda(null, c.tk, k, 'log', puerta.novedad(c, k), '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C15 la llave del pánico no entrega anotaciones', j ->> 'answer' = 'espera' and not exists (select 1 from public.site_log where id = k));
  k := gen_random_uuid(); perform puerta.como(null);
  begin perform public.trigger_panic_ticket(llave, k, c.s, c.po, 14.6, -90.5, now()); e := 'entra'; exception when others then e := sqlstate; end;
  begin j := public.guard_beat_ticket(llave, k, now(), 14.6, -90.5, 10::real, 80, false, '{}'::jsonb, false, c.k, '9', null, 'x', '10', null); e := e || coalesce(' ' || (j ->> 'stored'), ' nada'); exception when others then e := e || ' ' || sqlstate; end;
  execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  r := puerta.t(r, 'C15 la del cuaderno no pide auxilio ni late (' || e || ')', e not like '%entra%' and e not like '%true%' and not exists (select 1 from public.panic_events where id = k) and not exists (select 1 from public.guard_beats where id = k) and llave is not null);

  -- ── C31: guardar una foto ──
  k := gen_random_uuid(); k2 := gen_random_uuid(); ruta := c.co || '/' || c.s || '/' || k || '.jpg';
  d := jsonb_build_object('entry_id', k, 'path', ruta);
  j := puerta.pide_foto(null, llave, k2, 'photo', d, '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 la ruta de hoy: empresa, sitio e id (' || j::text || ')', j = jsonb_build_object('bucket', 'visitor_docs', 'path', ruta) and puerta.dice(format('select (answer is null)::text || photo_path from private.note_inbox where id = %L', k2)) = 'true' || ruta);
  r := puerta.t(r, 'C31 pedirla otra vez: la misma', puerta.pide_foto(null, llave, k2, 'photo', d, '1 minute', puerta.contador('1 minute')) = j);
  j := puerta.pide_foto(juan, null, gen_random_uuid(), 'photo', d, '1 minute');
  r := puerta.t(r, 'C31 otro no la ocupa, aunque el ingreso todavía no haya llegado', j ->> 'answer' = 'no_aplicada');
  k := gen_random_uuid(); perform puerta.como(juan); perform public.add_log_entry(k, c.s, null, 'incidente', 'De Juan', now()); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  j := puerta.pide_foto(null, llave, gen_random_uuid(), 'log_photo', jsonb_build_object('p_log_id', k, 'path', c.co || '/' || c.s || '/' || k || '.jpg'), '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 ni en el lugar de algo que hizo otro (' || coalesce(j ->> 'reason', '') || ')', j ->> 'answer' = 'no_aplicada');
  j := puerta.pide_foto(null, llave, gen_random_uuid(), 'photo', jsonb_build_object('path', o.co || '/' || o.s || '/' || gen_random_uuid() || '.jpg'), '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 ni en otra empresa', j ->> 'answer' = 'no_aplicada');
  j := puerta.pide_foto(null, llave, gen_random_uuid(), 'log', puerta.novedad(c, k), '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 lo que no lleva foto no se guarda', j ->> 'code' = '22023');
  -- La foto pedida lleva el id del pedido.
  pt := gen_random_uuid(); insert into public.photo_points (id, company_id, site_id, name) values (pt, c.co, c.s, 'Bodega');
  foreach v in array array['pendiente', 'vencida', 'hecha por Juan', 'hecha por él', 'pedida a Juan', 'cerrada'] loop
    delete from public.photo_tasks where site_id = c.s;
    tk := gen_random_uuid(); k := gen_random_uuid();
    insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at, done_by, guard_id, guard_chosen)
    values (tk, c.co, c.s, pt, 'scheduled', case when v like 'hecha%' then 'done' when v = 'vencida' then 'expired' when v = 'cerrada' then 'cannot_leave' else 'pending' end, now() - interval '30 minutes', now() + interval '30 minutes',
      case v when 'hecha por Juan' then juan when 'hecha por él' then c.g when 'cerrada' then juan end, case when v = 'pedida a Juan' then juan end, v = 'pedida a Juan');
    ruta := c.co || '/' || c.s || '/' || k || '.jpg';
    j := puerta.pide_foto(null, llave, k, 'report', jsonb_build_object('p_task', tk, 'path', c.co || '/' || c.s || '/' || tk || '.jpg'), '1 minute', puerta.contador('1 minute'));
    r := puerta.t(r, 'C31 foto pedida, ' || v || ': va con el id de la anotación', j ->> 'path' = ruta and j ->> 'bucket' = 'photo_reports');
  end loop;
  -- Beto y Juan contestan el mismo pedido de un cliente, y lo de Beto se queda a medias. El archivo de cada quien es el suyo.
  delete from public.photo_tasks where site_id = c.s; tk := gen_random_uuid(); k := gen_random_uuid(); k2 := gen_random_uuid(); cliente := puerta.persona(c.co, 'client', 'Ana'); otro := puerta.persona(c.co, 'client', 'Eva');
  insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at, requested_by) values (tk, c.co, c.s, pt, 'request', 'pending', now() - interval '30 minutes', now() + interval '30 minutes', cliente);
  d := jsonb_build_object('p_task', tk, 'path', c.co || '/' || c.s || '/' || tk || '.jpg', '_site', c.s);
  j := puerta.pide_foto(null, llave, k, 'report', d, '1 minute', puerta.contador('1 minute')); v := j ->> 'path'; insert into storage.objects (bucket_id, name) values ('photo_reports', coalesce(v, 'nada'));
  j := puerta.pide_foto(juan, null, k2, 'report', d, '1 minute'); ruta := j ->> 'path';
  r := puerta.t(r, 'C31 dos contestan el mismo pedido: cada foto en su archivo', v like '%' || k || '.jpg' and ruta like '%' || k2 || '.jpg');
  j := puerta.manda(juan, null, k2, 'report', d, '1 minute');
  r := puerta.t(r, 'C31 ... y mientras la de Juan no llegue, no se toma la de Beto por suya', j ->> 'answer' = 'no_aplicada' and j ->> 'reason' like 'la foto no llegó%' and (select status = 'pending' from public.photo_tasks where id = tk));
  k2 := gen_random_uuid(); j := puerta.pide_foto(juan, null, k2, 'report', d, '1 minute'); ruta := j ->> 'path'; insert into storage.objects (bucket_id, name) values ('photo_reports', coalesce(ruta, 'nada 2'));
  j := puerta.manda(juan, null, k2, 'report', d, '1 minute');
  r := puerta.t(r, 'C31 ... el pedido queda hecho con la de Juan', j ->> 'answer' = 'aplicada' and (select photo_path = ruta and done_by = juan from public.photo_tasks where id = tk));
  j := puerta.manda(null, llave, k, 'report', d, '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 ... y la de Beto entra después sin cambiar nada', j ->> 'answer' = 'aplicada' and (select photo_path = ruta and done_by = juan from public.photo_tasks where id = tk));
  e := ''; foreach juan2 in array array[cliente, otro] loop
    perform puerta.como(juan2); select count(*) into n from storage.objects o2 where o2.bucket_id = 'photo_reports' and o2.name like c.co || '%'; execute 'reset role'; perform set_config('request.jwt.claims', '{}', true); e := e || n || ' ';
  end loop;
  r := puerta.t(r, 'C31 ... quien la pidió ve esa y no la otra; otro cliente, ninguna (' || e || ')', e = '1 0 ');
  -- Mientras haya teléfonos sin la puerta, el mismo pedido se contesta por los dos caminos: Juan con la app de hoy (archivo con el id del pedido) y Beto por la puerta.
  foreach v in array array['primero la app de hoy', 'primero la puerta'] loop
    tk := gen_random_uuid(); k := gen_random_uuid(); ruta := c.co || '/' || c.s || '/' || tk || '.jpg';
    insert into public.photo_tasks (id, company_id, site_id, point_id, kind, status, notify_at, expires_at, requested_by) values (tk, c.co, c.s, pt, 'request', 'pending', now() - interval '30 minutes', now() + interval '30 minutes', cliente);
    d := jsonb_build_object('p_task', tk, 'path', ruta, '_site', c.s);
    j := puerta.pide_foto(null, llave, k, 'report', d, '1 minute', puerta.contador('1 minute')); insert into storage.objects (bucket_id, name) values ('photo_reports', ruta), ('photo_reports', coalesce(j ->> 'path', 'nada ' || k));
    if v = 'primero la puerta' then ruta := j ->> 'path'; j := puerta.manda(null, llave, k, 'report', d, '1 minute', puerta.contador('1 minute')); end if;
    perform puerta.como(juan); perform public.photo_submit(tk, null, null, null, now() - interval '1 minute'); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    if v = 'primero la app de hoy' then j := puerta.manda(null, llave, k, 'report', d, '1 minute', puerta.contador('1 minute')); end if;
    perform puerta.como(cliente); select count(*) into n from storage.objects o2 where o2.bucket_id = 'photo_reports' and (o2.name like '%' || tk || '.jpg' or o2.name like '%' || k || '.jpg'); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    r := puerta.t(r, 'C31 los dos caminos sobre el mismo pedido, ' || v || ': queda la primera, la otra no la cambia, y quien la pidió ve solo esa',
      j ->> 'answer' = 'aplicada' and n = 1 and (select status = 'done' and photo_path = ruta and done_by = case when v = 'primero la puerta' then c.g else juan end from public.photo_tasks where id = tk));
  end loop;

  -- La foto que no se acepta: el teléfono manda igual la anotación, y ahí queda escrito y avisado.
  k := gen_random_uuid(); perform puerta.como(juan); perform public.add_log_entry(k, c.s, null, 'incidente', 'De Juan', now()); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  d := jsonb_build_object('p_log_id', k, 'path', c.co || '/' || c.s || '/' || k || '.jpg', '_site', c.s, '_label', 'Foto'); k2 := gen_random_uuid();
  j := puerta.pide_foto(null, llave, k2, 'log_photo', d, '1 minute', puerta.contador('1 minute')); n := (select count(*) from public.alerts where company_id = c.co);
  j := j || jsonb_build_object('luego', puerta.manda(null, llave, k2, 'log_photo', d, '1 minute', puerta.contador('1 minute')) ->> 'answer'); perform puerta.manda(null, llave, k2, 'log_photo', d, '1 minute', puerta.contador('1 minute'));
  r := puerta.t(r, 'C31 la foto que no se acepta: al mandar la anotación queda escrito por qué, con un solo aviso', j ->> 'answer' = 'no_aplicada' and j ->> 'luego' = 'no_aplicada'
    and puerta.dice(format('select answer || (reason is not null)::text from private.note_inbox where id = %L', k2)) = 'no_aplicadatrue' and (select count(*) from public.alerts where company_id = c.co) = n + 1);
  -- Lo que quedará por revisar también sube su foto; lo que espera, no.
  k := gen_random_uuid(); k2 := gen_random_uuid(); perform puerta.llave(juan, c.k, '1 hour');
  j := puerta.pide_foto(null, llave, k2, 'photo', jsonb_build_object('entry_id', k, 'path', c.co || '/' || c.s || '/' || k || '.jpg'), '30 minutes', puerta.contador('30 minutes'));
  r := puerta.t(r, 'C31 después de que entró Juan: la foto sube y la anotación queda por revisar', j ? 'path' and puerta.manda(null, llave, k2, 'photo', jsonb_build_object('entry_id', k, 'path', c.co || '/' || c.s || '/' || k || '.jpg'), '30 minutes', puerta.contador('30 minutes')) ->> 'answer' = 'por_revisar');
  k2 := gen_random_uuid(); j := puerta.pide_foto(null, llave, k2, 'photo', jsonb_build_object('entry_id', k2, 'path', c.co || '/' || c.s || '/' || k2 || '.jpg'), '30 minutes');
  r := puerta.t(r, 'C31 sin reloj: espera, y no queda nada escrito', j ->> 'answer' = 'espera' and puerta.dice(format('select count(*) from private.note_inbox where id = %L', k2)) = '0');
  if llave is not null then execute $x$ insert into private.note_inbox (id, person_id, company_id, kind, said_at, key_hash) select gen_random_uuid(), $1, $2, 'log', now(), encode(extensions.digest($3, 'sha256'), 'hex') from generate_series(1, 1000) $x$ using c.g, c.co, llave; end if;
  k2 := gen_random_uuid(); j := puerta.pide_foto(null, llave, k2, 'photo', jsonb_build_object('entry_id', k2, 'path', c.co || '/' || c.s || '/' || k2 || '.jpg'), '2 hours', puerta.contador('2 hours'));
  r := puerta.t(r, 'C31 la foto gasta del tope de la llave', j ->> 'answer' = 'espera');

  raise exception E'\nINFORME la llave solo entrega:%', r;
end $$;
