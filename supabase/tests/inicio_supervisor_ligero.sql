-- Prueba: el inicio del supervisor calcula el estado del turno UNA vez (no una por columna) y devuelve lo mismo de siempre.
-- Cuenta las llamadas a private.shift_state con un envoltorio temporal (se deshace al final). Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid();
  sup uuid := gen_random_uuid(); g uuid := gen_random_uuid();
  s uuid := gen_random_uuid();
  r text := ''; n int; j jsonb; ov jsonb;
begin
  -- Envoltorio que cuenta llamadas (solo dentro de esta prueba): se copia la función real con otro nombre y la original
  -- (mismo OID, así también cuenta lo que llama la vista shift_log) pasa a contar y delegar.
  execute replace(pg_get_functiondef('private.shift_state(uuid)'::regprocedure), 'private.shift_state(', 'private.shift_state_real(');
  create or replace function private.shift_state(p_shift uuid) returns jsonb language plpgsql stable set search_path = '' as $f$
  begin
    perform set_config('x.n', (coalesce(nullif(current_setting('x.n', true), ''), '0')::int + 1)::text, false);
    return private.shift_state_real(p_shift);
  end $f$;

  insert into public.companies (id, name) values (co, 'Empresa Ligera');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}'
    from unnest(array[sup, g]) u;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup Ligero', sup || '@prueba.invalid', null),
    (g, co, 'guard', 'Guarda Ligero', null, 'guardaligero');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio Ligero', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  -- 3 turnos dentro de las últimas 24 h (el patrón que antes repetía el cálculo ~20 veces)
  insert into public.site_posts (company_id, site_id, name) values (co, s, 'Garita');
  insert into public.shifts (company_id, site_id, guard_id, starts_at, ends_at)
  select co, s, g, now() - interval '1 hour' * k, now() - interval '1 hour' * k + interval '1 hour' from generate_series(1, 3) k;

  -- 1 site_punctuality: una sola llamada y el turno más reciente
  perform set_config('x.n', '0', false);
  j := private.site_punctuality(s);
  n := current_setting('x.n')::int;
  r := r || ' | 1 site_punctuality calcula el estado una vez (llamadas=' || n || '): ' || case when n = 1 then 'ok' else 'FALLA' end;
  r := r || ' | 1b devuelve el turno más reciente con su estado y nombre: ' ||
       case when j ->> 'state' is not null and j ->> 'name' = 'Guarda Ligero'
             and (j ->> 'scheduled')::timestamptz > now() - interval '90 minutes' then 'ok' else 'FALLA ' || coalesce(j::text, 'null') end;

  -- 2 supervisor_overview completo como supervisor: mismas claves, una llamada por sitio
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform set_config('x.n', '0', false);
  ov := public.supervisor_overview();
  reset role;
  n := current_setting('x.n')::int;
  r := r || ' | 2 supervisor_overview con 1 sitio y 3 turnos: llamadas al estado=' || n || ': ' || case when n <= 2 then 'ok' else 'FALLA' end;
  r := r || ' | 2b trae el sitio con todas sus claves: ' ||
       case when jsonb_array_length(ov) = 1
             and (ov -> 0) ?& array['id','name','status','on_duty','posts','next_shift','pending_alerts','pending_red','missing_emergency','punctuality','photo_24h','inside']
             and ov -> 0 -> 'punctuality' ->> 'status' is not null then 'ok' else 'FALLA ' || ov::text end;

  -- 3 shift_log: ya no calcula el estado al leer; lee los hechos guardados (antes una llamada por turno, y antes ≈9)
  perform set_config('request.jwt.claims', json_build_object('sub', sup, 'role', 'authenticated')::text, true);
  set local role authenticated;
  perform set_config('x.n', '0', false);
  select count(*) into n from (select status, late_minutes, arrived_at, covered_by_name, covered_from, cover_note, cover_arrived_at from public.shift_log where site_id = s offset 0) q
   where status is not null or late_minutes is not null or arrived_at is not null or covered_by_name is not null
      or covered_from is not null or cover_note is not null or cover_arrived_at is not null;
  reset role;
  r := r || ' | 3 shift_log: 3 turnos, llamadas=' || current_setting('x.n') || ': ' ||
       case when n = 3 and current_setting('x.n')::int = 0 then 'ok' else 'FALLA filas=' || n end;

  -- 4 guard_duty: el estado del turno se calcula una vez
  perform set_config('x.n', '0', false);
  j := private.guard_duty(s, g, now() - interval '2 hours');
  r := r || ' | 4 guard_duty calcula el estado una vez (llamadas=' || current_setting('x.n') || '): ' ||
       case when current_setting('x.n')::int <= 1 and j -> 'shift' is not null then 'ok' else 'FALLA' end;

  raise exception E'\nINFORME:\n%', replace(r, ' | ', E'\n');
end $$;
