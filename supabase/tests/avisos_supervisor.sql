-- Avisos al supervisor, respuesta al guarda y pánico en la bitácora. Todo se deshace ("R: ...").
-- Esperado: P1 aviso al Supervisor Demo; R1 bitácora=1 y aviso al guarda; R2 el guarda ve la respuesta;
-- R3 el guarda no puede responder; K1 pánico activado + atendido en la bitácora; K2 = 0 (el pánico no duplica aviso).
do $$
declare
  u_admin uuid := (select id from public.profiles where email = 'admin@dag.test');
  u_sup uuid := (select id from public.profiles where email = 'supervisor@dag.test');
  u_guard uuid := (select id from public.profiles where username = 'guarda' and role = 'guard' limit 1);
  s uuid := (select id from public.sites where name = 'Demo · Condominio Zona 15');
  l uuid := gen_random_uuid();
  a uuid; r text := ''; v text; n int; j jsonb; pe uuid := gen_random_uuid();
begin
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.add_log_entry(l, s, null, 'incidente', 'Prueba: puerta forzada', now(), null);
  execute 'reset role';
  select id into a from public.alerts where source_id = l;
  select string_agg(coalesce(p.full_name,'?') || ': ' || o.title, ' | ') into v from public.push_outbox o join public.profiles p on p.id = o.user_id where o.dedupe_key like 'alert:' || a::text || '%';
  r := r || 'P1 aviso del incidente -> ' || coalesce(v, 'NADIE') || '; ';
  perform set_config('request.jwt.claims', json_build_object('sub', u_sup, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  perform public.alert_respond(a, 'on_way', 'Llego en 10 min');
  perform public.alert_respond(a, 'on_way', 'Llego en 10 min');
  execute 'reset role';
  select count(*) into n from public.site_log where site_id = s and category = 'respuesta' and created_at > now() - interval '1 minute';
  select o.title || ' / ' || o.body into v from public.push_outbox o where o.dedupe_key = 'alert_resp:' || a::text || ':on_way';
  r := r || format('R1 bitácora respuesta=%s; aviso al guarda: %s; ', n, v);
  perform set_config('request.jwt.claims', json_build_object('sub', u_guard, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
  j := public.guard_context();
  r := r || 'R2 guarda ve: ' || (j -> 'responses' -> 0 ->> 'kind') || ' de ' || (j -> 'responses' -> 0 ->> 'name') || '; ';
  begin
    perform public.alert_respond(a, 'ack');
    r := r || 'R3 FALLA: el guarda respondió; ';
  exception when others then r := r || 'R3 ok el guarda no responde; '; end;
  execute 'reset role';
  insert into public.panic_events (id, company_id, site_id, sender_id, sender_role, sender_name, happened_at)
  values (pe, (select company_id from public.sites where id = s), s, u_guard, 'guard', 'Guarda Demo', now() - interval '3 minutes');
  update public.panic_events set attended_by = u_admin, attended_name = 'Admin Demo', attended_at = now() where id = pe;
  select string_agg(body, ' | ' order by happened_at) into v from public.site_log where site_id = s and category = 'panico' and created_at > now() - interval '1 minute';
  r := r || 'K1 bitácora pánico: ' || coalesce(v, 'NADA') || '; ';
  select count(*) into n from public.push_outbox where kind='alert' and created_at > now() - interval '1 minute' and title like '%PÁNICO%';
  r := r || format('K2 avisos duplicados por pánico=%s (esperado 0); ', n);
  raise exception 'R: %', r;
end $$;
