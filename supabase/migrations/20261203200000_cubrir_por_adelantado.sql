-- Cubrir por adelantado: si el guarda avisa hoy que no vendrá a un turno futuro, el reemplazo se asigna ya.
-- Turno que aún no empieza: cubre desde su inicio. Turno en curso: desde la hora dada (no del futuro).
-- p_covered_by vacío = cubre quien está llamando (supervisor o admin). Con id = ese guarda del sitio.
create or replace function public.shift_cover(p_shift uuid, p_covered_by uuid, p_from timestamptz, p_note text)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text := private.alert_actor_role();
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if sh.ends_at <= now() then
    raise exception 'Este turno ya terminó.' using errcode = '22023';
  end if;
  if sh.starts_at > now() then
    v_from := sh.starts_at;  -- por adelantado: cubre desde que empieza el turno
  else
    v_from := coalesce(p_from, now());
    if v_from < sh.starts_at or v_from > sh.ends_at then
      raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
    end if;
    if v_from > now() + interval '15 minutes' then
      raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
    end if;
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  select full_name into v_who_name from public.profiles where id = v_who;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.guard_sites gs join public.profiles p on p.id = gs.guard_id and p.active
                    where gs.guard_id = p_covered_by and gs.site_id = v_site.id and gs.active) then
      raise exception 'Ese guarda no está asignado a este sitio.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  perform private.shift_apply(p_shift, 'covered', 'manual', now(), v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);

  -- Los avisos "no ha iniciado su turno" de ese guarda dejan de tener sentido: alguien cubre.
  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || to_char(v_from at time zone private.photo_tz(), 'HH24:MI');
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = v_text
     where a.source = 'late_start' and a.guard_id is not distinct from sh.guard_id and a.site_id = sh.site_id
       and a.resolved_at is null and a.created_at >= sh.starts_at - interval '1 hour' and a.created_at <= sh.ends_at
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved', 'Caso resuelto · ' || v_text);
  end loop;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · ' || v_note);
end $$;
revoke all on function public.shift_cover(uuid, uuid, timestamptz, text) from public, anon;
grant execute on function public.shift_cover(uuid, uuid, timestamptz, text) to authenticated;
