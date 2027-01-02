-- Pánico en dos tiempos: queda guardado aunque la base esté saturada (PR 6 del plan de arreglos, falla H-06).
-- Contrato: docs/alertas-y-panico.md, "Pánico en dos tiempos". Pruebas: supabase/tests/panico_en_dos_tiempos.sql y
-- supabase/tests/dos_conexiones/panico_con_la_base_ocupada.sh.
--
-- Causa (medida el 23 dic 2026): private.panic_create hacía todo en una sola operación y cualquier espera la deshacía
-- completa. (1) El 96 % del tiempo de un pánico era calcular a qué compañeros del sitio les suena (el estado del turno
-- de cada guarda), dentro del disparador que corre al guardar. (2) El número de caso usa un candado único para todas
-- las empresas, que un reloj lento retiene hasta terminar: el pánico esperaba detrás. (3) El camino del guarda (la llave
-- del teléfono, sin sesión) tiene 3 s de plazo; con sesión, 8 s. En la base real un pánico tarda 0,3 s en promedio y
-- el más largo llegó a 6,4 s.
-- Corrección: el pánico se parte por lo que cuesta y por lo que puede esperar, en DOS TRANSACCIONES.
--   Primer tiempo (la llamada del teléfono; poco trabajo y sin esperar a nadie): guardar el pánico, sonar a la cadena
--   (supervisores, monitoreo y, si toca, administración), anotar la bitácora y crear la alerta. Se confirma y contesta.
--   Segundo tiempo (otra transacción, disparada al confirmar por la misma vía que ya manda los avisos: pg_net):
--   sonar a los compañeros del sitio y, si la numeración estaba ocupada, poner el número de caso. Nada de lo que le
--   pase puede deshacer ni atrasar el primero. Si el disparo no llega, lo terminan el reloj panic-finish y el
--   reintento del teléfono (que solo vuelve a disparar; nunca trabaja).
-- No cambia la firma de ninguna función que usan las apps instaladas.

-- ───────────────────────── 1. Lo que le falta a un pánico ─────────────────────────
-- Una fila por pánico mientras su segundo tiempo no termine. Se borra al terminar: una tabla vacía es lo normal.
create table if not exists private.panic_todo (
  event_id uuid primary key references public.panic_events(id) on delete cascade,
  created_at timestamptz not null default now(),
  peers_at timestamptz,          -- cuándo sonó a los compañeros (vacío = falta)
  tries integer not null default 0,
  last_try_at timestamptz,
  last_error text
);
revoke all on private.panic_todo from public, anon, authenticated;

-- ───────────────────────── 2. El número de caso no detiene a un pánico ─────────────────────────
-- Misma dueña, mismo candado y mismo contador. Lo nuevo: con p_wait = false no espera; si otro tiene el candado
-- devuelve vacío y el número se pone después.
drop function if exists private.next_case_no(uuid);
create or replace function private.next_case_no(p_company uuid, p_wait boolean default true) returns integer
language plpgsql security definer set search_path = ''
as $$
declare v int;
begin
  if coalesce(p_wait, true) then
    perform pg_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0));
  elsif not pg_try_advisory_xact_lock(hashtextextended('saasdag.numeracion_casos', 0)) then
    return null;
  end if;
  insert into public.company_case_counter (company_id, last_no) values (p_company, 1)
  on conflict (company_id) do update set last_no = public.company_case_counter.last_no + 1
  returning last_no into v;
  return v;
end $$;
revoke all on function private.next_case_no(uuid, boolean) from public, anon, authenticated;

-- Igual que antes, salvo que la alerta de un pánico no espera por su número: si la numeración está ocupada nace sin
-- él y lo recibe en el segundo tiempo.
create or replace function private.alert_assign_case_no() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.case_no is null then
    if new.source_id is not null and exists (
         select 1 from public.alerts a where a.source = new.source and a.source_id = new.source_id) then
      return new;
    end if;
    if private.alert_born_case(new) then
      new.case_no := private.next_case_no(new.company_id, new.source <> 'panic');
    end if;
  end if;
  return new;
end $$;

-- ───────────────────────── 3. A quién le suena: la cadena y los compañeros, por separado ─────────────────────────
-- La misma regla de siempre. Lo nuevo es p_part: 'todos' (como antes), 'cadena' (sin los compañeros: no calcula el
-- turno de cada guarda del sitio) o 'companeros' (solo los que no están ya en la cadena).
drop function if exists private.panic_audience(uuid, text);
create or replace function private.panic_audience(p_event uuid, p_reason text, p_part text default 'todos')
returns table(user_id uuid, peer boolean)
language sql stable security definer set search_path = ''
as $$
  with e as (select * from public.panic_events where id = p_event),
  picked as (
    select ss.supervisor_id as id, false as peer
      from e join public.supervisor_sites ss on ss.site_id = e.site_id
      join public.profiles p on p.id = ss.supervisor_id and (p.active or p_reason = 'closed')
     where p_reason <> 'escalate'
    union all
    select p.id, false
      from e join public.profiles p on p.company_id = e.company_id and p.role = 'supervisor'
                                   and (p.active or p_reason = 'closed')
     where e.site_id is null and p_reason <> 'escalate'
    union all
    select m.user_id, false from e cross join lateral public.panic_monitor_ids(e.company_id) m
     where p_reason in ('first', 'repeat', 'reopen')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role::text = 'monitoreo'
     where p_reason in ('attended', 'closed') and (p.active or p_reason = 'closed')
    union all
    select p.id, false from e join public.profiles p on p.company_id = e.company_id and p.role = 'company_admin'
     where (p.active or p_reason = 'closed')
       and (p_reason in ('escalate', 'reopen', 'closed') or e.escalated_at is not null)
    union all
    select pp.user_id, true from e cross join lateral public.panic_peer_ids(e.id) pp
     where p_reason <> 'escalate' and p_part is distinct from 'cadena'
    union all
    select r.user_id, true from e join public.panic_responders r on r.event_id = e.id
     where p_reason in ('attended', 'closed') and e.sender_role = 'guard' and p_part is distinct from 'cadena'
  )
  select k.id, bool_and(k.peer)
    from picked k, e
   where k.id <> e.sender_id and (p_reason <> 'attended' or k.id is distinct from e.attended_by)
   group by k.id
  having p_part is distinct from 'companeros' or bool_and(k.peer)
$$;
revoke all on function private.panic_audience(uuid, text, text) from public, anon, authenticated;

create or replace function private.panic_ring(p_event uuid, p_reason text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  e public.panic_events%rowtype;
  v_site text;
  v_post text := '';
  v_lat double precision;
  v_lng double precision;
  v_at timestamptz;
  v_n int;
  v_key text;
  v_kind text;
  v_title text;
  v_body text;
  v_base jsonb;
  v_peer jsonb := '{}'::jsonb;
  v_ttl interval;
  v_sent int := 0;
  r record;
begin
  if p_reason not in ('first', 'peers', 'escalate', 'repeat', 'reopen', 'attended', 'closed') then
    raise exception 'motivo desconocido: %', p_reason;
  end if;
  select * into e from public.panic_events where id = p_event;
  if e.id is null then return 0; end if;
  if p_reason in ('first', 'peers', 'escalate', 'repeat', 'reopen') and (e.closed_at is not null or e.attended_at is not null) then return 0; end if;
  if p_reason = 'attended' and e.attended_by is null then return 0; end if;
  if p_reason = 'closed' and e.closed_at is null then return 0; end if;

  -- Primera ola: si ningún supervisor ni monitoreo tiene dónde recibir, o la empresa exige monitoreo y nadie
  -- está de turno, la administración entra desde el primer segundo.
  if p_reason in ('first', 'repeat') and e.escalated_at is null
     and (not exists (select 1 from private.panic_audience(e.id, 'first', 'cadena') a where private.can_hear(a.user_id))
          or (coalesce((select c.monitoring_required from public.companies c where c.id = e.company_id), false)
              and not exists (select 1 from public.panic_monitor_ids(e.company_id) m where m.on_duty))) then
    update public.panic_events set escalated_at = now() where id = e.id and escalated_at is null
    returning escalated_at into e.escalated_at;
  end if;

  select s.name into v_site from public.sites s where s.id = e.site_id;
  if e.site_id is null then v_site := 'En ruta'; end if;
  if p_reason in ('first', 'repeat', 'reopen') then
    v_n := private.ring_mark(e.id);
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ' · ' || coalesce(v_site, 'Sitio');
    v_body := case p_reason when 'first' then 'Presionó el botón de pánico. Abra la app.'
                            when 'reopen' then 'La ayuda no marcó llegada. Vuelve a sonar.'
                            else 'Sigue sin atender. Abra la app.' end;
  elsif p_reason = 'peers' then
    -- Los compañeros de la primera ola: la misma sirena y el mismo número de vez que ya sonó a la cadena (no cuenta
    -- como una vez más). Si la cadena todavía no sonó, no hay nada que completar.
    select g.ring_count into v_n from private.alarm_rings g where g.subject_id = e.id;
    if v_n is null then return 0; end if;
    v_key := 'panic:' || e.id::text || ':' || v_n;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ' · ' || coalesce(v_site, 'Sitio');
    v_body := 'Presionó el botón de pánico. Abra la app.';
  elsif p_reason = 'escalate' then
    v_n := coalesce((select g.ring_count from private.alarm_rings g where g.subject_id = e.id), 0);
    v_key := 'panic_esc:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic';
    v_ttl := interval '15 minutes';
    v_title := '🚨 ' || private.panic_title(e) || ', sin atender · ' || coalesce(v_site, 'Sitio');
    v_body := 'Nadie lo atendió en 2 minutos. Abra la app.';
  elsif p_reason = 'attended' then
    v_key := 'panic_att:' || e.id::text || ':' || e.reopen_count;
    v_kind := 'panic_attended';
    v_ttl := interval '1 hour';
    v_title := 'Pánico atendido';
    v_body := coalesce(e.attended_name, 'Otra persona') || ' lo está atendiendo.';
  else
    v_key := 'panic_closed:' || e.id::text;
    v_kind := 'panic_closed';
    v_ttl := interval '1 hour';
    v_title := 'Pánico cerrado';
    v_body := '';
  end if;

  v_base := case v_kind
    when 'panic' then jsonb_build_object('event_id', e.id, 'site_id', e.site_id, 'ring', v_n,
                        'sender_name', coalesce(e.sender_name, 'Alguien'), 'site_name', coalesce(v_site, 'Sitio'),
                        'sender_phone', coalesce(e.sender_phone, ''))
    when 'panic_attended' then jsonb_build_object('event_id', e.id, 'attended_name', coalesce(e.attended_name, 'Otra persona'))
    else jsonb_build_object('event_id', e.id) end;

  -- Compañeros: puesto de quien lo activó y su última ubicación (la del pánico o, sin GPS, la del último latido).
  if v_kind = 'panic' and e.sender_role = 'guard' then
    select coalesce(po.name, '') into v_post from public.site_posts po where po.id = e.post_id;
    v_lat := e.lat; v_lng := e.lng; v_at := e.happened_at;
    if v_lat is null or v_lng is null then
      select gp.lat, gp.lng, gp.happened_at into v_lat, v_lng, v_at
        from public.guard_presence gp where gp.guard_id = e.sender_id and gp.lat is not null and gp.lng is not null;
    end if;
    v_peer := jsonb_build_object('peer', '1', 'post_name', coalesce(v_post, ''),
                                 'lat', coalesce(v_lat::text, ''), 'lng', coalesce(v_lng::text, ''),
                                 'pos_at', coalesce(to_jsonb(v_at) #>> '{}', ''));
  end if;

  -- Atendido o cerrado: la sirena que todavía no se entregó ya no debe salir (un reintento la encendería en un
  -- teléfono después del "atendido" y nada la apagaría). Se da por vencida y queda dicho por qué.
  if p_reason in ('attended', 'closed') then
    update public.push_outbox o
       set expires_at = now(), last_error = 'ya no hizo falta: se atendió antes de entregarlo'
     where o.subject_id = e.id and o.kind = 'panic' and o.sent_at is null and o.web_heard_at is null
       and o.expires_at > now();
  end if;

  -- Primera ola en dos tiempos: 'first' = la cadena (supervisores, monitoreo y, si ya subió, la administración);
  -- 'peers' = los compañeros del sitio, que es lo caro de calcular. Las demás veces suena a todos juntos.
  for r in select * from private.panic_audience(e.id, case p_reason when 'peers' then 'first' else p_reason end,
                                                case p_reason when 'first' then 'cadena' when 'peers' then 'companeros'
                                                              else 'todos' end) loop
    perform private.push_enqueue(r.user_id, e.company_id, v_kind, v_title, v_body, v_key || ':' || r.user_id::text,
      case when r.peer then v_base || v_peer else v_base end, v_ttl);
    v_sent := v_sent + 1;
  end loop;
  if p_reason = 'first' then
    update public.panic_events set push_sent_at = now() where id = e.id and push_sent_at is null;
  end if;
  return v_sent;
end $$;

revoke all on function private.panic_ring(uuid, text) from public, anon, authenticated;

-- ───────────────────────── 3b. El boleto de un aviso no espera a nadie ─────────────────────────
-- Cada aviso (también los del primer tiempo del pánico) pide un boleto, y pedirlo limpia de paso los boletos vencidos.
-- Si otra transacción abierta ya los estaba borrando, esa limpieza la esperaba: un pánico podía quedarse ahí hasta
-- agotar su plazo y no guardarse (revisión del PR 222, G1; ya pasaba antes). La limpieza ahora se salta lo que otro
-- tiene tomado: no es urgente y el siguiente aviso la repite. Lo demás es idéntico (20261205210000).
create or replace function private.push_ticket(p_fn text, p_event uuid, p_kind text) returns text
language plpgsql security definer set search_path = ''
as $$
declare v_token uuid;
begin
  delete from private.push_tickets
   where token in (select k.token from private.push_tickets k
                    where k.created_at < now() - interval '30 minutes' for update skip locked);
  insert into private.push_tickets (fn, event_id, kind) values (p_fn, p_event, p_kind) returning token into v_token;
  return v_token::text;
end $$;
revoke all on function private.push_ticket(text, uuid, text) from public, anon, authenticated;

-- ───────────────────────── 4. El segundo tiempo ─────────────────────────
-- Corre SIEMPRE en otra transacción que la que guardó el pánico: la dispara private.panic_finish_kick al confirmar
-- (misma vía que ya manda los avisos después de confirmar) y, de respaldo, el reloj panic-finish.
-- Única que termina un pánico a medias. Cada paso es seguro de repetir y uno que falla no deshace a los otros.
--   p_step 'avisos': la primera ola si nunca salió (lo que ya reintentaba panic_admin_tick) y los compañeros del sitio.
--   p_step 'numero': el número de caso, si la alerta nació sin él. Va de último para retener la numeración lo mínimo.
--   p_step 'todo'  : los dos, en ese orden.
--   p_wait = false : no espera ni por la alerta ni por la numeración (el disparo: así los compañeros no suenan más
--                    tarde por culpa de un candado; el número se lo pone el reloj, que sí espera).
-- Devuelve true si ya no le falta nada.
create or replace function private.panic_finish(p_id uuid, p_step text default 'todo', p_wait boolean default true)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  t private.panic_todo%rowtype;
  e public.panic_events%rowtype;
  a public.alerts%rowtype;
  v_no integer;
  v_err text;
  v_numbered boolean;
begin
  -- Si otra llamada lo está terminando en este momento, no se hace dos veces.
  select * into t from private.panic_todo where event_id = p_id for update skip locked;
  if not found then
    return not exists (select 1 from private.panic_todo where event_id = p_id);
  end if;
  select * into e from public.panic_events where id = p_id;

  if p_step in ('todo', 'avisos') then
    -- Atendido o cerrado: ya no hay a quién hacerle sonar la primera ola.
    if e.closed_at is null and e.attended_at is null then
      if e.push_sent_at is null then
        -- La cadena nunca sonó (falló al guardar). También lo reintenta panic_admin_tick: se toma la fila del pánico
        -- y se vuelve a mirar, para que no suene dos veces si los dos relojes coinciden.
        begin
          select * into e from public.panic_events where id = p_id for update;
          if e.push_sent_at is null and e.closed_at is null and e.attended_at is null then
            perform private.panic_ring(p_id, 'first');
          end if;
        exception when others then
          v_err := 'aviso a la cadena: ' || sqlerrm;
        end;
      end if;
      if t.peers_at is null and v_err is null then
        begin
          perform private.panic_ring(p_id, 'peers');
          -- Calcular a quién le suena tarda. Si mientras tanto alguien lo atendió o lo cerró, esa sirena llegaría
          -- después del aviso de "ya lo atienden": se deshace solo este paso y se da por hecho.
          if exists (select 1 from public.panic_events x
                      where x.id = p_id and (x.attended_at is not null or x.closed_at is not null)) then
            raise exception 'ya atendido' using errcode = 'PA001';
          end if;
          t.peers_at := now();
        exception
          when sqlstate 'PA001' then
            t.peers_at := now();
          when others then
            v_err := 'aviso a los compañeros: ' || sqlerrm;
        end;
      end if;
    else
      t.peers_at := coalesce(t.peers_at, now());
    end if;
  end if;

  select * into a from public.alerts where source = 'panic' and source_id = p_id;
  v_numbered := not found or a.case_no is not null or not private.alert_born_case(a);
  if p_step in ('todo', 'numero') and not v_numbered then
    -- Orden fijo para no cruzarse con nadie: primero la numeración (lo único por lo que aquí se puede esperar, y solo
    -- con p_wait) y después la alerta, que NUNCA se espera: si alguien la tiene tomada (la está atendiendo o pasando
    -- al administrador, y puede estar esperando la numeración), se deja para la vuelta siguiente. El bloque se deshace
    -- entero si el número no se usa, para no gastar uno ni retener la numeración.
    begin
      v_no := private.next_case_no(a.company_id, p_wait);
      if v_no is null then
        raise exception 'la numeración está ocupada' using errcode = 'PA002';
      end if;
      select * into a from public.alerts where id = a.id for update skip locked;
      if not found then
        raise exception 'la alerta está ocupada' using errcode = 'PA002';
      elsif a.case_no is not null then
        raise exception 'ya tiene número' using errcode = 'PA003';
      end if;
      update public.alerts set case_no = v_no where id = a.id;
      v_numbered := true;
    exception
      when sqlstate 'PA003' then
        v_numbered := true;
      when others then
        v_err := coalesce(v_err, 'número de caso: ' || sqlerrm);
    end;
  end if;

  if t.peers_at is not null and v_numbered and v_err is null then
    delete from private.panic_todo where event_id = p_id;
    return true;
  end if;
  if v_err is null then
    -- Solo se pidió una parte y salió bien: se anota y la otra parte queda para su turno.
    update private.panic_todo set peers_at = t.peers_at where event_id = p_id;
    return false;
  end if;
  update private.panic_todo
     set peers_at = t.peers_at, tries = tries + 1, last_try_at = now(), last_error = left(v_err, 300)
   where event_id = p_id;
  -- Un pánico a medias no se queda callado: pasado un minuto aparece en la lista de fallos del servidor.
  if t.created_at < now() - interval '1 minute' then
    perform private.server_error('panico_a_medias', 'Un pánico lleva más de un minuto sin terminar de registrarse: ' || v_err);
  end if;
  return false;
end $$;
revoke all on function private.panic_finish(uuid, text, boolean) from public, anon, authenticated;

-- Dispara el segundo tiempo en OTRA transacción: pg_net solo hace la llamada cuando esta transacción ya se confirmó,
-- así que el primer tiempo ni lo espera ni se deshace por él. Misma vía y mismo candado de boleto de un solo uso que
-- los avisos (private.push_call). p_retry: lo pide un reintento del teléfono; solo vuelve a disparar si al pánico le
-- falta algo desde hace más de 5 s (no lee con candado: el reintento contesta al instante).
create or replace function private.panic_finish_kick(p_id uuid, p_retry boolean default false)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_auth text := 'Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InRramdhdnFtaXlpbmhudnZja3ZvIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTQ0MjQwODcsImV4cCI6MjExMDAwMDA4N30.5p8nu_MUkd73CyRmQYFqUs8PJTcznzICPehpo8PIAf0';
begin
  if p_retry and not exists (select 1 from private.panic_todo
                              where event_id = p_id and created_at < now() - interval '5 seconds') then
    return;
  end if;
  perform net.http_post(
    url := 'https://tkjgavqmiyinhnvvckvo.supabase.co/rest/v1/rpc/panic_finish_call',
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', v_auth,
                                  'apikey', substr(v_auth, 8)),
    body := jsonb_build_object('p_ticket', private.push_ticket('panic-finish', p_id, 'one'), 'p_event', p_id),
    timeout_milliseconds := 8000);
exception when others then
  null;  -- lo que falta queda anotado en panic_todo y lo termina el reloj panic-finish
end $$;
revoke all on function private.panic_finish_kick(uuid, boolean) from public, anon, authenticated;

-- La puerta que recibe ese disparo. Sin sesión: la protege el boleto de un solo uso, que solo la base puede crear.
-- Con el boleto malo no hace nada. Tiene su propio plazo y no espera por la numeración ni por la alerta.
create or replace function public.panic_finish_call(p_ticket uuid, p_event uuid)
returns boolean
language plpgsql security definer set search_path = '' set statement_timeout = '8s' set lock_timeout = '2s'
as $$
begin
  if p_ticket is null or p_event is null
     or not public.push_ticket_use(p_ticket, 'panic-finish', p_event, 'one') then
    return false;
  end if;
  return private.panic_finish(p_event, 'todo', false);
exception when others then
  perform private.server_error('panic_finish_call', sqlerrm);
  return false;
end $$;
revoke all on function public.panic_finish_call(uuid, uuid) from public, authenticated;
grant execute on function public.panic_finish_call(uuid, uuid) to anon;

-- El reloj de respaldo: termina lo que el disparo no terminó. Dos pasadas, para que ningún pánico retenga la
-- numeración (candado único de todas las empresas) ni una alerta mientras se calcula a quién le suena otro:
-- primero los avisos de todos; al final, los números, que son instantáneos. Empieza por los que llevan más sin
-- intentarse. Con la tabla vacía no hace nada.
create or replace function private.panic_finish_tick()
returns integer
language plpgsql security definer set search_path = '' set lock_timeout = '3s'
as $$
declare
  v_ids uuid[];
  v_id uuid;
  v_wait boolean := true;
  n integer := 0;
begin
  select coalesce(array_agg(event_id), '{}') into v_ids
    from (select event_id from private.panic_todo order by last_try_at nulls first, created_at limit 20) q;
  foreach v_id in array v_ids loop
    begin
      perform private.panic_finish(v_id, 'avisos');
    exception when others then
      perform private.server_error('panic_finish_tick', sqlerrm);
    end;
  end loop;
  foreach v_id in array v_ids loop
    begin
      -- Se espera por la numeración (hasta 3 s) una sola vez por vuelta: si sigue ocupada, los demás no esperan.
      if private.panic_finish(v_id, 'numero', v_wait) then
        n := n + 1;
      else
        v_wait := false;
      end if;
    exception when others then
      perform private.server_error('panic_finish_tick', sqlerrm);
    end;
  end loop;
  return n;
end $$;
revoke all on function private.panic_finish_tick() from public, anon, authenticated;

-- ───────────────────────── 5. Crear el pánico ─────────────────────────
-- Sigue siendo la única que inserta en panic_events. Idéntica a la vigente (20261223064300) salvo: anota lo que falta
-- (panic_todo), dispara el segundo tiempo (que corre aparte, cuando esto se confirme) y crea la alerta de última, sin
-- esperar por su número. Aquí no se calcula ni se hace sonar a los compañeros: eso es del segundo tiempo.
-- El aviso a la cadena sale al guardar (disparador trg_panic_push → panic_ring 'first'), como siempre.
create or replace function private.panic_create(p_uid uuid, p_role public.app_role, p_site public.sites, p_post_id uuid,
  p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text,
  p_via text default 'sesion', p_accuracy_m real default null, p_pos_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
  v_route boolean := p_role in ('supervisor', 'company_admin');
  v_company uuid;
  v_site uuid;
  v_site_name text;
  v_has_pos boolean;
  e public.panic_events%rowtype;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;
  if v_route then
    -- En ruta: va por la persona. Si una app anterior mandó un sitio, no cuenta.
    v_company := v_prof.company_id;
    p_post_id := null;
  else
    v_company := p_site.company_id;
    v_site := p_site.id;
    v_site_name := p_site.name;
    if p_post_id is not null and not exists (
         select 1 from public.site_posts p where p.id = p_post_id and p.site_id = v_site) then
      p_post_id := null;
    end if;
  end if;
  if v_company is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  v_has_pos := v_route and p_lat between -90 and 90 and p_lng between -180 and 180;

  -- ── Primer tiempo ──
  -- El mismo pánico puede llegar dos veces a la vez (carril del teléfono y cola de la app, o un reintento que
  -- se cruzó con la respuesta): el segundo no es un error, es "ya estaba".
  insert into public.panic_events (id, company_id, site_id, post_id, sender_id, sender_role, sender_name,
                                   sender_phone, lat, lng, happened_at, offline, late_reason, via,
                                   escalated_at, pos_lat, pos_lng, pos_accuracy_m, pos_at)
  values (p_id, v_company, v_site, p_post_id, p_uid, p_role, v_name, v_prof.phone,
          p_lat, p_lng, private.device_time(p_happened_at), private.is_offline(p_happened_at),
          coalesce(p_late_reason, case when private.is_offline(p_happened_at) then 'atraso' end), coalesce(p_via, 'sesion'),
          case when v_route then now() end,
          case when v_has_pos then p_lat end, case when v_has_pos then p_lng end,
          case when v_has_pos and p_accuracy_m >= 0 then p_accuracy_m end,
          case when v_has_pos then least(coalesce(p_pos_at, private.device_time(p_happened_at)), now()) end)
  on conflict (id) do nothing
  returning id into v_new;
  if v_new is null then
    if exists (select 1 from public.panic_events where id = p_id and sender_id = p_uid) then
      -- Un reintento contesta al instante; si le falta algo, vuelve a disparar el segundo tiempo (aparte).
      perform private.panic_finish_kick(p_id, true);
      return p_id;
    end if;
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  insert into private.panic_todo (event_id) values (p_id) on conflict (event_id) do nothing;
  select * into e from public.panic_events where id = p_id;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_company, p_uid, 'panic_triggered', p_uid,
          p_id::text || case when p_late_reason = 'sesion_cerrada' then ' (llave de pánico, sin sesión)'
                             when p_via = 'llave' then ' (carril propio del teléfono)'
                             when v_route then ' (en ruta)' else '' end);

  -- El segundo tiempo (compañeros y, si hace falta, el número) va en otra transacción, cuando esta se confirme.
  perform private.panic_finish_kick(p_id);

  -- La alerta va de última: su número toma el candado de la numeración (sin esperar; si está ocupado, nace sin
  -- número y se lo pone el segundo tiempo) y así lo retiene solo hasta confirmar, que es enseguida.
  insert into public.alerts (company_id, site_id, post_id, guard_id, source, source_id, severity, title, detail)
  values (v_company, v_site, p_post_id, case when p_role = 'guard' then p_uid end,
          'panic', p_id, 'red', 'PÁNICO',
          case when v_route
               then private.panic_title(e) || ', en ruta (no está en un sitio).'
                    || case when v_has_pos then '' else ' Sin ubicación al apretar.' end
               else v_name || ' presionó el botón de pánico en ' || v_site_name end
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end);
  return p_id;
end $$;
revoke all on function private.panic_create(uuid, public.app_role, public.sites, uuid, uuid, double precision,
  double precision, timestamptz, text, text, real, timestamptz) from public, anon, authenticated;

-- ───────────────────────── 6. Las puertas: un reintento contesta al instante ─────────────────────────
-- Las tres son idénticas a las vigentes (20261223064300 y 20261221224300) salvo una línea: cuando el pánico ya
-- estaba (reintento del teléfono) contestan "ya estaba" sin trabajar; si a ese pánico le falta algo desde hace más
-- de 5 s, vuelven a disparar su segundo tiempo (aparte). El teléfono corta la lectura a los 6 s: aquí no se espera nada.
create or replace function public.trigger_panic(p_id uuid, p_site_id uuid, p_post_id uuid default null,
  p_lat double precision default null, p_lng double precision default null, p_happened_at timestamptz default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    perform private.panic_finish_kick(p_id, true);
    return p_id;
  end if;
  if v_role = 'guard' then
    -- El pánico no se rechaza por el sitio: si el elegido no es suyo (o no eligió), va al que dice la regla.
    select * into v_site from public.sites where id = private.panic_site_for(v_uid, p_site_id);
    if not found then
      raise exception 'Usted no tiene ningún sitio asignado: llame a su supervisor.' using errcode = '22023';
    end if;
  elsif v_role in ('supervisor', 'company_admin') then
    v_site := null;
    p_post_id := null;
  else
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.panic_create(v_uid, v_role, v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, null, 'sesion');
end $$;

create or replace function public.panic_route(p_id uuid, p_lat double precision default null,
  p_lng double precision default null, p_accuracy_m real default null, p_pos_at timestamptz default null,
  p_happened_at timestamptz default null, p_track_key text default null)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_old public.panic_events%rowtype;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if v_role is null or v_role not in ('supervisor', 'company_admin') then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found and v_old.sender_id is distinct from v_uid then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if not found then
    perform private.panic_create(v_uid, v_role, null::public.sites, null, p_id, p_lat, p_lng, p_happened_at, null,
                                 'sesion', p_accuracy_m, p_pos_at);
  else
    perform private.panic_finish_kick(p_id, true);
  end if;
  if length(coalesce(p_track_key, '')) >= 16 then
    insert into private.panic_track_keys (event_id, key_hash)
    values (p_id, encode(extensions.digest(p_track_key, 'sha256'), 'hex'))
    on conflict (event_id) do nothing;
  end if;
  return p_id;
end $$;

create or replace function private.panic_by_ticket(p_ticket text, p_id uuid, p_site_id uuid, p_post_id uuid,
  p_lat double precision, p_lng double precision, p_happened_at timestamptz, p_late_reason text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
  g public.profiles%rowtype;
  v_site public.sites%rowtype;
  v_old public.panic_events%rowtype;
begin
  if p_id is null or coalesce(p_ticket, '') = '' then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_old from public.panic_events where id = p_id;
  if found then
    if v_old.sender_id is distinct from t.guard_id then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    perform private.panic_finish_kick(p_id, true);
    return p_id;
  end if;
  select p.* into g from public.profiles p join public.companies c on c.id = p.company_id and c.active
   where p.id = t.guard_id and p.role = 'guard';
  -- Cuenta desactivada: rechazado siempre (Isaac, 2026-12-18).
  if not found or not g.active then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = private.panic_site_for(g.id, p_site_id) and company_id = g.company_id;
  if not found then
    raise exception 'Usted no tiene ningún sitio asignado: llame a su supervisor.' using errcode = '22023';
  end if;
  -- Tope contra una llave robada: 5 pánicos con llave en 10 min.
  perform pg_advisory_xact_lock(hashtext('panic-ticket:' || g.id::text));
  if (select count(*) from public.panic_events e
       where e.sender_id = g.id and (e.via = 'llave' or e.late_reason = 'sesion_cerrada')
         and e.created_at > now() - interval '10 minutes') >= 5 then
    raise exception 'demasiados pánicos seguidos sin sesión' using errcode = '42501';
  end if;
  update private.panic_tickets set last_used_at = now() where token_hash = t.token_hash;
  return private.panic_create(g.id, 'guard', v_site, p_post_id, p_id, p_lat, p_lng, p_happened_at, p_late_reason, 'llave');
end $$;

-- ───────────────────────── 7. El pánico con la llave del teléfono tiene el mismo plazo que con sesión ─────────────────────────
-- Las llamadas sin sesión tienen 3 s de plazo en la base; las de sesión, 8 s. El camino principal del guarda es sin
-- sesión (la llave del teléfono), así que su pánico tenía menos de la mitad del plazo. La API de Supabase aplica el
-- plazo que la función declara (https://supabase.com/docs/guides/database/postgres/timeouts, "Function level").
alter function public.panic_lane(text, uuid, uuid, uuid, double precision, double precision, timestamptz, boolean)
  set statement_timeout = '8s';
alter function public.trigger_panic_ticket(text, uuid, uuid, uuid, double precision, double precision, timestamptz)
  set statement_timeout = '8s';

-- ───────────────────────── 8. El reloj ─────────────────────────
-- Respaldo del disparo. Cada 20 s (no coincide con los de 30 ni con los de 51 a 59 s). Con la tabla vacía es una lectura.
do $mig$
begin
  if exists (select 1 from cron.job where jobname = 'panic-finish') then
    perform cron.unschedule('panic-finish');
  end if;
  perform cron.schedule('panic-finish', '20 seconds', 'select private.panic_finish_tick()');
end $mig$;
