-- UN PUESTO, UN GUARDA, en la ficha del sitio (casos C301 a C310 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md; contrato de turnos
-- 1.b, P1). La única que decide es private.site_post_one_guard. Datos propios; se deshace sola (INFORME). Esperado: todo "ok".
-- Se corre desde la raíz del repositorio: C310 usa la migración de verdad, no una copia.
\set ON_ERROR_STOP on
\set paso `sed -n '/^-- Primero se toma la tabla/,$p' supabase/migrations/20261225213700_un_puesto_un_guarda.sql`
\set regla `cat supabase/migrations/20261225213700_un_puesto_un_guarda.sql`
select set_config('prueba.paso', :'paso', false), set_config('prueba.regla', :'regla', false) \g /dev/null
create function pg_temp.mk(p_role text, p_co uuid, p_name text) returns uuid language plpgsql as $f$
declare u uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, email) values (u, p_co, p_role::public.app_role, p_name, u || '@prueba.invalid');
  return u;
end $f$;
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.puesto(p_name text, p_req int, p_mas jsonb default '{}') returns jsonb language sql as $f$
  select jsonb_build_object('name', p_name, 'cover_from', '07:00', 'cover_to', '19:00', 'shift_hours', 12, 'guards_required', p_req) || p_mas $f$;
-- Guarda la ficha como esa persona. Contesta el sitio o lo que la persona lee.
create function pg_temp.guarda(p_who uuid, p_site uuid, p_name text, variadic p_posts jsonb[]) returns text language plpgsql as $f$
declare v text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_who, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin
    v := public.save_site(p_site, jsonb_build_object('name', p_name, 'lat', 14.6, 'lng', -90.5, 'radius_m', 100, 'posts', to_jsonb(p_posts)), false);
  exception when others then v := sqlstate || ' ' || sqlerrm; end;
  execute 'reset role';
  return v;
end $f$;
create function pg_temp.puestos(p_site uuid) returns text language sql as $f$
  select string_agg(name || ' ' || guards_on_duty || ' de ' || guards_required, ', ' order by sort_order) from public.site_posts where site_id = p_site and active $f$;
create function pg_temp.mensaje(p_name text) returns text language sql as $f$
  select 'El puesto «' || p_name || '» lleva un solo guarda a la vez. Deje «Guardas a la vez» en 1. Si necesita dos guardas al mismo tiempo, '
         || 'agregue otro puesto, por ejemplo Garita 1 y Garita 2.' $f$;
create function pg_temp.intenta(p_sql text, p_rol text default null) returns text language plpgsql as $f$
declare n int; v text;
begin
  if p_rol is not null then execute 'set local role ' || p_rol; end if;
  begin execute p_sql; get diagnostics n = row_count; v := 'entró en ' || n;
  exception when others then v := sqlerrm; end;
  execute 'reset role';
  return v;
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); adm uuid; sup uuid; s uuid; g uuid; otra uuid; r text := ''; v text; antes text; x text;
begin
  insert into public.companies (id, name) values (co, 'Empresa Un Puesto');
  adm := pg_temp.mk('company_admin', co, 'Admin Un Puesto'); sup := pg_temp.mk('supervisor', co, 'Sup Un Puesto');

  s := pg_temp.guarda(adm, null, 'Casa', pg_temp.puesto('Garita', 2))::uuid;
  r := pg_temp.t(r, 'C301 la app nueva no manda el número: el puesto nace con uno a la vez (' || pg_temp.puestos(s) || ')', pg_temp.puestos(s) = 'Garita 1 de 2');
  select id into g from public.site_posts where site_id = s;

  v := pg_temp.guarda(adm, s, 'Casa', pg_temp.puesto('Garita', 3, jsonb_build_object('id', g, 'guards_on_duty', 1)));
  r := pg_temp.t(r, 'C302 un APK viejo manda 1: se guarda como hoy (' || pg_temp.puestos(s) || ')', v = s::text and pg_temp.puestos(s) = 'Garita 1 de 3');

  select to_jsonb(st)::text || (select jsonb_agg(sp)::text from public.site_posts sp where sp.site_id = st.id) into antes from public.sites st where id = s;
  v := pg_temp.guarda(adm, s, 'Casa con otro nombre', pg_temp.puesto('Garita', 5, jsonb_build_object('id', g, 'guards_on_duty', 2, 'orders', 'Otra consigna')));
  select to_jsonb(st)::text || (select jsonb_agg(sp)::text from public.site_posts sp where sp.site_id = st.id) into x from public.sites st where id = s;
  r := pg_temp.t(r, 'C303 un APK viejo manda 2 en un puesto que ya existe: no cambia nada del sitio y lee qué hacer (' || v || ')',
    v = '22023 ' || pg_temp.mensaje('Garita') and x = antes);

  v := pg_temp.guarda(adm, s, 'Casa', pg_temp.puesto('Garita', 3, jsonb_build_object('id', g)), pg_temp.puesto('Portón', 3, '{"guards_on_duty": 2}'));
  r := pg_temp.t(r, 'C304 el segundo puesto, nuevo, manda 2: el mensaje nombra a ese', v = '22023 ' || pg_temp.mensaje('Portón') and pg_temp.puestos(s) = 'Garita 1 de 3');
  v := pg_temp.guarda(adm, null, 'Sitio que no nace', pg_temp.puesto('Lobby', 1, '{"guards_on_duty": 50}'));
  r := pg_temp.t(r, 'C304 un sitio nuevo con un puesto de 50: no nace', v = '22023 ' || pg_temp.mensaje('Lobby')
    and not exists (select 1 from public.sites where company_id = co and name = 'Sitio que no nace'));

  foreach x in array array['2', '0', 'null', '51'] loop
    v := pg_temp.intenta(format('update public.site_posts set guards_on_duty = %s where id = %L', x, g));
    r := pg_temp.t(r, 'C305 escribir ' || x || ' directo en la tabla, como dueño de la base: no entra', v = pg_temp.mensaje('Garita'));
    v := pg_temp.intenta(format('insert into public.site_posts (company_id, site_id, name, guards_on_duty) values (%L, %L, ''Azotea'', %s)', co, s, x));
    r := pg_temp.t(r, 'C305 crear un puesto con ' || x || ' directo en la tabla: no entra', v = pg_temp.mensaje('Azotea'));
  end loop;
  perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  v := pg_temp.intenta(format('update public.site_posts set guards_on_duty = 2 where id = %L', g), 'authenticated');
  r := pg_temp.t(r, 'C305 lo mismo con la sesión del administrador (' || v || ')', v not like 'entró en 1' and pg_temp.puestos(s) = 'Garita 1 de 3');

  -- Un disparador que solo mira esa columna no corre con lo demás: se pone la regla a rechazar todo y lo demás entra igual.
  create or replace function private.site_post_one_guard() returns trigger language plpgsql as $f$ begin raise exception 'pasó por el disparador'; end $f$;
  v := pg_temp.intenta(format('update public.site_posts set name = ''Garita 1'', cover_to = ''20:00'', orders = ''Pedir documento'' where id = %L', g));
  r := pg_temp.t(r, 'C306 cambiar nombre, horario y consignas no pasa por el disparador (' || v || ')', v = 'entró en 1');
  v := pg_temp.intenta(format('update public.site_posts set active = false where id = %L', g));
  r := pg_temp.t(r, 'C306 apagar un puesto no pasa por el disparador (' || v || ')', v = 'entró en 1');
  v := pg_temp.intenta(format('update public.site_posts set guards_on_duty = 1 where id = %L', g));
  r := pg_temp.t(r, 'C306 y la comprobación sirve: escribir el número sí pasa', v = 'pasó por el disparador');
  execute substring(current_setting('prueba.regla') from '(?s)create or replace function private\.site_post_one_guard.*?end \$function\$;');
  update public.site_posts set active = true, name = 'Garita' where id = g;

  v := pg_temp.guarda(sup, null, 'Propuesta', pg_temp.puesto('Garita', 2, '{"guards_on_duty": 2}'));
  r := pg_temp.t(r, 'C307 un supervisor propone un sitio con 2: lee lo mismo', v = '22023 ' || pg_temp.mensaje('Garita'));
  v := pg_temp.guarda(sup, null, 'Propuesta', pg_temp.puesto('Garita', 2));
  r := pg_temp.t(r, 'C307 sin el número, la propuesta sí se guarda', pg_temp.puestos(private.try_uuid(v)) = 'Garita 1 de 2');

  v := pg_temp.guarda(adm, s, 'Casa', pg_temp.puesto('Garita 1', 2, jsonb_build_object('id', g)), pg_temp.puesto('Garita 2', 2));
  r := pg_temp.t(r, 'C308 dos guardas al mismo tiempo son dos puestos (' || pg_temp.puestos(s) || ')', v = s::text and pg_temp.puestos(s) = 'Garita 1 1 de 2, Garita 2 1 de 2');

  v := pg_temp.guarda(adm, s, 'Casa', pg_temp.puesto('Garita 1', 0, jsonb_build_object('id', g)), pg_temp.puesto('Portón', 3));
  select id into otra from public.site_posts where site_id = s and active and name = 'Portón';
  update public.site_posts set cover_from = '00:00', cover_to = '00:00', created_at = now() - interval '2 days' where id in (g, otra);
  r := pg_temp.t(r, 'C309 guards_required sigue igual: con 0 no pide guarda, con 3 se turnan tres (' || pg_temp.puestos(s) || ')',
    pg_temp.puestos(s) = 'Garita 1 1 de 0, Portón 1 de 3' and not private.post_needs_guard(g, now()) and private.post_needs_guard(otra, now()));

  -- C310: la base como estaba antes de publicar, y el paso de verdad de la migración.
  execute 'set constraints all immediate';
  drop trigger site_post_one_guard on public.site_posts;
  alter table public.site_posts add constraint site_posts_guards_on_duty_check check (guards_on_duty between 1 and 50);
  update public.site_posts set guards_on_duty = 2 where id = g;
  v := pg_temp.intenta(current_setting('prueba.paso'));
  r := pg_temp.t(r, 'C310 con un puesto de 2, publicar se cancela y lo dice (' || v || ')', v like 'Hay 1 puesto(s) que piden más de un guarda a la vez (0 desactivados): no se cambió nada.%');
  update public.site_posts set active = false where id = g;
  v := pg_temp.intenta(current_setting('prueba.paso'));
  r := pg_temp.t(r, 'C310 uno desactivado también la detiene, y dice que está desactivado', v like 'Hay 1 puesto(s) % (1 desactivados)%');
  r := pg_temp.t(r, 'C310 y no dejó nada a medias', not exists (select 1 from pg_trigger where tgname = 'site_post_one_guard')
    and exists (select 1 from pg_constraint where conname = 'site_posts_guards_on_duty_check'));
  update public.site_posts set guards_on_duty = 1 where id = g;
  v := pg_temp.intenta(current_setting('prueba.paso'));
  r := pg_temp.t(r, 'C310 sin ninguno, sigue: queda la regla y se va la restricción vieja (' || v || ')', v like 'entró%'
    and pg_temp.intenta(format('update public.site_posts set guards_on_duty = 2 where id = %L', g)) like 'El puesto%'
    and not exists (select 1 from pg_constraint where conname = 'site_posts_guards_on_duty_check'));

  raise exception E'\nINFORME:%', r;
end $$;
