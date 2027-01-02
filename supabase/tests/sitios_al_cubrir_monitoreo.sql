-- Con qué papel mira y actúa una persona en un sitio (dueñas: private.site_role, private.acting_role, public.alert_view_role) y
-- en qué va su relevo de monitoreo (public.monitor_relief_state). Casos C1 a C15, C17 a C20 y C33 a C39 de
-- docs/disenos/sitios-al-cubrir-monitoreo.md. Todo se pregunta como lo hace el teléfono, con la sesión de cada persona, y lo que
-- hace quien cubre se compara lado a lado con el operador. Datos propios; termina en error con el INFORME y todo se deshace.
-- Esperado: todo "ok".
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_client uuid default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username, client_id)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end,
          case when p_role = 'guard' then 'g' || left(replace(u::text, '-', ''), 10) end, p_client);
  -- Con teléfono donde recibir el aviso: sin él, toda alerta sube sola a la administración al nacer.
  if p_role <> 'client' then
    insert into auth.sessions (id, user_id) values (u, u);
    insert into public.device_tokens (user_id, company_id, token, session_id) values (u, p_co, 'ficha-' || u, u);
  end if;
  return u;
end $f$;
-- Lo que contesta la base a esa persona: el texto, o "ERROR código mensaje".
create function pg_temp.como(p uuid, q text) returns text language plpgsql as $f$
declare x text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin execute q into x; exception when others then x := 'ERROR ' || sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{}', true);
  return x;
end $f$;
-- Una función interna, con la sesión de esa persona.
create function pg_temp.adentro(p uuid, q text) returns text language plpgsql as $f$
declare x text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  begin execute q into x; exception when others then x := 'ERROR ' || sqlstate || ' ' || sqlerrm; end;
  perform set_config('request.jwt.claims', '{}', true);
  return x;
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean, dio text default null) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' || coalesce('  [' || dio || ']', '') end $f$;
-- La lista de Sitios: nombre, "+" si es de los suyos, "-" si no, y "v" con las visitas dentro si se las dan.
create function pg_temp.sitios(p uuid) returns text language sql as $f$
  select pg_temp.como(p, $q$select coalesce(string_agg((x ->> 'name') || case x ->> 'mine' when 'true' then '+' when 'false' then '-' else '?' end
    || coalesce('v' || (x ->> 'inside'), ''), ' ' order by x ->> 'name'), 'ninguno') from jsonb_array_elements(public.supervisor_overview()) x$q$) $f$;
create function pg_temp.nombres(p uuid) returns text language sql as $f$
  select pg_temp.como(p, $q$select coalesce(string_agg(x ->> 'name', ' ' order by x ->> 'name'), 'ninguno') from jsonb_array_elements(public.supervisor_overview()) x$q$) $f$;
create function pg_temp.cuenta(p uuid) returns text language sql as $f$
  select pg_temp.como(p, $q$select (j ->> 'numero') || '/' || (j ->> 'rojas') || '/' || (j ->> 'por_atender') from (select public.my_alert_counts() j) x$q$) $f$;
create function pg_temp.relevo(p uuid) returns text language sql as $f$
  select pg_temp.como(p, $q$select public.monitor_relief_state() ->> 'state'$q$) $f$;
create function pg_temp.papel(p uuid, a uuid) returns text language sql as $f$
  select pg_temp.como(p, format('select a.alert_view_role from public.alerts a where a.id = %L', a)) $f$;
create function pg_temp.alerta(p_co uuid, p_site uuid, p_title text, p_guard uuid default null) returns uuid language sql as $f$
  insert into public.alerts (company_id, site_id, guard_id, severity, source, kind, title)
  values (p_co, p_site, p_guard, 'red', 'other', 'incidente', p_title) returning id $f$;
create function pg_temp.cubrir(p_quien uuid, p_admin uuid) returns text language plpgsql as $f$
begin
  return pg_temp.como(p_quien, format('select public.monitor_code_redeem(%L)::text', pg_temp.como(p_admin, 'select public.monitor_code_create(12) ->> ''code''')));
end $f$;
-- Un turno que ya empezó sin nadie, de un guarda nuevo, con su alerta: lo que se manda a cubrir.
create function pg_temp.turno(p_co uuid, p_site uuid) returns uuid language plpgsql as $f$
declare s uuid := gen_random_uuid(); p_guard uuid := pg_temp.mk('guard', p_co, 'Titular'); p_post uuid;
begin
  -- Cada turno, en su puesto: dos a la vez no caben en uno.
  insert into public.site_posts (company_id, site_id, name) values (p_co, p_site, 'Garita ' || left(s::text, 4)) returning id into p_post;
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (s, p_co, p_site, p_post, p_guard, now() - interval '1 hour', now() + interval '5 hours');
  insert into public.alerts (company_id, site_id, shift_id, guard_id, severity, source, source_id, kind, title)
  values (p_co, p_site, s, p_guard, 'red', 'late_start', md5(s::text || 'late')::uuid, 'puesto_sin_guarda', 'Puesto sin guarda');
  return s;
end $f$;
create function pg_temp.quitar_turno(p uuid) returns void language plpgsql as $f$
begin
  update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now(), cover_state = null, cover_event = null, cover_shift = null, cover_by = null
   where shift_id = p or source_id = md5(p::text || 'late')::uuid;
  update public.shifts set cancelled = true where id = p;
end $f$;
create function pg_temp.puede_cambiar(p uuid, p_site uuid, p_shift uuid) returns text language sql as $f$
  select pg_temp.adentro(p, format('select private.cover_can_replace(%L, e.actor_id, e.actor_role)::text from public.shift_events e
    where e.shift_id = %L and e.event = ''covered'' order by e.happened_at desc limit 1', p_site, p_shift)) $f$;

do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid(); cl uuid := gen_random_uuid();
  uno uuid := gen_random_uuid(); dos uuid := gen_random_uuid(); tres uuid := gen_random_uuid(); ajena uuid := gen_random_uuid();
  apagado uuid := gen_random_uuid(); propuesta uuid := gen_random_uuid(); suyo_apagado uuid := gen_random_uuid(); suya_propuesta uuid := gen_random_uuid();
  sup uuid; sup2 uuid; dosa uuid; mon uuid; adm uuid; adm2 uuid; sa uuid; gua uuid; cli uuid; sup_otra uuid;
  titular uuid; pedro uuid; juan uuid; w uuid;
  a uuid; a1 uuid; a2 uuid; ruta uuid; pan uuid; nov uuid; nov2 uuid; sh uuid; sh1 uuid; s uuid; m uuid; e uuid;
  k text; v text; v2 text; antes text; antes_n text; codigo text; q text; dif text;
  r text := '';
begin
  insert into public.companies (id, name) values (co, 'Prueba sitios'), (co2, 'Otra empresa');
  insert into public.company_modules (company_id, module, enabled)
  select c, key, true from public.modules, unnest(array[co, co2]) c where not always_on
  on conflict (company_id, module) do update set enabled = true;
  insert into public.clients (id, company_id, name) values (cl, co, 'Cliente');
  insert into public.sites (id, company_id, name, lat, lng, radius_m, visitor_control) values
    (uno, co, 'Uno', 14.6, -90.5, 200, true), (dos, co, 'Dos', 14.7, -90.6, 200, true), (tres, co, 'Tres', 14.8, -90.7, 200, false),
    (ajena, co2, 'Ajena', 14.9, -90.8, 200, false), (apagado, co, 'Apagado', 14.6, -90.6, 200, false), (propuesta, co, 'Propuesta', 14.6, -90.7, 200, false),
    (suyo_apagado, co, 'SuyoApagado', 14.6, -90.8, 200, false), (suya_propuesta, co, 'SuyaPropuesta', 14.6, -90.9, 200, false);
  update public.sites set active = false where id in (apagado, suyo_apagado);
  update public.sites set active = false, status = 'draft' where id in (propuesta, suya_propuesta);
  sup := pg_temp.mk('supervisor', co, 'Sahir'); sup2 := pg_temp.mk('supervisor', co, 'Otro'); dosa := pg_temp.mk('supervisor', co, 'Supervisora de Dos');
  mon := pg_temp.mk('monitoreo', co, 'Operador'); adm := pg_temp.mk('company_admin', co, 'Administradora'); sa := pg_temp.mk('super_admin', null, 'Súper');
  adm2 := pg_temp.mk('company_admin', co2, 'Otra admin'); sup_otra := pg_temp.mk('supervisor', co2, 'Otra supervisora');
  gua := pg_temp.mk('guard', co, 'Guarda'); cli := pg_temp.mk('client', co, 'Cliente', cl);
  titular := pg_temp.mk('guard', co, 'Titular'); pedro := pg_temp.mk('guard', co, 'Pedro'); juan := pg_temp.mk('guard', co, 'Juan');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values
    (sup, uno, co), (sup, suyo_apagado, co), (sup, suya_propuesta, co), (dosa, dos, co), (sup_otra, ajena, co2);
  a1 := pg_temp.alerta(co, uno, 'En Uno'); a2 := pg_temp.alerta(co, dos, 'En Dos');
  perform pg_temp.alerta(co2, ajena, 'En Ajena');

  -- ───── Antes de cubrir ─────
  antes := pg_temp.sitios(sup); antes_n := pg_temp.cuenta(sup);
  r := pg_temp.t(r, 'C13 sin cubrir, solo los suyos', pg_temp.nombres(sup) = 'SuyaPropuesta SuyoApagado Uno', antes);
  r := pg_temp.t(r, 'C20 nunca cubrió: ninguno', pg_temp.relevo(sup) = 'ninguno', pg_temp.relevo(sup));
  r := pg_temp.t(r, 'C11 el administrador ve todos los de su empresa y el operador los activos',
    pg_temp.nombres(adm) = 'Apagado Dos Propuesta SuyaPropuesta SuyoApagado Tres Uno' and pg_temp.nombres(mon) = 'Dos Tres Uno', pg_temp.nombres(adm) || ' | ' || pg_temp.nombres(mon));
  v := pg_temp.nombres(sa);
  r := pg_temp.t(r, 'C11 el súper admin ve los de todas las empresas', v ~ '\mAjena\M' and v ~ '\mUno\M' and v ~ '\mApagado\M', v);
  r := pg_temp.t(r, 'C11 guarda y cliente siguen rechazados', pg_temp.nombres(gua) like 'ERROR 42501%' and pg_temp.nombres(cli) like 'ERROR 42501%', pg_temp.nombres(gua));

  -- ───── Códigos que no valen (C4) ─────
  v := pg_temp.como(sup, 'select public.monitor_code_redeem(''NOEXISTE'') ->> ''reason''');
  codigo := pg_temp.como(adm, 'select public.monitor_code_create(12) ->> ''code''');
  update public.monitor_codes set expires_at = now() - interval '1 second' where code = codigo;
  v2 := pg_temp.como(sup, format('select public.monitor_code_redeem(%L) ->> ''reason''', codigo));
  r := pg_temp.t(r, 'C4 código inválido o vencido: no cubre y sigue con lo suyo', v = 'invalido' and v2 = 'invalido' and pg_temp.sitios(sup) = antes and pg_temp.relevo(sup) = 'ninguno', v || ' ' || v2);
  codigo := pg_temp.como(adm, 'select public.monitor_code_create(12) ->> ''code''');
  perform pg_temp.como(sup, format('select public.monitor_code_redeem(%L)::text', codigo));
  v := pg_temp.como(sup2, format('select public.monitor_code_redeem(%L) ->> ''reason''', codigo));
  r := pg_temp.t(r, 'C4 código ya usado por otro: no cubre', v = 'invalido' and pg_temp.nombres(sup2) = 'ninguno' and pg_temp.relevo(sup2) = 'ninguno', v);

  -- ───── Cubriendo ─────
  v := pg_temp.sitios(sup);
  r := pg_temp.t(r, 'C1 ve los tres; Uno es suyo, Dos y Tres no', v like '%Dos-%' and v like '%Tres-%' and v ~ '\mUno\+', v);
  r := pg_temp.t(r, 'C5 en Uno conserva las visitas, y sus propuestas y apagados siguen', v ~ 'Uno\+v0' and v ~ '\mSuyaPropuesta\+' and v ~ '\mSuyoApagado\+', v);
  r := pg_temp.t(r, 'C5 el número de alertas de Uno es el de antes',
    pg_temp.como(sup, 'select x ->> ''pending_alerts'' from jsonb_array_elements(public.supervisor_overview()) x where x ->> ''name'' = ''Uno''') = '1');
  r := pg_temp.t(r, 'C8 un sitio ajeno con visitas no dice cuántas hay', v !~ 'Dos-v', v);
  r := pg_temp.t(r, 'C9 los ajenos apagados o sin aprobar no salen', v !~ '\mApagado\M' and v !~ '\mPropuesta\M', v);
  r := pg_temp.t(r, 'C10 ninguno de otra empresa', v !~ 'Ajena', v);
  r := pg_temp.t(r, 'C13 el otro supervisor no ve nada nuevo', pg_temp.nombres(sup2) = 'ninguno', pg_temp.nombres(sup2));
  r := pg_temp.t(r, 'C20 vigente, y nadie ve el relevo de otro', pg_temp.relevo(sup) = 'vigente' and pg_temp.relevo(mon) = 'ninguno' and pg_temp.relevo(sup2) = 'ninguno', pg_temp.relevo(sup));
  r := pg_temp.t(r, 'C20 dice hasta cuándo', pg_temp.como(sup, 'select ((public.monitor_relief_state() ->> ''until'')::timestamptz > now() + interval ''11 hours'')::text') = 'true');

  -- ───── La cuenta de alertas (C12) ─────
  insert into public.alerts (company_id, site_id, severity, source, source_id, kind, title) values (co, null, 'red', 'panic', gen_random_uuid(), 'panic', 'SOS en ruta') returning id into ruta;
  r := pg_temp.t(r, 'C12 quien cubre cuenta lo mismo que el operador, con el SOS en ruta una sola vez', pg_temp.cuenta(sup) = pg_temp.cuenta(mon) and pg_temp.cuenta(sup) like '3/%', pg_temp.cuenta(sup) || ' contra ' || pg_temp.cuenta(mon));

  -- ───── Con qué papel actúa en cada alerta (C19 y C37) ─────
  v := concat_ws(' ', pg_temp.papel(sup, a1), pg_temp.papel(sup, a2), pg_temp.papel(sup, ruta), pg_temp.papel(mon, a1), pg_temp.papel(mon, a2), pg_temp.papel(mon, ruta), pg_temp.papel(adm, a2), pg_temp.papel(sa, a2));
  r := pg_temp.t(r, 'C19 el papel en Uno, en Dos y en el SOS en ruta', v = 'supervisor monitor supervisor monitor monitor monitor admin admin', v);

  -- ───── Novedades de Dos (C17) ─────
  foreach w in array array[mon, sup] loop
    k := case when w = mon then 'operador' else 'quien cubre' end;
    nov := gen_random_uuid(); nov2 := gen_random_uuid();
    insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at)
    values (nov, co, dos, titular, 'novedad', 'Portón con golpe', now()), (nov2, co, dos, titular, 'novedad', 'Luz fundida', now());
    v := concat_ws(' ', pg_temp.como(w, format('select count(*)::text from public.novelty_counts() c where to_jsonb(c)::text like %L', '%' || dos || '%')),
      pg_temp.como(w, format('select count(*)::text from public.site_novelties(%L)', dos)));
    r := pg_temp.t(r, 'C17 ' || k || ' ve las novedades de Dos', v !~ 'ERROR' and v ~ '^1 [1-9]', v);
    v := pg_temp.como(w, format('select public.novelty_to_incident(%L)::text', nov));
    r := pg_temp.t(r, 'C17 y C36 ' || k || ' la vuelve incidente, como monitoreo', v !~ 'ERROR'
      and (select x.author_role from public.alert_messages x join public.alerts y on y.id = x.alert_id where y.source_id = nov and x.author_id = w limit 1) = 'monitor', v);
    v := pg_temp.como(w, format('select public.novelty_mark_seen(%L)::text', dos));
    r := pg_temp.t(r, 'C17 ' || k || ' las marca vistas', coalesce(v, '') !~ 'ERROR', v);
    v := pg_temp.adentro(w, format('select private.novelty_can_manage(%L)::text', dos));
    r := pg_temp.t(r, 'C17 ' || k || ' no decide qué ve el cliente', coalesce(v, 'false') = 'false', v);
    update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now() where source_id = nov;
  end loop;

  -- ───── "Abrir caso" (C18) ─────
  foreach w in array array[mon, sup] loop
    a := pg_temp.alerta(co, dos, 'Para abrir');
    v := pg_temp.como(w, format('select public.alert_case_open(%L)::text', a));
    r := pg_temp.t(r, 'C18 abre el caso de Dos ' || case when w = mon then 'el operador' else 'quien cubre' end,
      v !~ 'ERROR' and (select case_no from public.alerts where id = a) is not null, v);
    update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now() where id = a;
  end loop;
  a := pg_temp.alerta(co, dos, 'Para abrir');
  r := pg_temp.t(r, 'C18 ni un supervisor que no cubre ni lleva Dos, ni otra empresa',
    pg_temp.como(sup2, format('select public.alert_case_open(%L)::text', a)) like 'ERROR 42501%' and pg_temp.como(adm2, format('select public.alert_case_open(%L)::text', a)) like 'ERROR 42501%'
    and pg_temp.como(sup_otra, format('select public.alert_case_open(%L)::text', a)) like 'ERROR 42501%');
  update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now() where id = a;
  v := pg_temp.como(sup2, format('select public.alert_case_open(%L)::text', ruta));
  r := pg_temp.t(r, 'C18 en un SOS en ruta puede cualquier supervisor de la empresa, y ninguno de otra', v !~ 'ERROR'
    and pg_temp.como(sup_otra, format('select public.alert_case_open(%L)::text', ruta)) like 'ERROR 42501%', v);

  -- ───── Mandar a cubrir, lado a lado (C33 y C34) ─────
  antes := null;
  for k, w, s in select * from (values ('operador en Dos', mon, dos), ('quien cubre en Dos', sup, dos), ('quien cubre en Uno', sup, uno)) x loop
    delete from public.push_outbox;
    sh := pg_temp.turno(co, s);
    v := pg_temp.como(w, format('select public.shift_cover(%L, %L, null, ''Titular no llegó'')::text', sh, pedro));
    v := coalesce(v, '') || (select coalesce(string_agg(p.full_name || ': ' || o.title, '; ' order by p.full_name, o.title), 'sin avisos')
                 from public.push_outbox o join public.profiles p on p.id = o.user_id where p.id <> w)
      || ' | anotado ' || coalesce((select string_agg(e2.actor_role, ',') from public.shift_events e2 where e2.shift_id = sh and e2.event = 'covered'), 'nada');
    if k = 'operador en Dos' then
      antes := v;
      r := pg_temp.t(r, 'C33 el operador manda a Pedro a Dos y la supervisora de Dos se entera', v like '%Supervisora de Dos: 🚗 Pedro va a cubrir Dos%' and v like '%anotado monitor', v);
      v2 := pg_temp.puede_cambiar(sup, dos, sh);
      r := pg_temp.t(r, 'C34 a quien mandó el operador lo puede cambiar quien cubre', v2 = 'true', v2);
    elsif k = 'quien cubre en Dos' then
      -- El operador recibe el suyo cuando manda otro; lo demás tiene que ser igual.
      r := pg_temp.t(r, 'C33 quien cubre manda a Pedro a Dos: los mismos avisos', regexp_replace(v, 'Operador: [^;|]*(; )?', '', 'g') = regexp_replace(antes, 'Sahir: [^;|]*(; )?', '', 'g'), v || '  contra  ' || antes);
      r := pg_temp.t(r, 'C33 la supervisora de Dos lee quién mandó y desde dónde',
        (select o.body from public.push_outbox o where o.user_id = dosa and o.dedupe_key like 'cover_sent:%') like 'Sahir (Monitoreo) mandó a Pedro a cubrir Garita ____.%',
        (select string_agg(o.body, ' / ') from public.push_outbox o where o.user_id = dosa));
      v2 := concat_ws(' ', pg_temp.puede_cambiar(mon, dos, sh), pg_temp.puede_cambiar(sup, dos, sh), pg_temp.puede_cambiar(dosa, dos, sh), pg_temp.puede_cambiar(adm, dos, sh));
      r := pg_temp.t(r, 'C34 a quien mandó quien cubre lo cambian el operador, él, la supervisora de Dos y la administración', v2 = 'true true true true', v2);
      sh1 := sh; -- C39 necesita que Pedro siga en camino: al siguiente se manda a otro.
    else
      r := pg_temp.t(r, 'C33 en Uno, que es suyo, manda como supervisor', v like '%anotado supervisor' and v not like '%Supervisora de Dos%', v);
    end if;
    if sh = sh1 then pedro := juan; else perform pg_temp.quitar_turno(sh); end if;
  end loop;
  -- A quien mandaron la supervisora de Dos o la administración no lo cambia ninguno de los dos.
  foreach w in array array[dosa, adm] loop
    sh := pg_temp.turno(co, tres);
    if w = dosa then insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (dosa, tres, co); end if;
    v := pg_temp.como(w, format('select public.shift_cover(%L, %L, null, ''Titular no llegó'')::text', sh, juan));
    v2 := concat_ws(' ', pg_temp.puede_cambiar(mon, tres, sh), pg_temp.puede_cambiar(sup, tres, sh));
    r := pg_temp.t(r, 'C34 a quien mandó ' || case when w = adm then 'la administración' else 'la supervisora del sitio' end || ' no lo cambian ni el operador ni quien cubre', v2 = 'false false', coalesce(v, '') || v2);
    perform pg_temp.quitar_turno(sh);
    delete from public.supervisor_sites where supervisor_id = dosa and site_id = tres;
  end loop;

  -- ───── Responder y anotar, lado a lado (C35, C36 y C37) ─────
  for k, w, s, v2 in select * from (values ('operador en Dos', mon, dos, 'monitor'), ('quien cubre en Dos', sup, dos, 'monitor'), ('quien cubre en Uno', sup, uno, 'supervisor')) x loop
    a := pg_temp.alerta(co, s, 'Portón abierto', gua);
    r := pg_temp.t(r, 'C37 ' || k || ': la alerta dice el papel con que va a quedar anotado', pg_temp.papel(w, a) = v2, pg_temp.papel(w, a));
    v := pg_temp.como(w, format('select public.alert_respond(%L, ''on_way'')::text', a));
    r := pg_temp.t(r, 'C35 ' || k || ': "Voy en camino" ' || case when v2 = 'monitor' then 'solo calla su teléfono: monitoreo no se mueve de su sitio' else 'queda en camino, con su hora' end,
      (select response_by = w and response_kind = 'on_way' and attend_state is not distinct from case when v2 = 'monitor' then null else 'en_camino' end from public.alerts where id = a),
      coalesce(v, '') || (select coalesce(attend_state, 'nadie') from public.alerts where id = a));
    v := concat_ws(' ', pg_temp.como(w, format('select public.alert_contact_guard(%L, %L)::text', a, titular)),
      pg_temp.como(w, format('select public.alert_respond(%L, ''text'', ''¿Cómo va?'')::text', a)),
      pg_temp.como(w, format('select public.case_escalate(%L, ''Que lo vea la administración'')::text', a)));
    dif := (select string_agg(distinct x.author_role, ',') from public.alert_messages x where x.alert_id = a and x.author_id = w)
      || '/' || (select string_agg(distinct x.actor_role, ',') from public.alert_case_events x where x.alert_id = a and x.actor_id = w)
      || '/' || (select string_agg(distinct x.author_label, ',') from public.site_log x where x.author_id = w and x.site_id = s and x.body like 'Portón abierto%');
    r := pg_temp.t(r, 'C36 ' || k || ': responder, llamar al guarda y pasar al administrador quedan con el mismo papel', v !~ 'ERROR'
      and dif = v2 || '/' || v2 || '/' || case when v2 = 'monitor' then 'Monitoreo' else 'Supervisor' end, v || ' ' || coalesce(dif, 'nada'));
    a := pg_temp.alerta(co, s, 'Para cerrar', gua);
    v := pg_temp.como(w, format('select public.case_close(%L, ''justified'', null, ''Se revisó'')::text', a));
    r := pg_temp.t(r, 'C36 ' || k || ': cerrar', (select closed_role from public.alerts where id = a) = v2, coalesce(v, '') || (select closed_role from public.alerts where id = a));
    sh := pg_temp.turno(co, s);
    v := pg_temp.como(w, format('select public.mark_arrival(%L, ''Está en el puesto'')::text', sh));
    r := pg_temp.t(r, 'C36 ' || k || ': marcar llegada', coalesce(v, '') !~ 'ERROR'
      and (select string_agg(distinct x.actor_role, ',') from public.shift_events x where x.shift_id = sh and x.actor_id = w) = v2,
      coalesce(v, '') || (select string_agg(distinct x.event || ' ' || x.actor_role, ',') from public.shift_events x where x.shift_id = sh));
    perform pg_temp.quitar_turno(sh);
  end loop;
  v := pg_temp.como(sup, format('select public.alert_respond(%L, ''text'', ''Voy llamando'')::text', ruta));
  dif := (select string_agg(distinct x.author_role, ',') from public.alert_messages x where x.alert_id = ruta and x.author_id = sup);
  r := pg_temp.t(r, 'C37 en un SOS en ruta queda anotado como dice la alerta', dif = pg_temp.papel(sup, ruta) and dif = 'supervisor', coalesce(v, '') || coalesce(dif, 'nada'));

  -- ───── Mandar a cubrir y ver rondas, por persona y por estado del relevo (C15) ─────
  q := 'select coalesce(private.cover_sender(%1$L), ''-'') || ''/'' || private.can_see_rounds(%1$L)::text';
  v := concat_ws(' ', pg_temp.adentro(sup, format(q, uno)), pg_temp.adentro(sup, format(q, dos)), pg_temp.adentro(mon, format(q, dos)), pg_temp.adentro(adm, format(q, dos)), pg_temp.adentro(sup2, format(q, dos)), pg_temp.adentro(adm2, format(q, dos)));
  r := pg_temp.t(r, 'C15 con el relevo abierto', v = 'manager/true monitor/true monitor/true manager/true -/false -/false', v);

  -- ───── Pánico en Dos: como antes (C38) ─────
  insert into public.alerts (company_id, site_id, severity, source, source_id, kind, title) values (co, dos, 'red', 'panic', gen_random_uuid(), 'panic', 'Pánico') returning id into pan;
  v := concat_ws(' ', pg_temp.papel(sup, pan), pg_temp.papel(mon, pan), pg_temp.papel(adm, pan), pg_temp.papel(dosa, pan));
  r := pg_temp.t(r, 'C38 en un pánico el papel sale de la cuenta, como en su alarma', v = 'supervisor monitor admin supervisor', v);
  update public.alerts set case_state = 'closed', closed_at = now(), resolved_at = now() where id = pan;

  -- ───── Módulo apagado con el relevo abierto (C7) ─────
  update public.company_modules set enabled = false where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C7 módulo apagado: quien cubre ve lo suyo y el operador nada', pg_temp.nombres(sup) = 'SuyaPropuesta SuyoApagado Uno' and pg_temp.nombres(mon) = 'ninguno', pg_temp.nombres(sup) || ' | ' || pg_temp.nombres(mon));
  r := pg_temp.t(r, 'C20 módulo apagado', pg_temp.relevo(sup) = 'modulo_apagado', pg_temp.relevo(sup));
  v := concat_ws(' ', pg_temp.adentro(sup, format(q, uno)), pg_temp.adentro(sup, format(q, dos)), pg_temp.adentro(mon, format(q, dos)));
  r := pg_temp.t(r, 'C15 con el módulo apagado', v = 'manager/true -/false -/false', v);
  update public.company_modules set enabled = true where company_id = co and module = 'monitoreo';
  r := pg_temp.t(r, 'C7 al encenderlo vuelven', pg_temp.nombres(sup) = 'Dos SuyaPropuesta SuyoApagado Tres Uno' and pg_temp.nombres(mon) = 'Dos Tres Uno', pg_temp.nombres(sup) || ' | ' || pg_temp.nombres(mon));

  -- ───── Sin sitios propios (C6) ─────
  delete from public.supervisor_sites where supervisor_id = sup;
  r := pg_temp.t(r, 'C6 sin sitios propios, cubriendo ve los tres', pg_temp.sitios(sup) = 'Dos- Tres- Uno-', pg_temp.sitios(sup));
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, uno, co);

  -- ───── Vence (C3) ─────
  update public.monitor_covers set expires_at = now() - interval '1 second' where user_id = sup;
  r := pg_temp.t(r, 'C3 al vencer, solo Uno', pg_temp.nombres(sup) = 'Uno' and pg_temp.relevo(sup) = 'vencio', pg_temp.nombres(sup) || ' ' || pg_temp.relevo(sup));
  v := concat_ws(' ', pg_temp.adentro(sup, format(q, uno)), pg_temp.adentro(sup, format(q, dos)));
  r := pg_temp.t(r, 'C15 con el relevo vencido', v = 'manager/true -/false', v);
  update public.monitor_covers set expires_at = now() - interval '13 hours' where user_id = sup;
  r := pg_temp.t(r, 'C20 pasadas 12 horas, ninguno', pg_temp.relevo(sup) = 'ninguno', pg_temp.relevo(sup));

  -- ───── Dos relevos seguidos y terminar (C2, C12, C17, C20 y C39) ─────
  -- La prueba corre en un solo instante: el primero se guarda con una hora anterior, como en la vida real.
  update public.monitor_covers set expires_at = now() + interval '2 hours', created_at = now() - interval '3 hours' where user_id = sup;
  v := pg_temp.cubrir(sup, adm);
  r := pg_temp.t(r, 'C20 dos relevos seguidos: manda el último', pg_temp.relevo(sup) = 'vigente', v || pg_temp.relevo(sup));
  v := pg_temp.puede_cambiar(sup, dos, sh1);
  perform pg_temp.como(sup, 'select public.monitor_cover_end()::text');
  r := pg_temp.t(r, 'C2 al terminar, solo Uno', pg_temp.nombres(sup) = 'Uno' and pg_temp.relevo(sup) = 'terminado', pg_temp.nombres(sup) || ' ' || pg_temp.relevo(sup));
  r := pg_temp.t(r, 'C12 al terminar cuenta lo suyo y el SOS en ruta', pg_temp.cuenta(sup) not like 'ERROR%' and pg_temp.cuenta(sup) <> pg_temp.cuenta(mon), pg_temp.cuenta(sup) || ' contra ' || pg_temp.cuenta(mon));
  r := pg_temp.t(r, 'C17 y C18 al terminar, rechazado en Dos', pg_temp.como(sup, format('select count(*)::text from public.site_novelties(%L)', dos)) like 'ERROR 42501%'
    and pg_temp.como(sup, format('select public.alert_case_open(%L)::text', a2)) like 'ERROR 42501%');
  v2 := concat_ws(' ', v, pg_temp.puede_cambiar(sup, dos, sh1), pg_temp.puede_cambiar(mon, dos, sh1), pg_temp.puede_cambiar(dosa, dos, sh1), pg_temp.puede_cambiar(adm, dos, sh1));
  r := pg_temp.t(r, 'C39 su relevo termina: Pedro sigue en camino y él ya no lo cambia; los demás sí', v2 = 'true false true true true'
    and (select count(*) from public.shift_events x where x.shift_id = sh1 and x.event = 'covered') = 1
    and not exists (select 1 from public.shift_events x where x.shift_id = sh1 and x.event = 'cover_ended'), v2);
  update public.monitor_covers set ended_at = now() - interval '13 hours' where user_id = sup;
  r := pg_temp.t(r, 'C20 terminado hace más de 12 horas: ninguno', pg_temp.relevo(sup) = 'ninguno', pg_temp.relevo(sup));
  delete from public.supervisor_sites where supervisor_id = sup;
  r := pg_temp.t(r, 'C6 sin sitios propios, al terminar ninguno', pg_temp.nombres(sup) = 'ninguno', pg_temp.nombres(sup));

  -- ───── Desactivan a quien cubre (C14) ─────
  v := pg_temp.cubrir(sup, adm);
  update public.profiles set active = false where id = sup;
  r := pg_temp.t(r, 'C14 con la cuenta desactivada, la base lo rechaza', pg_temp.nombres(sup) like 'ERROR 42501%' and pg_temp.relevo(sup) <> 'vigente', pg_temp.nombres(sup) || ' ' || pg_temp.relevo(sup));

  -- ───── Quién puede llamar a las funciones nuevas ─────
  v := (select string_agg(p.proname || case when has_function_privilege('anon', p.oid, 'execute') then ' cualquiera' when has_function_privilege('authenticated', p.oid, 'execute') then ' con sesión' else ' nadie' end, ', ' order by p.proname)
          from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname in ('public', 'private') and p.proname in ('site_role', 'acting_role', 'alert_view_role', 'monitor_relief_state'));
  r := pg_temp.t(r, 'Permisos de las funciones nuevas', v = 'acting_role nadie, alert_view_role con sesión, monitor_relief_state con sesión, site_role nadie', v);

  raise exception E'\nINFORME:%', r;
end $$;
