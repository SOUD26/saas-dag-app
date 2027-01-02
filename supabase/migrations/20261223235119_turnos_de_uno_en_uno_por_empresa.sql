-- Turnos de una empresa: se guardan de uno en uno. Dos turnos de la misma persona a la vez nunca dan "deadlock detected".
--
-- CAUSA (capa SQL, turnos). La regla "una persona no tiene dos turnos a la vez" la cumple la restricción
-- shifts_no_overlap (exclusión). Una exclusión se comprueba DESPUÉS de guardar la fila: con dos escrituras a la vez para
-- la misma persona, cada una guarda la suya y luego espera a la otra para comprobar; se esperan entre sí y Postgres corta
-- a una con "deadlock detected" tras 1 segundo. Nadie ordenaba esas escrituras: el candado de mandar a cubrir
-- (private.cover_lock) es por sitio, y aquí son dos sitios. Pasaba al mandar a cubrir, al cambiar a quien va, y en las
-- altas, cambios de horario, de persona y reactivaciones directas del panel.
-- Se veía así: dos supervisores mandan a Pedro a cubrir dos sitios en el mismo instante; uno entra y el otro, en vez de
-- "Esa persona ya tiene un turno a esa hora", ve un error técnico (diagnosticos/interbloqueo-dos-envios-mismo-guarda.md).
--
-- CORRECCIÓN. Un candado por EMPRESA (private.shift_write_lock), tomado en la tabla antes de guardar cualquier fila que
-- pueda chocar: vale para todas las puertas y no hay que acordarse de pedirlo en cada función. Las escrituras de turnos
-- de una empresa pasan de una en una: la segunda espera a que la primera confirme, y entonces la restricción la rechaza
-- limpio (exclusion_violation), que es lo que ya se convierte en el mensaje normal.
-- Por qué por empresa y no por persona (1.ª revisión del PR 228, F1): un candado por persona se toma fila por fila, así
-- que dos órdenes con las mismas personas en orden contrario se cruzaban ENTRE SÍ por los candados, aunque sus turnos no
-- se encimaran (29 de 40; antes de este cambio, 0). Una orden es de una sola empresa (lo exigen los permisos de shifts),
-- así que con un candado por empresa toma uno solo y no hay orden que cruzar.
-- Precio: dos personas de la misma empresa que guardan turnos en el mismo instante se atienden una tras otra. Guardar un
-- turno dura milésimas; cancelar no espera.
-- No es un reintento ni una espera con tiempo: no cambia qué se acepta ni qué se rechaza, solo el orden.
--
-- Cuándo se toma: al dar de alta un turno vivo, y al cambiar de persona, de horario o reactivar uno cancelado. Cancelar o
-- cambiar otra cosa no puede chocar con nadie y no lo toma (los relojes que cancelan turnos no esperan por esto).
-- Orden con los demás candados: se toma después del candado del sitio (private.cover_lock) y ninguna ruta pide un candado
-- de sitio después de escribir un turno. Quien escriba una función nueva que guarde un turno y después tome otro candado
-- debe mirar este orden.
create or replace function private.shift_write_lock(p_company uuid) returns void
language sql set search_path = ''
as $$ select pg_advisory_xact_lock(hashtextextended('shift-company:' || p_company::text, 0)) $$;
revoke all on function private.shift_write_lock(uuid) from public, anon, authenticated;

-- security definer: el disparador corre a nombre de quien escribe (el administrador desde el panel), que no tiene permiso
-- sobre las funciones privadas.
create or replace function private.trg_shift_write_lock() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.guard_id is not null and not coalesce(new.cancelled, false)
     and (tg_op = 'INSERT'
          or new.guard_id is distinct from old.guard_id
          or new.starts_at is distinct from old.starts_at
          or new.ends_at is distinct from old.ends_at
          or coalesce(old.cancelled, false)) then
    perform private.shift_write_lock(new.company_id);
  end if;
  return new;
end $$;
revoke all on function private.trg_shift_write_lock() from public, anon, authenticated;

drop trigger if exists trg_shifts_write_lock on public.shifts;
create trigger trg_shifts_write_lock before insert or update of guard_id, starts_at, ends_at, cancelled on public.shifts
  for each row execute function private.trg_shift_write_lock();

-- ───────────── Quien llegó sin señal y se queda (R18): mira si tiene otro turno con el candado ya tomado ─────────────
-- Igual que en 20261223073700, más una línea. Antes miraba si la persona tenía otro turno a esa hora ANTES de esperar su
-- vez: si el panel le estaba guardando uno en ese instante no lo veía, y al pasarle el turno de cobertura salía el error
-- crudo de la restricción (23P01). Ahora espera primero y mira después; si ya tiene otro, el de cobertura queda como está.
CREATE OR REPLACE FUNCTION private.cover_keep(p_mine uuid, p_other uuid, p_at timestamp with time zone)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.shift_events%rowtype;
  o public.shift_events%rowtype;
  v_site text;
  v_text text;
  v_id uuid;
  u uuid;
begin
  select * into m from public.shift_events where id = p_mine;
  -- Esto también cambia quién va: mismo candado y mismo orden que mandar a alguien.
  perform private.cover_lock(m.site_id);
  select * into o from public.shift_events where id = p_other;
  select name into v_site from public.sites where id = m.site_id;
  -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: si al cambiarlo pasó al otro, vuelve a quien se queda.
  -- Si mientras tanto le dieron otro turno a esa hora, el de cobertura queda como está: quién cubre lo dicen los eventos.
  -- Mira si tiene otro turno DESPUÉS de esperar su vez para escribir turnos: así ve el que el panel le estaba guardando en
  -- ese instante, y no choca con él.
  perform private.shift_write_lock(m.company_id);
  update public.shifts t set guard_id = m.covered_by
   where t.id = m.shift_id and coalesce(t.notes, '') like 'Cobertura:%' and t.guard_id is distinct from m.covered_by
     and not exists (select 1 from public.shifts z where z.guard_id = m.covered_by and not z.cancelled and z.id <> t.id
                      and tstzrange(z.starts_at, z.ends_at) && tstzrange(t.starts_at, t.ends_at));
  v_text := coalesce(m.covered_by_name, 'Quien cubría') || ' ya estaba en el puesto desde las ' || private.hora(m.company_id, p_at)
            || ' (su aviso entró tarde por falta de señal): ' || coalesce(o.covered_by_name, 'quien iba en camino') || ' ya no tiene que ir.';
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason, ref_id, source_id)
  values (o.company_id, o.site_id, o.shift_id, o.guard_id, 'cover_ended', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500), o.id, o.id);
  insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name, actor_role, reason,
                                   covered_by, covered_by_name, cover_from, cover_kind)
  values (m.company_id, m.site_id, m.shift_id, m.guard_id, 'covered', 'app', clock_timestamp(), m.covered_by, m.covered_by_name, m.cover_kind, left(v_text, 500),
          m.covered_by, m.covered_by_name, m.cover_from, m.cover_kind)
  returning id into v_id;
  with mine as (
    update public.alerts a set cover_event = v_id, cover_by = m.covered_by, cover_name = m.covered_by_name
     where a.cover_event = o.id and a.case_state <> 'closed' returning a.id, a.company_id, a.site_id)
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select k.company_id, k.id, k.site_id, 'Sistema', 'system', 'timeline', v_text from mine k;
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (m.company_id, m.covered_by, 'shift_cover_ended', o.covered_by, v_site || ' · ' || v_text);
  -- A quien iba en camino y, si lo mandó otra persona, también a ella.
  for u in select distinct q from unnest(array[o.covered_by, o.actor_id]) q where q is not null and q <> m.covered_by loop
    perform private.push_enqueue(u, o.company_id, 'alert', '✅ ' || coalesce(m.covered_by_name, 'Quien cubría') || ' ya está en ' || v_site, v_text,
      'cover_kept:' || o.id::text || ':' || u::text, jsonb_build_object('site_id', o.site_id, 'shift_id', o.shift_id), interval '12 hours');
  end loop;
  return v_id;
end $function$;
