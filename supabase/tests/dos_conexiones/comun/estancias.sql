-- Lo que comparten las pruebas de las estancias (docs/disenos/estancias-en-el-puesto.md): un mundo con nombres, las acciones por las mismas
-- puertas que usan el teléfono y la web, y la comparación de lo guardado contra lo que hoy se deduce. Va después de reloj.sql.
set client_min_messages = warning;
create schema est;
grant usage on schema est to public;
create table est.quien (k text primary key, id uuid not null) with (autovacuum_enabled = false);
grant select on est.quien to public;
\ir deduccion_de_antes.sql
-- En plpgsql a propósito: así la base prepara la consulta una vez y no en cada llamada.
create function est.i(p text) returns uuid language plpgsql stable as $$ begin return (select id from est.quien where k = p); end $$;
-- La carga del día de publicar, sacada de su migración (que la borra al terminar). Por eso estas pruebas corren desde la raíz del repositorio.
\set carga `sed -n '/^create function private.post_stay_load/,/^\$\$;/p' supabase/migrations/20261226083300_estancias_lo_que_se_agrega.sql | sed 's/private.post_stay_load/est.carga/'`
:carga
-- La hora de la prueba, en minutos desde el mediodía.
create function est.hora(p_min numeric) returns timestamptz language sql immutable as $$
  select timestamptz '2027-06-05 12:00-06' + make_interval(secs => (p_min * 60)::double precision) $$;
create function est.va(p_min numeric) returns void language sql as $$ select set_config('reloj.t', est.hora(p_min)::text, true) $$;
create function est.min() returns numeric language sql stable as $$ select extract(epoch from reloj.now() - est.hora(0)) / 60 $$;

create function est.persona(p_nombre text, p_rol text) returns void language plpgsql as $$
declare v uuid := gen_random_uuid();
begin
  insert into auth.users (id, instance_id, aud, role, email, encrypted_password, email_confirmed_at, created_at, updated_at, raw_app_meta_data, raw_user_meta_data)
  values (v, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', v || '@prueba.invalid', '', now(), now(), now(), '{}', '{}');
  insert into public.profiles (id, company_id, role, full_name, username, email)
  values (v, est.i('empresa'), p_rol::public.app_role, p_nombre, 'e' || left(replace(v::text, '-', ''), 14), v || '@prueba.invalid');
  insert into est.quien values (p_nombre, v);
  -- La llave del teléfono: con ella un "Llegué" sin señal dice a qué hora fue y se le cree.
  insert into private.panic_tickets (guard_id, company_id, token_hash, issued_at)
  values (v, est.i('empresa'), encode(extensions.digest('llave ' || v, 'sha256'), 'hex'), est.hora(0));
end $$;
-- Una empresa nueva a las 12:00, sin GPS en sus sitios: Casa (Garita y Portón) y Norte (Bodega). Leo tiene turno en Garita de 12 a 14 y no
-- ha llegado. Lo anterior se vacía (la prueba se deshace entera): los relojes no lo recorren y volver a cargar es solo de este mundo.
create function est.mundo(p_turno boolean default true) returns void language plpgsql as $$
declare v_co uuid := gen_random_uuid(); s text; g text;
begin
  perform est.va(0);
  set local session_replication_role = replica;
  update public.sites set active = false where active;
  truncate public.post_handovers, public.post_holder_ends, public.shift_events, public.shifts, public.post_stays cascade;
  set local session_replication_role = origin;
  delete from est.quien;
  insert into est.quien select k, gen_random_uuid() from unnest(array['Casa', 'Norte', 'Garita', 'Portón', 'Bodega', 'turno']) k;
  insert into est.quien values ('empresa', v_co);
  insert into public.companies (id, name) values (v_co, 'Estancias');
  insert into public.company_shift_rules (company_id, strict_start) values (v_co, false) on conflict (company_id) do update set strict_start = false;
  perform est.persona(x.n, x.r) from (values ('Ana', 'guard'), ('Beto', 'guard'), ('Eva', 'guard'), ('Juan', 'guard'), ('Leo', 'guard'),
    ('Sahir', 'supervisor'), ('Josselyn', 'company_admin')) x (n, r);
  foreach s in array array['Casa', 'Norte'] loop
    insert into public.sites (id, company_id, name, lat, lng, radius_m) values (est.i(s), v_co, s, 14.6, -90.5, 100);
    insert into public.site_presence_timing (company_id, site_id, kind, orange_s, red_s, enabled) values (v_co, est.i(s), 'gps', 60, 600, false);
    insert into public.supervisor_sites (supervisor_id, site_id, company_id) values (est.i('Sahir'), est.i(s), v_co);
    foreach g in array array['Ana', 'Beto', 'Eva', 'Juan', 'Leo'] loop
      insert into public.guard_sites (guard_id, site_id, company_id) values (est.i(g), est.i(s), v_co); end loop;
  end loop;
  insert into public.site_posts (id, company_id, site_id, name)
  values (est.i('Garita'), v_co, est.i('Casa'), 'Garita'), (est.i('Portón'), v_co, est.i('Casa'), 'Portón'), (est.i('Bodega'), v_co, est.i('Norte'), 'Bodega');
  if p_turno then
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (est.i('turno'), v_co, est.i('Casa'), est.i('Garita'), est.i('Leo'), est.hora(0), est.hora(120));
  end if;
end $$;

-- Corre una orden con la sesión y los permisos de esa persona, como el teléfono o la web. Un rechazo se devuelve, no se esconde.
create function est.pide(p_quien text, p_sql text) returns text language plpgsql as $$
declare v text; v_estado text; v_dice text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', est.i(p_quien), 'role', 'authenticated')::text, true);
  begin
    set local role authenticated;
    execute p_sql into v;
    reset role;
  exception when others then
    get stacked diagnostics v_estado = returned_sqlstate, v_dice = message_text;
    v := 'ERROR ' || v_estado || ' ' || v_dice;
  end;
  perform set_config('request.jwt.claims', '{}', true);
  return v;
end $$;
-- Si una orden que tenía que entrar no entra, la prueba lo dice en vez de seguir con otro mundo.
create function est.ya(p_quien text, p_sql text) returns text language plpgsql as $$
declare v text := est.pide(p_quien, p_sql);
begin
  if v like 'ERROR%' then raise exception 'no se pudo armar el caso (%, %): %', p_quien, p_sql, v; end if;
  return v;
end $$;
create function est.acta(p_quien text, p_puesto text, p_tipo text, p_id uuid default gen_random_uuid()) returns text language sql as $$
  select est.ya(p_quien, format('select r_id from public.record_handover(%L, %L, %L, ''[]'')', p_id, est.i(p_puesto), p_tipo)) $$;
create function est.recibe(p_quien text, p_puesto text) returns text language sql as $$ select est.acta(p_quien, p_puesto, 'reception') $$;
-- Le cargan un turno, entra, y se lo cancelan: queda en el puesto sin horario. Para medir el puesto y a la persona sin que el turno cuente.
-- p_a_las es la hora del toque. Si ya puede entrar con el suyo, entra con ese. Si a esa hora el puesto es de otro, no entra, como en la realidad.
create function est.con_permiso(p_quien text, p_puesto text, p_accion text, p_a_las timestamptz default reloj.now()) returns text language plpgsql as $$
declare v_turno uuid := gen_random_uuid(); v text; v_sitio uuid := (select site_id from public.site_posts where id = est.i(p_puesto));
  v_suyo boolean := exists (select 1 from private.post_entry(est.i(p_quien), v_sitio, p_a_las) e where e.post_id = est.i(p_puesto) and e.ok);
begin
  if not v_suyo then
    set local session_replication_role = replica;
    insert into public.shifts (id, company_id, site_id, post_id, guard_id, starts_at, ends_at)
    values (v_turno, est.i('empresa'), v_sitio, est.i(p_puesto), est.i(p_quien), p_a_las, p_a_las + interval '1 hour');
    set local session_replication_role = origin;
  end if;
  execute p_accion into v;
  if not v_suyo then
    set local session_replication_role = replica;
    update public.shifts set cancelled = true where id = v_turno;
    set local session_replication_role = origin;
  end if;
  return v;
end $$;
create function est.entra(p_quien text, p_puesto text) returns text language sql as $$
  select est.con_permiso(p_quien, p_puesto, format('select est.recibe(%L, %L)', p_quien, p_puesto)) $$;
create function est.pasa(p_quien text, p_de text, p_a text) returns text language sql as $$
  select est.con_permiso(p_quien, p_a, format('select est.rota(%L, %L, %L)', p_quien, p_de, p_a)) $$;
create function est.entrega(p_quien text, p_puesto text) returns text language sql as $$ select est.acta(p_quien, p_puesto, 'delivery') $$;
create function est.rota(p_quien text, p_de text, p_a text) returns text language sql as $$
  select est.ya(p_quien, format('select public.rotate_post(gen_random_uuid(), %L, ''[]'', %L, ''[]'')', est.i(p_de), est.i(p_a))) $$;
-- Sahir manda a cubrir Garita: por el turno de Leo o, si no hay turno, por el puesto (nace un turno "Cobertura", que queda como 'turno').
create function est.manda(p_quien text, p_cambia boolean default false) returns void language plpgsql as $$
declare v text;
begin
  if not exists (select 1 from public.alerts a where a.post_id = est.i('Garita') and a.kind = 'puesto_sin_guarda') then
    insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail, kind)
    values (est.i('empresa'), est.i('Casa'), est.i('Garita'), est.i('Leo'), 'relief', gen_random_uuid(), 'red', 'Puesto sin guarda', 'prueba', 'puesto_sin_guarda');
  end if;
  if exists (select 1 from public.shifts where id = est.i('turno')) then
    perform est.ya('Sahir', format('select public.shift_cover(%L, %L, null, ''prueba'', %L, %L)', est.i('turno'), est.i(p_quien), reloj.now() + interval '15 minutes', p_cambia));
  else
    v := est.ya('Sahir', format('select public.site_cover_open(%L, %L, %L, ''prueba'', %L, %L, %L)', est.i('Casa'), est.i(p_quien), reloj.now() + interval '2 hours',
      reloj.now() + interval '15 minutes', est.i('Garita'), p_cambia));
    update est.quien set id = v::uuid where k = 'turno';
  end if;
end $$;
-- Entra el "Llegué". p_toque: a qué hora lo tocó, si fue sin señal. Devuelve la respuesta entera: puede decir que ya no cuenta.
create function est.llega(p_quien text, p_toque numeric default null, p_turno uuid default null) returns jsonb language sql as $$
  select est.ya(p_quien, format('select public.shift_cover_arrive(p_shift => %L, p_lat => null, p_lng => null, p_ticket => %L, p_entry => %L, p_clock => %L)',
    coalesce(p_turno, est.i('turno')), 'llave ' || est.i(p_quien), jsonb_build_object('id', gen_random_uuid(), 'at', est.hora(coalesce(p_toque, est.min()))),
    jsonb_build_object('age_s', round((est.min() - coalesce(p_toque, est.min())) * 60), 'sent', reloj.now())))::jsonb $$;
create function est.cierra(p_quien text, p_sitio text) returns text language sql as $$
  select est.ya('Josselyn', format('select public.duty_close_by_admin((public.duty_close_preview(%L, %L) ->> ''reception_id'')::uuid, ''prueba'')', est.i(p_sitio), est.i(p_quien))) $$;
create function est.desactiva(p_quien text) returns text language sql as $$
  select est.ya('Josselyn', format('update public.profiles set active = false where id = %L returning id', est.i(p_quien))) $$;

-- Lo guardado, contado: "Ana tiene Garita 12:00", "Ana tuvo Garita 12:00 a 12:10 delivered", "Juan cubre…", "Juan cubrió…".
create function est.hay() returns text language sql stable as $$
  select coalesce(string_agg(x, ' | ' order by date_trunc('minute', since), date_trunc('minute', ended_at) nulls last, x), 'nada') from (
    select s.since, s.ended_at, p.full_name || case when s.ended_at is null and s.cover_event is null then ' tiene ' when s.ended_at is null then ' cubre '
             when s.cover_event is null then ' tuvo ' else ' cubrió ' end || z.name || ' ' || to_char(s.since at time zone 'America/Guatemala', 'HH24:MI')
             || coalesce(' a ' || to_char(s.ended_at at time zone 'America/Guatemala', 'HH24:MI') || ' ' || s.reason, '') as x
      from public.post_stays s join public.profiles p on p.id = s.guard_id join public.site_posts z on z.id = s.post_id where s.company_id = est.i('empresa')) q $$;

-- Solo quién está ahora, sin horas.
create function est.abiertas() returns text language sql stable as $$
  select coalesce(string_agg(p.full_name || case when s.cover_event is null then ' tiene ' else ' cubre ' end || z.name, ' | ' order by p.full_name, z.name), 'nadie')
    from public.post_stays s join public.profiles p on p.id = s.guard_id join public.site_posts z on z.id = s.post_id
   where s.company_id = est.i('empresa') and s.ended_at is null $$;

-- Lo guardado contra lo que hoy se deduce (post_occupants y post_cover), hora incluida. Cada diferencia sale con su nombre, D1 a D6, y para
-- llevarlo exige la causa en los datos: la que no la tenga sale "SIN NOMBRE". "igual" = ninguna.
create function est.difs() returns text language plpgsql stable as $$ begin return (
  with hoy as (
    select sp.id as post, o.guard_id as guard, true as tiene, o.since from public.site_posts sp cross join lateral est.antes_tenia(sp.id) o
     where sp.company_id = est.i('empresa')
    union all
    select sp.id, c.user_id, false, null from public.site_posts sp cross join lateral est.antes_cubria(sp.id) c where sp.company_id = est.i('empresa')),
  guardado as (
    select s.post_id as post, s.guard_id as guard, s.reception_id is not null as tiene, case when s.reception_id is not null then s.known_since end as since,
           s.reception_id, s.cover_event
      from public.post_stays s where s.ended_at is null and s.company_id = est.i('empresa')),
  d as (
    select h.post is not null as en_hoy, coalesce(h.post, g.post) as post, coalesce(h.guard, g.guard) as guard, coalesce(h.tiene, g.tiene) as tiene,
           h.since as hoy_desde, g.reception_id, g.cover_event
      from hoy h full join guardado g on (g.post, g.guard, g.tiene) = (h.post, h.guard, h.tiene) and g.since is not distinct from h.since
     where h.post is null or g.post is null),
  -- Las llegadas de esa persona a ese puesto, con su envío.
  ll as (
    select d.post, d.guard, c.id as envio, c.happened_at as enviado, a.happened_at as toco, a.created_at as entro
      from d join public.shift_events c on c.event = 'covered' and c.covered_by = d.guard
      join public.shift_events a on a.event = 'cover_arrived' and a.ref_id = c.id)
  select coalesce(string_agg(n || ' ' || q.full_name || ' ' || z.name, ', ' order by n, q.full_name, z.name), 'igual') from (
    select d.post, d.guard, case
      when d.en_hoy and d.tiene and exists (select 1 from public.post_handovers x join public.site_posts sp on sp.id = d.post
             where x.actor_id = d.guard and x.kind = 'reception' and x.created_at > d.hoy_desde and x.site_id <> sp.site_id) then 'D1'
      when d.en_hoy and not d.tiene and exists (select 1 from ll where ll.guard = d.guard and ll.post = d.post
             and not exists (select 1 from public.post_stays s where s.cover_event = ll.envio)) then 'D2'
      when d.en_hoy and not d.tiene and exists (select 1 from est.antes_cubria(d.post) c join public.post_stays s on s.cover_event = c.event_id
             and s.ended_at is null and s.post_id <> d.post where c.user_id = d.guard) then 'D3'
      when not d.en_hoy and not d.tiene and (select private.shift_post(e.shift_id) from public.shift_events e where e.id = d.cover_event) is distinct from d.post then 'D3'
      when not d.en_hoy and not d.tiene and exists (select 1 from ll join public.post_handovers x on x.actor_id = d.guard and x.post_id = d.post and x.kind = 'delivery'
             and x.created_at >= ll.enviado and x.created_at < ll.toco where ll.envio = d.cover_event) then 'D4'
      when d.en_hoy and not d.tiene and exists (select 1 from ll join public.post_handovers x on x.actor_id = d.guard and x.post_id = d.post and x.kind = 'delivery'
             and x.created_at >= ll.toco and x.created_at < ll.enviado where ll.guard = d.guard and ll.post = d.post) then 'D6'
      when not d.en_hoy and d.tiene and (select h.created_at from public.post_handovers h where h.id = d.reception_id) <= reloj.now() - interval '15 days' then 'D5'
      -- Con dos teléfonos, algo que firmó antes entró después: antes mandaba lo último que entró.
      when exists (select 1 from public.post_handovers v where v.actor_id = d.guard and (
             exists (select 1 from public.post_handovers n where n.actor_id = d.guard and n.created_at < v.created_at and coalesce(n.happened_at, n.created_at) > coalesce(v.happened_at, v.created_at))
             or exists (select 1 from ll where ll.guard = d.guard and v.created_at >= ll.toco and coalesce(v.happened_at, v.created_at) < ll.toco))) then 'D7'
      else 'SIN NOMBRE' end as n
      from d) y join public.profiles q on q.id = y.guard join public.site_posts z on z.id = y.post); end $$;

-- Borra lo guardado y lo vuelve a cargar, como al publicar. "igual" si las estancias abiertas son las mismas, con las mismas horas.
create function est.recarga() returns text language plpgsql as $$
declare a text; b text;
begin
  select string_agg(s::text, ' | ' order by s::text) into a from (select post_id, guard_id, reception_id, cover_event, since from public.post_stays where ended_at is null and company_id = est.i('empresa')) s;
  delete from public.post_stays;
  perform est.carga(reloj.now());
  select string_agg(s::text, ' | ' order by s::text) into b from (select post_id, guard_id, reception_id, cover_event, since from public.post_stays where ended_at is null and company_id = est.i('empresa')) s;
  return case when a is not distinct from b then 'igual' else 'antes ' || coalesce(a, 'nada') || ' después ' || coalesce(b, 'nada') end;
end $$;
