-- Pánico que avisa a los compañeros del mismo sitio (Isaac, 2026-12-12).
-- Cuando un GUARDA activa el pánico, los demás guardas que hoy tienen un puesto recibido en ESE sitio reciben la misma
-- alarma (sirena que no se silencia con el volumen) con nombre y puesto del compañero, su última ubicación y un botón "Voy".
-- Reglas:
--   1) "Voy" NO detiene ni pausa la escalera: no toca attended_*, escalated_at, la alerta ni los relojes. Supervisor,
--      monitoreo y administración siguen avisados con sus mismos tiempos (el compañero también puede estar en peligro).
--   2) "Voy" queda en el historial del caso (alert_case_events) y en panic_responders, con hora.
--   3) Al cerrarse el pánico (closed_at) se manda un aviso "cerrado" que apaga la sirena en todos los teléfonos que la
--      pudieron recibir, compañeros incluidos.
--   4) No se avisa al propio guarda ni a guardas de otros sitios ni a quien ya entregó su puesto.
--   5) El pánico nunca se bloquea: esta migración no cambia trigger_panic ni attend_panic.
-- ORDEN: esta migración primero y DESPUÉS se publica la función send-panic-push (la vieja ignora todo esto).

-- ---------- 1) El registro del caso acepta "compañero en camino" ----------
alter table public.alert_case_events drop constraint if exists alert_case_events_kind_check;
alter table public.alert_case_events add constraint alert_case_events_kind_check
  check (kind in ('closed', 'escalated', 'auto_escalated', 'reopened', 'changed', 'auto_closed', 'peer_coming'));

-- ---------- 2) Quién dijo "Voy" ----------
create table if not exists public.panic_responders (
  event_id uuid not null references public.panic_events(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  user_name text not null,
  responded_at timestamptz not null default now(),
  primary key (event_id, user_id)
);
create index if not exists panic_responders_company_idx on public.panic_responders (company_id, responded_at desc);
alter table public.panic_responders enable row level security;
revoke all on public.panic_responders from anon;
revoke insert, update, delete, truncate, references, trigger on public.panic_responders from authenticated;
-- Lo ven quien dijo "Voy" y todos los que pueden ver ese pánico (la política de panic_events decide; el súper admin no).
drop policy if exists panic_responders_select on public.panic_responders;
create policy panic_responders_select on public.panic_responders for select to authenticated using (
  user_id = (select auth.uid())
  or exists (select 1 from public.panic_events pe where pe.id = panic_responders.event_id)
);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                      where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'panic_responders') then
    alter publication supabase_realtime add table public.panic_responders;
  end if;
end $$;

-- ---------- 3) A quién se avisa: compañeros con puesto recibido en el mismo sitio ----------
-- Solo si quien lo activó es guarda. "Turno activo" = tiene un puesto recibido y no entregado en ese sitio, y esa
-- recepción no está vencida (la misma regla que usa todo el sistema: private.post_holders).
create or replace function private.panic_peers(p_site uuid, p_sender uuid)
returns table (user_id uuid, post_name text)
language sql stable security definer set search_path = ''
as $$
  select h.guard_id, h.post_name
    from private.post_holders(p_site) h
    join public.profiles pr on pr.id = h.guard_id and pr.active and pr.role = 'guard'
   where h.guard_id <> p_sender and not coalesce(h.stale, false)
$$;
revoke all on function private.panic_peers(uuid, uuid) from public, anon, authenticated;

-- La llama solo la función de servidor (llave de servicio), igual que panic_monitor_ids.
create or replace function public.panic_peer_ids(p_event uuid)
returns table (user_id uuid)
language sql stable security definer set search_path = ''
as $$
  select distinct pp.user_id
    from public.panic_events pe
    cross join lateral private.panic_peers(pe.site_id, pe.sender_id) pp
   where pe.id = p_event and pe.sender_role = 'guard'
$$;
revoke all on function public.panic_peer_ids(uuid) from public, anon, authenticated;
grant execute on function public.panic_peer_ids(uuid) to service_role;

-- ---------- 4) "Voy" ----------
create or replace function public.panic_coming(p_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.panic_events%rowtype;
  v_post text;
  v_name text;
  v_alert uuid;
  v_n int;
  v_pos_lat double precision;
  v_pos_lng double precision;
begin
  select * into e from public.panic_events where id = p_id;
  if not found or e.sender_role <> 'guard' or private.user_role() <> 'guard'
     or not exists (select 1 from private.panic_peers(e.site_id, e.sender_id) pp where pp.user_id = v_uid) then
    -- Quien ya dijo "Voy" y entregó su puesto después sigue pudiendo reintentar el mismo aviso (cola sin señal).
    if not exists (select 1 from public.panic_responders r where r.event_id = p_id and r.user_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  select name into v_post from public.site_posts where id = e.post_id;
  v_pos_lat := e.lat;
  v_pos_lng := e.lng;
  if v_pos_lat is null or v_pos_lng is null then
    select gp.lat, gp.lng into v_pos_lat, v_pos_lng from public.guard_presence gp where gp.guard_id = e.sender_id;
  end if;

  if e.closed_at is null then
    insert into public.panic_responders (event_id, user_id, company_id, user_name)
    values (p_id, v_uid, e.company_id, coalesce(v_name, 'Compañero'))
    on conflict do nothing;
    get diagnostics v_n = row_count;
    if v_n = 1 then
      select a.id into v_alert from public.alerts a where a.source = 'panic' and a.source_id = p_id limit 1;
      if v_alert is not null then
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name, actor_role, note)
        values (e.company_id, v_alert, e.site_id, e.sender_id, 'peer_coming', v_uid, v_name, 'guard',
                'va en camino (no frena el aviso a supervisor, monitoreo ni administración)');
      end if;
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (e.company_id, v_uid, 'panic_peer_coming', e.sender_id, p_id::text);
    end if;
  elsif not exists (select 1 from public.panic_responders r where r.event_id = p_id and r.user_id = v_uid) then
    return jsonb_build_object('ok', false, 'closed', true, 'message', 'El pánico ya se cerró.');
  end if;

  return jsonb_build_object('ok', true, 'closed', e.closed_at is not null, 'sender_name', e.sender_name,
                            'sender_phone', e.sender_phone, 'post_name', v_post, 'lat', v_pos_lat, 'lng', v_pos_lng);
end $$;
revoke all on function public.panic_coming(uuid) from public, anon;
grant execute on function public.panic_coming(uuid) to authenticated;

-- ---------- 5) Al cerrarse el pánico, se apaga la sirena en todos los teléfonos ----------
create or replace function private.panic_closed_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  begin
    perform net.http_post(
      url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/functions/v1/send-panic-push',
      headers := jsonb_build_object(
        'Content-Type', 'application/json',
        'Authorization', 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0',
        'x-push-ticket', private.push_ticket('send-panic-push', new.id, 'closed')),
      body := jsonb_build_object('event_id', new.id, 'kind', 'closed'),
      timeout_milliseconds := 5000);
  exception when others then
    null; -- cerrar nunca falla por el aviso
  end;
  return null;
end $$;
revoke all on function private.panic_closed_push() from public, anon, authenticated;
drop trigger if exists trg_panic_closed_push on public.panic_events;
create trigger trg_panic_closed_push after update of closed_at on public.panic_events
  for each row when (old.closed_at is null and new.closed_at is not null)
  execute function private.panic_closed_push();
