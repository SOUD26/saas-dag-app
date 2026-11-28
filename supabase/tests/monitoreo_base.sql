-- Monitoreo: turnos, relevo por código y aislamiento. Todo se deshace ("R: ...").
do $$
declare
  u_admin uuid := (select id from public.profiles where email = 'admin@dag.test');
  u_sup uuid := (select id from public.profiles where email = 'supervisor@dag.test');
  u_guard uuid := (select id from public.profiles where username = 'guarda' and role = 'guard' limit 1);
  s uuid := (select id from public.sites where name = 'Demo · Condominio Zona 15');
  co uuid := (select company_id from public.sites where name = 'Demo · Condominio Zona 15');
  u_mon uuid := gen_random_uuid();
  u_mon2 uuid := gen_random_uuid();
  pe uuid := gen_random_uuid();
  r text := ''; n int; n2 int; j jsonb; code text;
begin
  insert into auth.users (id, aud, role, email) values (u_mon, 'authenticated', 'authenticated', 'mon1@test.local'), (u_mon2, 'authenticated', 'authenticated', 'mon2@test.local');
  insert into public.profiles (id, company_id, role, full_name, username, email, active)
  values (u_mon, co, 'monitoreo', 'Operador Uno', 'mon1', 'mon1@test.local', true),
         (u_mon2, co, 'monitoreo', 'Operador Dos', 'mon2', 'mon2@test.local', true);
  insert into public.alerts (id, company_id, site_id, severity, source, title) values (gen_random_uuid(), co, s, 'red', 'manual', 'Prueba monitoreo');

  -- M1 quién puede iniciar turno
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform public.monitor_start(); r := r || 'M1a FALLA guarda inició; '; exception when others then r := r || 'M1a ok guarda no; '; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform public.monitor_start(); r := r || 'M1b ok admin puede cubrir (migración monitoreo_3); '; exception when others then r := r || 'M1b FALLA admin no pudo; '; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', u_mon, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.monitor_start();
  j := public.monitor_beat(true, false);
  r := r || 'M1c monitor_beat=' || (j ->> 'on_duty') || '; ';

  -- M2 aislamiento: solo su empresa y solo las 4 tablas
  select count(*) into n from public.alerts; select count(*) into n2 from public.sites;
  r := r || format('M2a ve alertas=%s sitios=%s; ', n, n2);
  select count(*) into n from public.sites where company_id <> co;
  r := r || format('M2b sitios de otras empresas=%s (esperado 0); ', n);
  select count(*) into n from public.staff_records; select count(*) into n2 from public.documents;
  r := r || format('M2c fichas RR.HH.=%s documentos=%s (esperado 0 y 0); ', n, n2);
  select count(*) into n from public.access_entries;
  r := r || format('M2d ingresos de visitantes=%s (esperado 0); ', n);
  -- no puede crear código sin... (sí puede: está de turno)
  j := public.monitor_code_create(12); code := j ->> 'code';
  r := r || 'M3a operador de turno crea código de ' || length(code) || ' letras; ';
  execute 'reset role';

  -- M4 operador fuera de turno no crea código
  perform set_config('request.jwt.claims', json_build_object('sub', u_mon2, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform public.monitor_code_create(12); r := r || 'M3b FALLA operador sin turno creó código; '; exception when others then r := r || 'M3b ok sin turno no crea; '; end;
  execute 'reset role';

  -- M5 supervisor: no crea código, canjea el del operador, cubre, termina
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform public.monitor_code_create(12); r := r || 'M4a FALLA supervisor creó código; '; exception when others then r := r || 'M4a ok supervisor no crea; '; end;
  begin perform public.monitor_start(); r := r || 'M4b FALLA supervisor sin relevo inició; '; exception when others then r := r || 'M4b ok sin relevo no inicia; '; end;
  j := public.monitor_code_redeem('XXXXXXXX'); r := r || 'M4c código malo=' || (j ->> 'reason') || '; ';
  j := public.monitor_code_redeem(code); r := r || 'M4d código bueno ok=' || (j ->> 'ok') || '; ';
  j := public.monitor_code_redeem(code); r := r || 'M4e reuso ok=' || (j ->> 'ok') || '; ';
  perform public.monitor_start();
  select count(*) into n from public.alerts;
  r := r || format('M4f cubriendo ve alertas=%s; ', n);
  select count(*) into n from public.staff_records;
  r := r || format('M4g fichas=%s (esperado 0 o las de su propio alcance); ', n);
  perform public.monitor_cover_end();
  begin perform public.monitor_start(); r := r || 'M4h FALLA inició tras terminar; '; exception when others then r := r || 'M4h ok terminado no inicia; '; end;
  -- fuerza bruta
  for n in 1..5 loop j := public.monitor_code_redeem('BADBADBA'); end loop;
  j := public.monitor_code_redeem('BADBADBA'); r := r || 'M5 tras 5 fallos=' || (j ->> 'reason') || '; ';
  execute 'reset role';

  -- M6 la central atiende pánico
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, co, s, u_guard, 'guard', 'Guarda Demo', now());
  perform set_config('request.jwt.claims', json_build_object('sub', u_mon, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  r := r || 'M6 monitoreo atiende pánico=' || public.attend_panic(pe)::text || '; ';
  perform public.alert_respond((select id from public.alerts where title = 'Prueba monitoreo'), 'text', 'Monitoreo llamó a PNC');
  r := r || 'M6b respondió alerta; ';
  execute 'reset role';

  -- M7 latido viejo = fuera de turno
  update public.monitor_shifts set last_beat_at = now() - interval '3 minutes' where user_id = u_mon and ended_at is null;
  perform set_config('request.jwt.claims', json_build_object('sub', u_admin, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.monitor_status();
  r := r || 'M7 de turno tras 3 min sin latido=' || jsonb_array_length(j -> 'on_duty') || ' (esperado 0); ';
  execute 'reset role';
  raise exception 'R: %', r;
end $$;
