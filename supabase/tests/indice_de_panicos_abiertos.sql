-- La única pregunta de pánicos, contra la base (docs/disenos/una-sola-pregunta-de-panicos.md):
--   C21: con 20,000 cerrados y 2 o 500 abiertos, cada quien recibe los suyos, la base usa panic_events_unclosed_idx y no lee los 500. Igual con 300 sin
--        atender: lee los 100 primeros y para, sin ordenar nada (ni "Incremental Sort", que lee todos los que empatan).
--   C26: con 150 atendidos sin cerrar, el que el servidor reabre viene de primero aunque sea el más viejo.
-- La consulta no se copia aquí: es la de test/fixtures/consulta_de_panicos.txt, y test/una_sola_pregunta_de_panicos_test.dart comprueba que
-- la app manda esa misma. Se deshace sola (INFORME). Esperado: todo "ok".
\set pide `cat test/fixtures/consulta_de_panicos.txt`
begin;
select set_config('prueba.pide', :'pide', true) \g /dev/null
do $$
declare
  co uuid := gen_random_uuid(); otra uuid := gen_random_uuid();
  casa uuid := gen_random_uuid(); norte uuid := gen_random_uuid(); ajeno uuid := gen_random_uuid();
  ana uuid := gen_random_uuid(); marco uuid := gen_random_uuid(); julia uuid := gen_random_uuid(); beto uuid := gen_random_uuid();
  viejo uuid := gen_random_uuid(); de_norte uuid := gen_random_uuid(); de_otra uuid := gen_random_uuid();
  pide text := trim(current_setting('prueba.pide')); q text; r text := ''; v text; u uuid; plan jsonb; ids uuid[]; vuelta int; leidas int; nombre text;
begin
  -- De como la manda la app a SQL. Si trae un filtro que esto no traduce, no se inventa: es FALLA.
  if pide !~ '^closed_at=is\.null&order=[a-z_.,]+&limit=\d+$' then raise exception 'FALLA: no sé traducir la consulta de la app: %', pide; end if;
  q := format('select p.id, row_to_json(p) as fila, (select row_to_json(s) from public.sites s where s.id = p.site_id) as sitio
                 from public.panic_events p where p.closed_at is null order by %s limit %s',
    replace(replace(replace(substring(pide from 'order=([^&]+)'), '.desc', ' desc'), '.nullsfirst', ' nulls first'), '.nullslast', ' nulls last'),
    substring(pide from 'limit=(\d+)'));

  insert into public.companies (id, name) values (co, 'Empresa Panicos'), (otra, 'Empresa Ajena');
  insert into public.company_modules (company_id, module, enabled) values (co, 'monitoreo', true) on conflict (company_id, module) do update set enabled = true;
  foreach u in array array[ana, marco, julia, beto] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (ana, co, 'supervisor', 'Ana', null, ana || '@prueba.invalid'), (marco, co, 'monitoreo', 'Marco', null, marco || '@prueba.invalid'),
    (julia, co, 'company_admin', 'Julia', null, julia || '@prueba.invalid'), (beto, co, 'guard', 'Beto', 'ipabeto', null);
  insert into public.sites (id, company_id, name, lat, lng) values (casa, co, 'Casa', 14.6, -90.5), (norte, co, 'Norte', 14.7, -90.6), (ajeno, otra, 'Ajeno', 14.8, -90.7);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (ana, casa, co);

  -- Lo guardado hace tiempo: sin pasar por los avisos ni los casos, que aquí no se miran.
  set local session_replication_role = replica;
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_name, sender_role, created_at, happened_at, attended_at, attended_by, closed_at)
    select gen_random_uuid(), co, casa, beto, 'Beto', 'guard', now() - g * interval '1 hour', now() - g * interval '1 hour', now() - g * interval '1 hour', marco, now() from generate_series(1, 20000) g;
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_name, sender_role, created_at, happened_at, attended_at, attended_by) values
    (de_norte, co, norte, beto, 'Beto', 'guard', now() - interval '3 hours', now() - interval '3 hours', now() - interval '3 hours', marco),
    (de_otra, otra, ajeno, beto, 'Beto', 'guard', now(), now(), null, null),
    (viejo, co, casa, beto, 'Beto', 'guard', now() - interval '11 hours', now() - interval '11 hours', null, null);

  foreach vuelta in array array[1, 2, 3, 4] loop
    if vuelta = 4 then  -- y 300 que nadie atiende, más nuevos que el reabierto
      insert into public.panic_events (id, company_id, site_id, sender_id, sender_name, sender_role, created_at, happened_at)
        select gen_random_uuid(), co, casa, beto, 'Beto', 'guard', now() - g * interval '1 minute', now() - g * interval '1 minute' from generate_series(1, 300) g;
    elsif vuelta > 1 then  -- 150 abiertos, y después 500
      insert into public.panic_events (id, company_id, site_id, sender_id, sender_name, sender_role, created_at, happened_at, attended_at, attended_by)
        select gen_random_uuid(), co, casa, beto, 'Beto', 'guard', now() - g * interval '1 minute', now() - g * interval '1 minute', now() - g * interval '1 minute', marco
          from generate_series(1, case vuelta when 2 then 150 else 350 end) g;
    end if;
    analyze public.panic_events;
    foreach u in array array[ana, marco, julia] loop
      nombre := case u when ana then 'Ana' when marco then 'Marco' else 'Julia' end;
      perform set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);
      set local role authenticated;
      execute format('select array_agg(id order by n) from (select id, row_number() over () as n from (%s) x) y', q) into ids;
      execute 'explain (analyze, format json) ' || q into plan;
      reset role;
      if vuelta = 1 then
        r := r || format(E'\nC21 %s recibe los suyos y ninguno ajeno: %s', nombre,
          case when ids = case when u = ana then array[viejo] else array[viejo, de_norte] end then 'ok' else 'FALLA ' || coalesce(ids::text, 'nada') end);
      elsif vuelta = 4 then
        r := r || format(E'\nC21 con 300 sin atender, a %s le llegan los 100 más nuevos: %s', nombre,
          case when ids = (select array_agg(id order by created_at desc) from (select id, created_at from public.panic_events
            where company_id = co and closed_at is null and attended_at is null order by created_at desc limit 100) x) then 'ok' else 'FALLA' end);
      else
        r := r || format(E'\nC26 con %s sin cerrar, el reabierto le viene de primero a %s: %s', case vuelta when 2 then 150 else 500 end, nombre,
          case when ids[1] = viejo and cardinality(ids) = 100 then 'ok' else 'FALLA ' || coalesce(ids[1]::text, 'nada') end);
      end if;
      select coalesce(sum((n ->> 'Actual Rows')::numeric * (n ->> 'Actual Loops')::numeric + coalesce((n ->> 'Rows Removed by Filter')::numeric, 0)), 0)::int
        into leidas from jsonb_path_query(plan, 'strict $.**?(@."Relation Name" == "panic_events")') n;
      r := r || format(E'\nC21 vuelta %s, %s: usa panic_events_unclosed_idx y leyó %s filas: %s', vuelta, nombre, leidas,
        case when plan::text like '%panic_events_unclosed_idx%' and not jsonb_path_exists(plan, 'strict $.**."Node Type" ? (@ like_regex "Sort")') and leidas <= 110 then 'ok' else 'FALLA ' || jsonb_path_query_array(plan, 'strict $.**."Node Type"')::text end);
    end loop;
  end loop;
  raise exception E'INFORME:%', r;
end $$;
rollback;
