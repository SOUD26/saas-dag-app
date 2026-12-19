-- Rondas por zona (Xelagardens). Diseño: /planes/rondas-por-zona.md del Project. Aprobado por Isaac 2026-12-15.
-- La "zona" es el PUESTO que ya existe (site_posts). Cada punto QR puede pertenecer a un puesto; cada puesto con
-- puntos tiene su propia ronda, con su horario (o el del sitio), y la cumple quien tiene ese puesto.
--
-- Reglas:
--   * APAGADO por defecto (patrol_settings.by_zone). Un sitio sin el interruptor funciona EXACTAMENTE como antes.
--   * La ronda sigue al PUESTO, no a la persona: quien recibe el puesto hereda la ronda abierta y su plazo.
--     Si la recibe con menos de 10 min de plazo, se alarga una vez hasta 10 min después de recibir.
--   * Quien cubre el puesto (guarda o supervisor, shift_cover con llegada) también hace la ronda con su usuario.
--   * Puesto sin nadie (15 min sin relevo): la ronda se cancela sin alerta de ronda (ya existe "Puesto sin guarda").
--   * Alerta: "Ronda incompleta · Fase 2", a quien tenía el puesto al vencer, con quién escaneó qué.
--   * Puntos sin puesto ("Todo el sitio") siguen la regla de siempre (el guarda que recibió primero).
--   * Un puesto no se puede desactivar con un guarda en turno; sus puntos QR pasan a "Todo el sitio".
-- Compatibilidad: solo se AGREGAN columnas y una tabla; nada se borra ni se renombra. Las funciones que usa el APK
-- (patrol_guard_state, patrol_scan) conservan su firma: un APK viejo recibe la ronda de SU puesto.
-- El índice "una ronda abierta por sitio" pasa a "una ronda abierta por sitio y puesto".

-- ---------- 1. Columnas y tabla nuevas ----------
alter table public.patrol_settings add column if not exists by_zone boolean not null default false;
alter table public.patrol_points add column if not exists post_id uuid references public.site_posts(id) on delete set null;
alter table public.patrol_rounds add column if not exists post_id uuid references public.site_posts(id) on delete set null;
alter table public.patrol_rounds add column if not exists zoned boolean not null default false;
alter table public.patrol_rounds add column if not exists extended_min smallint not null default 0;
create index if not exists patrol_points_post_idx on public.patrol_points (post_id) where active;

-- Horario propio de una zona (si una columna es null, usa la del sitio). Nunca se borra: se pone en null.
create table if not exists public.patrol_post_settings (
  post_id uuid primary key references public.site_posts(id) on delete cascade,
  site_id uuid not null references public.sites(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  every_minutes smallint check (every_minutes is null or every_minutes between 30 and 720),
  window_minutes smallint check (window_minutes is null or window_minutes between 10 and 120),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
alter table public.patrol_post_settings enable row level security;
drop policy if exists patrol_post_settings_select on public.patrol_post_settings;
create policy patrol_post_settings_select on public.patrol_post_settings for select to authenticated
  using (private.is_admin_of(company_id) or (private.user_role() = 'supervisor' and private.sees_site(site_id)));
revoke all on public.patrol_post_settings from anon;
revoke insert, update, delete, truncate, references, trigger on public.patrol_post_settings from authenticated;

drop index if exists public.patrol_rounds_one_open_uq;
create unique index if not exists patrol_rounds_one_open_zone_uq on public.patrol_rounds
  (site_id, coalesce(post_id, '00000000-0000-0000-0000-000000000000'::uuid)) where status = 'pending';

-- ---------- 2. Auxiliares ----------
-- ¿El sitio usa rondas por zona?
create or replace function private.patrol_zoned(p_site uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select by_zone from public.patrol_settings where site_id = p_site), false)
$$;

-- Quién tiene hoy el puesto: los que lo recibieron (post_holders) y quien lo cubre (shift_cover con llegada).
create or replace function private.patrol_people(p_site uuid, p_post uuid)
returns table(person_id uuid, since timestamptz, via text)
language sql stable security definer set search_path = '' as $$
  select h.guard_id, h.since, 'post'
    from private.post_holders(p_site) h
   where h.post_id = p_post and not h.stale
  union all
  select e.covered_by, e.cover_from, 'cover'
    from public.shift_events e
    join public.shifts sh on sh.id = e.shift_id and not coalesce(sh.cancelled, false)
   where e.event = 'covered' and e.covered_by is not null
     and sh.site_id = p_site and sh.post_id = p_post
     and sh.ends_at > now() and now() >= coalesce(e.cover_from, e.happened_at)
     and (not e.needs_arrival
          or exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id))
     and not exists (select 1 from public.shift_events e2
                      where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
$$;

-- Puesto (zona) de quien llama en el sitio, si tiene uno.
create or replace function private.patrol_my_post(p_site uuid)
returns uuid
language sql stable security definer set search_path = '' as $$
  select sp.id
    from public.site_posts sp
   where sp.site_id = p_site and sp.active
     and exists (select 1 from private.patrol_people(p_site, sp.id) x where x.person_id = (select auth.uid()))
   order by sp.sort_order, sp.created_at
   limit 1
$$;

-- Puede escanear en el sitio: el guarda del sitio (como siempre) o quien cubre un puesto ahí (p. ej. el supervisor).
create or replace function private.patrol_can_scan(p_site uuid)
returns boolean
language sql stable security definer set search_path = '' as $$
  select private.photo_guard_site(p_site)
      or exists (select 1 from public.site_posts sp
                  where sp.site_id = p_site and sp.active
                    and exists (select 1 from private.patrol_people(p_site, sp.id) x
                                 where x.person_id = (select auth.uid()) and x.via = 'cover'))
$$;

revoke execute on function private.patrol_zoned(uuid), private.patrol_people(uuid, uuid),
  private.patrol_my_post(uuid), private.patrol_can_scan(uuid) from public, anon, authenticated;

-- Puntos de una ronda: sin zona = todos los del sitio (como siempre); con zona = los de su puesto
-- (o los de "Todo el sitio" si la ronda es la general).
create or replace function private.patrol_round_point_ids(p_round uuid)
returns setof uuid
language sql stable security definer set search_path = '' as $$
  select p.id from public.patrol_rounds r
    join public.patrol_points p on p.site_id = r.site_id and p.active
   where r.id = p_round and (not r.zoned or p.post_id is not distinct from r.post_id)
$$;
revoke execute on function private.patrol_round_point_ids(uuid) from public, anon, authenticated;

-- ---------- 3. Crear rondas ----------
-- Una ronda: p_zoned = false es la de siempre (todos los puntos); con zona, p_post null = "Todo el sitio".
create or replace function private.patrol_schedule_one(p_site uuid, p_post uuid, p_zoned boolean)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  z public.patrol_post_settings%rowtype;
  v_guard uuid;
  v_since timestamptz;
  v_last timestamptz;
  v_base timestamptz;
  v_due timestamptz;
  v_every int;
  v_win int;
  v_total int;
  v_id uuid;
begin
  select * into s from public.patrol_settings where site_id = p_site and enabled;
  if not found then return null; end if;
  select count(*) into v_total from public.patrol_points
   where site_id = p_site and active and (not p_zoned or post_id is not distinct from p_post);
  if v_total = 0 then return null; end if;
  if exists (select 1 from public.patrol_rounds where site_id = p_site and status = 'pending'
              and post_id is not distinct from p_post) then return null; end if;
  v_every := s.every_minutes;
  v_win := s.window_minutes;
  if p_post is null then
    select d.guard_id, d.since into v_guard, v_since from private.photo_duty(p_site) d;
    if v_guard is null then return null; end if;
  else
    select * into z from public.patrol_post_settings where post_id = p_post;
    v_every := coalesce(z.every_minutes, v_every);
    v_win := least(coalesce(z.window_minutes, v_win), v_every);
    select min(x.since) into v_since from private.patrol_people(p_site, p_post) x;
    if v_since is null then return null; end if;
    select x.person_id into v_guard from private.patrol_people(p_site, p_post) x order by x.since desc limit 1;
  end if;
  select max(due_at) into v_last from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and post_id is not distinct from p_post and zoned = p_zoned;
  if p_post is null then
    v_base := greatest(v_since, coalesce(s.enabled_at, v_since), coalesce(v_last, '-infinity'::timestamptz));
  else
    -- La ronda sigue al puesto: un relevo no reinicia el reloj (se cuenta desde la última ronda del puesto).
    v_base := case when v_last is not null and v_last >= v_since - make_interval(mins => v_every) then v_last else v_since end;
    v_base := greatest(v_base, coalesce(s.enabled_at, v_base));
  end if;
  v_due := v_base + make_interval(mins => v_every);
  if v_due > now() then return null; end if;
  -- La tarea llegó tarde (o el guarda recién entró): la ronda arranca ya y conserva su plazo completo.
  if v_due + make_interval(mins => v_win) < now() then v_due := now(); end if;
  insert into public.patrol_rounds (company_id, site_id, post_id, zoned, guard_id, due_at, expires_at, points_total)
  values (s.company_id, p_site, p_post, p_zoned, v_guard, v_due, v_due + make_interval(mins => v_win), v_total)
  on conflict (site_id, coalesce(post_id, '00000000-0000-0000-0000-000000000000'::uuid)) where status = 'pending' do nothing
  returning id into v_id;
  return v_id;
end $$;

-- Crea las rondas que toquen en el sitio. Sin zonas: idéntico a antes (una ronda con todos los puntos).
create or replace function private.patrol_schedule(p_site uuid)
returns uuid
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid;
  v_one uuid;
  p record;
begin
  if not private.patrol_zoned(p_site) then
    return private.patrol_schedule_one(p_site, null, false);
  end if;
  v_id := private.patrol_schedule_one(p_site, null, true);
  for p in select sp.id from public.site_posts sp where sp.site_id = p_site and sp.active order by sp.sort_order loop
    v_one := private.patrol_schedule_one(p_site, p.id, true);
    v_id := coalesce(v_one, v_id);
  end loop;
  return v_id;
end $$;
revoke execute on function private.patrol_schedule_one(uuid, uuid, boolean), private.patrol_schedule(uuid)
  from public, anon, authenticated;

-- ---------- 4. Relevo: quien recibe el puesto hereda la ronda abierta ----------
create or replace function private.trg_patrol_inherit()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    if new.kind = 'reception' and new.actor_id is not null then
      update public.patrol_rounds r
         set guard_id = new.actor_id,
             expires_at = case when r.extended_min = 0 and r.expires_at < new.created_at + interval '10 minutes'
                               then new.created_at + interval '10 minutes' else r.expires_at end,
             extended_min = case when r.extended_min = 0 and r.expires_at < new.created_at + interval '10 minutes'
                                 then 10 else r.extended_min end
       where r.post_id = new.post_id and r.zoned and r.status = 'pending' and r.due_at <= new.created_at;
    end if;
  exception when others then
    null;  -- nunca deshace el relevo
  end;
  return null;
end $$;
revoke execute on function private.trg_patrol_inherit() from public, anon, authenticated;
drop trigger if exists trg_patrol_inherit on public.post_handovers;
create trigger trg_patrol_inherit after insert on public.post_handovers
  for each row execute function private.trg_patrol_inherit();

-- ---------- 5. Quitar un puesto: no con guarda en turno; sus puntos pasan a "Todo el sitio" ----------
create or replace function private.trg_site_post_deactivate()
returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if old.active and not new.active then
    if exists (select 1 from private.post_holders(old.site_id) h where h.post_id = old.id and not h.stale) then
      raise exception 'El puesto «%» tiene un guarda en turno: primero muévalo o relévelo', old.name
        using errcode = '22023';
    end if;
    update public.patrol_points set post_id = null where post_id = old.id;
    update public.patrol_rounds set status = 'cancelled', closed_at = now()
     where post_id = old.id and status = 'pending';
  end if;
  return new;
end $$;
revoke execute on function private.trg_site_post_deactivate() from public, anon, authenticated;
drop trigger if exists trg_site_post_deactivate on public.site_posts;
create trigger trg_site_post_deactivate before update of active on public.site_posts
  for each row execute function private.trg_site_post_deactivate();

-- ---------- 6. Tarea programada ----------
create or replace function private.patrol_tick()
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_title text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := to_char(r.due_at at time zone private.photo_tz(), 'HH24:MI') || ' a ' ||
              to_char(r.expires_at at time zone private.photo_tz(), 'HH24:MI');
    v_title := case when v_scanned = 0 then 'Ronda no hecha' else 'Ronda incompleta' end;
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        to_char(h.created_at at time zone private.photo_tz(), 'HH24:MI'), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (r.company_id, r.site_id, r.guard_id, 'round', r.id, 'orange',
            v_title || coalesce(' · ' || v_zone, ''),
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end)
    on conflict (source, source_id) do nothing;
    v_missed := v_missed + 1;
    -- Dos rondas seguidas sin hacer en la misma zona: roja.
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    if v_prev = 'missed' then
      insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
      values (r.company_id, r.site_id, r.guard_id, 'round', md5(r.id::text || '|red')::uuid, 'red',
              'Dos rondas seguidas sin hacer' || coalesce(' · ' || v_zone, ''),
              'Última ronda: ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos')
      on conflict (source, source_id) do nothing;
    end if;
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled);
end $$;
revoke execute on function private.patrol_tick() from public, anon, authenticated;

-- ---------- 7. Admin y supervisor: configurar ----------
-- Puntos: cada uno puede llevar "post_id" (zona). Si el punto no trae la llave, conserva su zona
-- (una pantalla vieja no borra las zonas).
create or replace function public.save_patrol_points(p_site uuid, p_points jsonb)
returns setof public.patrol_points
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  v_item jsonb;
  v_i int := 0;
  v_id uuid;
  v_name text;
  v_post uuid;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if jsonb_typeof(coalesce(p_points, 'null'::jsonb)) <> 'array' or jsonb_array_length(p_points) > 60 then
    raise exception 'lista de puntos inválida (máximo 60)' using errcode = '22023';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  for v_item in select * from jsonb_array_elements(p_points) loop
    v_i := v_i + 1;
    v_name := nullif(btrim(coalesce(v_item->>'name', '')), '');
    if v_name is null or length(v_name) < 2 then
      raise exception 'cada punto necesita un nombre' using errcode = '22023';
    end if;
    v_post := private.try_uuid(v_item->>'post_id');
    if v_post is not null and not exists (select 1 from public.site_posts where id = v_post and site_id = p_site and active) then
      raise exception 'el puesto del punto «%» no es de este sitio', v_name using errcode = '22023';
    end if;
    v_id := private.try_uuid(v_item->>'id');
    if v_id is not null and exists (select 1 from public.patrol_points where id = v_id and site_id = p_site) then
      update public.patrol_points
         set name = left(v_name, 80),
             instructions = left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
             active = coalesce((v_item->>'active')::boolean, true),
             post_id = case when v_item ? 'post_id' then v_post else post_id end,
             sort_order = v_i
       where id = v_id;
    else
      -- Punto nuevo: el código se asigna solo.
      insert into public.patrol_points (company_id, site_id, post_id, name, instructions, code, sort_order, active)
      values (v_company, p_site, v_post, left(v_name, 80),
              left(nullif(btrim(coalesce(v_item->>'instructions', '')), ''), 300),
              private.patrol_new_code(), v_i, coalesce((v_item->>'active')::boolean, true));
    end if;
  end loop;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'patrol_points_saved', p_site::text || ' · ' || v_i::text || ' puntos');
  return query select * from public.patrol_points where site_id = p_site order by sort_order, created_at;
end $$;

-- Ajustes del sitio. Llave nueva "by_zone" (si no viene, se conserva). Cambiar el modo cancela las rondas
-- abiertas sin alerta: las nuevas salen ya con el modo correcto.
create or replace function public.save_patrol_settings(p_site uuid, p_data jsonb)
returns public.patrol_settings
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_company uuid;
  old public.patrol_settings%rowtype;
  s public.patrol_settings%rowtype;
  v_en boolean;
  v_zone boolean;
  v_every int;
  v_win int;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select company_id into v_company from public.sites where id = p_site;
  select * into old from public.patrol_settings where site_id = p_site;
  v_en := coalesce((p_data->>'enabled')::boolean, old.enabled, false);
  v_zone := coalesce((p_data->>'by_zone')::boolean, old.by_zone, false);
  v_every := coalesce((p_data->>'every_minutes')::int, old.every_minutes, 120);
  v_win := coalesce((p_data->>'window_minutes')::int, old.window_minutes, 30);
  if v_every < 30 or v_every > 720 or v_win < 10 or v_win > 120 or v_win > v_every then
    raise exception 'horario de rondas inválido' using errcode = '22023';
  end if;
  if v_en and not exists (select 1 from public.patrol_points where site_id = p_site and active) then
    raise exception 'agregue al menos un punto antes de encender las rondas' using errcode = '22023';
  end if;
  insert into public.patrol_settings (site_id, company_id, enabled, enabled_at, by_zone, every_minutes, window_minutes, updated_by)
  values (p_site, v_company, v_en, case when v_en then now() end, v_zone, v_every, v_win, (select auth.uid()))
  on conflict (site_id) do update
    set enabled = excluded.enabled,
        enabled_at = case when excluded.enabled and not public.patrol_settings.enabled then now()
                          when not excluded.enabled then null else public.patrol_settings.enabled_at end,
        by_zone = excluded.by_zone,
        every_minutes = excluded.every_minutes, window_minutes = excluded.window_minutes,
        updated_at = now(), updated_by = excluded.updated_by
  returning * into s;
  if not v_en or v_zone is distinct from coalesce(old.by_zone, false) then
    update public.patrol_rounds set status = 'cancelled', closed_at = now() where site_id = p_site and status = 'pending';
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (v_company, (select auth.uid()), 'patrol_settings_saved',
          p_site::text || ' · ' || case when v_en then 'encendidas' else 'apagadas' end ||
          case when v_zone then ' · por zona' else '' end ||
          ' · cada ' || v_every || ' min · plazo ' || v_win || ' min');
  return s;
end $$;

-- Horario propio de una zona. null = usa el del sitio.
create or replace function public.save_patrol_post_settings(p_post uuid, p_data jsonb)
returns public.patrol_post_settings
language plpgsql volatile security definer set search_path = '' as $$
declare
  sp public.site_posts%rowtype;
  s public.patrol_settings%rowtype;
  z public.patrol_post_settings%rowtype;
  v_every int;
  v_win int;
begin
  perform private.module_require('rondas');
  select * into sp from public.site_posts where id = p_post and active;
  if not found or not private.photo_manages_site(sp.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = sp.site_id;
  v_every := case when (p_data->>'every_minutes') ~ '^[0-9]{1,4}$' then (p_data->>'every_minutes')::int end;
  v_win := case when (p_data->>'window_minutes') ~ '^[0-9]{1,4}$' then (p_data->>'window_minutes')::int end;
  if (v_every is not null and (v_every < 30 or v_every > 720))
     or (v_win is not null and (v_win < 10 or v_win > 120))
     or coalesce(v_win, s.window_minutes, 30) > coalesce(v_every, s.every_minutes, 120) then
    raise exception 'horario de la zona inválido' using errcode = '22023';
  end if;
  insert into public.patrol_post_settings (post_id, site_id, company_id, every_minutes, window_minutes, updated_by)
  values (p_post, sp.site_id, sp.company_id, v_every, v_win, (select auth.uid()))
  on conflict (post_id) do update
    set every_minutes = excluded.every_minutes, window_minutes = excluded.window_minutes,
        updated_at = now(), updated_by = excluded.updated_by
  returning * into z;
  insert into public.audit_log (company_id, actor, action, detail)
  values (sp.company_id, (select auth.uid()), 'patrol_zone_saved',
          sp.site_id::text || ' · ' || sp.name || ' · cada ' || coalesce(v_every::text, 'del sitio') ||
          ' · plazo ' || coalesce(v_win::text, 'del sitio'));
  return z;
end $$;

-- Resumen para la ficha del sitio. Llaves de antes intactas; agrega by_zone, general_points y zones[].
create or replace function public.patrol_status(p_site uuid)
returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_points int;
  v_scanned int := 0;
  v_zoned boolean;
begin
  perform private.module_require('rondas');
  if not private.photo_manages_site(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  v_zoned := coalesce(s.by_zone, false);
  select count(*) into v_points from public.patrol_points where site_id = p_site and active;
  select * into r from public.patrol_rounds
   where site_id = p_site and status <> 'cancelled' and (not v_zoned or post_id is null)
   order by due_at desc limit 1;
  if found then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
  end if;
  return jsonb_build_object(
    'enabled', coalesce(s.enabled, false), 'points', v_points, 'by_zone', v_zoned,
    'every_minutes', coalesce(s.every_minutes, 120), 'window_minutes', coalesce(s.window_minutes, 30),
    'last_status', r.status, 'last_due_at', r.due_at, 'last_expires_at', r.expires_at,
    'last_scanned', v_scanned, 'last_total', r.points_total,
    'general_points', (select count(*) from public.patrol_points where site_id = p_site and active and post_id is null),
    'zones', coalesce((
      select jsonb_agg(jsonb_build_object(
               'post_id', sp.id, 'name', sp.name,
               'points', (select count(*) from public.patrol_points p where p.post_id = sp.id and p.active),
               'every_minutes', z.every_minutes, 'window_minutes', z.window_minutes,
               'last_status', lr.status, 'last_due_at', lr.due_at, 'last_expires_at', lr.expires_at,
               'last_total', lr.points_total,
               'last_scanned', (select count(distinct x.point_id) from public.patrol_scans x where x.round_id = lr.id),
               'guard_name', (select full_name from public.profiles where id = lr.guard_id))
             order by sp.sort_order, sp.created_at)
        from public.site_posts sp
        left join public.patrol_post_settings z on z.post_id = sp.id
        left join lateral (select * from public.patrol_rounds x
                            where x.post_id = sp.id and x.zoned and x.status <> 'cancelled'
                            order by x.due_at desc limit 1) lr on true
       where sp.site_id = p_site and sp.active), '[]'::jsonb));
end $$;

-- ---------- 8. Guarda (y quien cubre) ----------
-- Misma firma y mismas llaves de siempre (APK viejos). Con zonas devuelve la ronda del puesto de quien llama
-- (o la de "Todo el sitio" si no tiene una de su zona), y además "post_name" y "others" (md5 de los puntos de
-- otras zonas, para decirle "ese punto es de Fase 3").
create or replace function public.patrol_guard_state(p_site uuid)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_post uuid;
begin
  perform private.module_require('rondas');
  if not private.patrol_can_scan(p_site) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.patrol_settings where site_id = p_site;
  if not found or not s.enabled then
    return jsonb_build_object('enabled', false, 'server_time', now(), 'round', null);
  end if;
  perform private.patrol_schedule(p_site);   -- respaldo si la tarea programada no corrió
  if s.by_zone then
    v_post := private.patrol_my_post(p_site);
    if v_post is not null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id = v_post and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
    if r.id is null then
      select * into r from public.patrol_rounds
       where site_id = p_site and post_id is null and zoned and status = 'pending' and due_at <= now()
       order by due_at desc limit 1;
    end if;
  else
    select * into r from public.patrol_rounds
     where site_id = p_site and status = 'pending' and due_at <= now() order by due_at desc limit 1;
  end if;
  if r.id is null then
    return jsonb_build_object('enabled', true, 'server_time', now(), 'round', null);
  end if;
  return jsonb_build_object('enabled', true, 'server_time', now(), 'round', jsonb_build_object(
    'id', r.id, 'due_at', r.due_at, 'expires_at', r.expires_at,
    'post_name', (select name from public.site_posts where id = r.post_id),
    'points', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'instructions', p.instructions, 'h', md5(p.code),
        'done', exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id))
        order by p.sort_order, p.created_at)
      from public.patrol_points p where p.id in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb),
    'others', case when r.zoned then coalesce((
      select jsonb_agg(jsonb_build_object('h', md5(p.code), 'post', coalesce(sp.name, 'Todo el sitio')))
        from public.patrol_points p left join public.site_posts sp on sp.id = p.post_id
       where p.site_id = p_site and p.active and p.id not in (select private.patrol_round_point_ids(r.id))), '[]'::jsonb)
      else '[]'::jsonb end));
end $$;

-- Escaneo de un QR. Misma firma (APK viejos). Idempotente por p_id. Con zonas, el escaneo cuenta para la ronda
-- de la zona del punto solo si quien escanea tiene (o tenía al escanear) ese puesto, o lo cubre.
-- Fuera de su zona: se guarda, no cuenta, y responde other_zone con el nombre de la zona.
create or replace function public.patrol_scan(p_id uuid, p_code text, p_lat double precision default null,
                                              p_lng double precision default null,
                                              p_happened_at timestamptz default null, p_device_id uuid default null,
                                              p_accuracy_m real default null, p_is_mocked boolean default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  v_code text := upper(btrim(coalesce(p_code, '')));
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  r public.patrol_rounds%rowtype;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_outside boolean := false;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
  v_other text;
  v_last_kind text;
  v_last_post uuid;
begin
  perform private.module_require('rondas');
  if p_id is null then
    raise exception 'falta el id del escaneo' using errcode = '22023';
  end if;
  if exists (select 1 from public.patrol_scans where id = p_id) then
    return jsonb_build_object('status', 'duplicate');
  end if;
  select * into pp from public.patrol_points where code = v_code;
  if not found then
    raise exception 'código no reconocido' using errcode = '22023';
  end if;
  if not private.patrol_can_scan(pp.site_id) then
    raise exception 'este código no es de su sitio' using errcode = '42501';
  end if;
  if not pp.active then
    raise exception 'este punto está desactivado' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = pp.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = pp.site_id;
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_outside := v_dist is not null and v_dist > v_site.radius_m;
  v_hm := to_char(v_at at time zone private.photo_tz(), 'DD/MM HH24:MI');

  -- Hora vieja (más de 2 h) o ubicación falsa: el escaneo se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
       and (not zoned or post_id is not distinct from pp.post_id)
     order by due_at desc limit 1 for update;
    -- Zona ajena: no cuenta. Vale si tiene el puesto ahora, lo cubre, o lo tenía cuando escaneó (cola sin señal).
    if r.id is not null and r.zoned and r.post_id is not null
       and not exists (select 1 from private.patrol_people(pp.site_id, r.post_id) x where x.person_id = v_uid) then
      select h.kind, h.post_id into v_last_kind, v_last_post from public.post_handovers h
       where h.site_id = pp.site_id and h.actor_id = v_uid and h.kind in ('reception', 'delivery')
         and h.created_at <= v_at + interval '5 minutes'
       order by h.created_at desc, h.id desc limit 1;
      if v_last_kind is distinct from 'reception' or v_last_post is distinct from r.post_id then
        select name into v_other from public.site_posts where id = r.post_id;
        r := null;
      end if;
    end if;
  end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, outside, offline, device_id, accuracy_m, is_mocked, time_review)
  values (p_id, pp.company_id, pp.site_id, r.id, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'red', 'Ronda escaneada con ubicación falsa',
            pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · el escaneo no cuenta para la ronda')
    on conflict (source, source_id) do nothing;
  elsif v_stale then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Escaneo de ronda con hora por revisar',
            pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise')
    on conflict (source, source_id) do nothing;
  elsif v_outside then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'orange', 'Ronda escaneada fuera del sitio',
            pp.name || ' · a ' || round(v_dist)::int || ' m del sitio (límite ' || v_site.radius_m || ' m) · ' || v_hm)
    on conflict (source, source_id) do nothing;
  elsif v_dist is null then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda sin ubicación',
            pp.name || ' · el teléfono no dio ubicación · ' || v_hm)
    on conflict (source, source_id) do nothing;
  elsif v_weak then
    insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail)
    values (pp.company_id, pp.site_id, v_uid, 'round', p_id, 'yellow', 'Escaneo de ronda con ubicación imprecisa',
            pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm)
    on conflict (source, source_id) do nothing;
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from private.patrol_round_point_ids(r.id))
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || to_char(now() at time zone private.photo_tz(), 'DD/MM HH24:MI') || ': por revisar' end
         where source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid) and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $$;

revoke execute on function public.save_patrol_post_settings(uuid, jsonb) from public, anon;
grant execute on function public.save_patrol_post_settings(uuid, jsonb) to authenticated;
