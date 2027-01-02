-- La versión del guarda sobre una falta la lee solo quien la decide, y él mismo (docs/disenos/version-del-guarda-en-la-conversacion.md, regla base 36).
-- Los números C1 a C22 son los de ese diseño. C15 y C16 están en consecuencias_de_casos.sql, C17 y C18 en version_guarda_al_publicar.sql, C19 en
-- dos_conexiones, C20 en la app y C21 en una_regla_un_dueno.sql.
-- Se corre desde la raíz del repositorio, sobre una copia de la réplica. Se deshace sola (INFORME). Esperado: todo "ok".
-- El sitio de prueba y las órdenes se leen de sus archivos, no se copian. Cada quien lee con su sesión y sus permisos, como la app.
\set ON_ERROR_STOP on
\o /dev/null
begin;
\set sitio `sed -n '/^-- >>> SITIO DE PRUEBA/,/^-- <<< SITIO DE PRUEBA/p' supabase/tests/hecho_antes_y_despues.sql`
:sitio
\ir dos_conexiones/comun/turnos.sql
\set ordenes `sed -n '/^-- >>> ÓRDENES DE ALERTAS/,/^-- <<< ÓRDENES DE ALERTAS/p' supabase/tests/escalera_de_alertas.sql`
:ordenes

create function pg_temp.lee(quien text, p text) returns text language sql as $f$ select coalesce(pg_temp.haz(quien || ': ' || p)::jsonb -> 0 ->> 'v', '-') $f$;
-- Lo que cada quien lee de lo que escribió el guarda, por las cuatro puertas: la conversación, la tarjeta, los mensajes sin leer y el expediente.
create function pg_temp.charla(quien text, a uuid) returns text language sql as $f$
  select pg_temp.lee(quien, format('select string_agg(m.body, '' / '' order by m.created_at, m.body) as v from public.alert_messages m where m.alert_id = %L and m.kind = ''fault_reply''', a)) $f$;
create function pg_temp.dicho(quien text, a uuid) returns text language sql as $f$
  select pg_temp.lee(quien, format('select (select string_agg(s ->> ''body'', '' / '') from jsonb_array_elements(public.alert_card(x) -> ''fault'' -> ''said'') s) as v from public.alerts x where x.id = %L', a)) $f$;
create function pg_temp.sin_leer(quien text, a uuid) returns text language sql as $f$
  select pg_temp.lee(quien, format('select string_agg(u.last_body || '' '' || u.unread, '' / '') as v from public.alert_unread() u where u.alert_id = %L and u.dispute', a)) $f$;
create function pg_temp.expediente(quien text, a uuid) returns text language sql as $f$
  select pg_temp.lee(quien, format('select (select c.state || '' '' || coalesce(c.guard_comment, ''sin copia'') from public.case_consequences c where c.alert_id = %1$L) || '' · ''
    || coalesce((select string_agg(e.note, '' / '' order by e.created_at) from public.case_consequence_events e where e.alert_id = %1$L and e.kind = ''disagreed''), ''-'') as v', a)) $f$;
create function pg_temp.todo(quien text, a uuid) returns text language sql as $f$
  select concat_ws(' | ', pg_temp.charla(quien, a), pg_temp.dicho(quien, a), pg_temp.sin_leer(quien, a)) $f$;
-- Los demás mensajes del caso: cuántos lee cada quien.
create function pg_temp.otros(quien text, a uuid) returns text language sql as $f$
  select pg_temp.lee(quien, format('select string_agg(m.kind, '' '' order by m.kind) as v from public.alert_messages m where m.alert_id = %L and m.kind <> ''fault_reply''', a)) $f$;
create function pg_temp.dice(a uuid, p text, quien text default 'g1') returns text language sql as $f$
  select pg_temp.haz(format('%s: select public.fault_reply(%L, %L, gen_random_uuid())', quien, a, p)) $f$;
-- En "Mis faltas" y en la conversación de la app del guarda, ¿sale este texto?
create function pg_temp.en_su_app(quien text, p text) returns text language sql as $f$
  select concat_ws(' ', case when pg_temp.haz(quien || ': select public.guard_faults() as v') ~ p then 'faltas' end, case when pg_temp.haz(quien || ': select public.guard_alert_threads() as v') ~ p then 'conversación' end) $f$;
create function pg_temp.avisados(p text) returns text language sql stable as $f$
  select coalesce(string_agg(n.nombre, ' ' order by n.nombre), 'nadie') from public.push_outbox o join prueba.nombres n on n.id = o.user_id where o.dedupe_key like p || ':%' $f$;
create function pg_temp.reportada() returns uuid language plpgsql as $f$
declare a uuid := pg_temp.nace('ronda_incompleta', 'orange', 'garita-sitio', 'g1', 'garita', 'round');
begin
  perform pg_temp.haz(format('sup: select public.case_close(%L, ''fault'', ''round_missed'', ''Estaba dormido'')', a));
  return a;
end $f$;
create function pg_temp.decide(a uuid) returns void language plpgsql as $f$
begin
  perform pg_temp.haz(format('adm: select public.case_close(%L, ''fault'', ''round_missed'', ''Se confirma'')', a));
  perform pg_temp.haz(format('adm: select public.case_consequence_set(%L, ''verbal'', ''Se habló con él'')', a));
end $f$;

do $$
declare
  r text := ''; a uuid; b uuid; q text; v text; w text; n int; c record;
begin
  perform prueba.mundo();
  -- Un administrador apagado, uno de otra empresa y un supervisor que cubre monitoreo sin tener el sitio.
  perform prueba.n(x) from unnest(array['adm-apagado', 'adm-otra', 'empresa-otra', 'sup-cubre']) x;
  insert into public.companies (id, name) values (prueba.u('empresa-otra'), 'Otra empresa');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select prueba.u(x), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', prueba.u(x) || '@prueba.invalid', '', now(), now(), now(), '{}', '{}' from unnest(array['adm-apagado', 'adm-otra', 'sup-cubre']) x;
  insert into public.profiles (id, company_id, role, full_name, email) values
    (prueba.u('adm-apagado'), prueba.u('empresa'), 'company_admin', 'Administrador apagado', prueba.u('adm-apagado') || '@prueba.invalid'),
    (prueba.u('adm-otra'), prueba.u('empresa-otra'), 'company_admin', 'Otro administrador', prueba.u('adm-otra') || '@prueba.invalid'),
    (prueba.u('sup-cubre'), prueba.u('empresa'), 'supervisor', 'Supervisor que cubre', prueba.u('sup-cubre') || '@prueba.invalid');
  insert into public.monitor_covers (company_id, user_id, expires_at) values (prueba.u('empresa'), prueba.u('sup-cubre'), now() + interval '1 day');
  update public.profiles set active = false where id = prueba.u('adm-apagado');

  -- ══ Por decidir ══
  a := pg_temp.reportada(); v := pg_temp.dice(a, 'Estaba en el baño');
  r := pg_temp.t(r, 'C1 el administrador la lee en la conversación, en la tarjeta y en los mensajes sin leer', pg_temp.todo('adm', a) = 'Estaba en el baño | Estaba en el baño | Estaba en el baño 1', v || pg_temp.todo('adm', a));
  for c in select * from (values ('C2', 'sup', 'el supervisor que lo reportó'), ('C3', 'sup2', 'otro supervisor del sitio'), ('C4', 'mon', 'monitoreo'), ('C4', 'sup-cubre', 'el supervisor que cubre monitoreo'),
                          ('C5', 'g2', 'otro guarda'), ('C6', 'adm-otra', 'el administrador de otra empresa'), ('C14', 'adm-apagado', 'un administrador apagado')) z (caso, quien, que) loop
    r := pg_temp.t(r, c.caso || ' ' || c.que || ' no la lee por ningún lado', pg_temp.todo(c.quien, a) = '- | - | -', pg_temp.todo(c.quien, a));
  end loop;
  r := pg_temp.t(r, 'C5 el guarda lee la suya en la conversación, y su app se la muestra', pg_temp.charla('g1', a) = 'Estaba en el baño' and pg_temp.en_su_app('g1', 'Estaba en el baño') = 'faltas conversación', pg_temp.charla('g1', a) || ' ' || pg_temp.en_su_app('g1', 'Estaba en el baño'));
  r := pg_temp.t(r, 'C6 el súper admin la lee, porque puede decidir la falta', pg_temp.todo('dueño', a) = 'Estaba en el baño | Estaba en el baño | Estaba en el baño 1', pg_temp.todo('dueño', a));

  -- ══ Lo demás se lee como hoy ══
  insert into public.alert_messages (company_id, site_id, alert_id, author_id, author_name, author_role, kind, body) values
    (prueba.u('empresa'), prueba.u('garita-sitio'), a, prueba.u('g1'), 'Guarda Uno', 'guard', 'guard_reply', 'Ya voy'),
    (prueba.u('empresa'), prueba.u('garita-sitio'), a, prueba.u('sup'), 'Supervisor Uno', 'supervisor', 'staff', 'Lo llamé'),
    (prueba.u('empresa'), prueba.u('garita-sitio'), a, null, 'Sistema', 'system', 'system', 'Dato');
  v := 'guard_reply reported staff system';
  r := pg_temp.t(r, 'C13 los demás mensajes los leen los mismos de hoy: administración, supervisores, monitoreo, quien lo cubre y el súper admin; el guarda, en su app',
    (select bool_and(pg_temp.otros(x, a) = v) from unnest(array['adm', 'sup', 'sup2', 'mon', 'sup-cubre', 'dueño']) x) and pg_temp.en_su_app('g1', 'Lo llamé') = 'conversación', (select string_agg(x || ': ' || pg_temp.otros(x, a), ', ') from unnest(array['adm', 'sup', 'sup2', 'mon', 'sup-cubre', 'dueño']) x));
  r := pg_temp.t(r, 'C13 ... y siguen sin leerlos otro guarda, otra empresa y un administrador apagado', (select bool_and(pg_temp.otros(x, a) = '-') from unnest(array['g2', 'adm-otra', 'adm-apagado']) x));
  -- A la dueña se le pregunta solo por las filas que llevan la versión: una pregunta aquí, donde hay cinco mensajes y uno la lleva.
  select coalesce(sum(calls), 0) into n from pg_stat_xact_user_functions where schemaname = 'private' and funcname = 'is_fault_reply_recipient';
  v := pg_temp.lee('sup', format('select count(*)::text as v from public.alert_messages where alert_id = %L', a));
  r := pg_temp.t(r, 'C13 ... y a la dueña se le pregunta una vez por cada versión, no por los demás mensajes', v = '4'
    and (select sum(calls) from pg_stat_xact_user_functions where schemaname = 'private' and funcname = 'is_fault_reply_recipient') = n + 1, v || ' mensajes');

  -- ══ Ya decidida ══
  perform pg_temp.decide(a); delete from public.push_outbox; v := pg_temp.dice(a, 'Sigo sin estar de acuerdo');
  r := pg_temp.t(r, 'C7 ya decidida: la lee solo la administración', pg_temp.charla('adm', a) = 'Estaba en el baño / Sigo sin estar de acuerdo' and pg_temp.todo('sup', a) = '- | - | -' and pg_temp.todo('mon', a) = '- | - | -', v || pg_temp.todo('sup', a));
  r := pg_temp.t(r, 'C7 C14 ... y el aviso le llega solo al administrador activo', pg_temp.avisados('fault_reply') = 'adm', pg_temp.avisados('fault_reply'));
  v := pg_temp.haz(format('g1: select public.case_consequence_answer(%L, ''disagree'', ''No me dormí'')', a));
  foreach q in array array['sup', 'sup2'] loop
    r := pg_temp.t(r, 'C8 ' || q || ' ve que el guarda no aceptó la consecuencia, y no lo que escribió', pg_temp.expediente(q, a) = 'disagreed sin copia · -' and pg_temp.todo(q, a) = '- | - | -', v || pg_temp.expediente(q, a));
  end loop;
  r := pg_temp.t(r, 'C8 ... y del historial ve lo que decidió la administración', pg_temp.lee('sup', format('select string_agg(kind, '' '') as v from public.case_consequence_events where alert_id = %L', a)) = 'decided');
  r := pg_temp.t(r, 'C9 el administrador y el súper admin leen en el historial lo que escribió', pg_temp.expediente('adm', a) = 'disagreed sin copia · No me dormí' and pg_temp.expediente('dueño', a) = 'disagreed sin copia · No me dormí', pg_temp.expediente('adm', a));
  r := pg_temp.t(r, 'C9 ... y el aviso de que no aceptó le llega solo al administrador activo', pg_temp.avisados('case_consequence_answer') = 'adm', pg_temp.avisados('case_consequence_answer'));
  r := pg_temp.t(r, 'C5 ya decidida: el guarda sigue leyendo las suyas', pg_temp.charla('g1', a) like 'Estaba en el baño / %' and pg_temp.expediente('g1', a) = 'disagreed sin copia · No me dormí' and pg_temp.en_su_app('g1', 'Sigo sin estar') = 'faltas conversación', pg_temp.expediente('g1', a));

  -- ══ Reabierta, y en manos de otro guarda ══
  v := pg_temp.reabre(a);
  r := pg_temp.t(r, 'C10 reabierta: sigue siendo solo de la administración', pg_temp.charla('adm', a) like 'Estaba en el baño / %' and pg_temp.todo('sup', a) = '- | - | -' and pg_temp.todo('mon', a) = '- | - | -', v || pg_temp.todo('sup', a));
  v := pg_temp.haz(format('mon: select public.alert_contact_guard(%L, prueba.u(''g2''))', a));
  if (pg_temp.al(a)).guard_id <> prueba.u('g2') then update public.alerts set guard_id = prueba.u('g2') where id = a; end if;
  r := pg_temp.t(r, 'C22 la alerta pasa a otro guarda: quien la escribió la sigue leyendo en el mensaje', pg_temp.charla('g1', a) like 'Estaba en el baño / %' and pg_temp.otros('g1', a) = '-', pg_temp.charla('g1', a));
  r := pg_temp.t(r, 'C22 ... y el que llega ve la conversación, y no la versión del anterior, ni aquí ni en su app', pg_temp.charla('g2', a) = '-' and pg_temp.en_su_app('g2', 'baño|Sigo sin estar|No me dormí') = ''
    and pg_temp.en_su_app('g2', 'Lo llamé') = 'conversación', pg_temp.charla('g2', a) || ' ' || pg_temp.en_su_app('g2', 'baño|Sigo sin estar|No me dormí') || ' ' || pg_temp.en_su_app('g2', 'Lo llamé'));

  -- ══ Una falta vieja, que decidió el supervisor ══
  b := pg_temp.reportada(); perform pg_temp.decide(b);
  update public.alert_case_events set actor_id = prueba.u('sup'), actor_name = 'Supervisor Uno', actor_role = 'supervisor' where alert_id = b and outcome = 'fault';
  update public.case_consequences set decided_by = prueba.u('sup'), decided_role = 'supervisor' where alert_id = b;
  delete from public.push_outbox; v := pg_temp.dice(b, 'Fue en noviembre');
  r := pg_temp.t(r, 'C11 falta vieja que decidió el supervisor: ya no lee la versión ni le llega el aviso', pg_temp.todo('sup', b) = '- | - | -' and pg_temp.charla('adm', b) = 'Fue en noviembre' and pg_temp.avisados('fault_reply') = 'adm', v || pg_temp.todo('sup', b) || pg_temp.avisados('fault_reply'));
  r := pg_temp.t(r, 'C11 ... y la falta sigue como estaba', (pg_temp.al(b)).case_outcome = 'fault' and pg_temp.expediente('sup', b) = 'notified sin copia · -', pg_temp.expediente('sup', b));

  -- ══ Un pánico sin sitio ══
  b := prueba.n('panico-sin-sitio');
  insert into public.alerts (id, company_id, guard_id, source, source_id, kind, severity, title) values (b, prueba.u('empresa'), prueba.u('g1'), 'panic', gen_random_uuid(), 'panic', 'red', 'PÁNICO');
  insert into public.alert_messages (company_id, alert_id, author_id, author_name, author_role, kind, body) values
    (prueba.u('empresa'), b, prueba.u('g1'), 'Guarda Uno', 'guard', 'guard_reply', 'Ayuda'), (prueba.u('empresa'), b, prueba.u('g1'), 'Guarda Uno', 'guard', 'fault_reply', 'Se me apretó solo');
  r := pg_temp.t(r, 'C12 pánico sin sitio: el supervisor de la empresa lee la conversación y no la versión; el administrador, las dos',
    pg_temp.otros('sup', b) ~ 'guard_reply' and pg_temp.charla('sup', b) = '-' and pg_temp.otros('adm', b) ~ 'guard_reply' and pg_temp.charla('adm', b) = 'Se me apretó solo', pg_temp.otros('sup', b) || ' ' || pg_temp.charla('sup', b));

  -- La lista de a quién se le avisa y lo último que escribió no se le contestan a la app.
  v := pg_temp.haz(format('adm: select count(*) from private.fault_reply_recipients(%L)', a)); w := pg_temp.haz(format('g1: select private.consequence_disagreement(%L)', a));
  r := pg_temp.t(r, 'La lista de avisos y la de desacuerdos están cerradas para la app', v ~ 'permission denied|42501' and w ~ 'permission denied|42501', v || w);

  raise exception E'\nINFORME:%', r;
end $$;
