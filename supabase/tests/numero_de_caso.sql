-- El número de caso se da al final de la acción y en un solo lugar (docs/disenos/numero-de-caso.md: C1 a C11, C13, C14, C16 a C21,
-- C24, C25, C28, C32 y C35) y no se repite en una empresa (docs/disenos/numero-de-caso-no-es-llave.md: C303 y C304). Lo que necesita dos conexiones está en dos_conexiones/numero_ocupado.sh.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes son los de hecho_antes_y_despues.sql: se leen de ahí, no se copian. Cada orden es una acción
-- completa: al terminarla corre lo que la base deja para el final.
\ir replica/con_telefono.sql
\set ON_ERROR_STOP on
\o /dev/null
\ir dos_conexiones/comun/cupo_de_dos.sql
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio

create function pg_temp.t(r text, nombre text, cond boolean, sale text default null) returns text language sql as $f$
  select r || E'\n' || nombre || case when not coalesce(cond, false) and sale is not null then ' [' || sale || ']' else '' end || ': '
         || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
-- La alerta más nueva con ese título. En "prueba" y no aparte, para que también la usen las órdenes que van con la sesión de una persona.
create function prueba.al(p_titulo text) returns uuid language sql stable security definer as $f$
  select a.id from public.alerts a where a.title like p_titulo order by a.created_at desc, a.id limit 1 $f$;
create function pg_temp.pasos(variadic p text[]) returns text language plpgsql as $f$
declare x text; e text; k int := coalesce((select max(n) from prueba.pasos), 0);
begin
  foreach x in array p loop perform prueba.haz(x); end loop;
  select string_agg(orden || ' → ' || contesta, ' / ') into e from prueba.pasos where n > k and contesta like 'ERROR%';
  if e is not null then raise exception 'Un paso falló: %', e; end if;
  return null;
end $f$;
-- Lo que hay: cada alerta con su número, de la más vieja a la más nueva, y hasta dónde llegó la numeración.
create function pg_temp.hay() returns text language sql stable as $f$
  select coalesce((select string_agg(kind || ' ' || coalesce('#' || case_no, 'sin número') || ' ' || case_state, ', ' order by created_at, title collate "C", source_id) from public.alerts), 'nada')
         || ' · va en ' || coalesce((select max(last_no) from public.company_case_counter where company_id = prueba.u('empresa')), 0) $f$;
create function pg_temp.dijo() returns text language sql stable as $f$ select contesta from prueba.pasos order by n desc limit 1 $f$;

do $$
declare
  r text := ''; a public.alerts; q text; v text; w text; x record; n bigint; n0 int; id1 uuid; ids uuid[];
  emp uuid := prueba.u('empresa'); s uuid := prueba.u('garita-sitio'); otra uuid := md5('otra empresa')::uuid;
  sos constant text := 'g1: select public.trigger_panic(prueba.n(''sos''), prueba.u(''garita-sitio''), prueba.u(''garita''), 14.6, -90.5, now())';
  inf constant text := 'g1: select public.submit_incident_report(prueba.n(''%s''), prueba.u(''garita-sitio''), null, ''{"what":"Texto del informe"%s}'', now())';
  callado constant text[] := array['llave: g1', 'calla: g1 21', 'reloj: select private.presence_tick()'];
  tarda constant text[] := array['datos: update public.site_posts set guards_on_duty = 1, guards_required = 1 where id = prueba.u(''porton'')', prueba.turno_porton('turno2', 'g2', 5),
    'pasa: 16', 'reloj: select private.start_tick()'];
  cierra constant text := 'sup: select public.case_close(prueba.al(''%s''), ''%s'', %L, ''nota'')';
begin
  perform prueba.mundo();

  -- ═════ Al nacer ═════
  begin
    perform pg_temp.pasos(format(inf, 'f1', ''));
    r := pg_temp.t(r, 'C1 un informe sin ningún pánico: nace una alerta con número', pg_temp.hay() = 'informe_del_guarda #1 open · va en 1', pg_temp.hay());
    perform pg_temp.pasos(format(inf, 'f1', ''));
    r := pg_temp.t(r, 'C5 el mismo informe dos veces: una alerta, un número y ninguno gastado', pg_temp.hay() = 'informe_del_guarda #1 open · va en 1', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(format(inf, 'f1', ',"injured":true'));
    select * into a from public.alerts;
    r := pg_temp.t(r, 'C2 un informe con heridos: en rojo y con número', a.severity = 'red' and a.case_no = 1, a.severity || ' ' || pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(sos, 'reloj: select private.panic_finish_tick()', format(inf, 'f1', ''));
    r := pg_temp.t(r, 'C3 un informe con un pánico abierto: se adjunta, sin otra alerta ni otro número',
      pg_temp.hay() = 'panic #1 open · va en 1' and exists (select 1 from public.alert_messages where alert_id = prueba.al('PÁNICO%') and body like 'Informe del guarda (caso #1)%'), pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(sos, 'reloj: select private.panic_finish_tick()', 'adm: select public.case_close(prueba.al(''PÁNICO%''), ''justified'', null, ''nota'')', 'pasa: 30', format(inf, 'f1', ',"injured":true'));
    r := pg_temp.t(r, 'C4 un informe de un pánico ya cerrado: el mismo caso, sin reabrirlo y sin otro número', pg_temp.hay() = 'panic #1 closed · va en 1', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos('g1: select public.add_log_entry(prueba.n(''n1''), prueba.u(''garita-sitio''), prueba.u(''garita''), ''novedad'', ''Texto de la nota'', now())',
      'sup: select public.novelty_to_incident(prueba.u(''n1''), ''nota'')');
    v := pg_temp.hay();
    perform prueba.haz('sup: select public.novelty_to_incident(prueba.u(''n1''), ''nota'')');
    r := pg_temp.t(r, 'C6 una novedad convertida en incidente, tocada dos veces: una alerta con el mismo número', v = 'novedad_a_incidente #1 open · va en 1' and pg_temp.hay() = v, v || ' / ' || pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos('datos: update public.site_posts set guards_on_duty = 2, guards_required = 2 where id = prueba.u(''garita'')',
      'reloj: select private.shift_rules_tick()', 'pasa: 11', 'reloj: select private.shift_rules_tick()',
      'sup: select public.site_cover_open(prueba.u(''garita-sitio''), null, now() + interval ''4 hours'', ''nota'', now() + interval ''10 minutes'', prueba.u(''garita''), false)',
      'pasa: 45', 'reloj: select private.alert_ladder_tick()');
    select * into a from public.alerts where kind = 'quien_cubria_no_llego';
    r := pg_temp.t(r, 'C7 "Dijo que cubría y no ha llegado" nace en monitoreo (el supervisor es quien no llegó): sin número', a.case_state = 'open' and a.step = 2 and a.case_no is null, pg_temp.hay());
    perform pg_temp.pasos('pasa: 9', 'reloj: select private.alert_ladder_tick()', 'pasa: 11', 'reloj: select private.alert_ladder_tick()');
    select * into a from public.alerts where id = a.id;
    r := pg_temp.t(r, 'C7 y si nadie la atiende llega a la administración: ahí recibe número', a.case_state = 'escalated' and a.case_no is not null, pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Mientras sigue ═════
  begin
    perform pg_temp.pasos(variadic callado);
    v := pg_temp.hay();
    r := pg_temp.t(r, 'C14 un aviso común nace sin número', v = 'sin_senales sin número open · va en 0', v);
    begin
      perform pg_temp.pasos('sup: select public.case_escalate(prueba.al(''Sin señales%''), ''nota'')');
      r := pg_temp.t(r, 'C8 alguien la sube al administrador: recibe número', pg_temp.hay() = 'sin_senales #1 escalated · va en 1', pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    begin
      perform pg_temp.pasos('pasa: 40', 'reloj: select private.alert_ladder_tick()', 'reloj: select private.alert_ladder_tick()');
      r := pg_temp.t(r, 'C8 sube sola porque nadie la atiende: recibe número', pg_temp.hay() = 'sin_senales #1 escalated · va en 1', pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    begin
      perform pg_temp.pasos(format(cierra, 'Sin señales%', 'justified', null));
      r := pg_temp.t(r, 'C10 se cierra justificada: no recibe número', pg_temp.hay() = 'sin_senales sin número closed · va en 0', pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    begin
      perform pg_temp.pasos(format(cierra, 'Sin señales%', 'fault', 'other'));
      r := pg_temp.t(r, 'C10 el supervisor la reporta como posible falta: recibe número', pg_temp.hay() = 'sin_senales #1 open · va en 1', pg_temp.hay());
      perform pg_temp.pasos(replace(format(cierra, 'Sin señales%', 'fault', 'other'), 'sup:', 'adm:'));
      r := pg_temp.t(r, 'C10 la administración decide que fue falta: sigue con el mismo número', pg_temp.hay() = 'sin_senales #1 closed · va en 1', pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos('g1: ' || prueba.late('b2', 'sin gps', 'tel-g1', '10', 'false'), 'pasa: 11', 'g1: ' || prueba.late('b3', 'sin gps', 'tel-g1', '10', 'false'), 'reloj: select private.presence_tick()');
    select * into a from public.alerts;
    perform pg_temp.pasos('sup: select public.alert_respond(prueba.al(''%''), ''ack'')', 'g1: ' || prueba.late('b4', 'dentro', 'tel-g1', '10', 'false'), 'reloj: select private.presence_tick()');
    select (count(*) = 1 and bool_and(case_no is null and resolved_at is not null and first_response_at is not null)) into q from public.alerts;
    r := pg_temp.t(r, 'C14 un aviso común se atiende y se arregla solo: nunca tuvo número', a.id is not null and q = 'true' and pg_temp.hay() like '%va en 0', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- C9, C24 y C25: la tardanza.
  begin
    perform pg_temp.pasos(variadic tarda);
    v := pg_temp.hay();
    r := pg_temp.t(r, 'C9 (antes) la tardanza nace sin número', v = 'no_inicio_turno sin número open · va en 0', v);
    begin
      perform pg_temp.pasos('g2: ' || prueba.inicia('g2', 'porton-sitio', 'i2'), 'g2: ' || prueba.recibe('porton', 'r2'), 'reloj: select private.shift_rules_tick()');
      select * into a from public.alerts where kind = 'no_inicio_turno';
      r := pg_temp.t(r, 'C9 la tardanza termina y falta decidir si es falta: recibe número', a.review_pending and a.resolved_at is not null and a.case_state = 'open' and a.case_no = 1, pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    begin
      perform pg_temp.pasos('sup: select public.mark_arrival(prueba.u(''turno2''), ''Llegó sin teléfono'')');
      select * into a from public.alerts where kind = 'no_inicio_turno';
      select reason, marked_name into x from public.arrival_marks where shift_id = prueba.u('turno2');
      r := pg_temp.t(r, 'C24 "Marcar llegada" a quien llegó tarde: quedan la llegada, el motivo y la tardanza terminada con su hora',
        x.reason = 'Llegó sin teléfono' and x.marked_name = 'Supervisor Uno' and a.resolved_at is not null and a.resolved_note like 'El guarda inició turno a las %'
        and exists (select 1 from public.audit_log where action = 'arrival_marked' and target_user = prueba.u('g2')), pg_temp.hay() || ' ' || coalesce(a.resolved_note, 'sigue abierta'));
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    begin
      perform pg_temp.pasos('datos: update public.shifts set cancelled = true where id = prueba.u(''turno2'')');
      v := pg_temp.hay();
      perform prueba.haz('sup: select public.mark_arrival(prueba.u(''turno2''), ''Llegó sin teléfono'')');
      r := pg_temp.t(r, 'C25 "Marcar llegada" cuando el turno no la admite: dice por qué, y la tardanza queda como estaba',
        pg_temp.dijo() like 'ERROR 22023 %' and pg_temp.hay() = v and (select resolved_at from public.alerts where kind = 'no_inicio_turno') is null
        and not exists (select 1 from public.arrival_marks), pg_temp.dijo() || ' · ' || pg_temp.hay());
      raise exception using errcode = 'P0F03';
    exception when sqlstate 'P0F03' then null; end;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos('datos: insert into public.photo_points (id, company_id, site_id, name) values (prueba.u(''foto-punto''), prueba.u(''empresa''), prueba.u(''garita-sitio''), ''Portón de foto'')',
      'sup: select public.photo_request(prueba.u(''garita-sitio''), prueba.u(''foto-punto''), null, null, ''nota'', null, 5)', 'pasa: 6', 'reloj: select private.photo_tick()',
      'datos: insert into storage.objects (bucket_id, name) values (''photo_reports'', prueba.u(''empresa'') || ''/'' || prueba.u(''garita-sitio'') || ''/'' || prueba.tarea() || ''.jpg'')',
      'g1: select public.photo_submit(prueba.tarea(), 14.6, -90.5, null, now() - interval ''3 minutes'')');
    select count(*), count(case_no), string_agg(distinct case_outcome, ',') into n, n0, v from public.alerts where case_state = 'closed';
    r := pg_temp.t(r, 'C13 la foto se tomó a tiempo y llega tarde: se cierra sola como justificada y sin número', n >= 1 and n0 = 0 and v = 'justified' and pg_temp.hay() like '%va en 0', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Cuando el número no se puede dar ═════
  -- La numeración falla con un error cualquiera: la acción se guarda igual y queda anotado por qué.
  begin
    create function prueba.rompe() returns trigger language plpgsql as $f$ begin raise exception 'falla de prueba en la numeración'; end $f$;
    create trigger aaa_rompe before insert or update on public.company_case_counter for each row execute function prueba.rompe();
    perform pg_temp.pasos(variadic callado || array[replace(format(cierra, 'Sin señales%', 'fault', 'other'), 'sup:', 'adm:')]);
    select * into x from private.alert_number_todo;
    r := pg_temp.t(r, 'C11 (antes) la falta se guarda aunque no se le pueda dar número, y queda en la lista con el motivo',
      pg_temp.hay() = 'sin_senales sin número closed · va en 0' and x.last_error = 'falla de prueba en la numeración' and x.tries >= 1, pg_temp.hay() || ' ' || coalesce(x.last_error, 'no está en la lista'));
    perform pg_temp.pasos('adm: select public.case_consequence_set(prueba.al(''Sin señales%''), ''verbal'', ''nota'')');
    select p.body into v from public.push_outbox p where p.title = 'Tienes una consecuencia por firmar';
    r := pg_temp.t(r, 'C11 la consecuencia se guarda y el guarda lee el título de la alerta, nunca un caso sin número', v like (select title from public.alerts) || ' · %' and v !~* 'caso|#', v);
    perform prueba.haz('sup: select public.alert_case_open(prueba.al(''Sin señales%''))');
    r := pg_temp.t(r, '"Abrir caso" con una falla que no es la numeración ocupada: dice que no cambió nada y con qué motivo avisar a soporte',
      pg_temp.dijo() = 'ERROR 22023 No se pudo abrir el caso por una falla del sistema. No cambió nada. Avise a soporte con este motivo: falla de prueba en la numeración', pg_temp.dijo());
    perform pg_temp.pasos('reloj: select private.alert_number_tick()');
    r := pg_temp.t(r, 'C32 (antes) con menos de un minuto esperando no se anota ninguna falla', not exists (select 1 from public.app_errors), (select string_agg(message, ' / ') from public.app_errors));
    perform pg_temp.pasos('pasa: 2', 'reloj: select private.alert_number_tick()', 'reloj: select private.alert_number_tick()');
    select count(*), max(message) into n, v from public.app_errors where area = 'caso_sin_numero';
    r := pg_temp.t(r, 'C32 una lleva más de un minuto sin número: queda anotado una vez en la lista de fallos, con el motivo', n = 1 and v like '%falla de prueba en la numeración%', n || ' ' || coalesce(v, ''));
    drop trigger aaa_rompe on public.company_case_counter;
    perform pg_temp.pasos('reloj: select private.alert_number_tick()', 'reloj: select private.alert_number_tick()');
    r := pg_temp.t(r, 'C11 el número llega después, no se repite y la lista queda vacía', pg_temp.hay() = 'sin_senales #1 closed · va en 1' and not exists (select 1 from private.alert_number_todo), pg_temp.hay());
    perform pg_temp.pasos('g1: select public.case_consequence_answer(prueba.al(''Sin señales%''), ''sign'', null)');
    r := pg_temp.t(r, 'C11 el guarda firma la consecuencia, ya con el número', (select state from public.case_consequences) = 'signed' and pg_temp.hay() = 'sin_senales #1 closed · va en 1', (select state from public.case_consequences));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    begin
      perform prueba.haz(format(inf, 'f1', ''));
      set constraints all immediate;
      raise exception 'algo falla después de escribir la alerta';
    exception when raise_exception then v := sqlerrm; end;
    set constraints all deferred;
    w := pg_temp.hay();
    perform pg_temp.pasos(format(inf, 'f2', ''));
    r := pg_temp.t(r, 'C17 la acción falla después de escribir la alerta: no queda la alerta ni se gastó un número',
      v = 'algo falla después de escribir la alerta' and w = 'nada · va en 0' and pg_temp.hay() = 'informe_del_guarda #1 open · va en 1', w || ' / ' || pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Varias a la vez, varias empresas ═════
  begin
    insert into public.companies (id, name, time_format, monitoring_required) values (otra, 'Empresa Otra', '24h', false);
    insert into public.company_alert_engine (company_id, new_engine) values (otra, true) on conflict (company_id) do update set new_engine = true;
    insert into public.company_case_counter (company_id, last_no) values (otra, 40);
    for i in 1..5 loop
      perform private.alert_open(p_kind => 'otro_telefono', p_company_id => case when i in (2, 4) then otra else emp end, p_source => 'other', p_source_id => gen_random_uuid(),
        p_severity => 'orange', p_title => 'Prueba ' || i, p_site_id => case when i in (2, 4) then null else s end);
    end loop;
    perform pg_temp.pasos('reloj: select 1');
    v := pg_temp.hay();
    perform pg_temp.pasos('datos: update public.alerts set case_state = ''escalated'', escalated_at = now()', 'reloj: select 1');
    r := pg_temp.t(r, 'C16 cinco suben en una vuelta: cada una con el suyo, sin repetir ni saltar, y cada empresa con los suyos',
      v like '% va en 0' and (select string_agg(case_no::text, ',' order by case_no) from public.alerts where company_id = emp) = '1,2,3'
      and (select string_agg(case_no::text, ',' order by case_no) from public.alerts where company_id = otra) = '41,42'
      and (select last_no from public.company_case_counter where company_id = otra) = 42, v || ' / ' || pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    update public.company_alert_engine set new_engine = false where company_id = emp;
    perform pg_temp.pasos(variadic callado);
    r := pg_temp.t(r, 'C18 con el motor nuevo apagado hasta el aviso común nace con número', pg_temp.hay() = 'sin_senales #1 open · va en 1', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Cómo se nombra ═════
  begin
    perform pg_temp.pasos(variadic callado || array[format(cierra, 'Sin señales%', 'justified', null)]);
    perform pg_temp.pasos('g1: ' || prueba.late_llave('g1', 'b2', null, 'apagado_a_mano'));
    select count(*), max(m.body) into n, v from public.alert_messages m join public.alerts o on o.id = m.alert_id where o.case_state = 'closed' and m.body ~ 'Sigue en el caso';
    r := pg_temp.t(r, 'C19 corte a mano con la alerta ya cerrada: la nueva nace con número y la vieja dice en qué caso sigue, una vez',
      pg_temp.hay() = 'sin_senales sin número closed, sin_senales #1 escalated · va en 1' and n = 1 and v like '%Sigue en el caso #1, con el administrador.', pg_temp.hay() || ' ' || n || ' ' || coalesce(v, ''));
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(variadic callado || array['datos: update public.supervisor_activity set last_seen_at = now() - interval ''45 minutes'' where user_id = prueba.u(''sup'')']);
    foreach q in array array['sin', 'con'] loop
      begin
        if q = 'con' then perform pg_temp.pasos('mon: select public.alert_case_open(prueba.al(''Sin señales%''))'); end if;
        perform pg_temp.pasos('reloj: select private.supervisor_idle_tick()');
        select detail into v from public.alerts where kind = 'supervisor_sin_actividad' order by created_at desc limit 1;
        r := pg_temp.t(r, 'C20 el supervisor sin actividad dejó una alerta ' || q || ' número: el aviso la nombra bien',
          v like '%No atendió la alerta' || case q when 'con' then ' #1' else '' end || ' Sin señales%' and v not like '%#?%', v);
        raise exception using errcode = 'P0F03';
      exception when sqlstate 'P0F03' then null; end;
    end loop;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(sos);
    update public.alerts set case_no = null where source = 'panic';
    perform pg_temp.pasos(format(inf, 'f1', ''));
    select body into v from public.site_log where body like 'Informe del guarda%';
    r := pg_temp.t(r, 'C21 un informe de un pánico que todavía no tiene número: la bitácora no dice "#?"', v = 'Informe del guarda: Texto del informe', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ Lo de antes y los permisos ═════
  begin
    perform pg_temp.pasos(format(inf, 'f1', ''), 'adm: select public.case_close(prueba.al(''Informe%''), ''justified'', null, ''nota'')');
    -- Un informe viejo, de antes de este cambio: cerrado y sin número.
    perform set_config('session_replication_role', 'replica', true);
    update public.alerts set case_no = null; delete from public.company_case_counter where company_id = emp;
    perform set_config('session_replication_role', 'origin', true);
    perform pg_temp.pasos('datos: update public.alerts set detail = detail || '' '' ', 'reloj: select private.alert_number_tick()');
    r := pg_temp.t(r, 'C35 alguien cambia una fila de un informe viejo cerrado sin número: sigue sin número', pg_temp.hay() = 'informe_del_guarda sin número closed · va en 0', pg_temp.hay());
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  -- ═════ El mismo número ═════
  begin
    perform pg_temp.pasos(format(inf, 'f1', ''), format(inf, 'f2', ''));
    perform pg_temp.pasos(variadic callado);
    select * into a from public.alerts where case_no = 1;
    begin
      update public.alerts set case_no = 1 where case_no = 2;
      v := 'lo aceptó';
    exception when unique_violation then get stacked diagnostics v = constraint_name; end;
    r := pg_temp.t(r, 'C303 dos alertas de una empresa con el mismo número: la base no lo deja', v = 'alerts_case_no_uidx', v);
    begin
      insert into public.companies (id, name) values (otra, 'Otra empresa');
      perform set_config('session_replication_role', 'replica', true);
      a.id := gen_random_uuid(); a.company_id := otra; a.source_id := gen_random_uuid();
      insert into public.alerts select a.*;
      for i in 1..2 loop a.id := gen_random_uuid(); a.source_id := gen_random_uuid(); a.case_no := null; insert into public.alerts select a.*; end loop;
      perform set_config('session_replication_role', 'origin', true);
      select string_agg(coalesce('#' || o.case_no, 'sin número'), ', ' order by o.case_no) into v from public.alerts o where o.company_id = otra;
    exception when others then v := sqlerrm; end;
    r := pg_temp.t(r, 'C304 el mismo número en otra empresa y varias alertas sin número: se aceptan', v = '#1, sin número, sin número', v);
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  begin
    perform pg_temp.pasos(variadic callado);
    id1 := prueba.al('Sin señales%');
    foreach q in array array['adm', 'sup', 'mon', 'g1', 'dueño'] loop
      v := '';
      foreach w in array array[format('update public.alerts set case_no = 99 where id = %L', id1), format('select private.alert_number(%L)', id1), 'select private.alert_number_tick()',
          format('select private.next_case_no(%L)', emp), format('select private.alert_is_case(a) from public.alerts a where a.id = %L', id1), 'select private.alert_number_last()', 'select private.hand_cut_note()',
          'select count(*) from private.alert_number_todo', format('insert into private.alert_number_todo (alert_id, last_code, last_error) values (%L, ''x'', ''x'')', id1),
          format('update public.company_case_counter set last_no = 99 where company_id = %L', emp)] loop
        perform prueba.como(q); execute 'set local role authenticated';
        begin execute w; get diagnostics n = row_count; if n > 0 then v := v || ' ENTRÓ: ' || left(w, 60); end if;
        exception when insufficient_privilege then null; when others then v := v || ' ' || sqlstate || ': ' || left(w, 60); end;
        execute 'reset role'; perform prueba.como(null);
      end loop;
      r := pg_temp.t(r, 'C28 ' || q || ' no puede ponerse un número ni llamar a lo de adentro', v = '' and pg_temp.hay() = 'sin_senales sin número open · va en 0', v || ' ' || pg_temp.hay());
      -- Pero su lista de mensajes sin leer, que nombra los casos, le abre.
      perform prueba.haz(q || ': select * from public.alert_unread()');
      r := pg_temp.t(r, 'C28 a ' || q || ' le abre su lista de mensajes sin leer', coalesce(pg_temp.dijo(), '') not like 'ERROR%', pg_temp.dijo());
    end loop;
    raise exception using errcode = 'P0F02';
  exception when sqlstate 'P0F02' then null; end;

  raise exception E'\nINFORME:%', r;
end $$;
