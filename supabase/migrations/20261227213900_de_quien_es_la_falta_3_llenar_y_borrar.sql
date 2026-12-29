-- Parte 3 de 3 (antes: 20261227213300 y 20261227213700). De quién es la falta en un caso de puesto: se llena lo de antes y se borra lo que sobra.
-- Diseño: docs/disenos/de-quien-es-la-falta.md. Pruebas: supabase/tests/de_quien_es_la_falta.sql.

-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Una función que ya empezó sigue con su texto viejo hasta el final: cierra casos sin escribir a la persona de la falta y usa lo que aquí se borra.
-- Se espera a que terminen todas, sin ocupar ninguna tabla. Si alguna no termina en un minuto, no se cambia nada.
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

-- ───────────────────────── 2. Quién tenía cada turno ─────────────────────────
-- La bitácora ya dice qué guarda pasó a cuál y a qué hora, sin decir el turno. Un guarda no puede tener dos turnos a la vez: el turno es el que
-- corría a esa hora y hoy es de quien lo recibió, y de ahí se camina hacia atrás. Solo los turnos cerca de un caso sin cerrar.
with recursive t as (
  select sh.id, sh.company_id, sh.site_id, sh.starts_at, sh.ends_at, sh.guard_id from public.shifts sh
   where not sh.cancelled and exists (select 1 from public.alerts a where a.site_id = sh.site_id and a.source in ('relief', 'late_start') and a.case_state <> 'closed'
                                         and a.created_at between sh.starts_at - interval '1 day' and sh.ends_at + interval '1 day')
), c as (
  select t.id as shift_id, t.company_id, t.site_id, t.starts_at, t.guard_id as new_id, g.old_id, g.actor, g.at, 1 as n
    from t cross join lateral (
      select private.try_uuid(substring(l.detail from 'guard_id: ([0-9a-f-]{36}) → ')) as old_id, l.actor, l.at from public.audit_log l
       where l.company_id = t.company_id and l.action = 'shift_updated' and l.target_user = t.guard_id and l.detail like '%guard_id: %'
         and l.at > t.starts_at and l.at < t.ends_at order by l.at desc limit 1) g
  union all
  select c.shift_id, c.company_id, c.site_id, c.starts_at, c.old_id, g.old_id, g.actor, g.at, c.n + 1
    from c cross join lateral (
      select private.try_uuid(substring(l.detail from 'guard_id: ([0-9a-f-]{36}) → ')) as old_id, l.actor, l.at from public.audit_log l
       where l.company_id = c.company_id and l.action = 'shift_updated' and l.target_user = c.old_id and l.detail like '%guard_id: %'
         and l.at > c.starts_at and l.at < c.at order by l.at desc limit 1) g
   where c.n < 20
), nuevos as (
  insert into public.shift_guard_changes (company_id, site_id, shift_id, old_guard_id, new_guard_id, changed_by, changed_at)
  select c.company_id, c.site_id, c.shift_id, o.id, c.new_id, p.id, c.at
    from c join public.profiles o on o.id = c.old_id left join public.profiles p on p.id = c.actor
   where not exists (select 1 from public.shift_guard_changes x where x.shift_id = c.shift_id and x.old_guard_id = c.old_id and x.new_guard_id = c.new_id and x.changed_at = c.at)
  returning shift_id)
select count(*) from nuevos;
select private.shift_snapshot_refresh(x.shift_id) from (select distinct shift_id from public.shift_guard_changes) x;

-- ───────────────────────── 3. De quién es la falta en lo que ya está ─────────────────────────
-- Cerrado con falta: es de la persona que ya la tiene en su historial. Nada cambia para ella; si no era, la administración lo reabre y sale quien es.
update public.alerts set fault_guard_id = guard_id where case_state = 'closed' and case_outcome = 'fault' and fault_guard_id is null and guard_id is not null;
-- Los mensajes de resultado, consecuencia y versión de una falta son de esa misma persona.
update public.alert_messages m set fault_guard_id = a.guard_id from public.alerts a
 where a.id = m.alert_id and a.guard_id is not null and m.fault_guard_id is null and m.author_role <> 'system'
   and m.kind in ('resolved', 'changed', 'reopened', 'consequence', 'fault_reply')
   and exists (select 1 from public.alert_case_events e where e.alert_id = a.id and e.outcome = 'fault');
-- Abierto o por decidir: se le pregunta a la dueña. No suena ni manda avisos.
select private.case_faults_tick();

-- ───────────────────────── 4. Lo que sobra ─────────────────────────
-- Con gente adentro: se espera 2 segundos por la primera tabla y las otras se toman solo si están libres. Si no se puede, se sueltan, se dejan
-- 3 segundos para que entre lo que estaba esperando y se intenta otra vez. 
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.alert_messages in access exclusive mode;
      lock table public.alerts in access exclusive mode nowait;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de alertas o de mensajes está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de alertas o de mensajes siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Escribía la falta del otro cuando el caso cambiaba de conversación: ya no se pierde.
drop trigger trg_duty_fault_keep on public.alerts;
drop function private.duty_fault_keep();
drop function private.case_missing_guard(public.alerts, uuid);
-- La rama del guarda no entregaba nada (pregunta a alerts, y ahí él no tiene lectura). Su única puerta es public.guard_alert_threads.
drop policy alert_messages_select on public.alert_messages;
create policy alert_messages_select on public.alert_messages for select to authenticated using (
  (select private.user_role()) = 'super_admin'
  or company_id = (select private.my_admin_company())
  or site_id = any ((select private.my_supervised_sites())::uuid[])
  or company_id = (select private.monitor_company())
  or site_id is null and company_id = (select private.my_supervisor_company())
     and exists (select 1 from public.alerts al where al.id = alert_messages.alert_id and al.source = 'panic' and al.site_id is null));
