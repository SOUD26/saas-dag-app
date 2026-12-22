-- Informes de pánico pendientes y "A quién se avisó" (2026-12-22, prueba real: pánico #325).
-- 1) Con varios pánicos sin informe, el teléfono los recibe TODOS de una vez (antes: uno, y el siguiente minutos después).
-- 2) El aviso que sube al administrador sale como otra tanda, con SU hora (antes: con la hora del primero, 8:11 en vez de 8:13).
-- Se deshace al final. Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); g uuid := gen_random_uuid(); g2 uuid := gen_random_uuid();
  sup uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); uid uuid; al uuid;
  p uuid[] := array[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  j jsonb; r text := '';
begin
  insert into public.companies (id, name) values (co, 'Empresa Informes');
  foreach uid in array array[g, g2, sup, adm] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin I', adm || '@prueba.invalid', null), (sup, co, 'supervisor', 'Sup I', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda I', null, 'informes1'), (g2, co, 'guard', 'Guarda II', null, 'informes2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio Informes', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co), (g2, s, co);

  perform set_config('request.jwt.claims', json_build_object('sub', g, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  for i in 1..3 loop perform public.trigger_panic(p[i], s, null, 14.6, -90.5, now() - make_interval(mins => 20 * i)); end loop;
  j := public.guard_context();
  r := pg_temp.t(r, 'I1 tres pánicos sin informe: el teléfono recibe los tres juntos',
    (select count(*) = 3 and count(*) filter (where (x ->> 'panic_id')::uuid = any(p) and x ? 'site_id' and x ? 'at') = 3
       from jsonb_array_elements(j -> 'pending_reports') x));
  r := pg_temp.t(r, 'I2 el APK anterior sigue recibiendo uno', (j #>> '{pending_report,panic_id}')::uuid = any(p));
  r := pg_temp.t(r, 'I3 el contador dice lo mismo que la lista', public.guard_pending_report_count() = 3);
  reset role;
  perform set_config('request.jwt.claims', json_build_object('sub', g2, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := pg_temp.t(r, 'I4 otro guarda no recibe informes ajenos', public.guard_context() -> 'pending_reports' = '[]'::jsonb);
  reset role;

  -- El primer aviso a las X y la subida al administrador 2 minutos después, con el mismo número de alarma
  select id into al from public.alerts where source = 'panic' and source_id = p[1];
  delete from public.push_outbox where subject_id in (al, p[1]);
  insert into public.push_outbox (user_id, company_id, kind, title, body, dedupe_key, data, subject_id, created_at, expires_at) values
    (sup, co, 'panic', 'x', 'x', 'i:1', '{"ring":1}', p[1], now() - interval '2 minutes', now() + interval '1 hour'),
    (adm, co, 'panic', 'x', 'x', 'i:2', '{"ring":1}', p[1], now(), now() + interval '1 hour');
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.alert_rings(al);
  reset role;
  r := pg_temp.t(r, 'R1 la subida al administrador es otra tanda, con su propia hora',
    (select count(distinct x ->> 'ring') = 2 and count(distinct x ->> 'at') = 2 and min((x ->> 'ring')::int) = 1 from jsonb_array_elements(j) x)
    and (select (x ->> 'ring')::int = 2 from jsonb_array_elements(j) x where x ->> 'name' = 'Admin I'));
  raise exception E'\nINFORME:%', r;
end $$;
