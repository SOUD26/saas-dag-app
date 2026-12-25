-- Qué hecho es una alerta se guarda como dato (alerts.kind); el título queda solo para que lo lea la gente.
-- Diseño: docs/disenos/que-hecho-es-una-alerta.md. Pruebas: supabase/tests/hecho_antes_y_despues.sql (lo mismo que antes, paso a
-- paso), supabase/tests/hecho_de_la_alerta.sql y supabase/tests/una_regla_un_dueno.sql.
--
-- Causa: la alerta guardaba qué pasó solo como texto, y 37 funciones y la app lo averiguaban comparando el título, cada una a su
-- manera. Cambiar una palabra del título cambiaba lo que el sistema decide.
-- Corrección:
--   1. private.alert_kinds: un renglón por hecho, con lo que significa. Un hecho nuevo es un renglón nuevo.
--   2. private.alert_open es la única que crea alertas, y private.alert_fact la única que cambia su hecho y su título.
--   3. alerts.kind es obligatorio y no tiene valor de fábrica: quien crea una alerta dice qué hecho es o la base la rechaza.
--   4. Lo ya guardado se llena una sola vez, y antes de terminar se comprueba que el dato conteste lo mismo que el título.
-- Nadie ve, oye ni puede nada distinto. Ningún título cambia: la app ya instalada los sigue comparando.
-- El orden importa: todo lo que no necesita la tabla de alertas va antes de tomarla, para tenerla ocupada lo menos posible.
-- barrera: quita líneas de private.cover_arrival_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.duty_end: el alta directa pasa a private.alert_open y el cambio de título a private.alert_fact, que cambia también el hecho; los demás datos de la alerta los cambia la misma función en la línea siguiente
-- barrera: quita líneas de private.duty_fault_case: el alta directa pasa a private.alert_open y el cambio de título a private.alert_fact, que cambia también el hecho
-- barrera: quita líneas de private.duty_phone_check: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.entry_alert_open: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.entry_insert: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.hand_cut_after_close: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.location_flag: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.overstay_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.panic_create: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.patrol_missed_alert: el alta directa pasa a private.alert_open y el cambio de título a private.alert_fact, que cambia también el hecho
-- barrera: quita líneas de private.patrol_record: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.phone_sleep_check: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.photo_request_alert: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.photo_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.post_empty_check: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.post_no_shift_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.post_short_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.presence_check: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.presence_just_track: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.relief_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.shift_end_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.shift_location_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.start_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.supervisor_idle_tick: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.verification_alert: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.add_log_entry: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.close_shift_absence: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.guard_phone_claim: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.novelty_to_incident: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.photo_cannot_leave: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.photo_submit: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de public.report_rejected_op: el alta directa pasa a private.alert_open y el cambio de título a private.alert_fact, que cambia también el hecho
-- barrera: quita líneas de public.submit_incident_report: el alta directa y su aviso repetido (on conflict) pasan a private.alert_open, con los mismos datos
-- barrera: quita líneas de private.alert_one_case: el título, el color y el detalle de la alerta que junta los cambia private.alert_fact, junto con el hecho
-- barrera: quita líneas de private.patrol_tick: se borra la variable del título, que ya nadie leía: lo pone private.patrol_missed_alert
-- barrera: quita líneas de private.photo_request_outcome: el título y el color los cambia private.alert_fact, junto con el hecho
-- barrera: quita líneas de private.post_guard_back: el título, el detalle y el color los cambia private.alert_fact, junto con el hecho
-- barrera: quita líneas de public.phone_grant_decide: la lista de títulos que se resuelven aprobando el teléfono pasa a private.alert_kinds.phone_grant
-- barrera: quita líneas de public.phone_grant_info: la lista de títulos que se resuelven aprobando el teléfono pasa a private.alert_kinds.phone_grant
-- barrera: quita líneas de private.alert_kind: la lista de procedencias y títulos pasa a private.alert_kinds.rule
-- barrera: quita líneas de private.alert_once: la lista de títulos que avisan una sola vez pasa a private.alert_kinds.once
-- barrera: quita líneas de private.attend_applies: las procedencias en que no vale decir "voy" pasan a private.alert_kinds.on_way
-- ───────────────────────── 1. Los hechos ─────────────────────────
create table private.alert_kinds (
  kind        text primary key check (kind ~ '^[a-z_]+$'),
  rule        text not null references public.alert_rules (kind),  -- con qué regla va (a quién le suena y cuándo)
  post_empty  boolean not null default false,  -- dice que el puesto está solo
  needs_guard boolean not null default false,  -- hace falta mandar a alguien
  phone_grant boolean not null default false,  -- se resuelve aprobando el teléfono
  once        boolean not null default false,  -- avisa una sola vez: no repite ni sube
  on_way      boolean not null default true,   -- se puede decir "voy"
  saved_only  boolean not null default false,  -- solo para alertas guardadas antes de este cambio; ninguna nueva lo usa
  title       text not null                    -- cómo se lee hoy, para quien mire la tabla; no decide nada
);
comment on table private.alert_kinds is 'Qué hecho puede ser una alerta y qué significa cada uno. La leen private.alert_kind, case_post_empty, case_needs_guard, alert_once, attend_applies, alert_kind_card, alert_open y alert_fact.';
alter table private.alert_kinds enable row level security;
revoke all on private.alert_kinds from public, anon, authenticated;

insert into private.alert_kinds (kind, rule, post_empty, needs_guard, phone_grant, once, on_way, saved_only, title) values
  ('panic',                     'panic',                    false, false, false, false, false, false, 'PÁNICO'),
  ('puesto_sin_guarda',         'puesto_sin_guarda',        true , true , false, false, true , false, 'Puesto sin guarda'),
  ('puesto_sigue_sin_guarda',   'puesto_sigue_sin_guarda',  true , true , false, false, true , false, 'El puesto sigue sin guarda (30 min)'),
  ('relevo_sigue_sin_llegar',   'puesto_sigue_sin_guarda',  false, true , false, false, true , false, 'El relevo no llegó (30 min): … sigue en el puesto'),
  ('relevo_no_llego',           'relevo_no_llego',          false, false, false, false, true , false, 'El relevo no llegó'),
  ('relevo_sin_decision',       'relevo_no_llego',          false, false, false, false, true , false, 'El relevo no llegó (1 hora sin decisión)'),
  ('no_inicio_turno',           'no_inicio_turno',          false, false, false, false, true , false, 'El guarda no ha iniciado su turno'),
  ('puesto_no_entregado',       'puesto_no_entregado',      false, false, false, false, true , false, 'No entregó el puesto'),
  ('puesto_incompleto',         'puesto_incompleto',        false, false, false, false, true , false, 'Falta un guarda en el puesto'),
  ('arma_sin_licencia',         'relevo_sin_entrega',       false, false, false, false, true , false, 'Arma sin licencia vigente'),
  ('relevo_no_cuadra',          'relevo_sin_entrega',       false, false, false, false, true , false, 'El relevo no cuadra'),
  ('relevo_sin_entrega',        'relevo_sin_entrega',       false, false, false, false, true , false, 'Relevo sin entrega'),
  ('entrega_con_novedades',     'relevo_sin_entrega',       false, false, false, false, true , false, 'Entrega con novedades'),
  ('inventario_con_novedades',  'relevo_sin_entrega',       false, false, false, false, true , false, 'Inventario con novedades'),
  ('recepcion_con_novedades',   'relevo_sin_entrega',       false, false, false, false, true , false, 'Recepción con novedades'),
  ('sin_senales',               'sin_senales',              false, false, false, false, true , false, 'Sin señales del guarda'),
  ('fuera_del_puesto',          'fuera_del_puesto',         false, false, false, false, true , false, 'Guarda fuera del puesto'),
  ('sin_ubicacion',             'sin_ubicacion',            false, false, false, false, true , false, 'Guarda sin ubicación'),
  ('foto_pedida',               'foto_pedida',              false, false, false, false, true , false, 'Foto pedida: …'),
  ('foto_no_tomada',            'foto_no_tomada',           false, false, false, false, true , false, 'El guarda no pudo tomar la foto: …'),
  ('foto_sin_respuesta',        'foto_no_tomada',           false, false, false, false, true , false, 'Solicitud de foto sin respuesta: …'),
  ('foto_no_atendida',          'foto_no_tomada',           false, false, false, false, true , false, 'Solicitud de foto no atendida'),
  ('foto_no_enviada',           'foto_no_tomada',           false, false, false, false, true , false, 'Reporte con foto no enviado'),
  ('foto_no_pudo_salir',        'foto_no_tomada',           false, false, false, false, true , false, 'No pudo salir a tomar la foto'),
  ('foto_fuera_del_sitio',      'foto_no_tomada',           false, false, false, false, true , false, 'Foto tomada fuera del sitio'),
  ('sitio_sin_foto',            'otro',                     false, false, false, false, true , false, 'Sitio sin reporte con foto (y el del doble del máximo)'),
  ('verificacion_inicio',       'verificacion_inicio',      false, false, false, false, true , false, 'Inicio de turno …'),
  ('verificacion_de_nuevo',     'verificacion_inicio',      false, false, false, false, true , false, 'Re-verificación …'),
  ('inicio_fuera_del_sitio',    'verificacion_inicio',      false, false, false, false, true , false, 'Inicio de turno fuera del perímetro'),
  ('inicio_sin_ubicacion',      'verificacion_inicio',      false, false, false, false, true , false, 'Inicio de turno sin ubicación (… min)'),
  ('ronda_no_hecha',            'otro',                     false, false, false, false, true , false, 'Ronda no hecha'),
  ('ronda_incompleta',          'otro',                     false, false, false, false, true , false, 'Ronda incompleta'),
  ('rondas_no_hechas',          'otro',                     false, false, false, false, true , false, 'Rondas no hechas (…)'),
  ('rondas_seguidas',           'otro',                     false, false, false, false, true , false, 'Dos rondas seguidas sin hacer, Rondas seguidas sin hacer (…)'),
  ('ronda_fuera_del_sitio',     'otro',                     false, false, false, false, true , false, 'Ronda escaneada fuera del sitio'),
  ('ronda_hora_por_revisar',    'otro',                     false, false, false, false, true , false, 'Escaneo de ronda con hora por revisar'),
  ('ronda_ubicacion_falsa',     'otro',                     false, false, false, false, true , false, 'Ronda escaneada con ubicación falsa'),
  ('ronda_ubicacion_imprecisa', 'otro',                     false, false, false, false, true , false, 'Escaneo de ronda con ubicación imprecisa'),
  ('ronda_sin_ubicacion',       'otro',                     false, false, false, false, true , false, 'Escaneo de ronda sin ubicación'),
  ('trabajador_tras_el_cierre', 'otro',                     false, false, false, false, true , false, 'Trabajador dentro después del cierre'),
  ('no_salio_a_su_hora',        'otro',                     false, false, false, false, true , false, 'No ha salido a su hora'),
  ('permiso_obra',              'permiso_obra',             false, false, false, false, true , false, 'Permiso de obra por aprobar'),
  ('quien_cubria_no_llego',     'otro',                     false, false, false, false, false, false, 'Dijo que cubría y no ha llegado'),
  ('otro_telefono',             'otro',                     false, false, false, false, true , false, 'Guarda en otro teléfono'),
  ('siguio_en_otro_telefono',   'otro',                     false, false, false, false, true , false, 'Guarda siguió el turno en otro teléfono'),
  ('telefono_se_reinicio',      'otro',                     false, false, false, false, true , false, 'Teléfono del guarda se reinició'),
  ('app_dormida',               'otro',                     false, false, false, false, true , false, 'Sin señales · teléfono'),
  ('telefono_no_molestar',      'telefono_no_molestar',     false, false, false, false, true , false, 'Teléfono sin permiso «No molestar»'),
  ('registro_no_aceptado',      'registro_no_aceptado',     false, false, true , false, true , false, 'Registro no aceptado … (de versiones viejas)'),
  ('telefono_no_registrado',    'registro_no_aceptado',     false, false, true , false, true , false, 'Teléfono no registrado: …'),
  ('registro_no_guardado',      'otro',                     false, false, true , false, true , false, 'No se guardó: …'),
  ('registro_reintentando',     'otro',                     false, false, false, false, true , false, 'Todavía no se guarda: …'),
  ('incidente',                 'incidente',                false, false, false, false, true , false, 'Incidente reportado, Parte del incidente'),
  ('informe_del_guarda',        'otro',                     false, false, false, false, true , false, 'Informe del guarda (y el de heridos o armas)'),
  ('novedad_a_incidente',       'otro',                     false, false, false, false, true , false, 'Novedad convertida en incidente'),
  ('supervisor_sin_actividad',  'supervisor_sin_actividad', false, false, false, false, false, false, 'Supervisor sin actividad: …'),
  ('sin_monitoreo',             'sin_monitoreo',            false, false, false, true , false, false, 'Sin monitoreo'),
  ('sitio_sin_emergencia',      'sitio_sin_emergencia',     false, false, false, true , false, false, 'Sitio sin números de emergencia'),
  ('puesto_sin_turno',          'puesto_sin_turno',         false, false, false, true , true , false, 'Puesto sin turno programado'),
  ('ubicacion_imprecisa',       'ubicacion_imprecisa',      false, false, false, false, true , false, 'Ubicación imprecisa'),
  ('ubicacion_falsa',           'otro',                     false, false, false, false, true , false, 'Ubicación falsa detectada'),
  ('ingreso_con_excepcion',     'otro',                     false, false, false, false, true , false, 'Ingreso sin … (excepción)'),
  ('llegada_no_cuadra',         'otro',                     false, false, false, true , true , false, 'La llegada no cuadra'),
  ('llego_sin_qr',              'otro',                     false, false, false, true , true , false, 'Llegó sin leer el QR'),
  ('justificaciones_repetidas', 'otro',                     false, false, false, false, true , false, 'Justificaciones repetidas'),
  ('vieja_presencia',           'sin_ubicacion',            false, false, false, false, true , true , 'Ya guardadas: de presencia, con un título que no se reconoce'),
  ('viejo_relevo',              'relevo_no_llego',          false, false, false, false, true , true , 'Ya guardadas: del relevo, con un título que no se reconoce'),
  ('viejo_inicio',              'no_inicio_turno',          false, false, false, false, true , true , 'Ya guardadas: de inicio de turno, con un título que no se reconoce'),
  ('vieja_entrega',             'relevo_sin_entrega',       false, false, false, false, true , true , 'Ya guardadas: de una entrega, con un título que no se reconoce'),
  ('vieja_foto',                'foto_no_tomada',           false, false, false, false, true , true , 'Ya guardadas: de una foto, con un título que no se reconoce'),
  ('vieja_verificacion',        'verificacion_inicio',      false, false, false, false, true , true , 'Ya guardadas: de una verificación, con un título que no se reconoce'),
  ('vieja_obra',                'permiso_obra',             false, false, false, false, true , true , 'Ya guardadas: de una obra, con un título que no se reconoce'),
  ('otro',                      'otro',                     false, false, false, false, true , true , 'Ya guardadas: las demás, con un título que no se reconoce');

-- ───────────────────────── 2. La única que crea alertas ─────────────────────────
-- Devuelve la alerta creada, o nada si ese aviso ya existía o se juntó a otro caso (private.alert_one_case): quien llama lo sabe
-- con "found". Nunca toca una que ya existe. No acepta un hecho que no está en la tabla ni los que solo valen
-- para lo ya guardado. p_repeat_fails: repetir ese aviso es un error de quien lo manda, y falla.
create function private.alert_open(
  p_kind text, p_company_id uuid, p_source text, p_source_id uuid, p_severity text, p_title text, p_detail text default null,
  p_site_id uuid default null, p_post_id uuid default null, p_guard_id uuid default null, p_related_guard_id uuid default null,
  p_shift_id uuid default null, p_related_alert_id uuid default null, p_photo_path text default null, p_asked_by uuid default null,
  p_id uuid default null, p_created_at timestamptz default null,
  p_reviewed_by uuid default null, p_reviewed_at timestamptz default null, p_review_outcome text default null,
  p_cause_from timestamptz default null, p_cause_ended_at timestamptz default null, p_cause_hold boolean default false,
  p_escalated boolean default false, p_repeat_fails boolean default false)
returns setof public.alerts
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from private.alert_kinds k where k.kind = p_kind and not k.saved_only) then
    raise exception 'Una alerta tiene que decir qué hecho es, uno de private.alert_kinds. Dice: %', coalesce(p_kind, 'ninguno')
      using errcode = '23514';
  end if;
  return query
    insert into public.alerts (
      id, company_id, site_id, post_id, guard_id, related_guard_id, shift_id, related_alert_id, source, source_id, kind, severity, title,
      detail, photo_path, asked_by, created_at, reviewed_by, reviewed_at, review_outcome, cause_from, cause_ended_at, cause_hold,
      case_state, escalated_at, escalated_name, escalated_auto)
    values (
      coalesce(p_id, gen_random_uuid()), p_company_id, p_site_id, p_post_id, p_guard_id, p_related_guard_id, p_shift_id, p_related_alert_id,
      p_source, p_source_id, p_kind, p_severity, p_title,
      p_detail, p_photo_path, p_asked_by, coalesce(p_created_at, now()), p_reviewed_by, p_reviewed_at, p_review_outcome, p_cause_from,
      p_cause_ended_at, p_cause_hold,
      case when p_escalated then 'escalated' else 'open' end, case when p_escalated then now() end,
      case when p_escalated then 'Sistema' end, p_escalated)
    on conflict (source, source_id) do nothing
    returning *;
  if not found and p_repeat_fails
     and exists (select 1 from public.alerts a where a.source = p_source and a.source_id = p_source_id) then
    raise unique_violation using message = 'duplicate key value violates unique constraint "alerts_source_uq"',
      detail = format('Key (source, source_id)=(%s, %s) already exists.', p_source, p_source_id),
      schema = 'public', table = 'alerts', constraint = 'alerts_source_uq';
  end if;
end $$;

-- ───────────────────────── 3. La única que cambia el hecho y el título de una alerta ─────────────────────────
-- Siempre juntos: el título dice lo que pasa ahora y el hecho también. Sin detalle o sin color, se quedan los que tenía. El color
-- lo decide quien llama.
create function private.alert_fact(p_alert uuid, p_kind text, p_title text, p_detail text default null, p_severity text default null)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from private.alert_kinds k where k.kind = p_kind and not k.saved_only) then
    raise exception 'Una alerta tiene que decir qué hecho es, uno de private.alert_kinds. Dice: %', coalesce(p_kind, 'ninguno')
      using errcode = '23514';
  end if;
  update public.alerts
     set kind = p_kind, title = p_title, detail = coalesce(p_detail, detail), severity = coalesce(p_severity, severity)
   where id = p_alert;
end $$;

revoke all on function private.alert_open(text, uuid, text, uuid, text, text, text, uuid, uuid, uuid, uuid, uuid, uuid, text, uuid, uuid,
  timestamptz, uuid, timestamptz, text, timestamptz, timestamptz, boolean, boolean, boolean) from public, anon, authenticated;
revoke all on function private.alert_fact(uuid, text, text, text, text) from public, anon, authenticated;

-- ───────────────────────── 4. Quien avisa le dice el hecho a la dueña ─────────────────────────
-- El cuerpo es el de hoy: cambian el alta (private.alert_open), el cambio de título (private.alert_fact) y cada comparación con el
-- título, que pasa a mirar el hecho. Lo que cada función revisa antes de avisar no se toca.

create or replace function private.cover_arrival_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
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
  -- (PR 213) Primera mitad: quién no llegó a su hora.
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
       order by e.site_id, e.id  -- (PR 213)
       limit 50
    loop
      begin  -- (PR 213) esta cobertura, sola
        -- (PR 213) El candado del sitio y, ya con él, volver a mirar: entre la lectura y el candado pudo llegar o lo pudieron cambiar.
        continue when not private.cover_lock(r.site_id, false);
        continue when not private.cover_open(r.ev)
                   or exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = r.ev);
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
        select x.id into v_id from private.alert_open(
          p_kind => 'quien_cubria_no_llego', p_company_id => r.company_id, p_site_id => r.site_id, p_guard_id => r.covered_by,
          p_related_guard_id => case when r.shift_guard is distinct from r.covered_by then r.shift_guard end, p_source => 'other',
          p_source_id => md5('coverlate|' || r.ev::text)::uuid, p_severity => 'red', p_title => 'Dijo que cubría y no ha llegado',
          p_detail => v_body, p_shift_id => r.shift_id, p_escalated => true) x;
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
      exception when others then
        perform private.server_error('cover_arrival_tick', 'sitio ' || r.site_id::text || ': ' || sqlerrm);
      end;
    end loop;
  exception when others then
    perform private.server_error('cover_arrival_tick', sqlerrm);
  end;
  -- (PR 213) Lo que nadie toca: el turno que alguien iba a cubrir terminó o lo cancelaron.
  begin
    v_n := v_n + private.cover_alert_tick();
  exception when others then
    perform private.server_error('cover_arrival_tick', 'poner al día: ' || sqlerrm);
  end;
  return v_n;
end $$;

create or replace function private.duty_end(p_reception uuid, p_reason text, p_actor uuid, p_at timestamp with time zone, p_note text, p_log text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  h public.post_handovers%rowtype;
  v_post text;
  v_name text;
  v_shift uuid;
  v_empty boolean;
  v_title text;
  v_key uuid;
  v_detail text;
  v_rings jsonb;
  v_new boolean := false;
  c public.alerts%rowtype;
begin
  select * into h from public.post_handovers where id = p_reception and kind = 'reception';
  if not found then return null; end if;
  -- El mismo candado que toma submit_handover: una entrega o un relevo al mismo tiempo pasa antes o después, no a la vez.
  perform private.posts_lock(array[h.post_id]);
  select name into v_post from public.site_posts where id = h.post_id;
  -- ¿Sigue siendo su último movimiento en el sitio? Si ya entregó, cambió de puesto o volvió a recibir, no hay nada que cerrar.
  if exists (select 1 from public.post_handovers x
              where x.site_id = h.site_id and x.actor_id = h.actor_id and x.kind in ('reception', 'delivery')
                and (x.created_at, x.id) > (h.created_at, h.id)) then
    return null;
  end if;
  insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, by_guard_id, ended_at, note)
  values (h.company_id, h.site_id, h.post_id, h.id, h.actor_id, p_reason, p_actor, p_at, p_note)
  on conflict (reception_id) do nothing;
  if not found then return null; end if;

  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = h.actor_id;
  insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
  values (gen_random_uuid(), h.company_id, h.site_id, h.post_id, null, 'Sistema', null, 'relevo',
          v_name || ' dejó ' || v_post || ': ' || p_log || '.', p_at);

  -- El turno que se cierra es el último que empezó mientras tenía el puesto (aunque ya haya pasado su hora de fin);
  -- si no hay ninguno, el que toca por la hora. No es una entrega del guarda: va como 'manual', con quién y por qué.
  select sh.id into v_shift from public.shifts sh
   where sh.guard_id = h.actor_id and sh.site_id = h.site_id and not coalesce(sh.cancelled, false)
     and sh.starts_at <= p_at and sh.ends_at > h.created_at
   order by sh.starts_at desc limit 1;
  v_shift := coalesce(v_shift, private.shift_for(h.actor_id, h.site_id, p_at, interval '4 hours'));
  perform private.shift_apply(v_shift, 'delivered', 'manual', p_at, p_actor, p_note, null,
                              md5(h.id::text || '|' || p_reason)::uuid, h.actor_id, h.site_id);

  -- Si se había quedado porque no llegó el relevo, ese tramo termina aquí (igual que al entregar).
  update public.shift_coverages set ended_at = greatest(p_at, started_at)
   where post_id = h.post_id and ended_at is null and covering_id = h.actor_id and kind = 'stayed';

  -- Siempre queda UN caso donde el administrador decide si fue falta:
  --   puesto sin nadie     → roja "Puesto sin guarda" YA, con la llave del fin de turno ('|left'): no se duplica. Al llegar el
  --                          relevo deja de sonar y, si lo cerró el administrador, queda "por decidir" (shift_end_close);
  --   queda otro guarda    → solo la falta, "por decidir" (duty_fault_case), y solo si lo cerró el administrador.
  v_empty := not exists (select 1 from private.post_guards(h.post_id) g where g.counts);
  if not v_empty then
    if p_reason <> 'admin_closed' then return jsonb_build_object('empty', false); end if;
    return jsonb_build_object('empty', false, 'alert', private.duty_fault_case(h.id));
  end if;
  v_title := 'Puesto sin guarda';
  v_detail := v_post || ': ' || v_name || ' ya no tiene el puesto. ' || p_note || '. Nadie tiene el puesto. Confirme quién cubre.';
  -- Cuántas veces ha sonado cada caso del sitio: al final suena el que siga abierto, pero solo si nadie lo hizo sonar aquí.
  select coalesce(jsonb_object_agg(k.subject_id, k.ring_count), '{}'::jsonb) into v_rings
    from private.alarm_rings k join public.alerts a on a.id = k.subject_id where a.site_id = h.site_id;

  v_key := md5(h.id::text || '|left')::uuid;
  c := private.post_empty_case(h.post_id);
  if c.id is not null then
    -- El puesto ya tenía su roja (se fue antes de que lo cerraran): es ese caso, y se busca por la llave de siempre.
    insert into public.alert_merged (source, source_id, case_alert, title)
    select 'relief', v_key, c.id, v_title where not (c.source = 'relief' and c.source_id = v_key) on conflict do nothing;
  else
    c := private.relief_case(v_key);
  end if;
  if c.id is not null and not private.relief_case_open(c) then
    -- Una persona ya cerró ese caso. La falta ya se decidió, pero un puesto solo no se queda sin alerta: nace otra.
    v_key := md5(h.id::text || '|left2')::uuid;
    c := null;
  end if;
  if c.id is null then
    v_new := true;
    perform private.alert_open(
      p_kind => 'puesto_sin_guarda', p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
      p_guard_id => h.actor_id, p_source => 'relief', p_source_id => v_key, p_severity => 'red', p_title => v_title,
      p_detail => v_detail);
    c := private.relief_case(v_key);
  end if;

  if c.source = 'relief' and c.source_id = v_key and v_new then
    null;  -- nació aquí, con su título, su texto y su primer aviso
  else
    -- Es un caso que ya estaba abierto (el mismo, o uno al que alert_one_case lo juntó: "El relevo no llegó", "El guarda no
    -- ha iniciado su turno"…). Lo que decía ya no es verdad: toma el título y el texto de ahora y lo anterior queda en su historial.
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(v_name || ': ' || p_note, 600));
    if c.detail is distinct from v_detail then  -- si alert_one_case ya lo cambió, ya quedó escrito allá
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || c.title || coalesce(' · ' || c.detail, ''), 600));
    end if;
    -- El caso pudo haber bajado a naranja porque el guarda volvió: solo otra vez, es rojo, salvo que alguien vaya en camino.
    if coalesce(c.cover_state, 'tarde') = 'tarde' then c.severity := 'red'; end if;
    if c.post_id is null then update public.alerts set post_id = h.post_id where id = c.id; end if;
    perform private.alert_fact(c.id, 'puesto_sin_guarda', v_title, v_detail, c.severity);
    -- El puesto quedó solo AHORA: vuelve a sonar, salvo que ya haya sonado en este mismo cierre, que ya dijera lo mismo, o
    -- que alguien vaya en camino (amarilla).
    if c.severity = 'red' and (v_new or c.kind <> 'puesto_sin_guarda')
       and coalesce((select k.ring_count from private.alarm_rings k where k.subject_id = c.id), 0) = coalesce((v_rings ->> c.id::text)::int, 0) then
      perform private.alert_ring(c.id, '🔴 ' || v_title, v_detail);
    end if;
    -- El caso era de OTRO guarda (el que no llegó): la falta de este se decide en el suyo, no a nombre del otro.
    if p_reason = 'admin_closed' and c.guard_id is distinct from h.actor_id then perform private.duty_fault_case(h.id); end if;
  end if;
  return jsonb_build_object('empty', true, 'alert', case when c.severity = 'red' then 'red' else 'open' end);
end $$;

create or replace function private.duty_fault_case(p_reception uuid)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  h record;
  v_key uuid := md5(p_reception::text || '|noentrego')::uuid;
  v_detail text;
  c public.alerts%rowtype;
begin
  select e.company_id, e.site_id, e.post_id, e.guard_id, e.note, sp.name as post, coalesce(p.full_name, 'El guarda') as guard into h
    from public.post_holder_ends e
    join public.site_posts sp on sp.id = e.post_id
    left join public.profiles p on p.id = e.guard_id
   where e.reception_id = p_reception;
  if not found then return null; end if;
  v_detail := h.post || ': ' || h.guard || ' ya no tiene el puesto. ' || h.note || '. Decida si fue falta o justificada.';
  perform private.alert_open(
    p_kind => 'puesto_no_entregado', p_company_id => h.company_id, p_site_id => h.site_id, p_post_id => h.post_id,
    p_guard_id => h.guard_id, p_source => 'relief', p_source_id => v_key, p_severity => 'yellow',
    p_title => 'No entregó el puesto', p_detail => v_detail);
  c := private.relief_case(v_key);
  if c.id is null or not private.relief_case_open(c) then
    return case when c.case_state = 'closed' or c.reviewed_at is not null then 'closed' else 'open' end;
  end if;
  if c.detail is distinct from v_detail then
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left(h.guard || ': ' || h.note, 600)),
           (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline', left('Antes decía: ' || coalesce(c.detail, c.title), 600));
  end if;
  perform private.fault_to_decide(c.id, 'Ya no tiene el puesto. Falta decidir si fue falta.', null);
  perform private.alert_fact(c.id, 'puesto_no_entregado', 'No entregó el puesto', v_detail);
  return 'open';
end $$;

create or replace function private.duty_phone_check(p_guard uuid, p_phone_key uuid, p_inside boolean)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  d jsonb := private.guard_duty_now(p_guard);
  v_since timestamptz;
  v_site uuid;
  rec private.guard_duty_phone%rowtype;
  v_last timestamptz;
  v_win int;
  v_name text;
  v_sname text;
  v_co uuid;
begin
  if p_phone_key is null or d is null or coalesce((d ->> 'stale')::boolean, false) then
    return 'ok';
  end if;
  v_since := (d ->> 'since')::timestamptz;
  v_site := (d ->> 'site_id')::uuid;
  select * into rec from private.guard_duty_phone where guard_id = p_guard for update;
  if not found or rec.duty_since is distinct from v_since then
    insert into private.guard_duty_phone as x (guard_id, phone_key, duty_since, since)
    values (p_guard, p_phone_key, v_since, now())
    on conflict (guard_id) do update set phone_key = excluded.phone_key, duty_since = excluded.duty_since, since = now();
    return 'ok';
  end if;
  if rec.phone_key = p_phone_key then
    return 'ok';
  end if;

  select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = v_site;
  -- ¿El teléfono del puesto sigue vivo? Último latido suyo (o desde que tomó el puesto) dentro del tiempo de
  -- "Sin señales" del sitio, nunca menos de 6 min (2 latidos de 3 min).
  select greatest(coalesce(r.orange_s, 360), 360) into v_win from private.presence_rule('silent', v_site) r;
  v_last := greatest(rec.since, coalesce((select max(b.received_at) from public.guard_beats b
                                          where b.guard_id = p_guard and b.phone_key = rec.phone_key
                                            and b.received_at > now() - interval '1 day'), '-infinity'::timestamptz));
  if now() - v_last < make_interval(secs => coalesce(v_win, 360)) or p_inside is distinct from true then
    perform private.alert_open(
      p_kind => 'otro_telefono', p_company_id => v_co, p_site_id => v_site, p_guard_id => p_guard, p_source => 'other',
      p_source_id => md5('otro_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
      p_severity => 'yellow', p_title => 'Guarda en otro teléfono',
      p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
            || ' entró desde otro teléfono mientras está de turno. El turno sigue en el teléfono con el que lo trabaja'
            || ' (último reporte a las ' || private.hora(v_co, v_last)
            || '); el otro no puede trabajar el turno. Confirme con el guarda.');
    return 'other_phone';
  end if;

  -- El teléfono del puesto calló y este reporta dentro del sitio: sigue el turno aquí.
  update private.guard_duty_phone set phone_key = p_phone_key, since = now() where guard_id = p_guard;
  perform private.alert_open(
    p_kind => 'siguio_en_otro_telefono', p_company_id => v_co, p_site_id => v_site, p_guard_id => p_guard, p_source => 'other',
    p_source_id => md5('cambio_telefono|' || p_guard::text || '|' || extract(epoch from v_since)::bigint::text || '|' || p_phone_key::text)::uuid,
    p_severity => 'yellow', p_title => 'Guarda siguió el turno en otro teléfono',
    p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda')
          || ' siguió su turno en otro teléfono a las ' || private.hora(v_co, now())
          || ', dentro del sitio. El anterior dejó de reportar a las '
          || private.hora(v_co, v_last) || '.');
  return 'taken_over';
end $$;

create or replace function private.emergency_gap_tick()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  s record;
  v_missing text;
  v_detail text;
begin
  for s in
    select st.id, st.company_id, st.name,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'police') as has_police,
           exists (select 1 from public.site_emergency_numbers n where n.site_id = st.id and n.active and n.kind = 'fire') as has_fire
      from public.sites st
      join public.companies c on c.id = st.company_id
     where st.active and st.status = 'approved' and c.active
  loop
    v_missing := concat_ws(' y ', case when not s.has_police then 'Policía' end, case when not s.has_fire then 'Bomberos' end);
    begin
      if v_missing <> '' then
        v_detail := s.name || ': falta ' || v_missing || '. Si hay una emergencia el guarda no tendrá a quién llamar.';
        update public.alerts set detail = v_detail
         where site_id = s.id and source = 'other' and kind = 'sitio_sin_emergencia'
           and reviewed_at is null and detail is distinct from v_detail;
        -- Una por falta: si alguien cerró el aviso sin cargar los números, no nace otro.
        insert into private.site_emergency_gap (site_id) values (s.id) on conflict do nothing;
        if found then
          perform private.alert_open(
            p_kind => 'sitio_sin_emergencia', p_company_id => s.company_id, p_site_id => s.id, p_source => 'other',
            p_source_id => gen_random_uuid(), p_severity => 'orange', p_title => 'Sitio sin números de emergencia',
            p_detail => v_detail, p_repeat_fails => true);
        end if;
      else
        delete from private.site_emergency_gap where site_id = s.id;
        update public.alerts
           set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
         where site_id = s.id and source = 'other' and reviewed_at is null
           and kind = 'sitio_sin_emergencia';
      end if;
    exception when others then
      perform private.server_error('emergency_gap_tick', sqlerrm);
    end;
  end loop;
end $$;

-- Recibe también el hecho; la llama solo private.entry_scan_add.
drop function private.entry_alert_open(public.sites, public.profiles, uuid, text, text, text);
create or replace function private.entry_alert_open(s public.sites, p public.profiles, p_source uuid, p_kind text, p_title text, p_detail text, p_photo text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_id uuid;
  v_guard boolean := p.role::text = 'guard';
  u uuid;
begin
  select x.id into v_id from private.alert_open(
    p_kind => p_kind, p_company_id => s.company_id, p_site_id => s.id, p_guard_id => case when v_guard then p.id end,
    p_source => 'other', p_source_id => p_source, p_severity => 'orange', p_title => p_title, p_detail => p_detail,
    p_photo_path => p_photo) x;
  if v_id is null or not v_guard then return; end if;
  for u in select r from private.alert_recipients(s.company_id, s.id) r where not exists (
             select 1 from public.profiles x where x.id = r and x.role::text = 'company_admin') loop
    perform private.push_enqueue(u, s.company_id, 'alert', '🟠 ' || p_title, left(s.name || ' · ' || p_detail, 400),
      'alert:' || v_id::text || ':' || u::text, jsonb_build_object('site_id', s.id, 'alert_id', v_id), interval '6 hours');
  end loop;
end $$;
revoke all on function private.entry_alert_open(public.sites, public.profiles, uuid, text, text, text, text) from public, anon, authenticated;

create or replace function private.entry_insert(p_id uuid, p_site_id uuid, p_post_id uuid, p_data jsonb, p_happened_at timestamp with time zone, p_device_id uuid, p_uid uuid, p_gatekeeper_id uuid, p_session_id uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_site public.sites%rowtype;
  v_kind text;
  v_plate text;
  v_doc_kind text;
  v_doc text;
  v_name text;
  v_vc uuid;
  v_final_kind text;
  v_exc boolean := false;
  v_exc_by text;
  v_exc_reason text;
  v_need text;
  v_unit public.site_units%rowtype;
  v_vtype text;
  v_prev public.access_entries%rowtype;
  v_dest text;
  v_keeper text;
begin
  select * into v_site from public.sites where id = p_site_id;
  v_kind := coalesce(p_data ->> 'kind', 'vehicle');
  if v_kind not in ('vehicle', 'motorcycle', 'pedestrian') then
    raise exception 'tipo de ingreso inválido' using errcode = '22023';
  end if;
  v_plate := nullif(upper(regexp_replace(coalesce(p_data ->> 'plate', ''), '[^A-Za-z0-9]', '', 'g')), '');
  if v_kind <> 'pedestrian' and (v_plate is null or length(v_plate) < 4 or length(v_plate) > 10) then
    raise exception 'escribe la placa' using errcode = '22023';
  end if;
  v_doc_kind := nullif(p_data ->> 'doc_kind', '');
  if v_doc_kind is not null and v_doc_kind not in ('dpi', 'license', 'passport', 'other') then
    raise exception 'tipo de documento inválido' using errcode = '22023';
  end if;
  v_doc := nullif(upper(regexp_replace(coalesce(p_data ->> 'doc_number', ''), '[^A-Za-z0-9]', '', 'g')), '');
  v_name := left(private.norm_text(p_data ->> 'person_name'), 120);
  if v_kind = 'pedestrian' and v_name is null and v_doc is null then
    raise exception 'escribe el nombre o el documento de la persona' using errcode = '22023';
  end if;
  v_vc := private.try_uuid(p_data ->> 'visitor_company_id');
  if v_vc is not null and not exists (
       select 1 from public.visitor_companies vc where vc.id = v_vc and vc.company_id = v_site.company_id) then
    v_vc := null;
  end if;

  if private.try_uuid(p_data ->> 'repeat_of') is not null then
    select * into v_prev from public.access_entries
     where id = private.try_uuid(p_data ->> 'repeat_of') and site_id = p_site_id
       and plate is not distinct from v_plate and entered_at > now() - interval '365 days';
    if found then
      v_name := coalesce(v_name, v_prev.person_name);
      if v_doc is null then
        v_doc := v_prev.doc_number;
        v_doc_kind := v_prev.doc_kind;
      end if;
    end if;
  end if;

  if private.try_uuid(p_data ->> 'unit_id') is not null then
    select * into v_unit from public.site_units
     where id = private.try_uuid(p_data ->> 'unit_id') and site_id = p_site_id;
  end if;
  v_vtype := nullif(p_data ->> 'visit_type', '');
  if v_vtype is not null and v_vtype not in ('visit', 'supplier', 'delivery') then
    v_vtype := null;
  end if;
  v_dest := coalesce(v_unit.label, left(private.norm_text(p_data ->> 'destination'), 200));

  v_final_kind := case when v_doc is null then null else coalesce(v_doc_kind, 'other') end;
  if v_kind <> 'pedestrian' and v_site.vehicle_doc_rule <> 'any'
     and v_final_kind is distinct from v_site.vehicle_doc_rule then
    v_exc := true;
    v_need := case v_site.vehicle_doc_rule when 'license' then 'licencia' else 'DPI' end;
    v_exc_by := left(private.norm_text(p_data ->> 'exception_by'), 120);
    v_exc_reason := left(private.norm_text(p_data ->> 'exception_reason'), 300);
  end if;

  insert into public.access_entries (id, company_id, site_id, post_id, kind, plate, person_name, doc_kind,
                                     doc_number, visitor_company_id, visitor_company_text, destination, notes,
                                     entered_at, entered_by, entry_device_id, entry_offline,
                                     doc_exception_by, doc_exception_reason, unit_id, visit_type, repeat_of,
                                     entry_gatekeeper_id, entry_gate_session_id)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_kind, v_plate, v_name,
          v_final_kind, left(v_doc, 30),
          v_vc, case when v_vc is null then left(private.norm_text(p_data ->> 'visitor_company_text'), 80) end,
          v_dest, left(private.norm_text(p_data ->> 'notes'), 500),
          private.device_time(p_happened_at), p_uid, p_device_id, private.is_offline(p_happened_at),
          case when v_exc then coalesce(v_exc_by, 'Sin anotar') end,
          case when v_exc then coalesce(v_exc_reason, 'Sin anotar') end,
          v_unit.id, v_vtype, v_prev.id, p_gatekeeper_id, p_session_id);

  if v_exc then
    select k.full_name into v_keeper from public.gatekeepers k where k.id = p_gatekeeper_id;
    perform private.alert_open(
      p_kind => 'ingreso_con_excepcion', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => p_post_id,
      p_guard_id => p_uid, p_source => 'other', p_source_id => p_id, p_severity => 'orange',
      p_title => 'Ingreso sin ' || v_need || ' (excepción)',
      p_detail => left(case v_kind when 'motorcycle' then 'Moto ' else 'Vehículo ' end || coalesce(v_plate, '')
                 || coalesce(' · ' || v_name, '')
                 || ' · entró con ' || case v_final_kind when 'dpi' then 'DPI' when 'license' then 'licencia'
                                                         when 'passport' then 'pasaporte' when 'other' then 'otro documento'
                                                         else 'ningún documento' end
                 || '. Autorizó: ' || coalesce(v_exc_by, 'sin anotar')
                 || '. Motivo: ' || coalesce(v_exc_reason, 'sin anotar') || '.'
                 || coalesce(' Portero: ' || v_keeper || '.', ''), 500),
      p_repeat_fails => true);
  end if;
  perform private.entry_apply_pass(p_id, p_data);
  return p_id;
end $$;

create or replace function private.hand_cut_after_close()
returns trigger
language plpgsql security definer set search_path = ''
as $$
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
  -- La vieja no se reabre, pero quien la lea sabe que siguió.
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'note',
         'El teléfono volvió después de cerrarla y registró: ' || private.return_label(new.power ->> 'reason') || '. Sigue en el caso #'
         || n.case_no || ', con el administrador.'
    from public.alerts n where n.id = v_id;
  return null;
exception when others then
  perform private.server_error('hand_cut_after_close', sqlerrm); -- el latido del guarda nunca se pierde por esto
  return null;
end $$;

create or replace function private.location_flag(p_company uuid, p_site uuid, p_user uuid, p_role text, p_what text, p_accuracy real, p_mocked boolean, p_at timestamp with time zone)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_name text;
  v_hm text := private.hora(p_company, p_at);
begin
  if p_site is null then return; end if;
  select full_name into v_name from public.profiles where id = p_user;
  if coalesce(p_mocked, false) then
    perform private.alert_open(
      p_kind => 'ubicacion_falsa', p_company_id => p_company, p_site_id => p_site,
      p_guard_id => case when p_role = 'guard' then p_user end, p_source => 'other',
      p_source_id => md5('mock|' || p_user::text || '|' || (p_at at time zone private.photo_tz())::date::text)::uuid,
      p_severity => 'red', p_title => 'Ubicación falsa detectada',
      p_detail => coalesce(v_name, 'Un usuario') || ': el teléfono marcó la ubicación como simulada (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.');
  elsif p_accuracy is not null and p_accuracy > 100 then
    perform private.alert_open(
      p_kind => 'ubicacion_imprecisa', p_company_id => p_company, p_site_id => p_site,
      p_guard_id => case when p_role = 'guard' then p_user end, p_source => 'other',
      p_source_id => md5('acc|' || p_user::text || '|' || date_trunc('hour', p_at)::text)::uuid, p_severity => 'yellow',
      p_title => 'Ubicación imprecisa',
      p_detail => coalesce(v_name, 'Un usuario') || ': precisión de ' || round(p_accuracy)::int || ' m (' || p_what || ') · ' || v_hm ||
            '. No cuenta como prueba de presencia.');
  end if;
exception when others then
  null;   -- una marca que falla nunca deshace el registro
end $$;

create or replace function private.monitor_gap_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  c record;
  g public.monitor_gaps%rowtype;
  u uuid;
  n int := 0;
begin
  for c in select id, name from public.companies where active and monitoring_required and private.module_on(id, 'monitoreo') loop
    begin
      select * into g from public.monitor_gaps where company_id = c.id and ended_at is null;
      if exists (select 1 from private.monitor_on_duty(c.id)) then
        if found then
          update public.monitor_gaps set ended_at = now() where id = g.id;
          insert into public.monitor_events (company_id, kind, detail)
          values (c.id, 'gap_closed', round(extract(epoch from now() - g.started_at) / 60)::text || ' min');
          update public.alerts
             set reviewed_at = now(), review_outcome = 'justified',
                 review_note = 'Ya hay monitoreo de turno (estuvo ' || round(extract(epoch from now() - g.started_at) / 60) || ' min sin nadie).'
           where company_id = c.id and source = 'other' and source_id = g.id and reviewed_at is null and case_state <> 'closed';
        end if;
      else
        if not found then
          insert into public.monitor_gaps (company_id) values (c.id);
          insert into public.monitor_events (company_id, kind) values (c.id, 'gap_open');
          n := n + 1;
        else
          if g.warned_at is null and g.started_at < now() - interval '2 minutes' then
            update public.monitor_gaps set warned_at = now() where id = g.id;
            for u in select id from public.profiles
                      where company_id = c.id and role = 'monitoreo' and active loop
              perform private.push_enqueue(u, c.id, 'monitor_gap', '¿Sigue ahí, monitoreo?',
                'No hay nadie de turno en monitoreo. Inicie turno o confirme su presencia.',
                'gap_warn:' || g.id::text || ':' || u::text, jsonb_build_object('gap_id', g.id), interval '30 minutes');
            end loop;
          end if;
          if g.alerted_at is null and g.started_at < now() - interval '5 minutes' then
            update public.monitor_gaps set alerted_at = now() where id = g.id;
            -- Naranja y sin sitio: un solo aviso a los administradores (private.alert_once)
            perform private.alert_open(
              p_kind => 'sin_monitoreo', p_company_id => c.id, p_source => 'other', p_source_id => g.id, p_severity => 'orange',
              p_title => 'Sin monitoreo',
              p_detail => 'Nadie está de turno en monitoreo desde hace más de 5 minutos. Los pánicos van a supervisores y administración.',
              p_repeat_fails => true);
          end if;
        end if;
      end if;
    exception when others then
      raise warning 'monitor_gap_tick %: %', c.id, sqlerrm;
    end;
  end loop;
  return n;
end $$;

create or replace function private.overstay_tick()
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  e record;
  g uuid;
  m record;
begin
  -- 1) Pasó su hora de salida.
  for e in
    select a.*, s.name as site_name from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.exit_due_at is not null and a.exit_due_at < now() and a.overstay_alert_at is null
  loop
    begin
      update public.access_entries set overstay_alert_at = now() where id = e.id;
      perform private.alert_open(
        p_kind => 'no_salio_a_su_hora', p_company_id => e.company_id, p_site_id => e.site_id, p_source => 'overstay',
        p_source_id => e.id, p_severity => 'orange', p_title => 'No ha salido a su hora',
        p_detail => coalesce(e.person_name, 'Persona') || ' · ' || coalesce(e.destination, 'sin casa') || ' · debía salir a las '
              || private.hora(e.company_id, e.exit_due_at)
              || coalesce(' · ficha ' || e.ticket_no, ''));
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', 'No ha salido: ' || coalesce(e.person_name, 'persona'),
        coalesce(e.destination, '') || ' · debía salir a las ' || private.hora(e.company_id, e.exit_due_at),
        'overstay-g:' || e.id, jsonb_build_object('entry_id', e.id));
      for m in select mm.profile_id from public.unit_members mm join public.profiles p on p.id = mm.profile_id and p.active
                where mm.unit_id = e.unit_id and mm.active loop
        perform private.push_enqueue(m.profile_id, e.company_id, 'overstay', '¿' || coalesce(e.person_name, 'Su visita') || ' sigue en su casa?',
          'Debía salir a las ' || private.hora(e.company_id, e.exit_due_at) || '. Toque para responder.',
          'overstay:' || e.id || ':' || m.profile_id, jsonb_build_object('entry_id', e.id), interval '6 hours');
      end loop;
    exception when others then null;
    end;
  end loop;

  -- 2) Barrido de cierre: trabajadores dentro después de la hora de cierre del sitio, sin permiso de quedarse.
  for e in
    select a.*, s.workers_curfew from public.access_entries a join public.sites s on s.id = a.site_id
     where a.status = 'inside' and a.visit_type in ('worker', 'works') and not a.stay_overnight
       and a.curfew_alert_at is null
       and now() >= private.gt_at((a.entered_at at time zone 'America/Guatemala')::date, s.workers_curfew)
       and (a.exit_due_at is null or a.exit_due_at < now())
  loop
    begin
      update public.access_entries set curfew_alert_at = now() where id = e.id;
      perform private.alert_open(
        p_kind => 'trabajador_tras_el_cierre', p_company_id => e.company_id, p_site_id => e.site_id, p_source => 'curfew',
        p_source_id => e.id, p_severity => 'red', p_title => 'Trabajador dentro después del cierre',
        p_detail => coalesce(e.person_name, 'Trabajador') || ' · ' || coalesce(e.destination, 'sin casa') || ' · cierre a las '
              || private.hora(e.company_id, e.workers_curfew) || '. Verifique en la casa y en el perímetro.'
              || coalesce(' · ficha ' || e.ticket_no, ''));
      select guard_id into g from private.photo_duty(e.site_id);
      perform private.push_enqueue(g, e.company_id, 'notice', '🔴 Trabajador dentro después del cierre',
        coalesce(e.person_name, '') || ' · ' || coalesce(e.destination, ''), 'curfew-g:' || e.id, jsonb_build_object('entry_id', e.id));
    exception when others then null;
    end;
  end loop;
end $$;

create or replace function private.panic_create(p_uid uuid, p_role app_role, p_site sites, p_post_id uuid, p_id uuid, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_late_reason text, p_via text default 'sesion'::text, p_accuracy_m real default NULL::real, p_pos_at timestamp with time zone default NULL::timestamp with time zone)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_prof public.profiles%rowtype;
  v_name text;
  v_new uuid;
  v_route boolean := p_role in ('supervisor', 'company_admin');
  v_off boolean := p_role = 'guard' and p_site.id is null;
  v_company uuid;
  v_site uuid;
  v_site_name text;
  v_has_pos boolean;
  v_pos_lat double precision;
  v_pos_lng double precision;
  v_pos_acc real;
  v_pos_at timestamptz;
  v_pos_old boolean := false;
  e public.panic_events%rowtype;
begin
  -- Presionado mientras la cuenta estaba desactivada: rechazado siempre, aunque hoy esté activa.
  if p_happened_at is not null and private.account_was_off_at(p_uid, least(p_happened_at, now())) then
    raise exception 'Este pánico se presionó cuando la cuenta estaba desactivada; no se envió.' using errcode = '22023';
  end if;
  select * into v_prof from public.profiles where id = p_uid;
  v_name := v_prof.full_name;
  if v_route or v_off then
    -- Va por la persona. Si una app anterior mandó un sitio o un puesto, no cuenta.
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
  v_has_pos := (v_route or v_off) and p_lat between -90 and 90 and p_lng between -180 and 180;
  if v_has_pos then
    v_pos_lat := p_lat; v_pos_lng := p_lng;
    v_pos_acc := case when p_accuracy_m >= 0 then p_accuracy_m end;
    v_pos_at := least(coalesce(p_pos_at, private.device_time(p_happened_at)), now());
  elsif v_off then
    -- Sin GPS al apretar: lo último que dijo su teléfono, con su hora (puede ser de hace rato; la pantalla lo dice).
    select gp.lat, gp.lng, gp.accuracy_m, gp.happened_at into v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at
      from public.guard_presence gp
     where gp.guard_id = p_uid and gp.lat is not null and gp.lng is not null
     order by gp.happened_at desc limit 1;
    v_pos_old := found;
  end if;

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
          v_pos_lat, v_pos_lng, v_pos_acc, v_pos_at)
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
                             when v_route then ' (en ruta)' else '' end
                     || case when v_off then ' (no está de turno, sin sitio)' else '' end);

  -- El segundo tiempo (compañeros y, si hace falta, el número) va en otra transacción, cuando esta se confirme.
  perform private.panic_finish_kick(p_id);

  -- La alerta va de última: su número toma el candado de la numeración (sin esperar; si está ocupado, nace sin
  -- número y se lo pone el segundo tiempo) y así lo retiene solo hasta confirmar, que es enseguida.
  perform private.alert_open(
    p_kind => 'panic', p_company_id => v_company, p_site_id => v_site, p_post_id => p_post_id,
    p_guard_id => case when p_role = 'guard' then p_uid end, p_source => 'panic', p_source_id => p_id, p_severity => 'red',
    p_title => 'PÁNICO',
    p_detail => case when v_route
               then private.panic_title(e) || ', en ruta (no está en un sitio).'
                    || case when v_has_pos then '' else ' Sin ubicación al apretar.' end
               when v_off
               then private.panic_title(e) || ' (no tiene ningún sitio asignado).'
                    || case when v_has_pos then ''
                            when v_pos_old then ' Sin ubicación al apretar: se muestra la última que mandó su teléfono ('
                                                || private.hora(v_company, v_pos_at) || ').'
                            else ' Sin ubicación: llámelo.' end
               else v_name || ' presionó el botón de pánico en ' || v_site_name end
          || case when p_late_reason = 'sesion_cerrada' then '. Llegó sin sesión: su teléfono tenía la sesión cerrada.' else '' end,
    p_repeat_fails => true);
  return p_id;
end $$;

create or replace function private.patrol_missed_alert(p_round uuid, p_none boolean, p_zone text, p_line text, p_red boolean)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  r public.patrol_rounds%rowtype;
  a public.alerts%rowtype;
  v_id uuid;
  v_n int;
  v_red boolean := coalesce(p_red, false);
  v_title text;
  v_site text;
  u uuid;
begin
  select * into r from public.patrol_rounds where id = p_round;
  if not found then return null; end if;
  select x.* into a from public.alerts x
   where x.source = 'round' and x.site_id = r.site_id and x.guard_id is not distinct from r.guard_id
     and x.case_state <> 'closed' and x.resolved_at is null
     and exists (select 1 from public.patrol_rounds pr where pr.alert_id = x.id and pr.post_id is not distinct from r.post_id)
   order by x.created_at desc limit 1
   for update;
  if a.id is null then
    select x.id into v_id from private.alert_open(
      p_kind => case when v_red then 'rondas_seguidas' when p_none then 'ronda_no_hecha' else 'ronda_incompleta' end,
      p_company_id => r.company_id, p_site_id => r.site_id, p_guard_id => r.guard_id, p_source => 'round', p_source_id => r.id,
      p_severity => case when v_red then 'red' else 'orange' end,
      p_title => case when v_red then 'Dos rondas seguidas sin hacer' when p_none then 'Ronda no hecha' else 'Ronda incompleta' end
              || coalesce(' · ' || p_zone, ''),
      p_detail => p_line) x;
    if v_id is null then
      select id into v_id from public.alerts where source = 'round' and source_id = r.id;
    end if;
    update public.patrol_rounds set alert_id = v_id where id = r.id;
    return v_id;
  end if;

  update public.patrol_rounds set alert_id = a.id where id = r.id;
  select count(*) into v_n from public.patrol_rounds where alert_id = a.id;
  v_red := v_red or a.severity = 'red';
  v_title := case when v_red then 'Rondas seguidas sin hacer (' else 'Rondas no hechas (' end || v_n || ')' || coalesce(' · ' || p_zone, '');
  perform private.alert_fact(a.id, case when v_red then 'rondas_seguidas' else 'rondas_no_hechas' end, v_title,
    left(coalesce(a.detail || ' | ', '') || p_line, 4000), case when v_red then 'red' end);
  -- Quien ve la alerta se entera de que se sumó otra ronda (el guarda no: él tiene su alarma).
  begin
    select s.name into v_site from public.sites s where s.id = r.site_id;
    for u in select * from private.alert_recipients(r.company_id, r.site_id) loop
      if u is distinct from r.guard_id then
        perform private.push_enqueue(u, r.company_id, 'alert',
          case when v_red then '🔴 ' else '🟠 ' end || v_title,
          coalesce(v_site || ' · ', '') || p_line,
          'alert:' || a.id::text || ':ronda:' || r.id::text || ':' || u::text,
          jsonb_build_object('site_id', r.site_id, 'alert_id', a.id), interval '6 hours');
      end if;
    end loop;
  exception when others then
    raise warning 'patrol_missed_alert push: %', sqlerrm;
  end;
  return a.id;
end $$;

create or replace function private.patrol_record(p_id uuid, p_point uuid, p_method text, p_photo text, p_lat double precision, p_lng double precision, p_happened_at timestamp with time zone, p_device_id uuid, p_accuracy_m real, p_is_mocked boolean)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  pp public.patrol_points%rowtype;
  v_site public.sites%rowtype;
  s public.patrol_settings%rowtype;
  r public.patrol_rounds%rowtype;
  v_try uuid;
  v_at timestamptz := private.device_time(p_happened_at);
  v_stale boolean := private.device_time_stale(p_happened_at);
  v_dist real;
  v_pdist real;
  v_ref real;
  v_limit int;
  v_outside boolean := false;
  v_reject boolean := false;
  v_validate boolean;
  v_weak boolean := coalesce(p_accuracy_m, 0) > 100;
  v_mocked boolean := coalesce(p_is_mocked, false);
  v_n int;
  v_scanned int := 0;
  v_missing int := 0;
  v_done boolean := false;
  v_review boolean := false;
  v_hm text;
  v_other text;
  v_last_kind text;
  v_last_post uuid;
  v_list text;
  v_cnt int;
  v_key uuid;
  v_text text;
begin
  select * into pp from public.patrol_points where id = p_point;
  select * into v_site from public.sites where id = pp.site_id;
  select * into s from public.patrol_settings where site_id = pp.site_id;
  v_validate := coalesce(s.gps_mode, 'validate') = 'validate';
  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_pdist := private.photo_distance(pp.lat, pp.lng, p_lat, p_lng);
  -- R9: con el lugar del punto marcado se mide al punto; si no, al centro del sitio (lo de siempre).
  v_ref := coalesce(v_pdist, v_dist);
  v_limit := case when v_pdist is not null then pp.radius_m else v_site.radius_m end;
  -- Se descuenta la precisión del GPS (hasta 50 m): solo cuenta como "fuera" lo que de verdad está fuera.
  v_outside := v_ref is not null and v_ref - least(coalesce(p_accuracy_m, 0), 50) > v_limit;
  v_reject := v_outside and v_validate;
  v_hm := private.hora(v_site.company_id, v_at);

  -- Hora vieja (más de 2 h) o ubicación falsa: se guarda, pero no cuenta para ninguna ronda.
  if not v_stale and not v_mocked then
    select * into r from public.patrol_rounds
     where site_id = pp.site_id and status in ('pending', 'missed')
       and due_at <= v_at and v_at <= expires_at + interval '5 minutes'
       and (not zoned or post_id is not distinct from pp.post_id)
     order by due_at desc limit 1 for update;
    -- Zona ajena: no cuenta. Vale si tiene el puesto ahora, lo cubre, o lo tenía cuando escaneó (cola sin señal).
    if r.id is not null and r.zoned and r.post_id is not null
       and not exists (select 1 from private.patrol_people(pp.site_id, r.post_id) x where x.person_id = v_uid) then
      select h.kind, h.post_id into v_last_kind, v_last_post from public.post_handovers h
       where h.site_id = pp.site_id and h.actor_id = v_uid and h.kind in ('reception', 'delivery')
         and h.created_at <= v_at + interval '5 minutes'
       order by h.created_at desc, h.id desc limit 1;
      if v_last_kind is distinct from 'reception' or v_last_post is distinct from r.post_id then
        select name into v_other from public.site_posts where id = r.post_id;
        r := null;
      end if;
    end if;
  end if;
  v_try := r.id;
  -- Con "Validar GPS", fuera del punto no cuenta (queda anotado contra la ronda que intentó).
  if v_reject then r := null; end if;

  insert into public.patrol_scans (id, company_id, site_id, round_id, attempt_round_id, point_id, guard_id, scanned_at,
                                   lat, lng, distance_m, point_distance_m, outside, offline, device_id, accuracy_m,
                                   is_mocked, time_review, method, photo_path)
  values (p_id, pp.company_id, pp.site_id, r.id, v_try, pp.id, v_uid, v_at, p_lat, p_lng, v_dist, v_pdist, v_outside,
          private.is_offline(p_happened_at), p_device_id, p_accuracy_m, p_is_mocked, v_stale, p_method, p_photo)
  on conflict (id) do nothing;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    return jsonb_build_object('status', 'duplicate');
  end if;

  if v_mocked then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_falsa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'red', p_title => 'Ronda escaneada con ubicación falsa',
      p_detail => pp.name || ' · el teléfono marcó la ubicación como simulada · ' || v_hm || ' · no cuenta para la ronda');
  elsif v_stale then
    perform private.alert_open(
      p_kind => 'ronda_hora_por_revisar', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'orange', p_title => 'Escaneo de ronda con hora por revisar',
      p_detail => pp.name || ' · el teléfono declaró una hora de hace más de 2 horas · no cuenta para la ronda hasta que alguien lo revise');
  elsif v_outside and v_validate then
    -- H3: UNA alerta por ronda (o por escaneo si no hubo ronda), con todos los puntos fuera.
    select count(*), string_agg(p.name || ' (' || round(coalesce(x.point_distance_m, x.distance_m))::int || ' m)', ', '
                                order by x.scanned_at)
      into v_cnt, v_list
      from public.patrol_scans x join public.patrol_points p on p.id = x.point_id
     where x.outside and x.round_id is null and ((v_try is not null and x.attempt_round_id = v_try) or x.id = p_id);
    v_key := case when v_try is null then p_id else md5(v_try::text || '|outside')::uuid end;
    v_text := case when v_cnt = 1 then '1 punto' else v_cnt || ' puntos' end || ' fuera del lugar: ' || v_list ||
            ' · límite ' || v_limit || ' m' || case when v_pdist is not null then ' del punto' else ' del sitio' end ||
            ' · no cuentan para la ronda · último ' || v_hm;
    perform private.alert_open(
      p_kind => 'ronda_fuera_del_sitio', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => v_key,
      p_severity => 'orange', p_title => 'Ronda escaneada fuera del sitio',
      p_detail => v_text);
    if not found then  -- la de esta ronda ya existe: su detalle dice todos los puntos que quedaron fuera
      update public.alerts set detail = v_text
       where source = 'round' and source_id = v_key
         and resolved_at is null and reviewed_at is null;
    end if;
  elsif v_validate and v_ref is null then
    perform private.alert_open(
      p_kind => 'ronda_sin_ubicacion', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda sin ubicación',
      p_detail => pp.name || ' · el teléfono no dio ubicación · ' || v_hm || ' · cuenta, pero queda por revisar');
  elsif v_validate and v_weak then
    perform private.alert_open(
      p_kind => 'ronda_ubicacion_imprecisa', p_company_id => pp.company_id, p_site_id => pp.site_id, p_guard_id => v_uid,
      p_source => 'round', p_source_id => p_id, p_severity => 'yellow', p_title => 'Escaneo de ronda con ubicación imprecisa',
      p_detail => pp.name || ' · precisión de ' || round(p_accuracy_m)::int || ' m: no es prueba de presencia · ' || v_hm);
  end if;

  if r.id is not null then
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_missing from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_missing = 0 then
      if r.status = 'pending' then
        v_done := true;
        update public.patrol_rounds
           set status = 'done', done_at = v_at, closed_at = coalesce(closed_at, now()),
               points_total = (select count(*) from private.patrol_round_point_ids(r.id))
         where id = r.id;
      else
        -- La ronda ya estaba vencida: NO se cierra sola con la hora del teléfono.
        -- La alerta sigue abierta y queda anotada para que un supervisor o administrador decida.
        v_review := true;
        update public.alerts
           set detail = case when detail like '%por revisar%' then detail
                             else coalesce(detail || ' · ', '') || 'Escaneos completos recibidos ' || private.hora(alerts.company_id, now()) || ': por revisar' end
         where (id = r.alert_id or (source = 'round' and source_id in (r.id, md5(r.id::text || '|red')::uuid)))
           and resolved_at is null;
      end if;
    end if;
  end if;
  return jsonb_build_object('status', 'ok', 'point', pp.name, 'outside', v_outside, 'rejected', v_reject,
                            'distance_m', round(v_ref)::int, 'limit_m', v_limit,
                            'in_round', r.id is not null, 'scanned', v_scanned, 'missing', v_missing,
                            'done', v_done, 'review', v_review or v_stale, 'mocked', v_mocked,
                            'other_zone', v_other);
end $$;

create or replace function private.phone_sleep_check(p_guard uuid, p_company uuid, p_site uuid, p_at timestamp with time zone, p_slept integer, p_battery integer, p_perms jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_tz text := private.photo_tz();
  v_n int;
  v_name text;
  v_sname text;
  v_line text;
  v_miss text[];
  v_key uuid;
  v_k int := 0;
begin
  if p_slept is null or p_slept <= 0 then return; end if;
  select count(*) into v_n from public.guard_beats b
   where b.guard_id = p_guard and b.site_id = p_site and b.slept_s is not null
     and b.happened_at > p_at - interval '60 minutes' and b.happened_at <= p_at;
  if p_slept < private.phone_sleep_min_s() and v_n < 3 then return; end if;

  select p.full_name into v_name from public.profiles p where p.id = p_guard;
  select s.name into v_sname from public.sites s where s.id = p_site;
  v_miss := private.guard_perms_missing(p_perms);
  v_line := 'Sin funcionar de ' || private.hora(p_company, p_at - make_interval(secs => p_slept))
            || ' a ' || private.hora(p_company, p_at)
            || ' (' || private.elapsed_text(make_interval(secs => p_slept)) || ')'
            || case when p_battery is not null then ', batería ' || p_battery || ' %' else '' end || '.';

  -- El aviso del día que sigue abierto; si los anteriores ya se atendieron, uno nuevo (llave con número de vuelta).
  loop
    v_key := md5('telefono_duerme|' || p_guard::text || '|' || p_site::text || '|'
                 || to_char(p_at at time zone v_tz, 'YYYYMMDD') || case when v_k > 0 then '|' || v_k else '' end)::uuid;
    exit when v_k >= 20 or not exists (
      select 1 from public.alerts a where a.source = 'other' and a.source_id = v_key
         and (a.reviewed_at is not null or a.resolved_at is not null or a.case_state = 'closed'));
    v_k := v_k + 1;
  end loop;

  perform private.alert_open(
    p_kind => 'app_dormida', p_company_id => p_company, p_site_id => p_site, p_guard_id => p_guard, p_source => 'other',
    p_source_id => v_key, p_severity => 'orange', p_title => 'Sin señales · teléfono',
    p_detail => 'La app SaaS-DAG dejó de funcionar en el teléfono de ' || coalesce(v_sname, 'el sitio')
          || ' (' || coalesce(v_name, 'guarda') || ') con el turno abierto. '
          || 'Lo más común es que el teléfono la cierre para ahorrar batería. '
          || case when cardinality(v_miss) > 0 then 'Le falta: ' || array_to_string(v_miss, ', ') || '. ' else '' end
          || 'Revise ese teléfono: 1) Abra SaaS-DAG y complete "Preparar este teléfono" si lo pide. '
          || '2) Ajustes > Aplicaciones > SaaS-DAG: "Inicio automático" encendido y batería "Sin restricciones". '
          || '3) En las apps recientes, mantenga presionada SaaS-DAG y toque el candado. '
          || '4) Xiaomi, Redmi o Poco: Ajustes > Batería > engranaje > "Limpiar la caché cuando el dispositivo esté bloqueado" en "Nunca".'
          || chr(10) || v_line);
  if not found then  -- ya había una de este turno: se le suma la línea, una sola vez
    update public.alerts set detail = left(detail || chr(10) || v_line, 4000)
     where source = 'other' and source_id = v_key
       and reviewed_at is null and resolved_at is null and case_state <> 'closed' and position(v_line in detail) = 0;
  end if;
end $$;

create or replace function private.photo_request_alert(p_task uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  t public.photo_tasks%rowtype;
  v_id uuid;
  v_point text;
  v_asker text;
  v_mins int;
begin
  select * into t from public.photo_tasks where id = p_task;
  if not found or t.kind <> 'request' then return null; end if;
  select id into v_id from public.alerts where source = 'photo' and source_id = p_task;
  if v_id is not null then return v_id; end if;
  select name into v_point from public.photo_points where id = t.point_id;
  v_asker := coalesce(private.photo_asker_name(p_task), 'La central');
  v_mins := greatest(1, ceil(extract(epoch from t.expires_at - t.notify_at) / 60)::int);
  select x.id into v_id from private.alert_open(
    p_kind => 'foto_pedida', p_company_id => t.company_id, p_site_id => t.site_id, p_guard_id => t.guard_id, p_source => 'photo',
    p_source_id => p_task, p_severity => 'yellow', p_title => 'Foto pedida: ' || coalesce(v_point, 'punto'),
    p_detail => v_asker || ' pidió una foto' || coalesce(': “' || t.note || '”', '') || ' · plazo ' || v_mins || ' min',
    p_asked_by => t.requested_by) x;
  if v_id is null then
    select id into v_id from public.alerts where source = 'photo' and source_id = p_task;
    return v_id;
  end if;
  -- Una solicitud que sale bien no es una falta por revisar.
  update public.alerts set review_pending = false, suggested_fault = null where id = v_id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
  values (t.company_id, v_id, t.site_id, 'Sistema', 'system', 'photo_asked',
          v_asker || ' pidió foto de ' || coalesce(v_point, 'un punto') || coalesce(': “' || t.note || '”', '') ||
          ' · el guarda tiene ' || v_mins || ' min');
  return v_id;
end $$;

create or replace function private.photo_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  t record;
  r record;
  v_mins int;
  v_last timestamptz;
  v_base timestamptz;
  v_limit int;
  v_expired int := 0;
  v_paused int := 0;
  v_cancelled int := 0;
  v_scheduled int := 0;
  v_gap int := 0;
  v_n int;
  ps_row public.photo_settings%rowtype;
begin
  -- 0. Avisos programados que aún no salen en sitios apagados o sin guarda de turno: se cancelan.
  update public.photo_tasks pt set status = 'cancelled', closed_at = now()
   where pt.kind = 'scheduled' and pt.status = 'pending' and pt.notify_at > now()
     and (not exists (select 1 from public.photo_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pt.site_id and ps.enabled and private.module_on(st.company_id, 'fotos'))
          or not exists (select 1 from private.photo_duty(pt.site_id)));
  get diagnostics v_cancelled = row_count;

  -- 1. Vencidos.
  for t in
    select pt.*, coalesce(ps.response_minutes, 10) as resp, coalesce(ps.request_minutes, 15) as req,
           pp.name as point_name
    from public.photo_tasks pt
    join public.photo_points pp on pp.id = pt.point_id
    left join public.photo_settings ps on ps.site_id = pt.site_id
    where pt.status = 'pending' and pt.expires_at < now()
    order by pt.expires_at
    for update of pt skip locked
  loop
    v_mins := case when t.kind = 'request' then t.req else t.resp end;
    -- Ingreso o salida registrados mientras corría el plazo: se alarga una vez, sin alerta.
    if not t.entry_paused then
      select max(x) into v_last from (
        select e.entered_at as x from public.access_entries e
         where e.site_id = t.site_id and e.entered_at > t.notify_at
        union all
        select e.exited_at from public.access_entries e
         where e.site_id = t.site_id and e.exited_at > t.notify_at) q;
      if v_last is not null and v_last > t.expires_at - make_interval(mins => v_mins) then
        update public.photo_tasks
           set expires_at = greatest(v_last, now()) + make_interval(mins => v_mins), entry_paused = true
         where id = t.id;
        v_paused := v_paused + 1;
        continue;
      end if;
    end if;
    update public.photo_tasks set status = 'expired', closed_at = now() where id = t.id;
    perform private.alert_open(
      p_kind => case when t.kind = 'request' then 'foto_no_atendida' else 'foto_no_enviada' end, p_company_id => t.company_id,
      p_site_id => t.site_id, p_guard_id => t.guard_id, p_source => 'photo', p_source_id => t.id, p_severity => 'orange',
      p_title => case when t.kind = 'request' then 'Solicitud de foto no atendida' else 'Reporte con foto no enviado' end,
      p_detail => t.point_name || ' · venció ' ||
              private.hora(t.company_id, t.expires_at) ||
              case when t.postponed_count > 0 then ' · pospuesto ' || t.postponed_count || ' vez/veces' else '' end ||
              coalesce(' · ' || t.note, ''));
    v_expired := v_expired + 1;
  end loop;

  -- 2 y 3. Por sitio activo y de turno.
  for r in
    select ps as s, d.guard_id as duty_guard, d.since as duty_since
    from public.photo_settings ps
    join public.sites st on st.id = ps.site_id and st.active
    cross join lateral private.photo_duty(ps.site_id) d
    where ps.enabled and private.module_on(st.company_id, 'fotos')
      and exists (select 1 from public.photo_points pp where pp.site_id = ps.site_id and pp.active)
  loop
    ps_row := r.s;
    if private.photo_schedule(ps_row.site_id) is not null then
      v_scheduled := v_scheduled + 1;
    end if;

    select max(pt.done_at) into v_last from public.photo_tasks pt
     where pt.site_id = ps_row.site_id and pt.status = 'done';
    v_base := greatest(v_last, ps_row.enabled_at, r.duty_since);
    v_limit := case when private.photo_in_rest(ps_row, now()) then ps_row.rest_gap_minutes
                    else ps_row.max_gap_minutes end;
    -- Margen: plazo de respuesta + una vuelta del cron.
    if v_base is not null and now() - v_base > make_interval(mins => v_limit + ps_row.response_minutes + 5) then
      perform private.alert_open(
        p_kind => 'sitio_sin_foto', p_company_id => ps_row.company_id, p_site_id => ps_row.site_id, p_guard_id => r.duty_guard,
        p_source => 'photo_gap', p_source_id => md5(ps_row.site_id::text || '|' || v_base::text || '|orange')::uuid,
        p_severity => 'orange', p_title => 'Sitio sin reporte con foto',
        p_detail => 'Último reporte: ' || coalesce(private.hora(ps_row.company_id, v_last), 'ninguno')
              || ' · máximo ' || v_limit || ' min');
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
    if v_base is not null and now() - v_base > make_interval(mins => 2 * v_limit + ps_row.response_minutes + 5) then
      perform private.alert_open(
        p_kind => 'sitio_sin_foto', p_company_id => ps_row.company_id, p_site_id => ps_row.site_id, p_guard_id => r.duty_guard,
        p_source => 'photo_gap', p_source_id => md5(ps_row.site_id::text || '|' || v_base::text || '|red')::uuid,
        p_severity => 'red', p_title => 'Sitio sin reporte con foto (el doble del máximo)',
        p_detail => 'Último reporte: ' || coalesce(private.hora(ps_row.company_id, v_last), 'ninguno')
              || ' · máximo ' || v_limit || ' min');
      get diagnostics v_n = row_count;
      v_gap := v_gap + v_n;
    end if;
  end loop;

  return jsonb_build_object('expired', v_expired, 'paused', v_paused, 'cancelled', v_cancelled,
                            'scheduled', v_scheduled, 'gap_alerts', v_gap);
end $$;

create or replace function private.post_empty_check(p_post uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  e record;
  c public.alerts%rowtype;
  v_prev public.alerts%rowtype;
  v_just public.alerts%rowtype;
  v_when timestamptz;
  v_rel uuid;
  v_key uuid;
  v_new boolean;
  v_quiet boolean := false;
  v_coming boolean;
  p record;
begin
  select * into e from private.post_empty(p_post);
  c := private.post_empty_case(p_post);
  if e.reason is null then
    if c.id is not null then perform private.post_guard_back(p_post, c); end if;
    return false;
  end if;
  if c.id is not null then
    perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
       from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
    -- Ya está en rojo: suena. O dice "en camino": si quien iba ya no va, o no llegó a su hora, vuelve a rojo, suena y sube por su
    -- dueña (private.cover_alert_sync, R17), en el reloj de las llegadas. Aquí no se toca.
    -- Amarillo porque alguien lo atiende: tiene su plazo y su reloj (private.attend_tick). Tampoco se toca.
    if not private.case_left_alone(c) then return false; end if;
    -- Abierto y sin dueño: quien iba dejó de ir cuando el puesto ya no pedía guarda, y ahora el puesto pide guarda otra vez y
    -- sigue vacío. Un caso abierto que nadie lleva no tapa la roja (R19): se decide abajo, como si no sonara.
    v_quiet := true;
  end if;
  if e.reason = 'gone' then v_just := private.outside_justified(e.guard_id, p_post, e.since); end if;
  if e.alert_at > now()
     -- El supervisor justificó esta misma salida ("hace una ronda por la calle"): vale el plazo del sitio, igual que si cerrara la roja.
     or e.reason = 'gone' and v_just.closed_at + make_interval(mins => private.closed_alert_minutes(v_just.site_id)) > now() then
    return false;
  end if;

  -- El candado de submit_handover y duty_end. Si alguien está recibiendo ahora mismo, se mira en la próxima vuelta.
  if not private.posts_lock(array[p_post], false) then return false; end if;
  select sp.id, sp.site_id, st.company_id into p from public.site_posts sp join public.sites st on st.id = sp.site_id
   where sp.id = p_post;
  if not found then return false; end if;
  select * into e from private.post_empty(p_post);
  if e.reason is null then return false; end if;

  -- ¿Alguien va en camino a este puesto, y a tiempo (R17)? Quién va lo dice solo private.post_on_way, no lo que diga una alerta.
  -- Si no llega a su hora, deja de contar aquí.
  v_coming := exists (select 1 from private.post_on_way(p.site_id, p_post) o where not o.late);

  -- Va a tiempo y otro aviso abierto de este puesto ya lo dice ("en camino"): no suena otra. Si no llega, ese aviso vuelve a rojo
  -- por su dueña (private.cover_alert_sync) y aquí deja de contar.
  if v_coming and exists (select 1 from public.alerts a where a.post_id = p_post and a.source in ('relief', 'late_start')
                             and a.case_state <> 'closed' and a.reviewed_at is null and a.resolved_at is null and a.cover_state = 'en_camino') then
    return false;
  end if;

  if v_quiet then
    select a.* into c from public.alerts a where a.id = c.id for update;
    if v_coming or not private.relief_case_open(c) or not private.case_left_alone(c) then return false; end if;
    update public.alerts set severity = 'red', detail = e.detail where id = c.id;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (c.company_id, c.id, c.site_id, 'Sistema', 'system', 'timeline',
            left('Vuelve a rojo: el puesto sigue sin guarda y ya nadie va en camino. Antes decía: ' || coalesce(c.detail, c.title), 600));
    perform private.alert_ring(c.id, '🔴 Puesto sin guarda', e.detail);
    -- Este caso ya tuvo una primera respuesta ("va en camino"): la escalera de "nadie respondió" no lo vuelve a mirar. Sube de una
    -- vez al administrador y a monitoreo, igual que cuando quien iba deja de ir en horario (R17).
    -- PUNTO ÚNICO DE SUBIDA de este caso (F7). Hoy sube de una vez al administrador y a monitoreo, igual que los demás compromisos
    -- caídos publicados (PR 213: "No puedo llegar", no llegó a su hora). La regla nueva de Isaac (24 dic: primero supervisores y
    -- monitoreo; al administrador si no lo resuelven, o de una vez la segunda vez) tiene dueña en el PR 226
    -- (private.alert_hold_failed): ese PR cambia ESTA llamada junto con las del 213. No escribir aquí otra versión de esa regla.
    perform private.alert_auto_escalate(c.id, 'El puesto sigue sin guarda y ya nadie va en camino. Pasó al administrador y a monitoreo.',
                                        '🔴 Nadie va en camino: ', 'El puesto sigue sin guarda. Mande a alguien.');
    return true;
  end if;

  select a.* into v_prev from public.alerts a
   where a.site_id = p.site_id and a.post_id = p_post and a.source in ('relief', 'late_start') and a.created_at > now() - interval '30 days'
     and private.case_post_empty(a)
   order by a.created_at desc, a.id desc limit 1;
  v_when := coalesce(v_prev.closed_at, v_prev.reviewed_at, v_prev.resolved_at);
  -- Una persona la cerró con el puesto vacío y nadie ha estado desde entonces: su cierre vale el plazo del sitio, no para siempre.
  if v_prev.id is not null and private.closed_by_person(v_prev) and v_prev.cover_state is distinct from 'cubierto'
     and not private.post_manned_since(p_post, e.guard_id, v_when) then
    if now() < v_when + make_interval(mins => private.closed_alert_minutes(p.site_id)) then return false; end if;
    -- Este mismo puesto vacío ya tuvo su roja, una persona la cerró y alguien va en camino a tiempo: no suena otra (R19). Distinto es
    -- el puesto que queda vacío sin haber tenido alerta (el guarda se fue antes de que llegara quien iba a cubrirlo): ese hecho es
    -- nuevo y suena, porque quien va cuenta al llegar, no al decir que va (R17).
    if v_coming then return false; end if;
    if v_when > now() - interval '12 hours' then v_rel := v_prev.id; end if;
  end if;
  v_rel := coalesce(v_rel, v_just.id);
  -- La misma ausencia ya tuvo su alerta y esa terminó, o el guarda volvió y se fue otra vez con el caso abierto: la siguiente lleva otra
  -- llave, una por cada vez. Con el caso abierto, alert_one_case la suma a él, lo pone en rojo y suena.
  v_key := e.key;
  loop
    c := private.relief_case(v_key);
    exit when c.id is null;
    v_key := md5(v_key::text || '|' || c.id::text || '|' || coalesce(extract(epoch from coalesce(c.closed_at, c.reviewed_at, c.resolved_at))::bigint::text, ''))::uuid;
  end loop;

  perform private.alert_open(
    p_kind => 'puesto_sin_guarda', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p_post,
    p_guard_id => case when e.reason <> 'cover' then e.guard_id end, p_source => 'relief', p_source_id => v_key,
    p_severity => 'red', p_title => 'Puesto sin guarda', p_detail => coalesce(private.closed_alert_note(v_rel), '') || e.detail,
    p_related_alert_id => v_rel);
  v_new := found;
  c := private.relief_case(v_key);  -- la nueva, o el caso abierto del puesto al que se sumó (alert_one_case)
  if c.id is null then return false; end if;
  if not v_new and v_rel is not null then
    update public.alerts set related_alert_id = v_rel where id = c.id and id <> v_rel and related_alert_id is null;
  end if;
  perform private.outside_to_case(g.guard_id, c.site_id, c.id, 'Su puesto quedó sin guarda: sigue en el caso "Puesto sin guarda".')
     from private.post_guards(p_post) g where g.reception_id is not null and not g.counts;
  return true;
end $$;

create or replace function private.post_no_shift_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  p record;
  v_prev public.alerts%rowtype;
  v_n int := 0;
begin
  update public.alerts a
     set reviewed_at = now(), review_outcome = 'justified',
         review_note = 'Resuelta sola: alguien recibió el puesto, empezó un turno cargado o el puesto dejó de pedir guardas.'
   where a.source = 'other' and a.kind = 'puesto_sin_turno' and private.relief_case_open(a)
     and not private.post_no_shift(a.post_id, now());
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id, st.name as site_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active and st.status = 'approved'
      join public.companies c on c.id = st.company_id and c.active
     where sp.active and private.post_hours_now(sp.id) and private.post_hours_now(sp.id, now() - interval '15 minutes')
       and private.post_no_shift(sp.id, now()) and private.post_no_shift(sp.id, now() - interval '15 minutes')
       -- Ya tiene otro caso que lo dice (el turno que nadie inició).
       and not exists (select 1 from public.alerts a where a.post_id = sp.id and a.source in ('relief', 'late_start') and private.relief_case_open(a))
  loop
    select a.* into v_prev from public.alerts a
     where a.site_id = p.site_id and a.post_id = p.id and a.source = 'other' and a.kind = 'puesto_sin_turno'
     order by a.created_at desc, a.id desc limit 1;
    continue when v_prev.id is not null and (private.relief_case_open(v_prev)
                                             or private.closed_by_person(v_prev) and v_prev.closed_at > now() - interval '24 hours');
    perform private.alert_open(
      p_kind => 'puesto_sin_turno', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id, p_source => 'other',
      p_source_id => md5(p.id::text || '|sinturno|' || coalesce(v_prev.id::text, ''))::uuid, p_severity => 'orange',
      p_title => 'Puesto sin turno programado',
      p_detail => p.site_name || ': ' || p.name || ' necesita guarda a esta hora, no tiene ningún turno cargado y nunca ha entrado nadie. Cargue un turno, o cambie el horario del puesto.',
      p_related_alert_id => v_prev.id);
    if found then v_n := v_n + 1; end if;
  end loop;
  return v_n;
end $$;

create or replace function private.post_short_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  p record;
  s private.post_short%rowtype;
  v_have int;
  v_gone text;
  v_cover text;
  v_n int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, sp.guards_on_duty as need, st.company_id, (sp.active and st.active) as vivo
      from public.site_posts sp join public.sites st on st.id = sp.site_id
     where (sp.active and st.active and sp.guards_on_duty >= 2)
        -- También los que tienen la cuenta abierta: si el puesto baja a 1 guarda o se apaga, su aviso se cierra aquí.
        or exists (select 1 from private.post_short x where x.post_id = sp.id)
  loop
    select count(*) into v_have from private.post_guards(p.id) pg where pg.counts;
    if p.vivo and v_have >= 1 and v_have < p.need and private.post_needs_guard(p.id) then
      insert into private.post_short (post_id, since, have, need) values (p.id, now(), v_have, p.need)
      on conflict (post_id) do update set have = excluded.have, need = excluded.need;
      select * into s from private.post_short where post_id = p.id;
      if s.since <= now() - interval '10 minutes' then
        select string_agg(pr.full_name || ' no lo entregó y ' || private.gone_text(p.company_id, pg.outside, pg.gone_since), '; ') into v_gone
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts and pg.reception_id is not null;
        select string_agg(pr.full_name || ' lo cubría y ya no está desde las ' || private.hora(p.company_id, pg.gone_since), '; ') into v_cover
          from private.post_guards(p.id) pg join public.profiles pr on pr.id = pg.guard_id
         where not pg.counts and pg.reception_id is null;
        perform private.alert_open(
          p_kind => 'puesto_incompleto', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id,
          p_guard_id => (select pg.guard_id from private.post_guards(p.id) pg where not pg.counts and pg.reception_id is not null order by pg.since desc limit 1),
          p_source => 'relief', p_source_id => md5(p.id::text || '|falta|' || s.since::text)::uuid, p_severity => 'orange',
          p_title => 'Falta un guarda en el puesto',
          p_detail => p.name || ': hay ' || v_have || ' de ' || p.need || ' guardas desde las ' || private.hora(p.company_id, s.since) || '.'
                || coalesce(' ' || v_gone || '.', '') || coalesce(' ' || v_cover || '.', '')
                || case when v_gone is null and v_cover is null then ' Nadie más ha recibido el puesto.' else '' end);
        if found then v_n := v_n + 1; end if;
      end if;
    elsif exists (select 1 from private.post_short x where x.post_id = p.id) then
      delete from private.post_short where post_id = p.id;
      update public.alerts a
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = case when not p.vivo then 'El puesto o el sitio ya no está activo.'
                                when v_have >= p.need then 'Resuelta sola: el puesto ya tiene los guardas que pide a la vez (' || p.need || ').'
                                when v_have = 0 then 'El puesto quedó sin ningún guarda: sigue en "Puesto sin guarda".'
                                else 'El puesto ya no debe estar cubierto a esta hora.' end
       where a.source = 'relief' and a.post_id = p.id and a.kind = 'puesto_incompleto' and a.reviewed_at is null;
    end if;
  end loop;
  return v_n;
end $$;

create or replace function private.presence_check(p_guard uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  g record;
  k text;
  v_duty jsonb;
  v_since timestamptz;
  v_start timestamptz;
  v_rule record;
  v_kind text;  -- el hecho que cuida cada vuelta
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
  v_same boolean;
  v_ended boolean;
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
      v_kind := case k when 'gps' then 'sin_ubicacion' when 'outside' then 'fuera_del_puesto' else 'sin_senales' end;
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
           where source = 'presence' and guard_id = g.guard_id and kind = v_kind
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
           where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind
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
      -- Su puesto ya cuenta como vacío: lo dice la roja "Puesto sin guarda" (R19), que es del puesto. Un solo caso, no dos.
      if k = 'outside' and (exists (select 1 from private.post_empty((v_duty ->> 'post_id')::uuid))
                            or (private.post_empty_case((v_duty ->> 'post_id')::uuid)).id is not null) then continue; end if;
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
      -- Lo último que pasó con esta condición en este turno. Una alerta CERRADA nunca tapa la condición para siempre:
      --  * la cerró una PERSONA (justificada o falta) mientras SEGUÍA pasando: vale private.closed_alert_minutes(sitio).
      --    Dentro de ese plazo no vuelve; al vencer, si la condición sigue, sale una alerta nueva, ligada, una vez por
      --    vencimiento. Los latidos sueltos no cuentan como volver; con una falta, reportar con regularidad sí.
      --  * la cerró una persona cuando la causa YA había terminado: fue sobre algo pasado. No tapa nada: lo que pase
      --    ahora es otra alerta y sale a su tiempo normal.
      --  * la cerró el sistema: no es una decisión de nadie; si la condición sigue o vuelve, sale otra.
      v_rel := null;
      select a.id, a.source_id, a.reviewed_at, a.resolved_at, a.case_state, a.case_outcome, a.related_alert_id,
             coalesce(a.closed_at, a.reviewed_at, a.resolved_at) as closed_when,
             private.closed_by_person(a) as by_person into v_prev
        from public.alerts a
       where a.source = 'presence' and a.guard_id = g.guard_id and a.kind = v_kind and a.created_at >= v_since
       order by a.created_at desc, (a.case_state <> 'closed') desc, coalesce(a.closed_at, a.reviewed_at) desc nulls first limit 1;
      if found then
        if v_prev.reviewed_at is null and v_prev.resolved_at is null and v_prev.case_state <> 'closed' then
          -- Sigue abierta: es esa (un episodio = una sola alerta, aunque lleguen latidos sueltos).
          v_sid := v_prev.source_id;
          v_open := v_prev.id;
          -- Un corte a mano que se supo después de cerrar también viene ligado, pero no nació por vencer un plazo.
          if not private.alert_cut_by_hand(v_open) then v_rel := v_prev.related_alert_id; end if;
        else
          -- Si al cerrarla la causa ya había terminado (el teléfono ya había vuelto), lo de ahora es otra cosa.
          v_ended := private.alert_cause_ended(v_prev.id);
          v_same := not v_ended
                    and (v_start <= v_prev.closed_when
                         or (k = 'silent' and (select count(*) from public.guard_beats b
                                                where b.guard_id = g.guard_id and b.received_at > v_prev.closed_when) < 3));
          if v_prev.by_person and not v_ended and (v_same or v_prev.case_outcome = 'justified') then
            if now() < v_prev.closed_when + make_interval(mins => private.closed_alert_minutes(g.site_id)) then
              v_skip := true;
            else
              v_rel := v_prev.id;
            end if;
          end if;
          -- Mismo inicio que la cerrada: sin esto la nueva chocaría con la vieja y no nacería.
          if v_same or v_rel is not null then
            v_sid := md5(v_sid::text || '|j|' || extract(epoch from v_prev.closed_when)::bigint::text)::uuid;
          end if;
        end if;
      end if;
      if v_rel is not null then v_detail := coalesce(private.closed_alert_note(v_rel), '') || v_detail; end if;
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
        select x.id into v_id from private.alert_open(
          p_kind => v_kind, p_company_id => g.company_id, p_site_id => g.site_id, p_guard_id => g.guard_id,
          p_source => 'presence', p_source_id => v_sid, p_severity => v_sev, p_title => v_rule.title, p_detail => v_detail,
          p_related_alert_id => v_rel) x;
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
end $$;

create or replace function private.presence_just_track()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_since timestamptz;
  v_duty jsonb;
  v_n int;
  v_gname text;
  v_sname text;
  u uuid;
  v_id uuid;
begin
  if new.source <> 'presence' then return new; end if;
  -- (1) se justifica por una persona
  if new.case_state = 'closed' and new.case_outcome = 'justified' and new.closed_by is not null
     and new.closed_role is distinct from 'system'
     and (tg_op = 'INSERT' or old.case_state is distinct from 'closed' or old.case_outcome is distinct from 'justified') then
    v_since := null;
    if new.guard_id is not null then
      begin
        v_duty := private.guard_duty_now(new.guard_id);
        v_since := (v_duty ->> 'since')::timestamptz;
      exception when others then v_since := null;
      end;
    end if;
    v_since := coalesce(v_since, new.created_at);
    insert into public.presence_justifications (alert_id, company_id, site_id, guard_id, kind, turn_since, justified_by,
           justified_name, justified_role, note, justified_at, expires_at)
    values (new.id, new.company_id, new.site_id, new.guard_id, new.title, v_since, new.closed_by, new.closed_name,
            new.closed_role, coalesce(new.case_note, new.review_note), coalesce(new.closed_at, now()),
            coalesce(new.closed_at, now()) + make_interval(mins => private.closed_alert_minutes(new.site_id)))
    on conflict (alert_id) do nothing;
    select count(*) into v_n from public.presence_justifications j join public.alerts x on x.id = j.alert_id
     where j.guard_id is not distinct from new.guard_id and x.kind = new.kind and j.turn_since = v_since;
    if v_n > 3 then
      select full_name into v_gname from public.profiles where id = new.guard_id;
      select name into v_sname from public.sites where id = new.site_id;
      perform private.alert_open(
        p_kind => 'justificaciones_repetidas', p_company_id => new.company_id, p_source => 'other',
        p_source_id => md5('just3|' || coalesce(new.guard_id::text, '') || '|' || new.title || '|' || extract(epoch from v_since)::bigint::text)::uuid,
        p_severity => 'orange', p_title => 'Justificaciones repetidas',
        p_detail => coalesce(v_sname || ': ', '') || '«' || new.title || '» de ' || coalesce(v_gname, 'un guarda') || ' se ha justificado '
              || v_n || ' veces en este turno. Revísalas en Justificaciones: confírmalas o corrígelas.',
        p_related_guard_id => new.guard_id);
    end if;
  end if;
  -- (2) el administrador cambió el resultado: queda marcada como rectificada
  if tg_op = 'UPDATE' and old.case_outcome = 'justified' and new.case_outcome is distinct from 'justified' then
    update public.presence_justifications
       set rectified_at = coalesce(rectified_at, now()), rectified_by = coalesce(rectified_by, (select auth.uid()))
     where alert_id = new.id;
  end if;
  -- (3) la alerta nueva que salió al vencer se enlaza con la justificación anterior
  if tg_op = 'INSERT' and new.related_alert_id is not null then
    update public.presence_justifications set reappeared_alert_id = new.id
     where alert_id = new.related_alert_id and reappeared_alert_id is null;
  end if;
  return new;
end $$;

create or replace function private.relief_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  p record;
  c record;
  v_open public.shift_coverages%rowtype;
  v_late interval;
  v_name text;
  v_gname text;
  v_n int;
  v_alerts int := 0;
  v_cov int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, st.company_id
    from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
    where sp.active
  loop
    perform private.cover_left_check(p.id);
    if private.post_empty_check(p.id) then v_alerts := v_alerts + 1; end if;
    -- El puesto está solo: nadie debe decir que el anterior "sigue en el puesto".
    if exists (select 1 from private.post_empty(p.id)) then continue; end if;
    select * into c from private.relief_check(p.id);
    if c.guard_id is not null then
      v_late := now() - c.ends_at;
      select full_name into v_name from public.profiles where id = c.next_guard_id;
      select full_name into v_gname from public.profiles where id = c.guard_id;
      if v_late > interval '15 minutes' then
        if not exists (select 1 from public.shift_coverages x where x.post_id = p.id and x.ended_at is null) then
          -- Si alguien está tocando ese sitio (quizá el relevo, recibiendo), se mira en la siguiente pasada.
          v_open := private.relief_stay_open(p.id, false);
          if v_open.id is null then continue; end if;
          v_cov := v_cov + 1;
        end if;
        perform private.alert_open(
          p_kind => 'relevo_no_llego', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id,
          p_guard_id => c.guard_id, p_related_guard_id => c.next_guard_id, p_source => 'relief',
          p_source_id => md5(c.shift_id::text || '|15')::uuid, p_severity => 'orange', p_title => 'El relevo no llegó',
          p_detail => p.name || ': ' || coalesce(v_name, 'nadie programado') || ' debía llegar a las ' ||
                private.hora(p.company_id, c.ends_at) || '. ' ||
                coalesce(v_gname, 'El guarda') || ' sigue en el puesto.');
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
      select * into v_open from public.shift_coverages where post_id = p.id and ended_at is null;
      if v_late > interval '60 minutes' and v_open.decided_by is null then
        perform private.alert_open(
          p_kind => 'relevo_sin_decision', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id,
          p_guard_id => c.guard_id, p_related_guard_id => c.next_guard_id, p_source => 'relief',
          p_source_id => md5(c.shift_id::text || '|60')::uuid, p_severity => 'red',
          p_title => 'El relevo no llegó (1 hora sin decisión)',
          p_detail => p.name || ': decida si sigue el mismo guarda o si el supervisor cubre.');
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
      end if;
    end if;
  end loop;
  return jsonb_build_object('relief_alerts', v_alerts, 'coverages_opened', v_cov);
end $$;

create or replace function private.shift_end_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  p record;
  o record;
  v_name text;
  v_hm text;
  v_yellow int := 0;
  v_red int := 0;
begin
  for p in
    select sp.id, sp.site_id, sp.name, coalesce(sp.shift_hours, 12) as shift_hours, st.company_id,
           private.shift_rule(st.company_id, 'strict_end') as strict_end
      from public.site_posts sp join public.sites st on st.id = sp.site_id and st.active
     where sp.active
  loop
    for o in select * from private.post_guards(p.id) pg
              where pg.ends_at is not null and pg.ends_at <= now() - interval '10 minutes' loop
      select full_name into v_name from public.profiles where id = o.guard_id;
      v_hm := private.hora(p.company_id, o.ends_at);
      -- El aviso amarillo "No entregó el puesto" sí depende del interruptor de la empresa (strict_end).
      if p.strict_end and not private.shift_double_gap(o.guard_id, p.id, o.ends_at) then
        perform private.alert_open(
          p_kind => 'puesto_no_entregado', p_company_id => p.company_id, p_site_id => p.site_id, p_post_id => p.id,
          p_guard_id => o.guard_id, p_source => 'relief', p_source_id => md5(o.reception_id::text || '|noentrego')::uuid,
          p_severity => 'yellow', p_title => 'No entregó el puesto',
          p_detail => p.name || ': ' || coalesce(v_name, 'El guarda')
                || case when o.scheduled
                     then ' debía terminar a las ' || v_hm
                     else ' recibió el puesto a las ' || private.hora(p.company_id, o.since) || ' y ya pasó las '
                          || p.shift_hours || ' horas del puesto (' || v_hm || ')' end
                || '. Sigue sin entregar el puesto y no llegó el relevo.');
        if found then v_yellow := v_yellow + 1; end if;
      end if;

    end loop;

    -- La roja "Puesto sin guarda" es un hecho del PUESTO: cuándo abrirla o repetirla lo dice su única dueña.
    if private.post_empty_check(p.id) then v_red := v_red + 1; end if;
  end loop;
  return jsonb_build_object('amarillas', v_yellow, 'rojas', v_red);
end $$;

create or replace function private.shift_location_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v record;
  b record;
  v_n int := 0;
  v_at timestamptz;
  v_name text;
  v_sname text;
  v_hm text;
  v_in boolean;
  v_out boolean;
  v_red int;               -- el tiempo rojo de "Guarda sin ubicación" en ese sitio, en segundos
begin
  for v in select * from public.shift_verifications where location_state = 'pending' and created_at > now() - interval '2 days' loop
    v_at := coalesce(v.happened_at, v.created_at);
    select g.full_name, s.name into v_name, v_sname
      from public.profiles g, public.sites s where g.id = v.guard_id and s.id = v.site_id;
    select * into b from public.guard_beats x
     where x.guard_id = v.guard_id and x.site_id = v.site_id and x.happened_at >= v_at and x.inside_site is not null
       and (x.inside_site or not private.site_without_gps(v.site_id) or (select l.enabled from private.presence_rule('outside', v.site_id) l))
     order by x.happened_at limit 1;
    v_in := found and b.inside_site;
    v_out := found and not b.inside_site;
    select l.red_s into v_red from private.presence_rule('gps', v.site_id) l;
    if v_in then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'confirmed', within_perimeter = true where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Confirmado solo: la primera ubicación del guarda (' || v_hm || ') está dentro del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      v_n := v_n + 1;
    elsif v_out then
      v_hm := private.hora(v.company_id, b.happened_at);
      update public.shift_verifications set location_state = 'outside' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: su primera ubicación (' || v_hm || ') está fuera del perímetro.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      perform private.alert_open(
        p_kind => 'inicio_fuera_del_sitio', p_company_id => v.company_id, p_site_id => v.site_id, p_guard_id => v.guard_id,
        p_source => 'verification', p_source_id => md5(v.id::text || '|fuera')::uuid, p_severity => 'red',
        p_title => 'Inicio de turno fuera del perímetro',
        p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS; su primera ubicación (' || v_hm
              || ') quedó a ' || coalesce(round(b.distance_m)::text, '?') || ' m, fuera del perímetro.',
        p_photo_path => v.photo_path);
      v_n := v_n + 1;
    -- El administrador apagó esa alerta en este sitio: que no haya ubicación es lo normal, no una falta.
    elsif now() - v_at >= make_interval(secs => v_red) and not private.site_without_gps(v.site_id) then
      update public.shift_verifications set location_state = 'timeout' where id = v.id;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Pasó a roja: pasaron ' || round(v_red / 60.0) || ' minutos sin ninguna ubicación del guarda.'
       where source = 'verification' and source_id = v.id and reviewed_at is null;
      perform private.alert_open(
        p_kind => 'inicio_sin_ubicacion', p_company_id => v.company_id, p_site_id => v.site_id, p_guard_id => v.guard_id,
        p_source => 'verification', p_source_id => md5(v.id::text || '|sinubicacion')::uuid, p_severity => 'red',
        p_title => 'Inicio de turno sin ubicación (' || round(v_red / 60.0) || ' min)',
        p_detail => coalesce(v_sname, 'Sitio') || ': ' || coalesce(v_name, 'El guarda') || ' inició turno con selfie y sin GPS, y en ' || round(v_red / 60.0) || ' minutos '
              || 'no mandó ninguna ubicación. No se sabe si está en el puesto.',
        p_photo_path => v.photo_path);
      v_n := v_n + 1;
    end if;
  end loop;
  return v_n;
end $$;

create or replace function private.start_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  sh record;
  v_n int;
  v_alerts int := 0;
  v_late int;
  v_try int;
  v_here record;
  v_stay record;
begin
  -- Turno doble: el teléfono avisa al guarda en cuanto empieza el segundo, antes de que venza la tolerancia.
  perform private.push_enqueue(x.guard_id, x.company_id, 'stay_confirm', 'Empezó su siguiente turno',
            'Abra la app y toque "Sigo en el puesto".', 'stay:' || x.id::text, jsonb_build_object('site_id', x.site_id), interval '30 minutes')
     from public.shifts x
    where not x.cancelled and x.starts_at between now() - interval '15 minutes' and now() and x.ends_at > now()
      and exists (select 1 from private.shift_stay(x.id));
  for sh in
    select x.id, x.company_id, x.site_id, x.guard_id, x.starts_at, x.grace_minutes, p.full_name as gname,
           st.name as sname
      from public.shifts x
      join public.sites st on st.id = x.site_id and st.active
      join public.profiles p on p.id = x.guard_id and p.active
     where not x.cancelled
       and x.starts_at + make_interval(mins => x.grace_minutes) <= now()
       and x.ends_at > now()
       and x.starts_at > now() - interval '24 hours'
       and private.shift_state(x.id) ->> 'state' = 'sin_llegada'
     order by x.company_id, x.id
  loop
    -- Cada turno va en su propio bloque: si lo matan por bloqueo se reintenta y no se pierde el aviso ni los demás.
    for v_try in 1..3 loop
      begin
        v_late := floor(extract(epoch from (now() - sh.starts_at)) / 60)::int;
        -- Turno doble: el guarda de este turno ya tiene el puesto desde el turno anterior.
        select s.* into v_stay from private.shift_stay(sh.id) s;
        perform private.alert_open(
          p_kind => 'no_inicio_turno', p_company_id => sh.company_id, p_site_id => sh.site_id,
          p_post_id => coalesce(v_stay.post_id, private.shift_post(sh.id)), p_guard_id => sh.guard_id, p_source => 'late_start',
          p_source_id => md5(sh.id::text || '|late')::uuid, p_severity => 'orange',
          p_title => 'El guarda no ha iniciado su turno',
          p_detail => sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                private.hora(sh.company_id, sh.starts_at) ||
                case when v_stay.post_id is not null
                     then '. Tenía el puesto desde su turno anterior y no ha tocado "Sigo en el puesto".'
                     else ' y no ha iniciado turno.' end);
        get diagnostics v_n = row_count;
        v_alerts := v_alerts + v_n;
        -- Está en su puesto y su teléfono reporta: falta su confirmación (la naranja), no un guarda. Sin roja.
        if v_stay.post_id is not null and (v_stay.gone_since is null or v_stay.gone_since > now() - interval '5 minutes') then exit; end if;
        select p.full_name, g.guard_id, g.since, private.is_relief_for(g.guard_id, private.shift_post(sh.id), sh.starts_at) as relief into v_here
          from private.post_guards(private.shift_post(sh.id)) g join public.profiles p on p.id = g.guard_id
         where g.counts order by 4 desc, g.since desc limit 1;
        if v_late >= 30 and not coalesce(v_here.relief, false) then
          perform private.alert_open(
            p_kind => case when v_here.since is null or v_here.guard_id = sh.guard_id then 'puesto_sigue_sin_guarda' else 'relevo_sigue_sin_llegar' end,
            p_company_id => sh.company_id, p_site_id => sh.site_id,
            p_post_id => coalesce(v_stay.post_id, private.shift_post(sh.id)), p_guard_id => sh.guard_id, p_source => 'late_start',
            p_source_id => md5(sh.id::text || '|30')::uuid, p_severity => 'red',
            p_title => case when v_here.since is null or v_here.guard_id = sh.guard_id then 'El puesto sigue sin guarda (30 min)'
                       else 'El relevo no llegó (30 min): ' || coalesce(v_here.full_name, 'el guarda anterior') || ' sigue en el puesto' end,
            p_detail => sh.sname || ': ' || coalesce(sh.gname, 'El guarda') || ' debía entrar a las ' ||
                  private.hora(sh.company_id, sh.starts_at) ||
                  -- Turno doble sin confirmar y sin señal: no hay otro a quien esperar, hay que saber si él sigue ahí.
                  case when v_stay.post_id is not null
                       then '. Venía de su turno anterior, no ha tocado "Sigo en el puesto" y su teléfono no reporta desde las '
                            || private.hora(sh.company_id, v_stay.gone_since) || '. Llámelo o mande a alguien.'
                       else '. Confirme si viene o mande a alguien.' end);
          get diagnostics v_n = row_count;
          v_alerts := v_alerts + v_n;
        end if;
        exit;
      exception when deadlock_detected or lock_not_available then
        if v_try = 3 then
          raise warning 'start_tick: el turno % no pudo crear su aviso tras 3 intentos', sh.id;
        else
          perform pg_sleep(0.3 * v_try);
        end if;
      end;
    end loop;
  end loop;
  return jsonb_build_object('late_start_alerts', v_alerts);
end $$;

create or replace function private.submit_handover_do(p_post_id uuid, p_kind text, p_items jsonb, p_note text, p_device_id uuid, p_shift_id uuid, p_orders_seen boolean, p_lat double precision, p_lng double precision, p_client_id uuid, p_at timestamp with time zone, p_offline boolean)
returns table (r_id uuid, r_result text, r_severity text, r_detail text)
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_post public.site_posts%rowtype;
  v_site public.sites%rowtype;
  v_prev public.post_handovers%rowtype;
  v_compare uuid;
  v_related uuid;
  v_no_delivery boolean := false;
  v_id uuid;
  v_expected int;
  v_given int;
  rec record;
  v_status text;
  v_counted int;
  v_note text;
  v_exp_status text;
  v_exp_count int;
  v_base int;
  v_worse boolean;
  v_diff boolean;
  v_item_sev text;
  v_sev text;
  v_mismatch boolean := false;
  v_issues boolean := false;
  v_weapon boolean := false;
  v_license boolean;
  v_lines text[] := '{}';
  v_desc text;
  v_title text;
  v_kind text;
  v_result text;
begin
  if p_kind is null or p_kind not in ('delivery', 'reception', 'inventory') then
    raise exception 'tipo de acta inválido' using errcode = '22023';
  end if;
  -- Un acta a la vez por puesto.
  perform private.posts_lock(array[p_post_id]);
  select * into v_post from public.site_posts where id = p_post_id and active;
  if not found then
    raise exception 'puesto no encontrado' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = v_post.site_id;

  if p_kind in ('delivery', 'reception') then
    if v_role is distinct from 'guard' or not v_site.active or not exists (
         select 1 from public.guard_sites gs
         where gs.site_id = v_site.id and gs.guard_id = v_uid and gs.active) then
      raise exception '%', private.site_not_yours(v_uid, v_site.id) using errcode = '42501';
    end if;
  elsif not coalesce(private.is_admin_of(v_site.company_id)
                     or (v_role = 'supervisor' and private.sees_site(v_site.id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = v_site.id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  if p_shift_id is not null and not exists (
       select 1 from public.shifts s where s.id = p_shift_id and s.site_id = v_site.id and s.guard_id = v_uid) then
    raise exception 'turno inválido' using errcode = '22023';
  end if;

  -- Cada implemento activo del puesto debe venir exactamente una vez.
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    raise exception 'lista de implementos inválida' using errcode = '22023';
  end if;
  select count(*) into v_expected from public.site_implements where post_id = p_post_id and active;
  select count(distinct si.id) into v_given
    from jsonb_array_elements(p_items) as x(item)
    join public.site_implements si
      on si.id = private.try_uuid(x.item ->> 'implement_id') and si.post_id = p_post_id and si.active;
  if v_given <> v_expected or jsonb_array_length(p_items) <> v_expected then
    raise exception 'la lista de implementos está incompleta o no corresponde al puesto' using errcode = '22023';
  end if;

  -- ¿Contra qué se compara una recepción?
  if p_kind = 'reception' and v_post.guards_on_duty > 1 then
    -- Cupo mayor a 1: si ya lo tiene, nada; si está lleno, reemplaza al que lleva más tiempo (sin entrega);
    -- si hay lugar libre, se compara con la última entrega del puesto.
    if exists (select 1 from private.post_occupants(p_post_id) oc where oc.guard_id = v_uid) then
      null;
    elsif (select count(*) from private.post_occupants(p_post_id) oc where oc.guard_id <> v_uid)
          >= v_post.guards_on_duty then
      v_no_delivery := true;
      select oc.guard_id into v_related from private.post_occupants(p_post_id) oc
       where oc.guard_id <> v_uid order by oc.since asc limit 1;
    else
      select * into v_prev from public.post_handovers
       where post_id = p_post_id and kind in ('delivery', 'inventory') and created_at > now() - interval '15 days'
       order by created_at desc, id desc limit 1;
      if found then
        v_compare := v_prev.id;
        v_related := v_prev.actor_id;
      end if;
    end if;
  end if;
  select * into v_prev from public.post_handovers
   where post_id = p_post_id order by created_at desc, id desc limit 1;
  if found and p_kind = 'reception' and v_post.guards_on_duty = 1 then
    if v_prev.kind = 'reception' and v_prev.actor_id = v_uid then
      null;                               -- vuelve a recibir el mismo guarda: solo cuenta lo que empeoró
    elsif v_prev.kind = 'reception' then
      v_no_delivery := true;              -- el turno anterior recibió y nunca entregó
      v_related := v_prev.actor_id;
    else
      v_compare := v_prev.id;             -- entrega (o inventario) más reciente
      v_related := v_prev.actor_id;
    end if;
  end if;

  perform set_config('app.in_handover', 'on', true);

  insert into public.post_handovers (company_id, site_id, post_id, kind, actor_id, shift_id, device_id,
                                     compared_to, orders_seen_at, note, lat, lng, created_at,
                                     client_id, happened_at, offline)
  values (v_site.company_id, v_site.id, p_post_id, p_kind, v_uid, p_shift_id, p_device_id, v_compare,
          case when p_orders_seen then coalesce(v_post.orders_updated_at, now()) end,
          left(private.norm_text(p_note), 1000), p_lat, p_lng, clock_timestamp(),
          p_client_id, p_at, p_offline)
  returning id into v_id;

  for rec in
    select si.id, si.status as cur_status, si.quantity, si.last_counted, si.label, si.serial,
           t.name as type_name, t.severity as type_sev, t.tracking, t.needs_weapon_license,
           x.item
    from public.site_implements si
    join public.implement_types t on t.id = si.type_id
    join jsonb_array_elements(p_items) as x(item) on private.try_uuid(x.item ->> 'implement_id') = si.id
    where si.post_id = p_post_id and si.active
    order by t.sort_order, t.name, si.label
  loop
    v_status := rec.item ->> 'status';
    if v_status is null or v_status not in ('ok', 'damaged', 'missing') then
      raise exception 'marca el estado de %', rec.type_name using errcode = '22023';
    end if;
    v_counted := null;
    if rec.tracking = 'count' then
      begin
        v_counted := (rec.item ->> 'counted')::int;
      exception when others then
        v_counted := null;
      end;
      if v_counted is null or v_counted not between 0 and 10000 then
        raise exception 'escribe cuántas unidades de % hay', rec.type_name using errcode = '22023';
      end if;
      if v_counted < rec.quantity then
        v_status := 'missing';          -- faltan unidades
      end if;
    end if;
    v_note := left(private.norm_text(rec.item ->> 'note'), 300);

    v_exp_status := null;
    v_exp_count := null;
    if v_compare is not null then
      select hi.status, hi.counted into v_exp_status, v_exp_count
        from public.post_handover_items hi
       where hi.handover_id = v_compare and hi.implement_id = rec.id;
    end if;

    insert into public.post_handover_items (handover_id, implement_id, status, counted, note,
                                            expected_status, expected_count)
    values (v_id, rec.id, v_status, v_counted, v_note, v_exp_status, v_exp_count);

    -- ¿Empeoró respecto a lo último que se sabía?
    v_base := least(coalesce(rec.last_counted, rec.quantity), rec.quantity);
    v_worse := private.status_rank(v_status) > private.status_rank(rec.cur_status)
               or (rec.tracking = 'count' and v_counted < v_base);
    -- ¿No cuadra con la entrega?
    v_diff := v_exp_status is not null and (
                private.status_rank(v_status) > private.status_rank(v_exp_status)
                or (rec.tracking = 'count' and v_exp_count is not null and v_counted < v_exp_count));

    v_item_sev := null;
    if v_worse then
      v_item_sev := case when v_status = 'missing' then rec.type_sev else private.sev_down(rec.type_sev) end;
    end if;
    if v_diff then
      v_mismatch := true;
      v_item_sev := private.sev_max(v_item_sev, 'orange');
      if v_status = 'missing' then
        v_item_sev := private.sev_max(v_item_sev, rec.type_sev);
      end if;
    end if;
    if v_status <> 'ok' then
      v_issues := true;
    end if;
    -- Recibe arma o munición (aunque sea incompleta).
    if rec.needs_weapon_license and (v_status <> 'missing' or coalesce(v_counted, 0) > 0) then
      v_weapon := true;
    end if;

    if v_item_sev is not null then
      v_sev := private.sev_max(v_sev, v_item_sev);
      v_desc := rec.type_name || coalesce(' ' || rec.label, '') || coalesce(' (serie ' || rec.serial || ')', '');
      v_lines := v_lines || (
        v_desc || ': '
        || case v_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
        || case when rec.tracking = 'count' then ' (' || v_counted || ' de ' || rec.quantity || ')' else '' end
        || case when v_diff then ' · la entrega decía '
                  || case v_exp_status when 'missing' then 'falta' when 'damaged' then 'mal estado' else 'bien' end
                  || case when v_exp_count is not null then ' (' || v_exp_count || ')' else '' end
                else '' end
        || coalesce(' — ' || v_note, ''));
    end if;

    update public.site_implements
       set status = v_status, status_note = v_note, status_at = now(),
           last_counted = coalesce(v_counted, last_counted)
     where id = rec.id
       and (status is distinct from v_status or status_note is distinct from v_note
            or (v_counted is not null and last_counted is distinct from v_counted));
  end loop;

  if v_no_delivery then
    v_sev := private.sev_max(v_sev, 'orange');
    v_lines := array_prepend('El turno anterior no entregó el puesto', v_lines);
  end if;
  if p_kind = 'reception' and v_weapon then
    select exists (
      select 1 from public.documents d
      join public.document_types t on t.id = d.type_id
      where d.profile_id = v_uid and t.key = 'weapon_license' and d.expires_on >= current_date)
    into v_license;
    if not v_license then
      v_sev := 'red';
      v_lines := array_prepend('Recibió un arma sin licencia de portación vigente', v_lines);
    end if;
  end if;

  v_result := case when v_mismatch then 'mismatch' when v_issues then 'issues' else 'ok' end;
  update public.post_handovers set result = v_result, severity = v_sev where id = v_id;

  if v_sev is not null then
    select t.kind, t.title into v_kind, v_title from (values
      (1, v_license is false, 'arma_sin_licencia', 'Arma sin licencia vigente'),
      (2, v_mismatch, 'relevo_no_cuadra', 'El relevo no cuadra'),
      (3, v_no_delivery, 'relevo_sin_entrega', 'Relevo sin entrega'),
      (4, p_kind = 'delivery', 'entrega_con_novedades', 'Entrega con novedades'),
      (5, p_kind = 'inventory', 'inventario_con_novedades', 'Inventario con novedades'),
      (6, true, 'recepcion_con_novedades', 'Recepción con novedades')) t(ord, applies, kind, title) where t.applies order by t.ord limit 1;
    perform private.alert_open(
      p_kind => v_kind, p_company_id => v_site.company_id, p_site_id => v_site.id, p_post_id => p_post_id,
      p_guard_id => case when v_role = 'guard' then v_uid end, p_related_guard_id => v_related, p_source => 'handover',
      p_source_id => v_id, p_severity => v_sev, p_title => v_title || ' · ' || v_post.name,
      p_detail => array_to_string(v_lines, E'\n'), p_repeat_fails => true);
  end if;

  perform set_config('app.in_handover', 'off', true);
  return query select v_id, v_result, v_sev, nullif(array_to_string(v_lines, E'\n'), '');
end $$;

create or replace function private.supervisor_idle_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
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
      v_hm := case when v_last is null then null else private.hora(r.company_id, v_last) end;
      -- El motivo: el aviso más viejo de sus sitios que nadie atendió.
      select a.id, a.case_no, a.title, a.site_id, s.name as site_name into ua
        from public.alerts a
        left join public.sites s on s.id = a.site_id
       where a.company_id = r.company_id and a.case_state in ('open', 'escalated')
         and a.resolved_at is null and a.reviewed_at is null and a.first_response_at is null
         and a.severity in ('red', 'orange') and a.source <> 'panic' and a.site_id is not null
         and a.kind not in ('supervisor_sin_actividad', 'quien_cubria_no_llego')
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
                  ' mientras hay guardas en turno' ||
                  case when v_sites like '%,%' then ' en ' || v_sites else '' end ||
                  '. Límite de la empresa: ' || r.lim || ' min.' ||
                  case when ua.id is not null
                       then ' No atendió la alerta #' || coalesce(ua.case_no::text, '?') || ' ' || ua.title ||
                            case when ua.site_name is not null then ' en ' || ua.site_name else '' end || '.'
                       else '' end;

      select * into v_open from public.alerts a
       where a.company_id = r.company_id and a.source = 'other' and a.related_guard_id = r.id
         and a.kind = 'supervisor_sin_actividad' and a.reviewed_at is null and a.case_state <> 'closed'
       order by a.created_at limit 1;

      if v_open.id is not null then
        -- Mismo hecho: se suma a su línea de tiempo, no se abre otro número.
        -- Solo se escribe si el sitio o el enlace al aviso sin atender cambian de verdad.
        update public.alerts
           set site_id = coalesce(site_id, ua.site_id, v_site),
               related_alert_id = coalesce(related_alert_id, ua.id),
               detail = case when related_alert_id is null and ua.id is not null then v_detail else detail end
         where id = v_open.id
           and ((site_id is null and coalesce(ua.site_id, v_site) is not null)
                or (related_alert_id is null and ua.id is not null));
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
        select x.id into v_id from private.alert_open(
          p_kind => 'supervisor_sin_actividad', p_company_id => r.company_id, p_site_id => coalesce(ua.site_id, v_site),
          p_source => 'other',
          p_source_id => md5('supidle|' || r.id::text || '|' ||
                    coalesce(v_last::text, to_char(now() at time zone private.photo_tz(), 'YYYY-MM-DD')))::uuid,
          p_severity => 'orange', p_title => 'Supervisor sin actividad: ' || coalesce(r.full_name, 'supervisor'),
          p_detail => v_detail, p_related_guard_id => r.id, p_related_alert_id => ua.id) x;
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
         and kind = 'supervisor_sin_actividad' and reviewed_at is null and case_state <> 'closed';
    end if;
  end loop;
  return v_n;
end $$;

create or replace function private.verification_alert()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_radius int;
begin
  if not new.flagged then
    return null;
  end if;
  select s.radius_m into v_radius from public.sites s where s.id = new.site_id;
  perform private.alert_open(
    p_kind => case new.kind when 'shift_start' then 'verificacion_inicio' else 'verificacion_de_nuevo' end,
    p_company_id => new.company_id, p_site_id => new.site_id, p_guard_id => new.guard_id, p_source => 'verification',
    p_source_id => new.id, p_severity => private.verification_severity(new.method, new.flag_reason, new.distance_m, v_radius),
    p_title => case new.kind when 'shift_start' then 'Inicio de turno' else 'Re-verificación' end
            || coalesce(' · ' || left(new.flag_reason, 80), ''),
    p_detail => new.flag_reason, p_created_at => new.created_at, p_reviewed_by => new.reviewed_by,
    p_reviewed_at => new.reviewed_at, p_review_outcome => new.review_outcome, p_repeat_fails => true);
  return null;
end $$;

create or replace function public.add_log_entry(p_id uuid, p_site_id uuid, p_post_id uuid, p_category text, p_body text, p_happened_at timestamp with time zone default NULL::timestamp with time zone, p_device_id uuid default NULL::uuid)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_role public.app_role := private.user_role();
  v_site public.sites%rowtype;
  v_old public.site_log%rowtype;
  v_body text := nullif(btrim(coalesce(p_body, '')), '');
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  select * into v_old from public.site_log where id = p_id;
  if found then
    if v_old.author_id is distinct from v_uid then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  select * into v_site from public.sites where id = p_site_id and active;
  if not found or not coalesce(
       (v_role = 'guard' and exists (select 1 from public.guard_sites gs
                                     where gs.site_id = p_site_id and gs.guard_id = v_uid and gs.active))
       or (v_role = 'supervisor' and private.sees_site(p_site_id)), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_category is null or p_category not in ('sin_novedad', 'novedad', 'incidente', 'mantenimiento', 'visita_supervisor') then
    raise exception 'tipo de novedad inválido' using errcode = '22023';
  end if;
  if p_category in ('novedad', 'incidente', 'mantenimiento') and v_body is null then
    raise exception 'escribe qué pasó' using errcode = '22023';
  end if;
  if p_post_id is not null and not exists (
       select 1 from public.site_posts p where p.id = p_post_id and p.site_id = p_site_id) then
    raise exception 'puesto inválido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = p_site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;

  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline, device_id)
  values (p_id, v_site.company_id, p_site_id, p_post_id, v_uid, p_category, left(v_body, 2000),
          private.device_time(p_happened_at), private.is_offline(p_happened_at), p_device_id);

  if p_category = 'incidente' then
    perform private.alert_open(
      p_kind => 'incidente', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => p_post_id,
      p_guard_id => case when v_role = 'guard' then v_uid end, p_source => 'other', p_source_id => p_id, p_severity => 'orange',
      p_title => 'Incidente reportado', p_detail => left(v_body, 500), p_repeat_fails => true);
  end if;
  return p_id;
end $$;

create or replace function public.close_shift_absence(p_shift uuid, p_outcome text, p_note text)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_gname text;
  v_n int := 0;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or not private.photo_manages_site(v_site.id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_outcome not in ('justified', 'fault') then
    raise exception 'elige el resultado: justificada o falta del guarda' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  -- Si el aviso nunca se creó (turno muy viejo), se crea para que la falta quede en el expediente.
  perform private.alert_open(
    p_kind => 'no_inicio_turno', p_company_id => sh.company_id, p_site_id => sh.site_id, p_post_id => private.shift_post(sh.id),
    p_guard_id => sh.guard_id, p_source => 'late_start', p_source_id => md5(sh.id::text || '|late')::uuid, p_severity => 'orange',
    p_title => 'El guarda no ha iniciado su turno',
    p_detail => v_site.name || ': ' || coalesce(v_gname, 'El guarda') || ' debía entrar a las ' ||
          private.hora(sh.company_id, sh.starts_at) || ' y no inició turno.');
  for r in
    select a.id from public.alerts a
     where a.source = 'late_start' and a.source_id in (md5(sh.id::text || '|late')::uuid, md5(sh.id::text || '|30')::uuid)
       and a.case_state <> 'closed'
  loop
    perform public.case_close(r.id, p_outcome, case when p_outcome = 'fault' then 'late' end, p_note);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function public.guard_phone_claim(p_phone_key uuid, p_fresh boolean default false)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_sid uuid := nullif((select auth.jwt()) ->> 'session_id', '')::uuid;
  d jsonb;
  v_state text;
  v_site uuid;
  v_name text;
  v_sname text;
  v_co uuid;
  rec private.guard_duty_phone%rowtype;
  v_was boolean;
begin
  if v_uid is null or private.user_role() is distinct from 'guard' or p_phone_key is null then
    return jsonb_build_object('state', 'ok');
  end if;
  d := private.guard_duty_now(v_uid);
  if d is null or coalesce((d ->> 'stale')::boolean, false) then
    delete from private.guard_duty_phone where guard_id = v_uid;
    if v_sid is not null then
      delete from auth.sessions where user_id = v_uid and id <> v_sid;  -- borra también sus refresh_tokens (cascada)
    end if;
    return jsonb_build_object('state', 'ok');
  end if;
  -- ¿Este teléfono ya era el del turno? Solo entonces "volver sin datos" es una pérdida posible (no la primera vez).
  v_was := exists (select 1 from private.guard_duty_phone x where x.guard_id = v_uid and x.phone_key = p_phone_key
                                                              and x.duty_since = (d ->> 'since')::timestamptz);
  v_state := private.duty_phone_check(v_uid, p_phone_key, null);
  select * into rec from private.guard_duty_phone where guard_id = v_uid;
  if v_state = 'ok' and v_was and coalesce(p_fresh, false) then
    v_site := (d ->> 'site_id')::uuid;
    select p.full_name, p.company_id into v_name, v_co from public.profiles p where p.id = v_uid;
    select s.name into v_sname from public.sites s where s.id = v_site;
    perform private.alert_open(
      p_kind => 'telefono_se_reinicio', p_company_id => v_co, p_site_id => v_site, p_guard_id => v_uid, p_source => 'other',
      p_source_id => md5('telefono_reinicio|' || v_uid::text || '|' || extract(epoch from rec.duty_since)::bigint::text || '|'
                || to_char(now(), 'YYYYMMDDHH24MI'))::uuid,
      p_severity => 'yellow', p_title => 'Teléfono del guarda se reinició',
      p_detail => coalesce(v_sname, 'Sitio') || ': el teléfono de ' || coalesce(v_name, 'el guarda')
            || ' volvió sin sus datos (borrados o app reinstalada) a las '
            || private.hora(v_co, now())
            || '. El turno sigue desde las ' || private.hora(v_co, rec.duty_since)
            || ', pero pudo perder registros que no se habían enviado. Confirme con el guarda.');
  end if;
  return jsonb_build_object('state', v_state, 'since', rec.duty_since);
end $$;

create or replace function public.novelty_to_incident(p_id uuid, p_note text default NULL::text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v public.site_log%rowtype;
  v_uid uuid := (select auth.uid());
  v_alert uuid;
  v_name text;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 300);
begin
  select * into v from public.site_log where id = p_id and category = 'novedad';
  if not found or not private.novelty_can_see(v.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
  if v_alert is not null then
    return v_alert;  -- ya era incidente: el mismo caso
  end if;
  select p.full_name into v_name from public.profiles p where p.id = v_uid;
  select x.id into v_alert from private.alert_open(
    p_kind => 'novedad_a_incidente', p_company_id => v.company_id, p_site_id => v.site_id, p_post_id => v.post_id,
    p_guard_id => (select p.id from public.profiles p where p.id = v.author_id and p.role = 'guard'), p_source => 'other',
    p_source_id => p_id, p_severity => 'orange', p_title => 'Novedad convertida en incidente',
    p_detail => left(v.body || coalesce(' · Nota: ' || v_note, ''), 500)) x;
  if v_alert is null then
    select a.id into v_alert from public.alerts a where a.source = 'other' and a.source_id = p_id;
    return v_alert;
  end if;
  update public.site_log set converted_at = now(), converted_by = v_uid where id = p_id;
  insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
  values (v.company_id, v_alert, v.site_id, v_uid, v_name, private.alert_actor_role(), 'timeline',
          left('Convertida en incidente por ' || coalesce(v_name, 'el personal') || coalesce(' · ' || v_note, ''), 600));
  insert into public.audit_log (company_id, actor, action, detail)
  values (v.company_id, v_uid, 'novelty_to_incident', p_id::text);
  return v_alert;
end $$;

create or replace function public.photo_cannot_leave(p_task uuid, p_note text default NULL::text, p_happened_at timestamp with time zone default NULL::timestamp with time zone)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_point text;
begin
  perform private.module_require('fotos');
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status in ('cannot_leave', 'done') then
    return jsonb_build_object('status', t.status);
  end if;
  if t.status <> 'pending' then
    raise exception 'este aviso ya se cerró' using errcode = '22023';
  end if;
  update public.photo_tasks
     set status = 'cannot_leave', done_by = v_uid, done_at = private.device_time(p_happened_at),
         response_note = coalesce(left(nullif(btrim(coalesce(p_note, '')), ''), 500), 'No puedo salir ahora (solo en garita)'),
         offline = private.is_offline(p_happened_at), closed_at = now()
   where id = p_task;
  select name into v_point from public.photo_points where id = t.point_id;
  if t.kind = 'scheduled' then
    perform private.alert_open(
      p_kind => 'foto_no_pudo_salir', p_company_id => t.company_id, p_site_id => t.site_id, p_guard_id => v_uid,
      p_source => 'photo', p_source_id => p_task, p_severity => 'yellow', p_title => 'No pudo salir a tomar la foto',
      p_detail => v_point || coalesce(' · ' || nullif(btrim(coalesce(p_note, '')), ''), ''));
  end if;
  return jsonb_build_object('status', 'cannot_leave');
end $$;

create or replace function public.photo_submit(p_task uuid, p_lat double precision default NULL::double precision, p_lng double precision default NULL::double precision, p_issue text default NULL::text, p_happened_at timestamp with time zone default NULL::timestamp with time zone, p_device_id uuid default NULL::uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  t public.photo_tasks%rowtype;
  v_site public.sites%rowtype;
  v_point text;
  v_path text;
  v_at timestamptz := private.device_time(p_happened_at);
  v_issue text := nullif(btrim(coalesce(p_issue, '')), '');
  v_log uuid;
  v_dist real;
  v_far boolean;
begin
  perform private.module_require('fotos');
  select * into t from public.photo_tasks where id = p_task for update;
  if not found or not private.photo_guard_site(t.site_id) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if t.status = 'done' then
    return jsonb_build_object('status', 'done', 'late', t.done_at > t.expires_at);
  end if;
  v_path := t.company_id::text || '/' || t.site_id::text || '/' || t.id::text || '.jpg';
  if not exists (select 1 from storage.objects o where o.bucket_id = 'photo_reports' and o.name = v_path) then
    raise exception 'la foto no se ha subido' using errcode = '22023';
  end if;
  if p_device_id is not null and not exists (
       select 1 from public.devices d where d.id = p_device_id and d.site_id = t.site_id and d.active) then
    raise exception 'teléfono no vinculado a este sitio' using errcode = '42501';
  end if;
  select * into v_site from public.sites where id = t.site_id;
  select name into v_point from public.photo_points where id = t.point_id;

  v_dist := private.photo_distance(v_site.lat, v_site.lng, p_lat, p_lng);
  v_far := v_dist is not null and v_dist > greatest(coalesce(v_site.radius_m, 100) * 2, 300);
  -- Todo reporte queda en la bitácora (reemplaza al grupo de WhatsApp); con novedad, la foto se conserva.
  v_log := gen_random_uuid();
  insert into public.site_log (id, company_id, site_id, author_id, category, body, happened_at, offline, device_id)
  values (v_log, t.company_id, t.site_id, v_uid, case when v_issue is null then 'sin_novedad' else 'novedad' end,
          left('Reporte con foto · ' || v_point ||
               case when t.kind = 'request' then ' (' || coalesce(private.photo_asker(t.id), 'solicitud') || ')' else '' end ||
               case when v_issue is null then ' · sin novedad' else ': ' || v_issue end ||
               case when v_far then ' · tomada a ' || private.photo_dist_text(v_dist) || ' del sitio' else '' end, 2000),
          v_at, private.is_offline(p_happened_at), p_device_id);
  if v_far then
    perform private.alert_open(
      p_kind => 'foto_fuera_del_sitio', p_company_id => t.company_id, p_site_id => t.site_id, p_guard_id => v_uid,
      p_source => 'photo', p_source_id => md5(p_task::text || '|far')::uuid, p_severity => 'orange',
      p_title => 'Foto tomada fuera del sitio',
      p_detail => v_point || ' · a ' || private.photo_dist_text(v_dist) || ' del sitio (perímetro ' || coalesce(v_site.radius_m, 100) || ' m)');
  end if;

  update public.photo_tasks
     set status = 'done', done_at = v_at, done_by = v_uid, photo_path = v_path,
         photo_lat = p_lat, photo_lng = p_lng,
         photo_distance_m = v_dist,
         offline = private.is_offline(p_happened_at), device_id = p_device_id,
         log_id = coalesce(v_log, log_id), keep = keep or v_issue is not null,
         response_note = coalesce(left(v_issue, 500), response_note),
         closed_at = now()
   where id = p_task;

  -- Se tomó a tiempo pero llegó tarde por falta de señal: la alerta queda resuelta sola.
  if t.status = 'expired' and v_at <= t.expires_at then
    update public.alerts
       set reviewed_at = now(), review_outcome = 'justified',
           review_note = 'La foto se tomó a tiempo y llegó tarde (sin señal).'
     where source = 'photo' and source_id = p_task and reviewed_at is null;
  end if;
  return jsonb_build_object('status', 'done', 'late', v_at > t.expires_at);
end $$;

create or replace function public.report_phone_setup(p_dnd boolean)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.profiles%rowtype;
  v_title constant text := 'Teléfono sin permiso «No molestar»';
begin
  if p_dnd is null then
    raise exception 'dato inválido' using errcode = '22023';
  end if;
  select * into p from public.profiles where id = v_uid and active;
  if not found or p.company_id is null or p.role::text not in ('guard', 'supervisor', 'company_admin', 'monitoreo') then
    return;
  end if;
  if p_dnd then
    update public.alerts set resolved_at = now(), resolved_note = 'El teléfono ya tiene el permiso.', resolved_name = 'Sistema'
     where company_id = p.company_id and source = 'other' and guard_id = v_uid and kind = 'telefono_no_molestar'
       and resolved_at is null and reviewed_at is null and case_state <> 'closed';
    return;
  end if;
  perform pg_advisory_xact_lock(hashtext('dnd:' || v_uid::text));
  if exists (select 1 from public.alerts
              where company_id = p.company_id and source = 'other' and guard_id = v_uid and kind = 'telefono_no_molestar'
                and (case_state <> 'closed' or created_at > now() - interval '24 hours')) then
    return;
  end if;
  perform private.alert_open(
    p_kind => 'telefono_no_molestar', p_company_id => p.company_id, p_guard_id => v_uid, p_source => 'other',
    p_source_id => gen_random_uuid(), p_severity => 'yellow', p_title => v_title,
    p_detail => left(p.full_name || ' entró sin ese permiso: con el teléfono en «No molestar» la alarma de pánico podría no sonar.', 500),
    p_repeat_fails => true);
end $$;

create or replace function public.report_rejected_op(p_id uuid, p_site_id uuid, p_kind text, p_label text, p_error text, p_happened_at timestamp with time zone default NULL::timestamp with time zone, p_retrying boolean default false)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_retry boolean := coalesce(p_retrying, false);
  v_site public.sites%rowtype;
  v_alert uuid;
  v_title text;
  v_kind text;
  v_detail text;
begin
  if p_id is null then
    raise exception 'falta el identificador' using errcode = '22023';
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select a.id into v_alert from public.alerts a
   where a.source = 'other' and (a.source_id = p_id or v_retry and a.source_id = private.op_retry_key(p_id));
  if v_alert is not null then
    return v_alert;
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.active and gs.guard_id = v_uid and gs.active and (p_site_id is null or s.id = p_site_id)
   order by (s.id = p_site_id) desc nulls last
   limit 1;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  v_kind := case when v_retry then 'registro_reintentando' when coalesce(p_error, '') like '%teléfono no registrado%' then 'telefono_no_registrado'
                 else 'registro_no_guardado' end;
  v_title := left(case v_kind when 'registro_reintentando' then 'Todavía no se guarda: ' when 'telefono_no_registrado' then 'Teléfono no registrado: '
                       else 'No se guardó: ' end
                  || coalesce(nullif(btrim(p_label), ''), coalesce(p_kind, 'registro'))
                  || ' de ' || coalesce((select p.full_name from public.profiles p where p.id = v_uid), 'un guarda'), 120);
  v_detail := left(case when v_retry then 'El sistema falla al guardarlo desde hace más de 10 minutos. El teléfono lo sigue intentando; si entra, este aviso se cierra solo'
                        else 'El teléfono del guarda lo envió pero no quedó guardado. Motivo: ' || coalesce(nullif(btrim(p_error), ''), 'sin motivo') end
                   || coalesce('. Hora del teléfono: ' || private.hora(v_site.company_id, p_happened_at), '')
                   || '. Llame al guarda para confirmar qué pasó.', 500);
  if not v_retry then
    -- Se había avisado que se seguía intentando y nadie lo ha cerrado: el mismo aviso pasa a ser el rechazo.
    update public.alerts a set source_id = p_id
     where a.source = 'other' and a.source_id = private.op_retry_key(p_id) and a.guard_id = v_uid and private.relief_case_open(a)
    returning a.id into v_alert;
    if v_alert is not null then
      perform private.alert_fact(v_alert, v_kind, v_title, v_detail);
      return v_alert;
    end if;
  end if;
  select x.id into v_alert from private.alert_open(
    p_kind => v_kind, p_company_id => v_site.company_id, p_site_id => v_site.id, p_guard_id => v_uid, p_source => 'other',
    p_source_id => case when v_retry then private.op_retry_key(p_id) else p_id end, p_severity => 'orange', p_title => v_title,
    p_detail => v_detail) x;
  return v_alert;
end $$;

create or replace function public.request_works_permit(p_unit uuid, p_data jsonb)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  u public.site_units%rowtype;
  v_id uuid;
  v_desc text := left(private.norm_text(p_data ->> 'description'), 300);
  v_s date;
  v_e date;
  v_tf time;
  v_tt time;
  v_days smallint[];
  w jsonb;
  v_n int := 0;
  v_mgr boolean;
begin
  perform private.module_require('condominos');
  select * into u from public.site_units where id = p_unit and active;
  if not found then raise exception 'no autorizado' using errcode = '42501'; end if;
  v_mgr := private.manages_residents(u.site_id);
  if not (private.is_unit_holder(p_unit) or v_mgr) then
    raise exception 'El permiso de obra lo pide el titular de la casa.' using errcode = '42501';
  end if;
  if v_desc is null then raise exception 'Describa el trabajo (por ejemplo: remodelación de cocina).' using errcode = '22023'; end if;
  begin
    v_s := (p_data ->> 'starts_on')::date;
    v_e := coalesce(nullif(p_data ->> 'ends_on', '')::date, v_s);
    v_tf := coalesce(nullif(p_data ->> 'time_from', '')::time, '07:00');
    v_tt := coalesce(nullif(p_data ->> 'time_to', '')::time, '17:00');
    v_days := case when jsonb_typeof(p_data -> 'days') = 'array'
                   then array(select (d)::smallint from jsonb_array_elements_text(p_data -> 'days') e(d))
                   else '{1,2,3,4,5,6}' end;
  exception when others then
    raise exception 'Revise las fechas y horas.' using errcode = '22023';
  end;
  if v_s is null or v_s < private.gt_today() then raise exception 'La fecha de inicio no puede ser pasada.' using errcode = '22023'; end if;
  if v_e < v_s or v_e > v_s + 180 then raise exception 'La obra puede durar hasta 180 días por permiso.' using errcode = '22023'; end if;
  if v_tt <= v_tf then raise exception 'La hora de salida debe ser después de la de entrada.' using errcode = '22023'; end if;
  if jsonb_typeof(p_data -> 'workers') <> 'array' or jsonb_array_length(p_data -> 'workers') = 0 then
    raise exception 'Agregue al menos un trabajador.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_data -> 'workers') > 40 then
    raise exception 'Máximo 40 trabajadores por permiso.' using errcode = '22023';
  end if;
  insert into public.works_permits (company_id, site_id, unit_id, requested_by, description, starts_on, ends_on,
                                    time_from, time_to, days, status, reviewed_by, reviewed_at)
  values (u.company_id, u.site_id, p_unit, (select auth.uid()), v_desc, v_s, v_e, v_tf, v_tt, v_days,
          case when v_mgr then 'approved' else 'pending' end,
          case when v_mgr then (select auth.uid()) end, case when v_mgr then now() end)
  returning id into v_id;
  for w in select x from jsonb_array_elements(p_data -> 'workers') t(x) loop
    if private.norm_text(w ->> 'person_name') is null then
      raise exception 'Cada trabajador necesita su nombre.' using errcode = '22023';
    end if;
    insert into public.visit_passes (company_id, site_id, unit_id, created_by, kind, person_name, doc_last4,
                                     valid_from, valid_to, days, time_from, time_to, exit_by, permit_id, active)
    values (u.company_id, u.site_id, p_unit, (select auth.uid()), 'works', left(private.norm_text(w ->> 'person_name'), 120),
            nullif(right(regexp_replace(coalesce(w ->> 'doc_last4', ''), '[^0-9A-Za-z]', '', 'g'), 4), ''),
            v_s, v_e, v_days, v_tf, v_tt, v_tt, v_id, true);
    v_n := v_n + 1;
  end loop;
  if not v_mgr then
    -- Queda en la bandeja de la administración (alerta amarilla "por revisar").
    perform private.alert_open(
      p_kind => 'permiso_obra', p_company_id => u.company_id, p_site_id => u.site_id, p_source => 'works', p_source_id => v_id,
      p_severity => 'yellow', p_title => 'Permiso de obra por aprobar',
      p_detail => u.label || ': ' || v_desc || ' · ' || v_n || ' trabajadores · ' || to_char(v_s, 'DD/MM') || ' al ' || to_char(v_e, 'DD/MM'),
      p_repeat_fails => true);
  end if;
  insert into public.audit_log (company_id, actor, action, detail)
  values (u.company_id, (select auth.uid()), 'works_permit_requested', u.label || ': ' || v_n || ' trabajadores');
  return v_id;
end $$;

create or replace function public.submit_incident_report(p_id uuid, p_site_id uuid, p_panic_id uuid, p_data jsonb, p_happened_at timestamp with time zone default NULL::timestamp with time zone)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_site public.sites%rowtype;
  v_post uuid;
  v_what text := left(private.norm_text(p_data ->> 'what'), 2000);
  v_who text := left(private.norm_text(p_data ->> 'who'), 300);
  v_case text := left(private.norm_text(p_data ->> 'case_number'), 60);
  v_inj boolean := (p_data ->> 'injured')::boolean;
  v_shots boolean := (p_data ->> 'shots')::boolean;
  v_pol boolean := (p_data ->> 'police_came')::boolean;
  v_panic uuid := p_panic_id;
  v_body text;
  v_red boolean;
  v_case_row public.alerts%rowtype;  -- el caso al que pertenece este informe
  u uuid;
begin
  if p_id is null or jsonb_typeof(coalesce(p_data, 'null'::jsonb)) <> 'object' then
    raise exception 'datos inválidos' using errcode = '22023';
  end if;
  if exists (select 1 from public.incident_reports where id = p_id) then
    if not exists (select 1 from public.incident_reports where id = p_id and guard_id = v_uid) then
      raise exception 'no autorizado' using errcode = '42501';
    end if;
    return p_id;
  end if;
  if private.user_role() is distinct from 'guard' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select s.* into v_site from public.sites s
    join public.guard_sites gs on gs.site_id = s.id
   where s.id = p_site_id and s.active and gs.guard_id = v_uid and gs.active;
  if not found then
    raise exception 'guarda no asignado a este sitio' using errcode = '42501';
  end if;
  if v_what is null or length(v_what) < 3 then
    raise exception 'cuente qué pasó' using errcode = '22023';
  end if;
  if v_panic is not null and not exists (
       select 1 from public.panic_events pe where pe.id = v_panic and pe.sender_id = v_uid and pe.site_id = p_site_id) then
    v_panic := null;
  end if;
  if v_panic is not null then
    select * into v_case_row from public.alerts where source = 'panic' and source_id = v_panic;
  end if;
  -- Un solo número por incidente: sin pánico indicado, el informe va al pánico ABIERTO de este sitio
  -- (el del propio guarda primero), no a una tarjeta nueva.
  if v_case_row.id is null then
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.case_state <> 'closed'
       and a.resolved_at is null and a.reviewed_at is null
       and a.created_at > now() - interval '24 hours'
     order by (a.guard_id = v_uid) desc nulls last, a.created_at desc
     limit 1;
    if v_case_row.id is not null and v_panic is null and exists (
         select 1 from public.panic_events pe
          where pe.id = v_case_row.source_id and pe.sender_id = v_uid
            and not exists (select 1 from public.incident_reports ir where ir.panic_event_id = pe.id)) then
      v_panic := v_case_row.source_id;  -- era su propio pánico sin informe: se le quita lo pendiente
    end if;
  end if;
  if v_case_row.id is null then
    -- Sin caso abierto: el pánico propio más reciente (12 h), aunque ya esté cerrado. Mismo número, sin reabrir.
    select a.* into v_case_row from public.alerts a
     where a.site_id = p_site_id and a.source = 'panic' and a.guard_id = v_uid
       and a.created_at > now() - interval '12 hours'
     order by a.created_at desc limit 1;
  end if;
  if v_panic is not null and exists (select 1 from public.incident_reports where panic_event_id = v_panic) then
    v_panic := null;  -- ya tenía informe: este queda como otro informe del mismo caso
  end if;
  select pe.post_id into v_post from public.panic_events pe where pe.id = v_panic;

  insert into public.incident_reports (id, company_id, site_id, post_id, guard_id, panic_event_id, what, injured, shots,
                                       who, police_came, case_number, happened_at, offline)
  values (p_id, v_site.company_id, p_site_id, v_post, v_uid, v_panic, v_what, v_inj, v_shots, v_who, v_pol, v_case,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_body := left('Informe del guarda' || case when v_case_row.id is not null then ' (caso #' || coalesce(v_case_row.case_no::text, '?') || ')' else '' end
    || ': ' || v_what
    || case when v_inj then ' · HAY HERIDOS' when v_inj is false then ' · sin heridos' else '' end
    || case when v_shots then ' · hubo disparos o armas' else '' end
    || coalesce(' · Quién: ' || v_who, '')
    || case when v_pol then ' · llegó la PNC' when v_pol is false then ' · no llegó la PNC' else '' end
    || coalesce(' · Denuncia/caso: ' || v_case, ''), 2000);
  insert into public.site_log (id, company_id, site_id, post_id, author_id, category, body, happened_at, offline)
  values (gen_random_uuid(), v_site.company_id, p_site_id, v_post, v_uid, 'incidente', v_body,
          private.device_time(p_happened_at), private.is_offline(p_happened_at));

  v_red := coalesce(v_inj, false) or coalesce(v_shots, false);
  if v_case_row.id is not null then
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (v_case_row.company_id, v_case_row.id, p_site_id, v_uid,
            (select full_name from public.profiles where id = v_uid), 'guard', 'timeline', left(v_body, 600));
    if v_case_row.case_state <> 'closed' and v_case_row.resolved_at is null and v_case_row.reviewed_at is null then
      -- Caso abierto: el informe se adjunta aquí. Si trae heridos o armas, el MISMO caso sube a rojo.
      if v_red and v_case_row.severity <> 'red' then
        update public.alerts set severity = 'red' where id = v_case_row.id;
      end if;
    elsif v_red then
      -- Caso ya cerrado: NO se reabre ni nace otro número (el historial es uno solo). Pero heridos o armas son
      -- información nueva y grave: se avisa de inmediato a quien atiende las alertas del sitio.
      begin
        for u in select * from private.alert_recipients(v_site.company_id, p_site_id) loop
          if u is distinct from v_uid then
            perform private.push_enqueue(
              u, v_site.company_id, 'alert',
              '🔴 Informe del guarda con heridos o armas',
              v_site.name || ' · caso #' || coalesce(v_case_row.case_no::text, '?') || ' (cerrado): ' || left(v_what, 200),
              'report:' || p_id::text || ':' || u::text,
              jsonb_build_object('site_id', p_site_id, 'alert_id', v_case_row.id),
              interval '6 hours');
          end if;
        end loop;
      exception when others then
        raise warning 'informe del guarda: %', sqlerrm;
      end;
    end if;
    return p_id;
  end if;
  perform private.alert_open(
    p_kind => 'informe_del_guarda', p_company_id => v_site.company_id, p_site_id => p_site_id, p_post_id => v_post,
    p_guard_id => v_uid, p_source => 'other', p_source_id => p_id, p_severity => case when v_red then 'red' else 'orange' end,
    p_title => case when v_red then 'Informe del guarda: heridos o armas' else 'Informe del guarda' end,
    p_detail => left(v_body, 500));
  return p_id;
end $$;

-- ───────────────────────── 5. Las que solo cambian el hecho o lo miran ─────────────────────────

create or replace function private.alert_case_sync()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_close boolean := false;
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
  else
    if new.case_state <> 'closed' then
      -- Cierre por otro camino (la condición se corrigió, el relevo se decidió, etc.).
      if new.reviewed_at is not null and old.reviewed_at is null then
        v_close := true;
      elsif new.resolved_at is not null and old.resolved_at is null and new.resolved_by is null then
        -- "No ha iniciado su turno": el guarda llegó. La alerta ya no está activa, pero la llegada tarde
        -- queda "por revisar" hasta que el supervisor la confirme o la justifique.
        -- Igual la de quien se fue sin entregar y el administrador le cerró el turno: la decide una persona.
        v_close := not (new.source in ('late_start', 'relief') and new.review_pending);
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
    new.resolved_at := coalesce(new.resolved_at, new.closed_at);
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
end $$;

create or replace function private.alert_escalate_unreachable(p_alert uuid)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_has_sup boolean;
begin
  select * into a from public.alerts where id = p_alert;
  if a.id is null or a.case_state <> 'open' or a.resolved_at is not null or a.reviewed_at is not null
     or a.first_response_at is not null or a.severity not in ('red', 'orange') or a.source = 'panic'
     or a.kind = 'supervisor_sin_actividad' or private.alert_cause_over(a) or private.alert_once(a) then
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

create or replace function private.alert_notify()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_site text;
  u uuid;
begin
  if new.severity not in ('red', 'orange') or new.source = 'panic'
     or (new.source = 'relief' and new.kind not in ('puesto_sin_guarda', 'puesto_incompleto'))
     -- Nace con la causa ya terminada (private.hand_cut_after_close): no está pasando nada en el sitio. Avisa quien la sube.
     or private.alert_cause_over(new) then
    return new;
  end if;
  begin
    select s.name into v_site from public.sites s where s.id = new.site_id;
    for u in select * from private.alert_recipients(new.company_id, case when not private.alert_once(new) then new.site_id end) loop
      if u is distinct from new.guard_id then
        perform private.push_enqueue(
          u, new.company_id, 'alert',
          case new.severity when 'red' then '🔴 ' else '🟠 ' end || new.title,
          coalesce(v_site || ' · ', '') || coalesce(left(case when v_site is not null and new.detail like v_site || ': %'
                                                       then substr(new.detail, length(v_site) + 3) else new.detail end, 300), ''),
          'alert:' || new.id::text || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', new.id, 'ring', 0, 'sev', new.severity,
                             'notice_key', 'alert:' || new.id::text),
          interval '6 hours');
      end if;
    end loop;
    perform private.ring_mark(new.id);
    if not private.alert_once(new) then perform private.alert_escalate_unreachable(new.id); end if;
  exception when others then
    perform private.server_error('alert_notify', sqlerrm);
  end;
  return new;
end $$;

create or replace function private.alert_one_case()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  m public.alerts%rowtype;
  v_takes boolean;
begin
  if new.site_id is null or new.source not in ('late_start', 'relief')
     or new.kind = 'puesto_incompleto' then
    return new;
  end if;
  if exists (select 1 from public.alert_merged x where x.source = new.source and x.source_id = new.source_id) then
    return null;                       -- ya agregada a su caso en una vuelta anterior
  end if;
  if exists (select 1 from public.alerts x where x.source = new.source and x.source_id = new.source_id) then
    return new;                        -- la misma alerta de siempre (el insert la ignora)
  end if;
  select * into m from public.alerts a
   where a.site_id = new.site_id and a.source in ('late_start', 'relief')
     and a.resolved_at is null and a.reviewed_at is null and a.case_state <> 'closed'
     and a.created_at > now() - interval '12 hours'
     and (a.post_id = new.post_id
          or ((a.post_id is null or new.post_id is null) and a.source = new.source and a.guard_id = new.guard_id))
     and a.cover_state is distinct from 'cubierto'
     and a.kind <> 'puesto_incompleto'
     and ((new.kind <> 'puesto_no_entregado' and a.kind <> 'puesto_no_entregado')
          or a.guard_id is not distinct from new.guard_id)
   -- Lo que dice que el puesto está solo va al caso que ya lo dice: una sola roja por puesto. Lo demás, al caso de ese guarda.
   order by (private.case_post_empty(new) and private.case_post_empty(a)) desc, (a.guard_id is not distinct from new.guard_id) desc, a.created_at limit 1;
  if not found then
    return new;
  end if;
  -- "Puesto sin guarda" manda sobre cualquier otra cosa que diga el caso: el título siempre dice lo que pasa ahora.
  v_takes := new.severity = 'red' and (m.severity <> 'red' or new.kind = 'puesto_sin_guarda' and not private.case_post_empty(m));
  begin
    insert into public.alert_merged (source, source_id, case_alert, title) values (new.source, new.source_id, m.id, new.title);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (m.company_id, m.id, m.site_id, 'Sistema', 'system', 'timeline',
            -- Si el caso toma el aviso nuevo, en su historial queda lo que decía antes; si no, queda el aviso nuevo.
            left(case when v_takes then 'Antes decía: ' || m.title || coalesce(' · ' || m.detail, '')
                      else new.title || coalesce(' · ' || new.detail, '') end, 600));
    if v_takes then
      perform private.alert_fact(m.id, new.kind, new.title, new.detail, 'red');
      perform private.alert_ring(m.id, left('🔴 ' || new.title, 120), coalesce(new.detail, ''));
      perform private.alert_escalate_unreachable(m.id);
    end if;
  exception when others then
    perform private.server_error('alert_one_case', sqlerrm);
    return new;
  end;
  return null;
end $$;

create or replace function private.case_escalate_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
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
       and a.kind <> 'supervisor_sin_actividad' and not private.alert_once(a)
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

create or replace function private.cover_arrive_do(p_user uuid, p_shift uuid, p_event uuid, p_dist real, p_auto boolean, p_by_phone boolean, p_at timestamp with time zone default now(), p_entry text default NULL::text, p_holds_post boolean default false)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_name text;
  v_role text;
  v_id uuid;
  v_hm text;
  u uuid;
  -- Cómo se marcó, cuando no hay una ubicación que lo pruebe.
  v_how text := case p_entry when 'qr' then 'con el QR de la entrada' when 'no_qr' then 'sin leer el QR de la entrada' when 'post' then 'al recibir el puesto' else 'con el botón, sin GPS' end;
  r record;
begin
  -- (PR 213) El candado del sitio, antes que nada, y ya con él volver a mirar que esa cobertura siga en pie: mientras
  -- esperaba, a esta persona la pudieron cambiar por otra o pudo avisar "No puedo llegar". Sin esto quedaba contada en
  -- el puesto junto a la nueva en camino, y el caso se cerraba solo.
  -- (PR 221) Quien recibe el puesto ya tiene tomada la fila de ese puesto: ese es su lugar en el mismo orden (todo el que
  -- toma el candado del sitio pide después esa fila), así que no vuelve a pedir el candado; pedirlo ahí se interbloquea.
  if not p_holds_post then perform private.cover_arrive_lock(p_user, p_shift); end if;
  if not private.cover_open(p_event) then
    return false;
  end if;
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  -- El teléfono reporta sin sesión: el rol sale de la persona (las mismas palabras de private.alert_actor_role).
  select x.full_name, case x.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end
    into v_name, v_role from public.profiles x where x.id = p_user;
  if v_role <> 'guard' then
    -- Una persona, un puesto: si seguía cubriendo otro, ese queda sin ella desde ahora.
    perform private.cover_leave(p_user, c.post_id, 'Pasó a cubrir otro puesto.')
      from (select distinct k.post_id from private.my_covers(p_user) k where k.post_id is distinct from private.shift_post(p_shift)) c;
    -- Empieza otra cobertura: lo que se sabía de la anterior (y si la reportaba el teléfono) ya no vale.
    delete from private.cover_presence where user_id = p_user;
    perform private.cover_presence_set(p_user, sh.site_id, now(), true, p_dist, p_by_phone);
  end if;

  v_id := private.shift_apply(p_shift, 'cover_arrived', case when p_dist is not null then 'app' when p_entry = 'qr' then 'qr' else 'manual' end, p_at, p_user,
    case when p_dist is null then 'Llegó al sitio (' || v_how || ').' else 'Llegó al sitio, a ' || round(p_dist) || ' m del punto' || case when p_auto then ' (lo marcó su teléfono al entrar)' else '' end || '.' end, null, p_event, null, null, v_name, v_role, null, p_event);
  if v_id is null then
    return false;
  end if;
  v_hm := private.hora(v_site.company_id, p_at);

  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm
     where a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · ' || coalesce(v_name, 'Quien cubría') || ' llegó al sitio a las ' || v_hm);
  end loop;

  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, p_user, 'shift_cover_arrived', p_user,
          v_site.name || ' · llegó a cubrir a las ' || v_hm || coalesce(' a ' || round(p_dist) || ' m', ' (' || v_how || ')'));
  -- "Ya está en…" le llega a monitoreo y a quien lo mandó, que son quienes esperan la noticia. A la administración ya no
  -- (Isaac, 24 dic 2026: "de tantos avisos terminará silenciando el teléfono"); lo ve en su panel y en el caso.
  for u in
    select p.id from public.profiles p
     where p.company_id = v_site.company_id and p.active and p.id is distinct from p_user
       and (p.role::text = 'monitoreo' or p.id = (select e.actor_id from public.shift_events e where e.id = p_event))
  loop
    perform private.push_enqueue(u, v_site.company_id, 'alert',
      left('✅ ' || coalesce(v_name, 'Quien cubría') || ' ya está en ' || v_site.name, 120),
      'Llegó al sitio a las ' || v_hm || coalesce(' (a ' || round(p_dist) || ' m del punto)', ' (' || v_how || ')') || '. El puesto está cubierto.',
      'cover_arrive:' || v_id::text || ':' || u::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours');
  end loop;
  return true;
end $$;

create or replace function private.cover_end_without_site(p_site uuid, p_user uuid, p_why text, p_site_off boolean)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_actor text;
  v_role text;
  v_site text;
  v_company uuid;
  x record;
  l record;
  v_text text;
  v_place text;
  v_left timestamptz;
  v_n int := 0;
begin
  select name, company_id into v_site, v_company from public.sites where id = p_site;
  select full_name into v_actor from public.profiles where id = v_uid;
  v_actor := coalesce(v_actor, 'Sistema');
  v_role := case when v_uid is null then 'system' else private.alert_actor_role() end;
  for x in
    select e.id as event_id, e.shift_id, e.covered_by as user_id,
           coalesce(e.covered_by_name, pr.full_name, 'Quien iba') as name,
           case pr.role::text when 'supervisor' then 'supervisor' when 'guard' then 'guard' else 'admin' end as role,
           (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) as arrived_at,
           private.shift_post(sh.id) as post_id, sh.ends_at, sh.cancelled
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      left join public.profiles pr on pr.id = e.covered_by
     where e.event = 'covered' and e.site_id = p_site and (p_user is null or e.covered_by = p_user)
       and private.cover_open(e.id)
     order by e.happened_at, e.id
  loop
    v_place := coalesce((select sp.name from public.site_posts sp where sp.id = x.post_id), v_site);
    if x.arrived_at is null then
      continue when x.cancelled or x.ends_at <= now();  -- ya no iba a ningún lado
      v_text := x.name || ' ya no va a cubrir ' || v_place || ': ' || p_why || ' antes de que llegara. Se le avisó que ya no vaya y queda libre.';
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', clock_timestamp(), v_uid, v_actor, v_role, 'sin_sitio');
    else
      -- Solo la cobertura que todavía podía contar en el puesto (quien después recibió el puesto ya lo tuvo por su acta).
      select c.left_at into v_left from private.post_cover(x.post_id) c where c.event_id = x.event_id;
      continue when not found;
      v_left := greatest(coalesce(v_left, clock_timestamp()), x.arrived_at);
      v_text := x.name || ' dejó de cubrir ' || v_place || ' a las ' || private.hora(v_company, v_left) || ' sin haber recibido el puesto, y '
                || p_why || ': su cobertura terminó. Se le avisó que queda libre.';
      -- Quien dejó de cubrir es la persona, a la hora en que salió; quién le quitó el sitio queda aparte, en el registro.
      continue when not private.cover_stand_down(x.event_id, v_text, 'manual', v_left, x.user_id, x.name, x.role, 'sin_sitio');
      insert into public.audit_log (company_id, actor, action, target_user, detail)
      values (v_company, v_uid, 'shift_cover_ended_without_site', x.user_id, v_site || ' · ' || v_text);
    end if;
    v_n := v_n + 1;
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
      from public.alerts a where a.cover_event = x.event_id;
    -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema', resolved_note = left(v_text, 300)
       where a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved', left('Caso resuelto · ' || v_text, 600));
    end loop;
    continue when x.ends_at <= now();  -- el turno que cubría ya terminó: no hay a quién avisar ni puesto que pida guarda por esto
    perform private.push_enqueue(x.user_id, v_company, 'alert',
      case when x.arrived_at is null then '✋ Ya no vaya a ' || v_site else '✋ Usted ya no cubre ' || v_site end,
      -- Por qué no va y qué hace ahora (Isaac, 24 dic: "mensaje claro a Beto para que sepa por qué no va y que llame a su
      -- supervisor").
      case when p_site_off then 'El sitio ' || v_site || ' fue desactivado.' else upper(left(p_why, 1)) || substr(p_why, 2) || '.' end
        || ' Usted ya no ' || case when x.arrived_at is null then 'va a cubrir' else 'cubre' end || ' ' || v_place || '. Llame a '
        || case when x.role = 'guard' then 'su supervisor' else 'la administración' end || ' para recibir nuevas instrucciones.',
      'cover_off:' || x.event_id::text, jsonb_build_object('site_id', p_site, 'shift_id', x.shift_id), interval '12 hours');
    -- El puesto vuelve a pedir guarda (si el sitio sigue encendido). No se decide aquí: lo hace la dueña de cada caso.
    -- A QUIÉN LE SUENA no se decide aquí: es la misma llamada de "No puedo llegar" (private.cover_alert_sync con nota),
    -- que hoy suena de una vez a supervisores, monitoreo y administración. Isaac ya cambió esa regla (24 dic: primero
    -- supervisores y monitoreo; al administrador solo si no lo resuelven en 10 minutos, o a la segunda vez en la misma
    -- alerta) y su dueña llega con el PR 226 (private.alert_hold_failed). PUNTO PARA EL PR 226: al cambiar "No puedo
    -- llegar", esta llamada cambia con ella; no se le pone aquí una regla propia.
    if not p_site_off and x.arrived_at is null then
      perform private.cover_alert_sync(p_site, x.post_id, left(v_text, 300), null, v_uid, v_actor, v_role);
    elsif not p_site_off then
      perform private.post_empty_check(x.post_id);
    end if;
  end loop;
  return v_n;
end $$;

create or replace function private.cover_release(p_guard uuid, p_site uuid, p_ref uuid)
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  l record;
  x record;
  v_site_name text;
  v_post_name text;
  v_gname text;
  -- La hora que se dice es la del hecho (la del toque), no la de cuando entró el aviso: una recepción sin señal entra tarde.
  v_at timestamptz := coalesce((select coalesce(h.happened_at, h.created_at) from public.post_handovers h where h.id = p_ref),
                               (select coalesce(v.happened_at, v.created_at) from public.shift_verifications v where v.id = p_ref),
                               now());
  v_hm text := private.hora((select s.company_id from public.sites s where s.id = p_site), v_at);
  v_n int := 0;
  v_absent uuid;
  v_aname text;
  v_text text;
  v_ev uuid;
  u uuid;
  -- El puesto que tiene: el que acaba de recibir (p_ref es la recepción) o el que ya tenía (p_ref es el inicio de turno).
  v_post uuid := coalesce((select h.post_id from public.post_handovers h where h.id = p_ref),
                          (select sp.id from public.site_posts sp cross join lateral private.post_guards(sp.id) g
                            where sp.site_id = p_site and sp.active and g.guard_id = p_guard and g.counts limit 1));
  v_inside boolean := exists (select 1 from public.shift_verifications v where v.id = p_ref and v.within_perimeter);
  v_did text := coalesce(' recibió ' || (select sp.name from public.site_posts sp where sp.id = v_post), ' inició turno') || ' a las ';
begin
  select full_name into v_gname from public.profiles where id = p_guard and role::text = 'guard';
  if v_gname is null then return 0; end if;
  -- Sin puestos no hay qué recibir: lo único que prueba que llegó es iniciar turno dentro del sitio. Con puesto, el hecho es que lo
  -- tiene; que falte la ubicación tiene su propio aviso y no deja de contar a nadie.
  if v_post is null and (not v_inside or exists (select 1 from public.site_posts sp where sp.site_id = p_site and sp.active)) then return 0; end if;
  for r in
    select e.id as ev, e.company_id, e.shift_id, e.covered_by, e.covered_by_name, e.cover_from, e.cover_kind,
           e.needs_arrival, sh.guard_id as shift_guard, sh.notes, st.name as site_name,
           ar.happened_at as arrived_at
      from public.shift_events e
      join public.shifts sh on sh.id = e.shift_id and sh.ends_at > now() - interval '12 hours'
      join public.sites st on st.id = e.site_id
      left join lateral (select a.happened_at from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id limit 1) ar on true
     where e.event = 'covered' and e.site_id = p_site and e.cover_kind in ('supervisor', 'admin')
       and e.covered_by is distinct from p_guard
       and (private.shift_post(e.shift_id) is null or private.shift_post(e.shift_id) = v_post)
       and private.cover_open(e.id)
       and private.cover_relieved_by(e.id, p_guard, v_post)
       -- Un puesto de dos pide dos: mientras falte alguien, quien cubre o viene a cubrir sigue haciendo falta (Isaac, 23 dic).
       -- En un sitio sin puestos no hay cupo que contar.
       and (v_post is null or exists (select 1 from private.cover_excess(p_site, v_post) o where o.event_id = e.id))
  loop
    v_text := coalesce(r.covered_by_name, 'Quien cubría') || ' cubrió'
              || case when r.arrived_at is not null
                      then ' (llegó al sitio a las ' || private.hora((select s.company_id from public.sites s where s.id = p_site), r.arrived_at) || ')'
                      else ' (iba en camino, no había marcado llegada)' end
              || '. ' || v_gname || v_did || v_hm || case when v_inside then ' con GPS dentro del sitio' else '' end || ': la cobertura terminó sola.';
    insert into public.shift_events (company_id, site_id, shift_id, guard_id, event, via, happened_at, actor_id, actor_name,
                                     actor_role, reason, ref_id, source_id)
    values (r.company_id, p_site, r.shift_id, r.shift_guard, 'cover_ended', 'app', clock_timestamp(), p_guard, v_gname, 'guard',
            left(v_text, 500), r.ev, r.ev)
    on conflict do nothing
    returning id into v_ev;
    if v_ev is null then continue; end if;
    v_n := v_n + 1;

    -- El turno de cobertura creado al vuelo ya cumplió: sin esto saldría "sin llegada" del supervisor.
    update public.shifts set cancelled = true
     where id = r.shift_id and coalesce(notes, '') like 'Cobertura:%';

    v_absent := case when coalesce(r.notes, '') not like 'Cobertura:%' and r.shift_guard is distinct from r.covered_by
                     then r.shift_guard end;
    select full_name into v_aname from public.profiles where id = v_absent;

    -- Si el supervisor iba en camino y nunca llegó, la alerta pasa al administrador igual que al llegar.
    for l in
      update public.alerts a
         set cover_state = 'cubierto', severity = 'yellow', case_state = 'escalated',
             escalated_at = coalesce(a.escalated_at, now()), escalated_name = coalesce(a.escalated_name, 'Sistema'),
             escalated_auto = coalesce(a.escalated_auto, true),
             guard_id = coalesce(v_absent, a.guard_id),
             suggested_fault = case when v_absent is not null then 'absent' else a.suggested_fault end,
             review_pending = case when v_absent is not null then true else a.review_pending end
       where a.cover_event = r.ev and a.cover_state in ('en_camino', 'tarde') and a.resolved_at is null
         and a.case_state <> 'closed'
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'escalated',
              'Puesto cubierto por el guarda' || case when v_aname is not null
                then ': falta decidir si la ausencia de ' || v_aname || ' fue falta o justificada.' else '.' end);
    end loop;

    -- En el caso queda todo: hora del guarda y cierre de la cobertura (la llegada del supervisor ya está en su línea de tiempo).
    for l in select a.id, a.company_id, a.site_id from public.alerts a
              where a.cover_event = r.ev and a.case_state <> 'closed'
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, 'Sistema', 'system', 'timeline', v_text);
    end loop;

    -- "Dijo que cubría y no ha llegado": ya no aplica, el guarda está en el puesto.
    for l in
      update public.alerts a
         set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
             resolved_note = v_gname || v_did || v_hm
       where a.shift_id = r.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
      returning a.id, a.company_id, a.site_id
    loop
      insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
      values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
              'Caso resuelto · ' || v_gname || v_did || v_hm);
    end loop;

    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (r.company_id, p_guard, 'shift_cover_ended', r.covered_by,
            r.site_name || ' · la cobertura de ' || coalesce(r.covered_by_name, '?') || ' terminó: ' || v_gname || v_did || v_hm);

    perform private.cover_notify(v_ev, r.company_id, 'ended',
      '✅ ' || v_gname || ' ya está en ' || r.site_name,
      v_gname || v_did || v_hm || '. ' || coalesce(r.covered_by_name, 'Quien cubría') || ' queda libre.',
      p_site, r.shift_id, p_guard, r.covered_by);
  end loop;

  -- Guardas que mandaron a cubrir este puesto: si esta recepción los releva (la misma pregunta que arriba) y ya no caben
  -- (private.cover_excess), quedan libres y se les avisa. Al que va en camino, "Ya no vaya"; al que ya llegó y no había
  -- recibido, "el puesto ya tiene guarda". Antes solo se liberaba a supervisores y administradores (Isaac, 23 dic 2026).
  if v_post is not null then
    select st.name, sp.name into v_site_name, v_post_name
      from public.site_posts sp join public.sites st on st.id = sp.site_id where sp.id = v_post;
    for x in
      select o.event_id, o.shift_id, o.user_id, o.name, o.arrived_at, e.company_id
        from private.cover_excess(p_site, v_post) o
        join public.shift_events e on e.id = o.event_id
       where e.cover_kind = 'guard' and o.user_id is distinct from p_guard
         and private.cover_relieved_by(o.event_id, p_guard, v_post)
    loop
      v_text := case when x.arrived_at is null
                  then coalesce(x.name, 'Quien iba') || ' ya no va a cubrir ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || ', antes de que llegara. Se le avisó que ya no vaya y queda libre.'
                  else coalesce(x.name, 'Quien cubría') || ' ya no cubre ' || coalesce(v_post_name, v_site_name) || ': '
                       || v_gname || ' recibió el puesto a las ' || v_hm || '. ' || coalesce(x.name, 'Quien cubría')
                       || ' había llegado a las ' || private.hora(x.company_id, x.arrived_at)
                       || ' y no había recibido el puesto. Se le avisó que queda libre.' end;
      continue when not private.cover_stand_down(x.event_id, v_text, 'app', clock_timestamp(), p_guard, v_gname, 'guard');
      v_n := v_n + 1;
      -- Quien lo mandó lo ve en el caso, esté abierto o ya cerrado.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', left(v_text, 600)
        from public.alerts a where a.cover_event = x.event_id;
      -- El color de la alerta no se decide aquí: si sigue abierta, la pone al día su dueña (private.cover_alert_sync, desde
      -- el reloj de cada minuto); si esta recepción la cierra, queda cerrada con esta nota en el caso.
      -- Si ya le había salido "no ha llegado", deja de aplicar: ya no tiene que ir.
      for l in
        update public.alerts a
           set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
               resolved_note = v_gname || ' recibió el puesto a las ' || v_hm
         where a.shift_id = x.shift_id and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
        returning a.id, a.company_id, a.site_id
      loop
        insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
        values (l.company_id, l.id, l.site_id, null, 'Sistema', 'system', 'resolved',
                'Caso resuelto · ' || v_gname || ' recibió el puesto a las ' || v_hm);
      end loop;
      perform private.push_enqueue(x.user_id, x.company_id, 'alert',
        case when x.arrived_at is null then '✋ Ya no vaya a ' || v_site_name
             else '✋ ' || coalesce(v_post_name, v_site_name) || ' ya tiene guarda' end,
        case when x.arrived_at is null
             then 'El puesto ya tiene guarda: ' || v_gname || ' recibió ' || coalesce(v_post_name, 'el puesto') || ' a las ' || v_hm || '. Usted queda libre.'
             else v_gname || ' recibió ' || coalesce(v_post_name, 'el puesto') || ' a las ' || v_hm || '. Usted ya no cubre este puesto y queda libre.' end,
        'cover_off:' || x.event_id::text, jsonb_build_object('site_id', p_site, 'shift_id', x.shift_id), interval '12 hours');
    end loop;
  end if;
  return v_n;
end $$;

create or replace function private.emergency_numbers_changed()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_site uuid := coalesce(new.site_id, old.site_id);
begin
  begin
    if exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'police')
       and exists (select 1 from public.site_emergency_numbers n where n.site_id = v_site and n.active and n.kind = 'fire') then
      delete from private.site_emergency_gap where site_id = v_site;
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Se cargaron los números de emergencia.'
       where source = 'other' and site_id = v_site and reviewed_at is null
         and kind = 'sitio_sin_emergencia';
    end if;
  exception when others then
    perform private.server_error('emergency_numbers_changed', sqlerrm);
  end;
  return null;
end $$;

create or replace function private.entry_scan_add(p_id uuid, p_user uuid, p_site uuid, p_shift uuid, p_what text, p_mode text, p_at timestamp with time zone, p_photo text, p_entry jsonb, p_tap timestamp with time zone, p_sure boolean, p_late text default NULL::text)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  s public.sites%rowtype;
  p public.profiles%rowtype;
  v_dist real;
  v_fix timestamptz;
  v_far real;
  v_did text;
  v_text text;
  v_open uuid;
  v_n int;
begin
  select * into s from public.sites where id = p_site;
  select * into p from public.profiles where id = p_user;
  select l.dist, l.fix_at into v_dist, v_fix from private.entry_last(p_site, p_entry, p_at, p_tap) l;
  insert into private.site_entry_scans (id, company_id, site_id, user_id, shift_id, what, mode, happened_at, photo_path, distance_m, fix_at, clock_bad, late)
  values (p_id, s.company_id, p_site, p_user, p_shift, p_what, p_mode, p_at, p_photo, v_dist, v_fix, not p_sure, p_late)
  on conflict (id) do nothing;
  if not found then return; end if;
  v_did := coalesce(p.full_name, 'Alguien') || case p_what when 'cover' then ' llegó a cubrir' else ' inició turno' end || ' a las ' || private.hora(s.company_id, p_at);

  if p_mode <> 'qr' then
    v_text := v_did || case p_mode when 'old_app' then ' con una versión de la app que no sabe escanear el QR de la entrada: pídale actualizarla.'
                else ' y no pudo leer el QR de la entrada' || case when p_photo is null then ' (la cámara no abrió: no hay foto).' else ' (tomó una foto de la entrada).' end end
              || ' Teléfono: ' || private.entry_place_text(v_dist, v_fix, p_at) || '. ' || case when p_late is null then 'La llegada vale; revise' else 'Su aviso entró cuando ' || p_late || '. Revise' end || ' que el QR esté puesto y se lea.';
    -- Un QR dañado es un solo problema del sitio: mientras la alerta siga abierta, las llegadas se suman a ella.
    select a.id into v_open from public.alerts a
     where a.site_id = p_site and a.source = 'other' and a.kind = 'llego_sin_qr' and a.case_state <> 'closed'
       and a.reviewed_at is null and a.resolved_at is null order by a.created_at limit 1 for update;
    if v_open is not null then
      update public.alerts set repeat_count = repeat_count + 1, last_repeat_at = now() where id = v_open;
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (s.company_id, v_open, p_site, 'Sistema', 'system', 'timeline', left('Otra vez: ' || v_text
                || case when p_photo is not null then ' La foto está en la ficha del sitio, en "QR de la entrada".' else '' end, 600));
    else
      perform private.entry_alert_open(s, p, md5('entry_no_qr|' || p_id::text)::uuid, 'llego_sin_qr', 'Llegó sin leer el QR', v_text, p_photo);
    end if;
  end if;

  -- ¿Pudo llegar? Lo que falta desde el borde del sitio, descontando 100 m de error (o el que diga el teléfono), a más de 80 km/h no se recorre.
  v_far := v_dist - s.radius_m - greatest(coalesce((p_entry -> 'last' ->> 'acc')::real, 0), 100);
  if v_far > 0 and v_far / greatest(extract(epoch from p_at - v_fix), 1) > 80 / 3.6 then
    perform private.entry_alert_open(s, p, md5('entry_far|' || p_id::text)::uuid, 'llegada_no_cuadra', 'La llegada no cuadra',
      v_did || ' en la entrada, pero su teléfono dice: ' || private.entry_place_text(v_dist, v_fix, p_at)
        || '. Desde ahí no pudo llegar a tiempo. Revise si estuvo en el sitio; si alguien tiene una foto del QR, cámbielo.', p_photo);
  end if;
end $$;

create or replace function private.location_marks_tick()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  n integer := 0;
begin
  for r in
    select a.id, a.company_id, a.site_id, a.guard_id
      from public.alerts a
     where a.source = 'other' and a.kind = 'ubicacion_imprecisa' and a.severity = 'yellow'
       and a.case_state = 'open' and a.resolved_at is null and a.reviewed_at is null
       and a.created_at < now() - interval '24 hours'
     order by a.created_at
     limit 200
  loop
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', case_note = 'Cerrada sola: pasaron 24 horas',
           closed_at = now(), closed_name = 'Sistema', closed_role = 'system', review_pending = false,
           resolved_at = now(), resolved_name = 'Sistema', resolved_note = 'Cerrada sola: pasaron 24 horas',
           reviewed_at = now(), review_note = 'Cerrada sola: pasaron 24 horas', review_outcome = 'justified'
     where id = r.id;
    -- El rastro 'auto_closed' en el expediente lo pone solo el disparador alert_case_auto_event (closed_role = 'system').
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, 'Sistema', 'system', 'resolved',
            'Caso cerrado · Cerrada sola: pasaron 24 horas');
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function private.patrol_tick()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_site record;
  v_scanned int;
  v_total int;
  v_missing text;
  v_prev text;
  v_when text;
  v_zone text;
  v_by text;
  v_relay text;
  v_silent uuid;
  v_created int := 0;
  v_missed int := 0;
  v_cancelled int := 0;
  v_held int := 0;
  v_n int;
begin
  -- Rondas abiertas de sitios apagados o sin guarda de turno: se cancelan sin alerta.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from private.photo_duty(pr.site_id)));
  get diagnostics v_cancelled = row_count;
  -- Rondas de zona: sitio apagado, zonas apagadas, puesto quitado, o puesto sin nadie hace 15 min (sin alerta de
  -- ronda: ya existe la de "Puesto sin guarda"). Los 15 min evitan cancelar en el hueco entre entrega y recibo.
  update public.patrol_rounds pr set status = 'cancelled', closed_at = now()
   where pr.status = 'pending' and pr.post_id is not null
     and (not exists (select 1 from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
                      where ps.site_id = pr.site_id and ps.enabled and ps.by_zone
                        and private.module_on(st.company_id, 'rondas'))
          or not exists (select 1 from public.site_posts sp where sp.id = pr.post_id and sp.active)
          or (not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
              and not exists (select 1 from public.post_handovers h
                               where h.post_id = pr.post_id and h.created_at > now() - interval '15 minutes')));
  get diagnostics v_n = row_count;
  v_cancelled := v_cancelled + v_n;
  -- Quien cubre o recibió el puesto queda a cargo (la alerta va a quien lo tiene al vencer).
  update public.patrol_rounds pr
     set guard_id = (select x.person_id from private.patrol_people(pr.site_id, pr.post_id) x order by x.since desc limit 1)
   where pr.status = 'pending' and pr.post_id is not null
     and exists (select 1 from private.patrol_people(pr.site_id, pr.post_id))
     and not exists (select 1 from private.patrol_people(pr.site_id, pr.post_id) x where x.person_id = pr.guard_id);

  -- Recordatorio a la mitad del plazo (una vez por ronda).
  for r in
    select id from public.patrol_rounds
     where status = 'pending' and reminded_at is null and due_at <= now()
       and now() >= due_at + (expires_at - due_at) / 2 and now() < expires_at
  loop
    perform private.patrol_notify(r.id, true);
  end loop;

  -- Vencidas (5 min de margen para escaneos que llegan tarde por falta de señal).
  for r in
    select * from public.patrol_rounds
     where status = 'pending' and expires_at + interval '5 minutes' < now()
     order by expires_at for update skip locked
  loop
    -- R10: el teléfono del guarda a cargo está "Sin señales": la ronda espera (no se suma otra alerta). Al volver,
    -- sus escaneos guardados llegan con su hora y la ronda se evalúa. Tope de 12 h para no dejarla abierta para siempre.
    select a.id into v_silent from public.alerts a
     where a.source = 'presence' and a.guard_id = r.guard_id and a.kind = 'sin_senales'
       and a.reviewed_at is null and a.resolved_at is null and a.case_state <> 'closed'
     order by a.created_at desc limit 1;
    if v_silent is not null and r.expires_at > now() - interval '12 hours' then
      if r.held_at is null then
        update public.patrol_rounds set held_at = now() where id = r.id;
        update public.alerts
           set detail = coalesce(detail || ' · ', '') || 'Ronda de ' ||
                        private.hora(r.company_id, r.due_at) ||
                        ' en espera: se revisa cuando el teléfono vuelva a reportar'
         where id = v_silent and coalesce(detail, '') not like '%Ronda de % en espera%';
      end if;
      v_held := v_held + 1;
      continue;
    end if;
    select count(distinct point_id) into v_scanned from public.patrol_scans where round_id = r.id;
    select count(*) into v_total from private.patrol_round_point_ids(r.id);
    select string_agg(p.name, ', ' order by p.sort_order) into v_missing
      from public.patrol_points p
     where p.id in (select private.patrol_round_point_ids(r.id))
       and not exists (select 1 from public.patrol_scans x where x.round_id = r.id and x.point_id = p.id);
    if v_total > 0 and v_scanned >= v_total then
      -- Todo llegó (p. ej. escaneos sin señal que subieron mientras esperaba): hecha, sin alerta.
      update public.patrol_rounds
         set status = 'done', closed_at = now(), points_total = v_total,
             done_at = (select max(scanned_at) from public.patrol_scans where round_id = r.id)
       where id = r.id;
      continue;
    end if;
    update public.patrol_rounds set status = 'missed', closed_at = now(), points_total = v_total where id = r.id;
    v_when := private.hora(r.company_id, r.due_at) || ' a ' ||
              private.hora(r.company_id, r.expires_at);
    v_zone := null; v_by := null; v_relay := null;
    if r.post_id is not null then
      select name into v_zone from public.site_posts where id = r.post_id;
      -- Quién escaneó qué, y si hubo relevo durante la ronda (nadie carga la culpa de otro).
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' ' || k.n, ', ' order by k.n desc) into v_by
        from (select guard_id, count(distinct point_id) n from public.patrol_scans where round_id = r.id group by guard_id) k
        left join public.profiles pr on pr.id = k.guard_id;
      select string_agg(coalesce(pr.full_name, 'Sin nombre') || ' recibió ' ||
                        private.hora(r.company_id, h.created_at), ', ' order by h.created_at) into v_relay
        from public.post_handovers h left join public.profiles pr on pr.id = h.actor_id
       where h.post_id = r.post_id and h.kind = 'reception' and h.created_at between r.due_at and r.expires_at;
    end if;
    -- Dos rondas seguidas sin hacer en la misma zona: el MISMO caso sube a rojo (no se abre otro).
    select status into v_prev from public.patrol_rounds
     where site_id = r.site_id and post_id is not distinct from r.post_id and due_at < r.due_at and status <> 'cancelled'
     order by due_at desc limit 1;
    -- Un solo caso abierto por guarda y sitio (y zona): cada ronda que falta se suma a él.
    perform private.patrol_missed_alert(r.id, v_scanned = 0, v_zone,
            'Ronda de ' || v_when || ' · ' || v_scanned || ' de ' || v_total || ' puntos' ||
            coalesce(' · faltan: ' || v_missing, '') ||
            coalesce(' · escanearon: ' || v_by, '') ||
            coalesce(' · relevo: ' || v_relay, '') ||
            case when r.extended_min > 0 then ' · plazo alargado ' || r.extended_min || ' min por relevo' else '' end ||
            case when r.held_at is not null then ' · esperó a que el teléfono volviera a reportar' else '' end,
            v_prev = 'missed');
    v_missed := v_missed + 1;
    -- Al guarda a cargo: alarma "Ronda no hecha" que suena hasta que abra la app (su supervisor ya tiene la alerta).
    perform private.patrol_alarm_missed(r.id, v_when, v_scanned, v_total);
  end loop;

  -- Nuevas rondas.
  for v_site in
    select ps.site_id from public.patrol_settings ps join public.sites st on st.id = ps.site_id and st.active
     where ps.enabled and private.module_on(st.company_id, 'rondas')
  loop
    if private.patrol_schedule(v_site.site_id) is not null then v_created := v_created + 1; end if;
  end loop;
  return jsonb_build_object('created', v_created, 'missed', v_missed, 'cancelled', v_cancelled, 'held', v_held);
end $$;

create or replace function private.photo_request_outcome()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_alert uuid;
  a public.alerts%rowtype;
  v_point text;
  v_guard_id uuid := coalesce(new.done_by, new.guard_id);
  v_guard text;
  v_site text;
  v_kind text;
  v_role text := 'guard';
  v_body text;
  v_title text;
  v_ptitle text;
  v_mins int;
  u uuid;
begin
  if new.kind <> 'request' or new.status not in ('done', 'cannot_leave', 'expired', 'cancelled') then
    return null;
  end if;
  begin
    v_alert := private.photo_request_alert(new.id);
    if v_alert is null then return null; end if;
    select * into a from public.alerts where id = v_alert;
    select name into v_point from public.photo_points where id = new.point_id;
    select full_name into v_guard from public.profiles where id = v_guard_id;
    select name into v_site from public.sites where id = new.site_id;
    v_mins := greatest(1, ceil(extract(epoch from new.expires_at - new.notify_at) / 60)::int);

    if new.status = 'done' then
      v_kind := 'photo_done';
      v_body := 'Foto enviada' || case when new.done_at > new.expires_at then ' (llegó tarde)' else '' end ||
                coalesce(' · novedad: ' || nullif(new.response_note, ''), '');
      v_ptitle := '📷 Foto recibida: ' || coalesce(v_point, 'punto');
    elsif new.status = 'cannot_leave' then
      v_kind := 'cannot_leave';
      v_body := 'No puedo tomar la foto: ' || coalesce(nullif(new.response_note, ''), 'sin motivo escrito');
      v_ptitle := '⚠ ' || coalesce(v_guard, 'El guarda') || ' no pudo tomar la foto';
    elsif new.status = 'expired' then
      v_kind := 'no_response'; v_role := 'system';
      v_body := 'Sin respuesta: el guarda no contestó en ' || v_mins || ' min';
      v_ptitle := '⏱ Sin respuesta del guarda: foto de ' || coalesce(v_point, 'punto');
    else
      v_kind := 'cancelled'; v_role := 'system';
      v_body := 'Solicitud cancelada';
    end if;

    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (new.company_id, v_alert, new.site_id,
            case when v_role = 'guard' then v_guard_id end,
            case when v_role = 'guard' then v_guard else 'Sistema' end, v_role, v_kind, left(v_body, 600));

    if new.status = 'done' then
      update public.alerts set guard_reply_at = now() where id = v_alert;
    elsif new.status = 'cannot_leave' then
      update public.alerts
         set guard_reply_at = now(),
             resolved_at = null, resolved_by = null, resolved_name = null, resolved_note = null
       where id = v_alert and case_state <> 'closed';
      if found then
        perform private.alert_fact(v_alert, 'foto_no_tomada', 'El guarda no pudo tomar la foto: ' || coalesce(v_point, 'punto'), p_severity => 'orange');
      end if;
    elsif new.status = 'expired' then
      update public.alerts
         set suggested_fault = 'photo_missing', review_pending = true
       where id = v_alert and case_state <> 'closed' and suggested_fault is null;
      if found then
        perform private.alert_fact(v_alert, 'foto_sin_respuesta', 'Solicitud de foto sin respuesta: ' || coalesce(v_point, 'punto'), p_severity => 'orange');
      end if;
    elsif a.case_state <> 'closed' then
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Solicitud cancelada'
       where id = v_alert;
    end if;

    -- Aviso con push: a quien la pidió (y, si no, al supervisor del sitio / admin). Si no la pudo
    -- tomar o no respondió, también al supervisor del sitio.
    if v_ptitle is not null then
      for u in
        select x from (
          select a.asked_by as x
          union
          select r from private.alert_recipients(new.company_id, new.site_id) r
           where new.status <> 'done' or a.asked_by is null
        ) q where x is not null
      loop
        perform private.push_enqueue(u, new.company_id, 'alert', left(v_ptitle, 120),
          coalesce(v_site || ' · ', '') || left(v_body, 160),
          'photo_out:' || new.id::text || ':' || new.status || ':' || u::text,
          jsonb_build_object('site_id', new.site_id, 'alert_id', v_alert), interval '12 hours');
      end loop;
    end if;
  exception when others then
    raise warning 'photo_request_outcome: %', sqlerrm;
  end;
  return null;
end $$;

create or replace function private.post_guard_back(p_post uuid, a public.alerts)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  g record;
  v_now record;  -- lo que pasa ahora: hecho, título y color
  v_name text;
  v_post text;
  v_end timestamptz;  -- la hora a la que debía llegar el relevo
begin
  -- Alguien va en camino: no suena, y él sigue decidiendo.
  if a.cover_state = 'en_camino' and private.cover_coming(a) then return; end if;
  -- Volvió quien cubría.
  perform private.cover_fills_post(k.event_id) from private.post_cover(p_post) k where k.left_at is null;
  if found then return; end if;
  -- Dentro del sitio y reportando después de la alerta. Si había callado, con regularidad: un latido suelto no es volver.
  select x.guard_id, x.ends_at into g
    from private.post_guards(p_post) x
    join public.guard_presence gp on gp.guard_id = x.guard_id and gp.site_id = a.site_id
   where x.reception_id is not null and x.counts and x.gone_since is null and gp.inside_site and gp.last_beat_at >= a.created_at
     and (a.detail like '%está fuera del sitio desde%'
          or private.beats_steady(x.guard_id, (select l.orange_s from private.presence_rule('silent', a.site_id) l)))
   order by x.since desc limit 1;
  if g.guard_id is null then return; end if;
  select coalesce(full_name, 'El guarda') into v_name from public.profiles where id = g.guard_id;
  select c.ends_at into v_end from private.relief_check(p_post) c;
  if a.source = 'late_start' and a.guard_id is distinct from g.guard_id then
    select coalesce(max(sh.starts_at), v_end) into v_end from public.shifts sh
     where sh.guard_id = a.guard_id and sh.site_id = a.site_id and not sh.cancelled and sh.starts_at <= now() and sh.ends_at > now();
  end if;
  if v_end <= now() then
    -- Volvió el de antes, pero el relevo sigue sin llegar: el caso sigue abierto y dice eso. Se escribe una sola vez, porque desde aquí
    -- ya no dice que el puesto está solo; si se va otra vez, private.post_empty_check lo vuelve a poner en rojo.
    select sp.name into v_post from public.site_posts sp where sp.id = p_post;
    select t.kind, t.title, t.sev into v_now from (values
        (1, a.source = 'late_start' and v_end <= now() - interval '30 minutes',
            'relevo_sigue_sin_llegar', left('El relevo no llegó (30 min): ' || v_name || ' sigue en el puesto', 200), 'red'),
        (2, a.source = 'relief' and v_end <= now() - interval '60 minutes'
            and exists (select 1 from public.shift_coverages k where k.post_id = p_post and k.ended_at is null and k.decided_by is null),
            'relevo_sin_decision', 'El relevo no llegó (1 hora sin decisión)', 'red'),
        (3, true, 'relevo_no_llego', 'El relevo no llegó', 'orange')) t(ord, applies, kind, title, sev) where t.applies order by t.ord limit 1;
    perform private.alert_fact(a.id, v_now.kind, v_now.title,
      v_post || ': el relevo debía llegar a las ' || private.hora(a.company_id, v_end) || '. ' || v_name || ' volvió y sigue en el puesto.', v_now.sev);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_name || ' volvió al sitio. El relevo sigue sin llegar.');
  else
    perform private.post_case_filled(a, private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null,
      v_name || ' volvió al sitio: el puesto ya tiene guarda.', 'Resuelta: ' || v_name || ' volvió al sitio.', v_name, g.guard_id);
  end if;
end $$;

create or replace function private.shift_cover_do(p_shift uuid, p_covered_by uuid, p_from timestamp with time zone, p_note text, p_self_ok boolean, p_eta timestamp with time zone default NULL::timestamp with time zone, p_replace boolean default false)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  v_actor text;
  v_role text := private.alert_actor_role();
  v_who uuid := coalesce(p_covered_by, v_uid);
  v_who_name text;
  v_kind text;
  v_from timestamptz;
  v_note text := left(btrim(coalesce(p_note, '')), 300);
  v_gname text;
  v_text text;
  v_ev uuid;
  v_mins int;
  v_prev uuid;
  v_no text;
  v_sender text;
  v_at timestamptz;
  o record;
  r record;
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  v_sender := private.cover_sender(v_site.id);
  if sh.id is null or v_site.id is null or v_sender is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- Todo lo que cambia quién va a un puesto de este sitio pasa de uno en uno (mandar, cambiar, "No puedo llegar", la
  -- tarjeta de relevo): si dos tocan casi a la vez, el segundo espera a que el primero termine y decide con lo que ve.
  -- La hora de la cobertura se toma DESPUÉS de esperar: now() es la hora en que empezó la petición y, si mientras esperaba
  -- entró un "No puedo llegar" o un cambio, la cobertura quedaría anotada antes que ellos y nacería anulada.
  perform private.cover_lock(v_site.id);
  v_at := clock_timestamp();
  -- Con el candado en la mano se vuelve a mirar el sitio: si lo apagaron mientras esta petición esperaba, ya no se manda a
  -- nadie (antes solo se miraba al entrar, y la persona quedaba en camino a un sitio apagado). Vale para todas las puertas.
  if not exists (select 1 from public.sites s where s.id = v_site.id and s.active) then
    raise exception 'Ese sitio está apagado: ya no se manda a nadie a cubrirlo. Si necesita guarda ahí, encienda el sitio primero.' using errcode = '22023';
  end if;
  if v_sender = 'monitor' and (p_covered_by is null or p_covered_by = v_uid) then
    raise exception 'Monitoreo no cubre en persona: elija a un guarda.' using errcode = '22023';
  end if;
  if length(v_note) < 3 then
    raise exception 'Escriba el motivo (mínimo 3 letras).' using errcode = '22023';
  end if;
  -- ¿Se puede cubrir este turno? Lo dice su dueña, igual para una cobertura nueva que para quien cambia su hora.
  v_no := private.shift_cover_refusal(p_shift);
  if v_no is not null then
    raise exception '%', v_no using errcode = '22023';
  end if;
  v_from := coalesce(p_from, v_at);
  if v_from < sh.starts_at or v_from > sh.ends_at then
    raise exception 'La hora desde la que cubre debe estar dentro del turno.' using errcode = '22023';
  end if;
  if v_from > now() + interval '15 minutes' then
    raise exception 'La hora desde la que cubre no puede ser del futuro.' using errcode = '22023';
  end if;

  select full_name into v_actor from public.profiles where id = v_uid;
  if p_covered_by is null and not exists (select 1 from public.profiles x where x.id = v_uid and x.company_id is not null) then
    raise exception 'El súper administrador no cubre turnos en persona: elija a un guarda.' using errcode = '22023';
  end if;
  select full_name into v_who_name from public.profiles where id = v_who and active;
  if v_who_name is null then
    raise exception 'Esa persona no está activa.' using errcode = '22023';
  end if;
  select full_name into v_gname from public.profiles where id = sh.guard_id;
  if p_covered_by is null or p_covered_by = v_uid then
    v_kind := case when v_role = 'supervisor' then 'supervisor' else 'admin' end;
  else
    if p_covered_by = sh.guard_id and not p_self_ok then
      raise exception 'Ese es el guarda del turno. Elija a quien lo cubre.' using errcode = '22023';
    end if;
    if not exists (select 1 from public.profiles p
                    where p.id = p_covered_by and p.active and p.role::text = 'guard' and p.company_id = v_site.company_id) then
      raise exception 'Solo un guarda de la empresa puede cubrir.' using errcode = '22023';
    end if;
    v_kind := 'guard';
  end if;

  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  if p_eta is not null and (p_eta < now() - interval '1 minute' or p_eta > now() + make_interval(mins => v_mins)) then
    raise exception 'La hora estimada de llegada debe ser dentro de los próximos % minutos.', v_mins using errcode = '22023';
  end if;
  select e.id into v_prev from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift and e.needs_arrival and e.covered_by = v_who
     and not exists (select 1 from public.shift_events e2 where e2.event in ('covered', 'cover_ended') and e2.shift_id = p_shift and e2.happened_at > e.happened_at)
     and not exists (select 1 from public.shift_events a where a.event = 'cover_arrived' and a.ref_id = e.id)
   order by e.happened_at desc limit 1;
  if v_prev is not null then
    perform private.cover_link(v_prev, p_shift, p_eta, v_note, true);
    return;
  end if;

  -- ¿Ya va alguien en camino a ese puesto? Sin [p_replace] no se le pasa por encima; el código CV001 le dice a la
  -- pantalla que pregunte "¿Quiere reemplazarlo?" (hint = 'replace') o que solo informe quién va (hint = 'no').
  if exists (select 1 from private.post_on_way(v_site.id, private.shift_post(p_shift)) w where w.user_id = v_who) then
    raise exception '% ya va en camino a ese puesto.', coalesce(v_who_name, 'Esa persona') using errcode = '22023';
  end if;
  -- A quién le quita el lugar: a quien ya va por este mismo turno (un turno, una cobertura) o, con el cupo del puesto
  -- lleno, a quien diga la dueña. Mientras quede cupo (R6) y este turno esté libre, a nadie: van los dos.
  select * into o from private.cover_to_replace(v_site.id, private.shift_post(p_shift), p_shift);
  if o.event_id is not null then
    if not o.late and not private.cover_can_replace(v_site.id, o.sent_by, o.sent_role) then
      raise exception '% ya va en camino a cubrir este puesto%. Solo el supervisor del sitio o la administración pueden cambiarlo.',
        coalesce(o.name, 'Alguien'), coalesce(' (lo mandó ' || o.sent_name || ')', '')
        using errcode = 'CV001', hint = 'no';
    end if;
    if not o.late and not coalesce(p_replace, false) then
      raise exception '% ya va en camino a cubrir este puesto.', coalesce(o.name, 'Alguien')
        using errcode = 'CV001', hint = 'replace';
    end if;
    -- Reemplazo confirmado (o quien iba ya no llegó a su hora). Se hace SIEMPRE en el turno que cubría quien iba: ahí la
    -- cobertura nueva deja sin efecto a la anterior y quien llegó sin señal ANTES del cambio conserva el puesto
    -- (private.cover_was_first, R18).
    if o.shift_id <> p_shift then
      perform private.shift_cover_do(o.shift_id, p_covered_by, null, p_note, true, p_eta, true);
      return;
    end if;
    -- Un turno de cobertura creado al vuelo va a nombre de quien cubre: pasa a quien va ahora.
    begin
      update public.shifts set guard_id = v_who
       where id = p_shift and coalesce(notes, '') like 'Cobertura:%' and guard_id is distinct from v_who;
    exception when exclusion_violation then
      raise exception 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.' using errcode = '22023';
    end;
    v_text := coalesce(o.name, 'Quien iba') || ' ya no va a cubrir ' || v_site.name || ': ' || coalesce(v_actor, 'la administración')
              || ' mandó a ' || v_who_name || '. Motivo: ' || v_note;
    insert into public.site_log (id, company_id, site_id, post_id, author_id, author_name, author_label, category, body, happened_at)
    values (gen_random_uuid(), v_site.company_id, v_site.id, private.shift_post(p_shift), v_uid, v_actor,
            private.alert_role_label(v_role), 'relevo', left(v_text, 2000), now());
    insert into public.audit_log (company_id, actor, action, target_user, detail)
    values (v_site.company_id, v_uid, 'shift_cover_stood_down', o.user_id, v_site.name || ' · ' || v_text);
    -- Si había dicho "Voy a cubrir yo" en la tarjeta de relevo, ese tramo ya no es suyo.
    update public.shift_coverages set ended_at = greatest(now(), started_at)
     where site_id = v_site.id and covering_id = o.user_id and kind = 'supervisor' and ended_at is null
       and post_id is not distinct from private.shift_post(p_shift);
    perform private.push_enqueue(o.user_id, v_site.company_id, 'alert',
      '✋ Ya no vaya a ' || v_site.name,
      'Va ' || v_who_name || ' en su lugar. Lo cambió ' || coalesce(v_actor, 'la administración') || '.',
      'cover_off:' || o.event_id::text, jsonb_build_object('site_id', v_site.id, 'shift_id', o.shift_id), interval '12 hours');
  end if;

  v_ev := private.shift_apply(p_shift, 'covered', 'manual', v_at, v_uid, v_note, null, null, null, null, v_actor, v_role,
                              null, null, v_who, v_who_name, v_from, v_kind);
  select cover_arrival_minutes into v_mins from public.companies where id = v_site.company_id;
  perform private.cover_link(v_ev, p_shift, p_eta, v_note, false);

  -- Una cobertura nueva reemplaza a la anterior: su alerta "no ha llegado" ya no aplica.
  for r in
    update public.alerts a
       set resolved_at = now(), resolved_by = null, resolved_name = 'Sistema',
           resolved_note = 'Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?')
     where a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego' and a.resolved_at is null
    returning a.id, a.company_id, a.site_id
  loop
    insert into public.alert_messages (company_id, alert_id, site_id, author_id, author_name, author_role, kind, body)
    values (r.company_id, r.id, r.site_id, null, 'Sistema', 'system', 'resolved',
            'Caso resuelto · Se asignó a otra persona para cubrir: ' || coalesce(v_who_name, '?'));
  end loop;

  v_text := 'Cubierto por ' || coalesce(v_who_name, 'otra persona') || ' desde las '
            || private.hora(v_site.company_id, v_from);
  insert into public.audit_log (company_id, actor, action, target_user, detail)
  values (v_site.company_id, v_uid, 'shift_covered', sh.guard_id,
          v_site.name || ' · turno de ' || coalesce(v_gname, '?') || ' · ' || v_text || ' · en camino · ' || v_note);

  perform private.cover_notify(v_ev, v_site.company_id, 'mark',
    '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
    coalesce(v_who_name, 'La persona') || ' va en camino a ' || v_site.name ||
      case when sh.guard_id = v_who then '' else ' (turno de ' || coalesce(v_gname, '?') || ')' end ||
      case when p_eta is not null
           then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '. Su llegada se marca sola al entrar al sitio.'
           else '. Tiene ' || v_mins || ' min para llegar; su llegada se marca sola al entrar al sitio.' end,
    v_site.id, p_shift, v_uid,
    case when v_who is distinct from v_uid then v_who end);

  -- Cuando manda monitoreo o la administración, el supervisor del sitio se entera con una notificación normal, sin
  -- alarma: quién lo mandó, a quién, a qué puesto y a qué hora llega (Isaac, 23 dic 2026). Antes solo lo veía si abría
  -- la alerta. Los supervisores del sitio salen de private.alert_recipients (cada supervisor, sus sitios).
  if v_role is distinct from 'supervisor' then
    perform private.push_enqueue(u.id, v_site.company_id, 'alert',
      '🚗 ' || coalesce(v_who_name, 'Alguien') || ' va a cubrir ' || v_site.name,
      coalesce(v_actor, 'La administración') || ' (' || private.alert_role_label(v_role) || ') '
        || case when v_who = v_uid then 'va a cubrir ' else 'mandó a ' || coalesce(v_who_name, 'alguien') || ' a cubrir ' end
        || coalesce((select sp.name from public.site_posts sp where sp.id = private.shift_post(p_shift)), v_site.name)
        || case when p_eta is not null then '. Llega a las ' || private.hora(v_site.company_id, p_eta) || '.'
                else '. Tiene ' || v_mins || ' min para llegar.' end,
      'cover_sent:' || v_ev::text || ':' || u.id::text,
      jsonb_build_object('site_id', v_site.id, 'shift_id', p_shift), interval '12 hours')
    from (select p.id from private.alert_recipients(v_site.company_id, v_site.id) q(id)
            join public.profiles p on p.id = q.id and p.role::text = 'supervisor'
           where p.id is distinct from v_uid and p.id is distinct from v_who) u;
  end if;
end $$;

create or replace function private.shift_end_close()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_who text;
  v_admin boolean;
begin
  if new.kind not in ('reception', 'delivery') then return null; end if;
  select coalesce(full_name, 'otro guarda') into v_who from public.profiles where id = new.actor_id;
  for a in
    select x.* from public.alerts x
     where x.post_id = new.post_id and x.source in ('relief', 'late_start') and private.relief_case_open(x)
       and case when new.kind = 'reception' and private.case_post_empty(x) then true
                -- El anterior sigue en el puesto: el relevo es otra persona, no él mismo recibiendo otra vez.
                when new.kind = 'reception' and private.case_needs_guard(x) then coalesce(private.post_held_since(new.actor_id, new.post_id) >= new.created_at, true)
                when x.source <> 'relief' or x.kind not in ('puesto_no_entregado', 'puesto_sin_guarda') then false
                else exists (
                  select 1 from public.post_handovers h
                    cross join lateral (values (md5(h.id::text || '|noentrego')::uuid), (md5(h.id::text || '|left')::uuid),
                                               (md5(h.id::text || '|left2')::uuid)) k(key)
                   where h.post_id = new.post_id and h.kind = 'reception' and h.created_at > now() - interval '15 days'
                     and (h.actor_id = new.actor_id) = (new.kind = 'delivery')
                     and (x.source_id = k.key
                          or exists (select 1 from public.alert_merged g
                                      where g.case_alert = x.id and g.source = 'relief' and g.source_id = k.key))) end
     order by x.created_at, x.id
     for update of x
  loop
    v_admin := private.case_admin_closed(a.id, a.source, a.source_id, a.guard_id) is not null;
    if new.kind = 'delivery' and v_admin then
      -- Su entrega llegó tarde (estaba sin señal): el puesto sigue sin nadie y la falta la decide el administrador.
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
              v_who || ' registró la entrega del puesto después de que la administración cerró su turno. El puesto sigue sin guarda.');
    elsif new.kind = 'reception' and a.source = 'relief' and not a.review_pending and not v_admin and private.case_post_empty(a) and exists (
            select 1 from (select l.kind, l.created_at, l.happened_at from public.post_handovers l
                            where l.post_id = new.post_id and l.kind in ('reception', 'delivery') and l.id <> new.id and l.created_at <= new.created_at
                            order by l.created_at desc, l.id desc limit 1) d
             where d.kind = 'delivery' and a.created_at >= d.created_at
               and coalesce(new.happened_at, new.created_at) <= coalesce(d.happened_at, d.created_at) + interval '5 minutes')
          and not private.case_missing_guard(a, new.actor_id) then
      -- Recibió a tiempo, pero su aviso entró tarde (estaba sin señal): el relevo fue a tiempo y no hay falta que decidir,
      -- aunque el caso ya lo tuviera el administrador. La hora ya viene comprobada (private.entry_at); si no se pudo comprobar, es la de llegada.
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified',
             review_note = 'Resuelta: ' || v_who || ' recibió el puesto a las ' || private.hora(a.company_id, coalesce(new.happened_at, new.created_at))
                           || ', pero su teléfono no tenía señal y el aviso entró tarde. El relevo fue a tiempo: no hay falta que decidir.'
       where id = a.id;
    elsif new.kind = 'reception' then
      perform private.post_case_filled(a, v_admin, 'Llegó el relevo (' || v_who || '): el puesto ya tiene guarda.', 'Resuelta: llegó el relevo.', v_who, new.actor_id);
    elsif private.case_post_empty(a) and exists (select 1 from private.post_empty(new.post_id)) then
      -- Entregó un puesto que ya estaba solo: sigue solo. La roja no se apaga ni nace otra (R19, un solo caso).
      insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
      values (a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline', v_who || ' registró la entrega del puesto. Sigue sin guarda.');
    else
      update public.alerts
         set reviewed_at = now(), review_outcome = 'justified', review_note = 'Resuelta: el guarda entregó el puesto.'
       where id = a.id;
    end if;
    -- El aviso de los 30 min de un turno que ya está en este caso ("El puesto sigue sin guarda") no abre otro.
    if new.kind = 'reception' then
      insert into public.alert_merged (source, source_id, case_alert, title)
      select 'late_start', md5(sh.id::text || '|30')::uuid, a.id, 'El puesto sigue sin guarda (30 min)'
        from public.shifts sh
       where sh.site_id = new.site_id and sh.starts_at > now() - interval '24 hours' and sh.starts_at <= now()
         and ((a.source = 'late_start' and a.source_id = md5(sh.id::text || '|late')::uuid)
              or exists (select 1 from public.alert_merged g
                          where g.case_alert = a.id and g.source = 'late_start' and g.source_id = md5(sh.id::text || '|late')::uuid))
      on conflict do nothing;
    end if;
  end loop;
  return null;
end $$;

create or replace function public.phone_grant_decide(p_alert uuid, p_mode text, p_uses integer default 1, p_note text default NULL::text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_uid uuid := (select auth.uid());
  v_name text;
  v_who text;
  v_ph uuid;
  v_msg text;
  v_note text := left(private.norm_text(p_note), 120);
begin
  select * into a from public.alerts where id = p_alert for update;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if a.guard_id is null or not (private.alert_kind_card(a) ->> 'phone_grant')::boolean
     or coalesce(a.detail, '') not like '%teléfono no registrado%' then
    raise exception 'esta alerta no es de un teléfono no registrado' using errcode = '22023';
  end if;
  if a.case_state = 'closed' then
    raise exception 'el caso ya está cerrado' using errcode = '22023';
  end if;
  if p_mode not in ('uses', 'permanent', 'reject') then
    raise exception 'opción inválida' using errcode = '22023';
  end if;
  select full_name into v_name from public.profiles where id = a.guard_id;
  select full_name into v_who from public.profiles where id = v_uid;
  v_name := coalesce(v_name, 'el guarda');

  if p_mode = 'uses' then
    if p_uses is null or p_uses < 1 or p_uses > 5 then
      raise exception 'elige de 1 a 5 veces' using errcode = '22023';
    end if;
    insert into public.phone_grants (company_id, guard_id, uses_total, uses_left, granted_by, alert_id)
    values (a.company_id, a.guard_id, p_uses, p_uses, v_uid, a.id);
    v_msg := 'Teléfono aprobado para ' || v_name || ': ' || p_uses || (case when p_uses = 1 then ' sola vez' else ' veces' end)
             || ' (vence en 48 h)';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_uses', a.guard_id::text || ':' || p_uses::text || ':alert ' || a.id::text);
  elsif p_mode = 'permanent' then
    select f.id into v_ph from public.company_phones f
     where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
     order by f.requested_at desc limit 1;
    if v_ph is null then
      raise exception 'este guarda aún no pidió registrar su teléfono: pídale que toque "Pedir registro" o use una cantidad de veces'
        using errcode = '22023';
    end if;
    update public.company_phones set status = 'approved', decided_by = v_uid, decided_at = now() where id = v_ph;
    v_msg := 'Teléfono de ' || v_name || ' aprobado para siempre';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_approved', v_ph::text || ':alert ' || a.id::text);
  else
    update public.company_phones set status = 'revoked', decided_by = v_uid, decided_at = now()
     where company_id = a.company_id and requested_by = a.guard_id and status = 'pending';
    v_msg := 'Teléfono de ' || v_name || ' rechazado';
    insert into public.audit_log (company_id, actor, action, detail)
    values (a.company_id, v_uid, 'phone_grant_rejected', a.guard_id::text || ':alert ' || a.id::text);
  end if;

  v_msg := v_msg || ' por ' || coalesce(v_who, 'administración') || coalesce(' · ' || v_note, '');
  perform public.case_close(a.id, 'justified', null, v_msg);
  return jsonb_build_object('ok', true, 'message', v_msg);
end $$;

create or replace function public.phone_grant_info(p_alert uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  a public.alerts%rowtype;
  v_name text;
  v_pending uuid;
begin
  select * into a from public.alerts where id = p_alert;
  if not found or not coalesce(private.is_admin_of(a.company_id), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select p.full_name into v_name from public.profiles p where p.id = a.guard_id;
  select f.id into v_pending from public.company_phones f
   where f.company_id = a.company_id and f.requested_by = a.guard_id and f.status = 'pending'
   order by f.requested_at desc limit 1;
  return jsonb_build_object(
    'applies', a.guard_id is not null and (private.alert_kind_card(a) ->> 'phone_grant')::boolean
               and coalesce(a.detail, '') like '%teléfono no registrado%',
    'guard_name', v_name,
    'has_pending_phone', v_pending is not null,
    'uses_left', coalesce((select sum(g.uses_left) from public.phone_grants g
                            where g.company_id = a.company_id and g.guard_id = a.guard_id and g.expires_at > now()), 0));
end $$;

create or replace function public.set_company_module(p_company uuid, p_module text, p_enabled boolean, p_expires_on date default NULL::date)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m public.modules%rowtype;
  v_note constant text := 'Módulo desactivado';
begin
  if private.user_role() is distinct from 'super_admin' then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into m from public.modules where key = p_module;
  if m.key is null then
    raise exception 'Ese módulo no existe.' using errcode = '22023';
  end if;
  if m.always_on then
    raise exception 'Ese módulo es parte del mínimo de seguridad y no se apaga.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.companies where id = p_company) then
    raise exception 'Esa empresa no existe.' using errcode = '22023';
  end if;

  insert into public.company_modules (company_id, module, enabled, updated_by, updated_at, expires_on)
  values (p_company, p_module, p_enabled, v_uid, now(), case when p_enabled then p_expires_on end)
  on conflict (company_id, module) do update
    set enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = now(), expires_on = excluded.expires_on;

  if not p_enabled and p_module <> 'ingresos' then
    if p_module = 'fotos' then
      update public.photo_tasks set status = 'cancelled', closed_at = now() where company_id = p_company and status = 'pending';
    elsif p_module = 'rondas' then
      update public.patrol_rounds set status = 'cancelled', closed_at = now() where company_id = p_company and status = 'pending';
    elsif p_module = 'monitoreo' then
      update public.monitor_gaps set ended_at = now() where company_id = p_company and ended_at is null;
    end if;
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
           case_note = v_note, closed_at = now(), closed_name = 'Sistema', closed_role = 'system',
           reviewed_at = coalesce(reviewed_at, now()), review_outcome = coalesce(review_outcome, 'justified')
     where company_id = p_company and case_state <> 'closed'
       and ((p_module = 'fotos' and source in ('photo', 'photo_gap'))
         or (p_module = 'rondas' and source = 'round')
         or (p_module = 'monitoreo' and source = 'other' and kind = 'sin_monitoreo'));
  end if;

  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, v_uid, case when p_enabled then 'module_on' else 'module_off' end,
          p_module || coalesce(' · hasta ' || p_expires_on::text, ''));
end $$;

create or replace function public.set_monitoring(p_company uuid, p_required boolean, p_presence_minutes integer default 20)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  perform private.module_require('monitoreo');
  if not coalesce(private.is_admin_of(p_company), false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  if p_presence_minutes not between 5 and 120 then
    raise exception 'minutos inválidos' using errcode = '22023';
  end if;
  update public.companies set monitoring_required = p_required, monitor_presence_minutes = p_presence_minutes
   where id = p_company;
  insert into public.audit_log (company_id, actor, action, detail)
  values (p_company, (select auth.uid()), 'monitoring_set', p_required::text || ' / ' || p_presence_minutes);

  -- Si ya no se exige monitoreo, lo que quedó abierto por no exigirlo se cierra con nota (no se borra nada).
  if not p_required then
    update public.monitor_gaps set ended_at = now() where company_id = p_company and ended_at is null;
    update public.alerts
       set case_state = 'closed', case_outcome = 'justified', review_pending = false, suggested_fault = null,
           case_note = 'La empresa dejó de exigir monitoreo 24/7.', closed_at = now(), closed_name = 'Sistema', closed_role = 'system',
           reviewed_at = coalesce(reviewed_at, now()), review_outcome = coalesce(review_outcome, 'justified')
     where company_id = p_company and case_state <> 'closed' and source = 'other' and kind = 'sin_monitoreo';
  end if;
end $$;

create or replace function public.shift_cover_arrive(p_shift uuid, p_lat double precision, p_lng double precision, p_accuracy_m real default NULL::real, p_is_mocked boolean default NULL::boolean, p_ticket text default NULL::text, p_entry jsonb default NULL::jsonb, p_clock jsonb default NULL::jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  sh public.shifts%rowtype;
  v_site public.sites%rowtype;
  cov public.shift_events%rowtype;
  v_name text;
  v_role text := private.alert_actor_role();
  v_dist real;
  v_radius int;
  v_inside boolean;
  -- La llave la tiene el servicio del teléfono, el que después dice si sigue ahí: con ella su silencio cuenta, y sin ella no se
  -- puede marcar sin ubicación (R17). El APK anterior no la manda (null): le vale solo con GPS adentro.
  v_no_gps boolean;
  v_entry text;            -- cómo entró con el QR de la entrada (null = aquí no aplica)
  v_tap timestamptz := (p_entry ->> 'at')::timestamptz;
  v_at timestamptz;
  v_sure boolean;          -- ¿esa hora es de fiar? (private.entry_at)
  v_eid uuid := coalesce((p_entry ->> 'id')::uuid, gen_random_uuid());
  v_photo text;
  v_scanned boolean;       -- marcó en la entrada (con el QR o con "No puedo leer el QR"): ese hecho se guarda aunque ya no cuente
  v_late text;             -- por qué ya no cuenta
  v_first uuid;            -- su cobertura, si había llegado antes de que mandaran a otro
  v_ask boolean := coalesce((p_entry ->> 'ask')::boolean, false);  -- la app pregunta primero: ¿basta el GPS o hay que escanear?
  v_app boolean := exists (select 1 from private.panic_tickets k where k.guard_id = v_uid and k.issued_at > now() - interval '30 days'
                              and k.token_hash = encode(extensions.digest(coalesce(p_ticket, ''), 'sha256'), 'hex'));
  v_key_msg constant text := 'La llegada no se marcó: no se pudo comprobar este teléfono. Revise su conexión y toque otra vez.';
begin
  select * into sh from public.shifts where id = p_shift;
  select * into v_site from public.sites where id = sh.site_id;
  if sh.id is null or v_site.id is null then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  -- A quien nunca mandaron a este turno se le contesta sin hacer esperar a nadie.
  if not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
    raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
  end if;
  -- (PR 213) El candado del sitio ANTES de leer quién cubre: todo lo que se decide abajo (¿sigue yendo esta persona?, ¿la
  -- cambiaron?, ¿ya terminó?) se decide con él en la mano.
  perform private.cover_arrive_lock(v_uid, p_shift);
  select e.* into cov from public.shift_events e
   where e.event = 'covered' and e.shift_id = p_shift order by e.happened_at desc limit 1;
  -- El mismo envío otra vez (se cortó la señal antes de la respuesta): ya está anotado, solo falta su foto.
  if exists (select 1 from private.site_entry_scans x where x.id = v_eid and x.user_id = v_uid) then
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', (select x.photo_path from private.site_entry_scans x where x.id = v_eid));
  end if;
  -- Mandó una llave que ya no vale (venció o es de otra vez): que pida otra, antes de decidir si su llegada cuenta. Sin llave nadie notaría que
  -- el teléfono calló, y por eso no puede ganarle a quien mandaron después (R18).
  if p_ticket is not null and not v_app and private.cover_arrival_due(v_uid, p_shift) then
    return jsonb_build_object('ok', false, 'need_key', true, 'message', v_key_msg);
  end if;
  select t.at, t.sure into v_at, v_sure
    from private.entry_at(v_tap, p_clock, (select max(e.happened_at) from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid)) t;
  v_scanned := p_entry is not null and not v_ask and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false)
               and private.entry_mode(v_site.id, p_entry, v_at) in ('qr', 'no_qr');
  v_photo := case when coalesce((p_entry ->> 'photo')::boolean, false) then v_site.company_id::text || '/' || v_site.id::text || '/' || v_eid::text || '.jpg' end;

  -- Sin la llave del teléfono nadie sabría si se va (R17), y con una hora que no se puede comprobar no se sabe quién llegó primero.
  if v_scanned and v_app and v_sure and cov.covered_by is distinct from v_uid then
    v_first := private.cover_was_first(v_uid, p_shift, v_at);
  end if;

  -- Escaneó sin internet y, antes de que entrara el aviso, mandaron a otro, la cobertura terminó o cancelaron el turno.
  if v_first is not null then
    null;  -- ya estaba ahí: sigue cubriendo
  elsif cov.covered_by is distinct from v_uid or exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id) then
    if not v_scanned or not exists (select 1 from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift and e.covered_by = v_uid) then
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '42501';
    end if;
    v_late := case when sh.cancelled then 'el turno ya estaba cancelado'
                   when cov.covered_by <> v_uid and not exists (select 1 from public.shift_events x where x.event = 'cover_ended' and x.ref_id = cov.id)
                     then 'ya cubría ' || coalesce(cov.covered_by_name, 'otra persona')
                   else 'la cobertura ya había terminado' end;
  elsif exists (select 1 from public.shift_events e where e.event = 'cover_arrived' and e.ref_id = cov.id) then
    -- El GPS lo marcó antes de que entrara el escaneo: la hora en que escaneó también se guarda.
    if v_scanned then
      perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure);
    end if;
    return jsonb_build_object('ok', true, 'already', true, 'photo_path', case when v_scanned then v_photo end);
  elsif sh.cancelled then
    if not v_scanned then
      raise exception '%', private.cover_not_yours(v_uid, p_shift) using errcode = '22023';
    end if;
    -- No cuenta aunque haya escaneado antes de la cancelación (Isaac, 22 dic): queda anotada con su hora.
    v_late := 'el turno ya estaba cancelado';
  elsif v_scanned and p_ticket is not null and not v_app then
    v_late := 'el turno había terminado hace más de un día';
  end if;
  if v_late is not null then
    select full_name into v_name from public.profiles where id = v_uid;
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', private.entry_mode(v_site.id, p_entry, v_at), v_at, v_photo, p_entry, v_tap, v_sure, v_late);
    insert into public.alert_messages (company_id, alert_id, site_id, author_name, author_role, kind, body)
    select a.company_id, a.id, a.site_id, 'Sistema', 'system', 'timeline',
           coalesce(v_name, 'Quien cubría') || ' marcó su llegada en la entrada a las ' || private.hora(v_site.company_id, v_at)
           || '. Su aviso entró a las ' || private.hora(v_site.company_id, now()) || ', cuando ' || v_late || '.'
      from public.alerts a
     where a.case_state <> 'closed' and (a.shift_id = p_shift and a.kind = 'quien_cubria_no_llego'
           or a.cover_event in (select e.id from public.shift_events e where e.event = 'covered' and e.shift_id = p_shift));
    return jsonb_build_object('ok', true, 'late', true, 'photo_path', v_photo,
      'message', 'Su llegada de las ' || private.hora(v_site.company_id, v_at) || ' quedó registrada para la administración, pero ' || v_late || ': usted no está cubriendo el puesto. ' || private.cover_what_now(v_uid, not v_site.active));
  end if;
  select full_name into v_name from public.profiles where id = v_uid;
  v_radius := coalesce(v_site.radius_m, 100);
  v_dist := private.photo_distance(p_lat, p_lng, v_site.lat, v_site.lng);

  -- El turno terminó hace más de un día: ya no se le da otra llave (arriba), y sin ella no se marca.
  if p_ticket is not null and not v_app then
    return jsonb_build_object('ok', false, 'message', v_key_msg);
  end if;
  v_no_gps := private.site_without_gps(v_site.id);
  v_inside := private.site_fix_inside(v_site.id, v_dist, p_accuracy_m, p_is_mocked);
  if v_inside is null and private.site_uses_entry_qr(v_site.id) then
    if v_ask and v_app and not coalesce(p_is_mocked, false) then
      return jsonb_build_object('ok', false, 'need_qr', true,
        'h', (select md5(q.code) from private.site_entry_qr q where q.site_id = v_site.id and q.replaced_at is null));
    end if;
    v_entry := private.entry_mode(v_site.id, p_entry, v_at);
    if v_entry = 'bad' then
      perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid, 'Escaneó un QR que no es el de la entrada: no se aceptó.',
        null, null, null, null, v_name, v_role, null, cov.id);
      return jsonb_build_object('ok', false, 'bad_qr', true, 'message', 'Este QR no es el de la entrada de este sitio.');
    end if;
  end if;

  if v_no_gps and v_app and v_inside is null and not coalesce(p_is_mocked, false) and not coalesce((p_entry ->> 'mocked')::boolean, false) then
    v_dist := null;  -- marcó con el QR o con el botón: no hay una ubicación que lo pruebe
  elsif v_inside is null then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada ' || case when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'con una ubicación falsa' when v_no_gps then 'fuera de la app del teléfono' else 'sin GPS' end || ': no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'message', case
      when p_is_mocked or (p_entry ->> 'mocked')::boolean then 'Su teléfono está dando una ubicación falsa. Quite la app que la cambia e intente de nuevo.'
      when v_no_gps then 'Este sitio trabaja sin GPS: marque la llegada desde la app del teléfono.'
      else 'La llegada no se marcó: su teléfono no logra ubicarlo y este sitio exige GPS. Encienda la ubicación, salga a cielo abierto y toque otra vez. Si ya está en el puesto y sigue fallando, llame a la administración.' end);
  elsif not v_inside then
    perform private.shift_apply(p_shift, 'cover_arrival_failed', 'app', now(), v_uid,
      'Intentó marcar llegada a ' || round(v_dist) || ' m del sitio (radio ' || v_radius || ' m): no se aceptó.',
      null, null, null, null, v_name, v_role, null, cov.id);
    return jsonb_build_object('ok', false, 'distance_m', round(v_dist), 'radius_m', v_radius,
      'message', 'Está a ' || round(v_dist) || ' m del sitio. Debe estar a menos de ' || v_radius || ' m para marcar llegada.');
  end if;

  if v_first is not null then
    -- Desde aquí la llegada ya vale: lo que se comprueba arriba (llave, ubicación, QR) es igual para todos.
    v_first := private.cover_keep(v_first, cov.id, v_at);
    select * into cov from public.shift_events where id = v_first;
    cov.happened_at := v_at;  -- esa fila nace ahora; la llegada es la del escaneo
  end if;
  if not private.cover_arrive_do(v_uid, p_shift, cov.id, v_dist, false, v_app,
                                 case when p_entry ? 'at' then greatest(v_at, cov.happened_at) else now() end, v_entry) then
    return jsonb_build_object('ok', true, 'already', true);
  end if;
  if v_entry is not null then
    perform private.entry_scan_add(v_eid, v_uid, v_site.id, p_shift, 'cover', v_entry, greatest(v_at, cov.happened_at), v_photo, p_entry, v_tap, v_sure);
  end if;
  return jsonb_build_object('ok', true, 'distance_m', round(v_dist), 'at', now(),
    'photo_path', case when v_entry is not null then v_photo end);
end $$;

create or replace function public.supervisor_file(p_supervisor uuid, p_days integer default 30)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_company uuid := coalesce(private.monitor_company(), (select p.company_id from public.profiles p where p.id = v_uid));
  s public.profiles%rowtype;
  v_from timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days, 30), 180)));
  v_limit int;
  r jsonb;
begin
  if v_company is null or not coalesce(private.is_admin_of(v_company) or private.monitor_company() = v_company, false) then
    raise exception 'no autorizado' using errcode = '42501';
  end if;
  select * into s from public.profiles where id = p_supervisor and company_id = v_company and role::text = 'supervisor';
  if not found then
    raise exception 'supervisor no encontrado' using errcode = '22023';
  end if;
  select supervisor_idle_minutes into v_limit from public.companies where id = v_company;
  with mine as (
    select a.* from public.alerts a
     where a.company_id = v_company and a.site_id is not null and a.created_at >= v_from
       and a.severity in ('red', 'orange') and a.source <> 'panic'
       and a.kind <> 'supervisor_sin_actividad'
       and exists (select 1 from public.supervisor_sites ss where ss.supervisor_id = s.id and ss.site_id = a.site_id)
  )
  select jsonb_build_object(
    'id', s.id, 'name', s.full_name, 'phone', s.phone, 'days', greatest(1, least(coalesce(p_days, 30), 180)),
    'sites', coalesce((select jsonb_agg(st.name order by st.name) from public.supervisor_sites ss
                        join public.sites st on st.id = ss.site_id and st.active where ss.supervisor_id = s.id), '[]'::jsonb),
    'last_activity_at', private.supervisor_last_activity(s.id),
    'on_duty_sites', private.supervisor_sites_on_duty(s.id),
    'idle_limit', v_limit,
    'total', (select count(*) from mine),
    'answered_by_him', (select count(*) from mine where first_response_by = s.id),
    'answered_by_others', (select count(*) from mine where first_response_at is not null and first_response_by is distinct from s.id),
    'unanswered_now', (select count(*) from mine where first_response_at is null and resolved_at is null and reviewed_at is null),
    'escalated', (select count(*) from mine where escalated_auto),
    'closed_by_him', (select count(*) from mine where closed_by = s.id),
    'avg_response_min', (select round(avg(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'max_response_min', (select round(max(extract(epoch from first_response_at - created_at) / 60.0)::numeric, 1)
                           from mine where first_response_by = s.id),
    'pending', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'severity', m.severity, 'created_at', m.created_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'minutes', floor(extract(epoch from now() - m.created_at) / 60)::int,
                  'escalated', m.escalated_auto) order by m.created_at)
                  from (select * from mine where first_response_at is null and resolved_at is null and reviewed_at is null
                         order by created_at limit 20) m), '[]'::jsonb),
    'escalated_list', coalesce((select jsonb_agg(jsonb_build_object(
                  'id', m.id, 'title', m.title, 'created_at', m.created_at, 'escalated_at', m.escalated_at,
                  'site', (select name from public.sites where id = m.site_id),
                  'waited_min', floor(extract(epoch from m.escalated_at - m.created_at) / 60)::int) order by m.created_at desc)
                  from (select * from mine where escalated_auto order by created_at desc limit 10) m), '[]'::jsonb))
    into r;
  return r;
end $$;

-- ───────────────────────── 6. Las alertas ya guardadas ─────────────────────────
-- >>> LLENADO (supabase/tests/hecho_de_la_alerta.sql corre este mismo pedazo, hasta "<<< LLENADO")
-- Desde aquí la tabla está ocupada hasta que la migración termina. Se espera 2 segundos por ella; si no se puede, se suelta la fila,
-- se dejan 3 segundos para que entre lo que estaba esperando (un pánico, por ejemplo) y se vuelve a intentar, hasta 10 veces.
do $$
declare
  v_antes text := current_setting('lock_timeout');
begin
  perform set_config('lock_timeout', '2s', true);
  for i in 1..10 loop
    begin
      lock table public.alerts in access exclusive mode;
      perform set_config('lock_timeout', v_antes, true);
      return;
    exception when lock_not_available then
      raise notice 'La tabla de alertas está ocupada: intento % de 10', i;
    end;
    if i < 10 then perform pg_sleep(3); end if;
  end loop;
  raise exception 'La tabla de alertas siguió ocupada después de 10 intentos: no se cambió nada. Vuelva a publicar.' using errcode = '55P03';
end $$;

-- Se llena reescribiendo la columna y no con un "update": así no se dispara ningún aviso ni historial, y los teléfonos abiertos no
-- reciben un cambio por cada alerta. El título se compara entero, salvo en los que llevan algo al final (el puesto, el punto, un
-- nombre, los minutos). El que no se reconoce no se adivina: queda como viejo de su procedencia, con la regla que hoy le toca.
alter table public.alerts add column kind text;
alter table public.alerts alter column kind type text using coalesce(
  case
    when source = 'panic' then 'panic'
    when source in ('relief', 'late_start') then case
      when title = 'Puesto sin guarda' then 'puesto_sin_guarda'
      when title like 'El puesto sigue sin guarda%' then 'puesto_sigue_sin_guarda'
      when title like 'El relevo no llegó (30 min)%' then 'relevo_sigue_sin_llegar'
      when title = 'El relevo no llegó (1 hora sin decisión)' then 'relevo_sin_decision'
      when title = 'El relevo no llegó' then 'relevo_no_llego'
      when title = 'El guarda no ha iniciado su turno' then 'no_inicio_turno'
      when title = 'No entregó el puesto' then 'puesto_no_entregado'
      when title = 'Falta un guarda en el puesto' then 'puesto_incompleto'
      end
    when source = 'handover' then case
      when title like 'Arma sin licencia vigente%' then 'arma_sin_licencia'
      when title like 'El relevo no cuadra%' then 'relevo_no_cuadra'
      when title like 'Relevo sin entrega%' then 'relevo_sin_entrega'
      when title like 'Entrega con novedades%' then 'entrega_con_novedades'
      when title like 'Inventario con novedades%' then 'inventario_con_novedades'
      when title like 'Recepción con novedades%' then 'recepcion_con_novedades'
      end
    when source = 'presence' then case
      when title = 'Sin señales del guarda' then 'sin_senales'
      when title = 'Guarda fuera del puesto' then 'fuera_del_puesto'
      when title = 'Guarda sin ubicación' then 'sin_ubicacion'
      end
    when source = 'photo' then case
      when title like 'Foto pedida%' then 'foto_pedida'
      when title like 'El guarda no pudo tomar la foto%' then 'foto_no_tomada'
      when title like 'Solicitud de foto sin respuesta%' then 'foto_sin_respuesta'
      when title = 'Solicitud de foto no atendida' then 'foto_no_atendida'
      when title = 'Reporte con foto no enviado' then 'foto_no_enviada'
      when title = 'No pudo salir a tomar la foto' then 'foto_no_pudo_salir'
      when title = 'Foto tomada fuera del sitio' then 'foto_fuera_del_sitio'
      end
    when source = 'photo_gap' then case
      when title in ('Sitio sin reporte con foto', 'Sitio sin reporte con foto (el doble del máximo)') then 'sitio_sin_foto'
      end
    when source = 'verification' then case
      when title like 'Inicio de turno fuera del perímetro%' then 'inicio_fuera_del_sitio'
      when title like 'Inicio de turno sin ubicación (%' then 'inicio_sin_ubicacion'
      when title like 'Inicio de turno%' then 'verificacion_inicio'
      when title like 'Re-verificación%' then 'verificacion_de_nuevo'
      end
    when source = 'round' then case
      when title like 'Ronda no hecha%' then 'ronda_no_hecha'
      when title like 'Ronda incompleta%' then 'ronda_incompleta'
      when title like 'Rondas no hechas%' then 'rondas_no_hechas'
      when title like 'Dos rondas seguidas sin hacer%' then 'rondas_seguidas'
      when title like 'Rondas seguidas sin hacer%' then 'rondas_seguidas'
      when title = 'Ronda escaneada fuera del sitio' then 'ronda_fuera_del_sitio'
      when title = 'Escaneo de ronda con hora por revisar' then 'ronda_hora_por_revisar'
      when title = 'Ronda escaneada con ubicación falsa' then 'ronda_ubicacion_falsa'
      when title = 'Escaneo de ronda con ubicación imprecisa' then 'ronda_ubicacion_imprecisa'
      when title = 'Escaneo de ronda sin ubicación' then 'ronda_sin_ubicacion'
      end
    when source = 'curfew' then case
      when title = 'Trabajador dentro después del cierre' then 'trabajador_tras_el_cierre'
      end
    when source = 'overstay' then case
      when title = 'No ha salido a su hora' then 'no_salio_a_su_hora'
      end
    when source = 'works' then case
      when title = 'Permiso de obra por aprobar' then 'permiso_obra'
      end
    when source = 'other' then case
      when title = 'Dijo que cubría y no ha llegado' then 'quien_cubria_no_llego'
      when title = 'Guarda en otro teléfono' then 'otro_telefono'
      when title = 'Guarda siguió el turno en otro teléfono' then 'siguio_en_otro_telefono'
      when title = 'Teléfono del guarda se reinició' then 'telefono_se_reinicio'
      when title = 'Sin señales · teléfono' then 'app_dormida'
      when title = 'Teléfono sin permiso «No molestar»' then 'telefono_no_molestar'
      when title like 'Registro no aceptado%' then 'registro_no_aceptado'
      when title like 'Teléfono no registrado:%' then 'telefono_no_registrado'
      when title like 'No se guardó:%' then 'registro_no_guardado'
      when title like 'Todavía no se guarda:%' then 'registro_reintentando'
      when title like 'Incidente reportado%' then 'incidente'
      when title like 'Parte del incidente%' then 'incidente'
      when title like 'Informe del guarda%' then 'informe_del_guarda'
      when title = 'Novedad convertida en incidente' then 'novedad_a_incidente'
      when title like 'Supervisor sin actividad%' then 'supervisor_sin_actividad'
      when title = 'Sin monitoreo' then 'sin_monitoreo'
      when title = 'Sitio sin números de emergencia' then 'sitio_sin_emergencia'
      when title = 'Puesto sin turno programado' then 'puesto_sin_turno'
      when title = 'Ubicación imprecisa' then 'ubicacion_imprecisa'
      when title = 'Ubicación falsa detectada' then 'ubicacion_falsa'
      when title like 'Ingreso sin % (excepción)' then 'ingreso_con_excepcion'
      when title = 'La llegada no cuadra' then 'llegada_no_cuadra'
      when title = 'Llegó sin leer el QR' then 'llego_sin_qr'
      when title = 'Justificaciones repetidas' then 'justificaciones_repetidas'
      end
  end,
  case source
    when 'presence' then 'vieja_presencia' when 'relief' then 'viejo_relevo' when 'late_start' then 'viejo_inicio'
    when 'handover' then 'vieja_entrega' when 'photo' then 'vieja_foto' when 'verification' then 'vieja_verificacion'
    when 'works' then 'vieja_obra' else 'otro' end);

-- La comparación: a cada alerta, abierta o cerrada, las mismas preguntas con el título y con el dato. Las que ya tienen función se
-- le hacen a la función de siempre, que todavía mira el título. Una respuesta distinta detiene la migración entera, salvo la de la
-- regla en los seis cruces del diseño: un caso de una procedencia que tomó el título de la otra.
do $$
declare
  r record;
  v_n int;
  v_viejas text;
begin
  for r in
    select a.id, a.source, a.title, q.pregunta, q.con_titulo, q.con_dato
      from public.alerts a left join private.alert_kinds k on k.kind = a.kind
      cross join lateral (values
        ('con qué regla va', private.alert_kind(a), k.rule),
        ('dice que el puesto está vacío', private.case_post_empty(a)::text, k.post_empty::text),
        ('le falta un guarda', private.case_needs_guard(a)::text, k.needs_guard::text),
        ('avisa una sola vez', private.alert_once(a)::text, k.once::text),
        ('se resuelve aprobando el teléfono', (a.source = 'other' and (a.title like 'Teléfono no registrado:%'
          or a.title like 'No se guardó:%' or a.title like 'Registro no aceptado%'))::text, k.phone_grant::text),
        ('se puede decir "voy"', (a.source <> 'panic' and a.title not like 'Supervisor sin actividad%' and a.title not like 'Sin monitoreo%'
          and a.title not like 'Sitio sin números%' and a.title <> 'Dijo que cubría y no ha llegado')::text, k.on_way::text),
        ('Puesto sin guarda', (a.title = 'Puesto sin guarda')::text, (a.kind = 'puesto_sin_guarda')::text),
        ('Falta un guarda en el puesto', (a.title = 'Falta un guarda en el puesto')::text, (a.kind = 'puesto_incompleto')::text),
        ('No entregó el puesto', (a.title = 'No entregó el puesto')::text, (a.kind = 'puesto_no_entregado')::text),
        ('Dijo que cubría y no ha llegado', (a.title = 'Dijo que cubría y no ha llegado')::text, (a.kind = 'quien_cubria_no_llego')::text),
        ('Supervisor sin actividad', (a.title like 'Supervisor sin actividad%')::text, (a.kind = 'supervisor_sin_actividad')::text),
        ('Sin monitoreo', (a.source = 'other' and a.title = 'Sin monitoreo')::text, (a.kind = 'sin_monitoreo')::text),
        ('Sitio sin números de emergencia', (a.source = 'other' and a.title = 'Sitio sin números de emergencia')::text, (a.kind = 'sitio_sin_emergencia')::text),
        ('Puesto sin turno programado', (a.source = 'other' and a.title = 'Puesto sin turno programado')::text, (a.kind = 'puesto_sin_turno')::text),
        ('Llegó sin leer el QR', (a.source = 'other' and a.title = 'Llegó sin leer el QR')::text, (a.kind = 'llego_sin_qr')::text),
        ('Llegó sin leer el QR o la llegada no cuadra', (a.source = 'other' and a.title in ('Llegó sin leer el QR','La llegada no cuadra'))::text, (a.kind in ('llego_sin_qr','llegada_no_cuadra'))::text),
        ('Ubicación imprecisa', (a.source = 'other' and a.title = 'Ubicación imprecisa')::text, (a.kind = 'ubicacion_imprecisa')::text),
        ('Teléfono sin permiso «No molestar»', (a.source = 'other' and a.title = 'Teléfono sin permiso «No molestar»')::text, (a.kind = 'telefono_no_molestar')::text),
        ('Sin señales del guarda', (a.source = 'presence' and a.title = 'Sin señales del guarda')::text, (a.kind = 'sin_senales')::text),
        ('Sin señales, por el comienzo', (a.source = 'presence' and a.title like 'Sin señales%')::text, (a.kind = 'sin_senales')::text),
        ('Guarda fuera del puesto', (a.source = 'presence' and a.title = 'Guarda fuera del puesto')::text, (a.kind = 'fuera_del_puesto')::text),
        ('Guarda sin ubicación', (a.source = 'presence' and a.title = 'Guarda sin ubicación')::text, (a.kind = 'sin_ubicacion')::text),
        ('Ronda escaneada fuera del sitio', (a.source = 'round' and a.title = 'Ronda escaneada fuera del sitio')::text, (a.kind = 'ronda_fuera_del_sitio')::text),
        ('Escaneo de ronda sin ubicación', (a.source = 'round' and a.title = 'Escaneo de ronda sin ubicación')::text, (a.kind = 'ronda_sin_ubicacion')::text)
      ) q(pregunta, con_titulo, con_dato)
     where q.con_titulo is distinct from q.con_dato
       and not (q.pregunta = 'con qué regla va' and (
            (a.source, a.title, q.con_titulo, q.con_dato) in (
              ('late_start', 'Puesto sin guarda', 'no_inicio_turno', 'puesto_sin_guarda'),
              ('late_start', 'El relevo no llegó', 'no_inicio_turno', 'relevo_no_llego'),
              ('late_start', 'El relevo no llegó (1 hora sin decisión)', 'no_inicio_turno', 'relevo_no_llego'),
              ('late_start', 'No entregó el puesto', 'no_inicio_turno', 'puesto_no_entregado'),
              ('relief', 'El puesto sigue sin guarda (30 min)', 'relevo_no_llego', 'puesto_sigue_sin_guarda'))
            or a.source = 'relief' and a.title like 'El relevo no llegó (30 min): %'
               and q.con_titulo = 'relevo_no_llego' and q.con_dato = 'puesto_sigue_sin_guarda'))
     order by a.created_at, a.id limit 1
  loop
    raise exception 'No se cambió nada: la alerta % (%) contesta distinto a "%": hoy %, con el dato %', r.id, r.source, r.pregunta,
      coalesce(r.con_titulo, 'nada'), coalesce(r.con_dato, 'nada');
  end loop;
  select count(*) into v_n from public.alerts;
  select string_agg(x.source || ' ' || x.n, ', ' order by x.source) into v_viejas
    from (select a.source, count(*) as n from public.alerts a join private.alert_kinds k on k.kind = a.kind where k.saved_only group by 1) x;
  raise notice 'Alertas con su hecho: %. Con un título que no se reconoce: %', v_n, coalesce(v_viejas, 'ninguna');
end $$;

alter table public.alerts alter column kind set not null;
alter table public.alerts add constraint alerts_kind_fkey foreign key (kind) references private.alert_kinds (kind);
-- <<< LLENADO
comment on column public.alerts.kind is 'Qué pasó (private.alert_kinds). Lo decide el sistema con esto, nunca con el título. Lo escriben solo private.alert_open y private.alert_fact.';

-- ───────────────────────── 7. Las preguntas se contestan con el dato ─────────────────────────
-- Pasan de "immutable" a "stable" porque ahora leen una tabla. Ningún índice, restricción ni política depende de ellas.
create or replace function private.alert_kind(a public.alerts)
returns text
language sql stable set search_path = ''
as $$ select k.rule from private.alert_kinds k where k.kind = a.kind $$;

create or replace function private.case_post_empty(a public.alerts)
returns boolean
language sql stable security definer set search_path = ''
as $$ select k.post_empty from private.alert_kinds k where k.kind = a.kind $$;

create or replace function private.case_needs_guard(a public.alerts)
returns boolean
language sql stable security definer set search_path = ''
as $$ select k.needs_guard from private.alert_kinds k where k.kind = a.kind $$;

create or replace function private.entry_alert(a public.alerts)
returns boolean
language sql stable set search_path = ''
as $$ select a.kind in ('llego_sin_qr', 'llegada_no_cuadra') $$;

create or replace function private.alert_once(a public.alerts)
returns boolean
language sql stable set search_path = ''
as $$ select k.once from private.alert_kinds k where k.kind = a.kind $$;

create or replace function private.attend_applies(a public.alerts)
returns boolean
language sql stable set search_path = ''
as $$
  select a.site_id is not null and a.cover_event is null and a.resolved_at is null and a.case_state <> 'closed'
     and (select k.on_way from private.alert_kinds k where k.kind = a.kind)
$$;

-- Lo que la pantalla necesita saber del hecho, para que no lo averigüe por el título ni repita la tabla. Corre con el permiso de la
-- base porque nadie con sesión puede leer private.alert_kinds; recibe una alerta que esa persona ya pudo leer.
--   needs_cover: se ofrece cubrir. De inicio de turno, siempre; del relevo, si le falta un guarda. Con sitio.
--   phone_grant: se resuelve aprobando el teléfono.
create function private.alert_kind_card(a public.alerts)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select jsonb_build_object('kind', a.kind,
    'needs_cover', a.site_id is not null and (a.source = 'late_start' or a.source = 'relief' and k.needs_guard),
    'phone_grant', k.phone_grant)
    from private.alert_kinds k where k.kind = a.kind
$$;
revoke all on function private.alert_kind_card(public.alerts) from public, anon;
grant execute on function private.alert_kind_card(public.alerts) to authenticated;

create or replace function public.alert_card(a public.alerts)
returns jsonb
language plpgsql stable set search_path = ''
as $$
declare
  v_motor boolean := private.new_alert_engine(a.company_id);
  v_closed boolean := a.case_state = 'closed';
  v_group text;
  v_post text;
  v_rings boolean;
begin
  if not v_closed then
    v_group := private.alert_group(a);
    if v_group is not null and a.post_id is not null and a.source in ('relief', 'late_start') then
      select private.alert_post_name(x.id) into v_post from public.alerts x where x.id = a.id;
    end if;
    -- Solo importa cuando ya subió: al supervisor y a monitoreo les sigue sonando, así que la siguen viendo roja. Un pánico
    -- sin atender nunca se les pone gris (su alarma la lleva panic_events).
    if v_motor and a.case_state = 'escalated' then
      v_rings := private.alarm_repeats(a) or (a.source = 'panic' and v_group = 'actuar_ya');
    end if;
  end if;
  return jsonb_build_object(
    'group', case when v_motor then v_group end,
    'color', case when v_motor then private.alert_group_color(v_group, v_closed) end,
    'post', v_post,
    'rings', coalesce(v_rings, false))
    || private.alert_kind_card(a);
end $$;

create or replace function private.cover_allowed(p_site uuid, p_post uuid, p_guard uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from private.cover_alerts(p_site, p_post, p_guard))
      or exists (select 1 from public.alerts a where a.site_id = p_site and a.source = 'relief' and private.relief_case_open(a)
                    and (a.post_id = p_post and a.kind = 'puesto_incompleto' or p_post is null and private.case_needs_guard(a)))
      or exists (select 1 from public.shift_coverages c where c.post_id = p_post and c.ended_at is null)
      or exists (select 1 from private.post_cover(p_post))
$$;
