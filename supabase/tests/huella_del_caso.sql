-- ¿Cambió algo en este caso? La contesta public.alert_case_stamp (docs/disenos/el-caso-abierto-no-se-pide-solo.md, C25 y C26).
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes son los de hecho_antes_y_despues.sql: se leen de ahí, no se copian.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio

create function pg_temp.t(r text, nombre text, cond boolean, sale text default null) returns text language sql as $f$
  select r || E'\n' || nombre || case when not coalesce(cond, false) and sale is not null then ' [' || sale || ']' else '' end || ': '
         || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.pasos(variadic p text[]) returns void language plpgsql as $f$
declare x text; e text; k int := coalesce((select max(n) from prueba.pasos), 0);
begin
  foreach x in array p loop perform prueba.haz(x); end loop;
  select string_agg(orden || ' → ' || contesta, ' / ') into e from prueba.pasos where n > k and contesta like 'ERROR%';
  if e is not null then raise exception 'Un paso falló: %', e; end if;
end $f$;
-- La alerta de esa procedencia, también para las órdenes que van con la sesión de alguien que no lee alertas.
create function prueba.de(p text) returns uuid language sql stable security definer as $f$ select id from public.alerts where source = p limit 1 $f$;
-- La huella con la sesión y los permisos de esa persona. "nada" = vacío.
create function pg_temp.huella(quien text, al uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform prueba.como(quien);
  set local role authenticated;
  v := public.alert_case_stamp(al);
  reset role;
  perform prueba.como(null);
  return coalesce(v, 'nada');
end $f$;
-- Un cambio, y a quiénes les cambió la huella (administración, supervisor, monitoreo).
create function pg_temp.cambia(al uuid, paso text) returns text language plpgsql as $f$
declare antes text[]; r text; p text; i int := 0;
begin
  foreach p in array array['adm', 'sup', 'mon'] loop antes := antes || pg_temp.huella(p, al); end loop;
  perform pg_temp.pasos(paso);
  foreach p in array array['adm', 'sup', 'mon'] loop
    i := i + 1;
    if pg_temp.huella(p, al) <> antes[i] then r := concat_ws(' ', r, p); end if;
  end loop;
  return coalesce(r, 'nadie');
end $f$;

do $$
declare
  r text := ''; al uuid; v text; q text; x record; otra uuid := md5('otra empresa')::uuid; afuera uuid := md5('admin de otra empresa')::uuid;
  todos constant text := 'adm sup mon';
begin
  perform prueba.mundo();

  -- ═════ Un pánico, de que nace a que se decide la consecuencia ═════
  perform pg_temp.pasos('g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())',
    'reloj: select private.panic_finish_tick()');
  select id into al from public.alerts where source = 'panic';
  r := pg_temp.t(r, 'C25 quien ve el pánico recibe su huella', pg_temp.huella('adm', al) ~ '^[0-9a-f]{32}$' and pg_temp.huella('sup', al) ~ '^[0-9a-f]{32}$'
    and pg_temp.huella('mon', al) ~ '^[0-9a-f]{32}$', pg_temp.huella('adm', al));
  r := pg_temp.t(r, 'C25 preguntar otra vez sin que nada cambie da la misma', pg_temp.huella('adm', al) = pg_temp.huella('adm', al));

  foreach q in array array[
    'datos: update public.alerts set title = title, severity = severity where source = ''panic''|la alerta se reescribe igual',
    'datos: update public.panic_events set pos_lat = 14.61, pos_lng = -90.51, pos_accuracy_m = 9, pos_at = now()|quien pidió ayuda se mueve',
    'datos: update public.panic_events set last_call_at = now(), call_rounds = 3|el sistema vuelve a llamar por teléfono',
    'adm: select public.alert_mark_seen(prueba.de(''panic''))|alguien marca "leído"',
    'reloj: select private.alert_ladder_tick()|pasa el reloj de la escalera y no toca nada'] loop
    v := pg_temp.cambia(al, split_part(q, '|', 1));
    r := pg_temp.t(r, 'C25 no cambia para nadie: ' || split_part(q, '|', 2), v = 'nadie', v);
  end loop;

  foreach q in array array[
    -- La fila de la alerta sola: ni las funciones de la huella ni las otras tablas traen este dato, así que nada más lo delata.
    'datos: update public.alerts set cover_eta = now() + interval ''25 minutes'' where source = ''panic''|solo cambia la hora de llegada de quien cubre',
    'datos: update public.push_outbox set tries = 3, last_error = ''sin señal'' where kind = ''panic'' and user_id = prueba.u(''sup'')|un aviso no se pudo entregar',
    'g1: select public.panic_sms_report(prueba.u(''sos''), 1, 2, now(), 1, 0, 0, 1)|la cuenta de SMS que manda el teléfono',
    'datos: update public.panic_events set sms_told_at = now() + interval ''1 minute''|la hora de esa cuenta',
    'mon: select public.alert_respond(prueba.de(''panic''), ''text'', ''¿Está bien?'')|monitoreo escribe',
    'sup: select public.alert_respond(prueba.de(''panic''), ''ack'')|alguien responde',
    'datos: insert into public.alert_case_events (company_id, alert_id, site_id, kind, actor_name, actor_role) select company_id, id, site_id, ''peer_coming'', ''Guarda Dos'', ''guard'' from public.alerts where source = ''panic''|entra una línea a la historia',
    'sup: select public.case_close(prueba.de(''panic''), ''fault'', ''other'', ''nota'')|el supervisor reporta una posible falta',
    'adm: select public.case_close(prueba.de(''panic''), ''fault'', ''other'', ''nota'')|la administración decide que fue falta',
    'adm: select public.case_consequence_set(prueba.de(''panic''), ''verbal'', ''Se habló con el guarda'', null, null, 40)|se decide la consecuencia'] loop
    begin
      v := pg_temp.cambia(al, split_part(q, '|', 1));
    exception when others then v := sqlerrm; end;
    r := pg_temp.t(r, 'C25 cambia para los tres: ' || split_part(q, '|', 2), v = todos, v);
  end loop;
  -- La consecuencia la leen administración y supervisor; monitoreo no la ve en su expediente.
  v := pg_temp.cambia(al, 'datos: update public.case_consequences set state = ''signed'', answered_at = now()');
  r := pg_temp.t(r, 'C25 el guarda firma la consecuencia: les cambia a quienes la ven', v like 'adm sup%', v);

  -- ═════ Una alerta de presencia abierta: solo cambia cuando vuelve a sonar, y cuando el guarda contesta ═════
  perform pg_temp.pasos('llave: g1', 'calla: g1 21', 'reloj: select private.presence_tick()');
  select id into al from public.alerts where source = 'presence';
  begin
    v := pg_temp.cambia(al, 'g1: select public.alert_reply(prueba.de(''presence''), ''Ya volví'', prueba.n(''dice1''))');
  exception when others then v := sqlerrm; end;
  r := pg_temp.t(r, 'C25 el guarda escribe: cambia para los tres', v = todos, v);
  v := pg_temp.cambia(al, 'reloj: select private.presence_tick()');
  r := pg_temp.t(r, 'C25 presencia abierta, el reloj pasa otra vez sin novedad: no cambia', al is not null and v = 'nadie', v);
  v := pg_temp.cambia(al, 'datos: insert into public.push_outbox (user_id, company_id, kind, title, body, data, dedupe_key, subject_id)
    select prueba.u(''sup''), a.company_id, ''alert'', a.title, '''', jsonb_build_object(''ring'', 9), ''prueba-vuelve-a-sonar'', a.id from public.alerts a where a.source = ''presence''');
  r := pg_temp.t(r, 'C25 presencia abierta, la alarma vuelve a sonar: cambia para los tres', v = todos, v);
  -- Lo que la tarjeta lee de otra tabla (alert_card.call_max): la fila de la alerta sigue igual.
  v := pg_temp.cambia(al, 'datos: update public.alert_rules set call_max_min = call_max_min - 1 where kind = (select private.alert_kind(a) from public.alerts a where a.source = ''presence'')');
  r := pg_temp.t(r, 'C25 cambia hasta cuánto se puede esperar por llamada: cambia para los tres', v = todos, v);
  v := pg_temp.cambia(al, 'g1: ' || prueba.late_llave('g1', 'latido-vuelve', 20));
  r := pg_temp.t(r, 'C25 el teléfono vuelve ("¿Qué pasó?"): cambia para los tres', v = todos, v);
  if exists (select 1 from public.alert_returns where alert_id = al) then
    v := pg_temp.cambia(al, 'datos: update public.alert_returns set guard_answered_at = now(), guard_reason = ''sin_cobertura'', guard_note = ''No había señal''');
    r := pg_temp.t(r, 'C25 el guarda contesta qué pasó: cambia para los tres', v = todos, v);
  else
    r := pg_temp.t(r, 'C25 el guarda contesta qué pasó: cambia para los tres', false, 'no nació la pregunta');
  end if;

  -- ═════ Quién la puede pedir ═════
  insert into public.companies (id, name) values (otra, 'Empresa Dos');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (prueba.n('afuera'), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'afuera@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email) values (prueba.u('afuera'), otra, 'company_admin', 'Administración Dos', 'afuera@prueba.invalid');
  for x in select a.id, a.source from public.alerts a loop
    r := pg_temp.t(r, 'C26 administración de otra empresa recibe vacío (' || x.source || ')', pg_temp.huella('afuera', x.id) = 'nada');
    r := pg_temp.t(r, 'C26 residente del cliente, sin permiso, recibe vacío (' || x.source || ')', pg_temp.huella('res', x.id) = 'nada');
  end loop;
  r := pg_temp.t(r, 'C26 una alerta que no existe: vacío', pg_temp.huella('adm', gen_random_uuid()) = 'nada');
  r := pg_temp.t(r, 'C26 sin sesión no se puede pedir', not has_function_privilege('anon', 'public.alert_case_stamp(uuid)', 'execute')
    and has_function_privilege('authenticated', 'public.alert_case_stamp(uuid)', 'execute'));
  r := pg_temp.t(r, 'C26 corre con los permisos de quien pregunta y solo lee', (select not prosecdef and provolatile = 's' from pg_proc where oid = 'public.alert_case_stamp(uuid)'::regprocedure));

  raise exception E'\nINFORME:%', r;
end $$;
