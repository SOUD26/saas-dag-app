-- "Guardas a la vez" y "plantilla" son dos números (Isaac, 2026-12-19). Reproduce Casa en Seguridad Guatemala: un puesto
-- de 1 guarda con descansero (plantilla 2) NO debe dar "Falta un guarda en el puesto".
-- Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
\ir dos_conexiones/comun/cupo_de_dos.sql
create function pg_temp.mk(p_role text, p_co uuid, p_name text, p_user text default null) returns uuid
language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email, username)
  values (u, p_co, p_role::public.app_role, p_name, case when p_role = 'guard' then null else u || '@prueba.invalid' end, p_user);
  return u;
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid();
  p1 uuid := gen_random_uuid(); p2 uuid := gen_random_uuid();
  adm uuid; ga uuid; gb uuid; gc uuid;
  r text := ''; n int; v text; ok boolean;
begin
  insert into public.companies (id, name, time_format) values (co, 'Empresa A La Vez', '12h');
  adm := pg_temp.mk('company_admin', co, 'Admin A La Vez');
  ga := pg_temp.mk('guard', co, 'Guarda Uno', 'alavez1');
  gb := pg_temp.mk('guard', co, 'Guarda Dos', 'alavez2');
  gc := pg_temp.mk('guard', co, 'Guarda Tres', 'alavez3');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Casa A La Vez', 14.6, -90.5, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (ga, s, co), (gb, s, co), (gc, s, co);
  -- p1: como Casa. Plantilla 2 (con descansero) y nadie dijo cuántos a la vez. p2: de verdad pide 2 a la vez.
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required) values (p1, co, s, 'Garita', 8, 2);
  insert into public.site_posts (id, company_id, site_id, name, shift_hours, guards_required, guards_on_duty) values (p2, co, s, 'Portón', 8, 3, 2);
  r := pg_temp.t(r, 'A1 un puesto nace con 1 guarda a la vez aunque su plantilla sea 2',
    (select guards_on_duty = 1 and guards_required = 2 from public.site_posts where id = p1));

  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values
    (co, s, p1, 'reception', ga, now() - interval '1 hour'), (co, s, p2, 'reception', gb, now() - interval '1 hour');
  insert into public.guard_presence (guard_id, company_id, site_id, happened_at, last_beat_at, inside_site) values
    (ga, co, s, now(), now(), true), (gb, co, s, now(), now(), true);

  n := private.post_short_tick();
  update private.post_short set since = now() - interval '11 minutes';
  n := private.post_short_tick();
  r := pg_temp.t(r, 'A2 plantilla 2 con 1 guarda a la vez: NO hay "Falta un guarda"',
    not exists (select 1 from private.post_short where post_id = p1)
    and not exists (select 1 from public.alerts where post_id = p1 and title = 'Falta un guarda en el puesto'));
  r := pg_temp.t(r, 'A3 el que pide 2 a la vez y tiene 1: sí avisa',
    exists (select 1 from public.alerts where post_id = p2 and title = 'Falta un guarda en el puesto' and reviewed_at is null));
  r := pg_temp.t(r, 'A4 la tarjeta del puesto usa los guardas a la vez, no la plantilla',
    (select count(*) = 2 from private.post_holders(s))
    and (select guards_on_duty from public.site_posts where id = p2) = 2);

  -- Cupo 1: quien recibe saca al anterior, aunque la plantilla sea 2.
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'reception', gc, now());
  r := pg_temp.t(r, 'B1 plantilla 2 no es cupo 2: el puesto sigue con un solo titular',
    (select count(*) = 1 from private.post_holders(s) h where h.post_id = p1));

  -- El administrador baja el puesto a 1 guarda a la vez: el aviso abierto se cierra solo (antes quedaba colgado).
  update public.site_posts set guards_on_duty = 1 where id = p2;
  n := private.post_short_tick();
  select review_note into v from public.alerts where post_id = p2 and title = 'Falta un guarda en el puesto';
  r := pg_temp.t(r, 'C1 al bajar a 1 a la vez, el aviso se cierra solo (' || coalesce(v, 'sigue abierto') || ')',
    v is not null and not exists (select 1 from private.post_short where post_id = p2));

  -- Vuelve a pedir 2, sale de nuevo, y el sitio se apaga: también se cierra.
  update public.site_posts set guards_on_duty = 2 where id = p2;
  n := private.post_short_tick();
  update private.post_short set since = now() - interval '11 minutes' where post_id = p2;
  n := private.post_short_tick();
  ok := exists (select 1 from private.post_short where post_id = p2);
  -- Con alguien en un puesto el sitio no se apaga (turnos R20, 24 dic): primero se cierran sus turnos.
  perform private.duty_end(g.reception_id, 'admin_closed', adm, now(), 'Cierre de la prueba', 'se cerró su turno para apagar el sitio')
     from public.site_posts sp cross join lateral private.post_guards(sp.id) g
    where sp.site_id = s and g.reception_id is not null;
  update public.sites set active = false where id = s;
  n := private.post_short_tick();
  r := pg_temp.t(r, 'C2 sitio apagado: la cuenta se borra y no queda aviso abierto',
    ok and not exists (select 1 from private.post_short where post_id = p2)
    and not exists (select 1 from public.alerts where post_id = p2 and title = 'Falta un guarda en el puesto' and reviewed_at is null));

  -- D1 (C323 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md): lo que manda la ficha pasa por la regla, encendida.
  set constraints all immediate;
  update public.site_posts set guards_on_duty = 1 where id = p2;
  alter table public.site_posts enable trigger site_post_one_guard;
  update public.sites set active = true where id = s;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  foreach ok in array array[true, false] loop
    begin
      perform public.save_site(s, jsonb_build_object('name', 'Casa A La Vez', 'lat', 14.6, 'lng', -90.5, 'radius_m', 100,
        'posts', jsonb_build_array(
          jsonb_build_object('id', p1, 'name', 'Garita', 'cover_from', '06:00', 'cover_to', '06:00', 'shift_hours', 8, 'guards_required', 4)
            || case when ok then '{"guards_on_duty": 3}'::jsonb else '{}' end,
          jsonb_build_object('id', p2, 'name', 'Portón', 'cover_from', '06:00', 'cover_to', '06:00', 'shift_hours', 8, 'guards_required', 5))), true);
      v := 'guardó';
    exception when others then v := sqlerrm; end;
    v := v || ' · ' || (select string_agg(name || ' ' || guards_required || '/' || guards_on_duty, ', ' order by name) from public.site_posts where site_id = s);
    if ok then
      r := pg_temp.t(r, 'D1 C323 la ficha manda 3 a la vez: se rechaza y no cambia nada (' || v || ')',
        v like 'El puesto «Garita» lleva un solo guarda a la vez.%' and v like '% · Garita 2/1, Portón 3/1');
    else
      r := pg_temp.t(r, 'D1 C323 sin el dato guarda la plantilla y cada puesto sigue con uno (' || v || ')', v = 'guardó · Garita 4/1, Portón 5/1');
    end if;
  end loop;

  raise exception E'\nINFORME:%', r;
end $$;
