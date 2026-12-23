-- Prueba: quien pide auxilio no es su propia ayuda (falla 1 de fallas-pantalla-pr199-206, contrato de alertas §6).
-- Caso exacto: el supervisor de un sitio aprieta SOS ahí mismo y después toca "VOY EN CAMINO" sobre su propio pánico.
-- Antes el servidor lo aceptaba y el pánico quedaba atendido por él mismo (dejaba de repetirse a los demás).
-- Se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid();
  e4 uuid := gen_random_uuid(); e5 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid(); e3 uuid := gen_random_uuid();
  r text := ''; uid uuid; ok boolean; res jsonb; ev public.panic_events%rowtype; al public.alerts%rowtype; n0 int; n1 int; v_err text; v_code text;
begin
  insert into public.companies (id, name) values (co, 'Empresa SOS propio');
  foreach uid in array array[sup, sup2, adm, adm2] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup que pide auxilio', sup || '@prueba.invalid', null),
    (sup2, co, 'supervisor', 'Sup que ayuda', sup2 || '@prueba.invalid', null),
    (adm, co, 'company_admin', 'Admin SOS', adm || '@prueba.invalid', null),
    -- Segundo administrador: con otro administrador activo, el caso propio lo cierra ese otro. El único administrador
    -- sí cierra el suyo (casos U, al final).
    (adm2, co, 'company_admin', 'Admin Dos', adm2 || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio SOS', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s, co);

  -- El supervisor aprieta SOS en su sitio.
  perform pg_temp.as_user(sup);
  perform public.trigger_panic(e1, s, null, 14.6, -90.5, now());
  reset role;
  select * into ev from public.panic_events where id = e1;
  r := r || 'P0 el pánico del supervisor nació a su nombre: ' || case when ev.sender_id = sup and ev.attended_at is null then 'ok' else 'FALLA' end;

  -- A quién le suena: nunca a quien lo envió (regla que ya existía; aquí queda vigilada con este caso).
  r := r || E'\nP1 no le suena a quien lo envió y sí al otro supervisor: ' ||
       case when not exists (select 1 from private.panic_audience(e1, 'first') a where a.user_id = sup)
             and exists (select 1 from private.panic_audience(e1, 'first') a where a.user_id = sup2) then 'ok' else 'FALLA' end;

  -- Toca "VOY EN CAMINO" sobre su propio pánico: rechazado, con palabras.
  select count(*) into n0 from public.push_outbox where company_id = co and kind = 'alert_response';
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    ok := public.attend_panic(e1);
    v_err := 'aceptado (' || ok::text || ')';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nP2 atender el pánico propio se rechaza: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP3 el pánico sigue sin atender: ' ||
       case when ev.attended_at is null and ev.attended_by is null and ev.help_eta is null then 'ok' else 'FALLA' end;
  r := r || E'\nP4 su alerta no pasó a "en camino": ' ||
       case when not exists (select 1 from public.alerts a where a.source = 'panic' and a.source_id = e1 and a.attend_state is not null)
            then 'ok' else 'FALLA' end;
  select count(*) into n1 from public.push_outbox where company_id = co and kind = 'alert_response';
  r := r || E'\nP5 no se le avisó "Ayuda en camino" a sí mismo: ' || case when n1 = n0 then 'ok' else 'FALLA' end;
  r := r || E'\nP6 no quedó anotado como atendido en la bitácora de cambios: ' ||
       case when not exists (select 1 from public.audit_log l where l.action = 'panic_attended' and l.detail = e1::text) then 'ok' else 'FALLA' end;

  -- La regla vive en la tabla: tampoco entra por otro camino (una función nueva, una corrección a mano).
  v_code := null;
  begin
    update public.panic_events set attended_by = sup, attended_at = now() where id = e1;
  exception when check_violation then v_code := 'check';
  end;
  r := r || E'\nP7 la tabla no acepta que quien lo envió figure como quien atiende: ' || case when v_code = 'check' then 'ok' else 'FALLA' end;
  v_code := null;
  begin
    update public.panic_events set help_arrived_by = sup, help_arrived_at = now() where id = e1;
  exception when check_violation then v_code := 'check';
  end;
  r := r || E'\nP8 ni como quien llegó a ayudar: ' || case when v_code = 'check' then 'ok' else 'FALLA' end;

  -- Control: otra persona sí lo atiende, y a quien lo envió le llega "Ayuda en camino".
  perform pg_temp.as_user(sup2);
  ok := public.attend_panic(e1);
  reset role;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP9 otro supervisor del sitio sí lo atiende: ' || case when ok and ev.attended_by = sup2 then 'ok' else 'FALLA' end;
  select count(*) into n1 from public.push_outbox where company_id = co and kind = 'alert_response' and user_id = sup;
  r := r || E'\nP10 y a quien lo envió le llega "Ayuda en camino": ' || case when n1 >= 1 then 'ok' else 'FALLA' end;

  -- Con la ayuda ya en camino, quien lo envió tampoco marca la llegada por ella.
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    res := public.panic_arrive(e1, 14.6, -90.5);
    v_err := 'aceptado ' || res::text;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP11 quien lo envió no marca "Llegué al sitio" de su propio pánico: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' and ev.help_arrived_at is null then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  perform pg_temp.as_user(sup2);
  res := public.panic_arrive(e1, 14.6, -90.5);
  reset role;
  r := r || E'\nP12 quien va a ayudar sí la marca: ' || case when (res ->> 'ok')::boolean then 'ok' else 'FALLA ' || res::text end;

  -- Quien lo envió tampoco cierra su caso (Isaac, 2026-12-22): lo da por terminado otra persona.
  select * into al from public.alerts where source = 'panic' and source_id = e1;
  perform pg_temp.as_user(sup);
  ok := (select public.alert_own_panic(a) from public.alerts a where a.id = al.id);
  reset role;
  perform pg_temp.as_user(sup2);
  ok := ok and not (select public.alert_own_panic(a) from public.alerts a where a.id = al.id);
  reset role;
  r := r || E'\nP14 la pantalla sabe que el caso es de quien lo envió, y solo de él: ' || case when ok then 'ok' else 'FALLA' end;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    perform public.case_close(al.id, 'justified', null, 'ya pasó, falsa alarma');
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  select * into ev from public.panic_events where id = e1;
  select * into al from public.alerts where id = al.id;
  r := r || E'\nP15 quien envió el pánico no cierra su propio caso: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  r := r || E'\nP16 y el pánico y su caso siguen abiertos: ' ||
       case when ev.closed_at is null and al.case_state <> 'closed' and al.resolved_at is null then 'ok' else 'FALLA' end;
  -- Por cualquier otro camino que resuelva el aviso, tampoco (la regla vive donde el pánico se cierra).
  v_code := null;
  begin
    perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
    update public.alerts set resolved_at = now(), resolved_by = sup where id = al.id;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  r := r || E'\nP17 ni resolviendo el aviso por otro camino: ' || case when v_code = '42501' then 'ok' else 'FALLA' end;
  perform pg_temp.as_user(adm);
  perform public.case_close(al.id, 'justified', null, 'atendido, sin novedad');
  reset role;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nP18 el administrador sí lo cierra, y el pánico queda cerrado: ' || case when ev.closed_at is not null then 'ok' else 'FALLA' end;

  -- Ni lo reabre ni le cambia el resultado (aquí hay otro administrador activo).
  perform pg_temp.as_user(adm);
  perform public.trigger_panic(e3, s, null, 14.6, -90.5, now());
  reset role;
  select * into al from public.alerts where source = 'panic' and source_id = e3;
  perform pg_temp.as_user(sup2);
  perform public.case_close(al.id, 'justified', null, 'atendido por el supervisor');
  reset role;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(adm);
    perform public.case_reopen(al.id, 'quiero reabrir mi propio caso');
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nP19 quien envió el pánico no reabre su caso ya cerrado: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  v_err := null; v_code := null;
  begin
    -- Escritura directa con su identidad: la regla vive en el aviso, no en cada función (case_change pide un guarda
    -- para registrar una falta y este pánico no lo tiene).
    perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
    update public.alerts set case_outcome = 'fault' where id = al.id;
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  select * into al from public.alerts where id = al.id;
  r := r || E'\nP20 ni le cambia el resultado: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' and al.case_state = 'closed' and al.case_outcome = 'justified' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;

  -- El mismo supervisor sigue atendiendo los pánicos de los demás (aquí, el del otro supervisor).
  perform pg_temp.as_user(sup2);
  perform public.trigger_panic(e2, s, null, 14.6, -90.5, now());
  reset role;
  perform pg_temp.as_user(sup);
  ok := public.attend_panic(e2);
  reset role;
  r := r || E'\nP13 y sigue atendiendo el pánico de otra persona: ' || case when ok then 'ok' else 'FALLA' end;

  -- ───────── Atender o llegar por las funciones del aviso (alert_arrive, alert_respond), no solo por las del pánico ─────────
  perform pg_temp.as_user(sup);
  perform public.trigger_panic(e4, s, null, 14.6, -90.5, now());
  reset role;
  select * into al from public.alerts where source = 'panic' and source_id = e4;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    res := public.alert_arrive(al.id, 14.6, -90.5);
    v_err := 'aceptado ' || res::text;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nA1 quien lo envió no marca "Llegué al sitio" por la función del aviso: ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    perform public.alert_respond(al.id, 'on_way');
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nA2 ni "Voy en camino": ' ||
       case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup);
    perform public.alert_respond(al.id, 'ack');
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nA3 ni "Entendido": ' || case when v_code = '42501' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  select * into al from public.alerts where id = al.id;
  r := r || E'\nA4 el aviso sigue rojo y sin nadie atendiendo: ' ||
       case when al.severity = 'red' and al.attend_state is null and al.attend_by is null and al.response_kind is null then 'ok'
            else 'FALLA ' || al.severity || ' ' || coalesce(al.attend_state, '-') || ' ' || coalesce(al.response_kind, '-') end;
  v_err := null;
  begin
    perform pg_temp.as_user(sup);
    perform public.alert_respond(al.id, 'text', 'Estoy en la entrada, herido en la pierna');
  exception when others then
    get stacked diagnostics v_err = message_text;
  end;
  reset role;
  r := r || E'\nA5 pero sí puede escribir en su caso: ' ||
       case when v_err is null and exists (select 1 from public.alert_messages m where m.alert_id = al.id and m.author_id = sup and m.kind = 'text')
            then 'ok' else 'FALLA ' || coalesce(v_err, 'sin mensaje') end;
  perform pg_temp.as_user(sup2);
  res := public.alert_arrive(al.id, 14.6, -90.5);
  reset role;
  r := r || E'\nA6 y otra persona sí marca llegada en ese aviso: ' || case when (res ->> 'ok')::boolean then 'ok' else 'FALLA ' || res::text end;

  -- ───────── El único administrador de la empresa: su pánico nunca queda sin quien lo cierre ─────────
  perform set_config('request.jwt.claims', '{}', true); -- el sistema, no el último usuario de la prueba
  update public.profiles set active = false where id = adm2;
  perform pg_temp.as_user(adm);
  perform public.trigger_panic(e5, s, null, 14.6, -90.5, now());
  reset role;
  select * into al from public.alerts where source = 'panic' and source_id = e5;
  perform pg_temp.as_user(sup2);
  perform public.case_escalate(al.id, 'lo pasa al administrador');
  reset role;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(sup2);
    perform public.case_close(al.id, 'justified', null, 'lo intenta cerrar el supervisor');
    v_err := 'aceptado';
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nU1 un caso pasado al administrador no lo cierra el supervisor: ' || case when v_code is not null then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  perform pg_temp.as_user(adm);
  select public.alert_own_panic(a) into ok from public.alerts a where a.id = al.id;
  reset role;
  r := r || E'\nU2 la pantalla le deja el botón de cerrar al único administrador: ' || case when ok is false then 'ok' else 'FALLA' end;
  v_err := null; v_code := null;
  begin
    perform pg_temp.as_user(adm);
    res := public.alert_arrive(al.id, 14.6, -90.5);
    v_err := 'aceptado ' || res::text;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_err = message_text;
  end;
  reset role;
  r := r || E'\nU3 pero no es su propia ayuda (no marca llegada): ' || case when v_code = '42501' and v_err like '%lo envió usted%' then 'ok' else 'FALLA ' || coalesce(v_err, '?') end;
  v_err := null;
  begin
    perform pg_temp.as_user(adm);
    perform public.case_close(al.id, 'justified', null, 'falsa alarma, estoy bien');
  exception when others then
    get stacked diagnostics v_err = message_text;
  end;
  reset role;
  select * into ev from public.panic_events where id = e5;
  r := r || E'\nU4 el único administrador cierra su propio caso: ' || case when v_err is null and ev.closed_at is not null then 'ok' else 'FALLA ' || coalesce(v_err, 'sigue abierto') end;
  r := r || E'\nU5 y queda escrito en el caso y en la bitácora de cambios: ' ||
       case when (select count(*) from public.alert_messages m where m.alert_id = al.id and m.body like '%quien lo envió (único administrador%') = 1
             and (select count(*) from public.audit_log l where l.action = 'panic_closed_by_sender' and l.actor = adm and l.detail = e5::text) = 1
            then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', r;
end $$;
