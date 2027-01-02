-- "Llegó y no puede recibir" (docs/disenos/llego-y-no-puede-recibir.md). La puerta, private.post_entry, dice que no; aquí se avisa a quien
-- puede resolverlo, se guarda desde cuándo espera y se le deja entrar antes de su hora. Se publica con "entra quien tiene turno".
-- barrera: quita líneas de private.location_marks_tick: cerrar sola una alerta que ya venció pasa a private.alert_expire, que también usa este aviso.
-- barrera: quita líneas de private.start_ends: ya no contesta solo por la alerta de inicio tardío; también dice cuándo termina este aviso.
set local check_function_bodies = off;

-- ===== El margen del relevo lo pone cada sitio =====
create function public.set_site_relief_early(p_site uuid, p_minutes int) returns void language plpgsql security definer set search_path to '' as $f$
declare v_co uuid; v_old int;
begin
  select s.company_id, s.relief_early_min into v_co, v_old from public.sites s where s.id = p_site;
  if v_co is null or not coalesce(private.is_admin_of(v_co), false) then raise exception 'Este margen solo lo cambia la administración.' using errcode = '42501'; end if;
  if p_minutes is null or p_minutes not between 10 and 120 then raise exception 'El relevo puede recibir desde 10 hasta 120 minutos antes de su hora.' using errcode = '22023'; end if;
  update public.sites set relief_early_min = p_minutes where id = p_site and relief_early_min <> p_minutes;
  if found then insert into public.audit_log (company_id, actor, action, detail)
    values (v_co, (select auth.uid()), 'site_relief_early_set', p_site::text || ': ' || v_old || ' a ' || p_minutes || ' minutos'); end if;
end $f$;
revoke all on function public.set_site_relief_early(uuid, int) from public, anon;
grant execute on function public.set_site_relief_early(uuid, int) to authenticated;

-- ===== La puerta: usa ese margen, y deja entrar antes a quien tiene el sí =====
CREATE OR REPLACE FUNCTION private.post_entry(p_guard uuid, p_site uuid, p_at timestamp with time zone DEFAULT now())
 RETURNS TABLE(post_id uuid, shift_id uuid, cover_event uuid, from_at timestamp with time zone, until_at timestamp with time zone, ok boolean, code text, say text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  k record; h record; v_co uuid; v_margin interval; v_busy timestamptz; v_t0 timestamptz; v_n int := 0; v_site text; v_post text; v_who text;
  c_call constant text := ' Por favor llame a su supervisor.';
begin
  select s.company_id, s.name, make_interval(mins => s.relief_early_min) into v_co, v_site, v_margin from public.sites s where s.id = p_site;
  -- El que ya tiene sigue siendo suyo. Si a esa hora tiene un turno ahí (el segundo de un turno doble), lo que toque es de ese turno.
  for k in select s.post_id as p, t.shift_id as t from public.post_stays s
             left join lateral (select g.shift_id from private.guard_slots(p_guard, p_at) g
                                 where g.post_id = s.post_id and not g.over and g.ends_at > p_at and private.arrival_from(g.starts_at) <= p_at
                                 order by (g.cover_event is null) desc, g.starts_at limit 1) t on true
            where s.guard_id = p_guard and s.site_id = p_site and s.ended_at is null and s.reception_id is not null loop
    return query select k.p, k.t, null::uuid, p_at, 'infinity'::timestamptz, true, 'yours', null::text; v_n := v_n + 1;
  end loop;
  for k in
    select distinct on (g.post_id) g.*, sp.name from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id and sp.active
     where g.site_id = p_site and g.ends_at > p_at
       and not exists (select 1 from public.post_stays s where s.guard_id = p_guard and s.post_id = g.post_id and s.ended_at is null and s.reception_id is not null)
     order by g.post_id, g.over, (g.cover_event is null), g.starts_at
  loop
    v_n := v_n + 1; v_post := k.name; post_id := k.post_id; shift_id := k.shift_id; cover_event := k.cover_event;
    until_at := k.ends_at; v_t0 := greatest(k.starts_at, p_at);
    select * into h from private.post_held_at(k.post_id, p_at) x where x.guard_id <> p_guard;
    select p.full_name into v_who from public.profiles p where p.id = h.guard_id;
    if h.guard_id is null then                                   -- vacío: 2 horas antes, o antes si el supervisor dijo que sí
      from_at := case when k.cover_event is not null then k.starts_at else
        least(private.arrival_from(k.starts_at), (select min(e.happened_at) from public.shift_events e
                                                   where e.shift_id = k.shift_id and e.event = 'early_ok' and e.guard_id = p_guard)) end;
      code := 'early'; say := 'Su turno en ' || v_post || ' empieza a ' || private.when_text(v_co, k.starts_at, p_at) || '. Puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '. Si lo necesitan antes, llame a su supervisor.';
    elsif k.over then                                            -- "Ya no vaya", y otro ya lo tiene
      from_at := null; code := 'not_needed'; say := 'Ya no vaya: ' || v_who || ' ya tiene ' || v_post || '. Llame a su supervisor para nuevas instrucciones.';
    else
      -- Ocupado: sale quien no tiene horario cuando empieza el de quien llega, o quien cubría y no firmó el acta.
      select max(g.ends_at) into v_busy from private.guard_slots(h.guard_id, p_at) g
       where h.signed and g.post_id = k.post_id and g.starts_at <= v_t0 and g.ends_at > v_t0;
      from_at := coalesce(v_busy, case when k.cover_event is null then k.starts_at - v_margin else k.starts_at end);
      if v_busy >= k.ends_at then from_at := null; end if;
      code := case when v_busy is null then 'early_relief' else 'busy' end;
      say := v_who || ' tiene ' || v_post || case when from_at is null then ' hasta ' || private.when_text(v_co, v_busy, p_at) || '.' || c_call
               else '. Usted puede recibir desde ' || private.when_text(v_co, from_at, p_at) || '.' || case when v_busy is not null then ' Si hace falta antes, llame a su supervisor.' else '' end end;
    end if;
    ok := coalesce(p_at >= from_at and p_at < until_at, false);
    if ok then code := 'ok'; say := null; end if;
    return next;
  end loop;
  if v_n > 0 then return; end if;
  -- Nada que recibir aquí: se dice el turno que terminó hoy, o que no tiene.
  post_id := null; shift_id := null; cover_event := null; from_at := null; until_at := null; ok := false; code := 'none';
  select sp.name, g.ends_at into k from private.guard_slots(p_guard, p_at) g join public.site_posts sp on sp.id = g.post_id
   where g.site_id = p_site and g.ends_at <= p_at order by g.ends_at desc limit 1;
  say := case when k.name is not null then 'Su turno en ' || k.name || ' terminó a ' || private.when_text(v_co, k.ends_at, p_at) || '.' else 'No tiene turnos asignados en ' || v_site || '.' end || c_call;
  return next;
end $function$;

-- ===== Una alerta amarilla que venció sin que nadie la atendiera se cierra sola, siempre igual =====
create function private.alert_expire(p_alert uuid, p_note text) returns void language plpgsql security definer set search_path to '' as $f$
declare r record;
begin
  update public.alerts
     set case_state = 'closed', case_outcome = 'justified', case_note = p_note, closed_at = now(), closed_name = 'Sistema', closed_role = 'system', review_pending = false,
         resolved_at = now(), resolved_name = 'Sistema', resolved_note = p_note, reviewed_at = now(), review_note = p_note, review_outcome = 'justified'
   where id = p_alert and case_state = 'open' and resolved_at is null returning company_id, site_id into r;
  if not found then return; end if;
  -- El rastro 'auto_closed' en el expediente lo pone solo el disparador alert_case_auto_event (closed_role = 'system').
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (r.company_id, p_alert, r.site_id, 'Sistema', 'system', 'resolved', 'Caso cerrado · ' || p_note);
end $f$;
revoke all on function private.alert_expire(uuid, text) from public, anon, authenticated;
CREATE OR REPLACE FUNCTION private.location_marks_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  n integer := 0;
begin
  for r in
    select a.id
      from public.alerts a
     where a.source = 'other' and a.kind = 'ubicacion_imprecisa' and a.severity = 'yellow'
       and a.case_state = 'open' and a.resolved_at is null and a.reviewed_at is null
       and a.created_at < now() - interval '24 hours'
     order by a.created_at
     limit 200
  loop
    perform private.alert_expire(r.id, 'Cerrada sola: pasaron 24 horas');
    n := n + 1;
  end loop;
  return n;
end $function$;

-- ===== Llegó y no puede recibir =====
insert into public.alert_rules (kind, label, seen_by, alarm, enabled, level, can_disable, sort)
values ('llego_sin_turno', 'Guarda que llegó y no puede recibir', '{supervisor,monitoreo,admin}', false, true, 'yellow', false, 100);
insert into private.alert_kinds (kind, rule, post_empty, needs_guard, phone_grant, on_way, saved_only, title, born_case, problem_of)
values ('llego_sin_turno', 'llego_sin_turno', false, false, false, false, false, 'Llegó y no puede recibir', false, 'alerta');

-- Desde cuándo espera. Vacío si no está esperando.
create function private.waiting_since(p_guard uuid, p_site uuid) returns timestamptz language sql stable security definer set search_path to '' as $f$
  select min(a.created_at) from public.alerts a
   where a.guard_id = p_guard and a.site_id = p_site and a.kind = 'llego_sin_turno' and a.resolved_at is null and a.case_state <> 'closed'
$f$;
revoke all on function private.waiting_since(uuid, uuid) from public, anon, authenticated;

-- Cuánto dura un aviso que nadie atiende. Lo que entra más tarde que eso ya no se avisa.
create function private.no_entry_lasts() returns interval language sql immutable set search_path to '' as $f$ select interval '12 hours' $f$;
revoke all on function private.no_entry_lasts() from public, anon, authenticated;

create function public.guard_no_entry(p_client_id uuid, p_site_id uuid, p_lat double precision default null, p_lng double precision default null,
  p_accuracy_m real default null, p_happened_at timestamptz default null, p_clock jsonb default null, p_entry jsonb default null) returns jsonb language plpgsql security definer set search_path to '' as $f$
declare
  v_uid uuid := (select auth.uid()); me public.profiles%rowtype; st public.sites%rowtype; e record; v_at timestamptz; v_dist double precision; v_id uuid; v_to uuid[]; v_step int; v_near boolean;
begin
  select * into me from public.profiles where id = v_uid and active and private.user_role() = 'guard';
  select * into st from public.sites where id = p_site_id and active and company_id = me.company_id;
  if p_client_id is null or me.id is null or st.id is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  select t.at into v_at from private.note_take('no_entry', p_client_id, st.id, p_happened_at, p_clock) t;
  perform private.post_person_lock(v_uid);
  -- Se pregunta por el sitio, no por el puesto que tocó: si tiene uno que recibir, ya leyó cuál es y no hay nada que avisar.
  select * into e from private.post_entry(v_uid, st.id, now()) x order by x.ok desc, x.from_at nulls last limit 1;
  if e.ok then return jsonb_build_object('ok', true, 'post_id', e.post_id); end if;
  v_dist := private.photo_distance(p_lat, p_lng, st.lat, st.lng);
  v_near := coalesce(v_dist - coalesce(p_accuracy_m, 0) <= st.radius_m, false) or private.site_uses_entry_qr(st.id) and private.entry_mode(st.id, p_entry, v_at) = 'qr';
  if not v_near then
    return jsonb_build_object('ok', false, 'code', e.code, 'say', e.say, 'told', null);
  end if;
  if e.code = 'early_relief' then return jsonb_build_object('ok', false, 'code', e.code, 'say', e.say, 'told', null); end if;
  if e.code = 'not_needed' or v_at <= now() - private.no_entry_lasts() then
    insert into public.site_log (id, company_id, site_id, post_id, author_name, category, body, happened_at)
    values (p_client_id, st.company_id, st.id, e.post_id, 'Sistema', 'relevo', me.full_name || ' llegó a ' || st.name || ' a ' || private.when_text(st.company_id, v_at, v_at) || '. ' || e.say, v_at) on conflict (id) do nothing;
    return jsonb_build_object('ok', false, 'code', e.code, 'say', e.say, 'told', null);
  end if;
  -- Aviso corto, sin sirena, al supervisor del sitio (regla base 4). Sin supervisor, a quien dice la regla base 14.
  select n, p into v_step, v_to from generate_series(1, 3) n cross join lateral (select private.step_people(st.company_id, st.id, n) p) q
   where cardinality(p) > 0 order by n limit 1;
  if private.waiting_since(v_uid, st.id) is null then
    select x.id into v_id from private.alert_open(p_kind => 'llego_sin_turno', p_company_id => st.company_id, p_site_id => st.id, p_post_id => null, p_guard_id => v_uid, p_shift_id => case when e.code = 'early' then e.shift_id end,
      p_source => 'other', p_source_id => p_client_id, p_severity => 'yellow', p_title => me.full_name || ' llegó y no puede recibir', p_created_at => v_at,
      p_detail => me.full_name || ' llegó a ' || st.name || ' a ' || private.when_text(st.company_id, v_at, v_at) || '. La app le dijo: «' || e.say || '» ' ||
        case when e.code = 'early' then 'Si lo necesita ya, toque «Dejarlo entrar ya». Si no, llámelo para decirle a qué hora volver.'
             else 'Si hay un puesto que pide guarda, asígneselo. Si no, llámelo para decirle qué hacer y cierre este aviso.' end) x;
    if v_id is not null then
      perform private.push_enqueue(u.id, st.company_id, 'aviso', me.full_name || ' llegó a ' || st.name || ' y no puede recibir', 'Toque para ver por qué y qué puede hacer.', 'no_entry:' || v_id || ':' || u.id,
        jsonb_build_object('site_id', st.id, 'alert_id', v_id), interval '2 hours') from unnest(v_to) u(id);
    end if;
  end if;
  return jsonb_build_object('ok', false, 'code', e.code, 'say', e.say, 'told', 'Ya le avisamos ' || case v_step when 1 then 'a su supervisor' when 2 then 'a monitoreo' when 3 then 'a la administración' end || ' que usted está aquí.');
end $f$;
revoke all on function public.guard_no_entry(uuid, uuid, double precision, double precision, real, timestamptz, jsonb, jsonb) from public, anon;
grant execute on function public.guard_no_entry(uuid, uuid, double precision, double precision, real, timestamptz, jsonb, jsonb) to authenticated;

-- Dejarlo entrar antes de su hora: el sí del supervisor de la regla base 5.
create function public.shift_early_ok(p_shift uuid) returns text language plpgsql security definer set search_path to '' as $f$
declare sh public.shifts%rowtype; e record; v_name text; v_post text; v_holder text; v_new boolean; v_uid uuid := (select auth.uid());
begin
  select * into sh from public.shifts where id = p_shift and not cancelled and not is_cover and ends_at > now();
  if sh.id is null then raise exception 'Ese turno ya no existe o ya terminó.' using errcode = '22023'; end if;
  if not private.can_assign_post(sh.site_id) then raise exception 'Usted no puede asignar puestos en este sitio. Llame a la administración.' using errcode = '42501'; end if;
  select p.full_name into v_name from public.profiles p where p.id = sh.guard_id;
  select sp.name into v_post from public.site_posts sp where sp.id = sh.post_id;
  -- De uno en uno: dos que autorizan a la vez dejan un solo sí y un solo aviso.
  perform private.post_person_lock(sh.guard_id);
  v_new := not exists (select 1 from public.shift_events x where x.shift_id = sh.id and x.event = 'early_ok' and x.guard_id = sh.guard_id);
  if v_new then perform private.shift_apply(sh.id, 'early_ok', 'manual', clock_timestamp(), v_uid); end if;
  -- El sí sirve para un puesto vacío. Si mientras tanto lo recibió otro, la puerta sigue diciendo que no: se deshace, no se le avisa y se dice por qué.
  select x.ok, x.from_at into e from private.post_entry(sh.guard_id, sh.site_id, clock_timestamp()) x where x.post_id = sh.post_id;
  if e.ok is distinct from true then
    select p.full_name into v_holder from private.post_guards(sh.post_id) g join public.profiles p on p.id = g.guard_id where g.counts and g.guard_id <> sh.guard_id limit 1;
    v_holder := coalesce(v_holder, 'otro guarda');
    raise exception '%', v_name || ' todavía no puede recibir ' || v_post || ': lo tiene ' || v_holder || '.' || coalesce(' Puede recibir desde ' || private.when_text(sh.company_id, e.from_at, now()) || '.', '')
      || ' Si hace falta antes, ' || v_holder || ' tiene que entregar primero; después toque otra vez «Dejarlo entrar ya». No le avisamos nada a ' || v_name || '.' using errcode = '22023';
  end if;
  if v_new then perform private.push_enqueue(sh.guard_id, sh.company_id, 'aviso', 'Ya puede recibir su puesto', (select p.full_name from public.profiles p where p.id = v_uid) || ' lo autorizó a entrar antes de su hora. Abra la app y toque «Recibir ' ||
    v_post || '».', 'early_ok:' || sh.id || ':' || sh.guard_id, jsonb_build_object('site_id', sh.site_id), interval '2 hours'); end if;
  return v_name || ' ya puede recibir ' || v_post || '. Le avisamos a su teléfono.';
end $f$;
revoke all on function public.shift_early_ok(uuid) from public, anon;
grant execute on function public.shift_early_ok(uuid) to authenticated;

-- Nadie lo atendió y no recibió ningún puesto: a las 12 horas el aviso termina solo, con su nota.
create function private.no_entry_tick() returns int language plpgsql security definer set search_path to '' as $f$
declare r record; n int := 0;
begin
  for r in select a.id from public.alerts a where a.kind = 'llego_sin_turno' and a.case_state = 'open' and a.resolved_at is null and a.created_at <= now() - private.no_entry_lasts() loop
    perform private.alert_expire(r.id, 'Pasaron 12 horas y no recibió ningún puesto. Nadie marcó qué se hizo.');
    n := n + 1;
  end loop;
  return n;
end $f$;
revoke all on function private.no_entry_tick() from public, anon, authenticated;
insert into private.clock_steps (step, clock) values ('no_entry_tick', 'reloj-minuto');

-- ===== El aviso termina cuando inicia o recibe =====
CREATE OR REPLACE FUNCTION private.start_ends(a alerts, p_guard uuid, p_site uuid, p_at timestamp with time zone)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select a.post_id is null or not private.case_post_empty(a) or exists (select 1 from private.post_guards(a.post_id) g where g.counts)
   where a.guard_id = p_guard and a.site_id = p_site
     and (a.kind = 'llego_sin_turno' and a.created_at <= p_at or a.source = 'late_start'
     -- Un inicio sin señal entra tarde: vale si la alerta es la que private.start_tick abrió por ese turno.
     and (a.created_at > p_at - interval '24 hours' and a.created_at <= p_at
          or a.source_id in (select private.late_key(private.shift_for(p_guard, p_site, p_at), k) from unnest(array['late', '30']) k)))
$function$;

-- ===== Si ya estaba esperando, cuenta desde que llegó (P9) =====
CREATE OR REPLACE FUNCTION public.site_cover_open(p_site uuid, p_covered_by uuid, p_until timestamp with time zone, p_note text, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_post uuid DEFAULT NULL::uuid, p_replace boolean DEFAULT false)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_site public.sites%rowtype;
  v_until timestamptz := coalesce(p_until, now() + interval '8 hours');
  v_id uuid;
  v_post uuid := p_post;
begin
  select * into v_site from public.sites where id = p_site and active;
  if v_site.id is null or private.cover_sender(p_site) is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if v_until <= now() + interval '15 minutes' or v_until > now() + interval '24 hours' then
    raise exception 'La hora hasta la que cubre debe ser entre 15 minutos y 24 horas desde ahora.' using errcode = '22023';
  end if;
  -- Una web o un APK anterior no dice el puesto: vale el único del sitio, o el único que está pidiendo guarda.
  if v_post is null then
    select (array_agg(sp.id))[1] into v_post from public.site_posts sp where sp.site_id = p_site and sp.active having count(*) = 1;
  end if;
  if v_post is null then
    select (array_agg(distinct a.post_id))[1] into v_post from public.alerts a
     where a.site_id = p_site and a.source in ('relief', 'late_start') and private.relief_case_open(a)
       and a.attend_state is distinct from 'cumplido' and private.case_needs_guard(a)
    having count(distinct a.post_id) = 1;
  end if;
  -- Si mandar a esta persona le quita el lugar a quien ya iba, la cobertura va en el turno de quien iba (no se abre otro):
  -- private.shift_cover_do pide ahí la confirmación y hace el cambio.
  perform private.cover_lock(p_site);
  -- También el turno para escribir turnos, antes de tocar alertas: aquí abajo se alarga o se crea uno.
  perform private.shift_write_lock(v_site.company_id);
  select o.shift_id into v_id from private.cover_to_replace(p_site, v_post) o where o.user_id is distinct from v_who;
  if v_id is not null then
    perform private.shift_cover_do(v_id, p_covered_by, null, p_note, true, p_eta, p_replace);
    -- La hora "hasta" que se pidió vale también en un cambio: el turno de cobertura de quien iba se alarga hasta ahí.
    -- (Si quien iba cubría el turno de un guarda, la cobertura es de ese turno y termina con él: la lista lo dice antes
    -- de guardar, [covers_until], y si se acaba sin que nadie llegue la alerta vuelve a sonar.)
    begin
      update public.shifts t set ends_at = v_until
       where t.id = v_id and t.is_cover and t.ends_at < v_until;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno antes de esa hora. Elija una hora más temprana u otra persona.' using errcode = '22023';
    end;
    return v_id;
  end if;
  begin
    insert into public.shifts (company_id, site_id, post_id, guard_id, starts_at, ends_at, grace_minutes, notes, created_by, is_cover)
    values (v_site.company_id, p_site, v_post, v_who, coalesce(private.waiting_since(v_who, p_site), now()), v_until, 10,
            'Cobertura: el sitio estaba sin guarda y sin turno cargado.', v_uid, true)
    returning id into v_id;
  exception when exclusion_violation then
    raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
  end;
  perform private.shift_cover_do(v_id, p_covered_by, now(), p_note, true, p_eta, p_replace);
  return v_id;
end $function$;
CREATE OR REPLACE FUNCTION private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone DEFAULT NULL::timestamp with time zone, p_replace boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text;
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  v_ev uuid;
  v_mins int;
  v_prev uuid;
  v_no text;
  v_sender text;
  v_at timestamptz;
  o record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_role := private.acting_role(v_site.id);
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
  end if;
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
  end if;
  v_from := coalesce((select greatest(w.since, sh.starts_at) from (select private.waiting_since(v_who, v_site.id) as since) w where w.since is not null and sh.starts_at <= v_at),
                     p_from, v_at);
  if v_from < sh.starts_at or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  if p_covered_by is null and not exists (select 1 from public.profiles x where x.id = v_uid and x.company_id is not null) then
    raise exception 'El súper administrador no cubre turnos en persona: elija a un guarda.' using errcode = '22023';
  end if;
  select full_name into v_who_name from public.profiles where id = v_who and active;
  if v_who_name is null then
    raise exception 'Esa persona no está activa.' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- ¿Es la misma persona que ya va por este turno? Entonces solo cambia su hora: vale también en un turno de cobertura, que va a su nombre.
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok and v_prev is null then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.profiles p
                    where p.id = p_covered_by and p.active and p.role::text = 'guard' and p.company_id = v_site.company_id) then
      raise exception 'Solo un guarda de la empresa puede cubrir.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  if v_prev is not null then
    if private.cover_link(v_prev, p_shift, p_eta, v_note, v_prev) = 'callada' and v_who is distinct from v_uid then
      perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Lo esperan en ' || v_site.name, 120),
        'Lo esperan hasta las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_prev) m)) || '.',
        'cover_wait:' || v_prev::text || ':' || (select extract(epoch from m.till)::bigint from private.cover_promise(v_prev) m)::text,
        jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
    end if;
    return;
  end if;

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and is_cover and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, o.event_id);
  if o.event_id is not null then perform private.cover_off_notify(o.event_id); end if;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  -- A quien mandan se le dice a dónde y hasta qué hora lo esperan. Los demás lo ven en la alerta.
  if v_who is distinct from v_uid then
    perform private.push_enqueue(v_who, v_site.company_id, 'alert', left('🚗 Usted va a cubrir ' || v_site.name, 120),
      coalesce(v_actor, 'La administración') || ' lo mandó a cubrir ' || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || '. Lo esperan a las ' || private.hora(v_site.company_id, (select m.till from private.cover_promise(v_ev) m)) || '. Su llegada se marca sola al entrar al sitio.',
      'cover_mark:' || v_ev::text || ':' || v_who::text, jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end if;

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.step_people.
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from unnest(private.step_people(v_site.company_id, v_site.id, 1, v_who)) u(id) where u.id is distinct from v_uid;
  end if;
end $function$;

-- ===== Las tablas, al final =====
-- Se toman poco rato y sin formarse. Solo se espera la primera, sin tener ninguna en la mano: 2 segundos, y si no se puede se vuelve a intentar.
do $$
begin
  for i in 1..30 loop
    begin
      set local lock_timeout = '2s';
      lock table public.sites in access exclusive mode;
      lock table public.shift_events in access exclusive mode nowait;
      set local lock_timeout = 0;
      return;
    exception when lock_not_available then perform pg_sleep(0.5); end;
  end loop;
  raise exception 'La tabla de sitios estuvo ocupada todo el tiempo: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

alter table public.sites add column relief_early_min int not null default 30 constraint sites_relief_early_min_check check (relief_early_min between 10 and 120);
grant select (relief_early_min) on public.sites to authenticated;
comment on column public.sites.relief_early_min is 'Cuántos minutos antes de su hora puede recibir el relevo si el puesto está ocupado (regla base 27). Lo cambia la administración con public.set_site_relief_early.';
alter table public.shift_events drop constraint shift_events_event_check;
alter table public.shift_events add constraint shift_events_event_check check (event in ('arrival', 'late_seen', 'absence_closed', 'delivered', 'covered',
  'clock_flag', 'clock_review', 'cover_arrived', 'cover_arrival_failed', 'cover_ended', 'early_ok'));

set local check_function_bodies = on;
