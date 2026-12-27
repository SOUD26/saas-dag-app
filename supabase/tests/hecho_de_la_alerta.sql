-- Qué hecho es una alerta se guarda como dato (docs/disenos/que-hecho-es-una-alerta.md, casos C2, C3, C15 a C24, C29, C39, C40 y C43).
-- C14 y C41 necesitan dos conexiones: dos_conexiones/mismo_aviso_a_la_vez.sh y dos_conexiones/hecho_con_la_tabla_ocupada.sh.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
--   · El sitio de prueba y las órdenes son los de hecho_antes_y_despues.sql: se leen de ahí, no se copian.
--   · Las funciones de antes del cambio se leen de la migración vieja que las creó; nadie las escribe a mano.
--   · El llenado de las alertas ya guardadas es el pedazo de la migración, tal cual, corrido sobre la tabla como estaba antes.
\ir replica/con_telefono.sql
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\set llenado `sed -n '/^-- >>> LLENADO/,/^-- <<< LLENADO/p' supabase/migrations/*_que_hecho_es_una_alerta.sql`
-- La columna vacía la agrega el paso 1 (*_el_hecho_se_escribe.sql); aquí se vuelve a poner antes de llenarla.
select set_config('prueba.llenado', 'alter table public.alerts add column kind text;' || :'llenado', false);
-- Cómo contestaban antes cuatro de las funciones que miraban el título: la última definición anterior a este cambio.
\set antes `bash supabase/tests/dos_conexiones/comun/antes_del_hecho.sh private.entry_alert private.case_post_empty private.alert_kind private.alert_once private.case_needs_guard`
-- El llenado compara con la tabla de hechos como estaba ese día: se lee de su migración y se vuelve a poner. Lo que cambió después
-- (con qué regla va cada una, cuáles avisan una sola vez) lo cuida escalera_de_alertas.sql.
\set hechos `sed -n '/^insert into private.alert_kinds/,/;$/p' supabase/migrations/*_el_hecho_se_escribe.sql | sed 's/^insert into private.alert_kinds/insert into prueba.hechos_de_ese_dia/'`
create table prueba.hechos_de_ese_dia (kind text primary key, rule text, post_empty boolean, needs_guard boolean, phone_grant boolean, once boolean, on_way boolean, saved_only boolean, title text)
  with (autovacuum_enabled = false);
:hechos
select set_config('prueba.antes', :'antes' || $q$; alter table private.alert_kinds add column once boolean;
  update private.alert_kinds k set rule = h.rule, post_empty = h.post_empty, needs_guard = h.needs_guard, phone_grant = h.phone_grant, once = h.once,
         on_way = h.on_way, saved_only = h.saved_only from prueba.hechos_de_ese_dia h where h.kind = k.kind;$q$, false);
-- Cada título que existe, con su procedencia y su hecho (la misma lista que usan las pruebas de la app).
\set lista `cat test/fixtures/hecho_de_la_alerta_hechos.tsv`
create table prueba.titulos with (autovacuum_enabled = false) as
select x[1] as source, x[2] as title, x[3] as kind, x[4]::boolean as cover, x[5]::boolean as cover_nosite, x[6]::boolean as phone, n::int as n
  from (select string_to_array(l, E'\t') as x, n from regexp_split_to_table(:'lista', E'\n') with ordinality t(l, n) where n > 1 and l <> '') y;

create function pg_temp.t(r text, nombre text, cond boolean, sale text default null) returns text language sql as $f$
  select r || E'\n' || nombre || case when not coalesce(cond, false) and sale is not null then ' [' || sale || ']' else '' end || ': '
         || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.al(p_titulo text) returns public.alerts language sql stable as $f$
  select a from public.alerts a where a.title like p_titulo order by a.created_at desc, a.id limit 1 $f$;
-- El hecho y el título de una alerta, para mirarlos juntos.
create function pg_temp.dice(p uuid) returns text language sql stable as $f$ select kind || ' · ' || title || ' · ' || severity from public.alerts where id = p $f$;
create function pg_temp.pasos(variadic p text[]) returns text language plpgsql as $f$
declare x text; e text;
begin
  foreach x in array p loop perform prueba.haz(x); end loop;
  select string_agg(orden || ' → ' || contesta, ' / ') into e from prueba.pasos where contesta like 'ERROR%';
  if e is not null then raise exception 'Un paso falló: %', e; end if;
  return null;
end $f$;
create function pg_temp.avisos() returns bigint language sql stable as $f$ select count(*) from public.push_outbox $f$;
-- Todo lo que contesta la base sobre una alerta, sin el texto del título.
create function pg_temp.contesta(p uuid) returns jsonb language sql stable as $f$
  select prueba.preguntas(a)::jsonb || jsonb_build_object('dato', private.alert_kind_card(a)) from public.alerts a where a.id = p $f$;

do $$
declare
  r text := ''; a public.alerts; b public.alerts; k private.alert_kinds; x record; q text; v text; w text; z text; n bigint; m bigint; id1 uuid; id2 uuid;
  emp uuid := prueba.u('empresa'); s uuid := prueba.u('garita-sitio'); p uuid := prueba.u('garita');
  se_va constant text[] := array['g1: ' || prueba.late('b1', 'lejos'), 'pasa: 4', 'g1: ' || prueba.late('b2', 'lejos'), 'pasa: 4', 'g1: ' || prueba.late('b3', 'lejos'),
    'pasa: 4', 'g1: ' || prueba.late('b4', 'lejos'), 'reloj: select private.relief_tick()'];
begin
  perform prueba.mundo();

  -- ═════ Al nacer ═════
  begin
    create function private.zz_nueva(p_co uuid) returns void language plpgsql as $f$
    begin insert into public.alerts (company_id, source, source_id, severity, title) values (p_co, 'other', gen_random_uuid(), 'red', 'Algo nuevo'); end $f$;
    begin perform private.zz_nueva(emp); v := 'entró'; w := '';
    exception when others then get stacked diagnostics v = returned_sqlstate, w = pg_exception_context, z = column_name; end;
    r := pg_temp.t(r, 'C2 una función nueva que no dice qué hecho es: la base la rechaza, y el error dice qué falta y qué función fue',
      v = '23502' and z = 'kind' and w like '%private.zz_nueva%', v || ' ' || w);
    foreach q in array array['un_hecho_que_no_existe', null] loop
      begin perform private.alert_open(q, emp, 'other', gen_random_uuid(), 'red', 'Algo nuevo'); v := 'entró';
      exception when others then get stacked diagnostics v = returned_sqlstate, w = message_text; end;
      r := pg_temp.t(r, 'C2 un hecho que no está en la tabla (' || coalesce(q, 'ninguno') || '): no nace, y el mensaje dice cuál',
        v = '23514' and w like '%private.alert_kinds. Dice: ' || coalesce(q, 'ninguno'), v || ' ' || w);
    end loop;
    r := pg_temp.t(r, 'C2 después de esos intentos no quedó ninguna alerta', not exists (select 1 from public.alerts));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    v := 'g1: select public.report_rejected_op(prueba.n(''o1''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), false)';
    perform pg_temp.pasos(v); n := pg_temp.avisos(); a := pg_temp.al('%');
    perform pg_temp.pasos(v, 'pasa: 3', v);
    r := pg_temp.t(r, 'C3 el teléfono manda tres veces el mismo aviso: queda una sola alerta y nadie oye dos',
      n > 0 and pg_temp.avisos() = n and (select count(*) from public.alerts) = 1 and pg_temp.dice(a.id) like 'registro_no_guardado · No se guardó: %', n || ' avisos, después ' || pg_temp.avisos());
    a := pg_temp.al('%');
    -- Directo a la dueña: repetido no hace nada; y quien necesita saberlo recibe el error de siempre.
    select count(*) into m from private.alert_open('registro_no_guardado', emp, a.source, a.source_id, 'red', 'Otro título', p_site_id => s);
    r := pg_temp.t(r, 'C3 la dueña recibe el mismo aviso: no crea otra, no toca la que está y no devuelve nada',
      m = 0 and pg_temp.avisos() = n and to_jsonb(pg_temp.al('%')) = to_jsonb(a));
    begin perform private.alert_open('registro_no_guardado', emp, a.source, a.source_id, 'red', 'Otro título', p_repeat_fails => true); v := 'entró';
    exception when unique_violation then get stacked diagnostics v = constraint_name; end;
    r := pg_temp.t(r, 'C3 donde repetir el aviso es un error, sigue siendo el mismo error', v = 'alerts_source_uq', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Cambia de hecho ═════
  begin
    select o.id into id1 from private.alert_open('no_inicio_turno', emp, 'late_start', prueba.u('turno1'), 'orange', 'El guarda no ha iniciado su turno', 'Garita', s, p, prueba.u('g1')) o;
    v := pg_temp.dice(id1);
    select count(*) into m from private.alert_open('puesto_sin_guarda', emp, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'Garita sola', s, p, prueba.u('g1'));
    r := pg_temp.t(r, 'C15 la naranja del puesto recibe la roja: es la misma alerta, y el hecho cambió junto con el título y el color',
      v = 'no_inicio_turno · El guarda no ha iniciado su turno · orange' and m = 0 and (select count(*) from public.alerts) = 1
      and pg_temp.dice(id1) = 'puesto_sin_guarda · Puesto sin guarda · red', v || ' → ' || pg_temp.dice(id1));
    -- Un aviso más leve se suma sin cambiar lo que la alerta dice.
    perform private.alert_open('relevo_no_llego', emp, 'relief', gen_random_uuid(), 'orange', 'El relevo no llegó', 'Garita', s, p, prueba.u('g1'));
    r := pg_temp.t(r, 'C15 después llega uno más leve: el hecho y el título se quedan', pg_temp.dice(id1) = 'puesto_sin_guarda · Puesto sin guarda · red', pg_temp.dice(id1));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    -- El turno del guarda terminó hace rato y el relevo no llega: él sigue ahí; después se va (no queda nadie en el sitio), y después vuelve.
    perform pg_temp.pasos('datos: update public.shifts set ends_at = now() - interval ''1 minute'' where id = prueba.u(''turno1'')', 'pasa: 20',
      'g1: ' || prueba.late('b0'), 'reloj: select private.relief_tick()');
    select a2.id into id1 from public.alerts a2 where a2.source = 'relief' order by a2.created_at limit 1; v := pg_temp.dice(id1);
    perform pg_temp.pasos(variadic se_va); w := pg_temp.dice(id1);
    perform pg_temp.pasos('pasa: 1', 'g1: ' || prueba.late('b5'), 'pasa: 3', 'g1: ' || prueba.late('b6'), 'pasa: 3', 'g1: ' || prueba.late('b7'), 'reloj: select private.relief_tick()');
    r := pg_temp.t(r, 'C16 el guarda se queda, se va y vuelve: el hecho acompaña al título en los tres pasos de la misma alerta',
      v like 'relevo_no_llego · El relevo no llegó · %' and w = 'sitio_sin_guarda · Puesto sin guarda · red' and pg_temp.dice(id1) like 'relevo_%lleg% · El relevo no llegó%',
      concat_ws(' → ', v, w, pg_temp.dice(id1)));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  foreach q in array array['expired', 'cannot'] loop
    begin
      perform pg_temp.pasos('datos: insert into public.photo_points (id, company_id, site_id, name) values (prueba.u(''foto-punto''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''Portón de foto'')',
        'sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''foto-punto''), null, null, ''nota'', null, 5)');
      a := pg_temp.al('Foto pedida%');
      if q = 'expired' then perform pg_temp.pasos('pasa: 6', 'reloj: select private.photo_tick()');
      else perform pg_temp.pasos('g1: select public.photo_cannot_leave(prueba.tarea(), ''nota'')'); end if;
      r := pg_temp.t(r, 'C17 la foto pedida ' || case q when 'expired' then 'se queda sin respuesta' else 'no se pudo tomar' end || ': la misma alerta cambia de hecho y de título',
        a.kind = 'foto_pedida' and pg_temp.dice(a.id) = case q when 'expired' then 'foto_sin_respuesta · Solicitud de foto sin respuesta: Portón de foto · orange'
          else 'foto_no_tomada · El guarda no pudo tomar la foto: Portón de foto · orange' end, a.kind || ' → ' || pg_temp.dice(a.id));
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  begin
    perform pg_temp.pasos('g1: select public.report_rejected_op(prueba.n(''o1''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''error'', now(), true)');
    a := pg_temp.al('%'); v := pg_temp.dice(a.id);
    perform pg_temp.pasos('pasa: 5', 'g1: select public.report_rejected_op(prueba.n(''o1''), prueba.u(''garita-sitio''), ''log'', ''Novedad'', ''sin motivo'', now(), false)');
    r := pg_temp.t(r, 'C18 "Todavía no se guarda" pasa a "No se guardó": cambia el hecho y sigue siendo la misma alerta',
      v like 'registro_reintentando · Todavía no se guarda: %' and pg_temp.dice(a.id) like 'registro_no_guardado · No se guardó: %' and (select count(*) from public.alerts) = 1, v || ' → ' || pg_temp.dice(a.id));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos('datos: insert into public.patrol_points (id, company_id, site_id, name, code) values (prueba.u(''punto-a''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''Punto A'', ''PRUEBAPUNTORONDAA1'')',
      'adm: select (public.save_patrol_settings(prueba.u(''garita-sitio''), ''{"enabled":true,"method":"qr","every_minutes":30,"window_minutes":10}'')).enabled as x',
      'pasa: 31', 'g1: ' || prueba.late('b1'), 'reloj: select private.patrol_tick()', 'pasa: 16', 'g1: ' || prueba.late('b2'), 'reloj: select private.patrol_tick()');
    a := pg_temp.al('Ronda%'); v := pg_temp.dice(a.id);
    perform pg_temp.pasos('pasa: 20', 'g1: ' || prueba.late('b3'), 'reloj: select private.patrol_tick()', 'pasa: 16', 'g1: ' || prueba.late('b4'), 'reloj: select private.patrol_tick()');
    r := pg_temp.t(r, 'C19 la ronda no hecha se repite: pasa a "Rondas seguidas" sin abrir otra',
      v like 'ronda_no_hecha · Ronda no hecha%' and pg_temp.dice(a.id) like 'rondas_seguidas · Rondas seguidas sin hacer (2)% · red'
      and (select count(*) from public.alerts where source = 'round') = 1, coalesce(v, 'nada') || ' → ' || coalesce(pg_temp.dice(a.id), 'nada'));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Ya guardadas ═════
  select string_agg(t.source || ' · ' || t.title || ': ' || t.kind || ' o ' || coalesce(c.j ->> 'kind', 'nada'), ', ') into v
    from prueba.titulos t cross join lateral (select private.alert_kind_card(jsonb_populate_record(null::public.alerts, jsonb_build_object('source', t.source, 'title', t.title, 'kind', t.kind, 'site_id', s))) as j,
      private.alert_kind_card(jsonb_populate_record(null::public.alerts, jsonb_build_object('source', t.source, 'title', t.title, 'kind', t.kind))) as sin) c
   where (c.j - 'since') is distinct from jsonb_build_object('kind', t.kind, 'needs_cover', t.cover, 'phone_grant', t.phone) or (c.sin ->> 'needs_cover')::boolean is distinct from t.cover_nosite;
  r := pg_temp.t(r, 'La lista con que se prueba la app dice lo que contesta la base (' || (select count(*) from prueba.titulos) || ' títulos)', v is null and (select count(*) from prueba.titulos) > 80, v);
  select string_agg(k2.kind, ', ') into v from private.alert_kinds k2 where not exists (select 1 from prueba.titulos t where t.kind = k2.kind);
  -- "sitio_sin_guarda" lleva el mismo título que "puesto_sin_guarda" (lo decide private.site_unguarded): por el título no se distinguen.
  -- Los cuatro del caso propio de una persona (docs/disenos/de-quien-es-la-falta.md) nacieron después que la app con que se compara esta lista, y ya
  -- resueltos: no hay un antes que mirar ni se ofrece cubrir. Los prueba supabase/tests/de_quien_es_la_falta.sql.
  r := pg_temp.t(r, 'La lista tiene todos los hechos de la tabla que se distinguen por su título',
    (select count(*) from unnest(string_to_array(v, ', ')) q(k) where q.k not in ('sitio_sin_guarda', 'ausencia_por_decidir', 'no_recibio_puesto', 'entrego_sin_relevo', 'salida_por_decidir')) = 0
    and v like '%sitio_sin_guarda%', v);

  -- La app instalada solo conoce "puesto_sin_guarda": con el nombre nuevo el administrador perdía a quién llamar y "Conversación del caso".
  select private.alert_kind_card(jsonb_populate_record(null::public.alerts, f || '{"kind": "sitio_sin_guarda"}'))
         || jsonb_build_object('igual', private.alert_kind_card(jsonb_populate_record(null::public.alerts, f || '{"kind": "puesto_sin_guarda"}'))) into v
    from (select jsonb_build_object('source', 'relief', 'title', 'Puesto sin guarda', 'site_id', s) as f) q;
  r := pg_temp.t(r, 'C129 sin ningún guarda en el sitio la app recibe lo mismo que con un puesto sin guarda',
    v::jsonb - 'igual' = v::jsonb -> 'igual' and v::jsonb ->> 'kind' = 'puesto_sin_guarda' and (v::jsonb ->> 'needs_cover')::boolean, v);
  select string_agg(k2.kind, ', ') into v from private.alert_kinds k2 where k2.saved_only;
  for k in select * from private.alert_kinds k2 where k2.saved_only loop
    begin perform private.alert_open(k.kind, emp, 'other', gen_random_uuid(), 'red', 'Algo'); v := replace(v, k.kind, k.kind || ' ENTRÓ');
    exception when check_violation then null; end;
  end loop;
  r := pg_temp.t(r, 'C23 una alerta nueva no puede usar los hechos que solo valen para las ya guardadas (' || v || ')', v <> '' and v not like '%ENTRÓ%');
  begin
    select o.id into id1 from private.alert_open('otro_telefono', emp, 'other', gen_random_uuid(), 'orange', 'Guarda en otro teléfono', 'x', s) o;
    begin perform private.alert_fact(id1, 'otro', 'Algo'); v := 'cambió'; exception when check_violation then v := 'no'; end;
    r := pg_temp.t(r, 'C23 una alerta abierta tampoco puede pasar a uno de esos', v = 'no' and pg_temp.dice(id1) like 'otro_telefono ·%');
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- La tabla como estaba antes del cambio: sin el dato, y con las funciones que miraban el título.
  begin
    create temp table hoy (id uuid primary key, source text, title text, kind text, contesta jsonb, fila jsonb);
    perform set_config('session_replication_role', 'replica', true);
    insert into public.alerts (id, company_id, site_id, guard_id, source, source_id, severity, title, detail, kind, created_at, case_state, resolved_at, closed_at, case_no)
    select md5('vieja' || e || t.n)::uuid, emp, s, prueba.u('g1'), t.source, md5('llave' || e || t.n)::uuid, (array['red', 'orange', 'yellow'])[1 + t.n % 3], t.title, 'detalle ' || t.n, t.kind,
           now() - make_interval(hours => t.n), e, case when e = 'closed' then now() end, case when e = 'closed' then now() end, case when e <> 'open' then t.n * 2 + (e = 'closed')::int end
      from prueba.titulos t, unnest(array['open', 'escalated', 'closed']) e
     where (t.source, t.title) not in (('late_start', 'Falta un guarda en el puesto'), ('relief', 'El guarda no ha iniciado su turno'));
    perform set_config('session_replication_role', 'origin', true);
    execute 'alter table public.alerts drop column kind cascade';
    execute current_setting('prueba.antes');
    execute 'insert into hoy (id, source, title, contesta, fila) select a.id, a.source, a.title, jsonb_build_object(''regla'', private.alert_kind(a), ''vacío'', private.case_post_empty(a),
      ''falta'', private.case_needs_guard(a), ''llegada'', private.entry_alert(a)), to_jsonb(a) from public.alerts a';
    select count(*) into n from hoy;
    select sum(c) into m from (select count(*) c from public.push_outbox union all select count(*) from public.alert_messages union all select count(*) from public.audit_log
      union all select count(*) from public.alert_case_events union all select count(*) from private.alarm_rings union all select count(*) from public.alert_merged union all select count(*) from public.app_errors) y;
    v := (select n_tup_upd || '/' || n_tup_del from pg_stat_xact_user_tables where relid = 'public.alerts'::regclass);
    execute current_setting('prueba.llenado');
    r := pg_temp.t(r, 'C20 ' || n || ' alertas guardadas, abiertas, con administración y cerradas: ninguna cambia de título, color, estado, número ni fecha',
      n > 240 and not exists (select 1 from public.alerts a2 full join hoy h using (id) where to_jsonb(a2) - 'kind' is distinct from h.fila));
    select string_agg(distinct h.source || ' · ' || h.title || ': ' || (to_jsonb(a2) ->> 'kind') || ' y debía ser ' || t.kind, ', ') into w
      from hoy h join public.alerts a2 using (id) join prueba.titulos t on t.source = h.source and t.title = h.title where to_jsonb(a2) ->> 'kind' is distinct from t.kind;
    r := pg_temp.t(r, 'C20 cada una queda con su hecho', w is null, w);
    r := pg_temp.t(r, 'C21 llenarlas no le suena a nadie, no escribe en ningún historial y no cambia fila por fila lo que miran los teléfonos abiertos',
      m = (select sum(c) from (select count(*) c from public.push_outbox union all select count(*) from public.alert_messages union all select count(*) from public.audit_log
        union all select count(*) from public.alert_case_events union all select count(*) from private.alarm_rings union all select count(*) from public.alert_merged union all select count(*) from public.app_errors) y)
      and v = (select n_tup_upd || '/' || n_tup_del from pg_stat_xact_user_tables where relid = 'public.alerts'::regclass));
    execute 'select count(*) from public.alerts a join private.alert_kinds k on k.kind = a.kind where k.saved_only' into n;
    r := pg_temp.t(r, 'C22 las que tienen un título que ya nadie escribe quedan como viejas de su procedencia (' || n || ')',
      n = 3 * (select count(*) from prueba.titulos where title = 'Un título viejo que ya nadie escribe') and n > 0, n::text);
    r := pg_temp.t(r, 'C20 desde ahora la columna es obligatoria, sin valor de fábrica y solo acepta hechos de la tabla',
      exists (select 1 from pg_attribute c where c.attrelid = 'public.alerts'::regclass and c.attname = 'kind' and c.attnotnull and not c.atthasdef)
      and exists (select 1 from pg_constraint c where c.conrelid = 'public.alerts'::regclass and c.conname = 'alerts_kind_fkey' and c.convalidated));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- C24: lo mismo, contestado por las funciones de hoy (con el dato) y las de antes (con el título), puestas a la vez en otro lugar.
  begin
    create schema antes;
    execute regexp_replace(current_setting('prueba.antes'), 'private\.(entry_alert|case_post_empty|alert_kind|case_needs_guard)\M', 'antes.\1', 'g');
    execute $q$create temp table difieren as select t.source, t.title, d.que, d.hoy, d.dato
      from prueba.titulos t cross join lateral (select jsonb_populate_record(null::public.alerts, jsonb_build_object('source', t.source, 'title', t.title, 'kind', t.kind)) as a) f
      cross join lateral (values ('regla', antes.alert_kind(f.a), private.alert_kind(f.a)), ('vacío', antes.case_post_empty(f.a)::text, private.case_post_empty(f.a)::text),
        ('falta', antes.case_needs_guard(f.a)::text, private.case_needs_guard(f.a)::text),
        ('llegada', antes.entry_alert(f.a)::text, private.entry_alert(f.a)::text)) d(que, hoy, dato) where d.hoy is distinct from d.dato$q$;
    execute $q$select string_agg(source || ' · ' || title || ' · ' || que || ': ' || hoy || ' y con el dato ' || dato, E'\n   ' order by source, title, que) from difieren$q$ into v;
    execute $q$select count(*), count(*) filter (where que <> 'regla') from difieren$q$ into n, m;
    -- Seis cruces, y los dos que detienen la migración si existieran.
    r := pg_temp.t(r, 'C24 cada pregunta, con cada título en su procedencia: solo difieren los cruces entre el inicio de turno y el relevo, y solo en la regla', n = 8 and m = 0 and v like all (array[
      '%late_start · Puesto sin guarda · regla: no_inicio_turno y con el dato puesto_sin_guarda%', '%late_start · El relevo no llegó · regla: no_inicio_turno y con el dato relevo_no_llego%',
      '%late_start · El relevo no llegó (1 hora sin decisión) · regla: no_inicio_turno y con el dato relevo_no_llego%', '%late_start · No entregó el puesto · regla: no_inicio_turno y con el dato puesto_no_entregado%',
      '%relief · El puesto sigue sin guarda% · regla: relevo_no_llego y con el dato puesto_sigue_sin_guarda%', '%relief · El relevo no llegó (30 min)% · regla: relevo_no_llego y con el dato puesto_sigue_sin_guarda%',
      '%late_start · Falta un guarda en el puesto · regla%', '%relief · El guarda no ha iniciado su turno · regla%']), v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- C40: una sola que contestaría distinto detiene todo.
  for x in select * from (values ('late_start', 'Falta un guarda en el puesto', 'closed'), ('relief', 'El guarda no ha iniciado su turno', 'open'),
      ('other', 'Puesto sin guarda', 'closed'), ('presence', 'Puesto sin guarda', 'open'), ('photo', 'Dijo que cubría y no ha llegado', 'open')) c(source, title, estado) loop
    begin
      perform set_config('session_replication_role', 'replica', true);
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, kind, case_state) values
        (emp, s, 'presence', gen_random_uuid(), 'red', 'Sin señales del guarda', 'sin_senales', 'open');
      insert into public.alerts (company_id, site_id, source, source_id, severity, title, kind, case_state) values (emp, s, x.source, gen_random_uuid(), 'red', x.title, 'otro', x.estado) returning id into id1;
      perform set_config('session_replication_role', 'origin', true);
      execute 'alter table public.alerts drop column kind cascade'; execute current_setting('prueba.antes');
      begin execute current_setting('prueba.llenado'); v := 'siguió';
      exception when raise_exception then get stacked diagnostics v = message_text; end;
      r := pg_temp.t(r, 'C40 una alerta ' || x.source || ' "' || x.title || '" (' || x.estado || ') contestaría distinto: se detiene, dice cuál y en qué pregunta, y no queda nada a medias',
        v like 'No se cambió nada: la alerta ' || id1 || ' (' || x.source || ') contesta distinto a "%": hoy %, con el dato %'
        and not exists (select 1 from pg_attribute c where c.attrelid = 'public.alerts'::regclass and c.attname = 'kind' and not c.attisdropped), v);
      raise exception using errcode = 'P0F02';
    exception when sqlstate 'P0F02' then null; end;
  end loop;

  -- ═════ El título no manda ═════
  -- Dos veces lo mismo con cada hecho: una con su título y otra con el título cambiado a mano apenas nace. Pasan los relojes tres veces,
  -- el supervisor dice "voy" y el administrador la cierra. Quitando el título, tiene que salir lo mismo.
  n := 0; w := '';
  for x in select distinct on (t.kind) t.*, kk.on_way from prueba.titulos t join private.alert_kinds kk on kk.kind = t.kind where not kk.saved_only and t.source <> 'panic' order by t.kind, t.n loop
    v := null; z := null;
    foreach q in array array[x.title, 'Zz cambiado a mano'] loop
      begin
        select o.id into id1 from private.alert_open(x.kind, emp, x.source, prueba.n('la-del-caso'), 'orange', x.title, 'detalle', s, p, prueba.u('g1')) o;
        update public.alerts set title = q where id = id1;
        perform pg_temp.pasos('mon: select public.monitor_start()');
        z := pg_temp.contesta(id1)::text;
        for i in 1..3 loop
          perform prueba.haz('pasa: 9'); perform prueba.haz('g1: ' || prueba.late('t' || i));
          perform prueba.haz(o) from prueba.relojes() o;
          if i = 2 then perform prueba.haz('sup: select public.alert_respond(''' || id1 || '''::uuid, ''on_way'')'); end if;
        end loop;
        z := z || E'\n' || pg_temp.contesta(id1)::text;
        perform prueba.haz('adm: select public.case_close(''' || id1 || '''::uuid, ''justified'', null, ''nota'')');
        z := z || E'\n' || (select string_agg(l, E'\n' order by l collate "C") from regexp_split_to_table(replace(replace(replace(prueba.foto(), x.title, 'TÍTULO'), 'Zz cambiado a mano', 'TÍTULO'), id1::text, 'ESTA'), E'\n') l);
        z := regexp_replace(z, 'cruce: \w+ o ', '', 'g');  -- así escribe esa pregunta el sitio de prueba cuando reconoce el título
        raise exception using errcode = 'P0F02';
      exception when sqlstate 'P0F02' then null; end;
      if v is null then v := z; end if;
    end loop;
    n := n + 1;
    if v is distinct from z then
      w := w || ', ' || x.kind || ': ' || (select string_agg(left(coalesce('antes ' || y1.l, 'ahora ' || y2.l), 260), ' // ') from
        (select l, row_number() over (partition by l) i from regexp_split_to_table(v, E'\n') l) y1 full join (select l, row_number() over (partition by l) i from regexp_split_to_table(z, E'\n') l) y2 using (l, i) where y1.l is null or y2.l is null);
    end if;
  end loop;
  r := pg_temp.t(r, 'C29 con el título cambiado a mano, cada uno de los ' || n || ' hechos sube, repite, admite "voy", sugiere falta, se cierra y suena a los mismos', n > 50 and w = '', ltrim(w, ', '));

  -- ═════ Permisos ═════
  begin
    insert into public.companies (id, name) values (prueba.n('otra-empresa'), 'Empresa Dos');
    insert into public.sites (id, company_id, name, lat, lng, status) values (prueba.n('otro-sitio'), prueba.u('otra-empresa'), 'Sitio Ajeno', 14.6, -90.5, 'approved');
    for x in select distinct on (t.kind) t.* from prueba.titulos t join private.alert_kinds kk on kk.kind = t.kind where not kk.saved_only order by t.kind, t.n loop
      perform private.alert_open(x.kind, emp, x.source, gen_random_uuid(), 'orange', x.title, 'detalle', s, null, prueba.u('g1'));
    end loop;
    select o.id into id2 from private.alert_open('sin_senales', prueba.u('otra-empresa'), 'presence', gen_random_uuid(), 'red', 'Sin señales del guarda', 'x', prueba.u('otro-sitio')) o;
    foreach q in array array['adm', 'sup', 'mon', 'g1'] loop
      perform prueba.como(q); execute 'set local role authenticated';
      begin
        select count(*), count(*) filter (where c ->> 'kind' is null or c -> 'needs_cover' is null or c -> 'phone_grant' is null), count(*) filter (where a2.company_id <> emp) into n, m, w
          from (select a3.company_id, public.alert_card(a3) as c from public.alerts a3) a2; v := 'bien';
      exception when others then v := sqlstate || ' ' || sqlerrm; end;
      execute 'reset role'; perform prueba.como(null);
      r := pg_temp.t(r, 'C39 ' || q || ' abre sus alertas con su sesión: cada tarjeta trae el hecho y ninguna contesta "permiso denegado"', v = 'bien' and m = 0 and (n > 0 or q = 'g1'), v || ', ' || n || ' alertas, ' || m || ' sin el dato');
      r := pg_temp.t(r, 'C43 ' || q || ' no ve las alertas de otra empresa, ni su hecho', w = '0', w);
    end loop;
    a := pg_temp.al('Guarda en otro teléfono');
    foreach q in array array['adm', 'sup', 'mon', 'g1', 'dueño'] loop
      v := '';
      foreach w in array array[
          format('insert into public.alerts (company_id, source, source_id, severity, title, kind) values (%L, ''other'', gen_random_uuid(), ''red'', ''Inventada'', ''sin_senales'')', emp),
          format('update public.alerts set kind = ''sin_senales'' where id = %L', a.id), 'select count(*) from private.alert_kinds',
          format('select private.alert_open(''sin_senales'', %L, ''other'', gen_random_uuid(), ''red'', ''Inventada'')', emp), format('select private.alert_fact(%L, ''sin_senales'', ''Inventado'')', a.id)] loop
        perform prueba.como(q); execute 'set local role authenticated';
        begin execute w; get diagnostics n = row_count; if n > 0 then v := v || ' ENTRÓ: ' || left(w, 60); end if; exception when insufficient_privilege then null; end;
        execute 'reset role'; perform prueba.como(null);
      end loop;
      r := pg_temp.t(r, 'C43 ' || q || ' no puede crear una alerta directo, cambiarle el hecho ni leer o usar lo de adentro', v = '' and (select kind from public.alerts where id = a.id) = 'otro_telefono', v);
    end loop;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
