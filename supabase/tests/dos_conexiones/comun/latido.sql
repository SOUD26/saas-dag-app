-- Un guarda de turno y su latido, como los manda el teléfono. Lo usan latido_primero.sql y dos_conexiones/latido_con_la_base_frenada.sh.
create schema latido;
create type latido.caso as (co uuid, sup uuid, g uuid, s uuid, po uuid, sh uuid, k uuid, tk text);
-- Una empresa con un guarda de turno: recibió hace 40 minutos y su teléfono tiene llave.
create function latido.caso() returns latido.caso language plpgsql as $f$
declare c latido.caso; u uuid;
begin
  c := row(gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), null);
  insert into public.companies (id, name) values (c.co, 'Latido Primero');
  foreach u in array array[c.sup, c.g] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, username, email) values
    (c.sup, c.co, 'supervisor', 'Sahir', null, c.sup || '@prueba.invalid'), (c.g, c.co, 'guard', 'Beto', 'lat' || left(c.g::text, 8), null);
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (c.s, c.co, 'Casa', 14.6, -90.5, 100);
  insert into public.site_posts (id, company_id, site_id, name) values (c.po, c.co, c.s, 'Garita');
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (c.sup, c.s, c.co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (c.g, c.s, c.co);
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
  values (c.sh, c.co, c.s, c.po, c.g, now() - interval '1 hour', now() + interval '6 hours');
  insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind, created_at, happened_at)
  values (c.co, c.s, c.po, c.g, 'reception', now() - interval '40 minutes', now() - interval '40 minutes');
  c.tk := latido.llave(c.g, c.k);
  return c;
end $f$;
create function latido.llave(p_g uuid, p_k uuid) returns text language plpgsql as $f$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_g, 'role', 'authenticated')::text, true);
  set local role authenticated; v := public.panic_ticket_issue(p_k); reset role;
  return v;
end $f$;
-- Un latido como lo manda el servicio del teléfono: sin sesión, con su llave.
create function latido.late(c latido.caso, p_id uuid default gen_random_uuid(), p_at timestamptz default now(), p_k uuid default null, p_tk text default null,
                             p_lat float8 default 14.6, p_gps boolean default true, p_mock boolean default false, p_dormido timestamptz default null, p_corte jsonb default null)
returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  set local role anon;
  j := public.guard_beat_ticket(coalesce(p_tk, c.tk), p_id, p_at, p_lat, -90.5, 10::real, 80, false, jsonb_build_object('location', 'ok', 'gps_on', p_gps), p_mock,
                                coalesce(p_k, c.k), '9', p_dormido, 'x', '10', p_corte);
  reset role;
  return j;
end $f$;
-- Al puesto de ese guarda no llegó nadie, y Eva va en camino desde hace 20 minutos. Devuelve a Eva, con su teléfono.
create function latido.va_en_camino(c latido.caso) returns latido.caso language plpgsql as $f$
declare h latido.caso := latido.caso();
begin
  delete from public.post_handovers where site_id in (c.s, h.s);
  update public.shifts set cancelled = true where id = h.sh;
  delete from public.guard_sites where guard_id = h.g;
  update public.profiles set company_id = c.co, full_name = 'Eva' where id = h.g;
  update private.panic_tickets set company_id = c.co where guard_id = h.g;
  insert into public.guard_sites (guard_id, site_id, company_id) values (h.g, c.s, c.co);
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
  values (c.co, c.s, c.po, c.g, 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
  perform set_config('request.jwt.claims', json_build_object('sub', c.sup, 'role', 'authenticated')::text, true);
  set local role authenticated; perform public.shift_cover(c.sh, h.g, null, 'voy', now() + interval '10 minutes'); reset role;
  update public.shift_events set happened_at = now() - interval '20 minutes', cover_from = now() - interval '20 minutes' where shift_id = c.sh and event = 'covered';
  h.co := c.co; h.s := c.s; h.po := c.po;
  return h;
end $f$;
