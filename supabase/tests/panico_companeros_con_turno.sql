-- Prueba: compañeros de un pánico incluyen a los guardas con turno iniciado aunque no tengan puesto recibido.
-- Se deshace sola (termina en error con el INFORME). Esperado: todo "ok".
do $$
declare
  co uuid := gen_random_uuid(); s uuid := gen_random_uuid(); s2 uuid := gen_random_uuid(); p1 uuid := gen_random_uuid();
  p2 uuid := gen_random_uuid(); p3 uuid := gen_random_uuid(); p4 uuid := gen_random_uuid(); -- cada turno en su puesto (regla base 1)
  g1 uuid := gen_random_uuid(); g2 uuid := gen_random_uuid(); g3 uuid := gen_random_uuid(); g4 uuid := gen_random_uuid();
  g5 uuid := gen_random_uuid(); g6 uuid := gen_random_uuid();
  sh2 uuid := gen_random_uuid(); sh3 uuid := gen_random_uuid(); sh5 uuid := gen_random_uuid(); sh6 uuid := gen_random_uuid(); sh6b uuid := gen_random_uuid();
  r text := ''; uid uuid; peers uuid[];
begin
  insert into public.companies (id, name) values (co, 'Empresa Turno Compañeros');
  foreach uid in array array[g1, g2, g3, g4, g5, g6] loop
    insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
    values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  end loop;
  insert into public.profiles (id, company_id, role, full_name, email, username) values
    (g1, co, 'guard', 'Titular garita', null, 'ct1'),   -- tiene el puesto recibido
    (g2, co, 'guard', 'Apoyo con turno', null, 'ct2'),  -- turno iniciado, SIN puesto
    (g3, co, 'guard', 'Turno sin llegar', null, 'ct3'), -- tiene turno programado pero no ha llegado
    (g4, co, 'guard', 'Sin turno', null, 'ct4'),        -- del sitio, sin turno
    (g5, co, 'guard', 'Turno en otro sitio', null, 'ct5'),
    (g6, co, 'guard', 'Turno cancelado', null, 'ct6');
  insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio turno', 14.6, -90.5, 100), (s2, co, 'Otro sitio turno', 14.7, -90.6, 100);
  insert into public.guard_sites (guard_id, site_id, company_id) values (g1, s, co), (g2, s, co), (g3, s, co), (g4, s, co), (g6, s, co), (g5, s2, co);
  insert into public.site_posts (id, company_id, site_id, name) values (p1, co, s, 'Garita'), (p2, co, s, 'Portón'), (p3, co, s, 'Bodega'), (p4, co, s2, 'Garita');
  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, created_at) values (co, s, p1, 'reception', g1, now() - interval '1 hour');

  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values
    (sh2, co, s, p2, g2, now() - interval '1 hour', now() + interval '7 hours'),
    (sh3, co, s, p3, g3, now() + interval '1 hour', now() + interval '9 hours'),
    (sh5, co, s2, p4, g5, now() - interval '1 hour', now() + interval '7 hours');
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at, cancelled) values
    (sh6, co, s, p3, g6, now() - interval '1 hour', now() + interval '7 hours', true);
  perform private.shift_apply(sh2, 'arrival', 'app', now() - interval '50 minutes', g2);
  perform private.shift_apply(sh5, 'arrival', 'app', now() - interval '50 minutes', g5);

  select coalesce(array_agg(user_id), '{}') into peers from private.panic_peers(s, g1);
  r := r || 'T1 si activa el titular, el apoyo con turno iniciado SÍ recibe: ' || case when g2 = any(peers) then 'ok' else 'FALLA' end;
  r := r || E'\nT2 el que lo activó no se avisa a sí mismo: ' || case when not (g1 = any(peers)) then 'ok' else 'FALLA' end;
  r := r || E'\nT3 turno programado sin llegada NO recibe: ' || case when not (g3 = any(peers)) then 'ok' else 'FALLA' end;
  r := r || E'\nT4 guarda sin turno NO recibe: ' || case when not (g4 = any(peers)) then 'ok' else 'FALLA' end;
  r := r || E'\nT5 turno iniciado en OTRO sitio NO recibe: ' || case when not (g5 = any(peers)) then 'ok' else 'FALLA' end;
  r := r || E'\nT6 turno cancelado NO recibe: ' || case when not (g6 = any(peers)) then 'ok' else 'FALLA' end;
  r := r || E'\nT7 sin duplicados: ' || case when cardinality(peers) = 1 then 'ok' else 'FALLA ' || cardinality(peers) end;

  select coalesce(array_agg(user_id), '{}') into peers from private.panic_peers(s, g2);
  r := r || E'\nT8 si activa el apoyo, el titular con puesto recibe y el apoyo no: ' ||
       case when g1 = any(peers) and not (g2 = any(peers)) then 'ok' else 'FALLA' end;

  -- Un guarda con puesto Y turno aparece una sola vez
  insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at) values (sh6b, co, s, p1, g1, now() - interval '1 hour', now() + interval '7 hours');
  perform private.shift_apply(sh6b, 'arrival', 'app', now() - interval '30 minutes', g1);
  select coalesce(array_agg(user_id), '{}') into peers from private.panic_peers(s, g2);
  r := r || E'\nT9 guarda con puesto y turno cuenta una sola vez: ' || case when cardinality(peers) = 1 then 'ok' else 'FALLA ' || cardinality(peers) end;

  raise exception E'\nINFORME:\n%', r;
end $$;
