-- La falta la decide solo la administración. Paso 2 de 2: pone el candado y borra las dos que ya nadie llama.
-- Diseño: docs/disenos/quien-decide-la-falta.md. Si este paso no entra, el cierre ya pregunta quién decide (20261230132700)
-- y las demás pantallas terminan una alerta como hoy.
-- ───────────────────────── 1. Que termine lo que venía de antes ─────────────────────────
-- Una función que ya empezó sigue con su texto viejo: cierra sin preguntar y llama a las que se borran aquí. Se espera a que terminen, sin ocupar
-- ninguna tabla.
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

-- barrera: quita líneas de private.alert_case_sync: la hora en que terminó se copia junto con quién la terminó
-- ───────────────────────── 2. El candado ─────────────────────────
CREATE OR REPLACE FUNCTION private.alert_case_sync()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_close boolean := false;
  v_leave boolean := false;  -- quiso terminarla quien no decide: queda por decidir
  v_undecided boolean;
  v_fault boolean;           -- hay una falta de por medio
  v_by uuid;
  v_name text;
  v_note text;
  v_key text;
begin
  if tg_op = 'INSERT' then
    if new.guard_id is not null and new.suggested_fault is null then
      new.suggested_fault := case
        when new.source = 'late_start' and new.severity = 'orange' then 'late'
        when new.source in ('photo', 'photo_gap') then 'photo_missing'
        when new.source = 'round' and new.kind = 'ronda_fuera_del_sitio' then 'off_site'
        when new.source = 'round' and new.kind = 'ronda_sin_ubicacion' then null
        when new.source = 'round' then 'round_missed'
        else null end;
    end if;
    new.review_pending := new.suggested_fault is not null and new.reviewed_at is null and new.resolved_at is null;
    v_close := new.reviewed_at is not null and new.case_state <> 'closed';
  elsif old.case_state <> 'closed' then
    -- Una falta solo la termina quien la decide (regla base 36), venga el cambio de la pantalla que venga.
    v_undecided := private.fault_undecided(old);
    v_fault := v_undecided or coalesce(old.suggested_fault, new.suggested_fault) is not null;
    if new.case_state = 'closed' and new.closed_by is not null then
      -- Decidir: cerrar con resultado y con nombre.
      v_leave := not private.fault_decides(old, new.case_outcome);
      v_by := new.closed_by;
      v_note := new.case_note;
    elsif new.reviewed_at is not null and old.reviewed_at is null then
      -- Darla por vista desde otra pantalla (abrió la foto, resolvió el relevo) no es decidir, tampoco si es el administrador.
      -- Sin nombre es el sistema: un dato la desmintió y se cierra, salvo que alguien ya la haya dejado por decidir.
      v_leave := case when new.reviewed_by is null then v_undecided else v_fault end;
      v_close := not v_leave and new.case_state <> 'closed';
      v_by := new.reviewed_by;
      v_note := coalesce(new.review_note, new.case_note);
    elsif new.case_state = 'closed' or new.resolved_at is null and old.resolved_at is not null then
      -- El sistema la cierra directo, o le borra la hora en que terminó.
      v_leave := v_undecided;
      v_note := new.case_note;
    elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
      -- El problema terminó solo (el guarda llegó tarde): ya no hay a qué ir, pero eso no dice si hubo falta.
      v_close := not v_fault;
      if v_fault then new := private.fault_left(new, new.resolved_note, null); end if;
    end if;
    if v_leave then
      new.suggested_fault := coalesce(old.suggested_fault, new.fault_type);
      new.review_pending := old.review_pending;
      new.case_state := old.case_state; new.case_outcome := old.case_outcome; new.fault_type := old.fault_type; new.case_note := old.case_note;
      new.closed_at := old.closed_at; new.closed_by := old.closed_by; new.closed_name := old.closed_name; new.closed_role := old.closed_role;
      new.reviewed_at := old.reviewed_at; new.reviewed_by := old.reviewed_by; new.review_outcome := old.review_outcome; new.review_note := old.review_note;
      new.resolved_at := old.resolved_at; new.resolved_by := old.resolved_by; new.resolved_name := old.resolved_name; new.resolved_note := old.resolved_note;
      new := private.fault_left(new, v_note, v_by);
      -- El dato queda en el caso, una sola vez: si la función que lo trae ya lo escribió, no se repite.
      v_note := rtrim(v_note, '. ');
      if v_by is not null then select p.full_name into v_name from public.profiles p where p.id = v_by; end if;
      v_key := case when v_by is not null and new.source = 'photo' then coalesce(v_name, 'Alguien') || ' vio la foto' else v_note end;
      if v_key <> '' and not exists (select 1 from public.alert_messages m where m.alert_id = new.id and strpos(lower(m.body), lower(v_key)) > 0) then
        insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
        values (new.company_id, new.id, new.site_id, 'Sistema', 'system', 'timeline',
                left(case when v_by is null then v_note
                          when new.source = 'photo' then v_key || ' a las ' || private.hora(new.company_id, now())
                          else coalesce(v_name, 'Alguien') || ', a las ' || private.hora(new.company_id, now()) || ': ' || v_note end, 550)
                || '. Falta que la administración decida.');
      end if;
    end if;
  end if;
  if v_close then
    new.case_state := 'closed';
    new.case_outcome := 'justified';
    new.fault_type := null;
    new.case_note := left(coalesce(new.review_note, new.resolved_note, 'Cerrada automáticamente'), 300);
    new.closed_at := coalesce(new.reviewed_at, new.resolved_at, now());
    new.closed_by := new.reviewed_by;
    new.closed_name := case when new.reviewed_by is null then 'Sistema'
                            else (select p.full_name from public.profiles p where p.id = new.reviewed_by) end;
    new.closed_role := case when new.reviewed_by is null then 'system'
                            else coalesce((select case p.role::text when 'supervisor' then 'supervisor'
                                                                   when 'monitoreo' then 'monitor'
                                                                   when 'guard' then 'guard' else 'admin' end
                                             from public.profiles p where p.id = new.reviewed_by), 'admin') end;
    new.review_pending := false;
    if new.resolved_at is null then
      new.resolved_at := new.closed_at;
      new.resolved_by := new.reviewed_by;  -- quién la terminó, no solo cuándo (private.ended_by_person_at)
    end if;
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    new.reviewed_at := coalesce(new.reviewed_at, new.closed_at);
    new.review_outcome := coalesce(new.review_outcome, 'justified');
  end if;
  -- Regla única (2026-12-19): cerrado = cerrado en TODAS las columnas, también cuando alguien pone case_state = 'closed'
  -- directo (cierres de sistema). Antes quedaba resolved_at vacío y la app del guarda lo veía abierto.
  -- Solo al ENTRAR a cerrado (o nacer cerrado): los caminos que reabren limpiando fechas no se tocan aquí.
  if new.case_state = 'closed' and (tg_op = 'INSERT' or old.case_state is distinct from 'closed') then
    new.closed_at := coalesce(new.closed_at, now());
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
    if new.resolved_name is null then new.resolved_name := coalesce(new.closed_name, 'Sistema'); end if;
    if new.reviewed_at is null then
      new.reviewed_at := new.closed_at;
      new.review_outcome := coalesce(new.review_outcome, 'justified');
    end if;
    new.review_pending := false;
  end if;
  return new;
end $function$;

-- ───────────────────────── 3. Borrar ─────────────────────────
drop function private.closed_by_person(public.alerts);
drop function private.fault_to_decide(uuid, text, text);
