-- El caso dice también a cuántos NO les ha salido el SMS del pánico, y la cuenta puede bajar (2026-12-22, notas M1 y M2 de
-- la revisión del PR 191).
-- Causa común: el teléfono sabía el estado de cada número, pero lo resumía en dos cuentas (enviados y confirmados). El que
-- no salió por falta de línea no estaba en ninguna, así que nadie lo decía. Y como dos cuentas pueden llegar cruzadas, la
-- base se quedaba con la mayor: si después se sabía que a uno no le había salido, el caso seguía diciendo "enviado a 3".
-- Corrección: el teléfono manda la cuenta completa (enviados, confirmados, saliendo, los que faltan y los que no se sabe) con un número de orden que sube
-- con cada cambio (PanicLaneRule.tally). La base guarda la última, no la mayor.
--   1. panic_events.sms_sending, sms_missing, sms_unknown, sms_rev y sms_told_at; sms_total puede ser 0 (no le ha salido a nadie).
--   2. private.panic_sms_note sigue siendo la única que anota la cuenta.
--   3. panic_lane_sms y panic_sms_report reciben datos opcionales. Un APK anterior sigue sirviendo sin ellos: se guarda lo
--      último que dijo, y lo demás queda sin saberse (null).
-- Orden de publicación: primero la migración, después el APK. Un APK nuevo con la base anterior recibe "no existe" y lo
-- reintenta sin frenar nada: ni el pánico ni el SMS dependen de esto.

alter table public.panic_events add column if not exists sms_sending int;
alter table public.panic_events add column if not exists sms_missing int;
alter table public.panic_events add column if not exists sms_unknown int;
alter table public.panic_events add column if not exists sms_rev int;
alter table public.panic_events add column if not exists sms_told_at timestamptz;
alter table public.panic_events drop constraint if exists panic_events_sms_check;
alter table public.panic_events add constraint panic_events_sms_check
  check (sms_total is null or (sms_total between 0 and 500 and sms_confirmed between 0 and sms_total
         and coalesce(sms_sending, 0) between 0 and 500 and coalesce(sms_missing, 0) between 0 and 500
         and coalesce(sms_unknown, 0) between 0 and 500
         and sms_total + coalesce(sms_sending, 0) + coalesce(sms_missing, 0) + coalesce(sms_unknown, 0) > 0));
comment on column public.panic_events.sms_total is
  'A cuántos números les salió el SMS de respaldo. null = no mandó SMS o no lo ha dicho (APK anterior); 0 = no consta que le haya salido a nadie.';
comment on column public.panic_events.sms_sending is
  'A cuántos les estaba saliendo: la red todavía no contestaba. No es "no le salió". null = el APK no lo dice.';
comment on column public.panic_events.sms_missing is
  'A cuántos con seguridad no les ha salido (sin línea, o el teléfono no lo aceptó). null = el APK no lo dice.';
comment on column public.panic_events.sms_unknown is
  'De cuántos no se sabe si salió: la app murió justo al entregarlo y nadie contestó. null = el APK no lo dice.';
comment on column public.panic_events.sms_rev is
  'Orden de la cuenta que dio el teléfono: solo se guarda una más nueva. null = APK que no lo manda.';
comment on column public.panic_events.sms_told_at is
  'Cuándo llegó la última cuenta. El teléfono puede quedarse sin señal después: la cuenta vale para esa hora.';

drop function if exists public.panic_lane_sms(text, uuid, int, int, timestamptz);
drop function if exists public.panic_sms_report(uuid, int, int, timestamptz);
drop function if exists private.panic_sms_note(uuid, uuid, int, int, timestamptz);

create or replace function private.panic_sms_note(
  p_id uuid, p_sender uuid, p_confirmed int, p_total int, p_at timestamptz,
  p_sending int, p_missing int, p_unknown int, p_rev int)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_total is null or p_confirmed is null or p_total not between 0 and 500 or p_confirmed not between 0 and p_total
     or coalesce(p_sending, 0) not between 0 and 500 or coalesce(p_missing, 0) not between 0 and 500
     or coalesce(p_unknown, 0) not between 0 and 500
     or p_total + coalesce(p_sending, 0) + coalesce(p_missing, 0) + coalesce(p_unknown, 0) = 0 or p_rev < 0 then
    raise exception 'parámetros inválidos' using errcode = '22023';
  end if;
  if not exists (select 1 from public.panic_events e where e.id = p_id and e.sender_id = p_sender) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Con orden: manda la última cuenta, entera. Sin orden (APK anterior): lo último que dijo, sin perder confirmados (un
  -- "sí" de la red vale siempre). Sin cambio no se escribe: no refresca las pantallas de todos por nada.
  update public.panic_events e
     set sms_total = case when p_rev is null then greatest(p_total, e.sms_confirmed) else p_total end,
         sms_confirmed = case when p_rev is null then greatest(p_confirmed, e.sms_confirmed) else p_confirmed end,
         sms_sending = p_sending,
         sms_missing = p_missing,
         sms_unknown = p_unknown,
         sms_rev = p_rev,
         sms_told_at = now(),
         sms_at = coalesce(e.sms_at, case when p_confirmed > 0 then private.device_time(p_at) end)
   where e.id = p_id
     and case when p_rev is null
              then e.sms_rev is null
                   and (e.sms_total, e.sms_confirmed) is distinct from
                       (greatest(p_total, e.sms_confirmed), greatest(p_confirmed, e.sms_confirmed))
              else e.sms_rev is null or p_rev > e.sms_rev end;
end $$;
revoke all on function private.panic_sms_note(uuid, uuid, int, int, timestamptz, int, int, int, int) from public, anon, authenticated;

create or replace function public.panic_lane_sms(
  p_ticket text, p_id uuid, p_confirmed int, p_total int, p_at timestamptz default null,
  p_sending int default null, p_missing int default null, p_unknown int default null, p_rev int default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_guard uuid;
begin
  -- La misma llave que deja preguntar cómo va el pánico (panic_lane_state): vigente, y solo para el suyo.
  select t.guard_id into v_guard from private.panic_tickets t
   where t.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex') and t.issued_at > now() - interval '30 days';
  if not found then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.panic_sms_note(p_id, v_guard, p_confirmed, p_total, p_at, p_sending, p_missing, p_unknown, p_rev);
end $$;
revoke all on function public.panic_lane_sms(text, uuid, int, int, timestamptz, int, int, int, int) from public;
grant execute on function public.panic_lane_sms(text, uuid, int, int, timestamptz, int, int, int, int) to anon, authenticated;

create or replace function public.panic_sms_report(
  p_id uuid, p_confirmed int, p_total int, p_at timestamptz default null,
  p_sending int default null, p_missing int default null, p_unknown int default null, p_rev int default null)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if private.user_role() is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  perform private.panic_sms_note(p_id, (select auth.uid()), p_confirmed, p_total, p_at, p_sending, p_missing, p_unknown, p_rev);
end $$;
revoke all on function public.panic_sms_report(uuid, int, int, timestamptz, int, int, int, int) from public, anon;
grant execute on function public.panic_sms_report(uuid, int, int, timestamptz, int, int, int, int) to authenticated;
