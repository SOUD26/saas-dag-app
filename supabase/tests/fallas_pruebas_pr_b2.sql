-- Prueba PR B2 de las fallas de las pruebas reales (2026-12-15): tiempo "atendido" en segundos, rol de quien
-- cierra, aviso sin sitio repetido y casos anteriores con número y fecha. Se deshace sola (INFORME). Esperado: todo "ok".
\ir replica/con_telefono.sql
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

create function pg_temp.t(r text, label text, ok boolean) returns text language sql as $f$
  select r || E'\n' || label || ': ' || case when ok then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g1 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); al uuid; r text := ''; uid uuid; res jsonb; body text;
begin
  r := pg_temp.t(r, 'E1 7 segundos se dicen "7 s"', private.elapsed_text(interval '7 seconds') = '7 s');
  r := pg_temp.t(r, 'E2 5 minutos se dicen "5 min"', private.elapsed_text(interval '5 minutes 10 seconds') = '5 min');

  insert into public.companies (id, name) values (co, 'Empresa PR B2');
  foreach uid in array array[sup, g1] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup PR B2', sup || '@prueba.invalid', null),
    (g1, co, 'guard', 'Guarda PR B2', null, 'prb2');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa B2', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s, co);

  -- Aviso con el detalle que ya empieza por el sitio: el sitio sale una sola vez.
  insert into public.alerts (company_id, site_id, guard_id, source, severity, title, detail, kind)
  values (co, s, g1, 'other', 'orange', 'Sin señales', 'Casa B2: Guarda PR B2 · sin señales desde las 10:00', 'otro')
  returning id into al;
  select o.body into body from public.push_outbox o where o.user_id = sup and o.company_id = co order by o.created_at desc limit 1;
  r := pg_temp.t(r, 'N1 el aviso no repite el sitio (' || coalesce(body, 'sin aviso') || ')',
                 body is not null and body not like '%Casa B2 · Casa B2%' and body like 'Casa B2 · %');

  -- El supervisor la cierra al revisarla: sale como Supervisor, no Administración.
  update public.alerts set reviewed_by = sup, reviewed_at = now(), review_outcome = 'justified', review_note = 'visto' where id = al;
  r := pg_temp.t(r, 'R1 cierre por supervisor dice supervisor', (select closed_role from public.alerts where id = al) = 'supervisor');

  -- Casos anteriores del guarda con número y fecha (solo salen los que tienen conversación).
  insert into public.alert_messages (company_id, alert_id, author_id, author_name, author_role, kind, body)
  values (co, al, sup, 'Sup PR B2', 'supervisor', 'text', '¿Todo bien?');
  perform pg_temp.as_user(g1);
  res := public.guard_alert_threads();
  reset role;
  r := pg_temp.t(r, 'G1 casos anteriores traen número de caso y fecha',
                 exists (select 1 from jsonb_array_elements(res) e where e ->> 'alert_id' = al::text and e ? 'case_no' and e ->> 'created_at' is not null));

  raise exception E'\nINFORME:%', r;
end $$;
