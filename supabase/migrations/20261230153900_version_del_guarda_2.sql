-- La versión del guarda sobre una falta la lee solo quien la decide (regla base 36). Paso 2 de 2: vacía las copias viejas e impide que vuelvan.
-- Diseño: docs/disenos/version-del-guarda-en-la-conversacion.md.
-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Un desacuerdo que empezó con el texto viejo todavía escribe la copia. Se espera a que termine, sin ocupar ninguna tabla.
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

-- ───────────────────────── 2. Vaciar la copia y cerrarla ─────────────────────────
-- El texto está en el historial desde el primer día: la tabla y su historial nacieron juntos y los escribe la misma función. Si a alguna fila le
-- faltara, se copia antes. La columna sigue, vacía, porque la app sin actualizar todavía la pide; se quita en otro PR.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  for i in 1..10 loop
    begin
      perform set_config('lock_timeout', '2s', true);
      insert into public.case_consequence_events (company_id, alert_id, site_id, guard_id, kind, actor_id, actor_name, actor_role, consequence_kind, note, created_at)
      select c.company_id, c.alert_id, c.site_id, c.guard_id, 'disagreed', c.guard_id, (select p.full_name from public.profiles p where p.id = c.guard_id), 'guard', c.kind,
             c.guard_comment, coalesce(c.answered_at, c.decided_at)
        from public.case_consequences c
       where c.guard_comment is not null
         and not exists (select 1 from public.case_consequence_events e where e.alert_id = c.alert_id and e.kind = 'disagreed' and e.note = c.guard_comment);
      update public.case_consequences set guard_comment = null where guard_comment is not null;
      alter table public.case_consequences add constraint case_consequences_guard_comment_empty check (guard_comment is null);
      exit;
    exception when lock_not_available then
      if i = 10 then
        raise exception 'La tabla de consecuencias siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
      end if;
      raise notice 'Tabla ocupada, intento % de 10', i;
    end;
    perform pg_sleep(3);
  end loop;
  perform set_config('lock_timeout', v_antes, true);
end $$;
comment on column public.case_consequences.guard_comment is 'Sin uso: siempre vacía. Lo que escribió el guarda está en case_consequence_events (disagreed) y lo lee quien diga private.is_fault_reply_recipient.';
