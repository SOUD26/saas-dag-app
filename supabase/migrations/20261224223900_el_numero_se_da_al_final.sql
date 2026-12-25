-- Paso 2 de 2 (el 1 es 20261224223700_como_se_nombra_un_caso.sql). El número de caso se da al final de la acción y en un solo lugar.
-- Diseño: docs/disenos/numero-de-caso.md. Pruebas: supabase/tests/numero_de_caso.sql y supabase/tests/dos_conexiones/numero_ocupado.sh.
--
-- Corrección: trg_alert_number se apunta cuando la alerta nace o cambia, y corre justo antes de guardar. Mira cómo quedó y, si es un
-- caso, private.alert_number le pone número. Después de tomar la numeración la acción ya no espera a nadie.
-- Se borran los otros dos sitios que lo decidían (private.alert_becomes_case y private.consequence_gives_case_no); una consecuencia
-- solo existe en una falta, y la falta ya recibió su número al cerrarse.
-- La migración no reparte números a lo ya guardado.
-- barrera: quita líneas de private.alert_assign_case_no: solo queda el pánico; lo demás lo numera private.alert_number al final
-- barrera: quita líneas de private.alert_born_case: la lista de hechos escrita en la función pasa a private.alert_kinds.born_case
-- barrera: quita líneas de private.hand_cut_after_close: "Sigue en el caso" se escribe en private.hand_cut_note, cuando el número ya existe
-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Una función que ya empezó sigue con su texto viejo hasta el final. La de antes del paso 1 busca el número a mitad de la acción, y
-- desde aquí ya no lo encontraría. Se espera a que terminen, sin ocupar ninguna tabla.
do $$
declare
  v_antes text[];
begin
  select array_agg(l.virtualtransaction) into v_antes
    from pg_locks l join pg_stat_activity s on s.pid = l.pid
   where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
     and l.pid <> pg_backend_pid() and s.datname = current_database() and s.backend_type <> 'autovacuum worker';
  for i in 1..600 loop
    if not exists (select 1 from pg_locks l where l.locktype = 'virtualxid' and l.granted and l.virtualxid = l.virtualtransaction
                                              and l.virtualtransaction = any (v_antes)) then return; end if;
    perform pg_sleep(0.1);
  end loop;
  raise exception 'Algo que empezó antes de publicar no terminó en un minuto: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- ───────────────────────── 2. Las funciones ─────────────────────────
create function private.alert_number_last() returns trigger language plpgsql security definer set search_path = '' as $$
declare
  a public.alerts%rowtype;
begin
  -- Nacer siendo un caso se mira solo al nacer; el pánico pide su número al nacer, sin esperar (private.alert_assign_case_no).
  if tg_op = 'INSERT' and new.source <> 'panic' and private.alert_born_case(new) then
    perform private.alert_number(new.id);
    return null;
  end if;
  select * into a from public.alerts where id = new.id;
  if private.alert_is_case(a) then perform private.alert_number(new.id); end if;
  return null;
end $$;
revoke all on function private.alert_number_last() from public, anon, authenticated;

create or replace function private.alert_born_case(a public.alerts) returns boolean language sql stable set search_path = '' as $$
  select not private.new_alert_engine(a.company_id) or (select k.born_case from private.alert_kinds k where k.kind = a.kind) $$;

create or replace function private.alert_assign_case_no() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.case_no is null and new.source = 'panic'
     and not exists (select 1 from public.alerts a where a.source = new.source and a.source_id = new.source_id) then
    new.case_no := private.next_case_no(new.company_id, false);
  end if;
  return new;
end $$;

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
  return null;
exception when others then
  perform private.server_error('hand_cut_after_close', sqlerrm); -- el latido del guarda nunca se pierde por esto
  return null;
end $function$;

-- La alerta vieja dice en qué caso sigue cuando la nueva recibe su número.
create function private.hand_cut_note() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select o.company_id, o.id, o.site_id, 'Sistema', 'system', 'note',
         'El teléfono volvió después de cerrarla y registró: ' || private.return_label(r.phone_reason) || '. Sigue en el caso #' || new.case_no || ', con el administrador.'
    from public.alerts o join public.alert_returns r on r.alert_id = new.id
   where o.id = new.related_alert_id and new.source_id = md5('hand_cut|' || o.id::text)::uuid;
  return null;
end $$;
revoke all on function private.hand_cut_note() from public, anon, authenticated;

-- ───────────────────────── 3. Las tablas, tomadas lo menos posible ─────────────────────────
-- Las dos a la vez, en el mismo intento: si se tomara primero la de alertas y después la otra, quien esté leyendo la otra dejaría
-- cerradas las alertas, y con ellas el pánico.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  -- Menos del segundo que la base tarda en ver un choque: si alguien tiene una de las dos y pide la otra, quien cede es la publicación.
  perform set_config('lock_timeout', '800ms', true);
  for i in 1..10 loop
    begin
      lock table public.alerts, public.case_consequences in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'Las tablas de alertas están ocupadas: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'Las tablas de alertas siguieron ocupadas después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;
create trigger trg_hand_cut_note after update on public.alerts for each row
  when (old.case_no is null and new.case_no is not null and new.related_alert_id is not null and new.source = 'presence') execute function private.hand_cut_note();

drop trigger trg_alert_becomes_case on public.alerts;
drop function private.alert_becomes_case();
drop trigger trg_consequence_case_no on public.case_consequences;
drop function private.consequence_gives_case_no();
create constraint trigger trg_alert_number after insert or update on public.alerts deferrable initially deferred
  for each row when (new.case_no is null) execute function private.alert_number_last();
