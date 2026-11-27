-- Pruebas del botón de pánico (como cada rol real). Se deshace sola: termina en error con los resultados.
-- Esperado: P1=1, P2/P3/P7 rechazados, P4=1, P5=1, P6=0, P8=t, P9=f, P11=2.
do $$
declare
  u_admin uuid := (select id from public.profiles where email = 'admin@dag.test');
  u_sup uuid := (select id from public.profiles where email = 'supervisor@dag.test');
  u_guard uuid := (select id from public.profiles where username = 'guarda' and role = 'guard' limit 1);
  u_super uuid := (select id from public.profiles where role = 'super_admin' limit 1);
  s_mine uuid; c_other uuid; s_other uuid;
  r text := ''; n bigint; ok boolean;
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid();
begin
  select gs.site_id into s_mine from public.guard_sites gs join public.sites s on s.id = gs.site_id
   where gs.guard_id = u_guard and gs.active and s.active order by gs.site_id limit 1;
  insert into public.companies (name) values ('Prueba Panico Ajena') returning id into c_other;
  insert into public.sites (company_id, name, lat, lng) values (c_other, 'Sitio ajeno panico', 14.6, -90.5) returning id into s_other;

  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.trigger_panic(e1, s_mine, null, 14.6, -90.5, now());
  perform public.trigger_panic(e1, s_mine, null, 14.6, -90.5, now());
  select count(*) into n from public.panic_events where id = e1;
  r := r || format('P1 guarda dispara y reenvío no duplica=%s; ', n);
  begin perform public.trigger_panic(gen_random_uuid(), s_other, null, null, null, now()); r := r || 'P2 PERMITIÓ (MAL); ';
  exception when others then r := r || 'P2 sitio ajeno rechazado; '; end;
  begin perform public.attend_panic(e1); r := r || 'P3 PERMITIÓ (MAL); ';
  exception when others then r := r || 'P3 guarda no atiende; '; end;
  execute 'reset role';

  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.panic_events where id = e1;
  r := r || format('P4 supervisor del sitio ve=%s; ', n);
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.panic_events where id = e1;
  r := r || format('P5 admin de la empresa ve=%s; ', n);
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_super, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from public.panic_events where id = e1;
  r := r || format('P6 super admin ve=%s; ', n);
  begin perform public.attend_panic(e1); r := r || 'P7 PERMITIÓ (MAL); ';
  exception when others then r := r || 'P7 super admin no atiende; '; end;
  execute 'reset role';

  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  ok := public.attend_panic(e1); r := r || format('P8 supervisor primero=%s; ', ok);
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  ok := public.attend_panic(e1); r := r || format('P9 admin segundo=%s; ', ok);
  perform public.trigger_panic(e2, s_mine, null, null, null, now());
  select count(*) into n from public.alerts where source = 'panic' and source_id in (e1, e2) and severity = 'red';
  r := r || format('P11 alertas rojas=%s; ', n);
  execute 'reset role';
  raise exception 'RESULTADOS: %', r;
end $$;
