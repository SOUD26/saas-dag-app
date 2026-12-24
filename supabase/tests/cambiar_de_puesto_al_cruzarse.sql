-- Prueba: dos guardas se cruzan con "Cambiar de puesto". El servidor rechazaba al segundo (55000, `record "d" is not assigned yet`),
-- pero solo en una conexión por la que no hubiera pasado antes un cambio con entrega: por eso P8 de varios_guardas_por_puesto.sql salía bien.
-- Aquí cada cambio se hace como en una conexión nueva (`discard plans`). Datos propios; se deshace sola (termina con el INFORME).
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;
create function pg_temp.como(u uuid) returns void language sql as $f$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true) $f$;
create function pg_temp.tiene(s uuid, p uuid) returns text language sql as $f$
  select string_agg(pr.full_name, ',' order by pr.full_name) from private.post_holders(s) h join public.profiles pr on pr.id = h.guard_id
   where h.post_id = p and not h.stale $f$;
-- El cambio tal como lo manda el teléfono; p_hace: lo tocó hace tantos minutos, sin señal. Devuelve el error si lo rechazan.
create function pg_temp.cambia(p_id uuid, u uuid, p_de uuid, p_a uuid, p_hace int default 0) returns jsonb language plpgsql as $f$
declare j jsonb;
begin
  execute 'discard plans';
  perform pg_temp.como(u);
  j := public.rotate_post(p_id, p_de, '[]'::jsonb, p_a, '[]'::jsonb, p_happened_at => now() - make_interval(mins => p_hace),
                          p_clock => jsonb_build_object('age_s', p_hace * 60));
  return j;
exception when others then return jsonb_build_object('error', sqlstate || ' ' || sqlerrm);
end $f$;

do $$
declare
  co uuid := gen_random_uuid(); s uuid; garita uuid; porton uuid; ana uuid; beto uuid; uid uuid; id2 uuid;
  r text := ''; j1 jsonb; j2 jsonb; j3 jsonb; n int; k record;
begin
  insert into public.companies (id, name) values (co, 'Empresa Cruce');
  for k in select * from (values
      (1, 'Ana primero, Beto después', false, 0, 0),
      (2, 'Beto primero, Ana después', true, 0, 0),
      (3, 'los dos sin señal, llegan en orden', false, 25, 22),
      (4, 'los dos sin señal, llegan al revés', true, 25, 22),
      (5, 'solo Beto sin señal, llega tarde', false, 0, 0)) v(n, que, al_reves, hace_ana, hace_beto) loop
    s := gen_random_uuid(); garita := gen_random_uuid(); porton := gen_random_uuid(); ana := gen_random_uuid(); beto := gen_random_uuid(); id2 := gen_random_uuid();
    foreach uid in array array[ana, beto] loop
      insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
      values (uid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', uid || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
    end loop;
    insert into public.profiles (id, company_id, role, full_name, username) values
      (ana, co, 'guard', 'Ana', 'cruzaa' || k.n), (beto, co, 'guard', 'Beto', 'cruzab' || k.n);
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (s, co, 'Sitio ' || k.n, 14.6, -90.5, 100);
    insert into public.guard_sites (guard_id, site_id, company_id) values (ana, s, co), (beto, s, co);
    insert into public.site_posts (id, company_id, site_id, name) values (garita, co, s, 'Garita'), (porton, co, s, 'Portón');
    perform pg_temp.como(ana); perform public.record_handover(gen_random_uuid(), garita, 'reception', '[]'::jsonb);
    perform pg_temp.como(beto); perform public.record_handover(gen_random_uuid(), porton, 'reception', '[]'::jsonb);
    update public.post_handovers set created_at = now() - interval '2 hours', happened_at = now() - interval '2 hours' where site_id = s; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null;

    if k.al_reves then
      j1 := pg_temp.cambia(gen_random_uuid(), beto, porton, garita, k.hace_beto);
      j2 := pg_temp.cambia(id2, ana, garita, porton, k.hace_ana);
    else
      j1 := pg_temp.cambia(gen_random_uuid(), ana, garita, porton, k.hace_ana);
      -- El aviso atrasado: entre uno y otro, Ana ya lleva 20 min en el puesto nuevo.
      if k.n = 5 then update public.post_handovers set created_at = created_at - interval '20 minutes', happened_at = happened_at - interval '20 minutes' where site_id = s; update public.post_stays st set received_at = h.created_at, since = case when st.since = st.received_at then h.created_at else least(st.since, h.created_at) end, ended_at = case when h.kind = 'delivery' then now() end, reason = case when h.kind = 'delivery' then 'delivered' end from public.post_handovers h where h.id = st.reception_id and st.ended_at is null; end if;
      j2 := pg_temp.cambia(id2, beto, porton, garita, case when k.n = 5 then 18 else k.hace_beto end);
    end if;
    r := pg_temp.t(r, k.n || 'a ' || k.que || ': el servidor acepta los dos' || coalesce(' [' || coalesce(j1 ->> 'error', j2 ->> 'error') || ']', ''),
                   j1 -> 'error' is null and j2 -> 'error' is null);
    r := pg_temp.t(r, k.n || 'b cada uno queda en el puesto nuevo, y en uno solo', pg_temp.tiene(s, garita) = 'Beto' and pg_temp.tiene(s, porton) = 'Ana');
    r := pg_temp.t(r, k.n || 'c el teléfono de cada uno lo confirma', private.guard_duty_now(ana) ->> 'post_id' = porton::text
                   and private.guard_duty_now(beto) ->> 'post_id' = garita::text);
    r := pg_temp.t(r, k.n || 'd al segundo se le dice que no hubo entrega', j1 ->> 'delivered' = 'true' and j1 -> 'delivery' ->> 'id' is not null
                   and j2 ->> 'delivered' = 'false' and j2 -> 'delivery' = 'null'::jsonb and j2 -> 'reception' ->> 'id' is not null);
    select count(*) into n from public.post_handovers where site_id = s;
    if k.al_reves then j3 := pg_temp.cambia(id2, ana, garita, porton, k.hace_ana); else j3 := pg_temp.cambia(id2, beto, porton, garita, k.hace_beto); end if;
    r := pg_temp.t(r, k.n || 'e si el teléfono lo manda otra vez, no se duplica', j3 -> 'error' is null
                   and (select count(*) from public.post_handovers where site_id = s) = n);
  end loop;
  raise exception E'\nINFORME:%', r;
end $$;
