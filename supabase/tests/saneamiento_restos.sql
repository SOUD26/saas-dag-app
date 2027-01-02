-- Prueba: saneamiento, paso 1 (docs/disenos/saneamiento-paso-1.md). C1 a C3. Se deshace sola. Esperado: todo "ok".
-- C4 está en hecho_antes_y_despues.sql y C5 en dos_conexiones/publicar_con_gente_adentro.sh.
do $$
declare
  r text := '';
  u uuid := gen_random_uuid();
  co uuid := gen_random_uuid();
  j jsonb;
  esperado jsonb;
  quien text;
  paso boolean;
begin
  r := r || ' | C1 la tabla de ensayo está en private y ya no en public: ' || case when to_regclass('private.alert_ladder_shadow') is not null
    and to_regclass('public.alert_ladder_shadow') is null then 'ok' else 'FALLA' end;

  insert into public.companies (id, name) values (co, 'Empresa Saneamiento');
  insert into auth.users (id, email) values (u, 'saneamiento@prueba.test');
  insert into public.profiles (id, company_id, role, full_name, email, username) values (u, co, 'company_admin', 'Admin Saneamiento', 'saneamiento@prueba.test', 'saneamiento')
    on conflict (id) do update set company_id = excluded.company_id, role = excluded.role, email = excluded.email, username = excluded.username, active = true;

  -- C2: ni sin sesión ni con sesión (admin, supervisor, guarda).
  foreach quien in array array['anon', 'company_admin', 'supervisor', 'guard'] loop
    update public.profiles set role = (case when quien = 'anon' then 'company_admin' else quien end)::public.app_role where id = u;
    perform set_config('request.jwt.claims', case when quien = 'anon' then '{"role":"anon"}' else json_build_object('sub', u, 'role', 'authenticated')::text end, true);
    execute format('set local role %I', case when quien = 'anon' then 'anon' else 'authenticated' end);
    paso := false;
    begin perform 1 from private.alert_ladder_shadow limit 1; paso := true; exception when insufficient_privilege then null; end;
    begin delete from private.alert_ladder_shadow; paso := true; exception when insufficient_privilege then null; end;
    begin update private.alert_ladder_shadow set kind = kind; paso := true; exception when insufficient_privilege then null; end;
    begin insert into private.alert_ladder_shadow default values; paso := true; exception when insufficient_privilege then null; end;
    reset role;
    r := r || ' | C2 ' || quien || ' no lee ni escribe la tabla archivada: ' || case when not paso then 'ok' else 'FALLA' end;
  end loop;

  r := r || ' | C3 born_after_min ya no existe: ' || case when not exists (select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'alert_rules' and column_name = 'born_after_min') then 'ok' else 'FALLA' end;
  update public.profiles set role = 'company_admin' where id = u;
  perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
  set local role authenticated;
  j := public.alert_catalog();
  reset role;
  -- Los mismos tipos y los mismos datos que tiene la tabla, sin escribir aquí cuántos son: un tipo nuevo no rompe la prueba.
  select jsonb_agg(to_jsonb(a) - '{seen_by,sort,call_max_min,straight_to_admin}'::text[] order by a.kind) into esperado
    from public.alert_rules a where a.kind not in ('otro', 'roja', 'naranja');
  select jsonb_agg(e - 'steps' order by e ->> 'kind') into j from jsonb_array_elements(j) e;
  r := r || ' | C3 el catálogo del administrador trae los mismos tipos, datos y tiempos que alert_rules (' || jsonb_array_length(esperado) || ' tipos): '
    || case when j = esperado then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
