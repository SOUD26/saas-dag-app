-- Números de emergencia, respuesta con texto y parte del incidente. Todo se deshace ("R: ...").
-- Esperado: E1 el supervisor guarda; T1 pide texto; E2 el guarda ve los números y el parte pendiente;
-- T2 el guarda ve el mensaje; E3 el guarda no edita; I1 parte guardado (sin duplicar); I2 alerta roja (hubo disparos); I3 aviso al supervisor.
do $$
declare
  u_sup uuid := (select id from public.profiles where email = 'supervisor@dag.test');
  u_guard uuid := (select id from public.profiles where username = 'guarda' and role = 'guard' limit 1);
  s uuid := (select id from public.sites where name = 'Demo · Condominio Zona 15');
  pe uuid := gen_random_uuid(); ir uuid := gen_random_uuid();
  a uuid; j jsonb; r text := ''; v text; n int;
begin
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, (select company_id from public.sites where id = s), s, u_guard, 'guard', 'Guarda Demo', now());
  insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title)
  values ((select company_id from public.sites where id = s), s, u_guard, 'panic', pe, 'red', 'PÁNICO') returning id into a;
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.save_site_emergency(s, '[{"kind":"police","label":"PNC Subestación zona 15","phone":"2369-0000"},{"kind":"client","label":"Administración","phone":"5555 1234"}]');
  r := r || 'E1 supervisor guarda números; ';
  begin perform public.alert_respond(a, 'text'); r := r || 'T1 FALLA texto vacío; ';
  exception when others then r := r || 'T1 ok pide texto; '; end;
  perform public.alert_respond(a, 'text', 'No salga de la garita, la PNC va');
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  j := public.guard_context();
  select string_agg(e->>'label' || ' ' || (e->>'phone'), ', ') into v from jsonb_array_elements((select x from jsonb_array_elements(j->'sites') x where (x->>'site_id')::uuid = s) -> 'emergency') e;
  r := r || 'E2 guarda ve: ' || coalesce(v,'nada') || ' · parte pendiente=' || coalesce((j->'pending_report'->>'panic_id' = pe::text)::text, 'no') || '; ';
  r := r || 'T2 respuesta: ' || coalesce(j->'responses'->0->>'note','?') || '; ';
  begin perform public.save_site_emergency(s, '[]'); r := r || 'E3 FALLA guarda editó; ';
  exception when others then r := r || 'E3 ok guarda no edita; '; end;
  perform public.submit_incident_report(ir, s, pe, '{"what":"Guarda de bodega 4 me disparó","injured":false,"shots":true,"who":"Guarda empresa X","police_came":true,"case_number":"MP-123"}', now());
  perform public.submit_incident_report(ir, s, pe, '{"what":"repetido"}', now());
  r := r || 'I1 parte guardado; ';
  execute 'reset role';
  select severity || ' ' || title into v from public.alerts where source_id = ir;
  r := r || 'I2 alerta: ' || v || '; ';
  select count(*) into n from public.push_outbox where data->>'alert_id' = (select id::text from public.alerts where source_id = ir);
  r := r || 'I3 avisos=' || n;
  raise exception 'R: %', r;
end $$;
