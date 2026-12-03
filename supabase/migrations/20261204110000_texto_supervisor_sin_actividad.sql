-- Texto del aviso "Supervisor sin actividad": claro, sin repetir el sitio ni dar la hora sin contexto.
create or replace function private.supervisor_idle_tick() returns int
language plpgsql security definer set search_path = '' as $$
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
      v_hm := case when v_last is null then null else to_char(v_last at time zone private.photo_tz(), 'HH24:MI') end;
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.title not like 'Supervisor sin actividad%' and a.title <> 'Dijo que cubría y no ha llegado'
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
                  ' y hay guardas de turno a su cargo' ||
                  case when v_sites like '%,%' then ' en ' || v_sites else '' end ||
                  '. El límite de la empresa es ' || r.lim || ' min.' ||
                  case when ua.id is not null
                       then ' No atendió la alerta #' || coalesce(ua.case_no::text, '?') || ' ' || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.title like 'Supervisor sin actividad%' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id;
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
        insert into public.alerts (company_id, site_id, source, source_id, severity, title, detail, related_guard_id, related_alert_id)
        values (r.company_id, coalesce(ua.site_id, v_site), 'other',
                md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
                'orange', 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'), v_detail, r.id, ua.id)
        on conflict (source, source_id) do nothing
        returning id into v_id;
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
         and title like 'Supervisor sin actividad%' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $$;
revoke all on function private.supervisor_idle_tick() from public, anon, authenticated;
