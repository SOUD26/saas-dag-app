-- C15 y C16 de docs/disenos/version-del-guarda-en-la-conversacion.md: lo que escribió el guarda al no aceptar una consecuencia.
-- Prueba: número de caso y consecuencias (registro, firma del guarda, desacuerdo, anulación, aislamiento).
-- Corre como cada rol real y se deshace al final (raise con el informe). Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); co2 uuid := gen_random_uuid();
  adm uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); sup_other uuid := gen_random_uuid();
  g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); adm2 uuid := gen_random_uuid(); mon uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid();
  a1 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); a3 uuid := gen_random_uuid();
  r text := ''; n int; st text; j jsonb; uid uuid;
  e text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cons A'), (co2, 'Empresa Cons B');
  -- Esta prueba mide el motor VIEJO de alertas (numeración y conteos de antes); desde 2026-12-19 las empresas nacen
  -- con el motor nuevo, así que se apaga a propósito para estas empresas de prueba.
  update public.company_alert_engine set new_engine = false where company_id in (co, co2);
  foreach uid in array array[adm, sup, sup_other, g, g2, adm2, mon] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin A', adm || '@prueba.invalid', null),
    (sup, co, 'supervisor', 'Super A', sup || '@prueba.invalid', null),
    (mon, co, 'monitoreo', 'Monitoreo A', mon || '@prueba.invalid', null),
    (sup_other, co, 'supervisor', 'Super sin sitio', sup_other || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Uno', null, 'guarda1'),
    (g2, co, 'guard', 'Guarda Dos', null, 'guarda2'),
    (adm2, co2, 'company_admin', 'Admin B', adm2 || '@prueba.invalid', null);
  insert into public.sites (id, company_id, name, lat, lng) values (s, co, 'Sitio A', 14.6, -90.5), (s2, co2, 'Sitio B', 14.6, -90.5);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.alerts (id, company_id, site_id, guard_id, source, severity, title, kind) values
    (a1, co, s, g, 'other', 'orange', 'Llegó tarde', 'otro'),
    (a2, co, s, g, 'other', 'orange', 'Dañó un equipo', 'otro'),
    (a3, co, s, g2, 'other', 'yellow', 'Otro caso', 'otro');

  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  -- N1 números correlativos por empresa
  select count(distinct case_no) into n from public.alerts where company_id = co;
  r := r || 'N1 tres casos, tres números distintos: ' || case when n = 3 and (select min(case_no) from public.alerts where company_id = co) = 1 then 'ok' else 'FALLA' end;
  insert into public.alerts (company_id, source, severity, title, kind) values (co2, 'other', 'yellow', 'x', 'otro');
  set constraints all immediate; set constraints all deferred;  -- el número se da al final de la acción
  r := r || ' | N2 otra empresa empieza en 1: ' || case when (select case_no from public.alerts where company_id = co2) = 1 then 'ok' else 'FALLA' end;

  -- El supervisor reporta y la administración decide (reglas base 34 y 36)
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close(a1, 'fault', 'late', 'Llegó 40 minutos tarde');
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform public.case_close(a1, 'fault', 'late', 'Llegó 40 minutos tarde');
  perform public.case_close(a2, 'fault', 'other', 'Rompió el cargador');
  perform public.case_close(a3, 'fault', 'other', 'Otro guarda');
  -- C8 supervisor y monitoreo no ponen consecuencias; se les dice por qué y qué hacer
  foreach uid in array array[sup, mon] loop
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.case_consequence_set(a1, 'verbal', 'Se habló con el guarda');
      e := 'pasó';
    exception when others then e := sqlerrm; end;
    r := r || ' | C8 ' || case uid when sup then 'supervisor' else 'monitoreo' end || ' no pone consecuencia: ' ||
      case when e = 'La consecuencia la decide la administración. Escriba lo que vio en el caso y ella la decide.' then 'ok' else 'FALLA ' || e end;
  end loop;
  reset role;
  r := r || ' | C8 no quedó ninguna guardada: ' || case when not exists (select 1 from public.case_consequences where alert_id = a1) then 'ok' else 'FALLA' end;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.case_consequence_set(a1, 'none', 'x');
    r := r || ' | C0 nota corta: FALLA(pasó)';
  exception when others then r := r || ' | C0 nota corta rechazada: ok'; end;
  perform public.case_consequence_set(a1, 'verbal', 'Se habló con el guarda', null, null, 40);
  r := r || ' | C1 la administración registra verbal: ' || case when (select state from public.case_consequences where alert_id = a1) = 'notified' then 'ok' else 'FALLA' end;
  begin
    perform public.case_consequence_set(a2, 'damage', 'Daño al cargador');
    r := r || ' | C2 daño sin monto: FALLA(pasó)';
  exception when others then r := r || ' | C2 daño sin descripción/monto rechazado: ok'; end;
  perform public.case_consequence_set(a2, 'damage', 'Daño al cargador', 'Cargador del teléfono', 85.50, null);
  r := r || ' | C3 daño con monto: ' || case when (select damage_amount from public.case_consequences where alert_id = a2) = 85.50 then 'ok' else 'FALLA' end;
  foreach uid in array array[sup, mon] loop
    reset role;
    perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
    set local role authenticated;
    begin
      perform public.case_consequence_set(a1, 'written', 'Cambio a escrita');
      e := 'pasó';
    exception when others then e := sqlerrm; end;
    reset role;
    r := r || ' | C8 ' || case uid when sup then 'supervisor' else 'monitoreo' end || ' no cambia la decidida: ' ||
      case when e like 'La consecuencia la decide la administración.%' and (select kind from public.case_consequences where alert_id = a1) = 'verbal' then 'ok' else 'FALLA ' || e end;
  end loop;

  -- Supervisor sin ese sitio
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', sup_other, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.case_consequence_set(a3, 'verbal', 'No es mi sitio');
    r := r || ' | C5 supervisor de otro sitio: FALLA(pasó)';
  exception when others then r := r || ' | C5 supervisor de otro sitio rechazado: ok'; end;
  select count(*) into n from public.case_consequences;
  r := r || ' | C6 no ve consecuencias ajenas: ' || case when n = 0 then 'ok' else 'FALLA ' || n end;

  -- Guarda 2 no ve la del guarda 1 y no puede firmarla
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  begin
    perform public.case_consequence_answer(a1, 'sign');
    r := r || ' | G0 otro guarda firma: FALLA(pasó)';
  exception when others then r := r || ' | G0 otro guarda no puede firmar: ok'; end;
  j := public.guard_faults();
  r := r || ' | G0b guarda 2 solo ve lo suyo: ' || case when jsonb_array_length(j) = 1 and j -> 0 -> 'consequence' = 'null'::jsonb then 'ok' else 'FALLA' end;

  -- Guarda 1: ve, firma, desacuerda
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.guard_faults();
  r := r || ' | G1 el guarda ve 2 faltas con número y consecuencia: ' ||
       case when jsonb_array_length(j) = 2 and (j -> 0 ->> 'case_no') is not null and (j -> 0 -> 'consequence' ->> 'state') = 'notified' then 'ok' else 'FALLA' end;
  perform public.case_consequence_answer(a1, 'sign');
  perform public.case_consequence_answer(a1, 'sign');
  r := r || ' | G2 firma (y repetir no falla): ' || case when (select state from public.case_consequences where alert_id = a1) = 'signed' then 'ok' else 'FALLA' end;
  begin
    perform public.case_consequence_answer(a2, 'disagree', 'x');
    r := r || ' | G3 desacuerdo sin versión: FALLA(pasó)';
  exception when others then r := r || ' | G3 desacuerdo exige versión: ok'; end;
  perform public.case_consequence_answer(a2, 'disagree', 'El cargador ya venía dañado');
  r := r || ' | G4 desacuerdo guardado con su versión: ' || case when exists (select 1 from jsonb_array_elements(public.guard_faults()) x where x ->> 'alert_id' = a2::text and x -> 'consequence' ->> 'guard_comment' = 'El cargador ya venía dañado') and (select state from public.case_consequences where alert_id = a2) = 'disagreed' then 'ok' else 'FALLA' end;
  perform public.case_consequence_answer(a2, 'disagree', 'El cargador ya venía dañado');
  select count(*) into n from public.case_consequence_events where alert_id = a2 and kind = 'disagreed';
  r := r || ' | C16 el teléfono manda dos veces el mismo desacuerdo y queda una vez: ' || case when n = 1 and (select count(*) from public.alert_messages where alert_id = a2 and kind = 'fault_reply') = 1 then 'ok' else 'FALLA ' || n end;
  r := r || ' | C15 la versión no queda copiada en la consecuencia: ' || case when (select guard_comment from public.case_consequences where alert_id = a2) is null then 'ok' else 'FALLA' end;
  begin
    update public.case_consequences set state = 'notified';
    r := r || ' | G5 el guarda edita directo: ' || case when found then 'FALLA(pasó)' else 'ok(0 filas)' end;
  exception when others then r := r || ' | G5 el guarda no edita directo: ok'; end;

  -- Admin otra empresa no ve nada
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', adm2, 'role', 'authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.case_consequences;
  select count(*) into e from public.case_consequence_events;
  r := r || ' | A0 admin de otra empresa no ve nada: ' || case when n = 0 and e::int = 0 then 'ok' else 'FALLA' end;

  -- Admin: ve, cambia tras desacuerdo, reabre -> se anula
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  set local role authenticated;
  r := r || ' | A1 admin ve 2: ' || case when (select count(*) from public.case_consequences) = 2 then 'ok' else 'FALLA' end;
  perform public.case_consequence_set(a2, 'written', 'Se mantiene como escrita', null, null, null);
  select state into st from public.case_consequences where alert_id = a2;
  r := r || ' | A2 admin cambia y vuelve a notificada: ' || case when st = 'notified' and (select guard_comment from public.case_consequences where alert_id = a2) is null then 'ok' else 'FALLA ' || st end;
  reset role; perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true); set local role authenticated;
  r := r || ' | C15 la consecuencia cambió: su versión anterior no sale como respuesta a la nueva: ' || case when exists (select 1 from jsonb_array_elements(public.guard_faults()) x
    where x ->> 'alert_id' = a2::text and x -> 'consequence' ->> 'state' = 'notified' and x -> 'consequence' ->> 'guard_comment' is null) then 'ok' else 'FALLA' end;
  reset role; perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true); set local role authenticated;
  r := r || ' | A3 versión del guarda queda en el expediente: ' || case when exists (select 1 from public.case_consequence_events where alert_id = a2 and kind = 'disagreed' and note = 'El cargador ya venía dañado') then 'ok' else 'FALLA' end;
  r := r || ' | A4 expediente trae cons_state: ' || case when exists (select 1 from jsonb_array_elements(public.case_files()) x where x ->> 'id' = a1::text and x ->> 'cons_state' = 'signed' and x ->> 'case_no' is not null) then 'ok' else 'FALLA' end;
  perform public.case_reopen(a1, 'Reviso otra vez');
  select state into st from public.case_consequences where alert_id = a1;
  r := r || ' | A5 reabrir anula la consecuencia: ' || case when st = 'void' then 'ok' else 'FALLA ' || st end;
  r := r || ' | A6 historial intacto tras anular: ' || case when (select count(*) from public.case_consequence_events where alert_id = a1) = 3 then 'ok' else 'FALLA ' || (select count(*) from public.case_consequence_events where alert_id = a1) end;
  begin
    delete from public.case_consequence_events where alert_id = a1;
    r := r || ' | A7 borrar historial: FALLA(pasó)';
  exception when others then r := r || ' | A7 historial no se borra: ok'; end;
  -- Cerrar de nuevo como falta: se puede decidir otra vez
  perform public.case_close(a1, 'fault', 'late', 'Confirmo la falta');
  perform public.case_consequence_set(a1, 'none', 'Primera vez, sin consecuencia');
  r := r || ' | A8 tras reabrir y cerrar, nueva decisión: ' || case when (select state from public.case_consequences where alert_id = a1) = 'no_action' then 'ok' else 'FALLA' end;
  -- Cambiar resultado a justificada anula
  perform public.case_change(a2, 'justified', null, null, 'Era falsa alarma');
  r := r || ' | A9 pasar a justificada anula: ' || case when (select state from public.case_consequences where alert_id = a2) = 'void' then 'ok' else 'FALLA' end;
  -- Justificada no admite consecuencia
  begin
    perform public.case_consequence_set(a2, 'verbal', 'No debería');
    r := r || ' | A10 consecuencia en justificada: FALLA(pasó)';
  exception when others then r := r || ' | A10 justificada no admite consecuencia: ok'; end;

  raise exception 'RESULTADO: %', r;
end $$;
