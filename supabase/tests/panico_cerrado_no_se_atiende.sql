-- Prueba: un pánico cerrado no se puede atender ni marcar "llegué" (caso de 2 teléfonos con el mismo supervisor).
-- Se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, true);
  execute 'set local role authenticated';
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); sup uuid := gen_random_uuid(); g1 uuid := gen_random_uuid();
  s uuid := gen_random_uuid(); p1 uuid := gen_random_uuid();
  e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid();
  r text := ''; uid uuid; ok boolean; res jsonb; ev public.panic_events%rowtype; n0 int; n1 int;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cerrado');
  foreach uid in array array[sup, g1] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (sup, co, 'supervisor', 'Sup Cerrado', sup || '@prueba.invalid', null),
    (g1, co, 'guard', 'Guarda Cerrado', null, 'cerr1');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio cerrado', 14.6, -90.5, 100);
  insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (sup, s, co);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p1, co, s, 'Entrada');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at)
  values (co, s, p1, 'reception', g1, now() - interval '1 hour');

  -- Dos pánicos del guarda: e1 se cierra, e2 sigue abierto (control).
  perform pg_temp.as_user(g1);
  perform public.trigger_panic(e1, s, p1, 14.6, -90.5, now());
  perform public.trigger_panic(e2, s, p1, 14.6, -90.5, now());
  reset role;
  update public.panic_events set closed_at = now() where id = e1;

  select count(*) into n0 from public.push_outbox where company_id = co;
  perform pg_temp.as_user(sup);
  ok := public.attend_panic(e1);
  reset role;
  r := r || 'D1 atender un pánico cerrado devuelve falso: ' || case when ok is false then 'ok' else 'FALLA' end;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nD2 el pánico cerrado sigue sin atendido: ' || case when ev.attended_at is null and ev.attended_by is null then 'ok' else 'FALLA' end;
  select count(*) into n1 from public.push_outbox where company_id = co;
  r := r || E'\nD3 no se avisó "Ayuda en camino" al guarda: ' || case when n1 = n0 then 'ok' else 'FALLA' end;
  r := r || E'\nD4 el caso no recibió mensaje de ayuda en camino: ' ||
       case when not exists (select 1 from public.alert_messages m join public.alerts a on a.id = m.alert_id
                             where a.source = 'panic' and a.source_id = e1 and m.body like 'Ayuda en camino%') then 'ok' else 'FALLA' end;

  -- "Llegué" sobre el cerrado también se rechaza (aunque el servidor tuviera attended_at de antes).
  update public.panic_events set attended_at = now(), attended_by = sup where id = e1;
  perform pg_temp.as_user(sup);
  res := public.panic_arrive(e1, 14.6, -90.5);
  reset role;
  r := r || E'\nD5 marcar llegada en un pánico cerrado se rechaza con aviso: ' ||
       case when (res ->> 'ok')::boolean is false and (res ->> 'closed')::boolean then 'ok' else 'FALLA ' || res::text end;
  select * into ev from public.panic_events where id = e1;
  r := r || E'\nD6 no quedó llegada marcada: ' || case when ev.help_arrived_at is null then 'ok' else 'FALLA' end;

  -- Control: el pánico abierto sí se atiende y se marca llegada.
  perform pg_temp.as_user(sup);
  ok := public.attend_panic(e2);
  reset role;
  r := r || E'\nD7 un pánico abierto sí se atiende: ' || case when ok then 'ok' else 'FALLA' end;
  perform pg_temp.as_user(sup);
  res := public.panic_arrive(e2, 14.6, -90.5);
  reset role;
  r := r || E'\nD8 y se marca la llegada dentro del sitio: ' || case when (res ->> 'ok')::boolean then 'ok' else 'FALLA ' || res::text end;

  raise exception E'\nINFORME:\n%', r;
end $$;
