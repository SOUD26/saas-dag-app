-- La causa terminó: la escalera se congela, se le pregunta al guarda y el teléfono pone su dato (2026-12-21).
--
-- Falla real (Seguridad Guatemala, caso #324): "Sin señales del guarda" salió a las 4:44 PM, el teléfono volvió a las
-- 4:57 PM y a las 5:00 PM la escalera la pasó sola al administrador y a monitoreo, con número de caso. A las 5:03 PM
-- el sistema la cerró como "Justificada".
-- Causa: dos relojes que no se hablaban. `presence_check` sabía que la señal volvió pero esperaba 3 latidos para
-- cerrar; `case_escalate_tick` solo preguntaba "¿alguien respondió?", nunca "¿la causa sigue?". Ninguna función era
-- dueña de "la causa terminó".
--
-- Qué cambia:
--   1. UNA dueña de "la causa terminó": `private.alert_cause_end` lo anota (columnas `alerts.cause_from`,
--      `cause_ended_at`, `cause_hold`) y `private.alert_cause_over` lo lee. La escalera (`case_escalate_tick`,
--      `alert_escalate_unreachable`) y el estado (`private.alert_status` → `volvio_sola`, gris, no cuenta ni suena)
--      le preguntan a ella. Solo esas funciones tocan esas columnas (lo vigila `una_regla_un_dueno.sql`, R6).
--   2. "Sin señales": al volver el teléfono se le pregunta al guarda "¿Qué pasó?" (aviso + pantalla). Tiene
--      `private.return_answer_minutes()` (10) para responder; si no responde, la escalera se descongela y suena a
--      quien toca como "el guarda no responde" (que el teléfono vuelva no prueba que el guarda esté bien).
--   3. El teléfono manda su propio dato con el latido (`p_power`): apagado a mano, sin batería, apagado brusco, sin
--      internet, modo avión o app cerrada, con la batería que tenía. Se guarda en `guard_beats.power`.
--   4. Lo que dijo el guarda se compara con lo que registró el teléfono (`private.return_check`). El dato del teléfono
--      NUNCA exonera solo: solo "coincide" (los dos dicen lo mismo y el motivo cubre TODO el corte) se cierra sola.
--      "Revisar" (no cuadra) y "sin comprobar" (falta el dato, o el teléfono no prueba quién lo hizo) = caso con número.
--   5. Se repite (`private.return_repeat_count()` veces en `private.return_repeat_days()` días): esa y TODAS las que
--      sigan quedan en un caso; si el caso "se repite" sigue abierto se suman a él, y si ya se cerró se abre otro.
--   6. Lo que ya subió al administrador (a mano o por reloj) o quedó para revisar nunca se congela ni lo cierra el
--      sistema: solo una persona (`private.alert_needs_person`). Datos apagados a mano se ven igual que falta de
--      cobertura, así que ni siquiera "coincide" lo cierra. Al guarda se le pregunta igual. Si la causa vuelve la misma alerta se reactiva y suena.
--   7. Ningún reloj sube una alerta cuya causa terminó: lo cumple la dueña de subir (`alert_auto_escalate`) y los dos
--      relojes que suben por su cuenta (`attend_tick`, `cover_arrival_tick`). Lo vigila R6.
--   8. "Guarda sin ubicación" y "Guarda fuera del puesto" siguen cerrándose solas al terminar la causa, ahora por el
--      mismo camino (queda anotado desde cuándo y hasta cuándo).
-- APK viejo (nunca ha mandado `p_power`): no se le puede preguntar; se congela igual y se cierra sola cuando el teléfono
-- reporta con regularidad, como antes.
-- No toca el pánico ni Condominios. "Sin señales · teléfono" (app cerrada, PR 184) sigue igual.

-- ---------- 1. Datos ----------
alter table public.alerts
  add column if not exists cause_from timestamptz,
  add column if not exists cause_ended_at timestamptz,
  add column if not exists cause_hold boolean not null default false;
comment on column public.alerts.cause_ended_at is 'Cuándo terminó sola la causa de la alerta (volvió la señal, etc.). Solo la escribe private.alert_cause_end.';
comment on column public.alerts.cause_hold is 'La escalera está congelada porque la causa terminó. Se lee con private.alert_cause_over.';

alter table public.guard_beats add column if not exists power jsonb;
comment on column public.guard_beats.power is 'Lo que el teléfono registró de su último corte (motivo, desde cuándo, batería). Nulo = app anterior.';

create table if not exists public.alert_returns (
  id uuid primary key default gen_random_uuid(),
  alert_id uuid not null references public.alerts(id) on delete cascade,
  company_id uuid not null references public.companies(id) on delete cascade,
  site_id uuid references public.sites(id) on delete set null,
  guard_id uuid references public.profiles(id) on delete set null,
  kind text not null,
  from_at timestamptz not null,
  to_at timestamptz not null,
  created_at timestamptz not null default now(),
  superseded_at timestamptz,            -- la causa volvió antes de cerrarse: este regreso ya no vale
  can_ask boolean not null default false,
  asked_at timestamptz,
  ask_until timestamptz,
  thawed_at timestamptz,                -- no respondió a tiempo: la escalera siguió
  guard_reason text check (guard_reason in ('apagado', 'sin_bateria', 'sin_cobertura', 'otro')),
  guard_note text,
  guard_answered_at timestamptz,
  phone_reason text check (phone_reason in ('apagado_a_mano', 'sin_bateria', 'apagado_brusco', 'sin_internet', 'modo_avion', 'app_cerrada')),
  phone_from timestamptz,
  phone_to timestamptz,                 -- hasta cuándo vale ese motivo (p. ej. cuándo encendió); nulo = hasta que volvió
  phone_battery int,
  phone_fails int,
  phone_model text,
  phone_android text,
  phone_build text,
  phone_at timestamptz,
  verdict text check (verdict in ('coincide', 'revisar', 'sin_comprobar', 'repetido', 'sin_pregunta')),
  verdict_note text,
  repeat_n int,
  settled_at timestamptz
);
create unique index if not exists alert_returns_current_uidx on public.alert_returns (alert_id) where superseded_at is null;
create index if not exists alert_returns_guard_idx on public.alert_returns (guard_id, to_at desc);
alter table public.alert_returns enable row level security;
revoke all on public.alert_returns from anon, authenticated;
comment on table public.alert_returns is 'Alertas cuya causa terminó sola: lo que dijo el guarda, lo que registró el teléfono y el resultado. Se lee con alert_return_info.';

-- ---------- 2. Tiempos y textos (un solo lugar cada uno) ----------
create or replace function private.return_answer_minutes() returns int
language sql immutable set search_path = '' as $$ select 10 $$;
create or replace function private.return_repeat_count() returns int
language sql immutable set search_path = '' as $$ select 3 $$;
create or replace function private.return_repeat_days() returns int
language sql immutable set search_path = '' as $$ select 7 $$;
-- Cuánto puede faltar entre el corte y el motivo del teléfono, en cada punta (dos latidos de 3 min).
create or replace function private.return_slack() returns interval
language sql immutable set search_path = '' as $$ select interval '6 minutes' $$;

-- Cómo se le dice a cada motivo (del guarda y del teléfono). La pantalla muestra estos textos, no los suyos.
create or replace function private.return_label(p_reason text) returns text
language sql immutable set search_path = '' as $$
  select case p_reason
    when 'apagado' then 'se apagó el teléfono'
    when 'sin_bateria' then 'se quedó sin batería'
    when 'sin_cobertura' then 'no había señal o internet'
    when 'otro' then 'otro motivo'
    when 'apagado_a_mano' then 'apagado o reiniciado a mano'
    when 'apagado_brusco' then 'apagado de golpe, sin aviso (batería agotada, trabado o forzado)'
    when 'sin_internet' then 'encendido pero sin internet (cobertura, o datos apagados)'
    when 'modo_avion' then 'encendido con el modo avión puesto'
    when 'app_cerrada' then 'la app se cerró con el teléfono encendido (no se sabe quién la cerró)'
  end
$$;

-- "sin señal de 4:38 PM a 4:57 PM (19 min)"
create or replace function private.return_span(p_company uuid, p_kind text, p_from timestamptz, p_to timestamptz) returns text
language sql stable security definer set search_path = '' as $$
  select case p_kind when 'sin_ubicacion' then 'sin ubicación' when 'fuera_del_puesto' then 'fuera del puesto' else 'sin señal' end
         || ' de ' || private.hora(p_company, p_from) || ' a ' || private.hora(p_company, p_to)
         || ' (' || private.elapsed_text(greatest(p_to - p_from, interval '0')) || ')'
$$;

-- UNA regla para comparar lo que dijo el guarda con lo que registró el teléfono. El teléfono nunca exonera solo:
--   revisar        no cuadra, el guarda escribió otro motivo, o el motivo del teléfono no cubre todo el corte.
--   sin_comprobar  no hay dato, o el dato no prueba nada (la app se cerró, o el teléfono se reinició sin avisar: las dos
--                  cosas se pueden provocar).
--   coincide       los dos dicen lo mismo, y ese motivo empezó y terminó con el corte.
create or replace function private.return_check(p_guard text, p_phone text, p_battery int,
  p_from timestamptz, p_to timestamptz, p_phone_from timestamptz, p_phone_to timestamptz) returns text
language sql immutable set search_path = '' as $$
  select case
    when p_guard is null then null
    when p_guard = 'otro' then 'revisar'
    when p_phone is null then 'sin_comprobar'
    when p_guard = 'apagado' and p_phone not in ('apagado_a_mano', 'apagado_brusco', 'sin_bateria') then 'revisar'
    when p_guard = 'sin_bateria' and p_phone <> 'sin_bateria'
         and not (p_phone = 'apagado_brusco' and coalesce(p_battery, 100) <= 15) then 'revisar'
    when p_guard = 'sin_cobertura' and p_phone not in ('sin_internet', 'app_cerrada') then 'revisar'
    when p_phone in ('app_cerrada', 'apagado_brusco') then 'sin_comprobar'
    -- Que haya estado apagado (o sin internet) un minuto no explica un corte de una hora.
    when p_phone_from is null or p_phone_from > p_from + private.return_slack() then 'revisar'
    when p_phone_to is null and p_phone <> 'sin_internet' then 'revisar'
    when p_phone_to < p_to - private.return_slack() then 'revisar'
    else 'coincide'
  end
$$;

-- Lo que el teléfono manda en `p_power`, ya limpio. Nulo = no mandó nada (app anterior). '{"v":1}' = sin nada que contar.
create or replace function private.power_clean(p jsonb, p_at timestamptz) returns jsonb
language plpgsql immutable set search_path = '' as $$
declare
  v_reason text;
  v_from timestamptz;
  v_to timestamptz;
  o jsonb := jsonb_build_object('v', 1);
begin
  if p is null or jsonb_typeof(p) <> 'object' then return null; end if;
  v_reason := p ->> 'reason';
  if v_reason is null or v_reason not in ('apagado_a_mano', 'sin_bateria', 'apagado_brusco', 'sin_internet', 'modo_avion', 'app_cerrada') then
    return o;
  end if;
  begin
    v_from := (p ->> 'from')::timestamptz;
  exception when others then
    v_from := null;
  end;
  -- Solo vale un corte anterior a este latido y de las últimas 24 h.
  if v_from is null or v_from >= p_at or v_from < p_at - interval '24 hours' then return o; end if;
  o := o || jsonb_build_object('reason', v_reason, 'from', v_from);
  begin
    v_to := (p ->> 'to')::timestamptz;
  exception when others then
    v_to := null;
  end;
  if v_to >= v_from and v_to <= p_at then o := o || jsonb_build_object('to', v_to); end if;
  if (p ->> 'battery') ~ '^[0-9]{1,3}$' and (p ->> 'battery')::int <= 100 then
    o := o || jsonb_build_object('battery', (p ->> 'battery')::int);
  end if;
  if (p ->> 'fails') ~ '^[0-9]{1,5}$' then
    o := o || jsonb_build_object('fails', (p ->> 'fails')::int);
  end if;
  return o;
end $$;

-- ¿El teléfono volvió a reportar con regularidad? (3 latidos en 12 min, seguidos desde que terminó el último hueco).
-- Texto movido tal cual desde presence_check (#28/M16): hueco = más que el tiempo del sitio y nunca menos de 6 min.
create or replace function private.beats_steady(p_guard uuid, p_orange_s int) returns boolean
language sql stable security definer set search_path = '' as $$
  with b as (
    select b.received_at, lag(b.received_at) over (order by b.received_at) as prev
      from public.guard_beats b
     where b.guard_id = p_guard and b.received_at > now() - interval '2 hours')
  select count(*) >= 3 from b
   where b.received_at > now() - interval '12 minutes'
     and b.received_at >= coalesce((select max(x.received_at) from b x
                                     where x.prev is null
                                        or x.received_at - x.prev >= make_interval(secs => greatest(p_orange_s, 360))),
                                   '-infinity'::timestamptz)
$$;

-- ---------- 3. La regla: "la causa terminó" ----------
-- Lectura (única): la causa terminó y por eso la escalera está congelada. Lo que ya subió al administrador, a mano o
-- por reloj, nunca está congelado: sigue contando hasta que alguien lo cierre.
create or replace function private.alert_cause_over(a public.alerts) returns boolean
language sql immutable set search_path = '' as $$
  select a.cause_ended_at is not null and a.cause_hold
         and a.case_state <> 'escalated'
$$;

-- ¿Esta alerta la tiene que cerrar una persona? Ya subió al administrador (a mano o por reloj), o un regreso anterior
-- quedó para revisar. El sistema no la congela ni la cierra, aunque la causa vuelva a terminar.
create or replace function private.alert_needs_person(p_alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.alerts a
                  where a.id = p_alert and a.case_state = 'escalated')
      or exists (select 1 from public.alert_returns r
                  where r.alert_id = p_alert and r.verdict in ('revisar', 'sin_comprobar', 'repetido'))
$$;

-- Escritura (única): anota que la causa terminó. Devuelve true solo la primera vez.
create or replace function private.alert_cause_end(p_alert uuid, p_from timestamptz, p_to timestamptz) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
  v_kind text;
  v_from timestamptz;
  v_site text;
  v_name text;
begin
  select * into a from public.alerts where id = p_alert for update;
  if a.id is null or a.cause_ended_at is not null or a.reviewed_at is not null or a.resolved_at is not null
     or a.case_state = 'closed' or p_to is null then
    return false;
  end if;
  v_kind := private.alert_kind(a);
  v_from := least(coalesce(p_from, a.created_at), p_to);
  select s.name into v_site from public.sites s where s.id = a.site_id;
  select p.full_name into v_name from public.profiles p where p.id = a.guard_id;
  update public.alerts
     set cause_from = v_from, cause_ended_at = p_to, cause_hold = not private.alert_needs_person(p_alert),
         detail = coalesce(v_site, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' · '
                  || private.return_span(a.company_id, v_kind, v_from, p_to) || ' · volvió sola.'
   where id = p_alert;
  insert into public.alert_returns (alert_id, company_id, site_id, guard_id, kind, from_at, to_at)
  values (a.id, a.company_id, a.site_id, a.guard_id, v_kind, v_from, p_to);
  return true;
end $$;

-- La causa volvió y la alerta sigue abierta: ya no está terminada, así que deja de estar congelada SIEMPRE.
-- Suena si ese regreso ya se había dado por resuelto (settled_at), o si la alerta ya había subido y el teléfono estuvo de
-- vuelta de verdad (2 latidos o más): quien la tiene la vio como "volvió" y ahí no queda otro
-- escalón que avise. Un teléfono que va y viene sin llegar a resolverse es la MISMA alerta: sigue su escalera, sin un aviso por cada
-- parpadeo (despertar_guarda.sql W5b y W6). Lo que se preguntó y se respondió queda en
-- alert_returns y en los mensajes; el próximo regreso es uno nuevo.
create or replace function private.alert_cause_resume(p_alert uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_title text;
  v_up boolean;
  v_ring boolean;
begin
  update public.alerts set cause_from = null, cause_ended_at = null, cause_hold = false
   where id = p_alert and cause_ended_at is not null and case_state <> 'closed'
  returning title, case_state = 'escalated' into v_title, v_up;
  if not found then return false; end if;
  select r.settled_at is not null
         or (v_up and (select count(*) from public.guard_beats b
                        where b.guard_id = r.guard_id and b.received_at >= r.to_at - interval '10 seconds') >= 2)
    into v_ring from public.alert_returns r where r.alert_id = p_alert and r.superseded_at is null;
  update public.alert_returns set superseded_at = now() where alert_id = p_alert and superseded_at is null;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', 'Volvió a pasar: la alerta sigue abierta y activa.'
    from public.alerts a where a.id = p_alert;
  if not coalesce(v_ring, false) then return true; end if;
  begin
    perform private.alert_ring(p_alert, '⚠ Volvió a pasar: ' || left(v_title, 70), 'Se había resuelto y volvió a pasar. Atiéndala.');
  exception when others then
    perform private.server_error('alert_cause_resume', sqlerrm);
  end;
  return true;
end $$;

-- Se descongela la escalera (el guarda no respondió, o pasa a caso). La causa sigue anotada como terminada.
create or replace function private.alert_cause_thaw(p_alert uuid) returns void
language sql security definer set search_path = '' as $$
  update public.alerts set cause_hold = false where id = p_alert and cause_hold
$$;

-- ---------- 4. Qué sigue cuando la causa terminó ----------
-- Cierre del sistema: sin falta. Lo que tiene que cerrar una PERSONA no se cierra encima: queda abierto, sin congelar.
create or replace function private.alert_return_close(p_alert uuid, p_return uuid, p_verdict text, p_note text,
  p_case uuid default null) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  v_person boolean := private.alert_needs_person(p_alert);  -- antes de anotar este resultado
begin
  update public.alert_returns set verdict = p_verdict, verdict_note = p_note, settled_at = now() where id = p_return;
  if not v_person then
    update public.alerts
       set reviewed_at = now(), review_outcome = 'justified', review_note = left(p_note, 300),
           related_alert_id = coalesce(p_case, related_alert_id)
     where id = p_alert and reviewed_at is null and resolved_at is null and case_state <> 'closed';
    return true;
  end if;
  perform private.alert_cause_thaw(p_alert);
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', left(p_note, 600) from public.alerts a where a.id = p_alert;
  return false;
end $$;

-- Pasa a caso con número, al administrador y a monitoreo (la subida la hace la dueña, private.alert_auto_escalate).
-- Si ya había subido, se anota y suena otra vez: el resultado no se queda callado dentro de un caso viejo.
create or replace function private.alert_return_case(p_alert uuid, p_return uuid, p_verdict text, p_note text, p_push text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.alert_returns set verdict = p_verdict, verdict_note = p_note, settled_at = now() where id = p_return;
  perform private.alert_cause_thaw(p_alert);
  if not private.alert_auto_escalate(p_alert, left(p_note, 600), p_push, 'Revísela y ciérrela con resultado.') then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', left(p_note, 600) from public.alerts a where a.id = p_alert;
    begin
      perform private.alert_ring(p_alert, p_push || (select left(a.title, 70) from public.alerts a where a.id = p_alert),
        'Revísela y ciérrela con resultado.');
    exception when others then
      perform private.server_error('alert_return_case', sqlerrm);
    end;
  end if;
end $$;

-- Una repetición más de un caso "se repite" que sigue abierto: se suma a él (contador, nota y aviso), no abre otro.
create or replace function private.alert_return_join(p_case uuid, p_note text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
begin
  update public.alerts set repeat_count = repeat_count + 1, last_repeat_at = now() where id = p_case returning * into a;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note', left(p_note, 600));
  begin
    perform private.alert_ring(p_case, '⚠ Se repitió otra vez: ' || left(a.title, 70), 'Se sumó a este caso. Revíselo.');
  exception when others then
    perform private.server_error('alert_return_join', sqlerrm);
  end;
end $$;

-- ¿Tiene una pregunta en curso, o quedó para que la cierre una persona? (no la cierra el fin del turno)
create or replace function private.alert_return_holds(p_alert uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select private.alert_needs_person(p_alert)
      or exists (select 1 from public.alert_returns r
                  where r.alert_id = p_alert and r.superseded_at is null and r.settled_at is null and r.asked_at is not null)
$$;

create or replace function private.alert_return_settle(p_alert uuid) returns text
language plpgsql security definer set search_path = '' as $$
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
    return null;
  end if;

  -- Respondió: se compara con el teléfono y se mira si se repite.
  v_said := ' El guarda dijo: ' || private.return_label(r.guard_reason)
            || coalesce(' ("' || nullif(trim(r.guard_note), '') || '")', '') || '.';
  v_check := private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to);
  -- Cuántos cortes van en los últimos días. Cuentan todos los que terminaron, también los de una alerta que siguió abierta
  -- y volvió a pasar (superseded con resultado); no el que volvió a cortarse antes de tener resultado: es el mismo.
  select count(*) into v_n from public.alert_returns x
   where x.guard_id = r.guard_id and x.kind = 'sin_senales' and (x.superseded_at is null or x.settled_at is not null)
     and x.to_at > now() - make_interval(days => private.return_repeat_days());
  update public.alert_returns set repeat_n = v_n where id = r.id;
  v_rep := v_n || ' veces sin señal en ' || private.return_repeat_days() || ' días con este guarda.';
  if v_check <> 'coincide' then
    perform private.alert_return_case(a.id, r.id, v_check,
      case when v_check = 'revisar'
           then 'Revisar: lo que dijo el guarda no coincide con lo que registró el teléfono, o no explica todo el corte.'
           else 'Sin comprobar: el teléfono no confirma lo que dijo el guarda. Queda para revisar.' end
      || ' Estuvo ' || v_span || '.' || v_said || v_phone
      || case when v_n >= private.return_repeat_count() then ' Además se repite: ' || v_rep else '' end,
      case when v_check = 'revisar' then '⚠ Revisar (no coincide): ' else '⚠ Revisar (sin comprobar): ' end);
    return v_check;
  end if;
  -- Se repite: siempre queda en un caso. Si el caso "se repite" de este guarda sigue abierto, se suma a él.
  if v_n >= private.return_repeat_count() then
    select x.alert_id, coalesce(' #' || c.case_no, '') into v_case, v_case_no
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
end $$;

-- Reloj: lo que está esperando al guarda (plazo vencido) o al teléfono (app anterior). Lo llama presence_tick.
create or replace function private.alert_return_tick() returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
  v_n int := 0;
begin
  for v_id in
    select r.alert_id from public.alert_returns r
     where r.superseded_at is null and r.settled_at is null and r.created_at > now() - interval '24 hours'
       and (r.guard_answered_at is not null or r.thawed_at is null)
  loop
    begin
      perform private.alert_return_settle(v_id);
      v_n := v_n + 1;
    exception when others then
      perform private.server_error('alert_return_tick', sqlerrm);
    end;
  end loop;
  return v_n;
end $$;

create or replace function private.presence_tick()
returns int
language plpgsql volatile security definer set search_path = ''
as $$
declare
  g uuid;
  v_n int := 0;
begin
  for g in select gp.guard_id from public.guard_presence gp where gp.last_beat_at > now() - interval '12 hours' loop
    begin
      v_n := v_n + private.presence_check(g);
    exception when others then
      raise warning 'presence_check %: %', g, sqlerrm;
    end;
  end loop;
  perform private.alert_return_tick();
  return v_n;
end $$;

-- ---------- 5. El guarda responde ----------
create or replace function public.guard_return_pending() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
           'alert_id', r.alert_id, 'from', r.from_at, 'to', r.to_at, 'until', r.ask_until,
           'span', private.return_span(r.company_id, r.kind, r.from_at, r.to_at)) order by r.to_at), '[]'::jsonb)
    from public.alert_returns r
    join public.alerts a on a.id = r.alert_id and a.case_state <> 'closed'
   where r.guard_id = (select auth.uid()) and r.superseded_at is null and r.asked_at is not null
     and r.guard_answered_at is null and r.to_at > now() - interval '12 hours'
$$;
revoke all on function public.guard_return_pending() from public, anon;
grant execute on function public.guard_return_pending() to authenticated;

-- Idempotente por alerta: una respuesta por regreso; la segunda vez no cambia nada.
create or replace function public.guard_return_answer(p_alert uuid, p_reason text, p_note text default null, p_happened_at timestamptz default null)
returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_uid uuid := (select auth.uid());
  r public.alert_returns%rowtype;
  v_note text := nullif(left(trim(coalesce(p_note, '')), 300), '');
  v_name text;
begin
  if v_uid is null then raise exception 'no autorizado' using errcode = '42501'; end if;
  if p_reason is null or p_reason not in ('apagado', 'sin_bateria', 'sin_cobertura', 'otro') then
    raise exception 'motivo no válido' using errcode = '22023';
  end if;
  if p_reason = 'otro' and coalesce(length(v_note), 0) < 3 then
    raise exception 'escriba qué pasó' using errcode = '22023';
  end if;
  select * into r from public.alert_returns where alert_id = p_alert and guard_id = v_uid and superseded_at is null for update;
  if r.id is null then return jsonb_build_object('ok', true, 'gone', true); end if;
  if r.guard_answered_at is not null then return jsonb_build_object('ok', true, 'already', true); end if;
  update public.alert_returns
     set guard_reason = p_reason, guard_note = v_note,
         guard_answered_at = least(coalesce(private.device_time(p_happened_at), now()), now())
   where id = r.id;
  select p.full_name into v_name from public.profiles p where p.id = v_uid;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (r.company_id, r.alert_id, r.site_id, v_uid, v_name, 'guard', 'text',
          'Qué pasó: ' || private.return_label(p_reason) || coalesce('. ' || v_note, '') || '.');
  return jsonb_build_object('ok', true, 'verdict', private.alert_return_settle(p_alert));
end $$;
revoke all on function public.guard_return_answer(uuid, text, text, timestamptz) from public, anon;
grant execute on function public.guard_return_answer(uuid, text, text, timestamptz) to authenticated;

-- ---------- 6. Lo que muestra la tarjeta ----------
create or replace function private.alert_return_data(p_alert uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'kind', r.kind, 'from', r.from_at, 'to', r.to_at,
    'minutes', greatest(0, round(extract(epoch from (r.to_at - r.from_at)) / 60))::int,
    'span', private.return_span(r.company_id, r.kind, r.from_at, r.to_at),
    'hold', private.alert_cause_over(a),
    'state', case
      when r.verdict is not null then r.verdict
      when r.thawed_at is not null and r.guard_answered_at is null then 'sin_respuesta'
      when r.asked_at is not null and r.guard_answered_at is null then 'preguntando'
      else 'esperando' end,
    'ask_until', r.ask_until,
    'guard', case when r.guard_answered_at is not null then jsonb_build_object(
      'reason', r.guard_reason, 'label', private.return_label(r.guard_reason), 'note', r.guard_note, 'at', r.guard_answered_at) end,
    'phone', case when r.can_ask or r.phone_reason is not null then jsonb_build_object(
      'reason', r.phone_reason, 'label', private.return_label(r.phone_reason), 'from', r.phone_from, 'to', coalesce(r.phone_to, r.to_at),
      'battery', r.phone_battery, 'fails', r.phone_fails, 'model', r.phone_model, 'android', r.phone_android,
      'build', r.phone_build) end,
    'mismatch', coalesce(private.return_check(r.guard_reason, r.phone_reason, r.phone_battery, r.from_at, r.to_at, r.phone_from, r.phone_to) = 'revisar', false),
    'repeat_n', r.repeat_n, 'repeat_days', private.return_repeat_days(),
    'note', r.verdict_note)
  from public.alert_returns r
  join public.alerts a on a.id = r.alert_id
  where r.alert_id = p_alert and r.superseded_at is null
$$;

-- Lo ve quien ya puede ver la alerta (las reglas de la tabla alerts deciden).
create or replace function public.alert_return_info(p_alert uuid) returns jsonb
language plpgsql stable set search_path = '' as $$
begin
  if not exists (select 1 from public.alerts a where a.id = p_alert) then return null; end if;
  return private.alert_return_data(p_alert);
end $$;
revoke all on function public.alert_return_info(uuid) from public, anon;
grant execute on function public.alert_return_info(uuid) to authenticated;
grant execute on function private.alert_return_data(uuid) to authenticated;

-- ---------- 7. Estado: "volvió sola" (gris; no cuenta ni suena) ----------
create or replace function private.alert_status(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case
    when a.case_state = 'closed' then 'cerrada'
    when a.review_pending and a.resolved_at is not null and a.reviewed_at is null and a.case_state = 'open' then 'por_decidir'
    when a.reviewed_at is not null or a.resolved_at is not null then 'resuelta'
    when private.alert_cause_over(a) then 'volvio_sola'
    when a.cover_state = 'cubierto' or a.attend_state = 'en_sitio' then 'en_sitio'
    when a.cover_state = 'tarde' or a.attend_state = 'tarde' then 'tomada_vencida'
    when a.cover_state = 'en_camino' or a.attend_state = 'en_camino'
         or (a.attend_state = 'tomada' and a.response_kind = 'on_way') then 'tomada'
    when private.alert_level(a) = 'yellow' then 'cuando_se_pueda'
    else 'nueva'
  end
$$;

create or replace function private.alert_status_color(a public.alerts)
returns text language sql immutable set search_path = ''
as $$
  select case private.alert_status(a)
    when 'cerrada' then 'gris'
    when 'volvio_sola' then 'gris'
    when 'resuelta' then 'verde'
    when 'por_decidir' then 'naranja'
    when 'en_sitio' then 'amarillo'
    when 'tomada' then 'amarillo'
    when 'cuando_se_pueda' then 'amarillo'
    when 'tomada_vencida' then 'rojo'
    else case when private.alert_level(a) = 'orange' then 'naranja' else 'rojo' end
  end
$$;

-- ---------- 8. La escalera le pregunta a la dueña ----------
create or replace function private.case_escalate_tick() returns integer
language plpgsql security definer set search_path to '' as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select a.id,
           case when a.severity = 'red' then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                else c.alert_escalation_minutes end as mins,
           exists (select 1 from public.supervisor_sites ss
                    join public.profiles p on p.id = ss.supervisor_id and p.active
                   where ss.site_id = a.site_id) as has_sup
      from public.alerts a
      join public.companies c on c.id = a.company_id
     where a.case_state = 'open' and a.resolved_at is null and a.first_response_at is null
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.title not like 'Supervisor sin actividad%'
       and not private.alert_cause_over(a) -- la causa terminó: la escalera está congelada
       and a.created_at > now() - interval '12 hours'
       and greatest(a.created_at, coalesce((select max(m.created_at) from public.alert_messages m
                                             where m.alert_id = a.id and m.author_role = 'guard'), a.created_at))
           <= now() - make_interval(mins => case when a.severity = 'red'
                                                 then greatest(5, ceil(c.alert_escalation_minutes / 2.0)::int)
                                                 else c.alert_escalation_minutes end)
     order by a.created_at
     limit 100
     for update of a skip locked
  loop
    if private.alert_auto_escalate(r.id,
         case when r.has_sup
              then 'Supervisor sin responder: nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.'
              else 'Sin supervisor asignado a este sitio y nadie atendió en ' || r.mins || ' minutos. Pasó al administrador y a monitoreo.' end,
         '⏱ Supervisor sin responder (' || r.mins || ' min): ',
         case when r.has_sup then 'El supervisor no la atendió. Atiéndela tú.' else 'Sitio sin supervisor. Atiéndela tú.' end) then
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;


create or replace function private.alert_escalate_unreachable(p_alert uuid) returns boolean
language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  v_has_sup boolean;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.case_state <> 'open' or a.resolved_at is not null or a.reviewed_at is not null
     or a.first_response_at is not null or a.severity not in ('red', 'orange') or a.source = 'panic'
     or a.title like 'Supervisor sin actividad%' or private.alert_cause_over(a) then
    return false;
  end if;
  if exists (select 1 from private.alert_recipients(a.company_id, a.site_id) u
              where u is distinct from a.guard_id and private.can_hear(u)) then
    return false;
  end if;
  v_has_sup := exists (select 1 from public.supervisor_sites ss
                         join public.profiles p on p.id = ss.supervisor_id and p.active
                        where ss.site_id = a.site_id);
  return private.alert_auto_escalate(a.id,
    case when v_has_sup
         then 'Ningún supervisor de este sitio tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato al administrador y a monitoreo.'
         else 'Sitio sin supervisor y la administración no tiene dónde recibir el aviso (ni teléfono con la app ni la página abierta). Pasó de inmediato también a monitoreo.' end,
    '⏱ Sin supervisor que reciba el aviso: ',
    case when v_has_sup then 'El supervisor no tiene dónde recibirla. Atiéndela tú.'
         else 'Sitio sin supervisor. Atiéndela tú.' end);
end $$;


-- La dueña de subir una alerta por reloj: nunca una cuya causa terminó (quien pasa a caso la descongela primero).
create or replace function private.alert_auto_escalate(p_alert uuid, p_note text, p_push_title text, p_push_body text)
returns boolean language plpgsql security definer set search_path to '' as $$
declare
  a public.alerts%rowtype;
  v_site text;
  v_n int;
  u uuid;
begin
  update public.alerts x
     set case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
   where x.id = p_alert and x.case_state = 'open' and not private.alert_cause_over(x) -- la causa terminó: no sube
  returning * into a;
  if a.id is null then return false; end if;
  insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
  values (a.company_id, a.id, a.site_id, a.guard_id, 'auto_escalated', 'Sistema', 'system', p_note);
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'escalated', p_note);
  begin
    select s.name into v_site from public.sites s where s.id = a.site_id;
    v_n := private.ring_mark(a.id); -- subir cuenta como una vez más que sonó (y la repetición espera desde aquí)
    for u in select p.id from public.profiles p
              where p.company_id = a.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
      perform private.push_enqueue(u, a.company_id, 'alert', p_push_title || left(a.title, 70),
        coalesce(v_site || ' · ', '') || p_push_body,
        'case_auto:' || a.id::text || ':' || u::text,
        jsonb_build_object('site_id', a.site_id, 'alert_id', a.id, 'ring', v_n, 'sev', a.severity,
                           'notice_key', 'alert:' || a.id::text),
        interval '12 hours');
    end loop;
  exception when others then
    perform private.server_error('alert_auto_escalate', sqlerrm);
  end;
  return true;
end $$;

-- Segundo reloj ("Lo llamo ahora", "Voy en camino", "Llegué"): vence el plazo de quien la tomó.
CREATE OR REPLACE FUNCTION private.attend_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  u uuid;
  v_n int := 0;
  v_site text;
  v_body text;
  v_hm text;
  v_title text;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id, a.title, a.attend_state, a.attend_name, a.attend_eta,
           a.attend_since, a.attend_arrived_at, a.case_state
      from public.alerts a
     where a.attend_state in ('en_camino', 'tomada', 'en_sitio') and a.attend_eta <= now()
       and a.resolved_at is null and a.case_state <> 'closed'
       and not private.alert_cause_over(a) -- la causa terminó: el plazo de quien la tomó no la sube
       and a.created_at > now() - interval '48 hours'
     order by a.attend_eta
     limit 100
     for update of a skip locked
  loop
    v_hm := private.hora(r.company_id, r.attend_eta);
    v_body := case r.attend_state
      when 'en_camino' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien iba') || ' dijo que llegaba a las ' || v_hm
                            || ' y no marcó "Llegué al sitio". Pasó al administrador y a monitoreo.'
      when 'en_sitio' then 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien llegó') || ' llegó al sitio y la alerta sigue sin resolverse a las '
                           || v_hm || '. Pasó al administrador y a monitoreo.'
      else 'Vuelve a rojo: ' || coalesce(r.attend_name, 'quien la tomó') || ' la tomó y nadie la resolvió antes de las '
           || v_hm || '. Pasó al administrador y a monitoreo.' end;
    update public.alerts
       set severity = 'red', attend_state = 'tarde', attend_orig_sev = null,
           case_state = 'escalated', escalated_at = now(), escalated_name = 'Sistema', escalated_auto = true
     where id = r.id;
    insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
    values (r.company_id, r.id, r.site_id, r.guard_id, 'auto_escalated', 'Sistema', 'system', v_body);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'escalated', v_body);
    if r.site_id is not null then
      insert into public.site_log (id, company_id, site_id, author_name, author_label, category, body, happened_at)
      values (gen_random_uuid(), r.company_id, r.site_id, 'Sistema', 'Sistema', 'respuesta',
              left(r.title || ' · ' || v_body, 2000), now());
    end if;
    begin
      select s.name into v_site from public.sites s where s.id = r.site_id;
      v_title := '🔴 Vuelve a rojo: ' || left(r.title, 70);
      for u in select p.id from public.profiles p
                where p.company_id = r.company_id and p.active and p.role::text in ('company_admin', 'monitoreo') loop
        perform private.push_enqueue(u, r.company_id, 'alert', v_title,
          coalesce(v_site || ' · ', '') || v_body,
          'attend_late:' || r.id::text || ':' || u::text || ':' || extract(epoch from r.attend_since)::bigint::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', r.id), interval '12 hours');
      end loop;
    exception when others then
      raise warning 'attend_tick push: %', sqlerrm;
    end;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;

CREATE OR REPLACE FUNCTION private.cover_arrival_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r record;
  v_id uuid;
  v_n int := 0;
  u uuid;
  v_body text;
  v_hm text;
  l record;
  v_linked int;
begin
  for r in
    select e.id as ev, e.company_id, e.site_id, e.shift_id, e.covered_by, e.covered_by_name, e.happened_at,
           e.cover_from, c.cover_arrival_minutes as mins, st.name as site_name, g.full_name as gname,
           sh.guard_id as shift_guard
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and not sh.cancelled and sh.ends_at > now()
      join public.sites st on st.id = e.site_id
      join public.companies c on c.id = e.company_id
      left join public.profiles g on g.id = sh.guard_id
     where e.event = 'covered' and e.needs_arrival
       and private.cover_deadline(e.id, e.happened_at, e.cover_from, c.cover_arrival_minutes) <= now()
       and e.happened_at > now() - interval '24 hours'
       and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = e.shift_id
                        and e2.happened_at > e.happened_at)
       and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
     limit 50
  loop
    v_hm := private.hora(r.company_id, r.happened_at);
    v_body := coalesce(r.covered_by_name, 'La persona') || ' dijo a las ' || v_hm || ' que cubría ' || r.site_name ||
              case when r.shift_guard is distinct from r.covered_by then ' (turno de ' || coalesce(r.gname, '?') || ')' else '' end ||
              ' y no ha marcado "Llegué al sitio" en ' || r.mins || ' minutos. El puesto puede estar sin guarda.';
    -- Si la cobertura nació de una alerta, esa misma alerta vuelve a rojo y sube al administrador: un hecho, un caso.
    if exists (select 1 from public.alerts x where x.cover_event = r.ev) then
      for l in
        update public.alerts a
           set severity = 'red', cover_state = 'tarde', case_state = 'escalated',
               escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
               escalated_auto = coalesce(a.escalated_auto, true)
         where a.cover_event = r.ev and a.cover_state = 'en_camino' and a.resolved_at is null and a.case_state <> 'closed'
           and not private.alert_cause_over(a)
        returning a.id, a.company_id, a.site_id, a.guard_id
      loop
        v_n := v_n + 1;
        insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
        values (l.company_id, l.id, l.site_id, l.guard_id, 'auto_escalated', 'Sistema', 'system',
                'Pasó solo al administrador y a monitoreo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' no marcó "Llegué al sitio" a tiempo.');
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
                'Vuelve a rojo: ' || coalesce(r.covered_by_name, 'quien cubría') || ' dijo a las ' || v_hm
                || ' que iba a cubrir y no marcó "Llegué al sitio" a tiempo. El puesto puede estar sin guarda.');
        perform private.cover_notify(r.ev, r.company_id, 'late',
          '🔴 No ha llegado a cubrir: ' || r.site_name, v_body, r.site_id, r.shift_id);
      end loop;
      continue;
    end if;
    v_id := null;
    insert into public.alerts (company_id, site_id, guard_id, related_guard_id, source, source_id, severity, title, detail,
                               shift_id, case_state, escalated_at, escalated_name, escalated_auto)
    values (r.company_id, r.site_id, r.covered_by, case when r.shift_guard is distinct from r.covered_by then r.shift_guard end,
            'other', md5('coverlate|' || r.ev::text)::uuid, 'red',
            'Dijo que cubría y no ha llegado', v_body, r.shift_id, 'escalated', now(), 'Sistema', true)
    on conflict (source, source_id) do nothing
    returning id into v_id;
    if v_id is not null then
      v_n := v_n + 1;
      insert into public.alert_case_events (company_id, alert_id, site_id, guard_id, kind, actor_name, actor_role, note)
      values (r.company_id, v_id, r.site_id, r.covered_by, 'auto_escalated', 'Sistema', 'system',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (r.company_id, v_id, r.site_id, 'Sistema', 'system', 'escalated',
              'Pasó solo al administrador y a monitoreo: ' || r.mins || ' minutos sin marcar llegada.');
      perform private.cover_notify(r.ev, r.company_id, 'late',
        '🔴 Dijo que cubría y no ha llegado: ' || r.site_name, v_body, r.site_id, r.shift_id);
    end if;
  end loop;
  return v_n;
end $function$;

-- ---------- 9. presence_check: al terminar la causa llama a la dueña (ya no decide ni cierra por su cuenta) ----------
CREATE OR REPLACE FUNCTION private.presence_check(p_guard uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  g record;
  k text;
  v_duty jsonb;
  v_since timestamptz;
  v_start timestamptz;
  v_rule record;
  v_sil record;
  v_sec numeric;
  v_sev text;
  v_id uuid;
  v_sname text;
  v_detail text;
  v_hm text;
  v_n int := 0;
  u uuid;
  v_on boolean;
  v_live boolean;
  v_prev record;
  v_sid uuid;
  v_skip boolean;
  v_open uuid;
  v_off boolean;
  v_rel uuid;
  v_al record;
  v_from timestamptz;
  v_back boolean;
begin
  for g in
    select gp.*, pr.full_name
      from public.guard_presence gp
      join public.profiles pr on pr.id = gp.guard_id and pr.active
     where gp.guard_id = p_guard and gp.last_beat_at > now() - interval '12 hours'
  loop
    -- ¿Sigue de turno en ese sitio? (recibió el puesto y no lo entregó; una recepción vieja no cuenta)
    v_duty := private.guard_duty_now(g.guard_id);
    v_on := v_duty is not null and not coalesce((v_duty ->> 'stale')::boolean, false)
            and (v_duty ->> 'site_id')::uuid = g.site_id;
    v_since := case when v_on then (v_duty ->> 'since')::timestamptz end;
    -- Lo que se sabía antes de recibir el puesto no cuenta: se mide desde que entró de turno. GPS y perímetro
    -- solo valen mientras llegan latidos; cuando dejan de llegar lo dice "sin señales".
    select * into v_sil from private.presence_rule('silent', g.site_id);
    v_live := v_on and g.last_beat_at >= v_since
              and g.last_beat_at >= now() - make_interval(secs => least(600, v_sil.orange_s));

    select s.name into v_sname from public.sites s where s.id = g.site_id;

    -- Despertar: al 80 % del tiempo de "sin señales" del sitio (con 6 min, a los ~4,8; con 10 min, a los 8) el servidor manda
    -- un aviso de datos (alta prioridad, sin ruido) que obliga al teléfono a mandar un latido ya. Uno por silencio
    -- (la clave lleva la hora del último latido). Si responde, nunca hay alerta; si no, la alerta salta a su tiempo.
    -- Con menos de 4 minutos no hay despertar: no daría tiempo a que el teléfono responda antes de la alerta.
    if v_on and v_sil.enabled and v_sil.orange_s >= 240
       and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_sil.orange_s * 0.8) then
      begin
        perform private.push_enqueue(g.guard_id, g.company_id, 'wake', 'Despertar', '',
          'wake:' || g.guard_id::text || ':' || extract(epoch from greatest(g.last_beat_at, v_since))::bigint::text,
          jsonb_build_object('site_id', g.site_id), interval '5 minutes');
      exception when others then
        raise warning 'presence_check wake: %', sqlerrm;
      end;
    end if;
    foreach k in array array['gps', 'outside', 'silent'] loop
      select * into v_rule from private.presence_rule(k, g.site_id);
      v_start := case k
        when 'gps' then case when v_live and g.no_gps_since is not null then greatest(g.no_gps_since, v_since) end
        when 'outside' then case when v_live and g.outside_since is not null then greatest(g.outside_since, v_since) end
        else case when v_on and now() - greatest(g.last_beat_at, v_since) >= make_interval(secs => v_rule.orange_s)
                  then greatest(g.last_beat_at, v_since) end end;

      v_off := not v_rule.enabled;
      if v_off then v_start := null; end if; -- apagada para este sitio: se cierra la abierta y no se abre otra
      if v_start is null then
        if v_off or not v_on or (k <> 'silent' and not v_live) then
          -- Apagada para el sitio, el guarda ya no está de turno, o dejaron de llegar latidos (GPS y perímetro solo
          -- valen con latidos; lo que sigue lo dice "sin señales"). No es "la causa terminó": se cierra con su nota.
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = case when v_off then 'Esta alerta fue apagada para este sitio por el administrador.'
                                    when v_on then 'Dejaron de llegar reportes del teléfono: lo sigue la alerta de sin señales.'
                                    else 'La condición terminó o el guarda ya no está de turno.' end
           where source = 'presence' and guard_id = g.guard_id and title = v_rule.title
             and reviewed_at is null and resolved_at is null and case_state <> 'closed'
             -- Entregar el puesto no borra la pregunta sin contestar ni lo que quedó para que lo revise una persona.
             and (v_off or not private.alert_return_holds(id));
          continue;
        end if;
        -- La causa terminó con el guarda de turno (volvió la señal, reactivó la ubicación, regresó al perímetro).
        -- UNA dueña lo anota (private.alert_cause_end) y desde ahí la escalera queda congelada; qué sigue (preguntar
        -- al guarda, cerrar sola o pasar a caso) lo decide private.alert_return_settle.
        for v_al in
          select a.id, a.created_at from public.alerts a
           where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title
             and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        loop
          v_from := case when k = 'silent'
            then greatest(coalesce((select max(b.received_at) from public.guard_beats b
                                     where b.guard_id = g.guard_id and b.received_at < v_al.created_at
                                       and b.received_at > v_al.created_at - interval '12 hours'), v_since), v_since)
            else v_al.created_at - make_interval(secs => v_rule.orange_s) end;
          perform private.alert_cause_end(v_al.id, v_from, case when k = 'silent' then g.last_beat_at else now() end);
          perform private.alert_return_settle(v_al.id);
        end loop;
        continue;
      end if;

      v_sec := extract(epoch from (now() - v_start));
      if v_sec < v_rule.orange_s then continue; end if;
      v_sev := case when v_sec >= v_rule.red_s then 'red' else 'orange' end;
      v_hm := private.hora(g.company_id, v_start);
      v_detail := coalesce(v_sname, 'Sitio') || ': ' || coalesce(g.full_name, 'El guarda') || case k
        when 'gps' then ' tiene el GPS apagado o quitó el permiso de ubicación desde las ' || v_hm || '.'
        when 'outside' then ' está fuera del perímetro del sitio desde las ' || v_hm || ' (a ' || coalesce(round(g.distance_m)::text, '?') || ' m).'
        else ' · sin reporte desde las ' || v_hm
             || coalesce(' · última batería ' || g.battery_pct::text || '%', '')
             || case when g.lat is not null and g.lng is not null
                     then ' · última ubicación guardada (ver ubicación en la alerta)'
                     else ' · sin ubicación conocida' end
             || '. No se sabe la causa: llame al guarda.' end;

      v_id := null;
      v_sid := md5('presence|' || k || '|' || g.guard_id::text || '|' || extract(epoch from v_start)::bigint::text)::uuid;
      v_skip := false;
      v_open := null;
      -- Lo último que pasó con esta condición en este turno. Una alerta justificada por una PERSONA vale 30 minutos:
      -- dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva (un episodio nuevo,
      -- una sola vez por vencimiento). Cerrada sola por el sistema no cuenta como justificación.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.review_note,
             coalesce(a.closed_at, a.reviewed_at) as closed_when,
             (a.case_state = 'closed' and a.case_outcome = 'justified' and a.closed_by is not null
              and a.closed_role is distinct from 'system') as human_just into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.title = v_rule.title and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
        elsif v_prev.human_just then
          if now() < v_prev.closed_when + interval '30 minutes' then
            v_skip := true;
          else
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
            v_rel := v_prev.id;
            v_detail := 'La justificación de las ' || private.hora(g.company_id, v_prev.closed_when)
                        || ' venció y la condición sigue. ' || v_detail;
          end if;
        elsif k = 'silent' and coalesce(v_prev.review_note, '') not like 'Resuelta sola:%'
              and (select count(*) from public.guard_beats b
                    where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3 then
          v_skip := true;  -- un humano ya cerró este caso como falta: latidos sueltos no abren otro
        end if;
      end if;
      if v_skip then
        continue;
      end if;
      if v_open is not null then
        -- La causa volvió con la alerta todavía abierta (las tres: sin señales, fuera del puesto y sin ubicación):
        -- se reactiva, la tenga quien la tenga (cuándo suena lo decide alert_cause_resume).
        v_back := private.alert_cause_resume(v_open);
        -- Misma alerta abierta: solo se actualiza el texto (no es una alerta nueva, no avisa). Fuera del puesto y sin
        -- ubicación, solo al volver a pasar: los metros cambian con cada latido.
        if v_back or k = 'silent' then
          update public.alerts a set detail = v_detail
           where a.id = v_open and a.detail is distinct from v_detail;
        end if;
      else
        insert into public.alerts (company_id, site_id, guard_id, source, source_id, severity, title, detail, related_alert_id)
        values (g.company_id, g.site_id, g.guard_id, 'presence', v_sid, v_sev, v_rule.title, v_detail, v_rel)
        on conflict (source, source_id) do nothing
        returning id into v_id;
      end if;
      if v_id is not null then
        v_n := v_n + 1;
      elsif v_sev = 'red' then
        -- Misma alerta: sube de naranja a roja (una sola vez) y avisa de nuevo a quien la ve.
        update public.alerts a set severity = 'red', detail = v_detail
         where a.source = 'presence'
           and a.source_id = v_sid
           and a.severity = 'orange' and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
        returning a.id into v_id;
        if v_id is not null then
          begin
            for u in select * from private.alert_recipients(g.company_id, g.site_id) loop
              if u is distinct from g.guard_id then
                perform private.push_enqueue(u, g.company_id, 'alert', '🔴 ' || v_rule.title, left(v_detail, 300),
                  'presence_red:' || v_id::text || ':' || u::text,
                  jsonb_build_object('site_id', g.site_id, 'alert_id', v_id), interval '6 hours');
              end if;
            end loop;
          exception when others then
            raise warning 'presence_tick push: %', sqlerrm;
          end;
        end if;
      end if;
    end loop;
  end loop;
  return v_n;
end $function$;


-- ---------- 10. El latido trae el dato del teléfono (`p_power`) ----------
-- Se quitan las firmas anteriores para que no queden dos funciones con el mismo nombre (la nueva tiene `p_power` con
-- valor por defecto: los APK que no lo mandan siguen funcionando igual).
drop function if exists public.guard_beat_ticket(text, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text);
drop function if exists private.guard_beat_store(uuid, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text);

create or replace function private.guard_beat_store(
  p_uid uuid, p_id uuid, p_at timestamptz,
  p_lat double precision, p_lng double precision, p_accuracy_m real,
  p_battery int, p_charging boolean, p_perms jsonb, p_is_mocked boolean, p_phone_key uuid,
  p_app_build text, p_slept_from timestamptz, p_phone_model text, p_android text, p_power jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_company uuid;
  v_site uuid;
  v_at timestamptz;
  v_s public.sites%rowtype;
  v_dist real;
  v_inside boolean;
  v_nogps boolean;
  v_phone text := 'ok';
  v_perms jsonb := private.perms_clean(p_perms);
  v_build text := nullif(left(trim(coalesce(p_app_build, '')), 40), '');
  v_model text := nullif(left(trim(coalesce(p_phone_model, '')), 60), '');
  v_android text := nullif(left(trim(coalesce(p_android, '')), 20), '');
  v_slept int;
  v_power jsonb;
begin
  select company_id into v_company from public.profiles where id = p_uid and role::text = 'guard' and active;
  if v_company is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  if p_id is null or p_at is null then return jsonb_build_object('ok', false, 'stored', false); end if;
  -- Un reloj adelantado no inventa un "visto" del futuro ni uno atrasado más de 2 h.
  v_at := least(private.device_time(p_at), now());

  if exists (select 1 from public.guard_beats where id = p_id) then
    return jsonb_build_object('ok', true, 'stored', false, 'already', true);
  end if;

  v_site := private.guard_turn_site(p_uid, v_at);
  if v_site is null then return jsonb_build_object('ok', true, 'stored', false, 'off_turn', true); end if;
  select * into v_s from public.sites where id = v_site;

  if p_lat is not null and p_lng is not null and p_lat between -90 and 90 and p_lng between -180 and 180 then
    v_dist := private.photo_distance(p_lat, p_lng, v_s.lat, v_s.lng);
    -- Con ubicación falsa o muy imprecisa no se afirma que estuvo dentro del perímetro.
    v_inside := case when coalesce(p_is_mocked, false) or coalesce(p_accuracy_m, 0) > 100 then null
                     else v_dist <= coalesce(v_s.radius_m, 100) end;
  end if;
  v_nogps := coalesce(v_perms ->> 'location', 'ok') <> 'ok' or coalesce((v_perms ->> 'gps_on')::boolean, true) = false;

  -- El puesto manda: el latido de un teléfono que no tiene el turno no cuenta como "el guarda está vivo".
  v_phone := private.duty_phone_check(p_uid, p_phone_key, v_inside);
  if v_phone = 'other_phone' then
    return jsonb_build_object('ok', true, 'stored', false, 'other_phone', true,
                              'since', (select x.duty_since from private.guard_duty_phone x where x.guard_id = p_uid));
  end if;

  -- "Estuve dormido desde": solo vale si es anterior a este latido y de las últimas 24 h.
  if p_slept_from is not null and p_slept_from < v_at and p_slept_from > v_at - interval '24 hours' then
    v_slept := extract(epoch from (v_at - p_slept_from))::int;
  end if;

  -- Lo que el teléfono registró de su último corte. Se guarda ANTES de actualizar la presencia: el disparador de
  -- presencia (presence_check) ya lo encuentra cuando anota que la causa terminó.
  v_power := private.power_clean(p_power, v_at);

  insert into public.guard_beats (id, guard_id, company_id, site_id, happened_at, inside_site, distance_m, battery_pct, charging, perms,
                                  accuracy_m, is_mocked, phone_key, slept_s, app_build, phone_model, android, power)
  values (p_id, p_uid, v_company, v_site, v_at, v_inside, v_dist, p_battery, p_charging, v_perms, p_accuracy_m, p_is_mocked, p_phone_key,
          v_slept, v_build, v_model, v_android, v_power);

  insert into public.guard_presence as gp (guard_id, company_id, site_id, happened_at, lat, lng, accuracy_m,
                                           inside_site, distance_m, battery_pct, charging, perms, no_gps_since, outside_since,
                                           app_build, phone_key, phone_model, android)
  values (p_uid, v_company, v_site, v_at, p_lat, p_lng, p_accuracy_m, v_inside, v_dist, p_battery, p_charging, v_perms,
          case when v_nogps then v_at end, case when v_inside is false then v_at end, v_build, p_phone_key, v_model, v_android)
  on conflict (guard_id) do update
     set company_id = excluded.company_id, site_id = excluded.site_id, happened_at = excluded.happened_at,
         last_beat_at = now(), lat = excluded.lat, lng = excluded.lng, accuracy_m = excluded.accuracy_m,
         inside_site = excluded.inside_site, distance_m = excluded.distance_m, battery_pct = excluded.battery_pct,
         charging = excluded.charging, perms = excluded.perms,
         app_build = coalesce(excluded.app_build, gp.app_build), phone_key = coalesce(excluded.phone_key, gp.phone_key),
         phone_model = coalesce(excluded.phone_model, gp.phone_model), android = coalesce(excluded.android, gp.android),
         no_gps_since = case when v_nogps then coalesce(case when gp.site_id = excluded.site_id then gp.no_gps_since end, excluded.happened_at) end,
         outside_since = case when v_inside is false then coalesce(case when gp.site_id = excluded.site_id then gp.outside_since end, excluded.happened_at)
                              when v_inside is true then null
                              else case when gp.site_id = excluded.site_id then gp.outside_since end end
   where gp.happened_at <= excluded.happened_at;

  -- La lista de teléfonos del administrador muestra cómo está preparado cada uno HOY, no solo el día del pedido.
  if p_phone_key is not null and v_perms <> '{}'::jsonb then
    update public.company_phones f set ready = v_perms, ready_at = now(), last_seen_at = now()
     where f.company_id = v_company and f.phone_key = p_phone_key;
  end if;

  perform private.location_flag(v_company, v_site, p_uid, 'guard', 'latido', p_accuracy_m, p_is_mocked, v_at);
  if v_slept is not null then
    perform private.phone_sleep_check(p_uid, v_company, v_site, v_at, v_slept, p_battery, v_perms);
  end if;
  -- 'missing': qué le falta al teléfono, para que la pantalla del guarda lo diga con las mismas palabras del tablero.
  -- 'on_post': ¿el guarda tiene un puesto recibido AHORA? (la misma regla del tablero, private.guard_duty_now). El
  -- servicio de turno del teléfono solo corre con un puesto recibido; si el puesto ya es de otro (relevo en otro
  -- teléfono, turno cerrado desde la web) y la app está cerrada, con esto se apaga solo: fuera del turno el
  -- teléfono no sigue leyendo ni mandando la ubicación. (El horario ±30 min sigue contando para guardar el latido.)
  return jsonb_build_object('ok', true, 'stored', true, 'taken_over', v_phone = 'taken_over',
                            'missing', to_jsonb(private.guard_perms_missing(v_perms)),
                            'on_post', private.guard_duty_now(p_uid) is not null);
end $$;

revoke all on function private.guard_beat_store(uuid, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text, jsonb) from public, anon, authenticated;

create or replace function public.guard_beat(
  p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null, p_phone_key uuid default null)
returns jsonb
language sql volatile security definer set search_path = ''
as $$
  select private.guard_beat_store((select auth.uid()), p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                  p_perms, p_is_mocked, p_phone_key, null, null, null, null, null)
$$;


create or replace function public.guard_beat_ticket(
  p_ticket text, p_id uuid, p_at timestamptz,
  p_lat double precision default null, p_lng double precision default null, p_accuracy_m real default null,
  p_battery int default null, p_charging boolean default null, p_perms jsonb default '{}'::jsonb,
  p_is_mocked boolean default null, p_phone_key uuid default null,
  p_app_build text default null, p_slept_from timestamptz default null,
  p_phone_model text default null, p_android text default null,
  p_power jsonb default null)
returns jsonb
language plpgsql volatile security definer set search_path = ''
as $$
declare
  t private.panic_tickets%rowtype;
begin
  if coalesce(p_ticket, '') = '' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into t from private.panic_tickets
   where token_hash = encode(extensions.digest(p_ticket, 'sha256'), 'hex') and issued_at > now() - interval '30 days';
  if not found or not exists (
       select 1 from public.profiles p join public.companies c on c.id = p.company_id and c.active
        where p.id = t.guard_id and p.role = 'guard' and p.active) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  return private.guard_beat_store(t.guard_id, p_id, p_at, p_lat, p_lng, p_accuracy_m, p_battery, p_charging,
                                  p_perms, p_is_mocked, t.phone_key, p_app_build, p_slept_from,
                                  p_phone_model, p_android, p_power);
end $$;

revoke all on function public.guard_beat_ticket(text, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text, jsonb) from public;
grant execute on function public.guard_beat_ticket(text, uuid, timestamptz, double precision, double precision, real, int, boolean, jsonb, boolean, uuid, text, timestamptz, text, text, jsonb) to anon, authenticated;

-- ---------- 11. Permisos ----------
revoke all on function private.return_answer_minutes() from public, anon, authenticated;
revoke all on function private.return_repeat_count() from public, anon, authenticated;
revoke all on function private.return_repeat_days() from public, anon, authenticated;
revoke all on function private.return_label(text) from public, anon, authenticated;
revoke all on function private.return_span(uuid, text, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.return_check(text, text, int, timestamptz, timestamptz, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.return_slack() from public, anon, authenticated;
revoke all on function private.alert_needs_person(uuid) from public, anon, authenticated;
revoke all on function private.alert_return_holds(uuid) from public, anon, authenticated;
revoke all on function private.alert_return_join(uuid, text) from public, anon, authenticated;
revoke all on function private.power_clean(jsonb, timestamptz) from public, anon, authenticated;
revoke all on function private.beats_steady(uuid, int) from public, anon, authenticated;
revoke all on function private.alert_cause_end(uuid, timestamptz, timestamptz) from public, anon, authenticated;
revoke all on function private.alert_cause_resume(uuid) from public, anon, authenticated;
revoke all on function private.alert_cause_thaw(uuid) from public, anon, authenticated;
revoke all on function private.alert_return_close(uuid, uuid, text, text, uuid) from public, anon, authenticated;
revoke all on function private.alert_return_case(uuid, uuid, text, text, text) from public, anon, authenticated;
revoke all on function private.alert_return_settle(uuid) from public, anon, authenticated;
revoke all on function private.alert_return_tick() from public, anon, authenticated;
revoke all on function private.alert_cause_over(public.alerts) from public, anon;
-- alert_status la llama (y alert_status la usan las columnas calculadas que lee la app): igual que alert_level.
grant execute on function private.alert_cause_over(public.alerts) to authenticated;
revoke all on function private.alert_return_data(uuid) from public, anon;
