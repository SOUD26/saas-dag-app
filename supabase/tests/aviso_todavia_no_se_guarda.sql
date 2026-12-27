-- "Todavía no se guarda": el aviso de un registro que el servidor no logra guardar y el teléfono sigue intentando (PR 218).
-- Abre a los 10 min (lo decide el teléfono), se cierra solo si entra, pasa a ser rechazo si no se acepta. Un rechazo no se cierra por ahí.
-- Se deshace sola (termina con raise exception INFORME).
\ir replica/con_telefono.sql
create function pg_temp.t(r text, que text, ok boolean) returns text language sql as $f$ select r || E'\n' || que || ': ' || case when ok then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$ select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;
create function pg_temp.abierta(p uuid) returns boolean language sql as $f$ select private.relief_case_open(a) from public.alerts a where a.id = p $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); ana uuid := gen_random_uuid(); beto uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); u uuid;
  op uuid := gen_random_uuid(); op2 uuid := gen_random_uuid(); op3 uuid := gen_random_uuid(); op4 uuid := gen_random_uuid();
  a1 uuid; a2 uuid; x public.alerts%rowtype; r text := ''; n int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Aviso');
  foreach u in array array[ana, beto, adm] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username) values (ana, co, 'guard', 'Ana', 'avisoa'), (beto, co, 'guard', 'Beto', 'avisob');
  insert into public.profiles (id, company_id, role, full_name, email) values (adm, co, 'company_admin', 'Admin Aviso', adm || '@prueba.invalid');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio', 14.6, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (ana, s, co), (beto, s, co);
  perform pg_temp.como(ana);

  a1 := public.report_rejected_op(op, s, 'log', 'Novedad', 'x', now(), true);
  a2 := public.report_rejected_op(op, s, 'log', 'Novedad', 'x', now(), true);
  select * into x from public.alerts where id = a1;
  r := pg_temp.t(r, 'A1 abre una sola, naranja, y dice que se sigue intentando', a1 = a2 and x.severity = 'orange'
                 and x.title = 'Todavía no se guarda: Novedad de Ana' and x.detail like '%lo sigue intentando%');
  perform pg_temp.nadie_atiende(a1);
  select * into x from public.alerts where id = a1;
  r := pg_temp.t(r, 'A2 mientras no entra, sube como cualquier naranja', x.case_state = 'escalated');
  perform pg_temp.como(beto);
  r := pg_temp.t(r, 'A3 otro guarda no la puede cerrar', not public.report_op_saved(op) and pg_temp.abierta(a1));
  perform pg_temp.como(ana);
  r := pg_temp.t(r, 'A4 entró: se cierra sola aunque ya la tenía el administrador', public.report_op_saved(op, now()) and not pg_temp.abierta(a1));
  select * into x from public.alerts where id = a1;
  r := pg_temp.t(r, 'A5 con nota y sin falta por decidir', x.case_state = 'closed' and x.review_note like 'Se guardó a las %' and not x.review_pending and x.fault_type is null);
  r := pg_temp.t(r, 'A6 repetir el aviso de guardado no hace nada', not public.report_op_saved(op, now()));

  a1 := public.report_rejected_op(op2, s, 'log', 'Novedad', 'dato inválido', now());
  a2 := public.report_rejected_op(op3, s, 'handover', 'Recepción', 'teléfono no registrado', now());
  r := pg_temp.t(r, 'B1 un rechazo definitivo y un teléfono no registrado no se cierran por aquí', not public.report_op_saved(op2, now())
                 and not public.report_op_saved(op3, now()) and pg_temp.abierta(a1) and pg_temp.abierta(a2));

  a1 := public.report_rejected_op(op4, s, 'log', 'Novedad', 'x', now(), true);
  a2 := public.report_rejected_op(op4, s, 'log', 'Novedad', 'dato inválido', now(), false);
  select * into x from public.alerts where id = a1;
  r := pg_temp.t(r, 'C1 al final no se aceptó: el mismo aviso pasa a ser el rechazo', a1 = a2 and x.title = 'No se guardó: Novedad de Ana' and x.detail like '%dato inválido%');
  r := pg_temp.t(r, 'C2 y ya no se cierra como guardado', not public.report_op_saved(op4, now()) and pg_temp.abierta(a1));
  -- El teléfono con la app anterior llama sin p_retrying: sigue siendo un rechazo.
  select count(*) into n from public.alerts where site_id = s;
  r := pg_temp.t(r, 'C3 sin avisos de más', n = 4);
  raise exception E'\nINFORME:%', r;
end $$;
