-- Paso 1 de 2 (el 2 es 20261224223900_el_numero_se_da_al_final.sql). Solo agrega: el número de caso se sigue dando como hoy.
-- Diseño: docs/disenos/numero-de-caso.md. Pruebas: supabase/tests/numero_de_caso.sql y supabase/tests/dos_conexiones/numero_ocupado.sh.
--
-- Causa: que una alerta sea un caso se decidía en tres sitios, cada uno por su lado y a mitad de la acción. Había casos sin número,
-- y dos personas en el mismo puesto en el mismo segundo podían chocar, porque la numeración quedaba tomada hasta el final.
-- Aquí entran las dueñas únicas (si es un caso, ponerle número, cómo se nombra) y quien nombra un caso acepta que todavía no tenga.
-- Una acción que empezó con el texto de antes y termina después de esta migración sigue funcionando igual: nada se exige ni se borra.
-- barrera: quita líneas de public.mark_arrival: no se quita, cambia de lugar: cerrar la tardanza va ahora antes de anotar la llegada
-- barrera: quita líneas de private.supervisor_idle_tick: el caso se nombra con private.case_ref, que no escribe "#?" si no hay número
-- barrera: quita líneas de public.submit_incident_report: el caso se nombra con private.case_ref, que no escribe "#?" si no hay número
-- barrera: quita líneas de public.case_close: el texto "Se cerró el caso #" nunca salía, porque ese aviso solo se manda con falta
-- ───────────────────────── 1. Las dueñas únicas ─────────────────────────
-- Los casos que esperan su número, con el motivo.
create table private.alert_number_todo (
  alert_id uuid primary key,  -- la referencia a la alerta se agrega al final, con las tablas tomadas
  created_at timestamptz not null default now(),
  tries integer not null default 1,
  last_try_at timestamptz not null default now(),
  last_code text not null,
  last_error text not null
);
alter table private.alert_number_todo enable row level security;
revoke all on private.alert_number_todo from public, anon, authenticated;

-- ¿Quedó siendo un caso? La única respuesta, mirando cómo está la alerta.
create or replace function private.alert_is_case(a public.alerts) returns boolean language sql stable set search_path = '' as $$
  select a.case_state = 'escalated'
      or (a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open')
      or (a.case_state = 'closed' and a.fault_type is not null)
$$;

-- Cómo se nombra un caso en un texto: " #12", o nada si todavía no tiene número.
create or replace function private.case_ref(p_no integer) returns text language sql immutable set search_path = '' as $$
  select coalesce(' #' || p_no, '')
$$;

revoke all on function private.alert_is_case(public.alerts) from public, anon, authenticated;
-- Solo da forma a un texto y no lee nada. La usa quien tiene sesión: public.alert_unread corre con los permisos de la persona.
revoke all on function private.case_ref(integer) from public, anon;
grant execute on function private.case_ref(integer) to authenticated;

-- Pone el número, una sola vez. No poder ponerlo nunca deshace lo demás: se anota y private.alert_number_tick lo pone después.
create function private.alert_number(p_alert uuid, p_wait boolean default true) returns integer
language plpgsql security definer set search_path = '' set lock_timeout = '2s' as $$
declare
  a public.alerts%rowtype;
  v_no integer;
  v_wait boolean := p_wait and coalesce(current_setting('saasdag.numeracion_ocupada', true), '') <> 'si';
begin
  select * into a from public.alerts where id = p_alert for no key update;
  if not found or a.case_no is not null then return a.case_no; end if;
  begin
    v_no := private.next_case_no(a.company_id, v_wait);
    if v_no is null then raise exception 'la numeración está ocupada' using errcode = 'lock_not_available'; end if;
    update public.alerts set case_no = v_no where id = a.id;
    delete from private.alert_number_todo where alert_id = a.id;
    return v_no;
  exception when others then
    -- Se espera una sola vez por acción: si ya no se pudo, las demás alertas de esta misma acción no vuelven a esperar.
    perform set_config('saasdag.numeracion_ocupada', 'si', true);
    insert into private.alert_number_todo as t (alert_id, last_code, last_error) values (a.id, sqlstate, left(sqlerrm, 300))
    on conflict (alert_id) do update set tries = t.tries + 1, last_try_at = clock_timestamp(), last_code = excluded.last_code, last_error = excluded.last_error;
    return null;
  end;
end $$;
revoke all on function private.alert_number(uuid, boolean) from public, anon, authenticated;

-- Pone los que faltan. Nunca espera: ni a quien tiene la alerta, ni a la numeración, ni a quien tiene la alerta vieja donde se
-- escribe "Sigue en el caso" (la mira antes de pedir el número, para no quedarse esperando con la numeración en la mano).
create function private.alert_number_tick() returns void
language plpgsql security definer set search_path = '' as $$
declare
  t private.alert_number_todo%rowtype;
  v_old uuid;
begin
  for t in select * from private.alert_number_todo order by created_at loop
    select a.related_alert_id into v_old from public.alerts a where a.id = t.alert_id for no key update skip locked;
    if not found then continue; end if;
    if v_old is not null then
      perform 1 from public.alerts o where o.id = v_old for key share skip locked;
      if not found then continue; end if;
    end if;
    if private.alert_number(t.alert_id, false) is not null then
      delete from private.alert_number_todo where alert_id = t.alert_id; -- ya lo tenía: se lo puso otro
    elsif t.created_at < now() - interval '1 minute' then
      perform private.server_error('caso_sin_numero', 'Un caso lleva más de un minuto esperando su número: '
        || (select n.last_error from private.alert_number_todo n where n.alert_id = t.alert_id));
    end if;
  end loop;
end $$;
revoke all on function private.alert_number_tick() from public, anon, authenticated;
select cron.schedule('alert-number', '20 seconds', 'select private.alert_number_tick()');

-- ───────────────────────── 2. Quien nombra un caso acepta que todavía no tenga número ─────────────────────────
CREATE OR REPLACE FUNCTION private.hand_cut_after_close()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_rule record;
  v_from timestamptz := (new.power ->> 'from')::timestamptz;
  v_to timestamptz := coalesce((new.power ->> 'to')::timestamptz, new.happened_at);
  v_start timestamptz;
  v_id uuid := gen_random_uuid();
  v_ret uuid;
  v_who text;
  v_span text;
begin
  select * into v_rule from private.presence_rule('silent', new.site_id);
  if not v_rule.enabled then return null; end if; -- apagada para este sitio

  -- La última "Sin señales" cuyo silencio (del latido anterior al siguiente) se cruza con el corte que registró el teléfono.
  select x.* into a from public.alerts x
   where x.source = 'presence' and x.guard_id = new.guard_id and x.kind = 'sin_senales' and x.created_at > now() - interval '24 hours'
     and v_from < (select min(b.received_at) from public.guard_beats b
                    where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at >= x.created_at)
     and v_to > coalesce((select max(b.received_at) from public.guard_beats b
                    where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at < x.created_at), '-infinity')
   order by x.created_at desc limit 1;
  -- Abierta: es el camino normal (private.alert_return_settle). Cerrada por el administrador: ya lo decidió.
  if a.id is null or a.case_state <> 'closed' or a.closed_role = 'admin'
     or exists (select 1 from public.alert_returns r where r.alert_id = a.id and r.phone_reason is not null) then
    return null;
  end if;

  select coalesce(max(b.received_at), a.created_at) into v_start from public.guard_beats b
   where b.guard_id = new.guard_id and b.happened_at > now() - interval '3 days' and b.received_at < a.created_at;
  v_span := private.return_span(a.company_id, private.alert_kind(a), v_start, new.received_at);
  v_who := case when a.closed_by is null then 'El sistema' else private.alert_role_label(a.closed_role) || coalesce(' (' || a.closed_name || ')', '') end;

  perform private.alert_open(
    p_kind => a.kind, p_id => v_id, p_company_id => a.company_id, p_site_id => a.site_id, p_guard_id => a.guard_id,
    p_source => 'presence', p_source_id => md5('hand_cut|' || a.id::text)::uuid, p_severity => 'orange', p_title => a.title,
    p_detail => coalesce((select s.name from public.sites s where s.id = a.site_id), 'Sitio') || ': '
           || coalesce((select p.full_name from public.profiles p where p.id = a.guard_id), 'El guarda') || ' · ' || v_span
           || ' · cortado a mano. ' || v_who || ' ya la había cerrado.',
    p_related_alert_id => a.id, p_cause_from => v_start, p_cause_ended_at => new.received_at, p_cause_hold => true);
  if not found then return null; end if;

  insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at, can_ask, phone_reason, phone_from,
                                    phone_to, phone_battery, phone_fails, phone_model, phone_android, phone_build, phone_at)
  values (v_id, a.company_id, a.site_id, a.guard_id, private.alert_kind(a), v_start, new.received_at, true, new.power ->> 'reason', v_from,
          (new.power ->> 'to')::timestamptz, coalesce((new.power ->> 'battery')::int, new.battery_pct), (new.power ->> 'fails')::int,
          new.phone_model, new.android, new.app_build, new.received_at)
  returning id into v_ret;
  perform private.alert_return_case(v_id, v_ret, 'a_mano',
    'Cortado a mano. ' || v_who || ' ya la había cerrado' || coalesce(' ("' || left(a.case_note, 120) || '")', '')
      || ': decida si es falta. Estuvo ' || v_span || '. El teléfono registró: ' || private.return_label(new.power ->> 'reason')
      || ', de ' || private.hora(a.company_id, v_from) || ' a ' || private.hora(a.company_id, v_to) || '.',
    '⚠ Cortado a mano: ');
  -- La vieja no se reabre, pero quien la lea sabe que siguió.
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
         'El teléfono volvió después de cerrarla y registró: ' || private.return_label(new.power ->> 'reason') || '. Sigue en el caso #'
         || n.case_no || ', con el administrador.'
    from public.alerts n where n.id = v_id and n.case_no is not null;
  return null;
exception when others then
  perform private.server_error('hand_cut_after_close', sqlerrm); -- el latido del guarda nunca se pierde por esto
  return null;
end $function$;

-- Cierra la tardanza antes de anotar la llegada, en el mismo orden que las demás. Mismas líneas.
CREATE OR REPLACE FUNCTION public.mark_arrival(p_shift uuid, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_gname text;
  v_reason text := left(btrim(coalesce(p_reason, '')), 300);
  v_role text := private.alert_actor_role();
  v_mark uuid;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null
     or not (private.photo_manages_site(v_site.id) or private.monitor_company() = v_site.company_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if length(v_reason) < 3 then
    raise exception 'Escribe el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  if exists (select 1 from public.arrival_marks where shift_id = p_shift) then return; end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  perform private.late_start_close(sh.guard_id, sh.site_id, now());
  -- La puerta única valida que el estado lo permita (si no, rechaza en español) y anota el hecho.
  insert into public.arrival_marks (company_id, site_id, shift_id, guard_id, guard_name, reason, marked_by, marked_name, marked_role)
  values (v_site.company_id, v_site.id, p_shift, sh.guard_id, v_gname, v_reason, v_uid, v_name, v_role)
  on conflict (shift_id) do nothing
  returning id into v_mark;
  perform private.shift_apply(p_shift, 'arrival', 'manual', now(), v_uid, v_reason, null, v_mark, null, null, v_name, v_role);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'arrival_marked', sh.guard_id,
          v_site.name || ' · ' || coalesce(v_gname, '') || ' · ' || v_reason);
end $function$;

CREATE OR REPLACE FUNCTION public.alert_case_open(p_alert uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts;
  v_role text := private.user_role();
  v_no int;
  v_by record;
begin
  if v_role not in ('company_admin', 'super_admin', 'supervisor', 'monitoreo') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into a from public.alerts where id = p_alert for no key update;
  if not found then raise exception 'Esta alerta ya no existe. Vuelva a la lista de alertas y actualícela.' using errcode = '22023'; end if;
  if not (v_role = 'super_admin'
       or (v_role = 'company_admin' and a.company_id = private.user_company())
       or (v_role = 'monitoreo' and a.company_id = private.monitor_company())
       or (v_role = 'supervisor' and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_no is null then
    v_no := private.alert_number(p_alert);
    if v_no is null then
      -- Aquí el número es toda la acción, así que no se guarda sin él: se dice por qué, y con otra falla sale su motivo.
      if (select t.last_code from private.alert_number_todo t where t.alert_id = p_alert) = '55P03' then
        raise exception 'No se pudo abrir el caso porque el sistema está ocupado en este momento. No cambió nada: espere unos segundos y tóquelo otra vez.' using errcode = '22023';
      end if;
      raise exception 'No se pudo abrir el caso por una falla del sistema. No cambió nada. Avise a soporte con este motivo: %',
        (select t.last_error from private.alert_number_todo t where t.alert_id = p_alert) using errcode = '22023';
    end if;
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, auth.uid(), 'alert_open_case', 'Caso #' || v_no || ' · ' || coalesce(a.title, ''));
    return jsonb_build_object('case_no', v_no, 'already', false, 'message', 'Se abrió el caso #' || v_no || '.');
  end if;
  -- Quién lo abrió: con este botón (audit_log), al pasarlo al administrador o al cerrarlo con falta. Si no, nació con número.
  select x.who, x.at into v_by
    from (select p.full_name as who, l.at from public.audit_log l left join public.profiles p on p.id = l.actor
           where l.company_id = a.company_id and l.action = 'alert_open_case' and l.detail like 'Caso #' || a.case_no || ' · %'
          union all
          select a.escalated_name, a.escalated_at where a.escalated_at is not null and not coalesce(a.escalated_auto, false)
          union all
          select a.closed_name, a.closed_at where a.closed_at is not null) x
   order by x.at limit 1;
  return jsonb_build_object('case_no', a.case_no, 'already', true, 'message',
    'El caso #' || a.case_no || ' ya estaba abierto' ||
    case when v_by.who is null or v_by.who = 'Sistema' then ': lo abrió el sistema.'
         else ': lo abrió ' || v_by.who || ' a las ' || private.hora(a.company_id, v_by.at) || '.' end ||
    ' No se creó otro: siga en este mismo caso.');
end $function$;

CREATE OR REPLACE FUNCTION private.supervisor_idle_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_id uuid;
  v_open public.alerts%rowtype;
  v_n int := 0;
  v_last timestamptz;
  v_hm text;
  u uuid;
  ua record;
  v_site uuid;
  v_sites text;
  v_detail text;
  v_rc int;
begin
  for r in
    select p.id, p.full_name, p.company_id, c.supervisor_idle_minutes as lim
      from public.profiles p join public.companies c on c.id = p.company_id
     where p.role::text = 'supervisor' and p.active
  loop
    v_last := private.supervisor_last_activity(r.id);
    if private.supervisor_sites_on_duty(r.id) > 0
       and coalesce(v_last, '-infinity'::timestamptz) < now() - make_interval(mins => r.lim) then
      v_hm := case when v_last is null then null else private.hora(r.company_id, v_last) end;
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.kind not in ('supervisor_sin_actividad', 'quien_cubria_no_llego')
         and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = r.id and ss.site_id = a.site_id)
       order by a.created_at limit 1;
      select ss.site_id, string_agg(distinct st.name, ', ') into v_site, v_sites
        from public.supervisor_sites ss
        join public.sites st on st.id = ss.site_id and st.active
        join public.shifts sh on sh.site_id = ss.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now()
       where ss.supervisor_id = r.id
       group by ss.site_id order by min(sh.starts_at) limit 1;
      -- Texto en cristiano. El aviso al teléfono ya antepone el nombre del sitio, así que el sitio solo se repite
      -- cuando son varios.
      v_detail := coalesce(r.full_name, 'El supervisor') ||
                  case when v_last is null then ' no ha abierto la app en todo el turno'
                       else ' lleva ' || greatest(1, floor(extract(epoch from (now() - v_last)) / 60))::int ||
                            ' min sin abrir la app (última vez a las ' || v_hm || ')' end ||
                  ' mientras hay guardas en turno' ||
                  case when v_sites like '%,%' then ' en ' || v_sites else '' end ||
                  '. Límite de la empresa: ' || r.lim || ' min.' ||
                  case when ua.id is not null
                       then ' No atendió la alerta' || private.case_ref(ua.case_no) || ' ' || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.kind = 'supervisor_sin_actividad' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        -- Solo se escribe si el sitio o el enlace al aviso sin atender cambian de verdad.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id
           and ((site_id is null and coalesce(ua.site_id, v_site) is not null)
                or (related_alert_id is null and ua.id is not null));
        update public.alerts
           set repeat_count = repeat_count + 1, last_repeat_at = now()
         where id = v_open.id and coalesce(last_repeat_at, created_at) <= now() - make_interval(mins => r.lim)
        returning repeat_count into v_rc;
        if v_rc is not null then
          insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
          values (r.company_id, v_open.id, coalesce(v_open.site_id, ua.site_id, v_site), 'Sistema', 'system', 'timeline',
                  'Se repitió (' || v_rc || ' ' || case when v_rc = 1 then 'vez' else 'veces' end || '): sigue sin actividad' ||
                  case when v_hm is null then '.' else ' desde las ' || v_hm || '.' end);
        end if;
      else
        v_id := null;
        select x.id into v_id from private.alert_open(
          p_kind => 'supervisor_sin_actividad', p_company_id => r.company_id, p_site_id => coalesce(ua.site_id, v_site),
          p_source => 'other',
          p_source_id => md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
          p_severity => 'orange', p_title => 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'),
          p_detail => v_detail, p_related_guard_id => r.id, p_related_alert_id => ua.id) x;
        if v_id is not null then
          v_n := v_n + 1;
          begin
            for u in select m.id from public.profiles m
                      where m.company_id = r.company_id and m.active and m.role::text in ('monitoreo', 'company_admin') loop
              perform private.push_enqueue(u, r.company_id, 'alert',
                '😴 Supervisor sin actividad: ' || coalesce(r.full_name, ''), left(v_detail, 300),
                'sup_idle:' || v_id::text || ':' || u::text,
                jsonb_build_object('alert_id', v_id, 'site_id', coalesce(ua.site_id, v_site)), interval '6 hours');
            end loop;
          exception when others then
            raise warning 'supervisor_idle_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'El supervisor volvió a estar activo o ya no hay guardas de turno.'
       where company_id = r.company_id and source = 'other' and related_guard_id = r.id
         and kind = 'supervisor_sin_actividad' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb, p_happened_at timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
  v_case_row public.alerts%rowtype;  -- el caso al que pertenece este informe
  u uuid;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
  end if;
  -- Un solo número por incidente: sin pánico indicado, el informe va al pánico ABIERTO de este sitio
  -- (el del propio guarda primero), no a una tarjeta nueva.
  if v_case_row.id is null then
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.case_state <> 'closed'
       and a.resolved_at is null and a.reviewed_at is null
       and a.created_at > now() - interval '24 hours'
     order by (a.guard_id = v_uid) desc nulls last, a.created_at desc
     limit 1;
    if v_case_row.id is not null and v_panic is null and exists (
         select 1 from public.panic_events pe
          where pe.id = v_case_row.source_id and pe.sender_id = v_uid
            and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)) then
      v_panic := v_case_row.source_id;  -- era su propio pánico sin informe: se le quita lo pendiente
    end if;
  end if;
  if v_case_row.id is null then
    -- Sin caso abierto: el pánico propio más reciente (12 h), aunque ya esté cerrado. Mismo número, sin reabrir.
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.guard_id = v_uid
       and a.created_at > now() - interval '12 hours'
     order by a.created_at desc limit 1;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía informe: este queda como otro informe del mismo caso
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_body := left('Informe del guarda' || case when v_case_row.id is not null then coalesce(' (caso' || nullif(private.case_ref(v_case_row.case_no), '') || ')', '') else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (gen_random_uuid(), v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if v_case_row.case_state <> 'closed' and v_case_row.resolved_at is null and v_case_row.reviewed_at is null then
      -- Caso abierto: el informe se adjunta aquí. Si trae heridos o armas, el MISMO caso sube a rojo.
      if v_red and v_case_row.severity <> 'red' then
        update public.alerts set severity = 'red' where id = v_case_row.id;
      end if;
    elsif v_red then
      -- Caso ya cerrado: NO se reabre ni nace otro número (el historial es uno solo). Pero heridos o armas son
      -- información nueva y grave: se avisa de inmediato a quien atiende las alertas del sitio.
      begin
        for u in select * from private.alert_recipients(v_site.company_id, p_site_id) loop
          if u is distinct from v_uid then
            perform private.push_enqueue(
              u, v_site.company_id, 'alert',
              '🔴 Informe del guarda con heridos o armas',
              v_site.name || ' · caso' || private.case_ref(v_case_row.case_no) || ' (cerrado): ' || left(v_what, 200),
              'report:' || p_id::text || ':' || u::text,
              jsonb_build_object('site_id', p_site_id, 'alert_id', v_case_row.id),
              interval '6 hours');
          end if;
        end loop;
      exception when others then
        raise warning 'informe del guarda: %', sqlerrm;
      end;
    end if;
    return p_id;
  end if;
  perform private.alert_open(
    p_kind => 'informe_del_guarda', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => v_post,
    p_guard_id => v_uid, p_source => 'other', p_source_id => p_id, p_severity => case when v_red then 'red' else 'orange' end,
    p_title => case when v_red then 'Informe del guarda: heridos o armas' else 'Informe del guarda' end,
    p_detail => left(v_body, 500));
  return p_id;
end $function$;

CREATE OR REPLACE FUNCTION public.case_consequence_set(p_alert_id uuid, p_kind text, p_note text, p_damage_description text DEFAULT NULL::text, p_damage_amount numeric DEFAULT NULL::numeric, p_missing_minutes integer DEFAULT NULL::integer)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_note text := left(private.norm_text(p_note), 400);
  v_desc text := left(private.norm_text(p_damage_description), 300);
  v_state text;
  v_exists boolean;
  v_site text;
begin
  if p_kind is null or p_kind not in ('none', 'verbal', 'written', 'damage', 'other') then
    raise exception 'elige la consecuencia' using errcode = '22023';
  end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué esta consecuencia' using errcode = '22023';
  end if;
  if p_kind = 'damage' and (v_desc is null or length(v_desc) < 3 or p_damage_amount is null) then
    raise exception 'daño a equipo: describe el equipo y escribe el monto estimado' using errcode = '22023';
  end if;
  if p_damage_amount is not null and (p_damage_amount < 0 or p_damage_amount > 9999999) then
    raise exception 'el monto no es válido' using errcode = '22023';
  end if;
  if p_missing_minutes is not null and (p_missing_minutes < 0 or p_missing_minutes > 100000) then
    raise exception 'los minutos no son válidos' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not (private.is_admin_of(a.company_id)
          or (private.user_role() = 'supervisor' and a.site_id is not null and private.sees_site(a.site_id))) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state <> 'closed' or a.case_outcome is distinct from 'fault' then
    raise exception 'solo se registra consecuencia en un caso cerrado como falta del guarda' using errcode = '22023';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  v_exists := found;
  -- Una consecuencia vigente solo la cambia el administrador (el supervisor decide la primera).
  if v_exists and c.state <> 'void' and not private.is_admin_of(a.company_id) then
    raise exception 'esta consecuencia ya fue decidida: solo el administrador la cambia' using errcode = '42501';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_state := case when p_kind = 'none' then 'no_action' else 'notified' end;

  if v_exists then
    update public.case_consequences
       set kind = p_kind, note = v_note,
           damage_description = case when p_kind = 'damage' then v_desc end,
           damage_amount = case when p_kind = 'damage' then p_damage_amount end,
           missing_minutes = p_missing_minutes,
           state = v_state, guard_comment = null, answered_at = null,
           decided_by = v_uid, decided_name = v_name, decided_role = v_role, decided_at = now(),
           notified_at = case when p_kind = 'none' then null else now() end,
           guard_id = a.guard_id, site_id = a.site_id, version = version + 1
     where id = c.id;
  else
    insert into public.case_consequences (alert_id, company_id, site_id, guard_id, kind, note, damage_description,
                                          damage_amount, missing_minutes, state, decided_by, decided_name,
                                          decided_role, notified_at)
    values (a.id, a.company_id, a.site_id, a.guard_id, p_kind, v_note,
            case when p_kind = 'damage' then v_desc end,
            case when p_kind = 'damage' then p_damage_amount end,
            p_missing_minutes, v_state, v_uid, v_name, v_role,
            case when p_kind = 'none' then null else now() end);
  end if;

  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, damage_description, damage_amount,
                                              missing_minutes, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when v_exists and c.state <> 'void' then 'changed' else 'decided' end,
          v_uid, v_name, v_role, p_kind,
          case when p_kind = 'damage' then v_desc end, case when p_kind = 'damage' then p_damage_amount end,
          p_missing_minutes, v_note);

  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'consequence',
          left('Consecuencia: ' || private.consequence_label(p_kind) || ' · ' || v_note, 600));

  if p_kind <> 'none' and a.guard_id <> v_uid then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Tienes una consecuencia por firmar',
        coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || private.consequence_label(p_kind) || ' · ' || v_note,
        'case_consequence:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    exception when others then
      raise warning 'case_consequence_set push: %', sqlerrm;
    end;
  end if;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (a.company_id, v_uid, 'case_consequence', a.guard_id, 'caso' || coalesce(nullif(private.case_ref(a.case_no), ''), ' sin número todavía') || ' · ' || p_kind);
end $function$;

CREATE OR REPLACE FUNCTION public.case_consequence_answer(p_alert_id uuid, p_action text, p_comment text DEFAULT NULL::text, p_id uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  c public.case_consequences%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_comment text := left(private.norm_text(p_comment), 600);
  v_site text;
  u uuid;
begin
  if p_action is null or p_action not in ('sign', 'disagree') then
    raise exception 'acción no válida' using errcode = '22023';
  end if;
  if p_action = 'disagree' and (v_comment is null or length(v_comment) < 3) then
    raise exception 'escribe tu versión: por qué no estás de acuerdo' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or a.guard_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into c from public.case_consequences where alert_id = a.id for update;
  if not found or c.state in ('void', 'no_action') then
    raise exception 'esta consecuencia ya no está vigente' using errcode = '22023';
  end if;
  -- Idempotente (la cola del teléfono puede repetir el envío).
  if (p_action = 'sign' and c.state = 'signed')
     or (p_action = 'disagree' and c.state = 'disagreed' and c.guard_comment is not distinct from v_comment) then
    return;
  end if;
  if c.state = 'signed' then
    raise exception 'ya firmaste esta consecuencia' using errcode = '22023';
  end if;
  if p_action = 'disagree' and private.fault_replies_left(a.id, v_uid) = 0 then
    raise exception 'ya dio su versión 3 veces en esta falta (es el máximo)' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;

  update public.case_consequences
     set state = case when p_action = 'sign' then 'signed' else 'disagreed' end,
         guard_comment = case when p_action = 'disagree' then v_comment end,
         answered_at = now()
   where id = c.id;
  insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                              actor_role, consequence_kind, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, case when p_action = 'sign' then 'signed' else 'disagreed' end,
          v_uid, v_name, 'guard', c.kind, v_comment);
  if p_action = 'disagree' then
    insert into public.alert_messages (id, company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (coalesce(p_id, gen_random_uuid()), a.company_id, a.id, a.site_id, v_uid, v_name, 'guard', 'fault_reply',
            left('No estoy de acuerdo con la consecuencia: ' || v_comment, 600))
    on conflict (id) do nothing;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    for u in select * from private.fault_reply_recipients(a.id) loop
      perform private.push_enqueue(u, a.company_id, 'alert',
        case when p_action = 'sign' then 'El guarda firmó una consecuencia' else 'El guarda no está de acuerdo con una consecuencia' end,
        coalesce(v_site || ' · ', '') || coalesce('Caso' || nullif(private.case_ref(a.case_no), ''), a.title) || ' · ' || coalesce(v_name, ''),
        'case_consequence_answer:' || c.id::text || ':' || p_action || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '24 hours');
    end loop;
  exception when others then
    raise warning 'case_consequence_answer push: %', sqlerrm;
  end;
end $function$;

CREATE OR REPLACE FUNCTION public.alert_unread()
 RETURNS TABLE(alert_id uuid, site_id uuid, site_name text, title text, unread integer, last_at timestamp with time zone, last_name text, last_body text, dispute boolean)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select m.alert_id, al.site_id, s.name,
         case when bool_and(m.kind = 'fault_reply')
              then 'Versión del guarda · ' || coalesce('caso' || nullif(private.case_ref(al.case_no), ''), al.title)
              else al.title || coalesce(' · ' || private.alert_post_name(al.id), '') end,
         count(*)::int, max(m.created_at),
         (array_agg(m.author_name order by m.created_at desc))[1],
         (array_agg(m.body order by m.created_at desc))[1],
         bool_and(m.kind = 'fault_reply')
    from public.alert_messages m
    join public.alerts al on al.id = m.alert_id
    left join public.sites s on s.id = al.site_id
    left join public.alert_staff_reads r on r.alert_id = m.alert_id and r.user_id = (select auth.uid())
   where (m.author_role = 'guard' or (al.source = 'panic' and private.panic_message_mine(m)))
     and m.created_at > now() - interval '24 hours'
     and m.created_at > coalesce(r.read_at, '-infinity'::timestamptz)
     and case when m.kind = 'fault_reply' then private.is_fault_reply_recipient(al.id)
              else al.resolved_at is null and al.case_state <> 'closed' end
   group by m.alert_id, al.id, al.site_id, s.name, al.title, al.case_no
   order by max(m.created_at) desc
$function$;

CREATE OR REPLACE FUNCTION public.case_close(p_alert_id uuid, p_outcome text, p_fault_type text DEFAULT NULL::text, p_note text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_role text := private.alert_actor_role();
  v_who text := private.alert_role_label(private.alert_actor_role());
  v_note text := left(private.norm_text(p_note), 300);
  v_ft text := p_fault_type;
  v_text text;
  v_site text;
begin
  if p_outcome is null or p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  if p_outcome = 'fault' and (v_ft is null or v_ft not in
       ('late', 'unauthorized_break', 'photo_missing', 'round_missed', 'off_site', 'absent', 'other')) then
    raise exception 'elige el tipo de falta' using errcode = '22023';
  end if;
  if p_outcome = 'justified' then v_ft := null; end if;
  if v_note is null or length(v_note) < 3 then
    raise exception 'escribe una nota: por qué se cierra así' using errcode = '22023';
  end if;
  select * into a from public.alerts where id = p_alert_id for update;
  if not found or not private.case_can_act(a) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if private.case_admin_only(a) and not private.is_admin_of(a.company_id) then
    raise exception 'este caso solo lo cierra el administrador' using errcode = '42501';
  end if;
  if p_outcome = 'fault' and a.guard_id is null then
    raise exception 'esta alerta no es de un guarda: no se le puede registrar una falta' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_text := case when p_outcome = 'fault' then 'Falta del guarda: ' || private.fault_label(v_ft) else 'Justificada' end;

  update public.alerts
     set case_state = 'closed', case_outcome = p_outcome, fault_type = v_ft, case_note = v_note,
         closed_at = now(), closed_by = v_uid, closed_name = v_name, closed_role = v_role,
         review_pending = false,
         resolved_at = now(), resolved_by = v_uid, resolved_name = v_name, resolved_note = v_note,
         reviewed_at = now(), reviewed_by = v_uid, review_note = v_note,
         review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
   where id = a.id;
  if a.source = 'verification' then
    update public.shift_verifications
       set reviewed_by = v_uid, reviewed_at = now(),
           review_outcome = case when p_outcome = 'fault' then 'action_required' else 'justified' end
     where id = a.source_id;
  end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name,
                                        actor_role, outcome, fault_type, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'closed', v_uid, v_name, v_role, p_outcome, v_ft, v_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, v_uid, v_name, v_role, 'resolved',
          left('Caso cerrado · ' || v_text || ' · ' || v_note, 600));
  if a.site_id is not null then
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category,
                                 body, happened_at)
    values (gen_random_uuid(), a.company_id, a.site_id, a.post_id, v_uid, v_name, v_who, 'respuesta',
            left(a.title || ' · RESUELTA: ' || v_text || ' · ' || v_note, 2000), now());
  end if;
  -- Al guarda solo le llega el cierre que lo afecta: una FALTA en su historial (Isaac 2026-12-18). Un cierre
  -- justificado no le pide nada; la consecuencia, si la hay, le llega aparte ("Tienes una consecuencia por firmar").
  if a.guard_id is not null and a.guard_id <> v_uid and p_outcome = 'fault' then
    begin
      select s.name into v_site from public.sites s where s.id = a.site_id;
      perform private.push_enqueue(
        a.guard_id, a.company_id, 'alert_response',
        'Se registró una falta en tu historial',
        a.title || coalesce(' · ' || v_site, '') || ' · cerrado por ' || v_who || ' · ' || v_text || ' · ' || v_note,
        'case_closed:' || a.id::text || ':' || extract(epoch from now())::bigint::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id), interval '12 hours');
    exception when others then
      raise warning 'case_close push: %', sqlerrm;
    end;
  end if;
end $function$;

CREATE OR REPLACE FUNCTION private.alert_return_settle(p_alert uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  a public.alerts%rowtype;
  r public.alert_returns%rowtype;
  b record;
  v_span text;
  v_phone text;
  v_said text;
  v_n int;
  v_orange int;
  v_case uuid;
  v_case_no text;
  v_check text;
  v_rep text;
begin
  select * into a from public.alerts where id = p_alert for update;
  if a.id is null or a.reviewed_at is not null or a.resolved_at is not null or a.case_state = 'closed' then
    return null;
  end if;
  -- Sin regreso anotado (la dueña, private.alert_cause_end, no dijo que la causa terminó) no hay nada que decidir.
  select * into r from public.alert_returns where alert_id = p_alert and superseded_at is null for update;
  if r.id is null or r.settled_at is not null then return r.verdict; end if;
  v_span := private.return_span(a.company_id, r.kind, r.from_at, r.to_at);

  -- Las que no llevan pregunta: se cierran solas al terminar la causa, como siempre.
  if r.kind <> 'sin_senales' then
    perform private.alert_return_close(a.id, r.id, 'sin_pregunta', 'Resuelta sola: ' || v_span || '.');
    return 'sin_pregunta';
  end if;

  -- El dato del teléfono: el primer latido desde que volvió que traiga el motivo del corte.
  if r.phone_at is null then
    select x.* into b from public.guard_beats x
     where x.guard_id = r.guard_id and x.power is not null
       and x.received_at >= r.to_at - interval '10 seconds' and x.received_at < r.to_at + interval '30 minutes'
     order by (x.power ? 'reason') desc, x.received_at
     limit 1;
    if found then
      update public.alert_returns
         set can_ask = true,
             phone_reason = b.power ->> 'reason',
             phone_from = (b.power ->> 'from')::timestamptz,
             phone_to = (b.power ->> 'to')::timestamptz,
             phone_battery = coalesce((b.power ->> 'battery')::int, b.battery_pct),
             phone_fails = (b.power ->> 'fails')::int,
             phone_model = b.phone_model, phone_android = b.android, phone_build = b.app_build,
             phone_at = case when b.power ? 'reason' then b.received_at end
       where id = r.id
      returning * into r;
    elsif not r.can_ask and exists (select 1 from public.guard_beats x
                                     where x.guard_id = r.guard_id and x.power is not null and x.received_at > now() - interval '30 days') then
      -- Su app sí sabe mandar el dato y esta vez no llegó: no se trata como app anterior. Se le pregunta igual.
      update public.alert_returns set can_ask = true where id = r.id returning * into r;
    end if;
  end if;
  v_phone := case when r.phone_reason is not null
                  then ' El teléfono registró: ' || private.return_label(r.phone_reason)
                       || coalesce(', de ' || private.hora(a.company_id, r.phone_from) || ' a '
                                   || private.hora(a.company_id, coalesce(r.phone_to, r.to_at)), '')
                       || coalesce(', batería ' || r.phone_battery || ' %', '') || '.'
                  else ' Sin dato del teléfono.' end;

  -- App anterior (no manda su dato): no se le puede preguntar. Se cierra sola cuando reporta con regularidad.
  if not r.can_ask then
    select orange_s into v_orange from private.presence_rule('silent', a.site_id);
    if private.beats_steady(r.guard_id, v_orange) then
      perform private.alert_return_close(a.id, r.id, 'sin_pregunta',
        'Resuelta sola: ' || v_span || '. El teléfono volvió a reportar con regularidad.');
      return 'sin_pregunta';
    end if;
    return null;
  end if;

  -- Se le pregunta al guarda (una vez).
  if r.asked_at is null then
    update public.alert_returns
       set asked_at = now(), ask_until = now() + make_interval(mins => private.return_answer_minutes())
     where id = r.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El teléfono volvió a reportar: ' || v_span || '.' || v_phone || ' Se le preguntó al guarda qué pasó; tiene '
            || private.return_answer_minutes() || ' minutos para responder.');
    begin
      perform private.push_enqueue(r.guard_id, a.company_id, 'que_paso', '¿Qué pasó con el teléfono?',
        'Estuvo ' || v_span || '. Abra la app y responda.',
        'que_paso:' || r.id::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id),
        make_interval(mins => private.return_answer_minutes()));
    exception when others then
      perform private.server_error('alert_return_settle', sqlerrm);
    end;
    return null;
  end if;

  -- No ha respondido.
  if r.guard_answered_at is null then
    if r.thawed_at is not null or now() < r.ask_until then return null; end if;
    -- Venció el plazo: que el teléfono vuelva no prueba que el guarda esté bien. La escalera sigue y suena a quien toca.
    update public.alert_returns set thawed_at = now() where id = r.id;
    perform private.alert_cause_thaw(a.id);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
            'El guarda no responde: el teléfono volvió a las ' || private.hora(a.company_id, r.to_at)
            || ', pero no contestó qué pasó en ' || private.return_answer_minutes() || ' minutos. Llámelo.');
    begin
      perform private.alert_ring(a.id, '⚠ El guarda no responde: ' || left(a.title, 60),
        'El teléfono volvió, pero el guarda no contestó qué pasó en ' || private.return_answer_minutes() || ' min. Llámelo.');
    exception when others then
      perform private.server_error('alert_return_settle', sqlerrm);
    end;
    -- Lo cortaron a mano y nadie explica por qué: no espera la escalera ni lo puede cerrar el supervisor, va al administrador.
    if private.alert_cut_by_hand(a.id) then
      perform private.alert_auto_escalate(a.id,
        'A mano: durante el turno alguien apagó el teléfono o le cortó el internet, y el guarda no contestó qué pasó. Decida si es falta.',
        '⚠ Cortado a mano, el guarda no responde: ', 'Revísela y ciérrela con resultado.');
    end if;
    return null;
  end if;

  -- Respondió: se compara con el teléfono y se mira si se repite.
  v_said := ' El guarda dijo: ' || private.return_label(r.guard_reason)
            || coalesce(' ("' || nullif(trim(r.guard_note), '') || '")', '') || '.';
  v_check := private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to);
  -- El teléfono se cortó a mano en un regreso anterior de esta misma alerta: que este último coincida no lo borra.
  if v_check = 'coincide' and private.alert_cut_by_hand(a.id) then v_check := 'a_mano'; end if;
  -- Cuántos cortes van en los últimos días. Cuentan todos los que terminaron, también los de una alerta que siguió abierta
  -- y volvió a pasar (superseded con resultado); no el que volvió a cortarse antes de tener resultado: es el mismo.
  select count(*) into v_n from public.alert_returns x
   where x.guard_id = r.guard_id and x.kind = 'sin_senales' and (x.superseded_at is null or x.settled_at is not null)
     and x.to_at > now() - make_interval(days => private.return_repeat_days());
  update public.alert_returns set repeat_n = v_n where id = r.id;
  v_rep := v_n || ' veces sin señal en ' || private.return_repeat_days() || ' días con este guarda.';
  if v_check <> 'coincide' then
    perform private.alert_return_case(a.id, r.id, v_check,
      case when v_check = 'a_mano'
           then 'A mano: durante el turno alguien apagó el teléfono o le cortó el internet. Decida si es falta.'
           when v_check = 'revisar' and r.guard_reason = 'otro'
           then 'Revisar: el guarda dio otro motivo.'
           when v_check = 'revisar'
           then 'Revisar: lo que dijo el guarda no coincide con lo que registró el teléfono, o no explica todo el corte.'
           else 'Sin comprobar: el teléfono no confirma lo que dijo el guarda. Queda para revisar.' end
      || ' Estuvo ' || v_span || '.' || v_said || v_phone
      || case when v_n >= private.return_repeat_count() then ' Además se repite: ' || v_rep else '' end,
      case v_check when 'revisar' then '⚠ Revisar (no coincide): ' when 'a_mano' then '⚠ Cortado a mano: ' else '⚠ Revisar (sin comprobar): ' end);
    return v_check;
  end if;
  -- Se repite: siempre queda en un caso. Si el caso "se repite" de este guarda sigue abierto, se suma a él.
  if v_n >= private.return_repeat_count() then
    select x.alert_id, private.case_ref(c.case_no) into v_case, v_case_no
      from public.alert_returns x join public.alerts c on c.id = x.alert_id
     where x.guard_id = r.guard_id and x.verdict = 'repetido' and x.alert_id <> a.id
       and c.company_id = a.company_id and c.case_state <> 'closed' and c.reviewed_at is null
     order by x.settled_at desc limit 1;
    v_said := v_span || '.' || v_said || v_phone;
    if v_case is not null then
      perform private.alert_return_join(v_case, 'Se repitió otra vez: ' || v_rep || ' Esta vez estuvo ' || v_said);
      perform private.alert_return_close(a.id, r.id, 'repetido',
        'Se sumó al caso' || v_case_no || ' "se repite", que sigue abierto. Estuvo ' || v_said, v_case);
    else
      perform private.alert_return_case(a.id, r.id, 'repetido',
        'Se repite: ' || v_rep || ' Esta vez estuvo ' || v_said || ' Revise si es el teléfono, la cobertura del sitio o el guarda.',
        '⚠ Se repite (' || v_n || ' en ' || private.return_repeat_days() || ' días): ');
    end if;
    return 'repetido';
  end if;
  perform private.alert_return_close(a.id, r.id, 'coincide', 'Resuelta sola: ' || v_span || '.' || v_said || v_phone || ' Coincide.');
  return 'coincide';
end $function$;

-- ───────────────────────── Las tablas, tomadas lo menos posible ─────────────────────────
-- Estas dos las usa cada alerta que nace: se toman juntas, al final, esperando menos de 2 segundos entre las dos, y si no se pueden se sueltan.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  -- Menos del segundo que la base tarda en ver un choque: si alguien tiene una de las dos y pide la otra, quien cede es la publicación.
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.alerts in share row exclusive mode;
      lock table private.alert_kinds in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de alertas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de alertas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
-- El hecho que nace siendo un caso es un dato, aparte de la regla con la que suena.
alter table private.alert_kinds add column born_case boolean not null default false;
update private.alert_kinds set born_case = true where kind in ('panic', 'incidente', 'informe_del_guarda', 'novedad_a_incidente');
alter table private.alert_number_todo add foreign key (alert_id) references public.alerts(id) on delete cascade;
