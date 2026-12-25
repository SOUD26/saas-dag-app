-- Prueba: escribir en el caso del SOS propio (docs/alertas-y-panico.md, S9 y S10; PR 229).
-- Caso exacto: Sahir, supervisor en ruta, manda su SOS, abre su caso y escribe "Estoy herido".
-- Antes el historial decía "Atendida por Sahir" y a nadie le llegaba lo que escribió, ni a él lo que le contestaban.
-- Se deshace sola (termina en error con el INFORME). Esperado: todo "ok".

-- Corre una consulta como esa persona y devuelve el resultado o "ERR <código> <mensaje>".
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

-- Mensajes sin leer de esa persona en ese aviso.
create function pg_temp.sin_leer(p uuid, a uuid) returns text language sql as $f$
  select pg_temp.como(p, format('select coalesce(sum(unread), 0)::text from public.alert_unread() where alert_id = %L', a))
$f$;
-- A quién se le avisó un texto, en orden.
create function pg_temp.avisados(texto text) returns uuid[] language sql as $f$
  select coalesce(array_agg(o.user_id order by o.user_id), '{}') from public.push_outbox o where o.title like '💬%' || texto || '%'
$f$;
create function pg_temp.lista(variadic u uuid[]) returns uuid[] language sql as $f$
  select array_agg(x order by x) from unnest(u) x
$f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  sup1 uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); adm1 uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid();
  mon uuid := gen_random_uuid(); gua uuid := gen_random_uuid(); supx uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); eg uuid := gen_random_uuid();
  r text := ''; uid uuid; t text; al public.alerts%rowtype; ev public.panic_events%rowtype; motor boolean; n int; n0 int; n2 int;
  t0 timestamptz := now() - interval '1 minute';
begin
  insert into public.companies (id, name) values (co, 'Empresa mensajes SOS'), (co2, 'Otra empresa');
  foreach uid in array array[sup1, sup2, adm1, adm2, mon, gua, supx] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup1, co, 'supervisor', 'Sahir Supervisor', sup1 || '@prueba.invalid', null),
    (sup2, co, 'supervisor', 'Otro Supervisor', sup2 || '@prueba.invalid', null),
    (adm1, co, 'company_admin', 'Josselyn Admin', adm1 || '@prueba.invalid', null),
    (adm2, co, 'company_admin', 'Segundo Admin', adm2 || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Central', mon || '@prueba.invalid', null),
    (gua, co, 'guard', 'Guarda del sitio', null, 'gmsj' || left(replace(gua::text, '-', ''), 10)),
    (supx, co2, 'supervisor', 'Supervisor ajeno', supx || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio con guarda', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup1, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (gua, s, co);

  -- Con el motor de alertas viejo y con el nuevo: la regla es la misma.
  foreach motor in array array[false, true] loop
    e1 := gen_random_uuid();
    insert into public.company_alert_engine (company_id, new_engine) values (co, motor)
      on conflict (company_id) do update set new_engine = excluded.new_engine;
    r := r || E'\n── motor nuevo: ' || case when motor then 'encendido' else 'apagado' end;
    t := pg_temp.como(sup1, format('select public.panic_route(%L, 14.7, -90.6, 12, %L, %L, null)', e1, t0, t0));
    select * into al from public.alerts where source = 'panic' and source_id = e1;
    select count(*) into n0 from public.push_outbox where subject_id = e1 and kind = 'panic';

    t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''text'', %L)', al.id, 'Estoy herido ' || motor));
    select * into al from public.alerts where id = al.id;
    select * into ev from public.panic_events where id = e1;
    r := r || E'\nM1 quien pidió auxilio puede escribir en su caso: ' || pg_temp.ok(t not like 'ERR%', t);
    r := r || E'\nM2 y no queda como quien lo atendió: ' || pg_temp.ok(al.first_response_at is null and al.first_response_by is null, al.first_response_name);
    r := r || E'\nM3 el pánico sigue rojo y sin atender: ' || pg_temp.ok(al.severity = 'red' and al.attend_state is null and ev.attended_at is null);
    r := r || E'\nM4 se avisa a los mismos que recibieron el SOS (supervisores, monitoreo y administración), nunca a él ni al guarda ni a otra empresa: '
           || pg_temp.ok(pg_temp.avisados('Estoy herido ' || motor) = pg_temp.lista(sup2, adm1, adm2, mon), pg_temp.avisados('Estoy herido ' || motor)::text);
    select count(*) into n from public.push_outbox where subject_id = e1 and kind = 'panic';
    r := r || E'\nM5 es un aviso normal, no otra sirena: '
           || pg_temp.ok(n = n0 and not exists (select 1 from public.push_outbox o where o.title like '💬%Estoy herido ' || motor || '%' and o.kind <> 'alert'));
    r := r || E'\nM6 a ellos les sale 1 sin leer, y a él nada: '
           || pg_temp.ok(pg_temp.sin_leer(sup2, al.id) = '1' and pg_temp.sin_leer(adm1, al.id) = '1' and pg_temp.sin_leer(mon, al.id) = '1'
                         and pg_temp.sin_leer(sup1, al.id) = '0' and pg_temp.sin_leer(supx, al.id) = '0' and pg_temp.sin_leer(gua, al.id) = '0',
                         concat_ws(' ', pg_temp.sin_leer(sup2, al.id), pg_temp.sin_leer(adm1, al.id), pg_temp.sin_leer(mon, al.id), pg_temp.sin_leer(sup1, al.id), pg_temp.sin_leer(supx, al.id)));

    -- En la prueba todo pasa en el mismo instante; en la vida real contestan después de que él escribió.
    update public.alert_staff_reads set read_at = now() - interval '1 second' where alert_id = al.id and user_id = sup1;
    t := pg_temp.como(sup2, format('select public.alert_respond(%L, ''text'', %L)', al.id, 'Ya salgo ' || motor));
    select * into al from public.alerts where id = al.id;
    r := r || E'\nM7 cuando otro contesta, la primera respuesta es de ese otro: ' || pg_temp.ok(al.first_response_by = sup2, al.first_response_name);
    r := r || E'\nM8 y le llega solo a quien pidió auxilio, con su mensaje sin leer: '
           || pg_temp.ok(pg_temp.avisados('Ya salgo ' || motor) = array[sup1] and pg_temp.sin_leer(sup1, al.id) = '1' and pg_temp.sin_leer(sup2, al.id) = '0',
                         pg_temp.avisados('Ya salgo ' || motor)::text || ' ' || pg_temp.sin_leer(sup1, al.id));
    t := pg_temp.como(sup1, format('select public.alert_mark_seen(%L)', al.id));
    r := r || E'\nM9 al abrirlo queda leído: ' || pg_temp.ok(pg_temp.sin_leer(sup1, al.id) = '0');
    -- Repetir lo mismo no es "nada nuevo": quien está herido insiste, y otro puede contestar con las mismas palabras.
    t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''text'', %L)', al.id, 'Ayuda ' || motor));
    t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''text'', %L)', al.id, 'Ayuda ' || motor));
    select count(*) into n from public.alert_messages m where m.alert_id = al.id and m.author_id = sup1 and m.body = 'Ayuda ' || motor;
    select count(*) into n2 from public.push_outbox o where o.user_id = adm1 and o.title like '💬%Ayuda ' || motor || '%';
    r := r || E'\nM10 si escribe lo mismo otra vez, se guarda y se avisa otra vez: ' || pg_temp.ok(n = 2 and n2 = 2, n || ' guardados, ' || n2 || ' avisos');
    t := pg_temp.como(sup2, format('select public.alert_respond(%L, ''text'', %L)', al.id, 'Ayuda ' || motor));
    select count(*) into n from public.alert_messages m where m.alert_id = al.id and m.author_id = sup2 and m.body = 'Ayuda ' || motor;
    select count(*) into n2 from public.push_outbox o where o.user_id = sup1 and o.title like '💬%Ayuda ' || motor || '%';
    r := r || E'\nM11 [C211] si otro contesta con las mismas palabras, se guarda y le llega a quien pidió auxilio: ' || pg_temp.ok(n = 1 and n2 = 1, n || ' guardados, ' || n2 || ' avisos');
    t := pg_temp.como(sup2, format('select public.case_close(%L, ''justified'', null, ''ayuda dada'')', al.id));
  end loop;

  -- El SOS del administrador: la misma regla.
  t := pg_temp.como(adm1, format('select public.panic_route(%L, 14.7, -90.6, 12, %L, %L, null)', e2, t0, t0));
  select * into al from public.alerts where source = 'panic' and source_id = e2;
  t := pg_temp.como(adm1, format('select public.alert_respond(%L, ''text'', ''Me siguen'')', al.id));
  select * into al from public.alerts where id = al.id;
  r := r || E'\nA1 el SOS del administrador: no queda como su propia ayuda y se avisa a los demás: '
         || pg_temp.ok(al.first_response_at is null and pg_temp.avisados('Me siguen') = pg_temp.lista(sup1, sup2, adm2, mon), pg_temp.avisados('Me siguen')::text);
  t := pg_temp.como(mon, format('select public.alert_respond(%L, ''ack'')', al.id));
  select * into al from public.alerts where id = al.id;
  r := r || E'\nA2 un "Entendido" de monitoreo cuenta como primera respuesta y le llega a quien pidió auxilio: '
         || pg_temp.ok(al.first_response_by = mon and pg_temp.avisados('Entendido') = array[adm1], pg_temp.avisados('Entendido')::text);

  -- El pánico de un guarda no cambia: su conversación ya avisaba, y no se avisa dos veces.
  t := pg_temp.como(gua, format('select public.trigger_panic(%L, %L, null, 14.6, -90.5, now())', eg, s));
  select * into al from public.alerts where source = 'panic' and source_id = eg;
  t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''text'', ''Voy por la puerta norte'')', al.id));
  select count(*) into n from public.push_outbox o where o.title like '%Voy por la puerta norte%' or o.body like '%Voy por la puerta norte%';
  r := r || E'\nG1 al guarda le llega una sola vez lo que le escriben, por el camino de siempre: '
         || pg_temp.ok(al.guard_id = gua and n = 1 and exists (select 1 from public.push_outbox o where o.user_id = gua and o.kind = 'alert_response'), n || ' ' || t);

  t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''text'', ''Voy por la puerta norte'')', al.id));
  select count(*) into n from public.push_outbox o where o.user_id = gua and o.kind = 'alert_response';
  r := r || E'\nG2 si se le escribe lo mismo otra vez, también le llega: ' || pg_temp.ok(n = 2, n || ' avisos');
  t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''help'')', al.id));
  t := pg_temp.como(sup1, format('select public.alert_respond(%L, ''help'')', al.id));
  select count(*) into n from public.alert_messages m where m.alert_id = al.id and m.kind = 'help';
  r := r || E'\nG3 un botón rápido repetido sigue contando una sola vez: ' || pg_temp.ok(n = 1, n || ' ' || t);

  raise exception E'\nINFORME:\n%', r;
end $$;
