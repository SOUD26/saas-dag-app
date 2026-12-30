-- Prueba: la versión del guarda sobre una falta (desacuerdo con la consecuencia) solo le llega a quien decide
-- (administración + quien registró la falta o decidió la consecuencia), sale marcada como "dispute" con el número
-- de caso, y "nuevo" cuenta por MENSAJE de las últimas 24 h. Los mensajes de alertas vivas siguen igual.
-- Corre como cada rol real y se deshace al final (raise con el informe). Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup2 uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid();
  r text := ''; n int; j record; uid uuid;
begin
  insert into public.companies (id, name) values (co, 'Empresa Disputa');
  foreach uid in array array[adm, sup, sup2, g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Super que decide', sup || '@prueba.invalid', null),
    (sup2, co, 'supervisor', 'Otro super del sitio', sup2 || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda_disputa');
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Casa', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co), (sup2, s, co);
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, kind) values
    (a1, co, s, g, 'other', 'red', 'PÁNICO', 'otro'),
    (a2, co, s, g, 'other', 'orange', 'Alerta viva', 'otro');

  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción

  -- La administración decide la falta y la consecuencia (regla base 36)
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close(a1, 'fault', 'other', 'Pánico sin motivo');
  perform public.case_consequence_set(a1, 'verbal', 'Se habló con el guarda');
  reset role;
  -- Las faltas de antes de la regla base 36 las pudo decidir el supervisor: siguen siendo suyas y la versión del guarda le llega igual.
  update public.alert_case_events set actor_id = sup, actor_name = 'Super que decide', actor_role = 'supervisor' where alert_id = a1;
  update public.case_consequences set decided_by = sup where alert_id = a1;
  delete from public.push_outbox where company_id = co;

  set constraints all immediate; set constraints all deferred;

  -- El guarda no está de acuerdo
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_consequence_answer(a1, 'disagree', 'No fue mi culpa');
  reset role;

  -- D1 aviso push solo a admin y a quien decidió (no al otro supervisor)
  select count(*) into n from public.push_outbox where company_id = co and user_id in (adm, sup);
  r := r || 'D1 push a admin y a quien decidió: ' || case when n = 2 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.push_outbox where company_id = co and user_id = sup2;
  r := r || ' | D2 otro supervisor sin push: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;

  -- Un mensaje viejo (2 días) de la misma conversación y un mensaje del guarda en una alerta viva
  insert into public.alert_messages (company_id, site_id, alert_id, author_id, author_name, author_role, kind, body, created_at)
  values (co, s, a1, g, 'Guarda Uno', 'guard', 'fault_reply', 'Mensaje viejo', now() - interval '2 days'),
         (co, s, a2, g, 'Guarda Uno', 'guard', 'guard_reply', 'Ya voy', now());

  -- Admin: la disputa (1 mensaje, el viejo no cuenta) + la alerta viva
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select * into j from public.alert_unread() u where u.alert_id = a1;
  r := r || ' | D3 admin ve la disputa marcada: ' || case when j.dispute and j.title like 'Versión del guarda · caso #%' then 'ok' else 'FALLA ' || coalesce(j.title, 'sin fila') end;
  r := r || ' | D4 el mensaje de hace 2 días no cuenta: ' || case when j.unread = 1 then 'ok' else 'FALLA ' || j.unread end;
  select * into j from public.alert_unread() u where u.alert_id = a2;
  r := r || ' | D5 alerta viva sigue igual (no disputa): ' || case when j.unread = 1 and not j.dispute and j.title = 'Alerta viva' then 'ok' else 'FALLA' end;
  reset role;

  -- Supervisor que decidió: la ve
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.alert_unread() u where u.alert_id = a1;
  r := r || ' | D6 quien decidió la ve: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  reset role;

  -- Otro supervisor del sitio: no ve la disputa, sí la alerta viva
  perform set_config('request.jwt.claims', json_build_object('sub', sup2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.alert_unread() u where u.alert_id = a1;
  r := r || ' | D7 otro supervisor no ve la disputa: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  select count(*) into n from public.alert_unread() u where u.alert_id = a2;
  r := r || ' | D8 otro supervisor ve la alerta viva: ' || case when n = 1 then 'ok' else 'FALLA ' || n end;
  -- D9 la lista de destinatarios no se puede leer desde la app
  begin
    perform * from private.fault_reply_recipients(a1);
    r := r || ' | D9 lista de destinatarios cerrada: FALLA(pasó)';
  exception when others then r := r || ' | D9 lista de destinatarios cerrada: ok'; end;
  reset role;

  -- Admin abre la conversación: desaparece
  insert into public.alert_staff_reads (alert_id, user_id, read_at) values (a1, adm, now());
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.alert_unread() u where u.alert_id = a1;
  r := r || ' | D10 leída ya no es nueva: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;
  reset role;

  raise exception 'RESULTADO: %', r;
end $$;
