-- Prueba: "¿desde cuándo vale una llegada a un turno?" es UNA regla (private.arrival_from; contrato de Turnos, tabla de dueñas de R17).
-- 1) Con la regla de hoy (2 h) cada función que la usa acepta 1 h 50 min antes y no acepta 2 h 30 min antes.
-- 2) Se cambia SOLO la dueña a 3 h y todas aceptan 2 h 30 min. Si alguna guardara su propia copia, se quedaría atrás y falla aquí.
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

-- Guardas nuevos con un turno que empieza dentro de p_antes y un hecho AHORA: ¿qué funciones lo cuentan para ese turno?
create function pg_temp.mide(co uuid, adm uuid, p_antes interval) returns jsonb language plpgsql as $f$
declare
  s uuid := gen_random_uuid(); s0 uuid := gen_random_uuid(); q uuid[] := array(select gen_random_uuid() from generate_series(1, 5));
  g uuid[] := array(select gen_random_uuid() from generate_series(1, 5)); sh uuid[] := array(select gen_random_uuid() from generate_series(1, 5));
  i int; e uuid := gen_random_uuid(); h3 uuid; j jsonb := '{}'; v_reloj boolean; v_cerrar boolean; v_cuenta int;
begin
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values
    (s0, co, 'A primero ' || s0, 14.7, -90.6, 100), (s, co, 'Z del turno ' || s, 14.6, -90.5, 100);
  insert into public.site_posts (id, company_id, site_id, name) select q[n], co, s, 'Puesto ' || n from generate_series(1, 5) n;  -- cada turno en el suyo (regla base 1)
  for i in 1..5 loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (g[i], '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', g[i] || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    insert into public.profiles (id, company_id, role, full_name, username) values (g[i], co, 'guard', 'Guarda ' || i, 'v' || left(g[i]::text, 8));
    insert into public.guard_sites (guard_id, site_id, company_id) values (g[i], s, co), (g[i], s0, co);
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (sh[i], co, s, q[i], g[i], now() + p_antes, now() + p_antes + interval '8 hours');
  end loop;

  -- 1: inició turno sin puesto → compañero de un pánico. 2: solo tiene el turno → de qué sitio es su pánico.
  perform private.shift_apply(sh[1], 'arrival', 'app', now(), g[1]);
  j := j || jsonb_build_object('panic_peers', exists (select 1 from private.panic_peers(s, g[2]) x where x.user_id = g[1]),
                               'panic_site_for', private.panic_site_for(g[2], null) = s);

  -- 3: llegada anotada sin turno y con el reloj del teléfono dañado → el administrador la revisa.
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, q[3], 'reception', g[3], now()) returning id into h3;
  select x.id into e from public.shift_events x where x.source_id = h3 and x.event = 'arrival';
  insert into public.shift_events (company_id, site_id, guard_id, event, via, happened_at, ref_id) values (co, s, g[3], 'clock_flag', 'app', now(), e);
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  begin
    perform public.shift_clock_review(sh[3], 'accept');
    v_reloj := true;
  exception when sqlstate '22023' then v_reloj := false;
  end;

  -- 4: recibió el puesto → tablero, "Cerrar turno" del detalle y verificaciones de la lista.
  insert into public.shift_verifications (company_id, guard_id, site_id, kind, method, within_perimeter, happened_at) values (co, g[4], s, 'random_check', 'face', true, now());
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, q[4], 'reception', g[4], now());
  v_cerrar := (public.duty_close_preview(s, g[4], sh[4]) ->> 'of_shift')::boolean;
  select checks into v_cuenta from private.shift_log_counts(g[4], s, now() + p_antes, now() + p_antes + interval '8 hours');
  perform set_config('request.jwt.claims', '{}', true);

  -- 5: llegada anotada sin turno → lo guardado del turno se refresca.
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, q[5], 'reception', g[5], now());

  return j || jsonb_build_object('shift_clock_review', v_reloj, 'duty_close_preview', v_cerrar, 'shift_log_counts', v_cuenta = 1,
    'guard_duty', private.guard_duty(s, g[4], now()) -> 'shift' <> 'null'::jsonb,
    'shift_event_snapshot', exists (select 1 from private.shift_snapshots x where x.shift_id = sh[5] and x.facts ->> 'arrived_at' is not null));
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid := gen_random_uuid(); r text := ''; k text; v jsonb;
  dentro jsonb; fuera jsonb; movida jsonb;
  s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); p uuid := gen_random_uuid(); g uuid := gen_random_uuid(); a uuid := gen_random_uuid(); b uuid := gen_random_uuid(); viejo uuid := gen_random_uuid();
  g2 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid(); a2 uuid := gen_random_uuid(); b2 uuid := gen_random_uuid();
begin
  insert into public.companies (id, name) values (co, 'Empresa Ventana');
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}' from unnest(array[adm, g]) u;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (adm, co, 'company_admin', 'Admin Ventana', adm || '@prueba.invalid', null), (g, co, 'guard', 'Guarda Doble', null, 'ventanadoble');

  dentro := pg_temp.mide(co, adm, interval '1 hour 50 minutes');
  fuera := pg_temp.mide(co, adm, interval '2 hours 30 minutes');
  r := pg_temp.t(r, 'A0 se miden las 7 funciones', (select count(*) = 7 from jsonb_object_keys(dentro)));
  for k in select jsonb_object_keys(dentro) order by 1 loop
    r := pg_temp.t(r, 'A ' || k || ': vale 1 h 50 min antes y no 2 h 30 min antes', (dentro ->> k)::boolean and not (fuera ->> k)::boolean);
  end loop;

  -- "Cerrar turno" en el detalle: turno doble (lo tiene desde el anterior), turno viejo, otro guarda y sin preguntar por turno.
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio doble', 14.6, -90.5, 100), (s2, co, 'Sitio ajeno', 14.8, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p, co, s, 'Garita'), (gen_random_uuid(), co, s2, 'Garita');
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (viejo, co, s, p, g, now() - interval '30 hours', now() - interval '22 hours'),
    (a, co, s, p, g, now() - interval '9 hours', now() - interval '1 hour'), (b, co, s, p, g, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p, 'reception', g, now() - interval '9 hours');
  perform private.shift_apply(a, 'arrival', 'app', now() - interval '9 hours', g);
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  r := pg_temp.t(r, 'B1 segundo turno sin confirmar: el puesto es del primero, no de este',
    (public.duty_close_preview(s, g, a) ->> 'of_shift')::boolean and not (public.duty_close_preview(s, g, b) ->> 'of_shift')::boolean);
  perform private.shift_apply(b, 'arrival', 'app', now() - interval '50 minutes', g);
  r := pg_temp.t(r, 'B2 turno doble confirmado: se puede cerrar aunque recibió 8 h antes', (public.duty_close_preview(s, g, b) ->> 'of_shift')::boolean);
  r := pg_temp.t(r, 'B3 un turno viejo del mismo guarda no', not (public.duty_close_preview(s, g, viejo) ->> 'of_shift')::boolean);
  v := public.duty_close_preview(s, g);
  r := pg_temp.t(r, 'B4 la web anterior (dos datos) recibe lo de siempre', v ->> 'post' = 'Garita' and v ? 'since' and v ? 'alone' and v ->> 'of_shift' is null);
  -- Dos turnos seguidos: al primero le falta 1 h y recibió hace 20 min. El puesto es del que está corriendo (private.shift_for).
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (g2, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', g2 || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username) values (g2, co, 'guard', 'Guarda Seguidos', 'ventanaseguidos');
  insert into public.guard_sites (guard_id, site_id, company_id) values (g2, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p2, co, s, 'Portón');
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (a2, co, s, p2, g2, now() - interval '7 hours', now() + interval '1 hour'), (b2, co, s, p2, g2, now() + interval '1 hour', now() + interval '9 hours');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p2, 'reception', g2, now() - interval '20 minutes');
  r := pg_temp.t(r, 'B6 dos turnos seguidos: es del que corre y no del que sigue, igual que shift_for',
    (public.duty_close_preview(s, g2, a2) ->> 'of_shift')::boolean and not (public.duty_close_preview(s, g2, b2) ->> 'of_shift')::boolean
    and private.shift_for(g2, s, now() - interval '20 minutes') = a2);
  update public.shifts set cancelled = true where id = a2;
  r := pg_temp.t(r, 'B7 un turno cancelado no', not (public.duty_close_preview(s, g2, a2) ->> 'of_shift')::boolean);
  update public.shifts set cancelled = true where id = b;
  r := pg_temp.t(r, 'B8 un turno doble cancelado tampoco', not (public.duty_close_preview(s, g, b) ->> 'of_shift')::boolean);
  update public.shifts set site_id = s2, post_id = null where id = viejo;
  r := pg_temp.t(r, 'B5 un turno de otro sitio no dice nada', public.duty_close_preview(s, g, viejo) ->> 'of_shift' is null);
  perform set_config('request.jwt.claims', '{}', true);

  -- Se mueve la regla en UN lugar: todas se mueven.
  create or replace function private.arrival_from(p_start timestamptz) returns timestamptz language sql immutable as $f$ select p_start - interval '3 hours' $f$;
  movida := pg_temp.mide(co, adm, interval '2 hours 30 minutes');
  for k in select jsonb_object_keys(movida) order by 1 loop
    r := pg_temp.t(r, 'C ' || k || ': sigue a la dueña cuando la regla cambia', (movida ->> k)::boolean);
  end loop;

  raise exception E'\nINFORME:%', r;
end $$;
