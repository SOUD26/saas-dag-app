-- Prueba: SOS en ruta. El pánico del supervisor y del administrador va por la persona, no por un sitio
-- (docs/alertas-y-panico.md, "SOS en ruta", reglas S1 a S7). El pánico del guarda no cambia (A8).
-- Antes: trigger_panic exigía un sitio, la llegada se medía contra el radio del sitio y la cadena salía de ese sitio.
-- Se deshace sola (termina en error con el INFORME). Esperado: todo "ok".

-- Corre una consulta como esa persona (null = sin sesión, como el teléfono con su llave) y devuelve el resultado
-- o "ERR <código> <mensaje>".
create function pg_temp.como(p uuid, q text) returns text language plpgsql as $f$
declare v text; c text; m text;
begin
  if p is null then
    perform set_config('request.jwt.claims', '{"role":"anon"}', true);
    execute 'set local role anon';
  else
    perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
    execute 'set local role authenticated';
  end if;
  begin
    execute q into v;
  exception when others then
    get stacked diagnostics c = returned_sqlstate, m = message_text;
    v := 'ERR ' || c || ' ' || m;
  end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return coalesce(v, 'null');
end $f$;

create function pg_temp.ok(c boolean, extra text default '') returns text language sql as $f$
  select case when coalesce(c, false) then 'ok' else 'FALLA ' || coalesce(extra, '') end
$f$;

-- Un campo de una respuesta en JSON; vacío si la respuesta fue un error.
create function pg_temp.j(t text, k text) returns text language plpgsql as $f$
begin
  return t::jsonb ->> k;
exception when others then return null;
end $f$;

-- A quién le suena, en orden, para comparar listas.
create function pg_temp.suena(e uuid, reason text) returns uuid[] language sql as $f$
  select coalesce(array_agg(a.user_id order by a.user_id), '{}') from private.panic_audience(e, reason) a
$f$;
create function pg_temp.lista(variadic u uuid[]) returns uuid[] language sql as $f$
  select coalesce(array_agg(x order by x), '{}') from unnest(u) x
$f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  sup1 uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); adm1 uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid();
  mon uuid := gen_random_uuid(); gua uuid := gen_random_uuid(); supx uuid := gen_random_uuid();
  s uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); e1b uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); e3 uuid := gen_random_uuid();
  e4 uuid := gen_random_uuid(); e5 uuid := gen_random_uuid(); e6 uuid := gen_random_uuid(); eg uuid := gen_random_uuid();
  otra uuid := gen_random_uuid();
  r text := ''; uid uuid; t text; ev public.panic_events%rowtype; al public.alerts%rowtype; n int;
  t0 timestamptz := now() - interval '4 minutes';
begin
  insert into public.companies (id, name) values (co, 'Empresa SOS en ruta'), (co2, 'Otra empresa');
  foreach uid in array array[sup1, sup2, adm1, adm2, mon, gua, supx] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username, phone) values
    (sup1, co, 'supervisor', 'Sahir Supervisor', sup1 || '@prueba.invalid', null, '50211110001'),
    (sup2, co, 'supervisor', 'Otro Supervisor', sup2 || '@prueba.invalid', null, '50211110002'),
    (adm1, co, 'company_admin', 'Josselyn Admin', adm1 || '@prueba.invalid', null, '50211110003'),
    (adm2, co, 'company_admin', 'Segundo Admin', adm2 || '@prueba.invalid', null, '50211110004'),
    (mon, co, 'monitoreo', 'Central', mon || '@prueba.invalid', null, '50211110005'),
    (gua, co, 'guard', 'Guarda del sitio', null, 'gsos' || left(replace(gua::text, '-', ''), 10), '50211110006'),
    (supx, co2, 'supervisor', 'Supervisor ajeno', supx || '@prueba.invalid', null, '50211110007');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio con guarda', 14.6000, -90.5000, 100);
  -- sup1 supervisa el sitio; sup2 no supervisa ninguno (igual tiene que enterarse del SOS en ruta).
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup1, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (gua, s, co);

  -- ───────── S1 · por la persona ─────────
  t := pg_temp.como(sup1, format('select public.panic_route(%L, 14.7000, -90.6000, 12, %L, %L, %L)', e1, t0, t0, 'llave-secreta-e1'));
  select * into ev from public.panic_events where id = e1;
  r := r || 'A1 el supervisor envía su SOS sin decir ningún sitio: ' || pg_temp.ok(t = e1::text and ev.site_id is null and ev.sender_role = 'supervisor', t);
  select * into al from public.alerts where source = 'panic' and source_id = e1;
  r := r || E'\nA1a su aviso no es de ningún sitio y dice "SOS del supervisor" con su nombre: '
       || pg_temp.ok(al.id is not null and al.site_id is null and al.detail like 'SOS del supervisor Sahir Supervisor%', al.detail);
  t := pg_temp.como(sup1, format('select public.trigger_panic(%L, %L, null, 14.7000, -90.6000, %L)', e1b, s, t0));
  select * into ev from public.panic_events where id = e1b;
  r := r || E'\nA1b una app anterior manda un sitio y se ignora: también va por la persona: ' || pg_temp.ok(t = e1b::text and ev.site_id is null, t);
  t := pg_temp.como(sup1, format('select public.panic_route(%L, 14.7000, -90.6000, 12, %L, %L, %L)', e1, t0, t0, 'llave-secreta-e1'));
  r := r || E'\nA1c repetir el mismo envío no lo duplica: ' || pg_temp.ok(t = e1::text and (select count(*) from public.alerts where source = 'panic' and source_id = e1) = 1, t);
  t := pg_temp.como(gua, format('select public.panic_route(%L, 14.6, -90.5, 5, %L, %L, null)', otra, t0, t0));
  r := r || E'\nA1d el guarda no puede mandar un SOS en ruta (el suyo va por su sitio): ' || pg_temp.ok(t like 'ERR 42501%', t);

  -- ───────── S3 · a quién le suena, al instante ─────────
  r := r || E'\nA2 el del supervisor suena a monitoreo, a los administradores y al otro supervisor; nunca a él ni a otra empresa: '
       || pg_temp.ok(pg_temp.suena(e1, 'first') = pg_temp.lista(sup2, adm1, adm2, mon), pg_temp.suena(e1, 'first')::text);
  select count(*) into n from public.push_outbox o
   where o.subject_id = e1 and o.kind = 'panic' and o.user_id in (sup2, adm1, adm2, mon) and o.title like '%SOS del supervisor Sahir Supervisor%';
  r := r || E'\nA3 y el aviso sale para los cuatro en ese momento, sin esperar los 2 min, con "SOS del supervisor": ' || pg_temp.ok(n = 4, n::text);
  t := pg_temp.como(adm1, format('select public.panic_route(%L, 14.7100, -90.6100, 20, %L, %L, null)', e2, t0, t0));
  select * into al from public.alerts where source = 'panic' and source_id = e2;
  r := r || E'\nA4 el administrador envía el suyo y suena a supervisores, monitoreo y al otro administrador: '
       || pg_temp.ok(t = e2::text and pg_temp.suena(e2, 'first') = pg_temp.lista(sup1, sup2, adm2, mon)
                     and al.detail like 'SOS del administrador Josselyn Admin%', t || ' ' || pg_temp.suena(e2, 'first')::text);
  t := pg_temp.como(sup1, 'select string_agg(x ->> ''phone'' || '':'' || (x ->> ''wave''), '','' order by x ->> ''phone'') from jsonb_array_elements(public.panic_sms_contacts()) x');
  r := r || E'\nA6 los SMS de respaldo del supervisor van a esa misma lista, todos en la primera ola: '
       || pg_temp.ok(t = '50211110002:1,50211110003:1,50211110004:1,50211110005:1', t);
  t := pg_temp.como(adm1, 'select string_agg(x ->> ''phone'' || '':'' || (x ->> ''wave''), '','' order by x ->> ''phone'') from jsonb_array_elements(public.panic_sms_contacts()) x');
  r := r || E'\nA6b y los del administrador, a supervisores, monitoreo y al otro administrador: '
       || pg_temp.ok(t = '50211110001:1,50211110002:1,50211110004:1,50211110005:1', t);

  -- ───────── S7 · quién lo ve ─────────
  select * into al from public.alerts where source = 'panic' and source_id = e1;
  t := pg_temp.como(sup2, format('select (select count(*) from public.panic_events where id = %L) || ''/'' || (select count(*) from public.alerts where id = %L) || ''/'' || (select count(*) from public.alert_case_events where alert_id = %L)', e1, al.id, al.id));
  r := r || E'\nA5 el otro supervisor (sin sitios en común) ve el pánico y su caso: ' || pg_temp.ok(t like '1/1/%', t);
  t := pg_temp.como(supx, format('select (select count(*) from public.panic_events where id = %L) || ''/'' || (select count(*) from public.alerts where id = %L)', e1, al.id));
  r := r || E'\nA5b el supervisor de otra empresa no ve nada: ' || pg_temp.ok(t = '0/0', t);
  insert into public.alerts (id, company_id, site_id, source, severity, title, detail, kind) values (otra, co, null, 'other', 'orange', 'Sin monitoreo', 'aviso de la empresa', 'sin_monitoreo');
  t := pg_temp.como(sup2, format('select count(*) from public.alerts where id = %L', otra));
  r := r || E'\nA5c y el supervisor sigue sin ver los avisos sin sitio que no son un SOS: ' || pg_temp.ok(t = '0', t);
  r := r || E'\nA7 cuenta en el número del otro supervisor y en el de monitoreo: '
       || pg_temp.ok((select sum(c.numero) from private.alert_counts(co, 'supervisor', sup2) c) >= 2
                     and (select sum(c.numero) from private.alert_counts(co, 'monitoreo', mon) c) >= 2);

  -- ───────── El pánico del guarda no cambia ─────────
  t := pg_temp.como(gua, format('select public.trigger_panic(%L, %L, null, 14.6, -90.5, %L)', eg, s, t0));
  select * into ev from public.panic_events where id = eg;
  r := r || E'\nA8 el pánico del guarda sigue a nombre de su sitio y suena al supervisor de ese sitio y a monitoreo, no al otro supervisor: '
       || pg_temp.ok(ev.site_id = s and sup1 = any (pg_temp.suena(eg, 'first')) and mon = any (pg_temp.suena(eg, 'first'))
                     and not sup2 = any (pg_temp.suena(eg, 'first')), pg_temp.suena(eg, 'first')::text);

  -- ───────── S2 · dónde está ─────────
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP1 nace con la posición del teléfono, su hora y su precisión: '
       || pg_temp.ok((to_jsonb(ev) ->> 'pos_lat')::float8 = 14.7 and (to_jsonb(ev) ->> 'pos_lng')::float8 = -90.6 and (to_jsonb(ev) ->> 'pos_accuracy_m')::float8 = 12 and (to_jsonb(ev) ->> 'pos_at')::timestamptz = t0);
  t := pg_temp.como(sup1, format('select public.panic_position(%L, 14.7200, -90.6200, 8, %L) ->> ''stored''', e1, t0 + interval '20 seconds'));
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP2 la persona se mueve: queda su posición más reciente: ' || pg_temp.ok(t = 'true' and (to_jsonb(ev) ->> 'pos_lat')::float8 = 14.72 and (to_jsonb(ev) ->> 'pos_accuracy_m')::float8 = 8, t);
  t := pg_temp.como(sup1, format('select public.panic_position(%L, 14.9, -90.9, 8, %L) ->> ''stored''', e1, t0 + interval '5 seconds'));
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP3 una posición más vieja que llega tarde no pisa a la nueva: ' || pg_temp.ok(t = 'false' and (to_jsonb(ev) ->> 'pos_lat')::float8 = 14.72, t);
  t := pg_temp.como(sup2, format('select public.panic_position(%L, 14.9, -90.9, 8, %L)', e1, t0 + interval '50 seconds'));
  r := r || E'\nP4 nadie más puede mover la posición de quien pidió auxilio: ' || pg_temp.ok(t like 'ERR 42501%', t);
  t := pg_temp.como(null, format('select public.panic_position_key(%L, %L, 14.7300, -90.6300, 15, %L) ->> ''stored''', 'llave-secreta-e1', e1, t0 + interval '40 seconds'));
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP5 con la app cerrada el teléfono la sigue mandando con la llave de ese pánico: ' || pg_temp.ok(t = 'true' and (to_jsonb(ev) ->> 'pos_lat')::float8 = 14.73, t);
  t := pg_temp.como(null, format('select public.panic_position_key(%L, %L, 14.9, -90.9, 15, %L)', 'otra-llave', e1, t0 + interval '60 seconds'));
  r := r || E'\nP5b una llave que no es la de ese pánico se rechaza: ' || pg_temp.ok(t like 'ERR 42501%', t);

  -- ───────── S4 y S5 · quién ayuda y contra qué se mide "Llegué" ─────────
  t := pg_temp.como(sup1, format('select public.attend_panic(%L)', e1));
  r := r || E'\nL6 quien lo envió sigue sin poder atender el suyo: ' || pg_temp.ok(t like 'ERR 42501%lo envió usted%', t);
  t := pg_temp.como(supx, format('select public.attend_panic(%L)', e1));
  r := r || E'\nL6b ni un supervisor de otra empresa: ' || pg_temp.ok(t like 'ERR 42501%', t);
  t := pg_temp.como(sup2, format('select public.attend_panic(%L)', e1));
  r := r || E'\nL1 el otro supervisor, sin sitios en común, toca "Voy en camino": ' || pg_temp.ok(t = 'true', t);
  -- La persona estaba en 14.7000 al apretar y ahora está en 14.7300 (más de 3 km).
  t := pg_temp.como(sup2, format('select public.panic_arrive(%L, 14.7000, -90.6000)', e1));
  r := r || E'\nL2 llegar a donde apretó el botón ya no vale, y dice a cuántos metros está de la persona: '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'false' and pg_temp.j(t, 'message') like '%de Sahir Supervisor%', t);
  t := pg_temp.como(sup2, format('select public.panic_arrive(%L, 14.7302, -90.6300)', e1));
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nL3 llegar junto a su última posición sí vale: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'true' and ev.help_arrived_by = sup2, t);
  -- Apretó dos veces (e1b es su otro SOS): la posición es de la persona y vale para los dos.
  select * into ev from public.panic_events where id = e1b;
  r := r || E'\nP8 con dos SOS de la misma persona, la posición nueva llega también al primero: ' || pg_temp.ok((to_jsonb(ev) ->> 'pos_lat')::float8 = 14.73, to_jsonb(ev) ->> 'pos_lat');
  t := pg_temp.como(adm1, format('select public.attend_panic(%L)', e1b));
  t := pg_temp.como(adm1, format('select public.panic_arrive(%L, 14.7302, -90.6300)', e1b));
  r := r || E'\nP8b y quien atiende ese otro SOS marca llegada junto a la persona: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'true', t);
  t := pg_temp.como(null, format('select public.panic_position_key(%L, %L, 14.9, -90.9, 15, %L)', 'llave-secreta-e1', e1, t0 + interval '90 seconds'));
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP6 con la ayuda ya ahí, el teléfono deja de mandar la posición: ' || pg_temp.ok(pg_temp.j(t, 'open') = 'false' and (to_jsonb(ev) ->> 'pos_lat')::float8 = 14.73, t);

  -- Margen: 100 m; crece hasta la precisión de la posición de la persona, con tope de 500 m.
  t := pg_temp.como(adm2, format('select public.attend_panic(%L)', e2));
  begin update public.panic_events set pos_accuracy_m = 300 where id = e2; exception when undefined_column then null; end;
  t := pg_temp.como(adm2, format('select public.panic_arrive(%L, 14.7122, -90.6100)', e2));   -- ~245 m al norte
  r := r || E'\nL4 con una posición imprecisa (300 m) se acepta llegar a 245 m: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'true', t);
  t := pg_temp.como(sup1, format('select public.panic_route(%L, 14.7500, -90.6500, 2000, %L, %L, null)', e3, t0, t0));
  t := pg_temp.como(sup2, format('select public.attend_panic(%L)', e3));
  t := pg_temp.como(sup2, format('select public.panic_arrive(%L, 14.7572, -90.6500)', e3));   -- ~800 m al norte
  r := r || E'\nL4b pero el margen nunca pasa de 500 m: a 800 m no se acepta: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'false', t);
  t := pg_temp.como(mon, format('select public.panic_arrive(%L, 14.7500, -90.6500)', e3));
  r := r || E'\nL7 monitoreo no marca llegada: atiende a distancia: ' || pg_temp.ok(t like 'ERR 42501%', t);

  -- "Llegué al sitio" desde el aviso (alert_arrive) mide contra la misma persona, con el mismo margen.
  select * into al from public.alerts where source = 'panic' and source_id = e3;
  t := pg_temp.como(supx, format('select public.alert_arrive(%L, 14.7500, -90.6500)', al.id));
  r := r || E'\nL8 desde el aviso, un supervisor de otra empresa no marca llegada: ' || pg_temp.ok(t like 'ERR 42501%', t);
  t := pg_temp.como(sup1, format('select public.alert_arrive(%L, 14.7500, -90.6500)', al.id));
  r := r || E'\nL8a ni quien lo envió: ' || pg_temp.ok(t like 'ERR 42501%lo envió usted%', t);
  t := pg_temp.como(sup2, format('select public.alert_arrive(%L, 14.7572, -90.6500)', al.id));
  r := r || E'\nL8b lejos de la persona no se acepta, y dice de quién: '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'false' and pg_temp.j(t, 'message') like '%de Sahir Supervisor%', t);
  t := pg_temp.como(sup2, format('select public.alert_arrive(%L, 14.7501, -90.6500)', al.id));
  select * into al from public.alerts where id = al.id;
  select * into ev from public.panic_events where id = e3;
  r := r || E'\nL8c junto a la persona sí, y la llegada queda anotada en el SOS (no solo en el aviso): '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'true' and al.attend_state = 'en_sitio' and ev.help_arrived_by = sup2, t);
  t := pg_temp.como(sup1, format('select public.panic_position(%L, 14.9, -90.9, 8, %L)', e3, t0 + interval '5 minutes'));
  r := r || E'\nL8d y con eso el teléfono deja de mandar la posición: ' || pg_temp.ok(pg_temp.j(t, 'open') = 'false', t);

  -- La persona nunca tuvo ubicación.
  t := pg_temp.como(sup1, format('select public.panic_route(%L, null, null, null, null, %L, null)', e4, t0));
  select * into ev from public.panic_events where id = e4;
  r := r || E'\nL5 un SOS sin ubicación sale igual: ' || pg_temp.ok(t = e4::text and (to_jsonb(ev) ->> 'pos_lat')::float8 is null and (to_jsonb(ev) ->> 'pos_at')::timestamptz is null, t);
  t := pg_temp.como(adm1, format('select public.attend_panic(%L)', e4));
  t := pg_temp.como(adm1, format('select public.panic_arrive(%L, null, null)', e4));
  r := r || E'\nL5a quien llega sin su propio GPS no marca llegada: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'false', t);
  t := pg_temp.como(adm1, format('select public.panic_arrive(%L, 14.1, -90.1)', e4));
  select * into al from public.alerts where source = 'panic' and source_id = e4;
  r := r || E'\nL5b con su GPS sí, y el caso dice que no se pudo comparar: '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'true' and exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like '%no se pudo comparar%'), t);

  -- ───────── S6 · quién cierra ─────────
  select * into al from public.alerts where source = 'panic' and source_id = e2;
  t := pg_temp.como(adm1, format('select public.alert_own_panic(a)::text from public.alerts a where a.id = %L', al.id));
  r := r || E'\nC1 con otro administrador en la empresa, el que envió el SOS no cierra su caso: ' || pg_temp.ok(t = 'true', t);
  t := pg_temp.como(adm1, format('select public.case_close(%L, ''justified'', null, ''ya estoy bien'')', al.id));
  r := r || E'\nC1b y la base lo rechaza: ' || pg_temp.ok(t like 'ERR 42501%lo envió usted%', t);
  t := pg_temp.como(adm2, format('select public.case_close(%L, ''justified'', null, ''atendido, sin novedad'')', al.id));
  select * into ev from public.panic_events where id = e2;
  r := r || E'\nC2 lo cierra el otro administrador: ' || pg_temp.ok(ev.closed_at is not null, t);
  select * into al from public.alerts where source = 'panic' and source_id = e3;
  t := pg_temp.como(sup1, format('select public.case_close(%L, ''justified'', null, ''ya estoy bien'')', al.id));
  r := r || E'\nC4 el supervisor tampoco cierra el suyo, haya los administradores que haya: ' || pg_temp.ok(t like 'ERR 42501%lo envió usted%', t);

  -- Tope de 12 horas en el servidor, y una precisión absurda no rompe "Llegué".
  t := pg_temp.como(sup2, format('select public.panic_route(%L, 14.8000, -90.8000, 3e10, %L, %L, %L)', e6, t0, t0, 'llave-secreta-e6'));
  update public.panic_events set created_at = now() - interval '13 hours' where id = e6;
  t := pg_temp.como(null, format('select public.panic_position_key(%L, %L, 14.9, -90.9, 15, %L)', 'llave-secreta-e6', e6, now()));
  select * into ev from public.panic_events where id = e6;
  r := r || E'\nP9 pasadas 12 horas el servidor ya no recibe la posición, aunque el caso siga abierto: '
       || pg_temp.ok(pg_temp.j(t, 'open') = 'false' and (to_jsonb(ev) ->> 'pos_lat')::float8 = 14.8, t);
  update public.panic_events set created_at = now() where id = e6;
  -- "Llegué al sitio" desde el aviso sin haber tocado "Voy en camino": queda como quien atiende SOLO si la llegada vale.
  select * into al from public.alerts where source = 'panic' and source_id = e6;
  t := pg_temp.como(sup1, format('select public.alert_arrive(%L, 15.2000, -90.8000)', al.id));   -- ~44 km
  select * into ev from public.panic_events where id = e6;
  r := r || E'\nL10 un "Llegué" rechazado por lejos no deja a nadie como quien atiende (la sirena sigue): '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'false' and ev.attended_by is null and ev.attended_at is null, t);
  t := pg_temp.como(sup1, format('select public.alert_arrive(%L, null, null)', al.id));
  select * into ev from public.panic_events where id = e6;
  r := r || E'\nL10b ni uno rechazado por no traer GPS: '
       || pg_temp.ok(pg_temp.j(t, 'ok') = 'false' and ev.attended_by is null and ev.attended_at is null, t);
  t := pg_temp.como(adm1, format('select public.alert_arrive(%L, 14.8030, -90.8000)', al.id));   -- ~330 m
  select * into ev from public.panic_events where id = e6;
  r := r || E'\nL9 una precisión absurda del GPS no rompe "Llegué": el margen se queda en 500 m: ' || pg_temp.ok(pg_temp.j(t, 'ok') = 'true', t);
  r := r || E'\nL10c y la llegada aceptada sí lo deja como quien atiende y quien llegó: '
       || pg_temp.ok(ev.attended_by = adm1 and ev.help_arrived_by = adm1, coalesce(ev.attended_by::text, 'nadie'));

  -- Único administrador activo de la empresa.
  update public.profiles set active = false where id = adm2;
  t := pg_temp.como(adm1, format('select public.panic_route(%L, 14.7100, -90.6100, 20, %L, %L, null)', e5, t0, t0));
  select * into al from public.alerts where source = 'panic' and source_id = e5;
  t := pg_temp.como(adm1, format('select public.alert_own_panic(a)::text from public.alerts a where a.id = %L', al.id));
  r := r || E'\nC3 el único administrador sí puede cerrar el suyo: ' || pg_temp.ok(t = 'false', t);
  t := pg_temp.como(adm1, format('select public.attend_panic(%L)', e5));
  r := r || E'\nC3a pero no "atenderlo": la ayuda siempre es otra persona: ' || pg_temp.ok(t like 'ERR 42501%lo envió usted%', t);
  t := pg_temp.como(adm1, format('select public.case_close(%L, ''justified'', null, ''falsa alarma, estoy bien'')', al.id));
  select * into ev from public.panic_events where id = e5;
  r := r || E'\nC3b lo cierra él mismo: ' || pg_temp.ok(ev.closed_at is not null, t);
  r := r || E'\nC3c y queda escrito que lo cerró quien lo envió, por ser el único administrador: '
       || pg_temp.ok(exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.body like '%quien lo envió (único administrador%')
                     and exists (select 1 from public.audit_log l where l.action = 'panic_closed_by_sender' and l.detail = e5::text));

  -- Cerrado: el teléfono se entera y deja de mandar.
  t := pg_temp.como(adm1, format('select public.panic_position(%L, 14.9, -90.9, 8, %L)', e5, t0 + interval '3 minutes'));
  r := r || E'\nP7 cerrado el caso, la posición ya no se recibe y el teléfono lo sabe: ' || pg_temp.ok(pg_temp.j(t, 'open') = 'false' and pg_temp.j(t, 'stored') = 'false', t);

  raise exception E'\nINFORME:\n%', r;
end $$;
