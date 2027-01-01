-- Lo que va detrás de otra anotación, el cambio de puesto que se quedó atrás y la entrega que arma la base (docs/disenos/la-app-sube-por-la-puerta.md,
-- reglas base 3 y 33, R7 y R13): casos C15 a C17, C19, C21, C22, C36 a C41, C49, C50, C52, C56 a C62, C72 y C81.
-- Todo pasa en una transacción y se deshace al final. Esperado: todo "ok".
\ir replica/con_telefono.sql
\ir dos_conexiones/comun/latido.sql
\ir dos_conexiones/comun/puerta.sql
create type pg_temp.dia as (c latido.caso, porton uuid, bodega uuid, adm uuid, punto text);
-- Beto tiene turno en Garita y la recibió hace 40 minutos. En Portón y en Bodega no tiene turno.
create function pg_temp.dia() returns pg_temp.dia language plpgsql as $f$
declare d pg_temp.dia;
begin
  d.c := latido.caso(); d.porton := gen_random_uuid(); d.bodega := gen_random_uuid(); d.adm := puerta.persona((d.c).co, 'company_admin', 'Josselyn'); d.punto := 'DETRAS' || upper(left(replace(d.porton::text, '-', ''), 12));
  perform puerta.modulos((d.c).co); update public.sites set visitor_control = true where id = (d.c).s;
  insert into public.site_posts (id, company_id, site_id, name) values (d.porton, (d.c).co, (d.c).s, 'Portón'), (d.bodega, (d.c).co, (d.c).s, 'Bodega');
  insert into public.patrol_points (company_id, site_id, post_id, name, code) values ((d.c).co, (d.c).s, d.porton, 'Reja', d.punto);
  return d;
end $f$;
-- Los turnos cortos (menos de 1 hora, que la base no acepta) se arman a mano: así caben varios puestos en la hora de los toques.
create function pg_temp.turno(d pg_temp.dia, p_post uuid, p_desde interval, p_hasta interval, p_g uuid default null) returns uuid language plpgsql as $f$
declare v uuid := gen_random_uuid();
begin
  if p_desde - p_hasta < interval '1 hour' then perform set_config('session_replication_role', 'replica', true); end if;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (v, (d.c).co, (d.c).s, p_post, coalesce(p_g, (d.c).g), now() - p_desde, now() - p_hasta);
  perform set_config('session_replication_role', 'origin', true); return v;
end $f$;
create function pg_temp.mueve(p_from uuid, p_to uuid, p_id uuid, p_after uuid default null) returns jsonb language sql as $f$
  select jsonb_build_object('p_client_id', p_id, 'p_from_post', p_from, 'p_from_items', '[]'::jsonb, 'p_to_post', p_to, 'p_to_items', '[]'::jsonb, 'p_orders_seen', true, '_after', p_after, '_label', 'Cambio de puesto') $f$;
create function pg_temp.acta(p_post uuid, p_kind text, p_id uuid, p_after uuid default null) returns jsonb language sql as $f$
  select jsonb_build_object('p_client_id', p_id, 'p_post_id', p_post, 'p_kind', p_kind, 'p_items', '[]'::jsonb, 'p_orders_seen', true, '_after', p_after, '_label', 'Relevo') $f$;
create function pg_temp.ronda(d pg_temp.dia, p_id uuid, p_after uuid) returns jsonb language sql as $f$
  select jsonb_build_object('p_id', p_id, 'p_code', d.punto, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, '_after', p_after, '_site', (d.c).s, '_label', 'Ronda') $f$;
create function pg_temp.visita(d pg_temp.dia, p_id uuid) returns jsonb language sql as $f$
  select jsonb_build_object('p_id', p_id, 'p_site_id', (d.c).s, 'p_post_id', (d.c).po, 'p_data', jsonb_build_object('kind', 'vehicle', 'person_name', 'Luis', 'plate', 'P123ABC'), '_label', 'Visita') $f$;
-- El archivo de la foto de una visita, ya en el sistema.
create function pg_temp.foto(d pg_temp.dia, p_id uuid) returns void language sql as $f$ insert into storage.objects (bucket_id, name) values ('visitor_docs', concat_ws('/', (d.c).co, (d.c).s, p_id || '.jpg')) $f$;
create function pg_temp.manda(d pg_temp.dia, p_id uuid, p_kind text, p_data jsonb, p_hace interval) returns text language sql as $f$
  select coalesce(j ->> 'code', j ->> 'answer') from puerta.manda((d.c).g, null, p_id, p_kind, p_data, p_hace, puerta.contador(p_hace)) j $f$;
create function pg_temp.fila(p_id uuid) returns jsonb language plpgsql as $f$
declare j jsonb; begin execute 'select to_jsonb(n) from private.note_inbox n where n.id = $1' into j using p_id; return j; end $f$;
create function pg_temp.tiene(d pg_temp.dia, p_g uuid default null) returns text language sql as $f$
  select coalesce(string_agg(sp.name, ', ' order by sp.name), 'nada') from public.post_stays s join public.site_posts sp on sp.id = s.post_id where s.guard_id = coalesce(p_g, (d.c).g) and s.ended_at is null $f$;
create function pg_temp.entregas(d pg_temp.dia, p_post uuid) returns int language sql as $f$ select count(*)::int from public.post_handovers where post_id = p_post and actor_id = (d.c).g and kind = 'delivery' $f$;
create function pg_temp.avisos(d pg_temp.dia, p_de text default '%') returns int language sql as $f$ select count(*)::int from public.alerts where company_id = (d.c).co and kind = 'registro_no_guardado' and title like p_de $f$;
-- Lo quitan del sitio, o vuelve. Con el puesto a su nombre la base no lo deja quitar: aquí se arma a mano el caso de quien anotó cuando ya no era de ahí.
create function pg_temp.sitio(d pg_temp.dia, p_si boolean) returns void language plpgsql as $f$
begin perform set_config('session_replication_role', 'replica', true); update public.guard_sites set active = p_si where guard_id = (d.c).g; perform set_config('session_replication_role', 'origin', true); end $f$;
do $$
declare
  d pg_temp.dia; r text := ''; e text; e2 text; j jsonb; k uuid[]; n int; i int; ana uuid; l jsonb; v timestamptz;
begin
  -- ── C15: una visita por revisar con su foto, su salida y su ubicación ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 4); n := pg_temp.avisos(d); perform pg_temp.sitio(d, false);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'entry', pg_temp.visita(d, k[1]), '30 minutes'));
  perform pg_temp.sitio(d, true), pg_temp.foto(d, k[1]);
  e := concat_ws(' ', e, pg_temp.manda(d, k[2], 'photo', jsonb_build_object('entry_id', k[1], 'path', concat_ws('/', (d.c).co, (d.c).s, k[1] || '.jpg'), '_after', k[1]), '30 minutes'),
    pg_temp.manda(d, k[3], 'evidence', jsonb_build_object('p_id', k[3], 'p_kind', 'entry', 'p_ref_id', k[1], 'p_site_id', (d.c).s, 'p_lat', 14.6, 'p_lng', -90.5, 'p_accuracy_m', 10, '_after', k[1]), '30 minutes'),
    pg_temp.manda(d, k[4], 'exit', jsonb_build_object('p_id', k[1], '_after', k[1], '_site', (d.c).s, '_label', 'Salida'), '20 minutes'));
  l := puerta.lista((d.c).sup);
  r := puerta.t(r, 'C15 las cuatro quedan por revisar sin otro aviso (' || e || ')', e = 'por_revisar por_revisar por_revisar por_revisar' and pg_temp.avisos(d) = n);
  r := puerta.t(r, 'C15 la lista cuenta la visita y la salida, y nada más', l ?& array[k[1]::text, k[4]::text] and not l ?| array[k[2]::text, k[3]::text]);
  r := puerta.t(r, 'C15 y la salida dice qué va primero (' || coalesce(l -> k[4]::text ->> 'fix', '') || ')', l -> k[4]::text ->> 'fix' ~ '^Primero aplique su ingreso de las? .*M\. Si no puede entrar, la administración lo deja sin aplicar\.$' and l -> k[4]::text ->> 'why' is null);
  j := puerta.aplica((d.c).sup, k[4]);
  r := puerta.t(r, 'C38 aplicada antes que la suya: no entra y dice cuál va primero', j ->> 'answer' = 'por_revisar' and j ->> 'message' like 'Primero aplique su ingreso de %' and not exists (select 1 from public.access_entries where id = k[1]));
  j := puerta.aplica((d.c).sup, k[1]); e := concat_ws(' ', j ->> 'answer', pg_temp.fila(k[2]) ->> 'answer', pg_temp.fila(k[3]) ->> 'answer', pg_temp.fila(k[4]) ->> 'answer');
  r := puerta.t(r, 'C15 al aplicar la visita entran con ella su foto y su ubicación; la salida espera su toque (' || e || ')', e = 'aplicada aplicada aplicada por_revisar' and exists (select 1 from public.location_evidence where ref_id = k[1])
    and (select doc_photo_path like '%' || k[1] || '%' from public.access_entries where id = k[1]));
  j := puerta.aplica((d.c).sup, k[4]);
  r := puerta.t(r, 'C15 y después entra la salida, con su hora (' || coalesce(j ->> 'answer', '') || ')', j ->> 'answer' = 'aplicada' and (select exited_at = now() - interval '20 minutes' from public.access_entries where id = k[1]));

  -- ── Si el registro entra y lo que le cuelga no, no se queda escondido ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); perform pg_temp.sitio(d, false);
  perform pg_temp.manda(d, k[1], 'entry', pg_temp.visita(d, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'evidence', jsonb_build_object('p_id', k[2], 'p_kind', 'entry', 'p_ref_id', k[1], 'p_site_id', (d.c).s, 'p_lat', 'dañado', 'p_lng', -90.5, '_after', k[1]), '30 minutes');
  perform pg_temp.sitio(d, true); j := puerta.aplica((d.c).sup, k[1]); l := puerta.lista((d.c).sup);
  r := puerta.t(r, 'C58 la ubicación que no entró con su visita sale en la lista (' || concat_ws(' ', j ->> 'answer', j ->> 'message', pg_temp.fila(k[2]) ->> 'answer', pg_temp.fila(k[2]) ->> 'reason', l -> k[2]::text ->> 'why') || ')', j ->> 'answer' = 'aplicada' and l ? k[2]::text and not l ? k[1]::text);

  -- ── C16: una visita no aceptada ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); n := pg_temp.avisos(d);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'entry', '{"_damaged": true, "_label": "Visita"}'::jsonb || jsonb_build_object('_site', (d.c).s), '30 minutes'),
    pg_temp.manda(d, k[2], 'photo', jsonb_build_object('entry_id', k[1], 'path', concat_ws('/', (d.c).co, (d.c).s, k[1] || '.jpg'), '_after', k[1]), '30 minutes'));
  r := puerta.t(r, 'C16 su foto queda guardada con ella y suena un solo aviso (' || e || ')', e = 'no_aplicada no_aplicada' and pg_temp.avisos(d) = n + 1 and pg_temp.fila(k[2]) ->> 'after_id' = k[1]::text and pg_temp.fila(k[2]) ->> 'photo_path' is not null);

  -- ── C17: un cambio por revisar y una ronda del puesto nuevo ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 4); n := pg_temp.avisos(d);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '20 minutes'),
    pg_temp.manda(d, k[3], 'log', puerta.novedad(d.c, k[3]), '15 minutes'));
  r := puerta.t(r, 'C17 la ronda no se cuenta en el puesto viejo: queda detrás del cambio, y una novedad sí entra (' || e || ')', e = 'por_revisar por_revisar aplicada' and not exists (select 1 from public.patrol_scans where id = k[2]) and pg_temp.avisos(d) = n);
  l := puerta.lista((d.c).sup);
  r := puerta.t(r, 'C17 ... y dice de qué cambio depende (' || concat_ws(' ', l -> k[2]::text ->> 'why', l -> k[2]::text ->> 'fix') || ')', l -> k[2]::text ->> 'why' = 'Es una ronda de Portón, y su cambio a ese puesto no ha entrado.'
    and l -> k[2]::text ->> 'fix' ~ '^Primero resuelva el cambio de las? .*M: aplíquelo o, si no puede entrar, la administración lo deja sin aplicar\.$');

  -- ── C19: después se va. También se entrega Garita ──
  e := pg_temp.manda(d, k[4], 'handover', pg_temp.acta(d.porton, 'delivery', k[4], k[1]), '10 minutes');
  r := puerta.t(r, 'C19 se entrega Garita, una sola vez, con la hora del cambio, aunque la de Portón no entre (' || e || ')', e = 'por_revisar' and pg_temp.entregas(d, (d.c).po) = 1 and pg_temp.tiene(d) = 'nada'
    and (select happened_at = now() - interval '30 minutes' and client_id = k[1] from public.post_handovers where post_id = (d.c).po and kind = 'delivery'));
  e := pg_temp.manda(d, k[4], 'handover', pg_temp.acta(d.porton, 'delivery', k[4], k[1]), '10 minutes');
  r := puerta.t(r, 'C19 ... y si el teléfono la repite, nada cambia', e = 'por_revisar' and pg_temp.entregas(d, (d.c).po) = 1);

  -- ── C50: aplicar sin corregir la causa ──
  e := ''; foreach i in array array[1, 2, 4] loop e := e || coalesce(puerta.aplica((d.c).sup, k[i]) ->> 'answer', '') || ' '; end loop;
  r := puerta.t(r, 'C50 sin corregir la causa no entra nada, y la ronda sigue diciendo de qué depende (' || e || ')', e = 'por_revisar por_revisar por_revisar ' and puerta.aplica((d.c).sup, k[2]) ->> 'message' like 'Es una ronda de Portón%' and not exists (select 1 from public.patrol_scans where id = k[2]));

  -- ── C40: le cargan el turno de Portón y aplican todo ──
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '30 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '30 minutes', '-5 hours'); e := ''; foreach i in array array[1, 2, 4] loop j := puerta.aplica((d.c).sup, k[i]); e := e || coalesce(j ->> 'answer', '') || ' '; end loop;
  r := puerta.t(r, 'C40 entran el cambio, la ronda y la entrega, y Beto queda libre (' || e || coalesce(j ->> 'message', '') || ')', e = 'aplicada aplicada aplicada ' and pg_temp.tiene(d) = 'nada' and exists (select 1 from public.patrol_scans where id = k[2] and scanned_at = now() - interval '20 minutes'));
  r := puerta.t(r, 'C40 ... con su hora: Portón de hace 30 a hace 10 minutos, y Garita no se entrega dos veces', pg_temp.entregas(d, (d.c).po) = 1
    and (select since = now() - interval '30 minutes' and ended_at = now() - interval '10 minutes' from public.post_stays where post_id = d.porton and guard_id = (d.c).g)
    and not exists (select 1 from public.site_log where post_id = d.porton and body like '%ya lo tenía otro guarda%'));

  -- ── C52: lo mismo, con Ana ya en Portón ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); ana := puerta.otro_guarda(d.c, 'Ana');
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'handover', pg_temp.acta(d.porton, 'delivery', k[2], k[1]), '10 minutes'));
  perform pg_temp.turno(d, d.porton, '10 minutes', '-5 hours', ana); j := puerta.contador('8 minutes');
  perform puerta.como(ana); perform public.record_handover(gen_random_uuid(), d.porton, 'reception', '[]', null, null, null, true, null, null, now() - interval '8 minutes', null, j); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '30 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '30 minutes', '10 minutes');
  e := ''; for i in 1..2 loop j := puerta.aplica((d.c).sup, k[i]); e := e || coalesce(j ->> 'answer', '') || ' '; end loop;
  r := puerta.t(r, 'C52 entra lo de Beto y Ana no pierde nada (' || e || coalesce(j ->> 'message', '') || ')', e = 'aplicada aplicada ' and pg_temp.tiene(d, ana) = 'Portón' and pg_temp.tiene(d) = 'nada');

  -- ── C39 y C56: el cambio por revisar, Beto vuelve a Garita y la entrega ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 5);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '25 minutes'), pg_temp.manda(d, k[3], 'handover', pg_temp.acta((d.c).po, 'delivery', k[3], k[1]), '10 minutes'));
  r := puerta.t(r, 'C39 entrega Garita él mismo, una sola vez (' || e || ')', e = 'por_revisar por_revisar aplicada' and pg_temp.entregas(d, (d.c).po) = 1);
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '31 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '31 minutes', '-5 hours');
  j := puerta.aplica((d.c).sup, k[1]); l := puerta.aplica(d.adm, k[1]);
  r := puerta.t(r, 'C39 aunque le carguen el turno, ese cambio ya no entra y dice por qué (' || coalesce(j ->> 'message', '') || ')', j ->> 'answer' = 'por_revisar'
    and j ->> 'message' ~ '^Garita estuvo a nombre de Beto hasta las? .*M\. Ese cambio no puede entrar\. Lo que anotó después en Portón se puede aplicar cuando la administración deje sin aplicar este cambio\.$' and l ->> 'message' like '%cuando usted deje sin aplicar este cambio.' and pg_temp.tiene(d) = 'nada');
  r := puerta.t(r, 'C56 mientras tanto su ronda espera', puerta.aplica((d.c).sup, k[2]) ->> 'answer' = 'por_revisar');
  j := puerta.deja(d.adm, k[1], 'Estuvo en Garita'); l := puerta.lista((d.c).sup); e := concat_ws(' ', l -> k[2]::text ->> 'why', l -> k[2]::text ->> 'fix');
  r := puerta.t(r, 'C56 al dejarlo sin aplicar, la ronda queda suelta y lo dice (' || e || ')', j ->> 'answer' = 'sin_aplicar' and e ~ '^Su cambio a Portón de las? .*M se dejó sin aplicar\. Al aplicar esta ronda, cuenta en el puesto que el sistema le tenía a esa hora, o queda anotada sin contar\.$');
  j := puerta.aplica((d.c).sup, k[2]);
  r := puerta.t(r, 'C56 y al aplicarla la contesta su función (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and exists (select 1 from public.patrol_scans where id = k[2]));
  e := pg_temp.manda(d, k[4], 'patrol_scan', pg_temp.ronda(d, k[4], k[1]), '24 minutes');
  r := puerta.t(r, 'C59 la ronda que llega después de dejar el cambio: la contesta su función (' || e || ')', e = 'aplicada');

  -- ── C57: en vez de entregar, se va de Portón a Bodega y ese cambio sí entra ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 3);
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '20 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.bodega, '20 minutes', '-5 hours');
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '35 minutes'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '30 minutes'), pg_temp.manda(d, k[3], 'rotate', pg_temp.mueve(d.porton, d.bodega, k[3], k[1]), '20 minutes'));
  j := puerta.aplica((d.c).sup, k[1]);
  r := puerta.t(r, 'C57 el segundo entra y el primero ya no (' || e || ': ' || coalesce(j ->> 'message', '') || ')', e = 'por_revisar por_revisar aplicada' and pg_temp.tiene(d) = 'Bodega' and j ->> 'message' like 'Garita estuvo a nombre de Beto hasta%');
  perform puerta.deja(d.adm, k[1], 'Ya estaba en Bodega'); j := puerta.aplica((d.c).sup, k[2]);
  r := puerta.t(r, 'C57 dejarlo sin aplicar suelta su ronda, y Beto sigue en Bodega (' || coalesce(j ->> 'answer', '') || ')', j ->> 'answer' = 'aplicada' and pg_temp.tiene(d) = 'Bodega');

  -- ── C58: una visita que se dejó sin aplicar ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 3); perform pg_temp.sitio(d, false); perform pg_temp.manda(d, k[1], 'entry', pg_temp.visita(d, k[1]), '30 minutes'); perform pg_temp.sitio(d, true);
  perform pg_temp.foto(d, k[1]), pg_temp.manda(d, k[2], 'photo', jsonb_build_object('entry_id', k[1], 'path', concat_ws('/', (d.c).co, (d.c).s, k[1] || '.jpg'), '_after', k[1]), '30 minutes'), pg_temp.manda(d, k[3], 'exit', jsonb_build_object('p_id', k[1], '_after', k[1], '_site', (d.c).s, '_label', 'Salida'), '20 minutes');
  perform puerta.deja(d.adm, k[1], 'No era una visita'); l := puerta.lista((d.c).sup); j := puerta.aplica((d.c).sup, k[3]);
  r := puerta.t(r, 'C58 su salida la contesta su función, y su foto no sale suelta (' || concat_ws(' ', j ->> 'message', pg_temp.fila(k[3]) ->> 'code', l ? k[3]::text, l ? k[2]::text) || ')', j ->> 'answer' = 'por_revisar' and pg_temp.fila(k[3]) ->> 'code' <> 'after' and l ? k[3]::text and not l ? k[2]::text);
  j := puerta.aplica(d.adm, k[1]);
  r := puerta.t(r, 'C58 si después aplican la visita, su foto entra con ella (' || concat_ws(' ', j ->> 'answer', j ->> 'message', pg_temp.fila(k[2]) ->> 'answer', pg_temp.fila(k[2]) ->> 'reason') || ')', j ->> 'answer' = 'aplicada' and pg_temp.fila(k[2]) ->> 'answer' = 'aplicada');

  -- ── C60: dos cambios por revisar y tocan el segundo ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 3);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '35 minutes'), pg_temp.manda(d, k[2], 'rotate', pg_temp.mueve(d.porton, d.bodega, k[2], k[1]), '20 minutes'));
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '20 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.bodega, '20 minutes', '-5 hours'); j := puerta.aplica((d.c).sup, k[2]);
  r := puerta.t(r, 'C60 primero va el primero (' || e || ': ' || coalesce(j ->> 'message', '') || ')', e = 'por_revisar por_revisar' and j ->> 'message' ~ '^Primero aplique su cambio de las? ' and pg_temp.tiene(d) = 'Garita');
  perform puerta.deja(d.adm, k[1], 'No fue a Portón'); j := puerta.aplica((d.c).sup, k[2]);
  r := puerta.t(r, 'C60 al dejar ese sin aplicar, el segundo entra (' || coalesce(j ->> 'message', j ->> 'answer') || ')', j ->> 'answer' = 'aplicada' and pg_temp.tiene(d) = 'Bodega');

  -- ── C61: dos cambios por revisar y entrega Bodega ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 3);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '35 minutes'), pg_temp.manda(d, k[2], 'rotate', pg_temp.mueve(d.porton, d.bodega, k[2], k[1]), '20 minutes'), pg_temp.manda(d, k[3], 'handover', pg_temp.acta(d.bodega, 'delivery', k[3], k[2]), '10 minutes'));
  r := puerta.t(r, 'C61 la base entrega Garita, una sola vez y con la hora del primer cambio (' || e || ')', e = 'por_revisar por_revisar por_revisar' and pg_temp.tiene(d) = 'nada' and pg_temp.entregas(d, (d.c).po) = 1
    and (select happened_at = now() - interval '35 minutes' from public.post_handovers where post_id = (d.c).po and kind = 'delivery'));
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '35 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '35 minutes', '20 minutes'), pg_temp.turno(d, d.bodega, '20 minutes', '10 minutes');
  e := ''; for i in 1..3 loop j := puerta.aplica((d.c).sup, k[i]); e := e || coalesce(j ->> 'answer', '') || ' '; end loop;
  r := puerta.t(r, 'C61 aplicados los tres en orden, Beto queda libre (' || e || coalesce(j ->> 'message', '') || ')', e = 'aplicada aplicada aplicada ' and pg_temp.tiene(d) = 'nada' and pg_temp.entregas(d, (d.c).po) = 1);

  -- ── C49: la entrega que arma la base no se acepta ──
  for i in 1..2 loop
    d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); perform pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes');
    execute format($x$ create function pg_temp.no_entrega() returns trigger language plpgsql as $f$ begin if new.kind = 'delivery' and new.post_id = %L then raise exception 'falta la consigna' using errcode = %L; end if; return new; end $f$ $x$, (d.c).po, (array['22023', 'P0001'])[i]);
    -- El cambio ya había dado su propio aviso: el de la entrega no se confunde con él.
    perform puerta.como((d.c).g); perform public.report_rejected_op(k[1], (d.c).s, 'rotate', 'Cambio de puesto', 'prueba', now()); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
    create trigger no_entrega before insert on public.post_handovers for each row execute function pg_temp.no_entrega();
    e := pg_temp.manda(d, k[2], 'handover', pg_temp.acta(d.porton, 'delivery', k[2], k[1]), '10 minutes'); drop trigger no_entrega on public.post_handovers; drop function pg_temp.no_entrega();
    r := puerta.t(r, 'C49 la de Portón sigue su camino y al supervisor le sale la otra, con ' || (array['22023', 'P0001'])[i] || ' (' || e || ')', e = 'por_revisar' and pg_temp.avisos(d, 'No se guardó: Entrega del puesto anterior%') = 1 and pg_temp.avisos(d, 'No se guardó: Cambio de puesto%') = 1);
  end loop;

  -- ── C72: el cambio tenía "Todavía no se guarda" y quedó por revisar; entra la entrega que arma la base ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); perform pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes');
  perform puerta.como((d.c).g); perform public.report_rejected_op(k[1], (d.c).s, 'rotate', 'Cambio de puesto', 'el servidor no lo ha podido guardar; el teléfono lo sigue intentando', now() - interval '20 minutes', true); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  execute 'update private.note_inbox set told_failing = true, first_failed_at = now() - interval ''20 minutes'' where id = $1' using k[1];
  e := pg_temp.manda(d, k[2], 'handover', pg_temp.acta(d.porton, 'delivery', k[2], k[1]), '10 minutes');
  select count(*) into n from public.alerts where company_id = (d.c).co and resolved_at is null and title like 'Todavía no se guarda%';
  r := puerta.t(r, 'C72 Garita queda entregada y el aviso del cambio sigue abierto (' || e || ', abiertos ' || n || ')', e = 'por_revisar' and pg_temp.entregas(d, (d.c).po) = 1 and n = 1 and pg_temp.fila(k[1]) ->> 'told_failing' = 'true');

  -- ── C62: la entrega de Garita falla ──
  foreach e2 in array array['XX000', '55P03', '57014'] loop
    d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); perform pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'); n := pg_temp.avisos(d);
    execute format($x$ create function pg_temp.no_entrega() returns trigger language plpgsql as $f$ begin if new.kind = 'delivery' and new.post_id = %L then raise exception 'falló' using errcode = %L; end if; return new; end $f$ $x$, (d.c).po, e2);
    create trigger no_entrega before insert on public.post_handovers for each row execute function pg_temp.no_entrega();
    e := pg_temp.manda(d, k[2], 'handover', pg_temp.acta(d.porton, 'delivery', k[2], k[1]), '10 minutes'); drop trigger no_entrega on public.post_handovers; drop function pg_temp.no_entrega();
    r := puerta.t(r, 'C62 con ' || e2 || ' se repite y no queda nada a medias (' || e || ')', e = case when e2 = '57014' then '57014' else 'otra_vez' end and pg_temp.tiene(d) = 'Garita' and pg_temp.entregas(d, (d.c).po) = 0 and pg_temp.avisos(d) = n and (pg_temp.fila(k[2]) is null) = (e2 = '57014'));
    e := pg_temp.manda(d, k[2], 'handover', pg_temp.acta(d.porton, 'delivery', k[2], k[1]), '10 minutes');
    r := puerta.t(r, 'C62 ... y al repetir entra Garita una sola vez (' || e || ')', e = 'por_revisar' and pg_temp.entregas(d, (d.c).po) = 1 and pg_temp.tiene(d) = 'nada');
  end loop;

  -- ── C21 y C36: después de un inicio por revisar ──
  for i in 1..2 loop
    d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 4); delete from public.post_handovers where site_id = (d.c).s;
    insert into public.company_shift_rules (company_id, strict_start, strict_end) values ((d.c).co, i = 2, true) on conflict (company_id) do update set strict_start = excluded.strict_start;
    update public.sites set active = false where id = (d.c).s; e := pg_temp.manda(d, k[1], 'verification', puerta.inicio(d.c, k[1]), '30 minutes'); update public.sites set active = true where id = (d.c).s;
    e := concat_ws(' ', e, pg_temp.manda(d, k[2], 'log', puerta.novedad(d.c, k[2]), '28 minutes'), pg_temp.manda(d, k[3], 'handover', pg_temp.acta((d.c).po, 'reception', k[3], k[1]), '27 minutes'));
    r := puerta.t(r, 'C21 y C36 inicio por revisar, con el inicio estricto ' || case i when 1 then 'apagado: la novedad y la recepción entran' else 'encendido: la recepción no' end || ' (' || e || ')', e = 'por_revisar aplicada ' || case i when 1 then 'aplicada' else 'por_revisar' end);
  end loop;

  -- ── C37: un cambio rechazado en el momento, y después una ronda y una entrega ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 3);
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '3 seconds'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '2 seconds'), pg_temp.manda(d, k[3], 'handover', pg_temp.acta((d.c).po, 'delivery', k[3], k[1]), '1 second'));
  r := puerta.t(r, 'C37 las contesta su función; ninguna cae por arrastre (' || e || ')', e = 'no_aplicada aplicada aplicada' and pg_temp.tiene(d) = 'nada');

  -- ── C38: llega una mientras la de antes falla ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2);
  create function pg_temp.falla() returns trigger language plpgsql as $f$ begin raise exception 'falló' using errcode = 'XX000'; end $f$; create trigger falla before insert on public.post_handovers for each row execute function pg_temp.falla();
  update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '30 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '30 minutes', '-5 hours');
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '20 minutes')); drop trigger falla on public.post_handovers;
  e := concat_ws(' ', e, pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes'), pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '20 minutes'));
  r := puerta.t(r, 'C38 mientras la de antes falla, espera; cuando entra, entra (' || e || ')', e = 'otra_vez espera aplicada aplicada');

  -- ── C41: Garita ya se la recibió otro ──
  d := pg_temp.dia(); k[1] := gen_random_uuid(); ana := puerta.otro_guarda(d.c, 'Ana'); update public.shifts set starts_at = now() - interval '5 hours', ends_at = now() - interval '20 minutes' where id = (d.c).sh; perform pg_temp.turno(d, d.porton, '20 minutes', '-5 hours'), pg_temp.turno(d, (d.c).po, '20 minutes', '-5 hours', ana);
  j := puerta.contador('15 minutes'); perform puerta.como(ana); perform public.record_handover(gen_random_uuid(), (d.c).po, 'reception', '[]', null, null, null, true, null, null, now() - interval '15 minutes', null, j); execute 'reset role'; perform set_config('request.jwt.claims', '{}', true);
  e := pg_temp.manda(d, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '20 minutes');
  r := puerta.t(r, 'C41 el cambio que llega tarde entra, y Ana sigue en Garita (' || e || ')', e = 'aplicada' and pg_temp.tiene(d) = 'Portón' and pg_temp.tiene(d, ana) = 'Garita');

  -- ── C22: dice que va detrás de la de otra persona, o se muerde la cola ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 4); ana := puerta.otro_guarda(d.c, 'Ana');
  perform puerta.manda(ana, null, k[1], 'rotate', pg_temp.mueve((d.c).po, d.porton, k[1]), '30 minutes', puerta.contador('30 minutes'));
  e := concat_ws(' ', pg_temp.fila(k[1]) ->> 'answer', pg_temp.manda(d, k[2], 'patrol_scan', pg_temp.ronda(d, k[2], k[1]), '20 minutes'), pg_temp.manda(d, k[3], 'handover', pg_temp.acta((d.c).po, 'delivery', k[3], k[1]), '10 minutes'));
  r := puerta.t(r, 'C22 no lo sigue ni dice nada de ella (' || e || ')', e = 'por_revisar aplicada aplicada');
  d := pg_temp.dia(); perform pg_temp.manda(d, k[4], 'rotate', pg_temp.mueve(d.porton, d.bodega, k[4], k[4]), '30 minutes'); begin execute 'update private.note_inbox set after_id = id where id = $1' using k[4]; exception when undefined_column then null; end; k[1] := gen_random_uuid();
  e := pg_temp.manda(d, k[1], 'handover', pg_temp.acta(d.bodega, 'delivery', k[1], k[4]), '10 minutes');
  r := puerta.t(r, 'C22 una cadena que da vueltas se corta (' || e || ')', e = 'por_revisar' and pg_temp.tiene(d) = 'Garita');

  -- ── C81: "Aplicar" en algo cuya foto ya no está ──
  d := pg_temp.dia(); select array_agg(gen_random_uuid()) into k from generate_series(1, 2); delete from public.post_handovers where site_id = (d.c).s; update public.sites set active = false where id = (d.c).s;
  e := concat_ws(' ', pg_temp.manda(d, k[1], 'verification', puerta.inicio(d.c, k[1]) || jsonb_build_object('p_photo_path', concat_ws('/', (d.c).co, (d.c).s, k[1] || '.jpg')), '30 minutes'),
    pg_temp.manda(d, k[2], 'verif_photo', jsonb_build_object('p_verification_id', k[1], 'path', concat_ws('/', (d.c).co, (d.c).s, k[1] || '.jpg'), '_after', k[1], '_site', (d.c).s, '_label', 'Foto del inicio'), '30 minutes'));
  update public.sites set active = true where id = (d.c).s; j := puerta.aplica((d.c).sup, k[1]); l := puerta.lista((d.c).sup);
  r := puerta.t(r, 'C81 el inicio entra aunque su foto se haya perdido, y solo ella queda en la lista (' || concat_ws(' ', e, j ->> 'answer', pg_temp.fila(k[2]) ->> 'answer') || ')', e = 'por_revisar por_revisar' and j ->> 'answer' = 'aplicada'
    and exists (select 1 from public.shift_verifications where client_id = k[1]) and l ? k[2]::text and not l ? k[1]::text);
  r := puerta.t(r, 'C81 al supervisor le dice por qué no entra y a quién le toca (' || concat_ws(' ', l -> k[2]::text ->> 'why', l -> k[2]::text ->> 'fix') || ')',
    concat_ws(' ', l -> k[2]::text ->> 'why', l -> k[2]::text ->> 'fix') = 'La foto no llegó al sistema y ya no está en el teléfono. No se puede aplicar. La administración la deja sin aplicar.');
  j := puerta.aplica((d.c).sup, k[2]);
  r := puerta.t(r, 'C81 si igual la tocan, no entra y dice lo mismo (' || concat_ws(' ', j ->> 'answer', j ->> 'message') || ')', j ->> 'answer' = 'por_revisar' and j ->> 'message' like 'La foto no llegó al sistema%La administración la deja sin aplicar.');
  l := puerta.lista(d.adm); perform puerta.deja(d.adm, k[2], 'Se perdió');
  r := puerta.t(r, 'C81 administración lee que la deje sin aplicar, y al hacerlo sale de la lista (' || coalesce(l -> k[2]::text ->> 'fix', '') || ')', l -> k[2]::text ->> 'fix' = 'Déjela sin aplicar.' and not puerta.lista(d.adm) ? k[2]::text);

  raise exception E'\nINFORME lo que va detrás de otra:%', r;
end $$;
