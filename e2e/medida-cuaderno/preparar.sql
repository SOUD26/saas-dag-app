-- LA MEDIDA DEL CUADERNO (medir.mjs): crea su propia empresa, con un sitio por teléfono. No toca ninguna otra.
-- SOLO staging o una base local. Nadie de esta empresa tiene un teléfono anotado, correo de verdad ni número de emergencia:
-- sus pánicos no pueden avisarle a nadie. Variables (psql -v): telefonos, clave (inventada en cada corrida). Escribe un JSON.
\set ON_ERROR_STOP on
set statement_timeout = '5min';
set request.jwt.claims = '{}';
begin;
create temp table caso on commit drop as
  select n, gen_random_uuid() as beto, gen_random_uuid() as juan, gen_random_uuid() as sitio, gen_random_uuid() as garita, gen_random_uuid() as ronda,
         gen_random_uuid() as telefono, 14.6 + n * 0.01 as lat, -90.5 as lng, null::text as llave_panico, null::text as llave
    from generate_series(0, :telefonos - 1) n;
create temp table empresa on commit drop as select gen_random_uuid() as id, gen_random_uuid() as sup;

insert into public.companies (id, name) select id, 'PRUEBA carga del cuaderno (borrar)' from empresa;
insert into public.company_modules (company_id, module, enabled) select e.id, m.key, true from empresa e, public.modules m where not m.always_on
  on conflict (company_id, module) do update set enabled = true;
insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data,
                        confirmation_token, recovery_token, email_change, email_change_token_new)
  select u, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', u || '@prueba.invalid', extensions.crypt(:'clave', extensions.gen_salt('bf', 4)),
         now(), now(), now(), '{"provider":"email","providers":["email"]}', '{}', '', '', '', ''
    from (select sup from empresa union all select beto from caso union all select juan from caso) x(u);
insert into public.profiles (id, company_id, role, full_name, email) select sup, id, 'supervisor', 'Supervisor de la medida', sup || '@prueba.invalid' from empresa;
insert into public.profiles (id, company_id, role, full_name, username)
  select u, e.id, 'guard', nombre || ' ' || n, 'g' || left(replace(u::text, '-', ''), 12)
    from empresa e, (select n, beto, 'Beto' from caso union all select n, juan, 'Juan' from caso) x(n, u, nombre);
insert into public.sites (id, company_id, name, lat, lng, radius_m, visitor_control) select sitio, e.id, 'Sitio ' || n, lat, lng, 100, true from caso, empresa e;
insert into public.site_posts (id, company_id, site_id, name)
  select garita, e.id, sitio, 'Garita' from caso, empresa e union all select ronda, e.id, sitio, 'Ronda' from caso, empresa e;
insert into public.supervisor_sites (supervisor_id, site_id, company_id) select e.sup, sitio, e.id from caso, empresa e;
insert into public.guard_sites (guard_id, site_id, company_id) select beto, sitio, e.id from caso, empresa e union all select juan, sitio, e.id from caso, empresa e;
insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at)
  select e.id, sitio, p, g, now() - interval '3 hours', now() + interval '6 hours'
    from empresa e, (select sitio, garita, beto from caso union all select sitio, ronda, juan from caso) x(sitio, p, g);
insert into public.post_handovers (company_id, site_id, post_id, actor_id, kind, created_at, happened_at)
  select e.id, sitio, p, g, 'reception', now() - interval '3 hours', now() - interval '3 hours'
    from empresa e, (select sitio, garita, beto from caso union all select sitio, ronda, juan from caso) x(sitio, p, g);
-- Las dos llaves del teléfono, pedidas como las pide la app: con la sesión de su guarda.
do $$
declare x record; v_panico text; v_llave text;
begin
  for x in select * from caso loop
    perform set_config('request.jwt.claims', json_build_object('sub', x.beto, 'role', 'authenticated')::text, true);
    set local role authenticated;
    v_panico := public.panic_ticket_issue(x.telefono);
    v_llave := public.note_key_issue(x.telefono, now() - interval '4 hours', '{"age_s": 14400}');
    reset role;
    update caso set llave_panico = v_panico, llave = v_llave where n = x.n;
  end loop;
  perform set_config('request.jwt.claims', '{}', true);
end $$;
select json_build_object('empresa', (select id from empresa), 'telefonos', (select json_agg(caso order by n) from caso));
commit;
