-- Una regla, un dueño (docs/contrato-y-revision.md §7, CLAUDE.md "contrato primero"): falla si una función del esquema
-- public o private reescribe por su cuenta una regla que ya tiene función dueña. Modelo: una_sola_regla_de_hora.sql.
-- Se mira el CÓDIGO de las funciones tal como quedan tras TODAS las migraciones (no el historial de archivos).
--
-- Reglas vigiladas y su dueña:
--   R1 Quién está en cada puesto: se GUARDA en public.post_stays. Solo private.post_enter abre una estadía y solo private.post_leave
--      la cierra. Quién cuenta como presente lo contesta private.post_guards(puesto). Leer la tabla directo, o las actas
--      (post_handovers), solo lo hacen las funciones de cada lista, que no vuelven a deducir quién está. post_holder_ends es
--      historial: nadie la nombra. Una función nueva que lo decida por su cuenta falla; una lista con nombres de más, también.
--   R2 Cola de avisos al teléfono: dueña private.push_enqueue. Solo ella inserta en push_outbox (dedupe, vencimiento,
--      teléfono del puesto). Nadie más, nunca.
--   R3 Título "Sin señales...": la dueña de los textos y tiempos es private.presence_limits; private.alert_kind lo clasifica y
--      private.patrol_tick lo lee. Una función nueva que escriba ese título entre comillas falla: para un aviso nuevo de
--      esta familia se agrega a la lista a propósito y se dice en el PR por qué no cabe en presence_limits.
--   R4 Crear un pánico: dueña private.panic_create. Solo ella inserta en panic_events (idempotente por id, rechazo de cuenta
--      desactivada, alerta y bitácora). Las puertas (trigger_panic, panic_lane, trigger_panic_ticket) la llaman.
--   R5 A quién va el SMS de respaldo del pánico: dueña private.panic_sms_chain (la misma gente que suena al reabrir).
--      Quien arme la lista con su 'wave' sin llamarla falla. Deuda conocida: public.guard_context todavía arma su
--      `sms_contacts` (solo supervisores y administración); la app ya no lo lee (PR 4 del plan). Solo se achica.
--   R6 "La causa terminó" (la alerta se resolvió sola y por eso la escalera está congelada): la anota private.alert_cause_end,
--      la deshacen private.alert_cause_resume / private.alert_cause_thaw y la LEE solo private.alert_cause_over. Nadie más
--      nombra las columnas alerts.cause_hold / cause_ended_at; la escalera y el estado le preguntan a la dueña.
--   R7 "¿Desde cuándo vale una llegada a un turno?" (2 h antes): dueña private.arrival_from. Nadie más pone en una misma
--      condición el inicio de un turno y 2 horas, se escriba como se escriba (pg_temp.copia_ventana). Excepción: la pausa entre los dos
--      turnos de un turno doble (R16), otra regla. No ve: las 2 h guardadas antes en una variable, ni lo que calcule la app en lib/.
--   R9 "¿Quiénes van en camino a este puesto?", "si mando a alguien, ¿a quién le quito el lugar?" (nadie mientras quede
--      cupo, R6) y "¿quién puede mandar a cubrir / cambiar a quien va?" (23 dic): dueñas private.post_on_way,
--      private.cover_to_replace, private.cover_sender y private.cover_can_replace. Quien guarda (shift_cover_do y, por el
--      puesto, site_cover_open) pregunta a la segunda antes de anotar a nadie; las listas (site_cover_options, site_cover_shifts, relief_status) dicen quién va con
--      private.post_on_way_json; y todo lo que deja cubrir o listar a quién mandar pregunta a cover_sender. Nadie más escribe
--      el código del rechazo (CV001) ni decide por su cuenta que monitoreo puede mandar.
--   R10 "¿Qué dice la alerta del puesto sobre quién va en camino?" (23 dic, 5.ª vuelta del PR 213): dueña
--      private.cover_alert_sync, que lee de private.post_on_way. La persona anotada en la alerta es solo lo que se muestra.
--      La llaman "No puedo llegar" y private.cover_alert_tick, que corre dentro del reloj de llegadas (tarea 'cover-arrival'): un solo reloj. Solo ella y el reloj de
--      llegadas devuelven a rojo una alerta que estaba "en camino". Todo lo que cambia quién va toma el mismo candado,
--      en el mismo orden (private.cover_lock). La llegada tiene una sola dueña (private.cover_arrived_apply).
--   R8 "¿Se puede cubrir ESTE TURNO ahora?" (corre, su estado lo admite y a su puesto le falta gente): dueña
--      private.shift_cover_refusal. Nadie más escribe la lista de estados que admiten cubrir, ni los textos del rechazo, ni le
--      pasa un turno a private.cover_allowed (que es la dueña de la pregunta por PUESTO). Los seis que antes tenían su copia
--      (quien guarda, la lista, el tablero, los contactos de la alerta, shift_apply y relief_decide) le preguntan. Tampoco decide
--      nadie por el estado del turno, por su cuenta, que lo cubre (shift_state ... then perform private.shift_cover_do). No ve lo que calcule la app.
--   R11 "Puesto sin guarda" (R19: un puesto vacío siempre tiene su roja, una sola): la abre y la repite private.post_empty_check, que
--      le pregunta a private.post_empty si está vacío y desde cuándo. private.duty_end la abre al instante cuando la administración
--      cierra un turno. Nadie más inserta ese título.
-- Para pasar: llame a la dueña. Si de verdad hay que sumar una excepción, se escribe en las listas de abajo, a la vista del revisor.
-- Se deshace sola (INFORME). Esperado: todo "ok".
create function pg_temp.t(r text, nombre text, cond boolean) returns text language sql as $f$
  select r || E'\n' || nombre || ': ' || case when coalesce(cond, false) then 'ok' else 'FALLA' end $f$;

-- Funciones de public y private cuyo código cumple el patrón, menos las permitidas.
create function pg_temp.usan(patron text, permitidas text[]) returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~ patron
     and (n.nspname || '.' || p.proname) <> all (permitidas) $f$;
-- Funciones de la lista que EXISTEN y ya no cumplen el patrón (la lista tiene que achicarse). Las que aún no existen se toleran
-- (una excepción puede entrar a la lista antes que su función, p. ej. la del PR 184).
create function pg_temp.sobran(patron text, lista text[]) returns text language sql as $f$
  select string_agg(x, ', ' order by x) from unnest(lista) x
   where exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = x)
     and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname || '.' || p.proname = x and p.prosrc ~ patron) $f$;

-- R7: ¿alguna condición de este código junta el inicio de un turno con 2 horas? Quita comentarios, parte el código en condiciones
-- (sin romper "between X and Y") y busca las dos cosas en la misma. Así no importa el orden ni cómo se escriban las 2 horas.
create function pg_temp.copia_ventana(codigo text) returns boolean language sql as $f$
  select coalesce(bool_or(c ~ '\m(\w+_)?starts?(_at)?\M|\mp_from\M|\mscheduled\M'
                      and c ~ '''\s*(0?2\s*(hours?|hrs?|h)|120\s*(minutes?|mins?|m)|7200\s*(seconds?|secs?|s)?|0?2:00(:00)?|pt2h)\s*''|hours\s*=>\s*2\M|mins\s*=>\s*120\M|secs\s*=>\s*7200\M|\m7200\M'), false)
    from regexp_split_to_table(
           regexp_replace(regexp_replace(lower(regexp_replace(codigo, '--[^\n]*', '', 'g')), '\s+', ' ', 'g'),
                          '\mbetween ((?:(?!\mand\M).)+) and\M', 'between \1 ..', 'g'),
           ';|\m(and|or|where|on|select|from|when|then|else|order by|union)\M') c $f$;
create function pg_temp.copian_ventana(permitidas text[]) returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and pg_temp.copia_ventana(p.prosrc)
     and (n.nspname || '.' || p.proname) <> all (permitidas) $f$;

do $$
declare
  r text := ''; v text;
  -- R1
  pat_escribe constant text := '(insert\s+into|update|delete\s+from)\s+(public\.)?post_stays\M';
  duenas_escribe constant text[] := array['private.post_enter', 'private.post_leave'];
  pat_estadias constant text := '\mpost_stays\M';
  lee_estadias constant text[] := array['private.post_enter', 'private.post_leave', 'private.post_guards', 'private.post_holders',
    'private.post_held_since', 'private.guard_duty_posts', 'private.photo_duty', 'private.temp_assign_tick', 'private.relief_check',
    'private.post_stay_from_handover', 'private.submit_handover_do', 'public.rotate_post', 'private.close_duty_on_deactivation',
    -- Cómo terminó una estadía ya cerrada (motivo, quién, nota).
    'private.duty_end', 'private.post_release_tick', 'private.duty_fault_case', 'private.case_admin_closed', 'private.post_empty',
    'private.shift_double', 'private.guard_duty_lost', 'public.guard_duty_ended'];
  pat_actas constant text := '\mpost_handovers\M';
  lee_actas constant text[] := array[
    -- Las escriben o devuelven el acta misma.
    'private.submit_handover_do', 'public.record_handover', 'public.rotate_post', 'private.duty_end', 'public.duty_close_by_admin',
    -- Cuentan qué pasó en el acta (hora, implementos, última acta del puesto).
    'public.guard_context', 'private.patrol_tick', 'private.shift_end_close', 'private.post_empty', 'private.post_no_shift',
    'private.relief_check', 'private.guard_duty_lost', 'public.guard_duty_ended',
    -- DEUDA: todavía deducen del acta algo que ya está en post_stays. Solo se achica.
    'private.patrol_record', 'private.post_manned_since', 'private.post_cover', 'private.cover_release', 'private.cover_was_first',
    'private.shift_double'];
  -- R2
  pat_cola constant text := 'insert\s+into\s+(public\.|private\.)?push_outbox\M';
  duenas_cola constant text[] := array['private.push_enqueue'];
  -- R3
  pat_senales constant text := '''Sin se.ales';
  duenas_senales constant text[] := array['private.presence_limits', 'private.alert_kind', 'private.patrol_tick',
    -- Excepción a propósito (PR 184): es OTRO aviso ("Sin señales · teléfono": el teléfono dejó de mandar latidos y
    -- volvió), con su propia regla de apertura (>= 6 min o 3 en 1 h) y un texto neutro. No cabe en presence_limits,
    -- que es del guarda sin latido.
    'private.phone_sleep_check'];
  -- R4
  pat_panico constant text := 'insert\s+into\s+(public\.)?panic_events\M';
  duenas_panico constant text[] := array['private.panic_create'];
  -- R5
  pat_sms constant text := '''wave''';
  deuda_sms constant text[] := array['public.guard_context'];
  -- R6
  pat_causa constant text := '\mcause_(hold|ended_at)\M';
  duenas_causa constant text[] := array['private.alert_cause_end', 'private.alert_cause_resume', 'private.alert_cause_thaw',
    'private.alert_cause_over', 'private.alert_cause_ended',
    -- Crea el caso de un corte a mano que se supo después de cerrar la alerta: nace con la causa ya terminada.
    'private.hand_cut_after_close'];
  -- R7: private.shift_double y shift_double_gap miden la pausa entre los dos turnos de un turno doble (R16), otra regla.
  duenas_ventana constant text[] := array['private.arrival_from', 'private.shift_double', 'private.shift_double_gap'];
  -- R8
  pat_cubrir constant text := '''sin_llegada''[^;]{0,80}''ausente''[^;]{0,80}''en_puesto''|Este turno ya termin|ya no se puede cubrir|Ese turno todav.a no empieza|cover_allowed\s*\([^;]{0,60}shift_post|shift_state\s*\([^;]{0,200}then\s+perform\s+private\.shift_cover_do';
  duenas_cubrir constant text[] := array['private.shift_cover_refusal'];
  preguntan_cubrir constant text[] := array['private.shift_cover_do', 'public.site_cover_shifts', 'private.site_punctuality',
    'public.alert_contacts', 'private.shift_apply', 'public.relief_decide'];
  -- R9
  preguntan_camino constant text[] := array['private.shift_cover_do', 'private.cover_to_replace', 'public.relief_decide', 'private.cover_alert_sync'];
  preguntan_cupo constant text[] := array['private.shift_cover_do', 'public.site_cover_open', 'private.post_on_way_json', 'public.site_cover_options'];
  -- R10
  toman_candado constant text[] := array['private.shift_cover_do', 'public.relief_decide', 'public.site_cover_open', 'public.cover_cant_arrive', 'private.cover_keep',
                                          'private.cover_alert_sync', 'private.cover_arrival_tick', 'private.cover_alert_tick', 'private.cover_arrive_do',
                                          'public.shift_cover_arrive', 'private.register_verification_do'];
  dicen_camino constant text[] := array['public.site_cover_options', 'public.site_cover_shifts', 'public.relief_status'];
  preguntan_quien_manda constant text[] := array['private.shift_cover_do', 'public.site_cover_open', 'public.site_cover_options',
    'public.site_cover_shifts', 'public.site_cover_candidates', 'public.shift_cover_candidates', 'private.cover_can_replace'];
  pat_sube constant text := '''escalated'', *(escalated_at|now)|case_state\s*=\s*''escalated''\s*,';
  suben_sin_causa constant text[] := array['public.case_escalate', 'public.case_reopen', 'private.cover_release',
    'private.cover_arrived_apply', 'private.panic_help_tick'];
  -- R11 (sin ; de por medio: el título va en el mismo insert)
  pat_vacio constant text := 'insert into public\.alerts\M[^;]*''Puesto sin guarda''|v_title := ''Puesto sin guarda''';
  duenas_vacio constant text[] := array['private.post_empty_check', 'private.duty_end'];
begin
  -- Las dueñas existen (si alguien las renombra, las reglas quedarían sin dueño sin que nadie lo note).
  r := pg_temp.t(r, 'A1 existen post_guards, push_enqueue y presence_limits',
    (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('post_guards', 'post_holders', 'push_enqueue', 'presence_limits')) >= 4);

  v := pg_temp.usan(pat_escribe, duenas_escribe);
  r := pg_temp.t(r, 'R1 solo post_enter y post_leave escriben quién está en un puesto' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_estadias, lee_estadias);
  r := pg_temp.t(r, 'R1 nadie nuevo lee las estadías directo: use private.post_guards' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_actas, lee_actas);
  r := pg_temp.t(r, 'R1 nadie nuevo deduce de las actas quién está' || coalesce(' (' || v || ')', ''), v is null);
  v := concat_ws(', ', pg_temp.sobran(pat_estadias, lee_estadias), pg_temp.sobran(pat_actas, lee_actas), pg_temp.sobran(pat_escribe, duenas_escribe));
  r := pg_temp.t(r, 'R1 las listas no tienen nombres de más' || case when v <> '' then ' (' || v || ')' else '' end, v = '');
  v := pg_temp.usan('\mpost_holder_ends\M', array[]::text[]);
  r := pg_temp.t(r, 'R1 post_holder_ends es historial: nadie decide con ella' || coalesce(' (' || v || ')', ''), v is null);

  v := pg_temp.usan(pat_cola, duenas_cola);
  r := pg_temp.t(r, 'R2 solo private.push_enqueue escribe en push_outbox' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_cola, duenas_cola);
  r := pg_temp.t(r, 'R2 la dueña sigue escribiendo la cola' || coalesce(' (' || v || ')', ''), v is null);

  v := pg_temp.usan(pat_senales, duenas_senales);
  r := pg_temp.t(r, 'R3 el título "Sin señales" solo lo escribe su dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_senales, duenas_senales);
  r := pg_temp.t(r, 'R3 la lista de "Sin señales" no tiene funciones que ya no lo usan' || coalesce(' (' || v || ')', ''), v is null);

  r := pg_temp.t(r, 'A2 existen panic_create y panic_sms_chain',
    (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('panic_create', 'panic_sms_chain')) = 2);
  v := pg_temp.usan(pat_panico, duenas_panico);
  r := pg_temp.t(r, 'R4 solo private.panic_create crea pánicos' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_panico, duenas_panico);
  r := pg_temp.t(r, 'R4 la dueña sigue creando el pánico' || coalesce(' (' || v || ')', ''), v is null);
  -- SOS en ruta: la última posición de quien pidió auxilio la escribe una sola función (la más reciente gana ahí y solo ahí).
  v := pg_temp.usan('set\s+pos_lat\M', array['private.panic_position_set']);
  r := pg_temp.t(r, 'R4b solo private.panic_position_set mueve la posición del SOS en ruta' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran('set\s+pos_lat\M', array['private.panic_position_set']);
  r := pg_temp.t(r, 'R4b la dueña de la posición sigue escribiéndola' || coalesce(' (' || v || ')', ''), v is null);
  -- "¿Puede cerrar su propio pánico?" es UNA pregunta (PR 210); la excepción del único administrador va dentro.
  r := pg_temp.t(r, 'R4c la excepción del único administrador vive dentro de private.panic_own_alert',
    (select p.prosrc ~ '\mpanic_sole_admin\M' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'panic_own_alert')
    and pg_temp.usan('\mpanic_sole_admin\M', array['private.panic_own_alert', 'private.panic_own_case_guard', 'private.panic_sole_admin']) is null);
  -- R5: arma la lista de SMS (con su 'wave') y no llama a la dueña.
  select string_agg(n.nspname || '.' || p.proname, ', ' order by 1) into v
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prosrc ~ pat_sms and p.prosrc !~ '\mpanic_sms_chain\M'
     and (n.nspname || '.' || p.proname) <> all (deuda_sms);
  r := pg_temp.t(r, 'R5 la lista del SMS de pánico solo sale de private.panic_sms_chain' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_sms, deuda_sms);
  r := pg_temp.t(r, 'R5 la lista de deuda del SMS se achica: tache de deuda_sms' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_causa, duenas_causa);
  r := pg_temp.t(r, 'R6 "la causa terminó" solo la escriben y la leen sus dueñas: use private.alert_cause_over' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_causa, duenas_causa);
  r := pg_temp.t(r, 'R6 la lista de dueñas de "la causa terminó" no tiene funciones que ya no la usan' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R6 la escalera y el estado le preguntan a la dueña (case_escalate_tick, alert_escalate_unreachable, alert_status)',
    (select count(*) = 3 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('case_escalate_tick', 'alert_escalate_unreachable', 'alert_status')
        and p.prosrc ~ '\malert_cause_over\M'));

  -- Todo reloj que sube una alerta le pregunta a la dueña. Las excepciones no son relojes de la causa: las toca una persona
  -- (case_escalate, case_reopen, cover_release, cover_arrived_apply) o son del pánico, que nunca se congela (panic_help_tick).
  v := (select string_agg(n.nspname || '.' || p.proname, ', ') from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname in ('public', 'private') and p.prosrc ~* pat_sube and p.prosrc !~ '\malert_cause_over\M'
           and (n.nspname || '.' || p.proname) <> all (suben_sin_causa));
  r := pg_temp.t(r, 'R6 quien sube una alerta por reloj pregunta si la causa terminó' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_sube, suben_sin_causa);
  r := pg_temp.t(r, 'R6 la lista de excepciones de subir no tiene funciones que ya no suben' || coalesce(' (' || v || ')', ''), v is null);

  v := pg_temp.copian_ventana(duenas_ventana);
  r := pg_temp.t(r, 'R7 la ventana de llegada solo la dice private.arrival_from' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(x, ', ') into v from unnest(duenas_ventana) x
   where not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname || '.' || p.proname = x and pg_temp.copia_ventana(p.prosrc));
  r := pg_temp.t(r, 'R7 la lista de la ventana de llegada no tiene funciones que ya no la usan' || coalesce(' (' || v || ')', ''), v is null);

  v := pg_temp.usan(pat_cubrir, duenas_cubrir);
  r := pg_temp.t(r, 'R8 si un turno se puede cubrir solo lo dice private.shift_cover_refusal' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_cubrir, duenas_cubrir);
  r := pg_temp.t(r, 'R8 la dueña sigue diciendo si un turno se puede cubrir' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran('\mshift_cover_refusal\M', preguntan_cubrir);
  r := pg_temp.t(r, 'R8 quien guarda, la lista, el tablero, los contactos, shift_apply y "Voy a cubrir yo" del relevo le preguntan a la dueña' || coalesce(' (' || v || ')', ''),
    v is null and (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                    where n.nspname || '.' || p.proname = any (preguntan_cubrir)) = 6);

  v := pg_temp.usan(pat_vacio, duenas_vacio);
  r := pg_temp.t(r, 'R11 "Puesto sin guarda" solo la abre private.post_empty_check' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_vacio, duenas_vacio);
  r := pg_temp.t(r, 'R11 las dos dueñas la siguen abriendo' || coalesce(' (' || v || ')', ''), v is null);

  -- Que el vigilante SÍ muerde: tres funciones que copian cada regla (se deshacen con el INFORME).
  -- La copia que ya nos pasó: deducir del último acta quién tiene el puesto. Y las otras dos: leer la tabla, y escribirla.
  create function private.zz_copia_titular() returns uuid language sql as $f$
    select h.actor_id from public.post_handovers h where h.kind = 'reception' order by h.created_at desc limit 1 $f$;
  create function private.zz_copia_estadia() returns int language sql as $f$ select count(*)::int from public.post_stays $f$;
  create function private.zz_copia_salida() returns void language sql as $f$ update public.post_stays set note = null $f$;
  create function private.zz_copia_cola() returns void language sql as $f$ insert into public.push_outbox (user_id) values (null) $f$;
  create function private.zz_copia_senales() returns text language sql as $f$ select 'Sin señales del guarda'::text $f$;
  r := pg_temp.t(r, 'S1 detecta una copia de la regla del titular', pg_temp.usan(pat_actas, lee_actas) like '%zz_copia_titular%'
    and pg_temp.usan(pat_estadias, lee_estadias) like '%zz_copia_estadia%' and pg_temp.usan(pat_escribe, duenas_escribe) like '%zz_copia_salida%');
  r := pg_temp.t(r, 'S2 detecta una copia de la cola de avisos', pg_temp.usan(pat_cola, duenas_cola) like '%zz_copia_cola%');
  r := pg_temp.t(r, 'S3 detecta una copia del título "Sin señales"', pg_temp.usan(pat_senales, duenas_senales) like '%zz_copia_senales%');
  create function private.zz_copia_panico() returns void language sql as $f$ insert into public.panic_events (id) values (null) $f$;
  r := pg_temp.t(r, 'S5 detecta una copia de crear el pánico', pg_temp.usan(pat_panico, duenas_panico) like '%zz_copia_panico%');
  create function private.zz_copia_causa() returns int language sql as $f$ select count(*)::int from public.alerts a where a.cause_hold $f$;
  r := pg_temp.t(r, 'S6 detecta a quien decide por su cuenta si la causa terminó', pg_temp.usan(pat_causa, duenas_causa) like '%zz_copia_causa%');
  create function private.zz_copia_vacio() returns void language sql as $f$ insert into public.alerts (company_id, source, severity, title) values (null, 'relief', 'red', 'Puesto sin guarda') $f$;
  r := pg_temp.t(r, 'S12 detecta a quien abre "Puesto sin guarda" por su cuenta', pg_temp.usan(pat_vacio, duenas_vacio) like '%zz_copia_vacio%');
  -- La regla de cubrir un turno, copiada de las tres formas en que estaba antes.
  foreach v in array array[
    $f$private.cover_allowed(sh.site_id, private.shift_post(sh.id), sh.guard_id) and sh.ends_at > now() - interval '1 hour'$f$,
    $f$private.shift_state(sh.id) ->> 'state' in ('sin_llegada', 'ausente', 'en_puesto', 'tarde')$f$] loop
    execute 'create or replace function private.zz_copia_cubrir() returns int language sql as ' || quote_literal('select count(*)::int from public.shifts sh where ' || v);
    r := pg_temp.t(r, 'S9 detecta la regla de cubrir un turno copiada como ' || v, pg_temp.usan(pat_cubrir, duenas_cubrir) like '%zz_copia_cubrir%');
  end loop;
  drop function private.zz_copia_cubrir();
  execute $f$create or replace function private.zz_copia_cubrir() returns void language plpgsql as 'begin raise exception ''Este turno ya terminó.''; end'$f$;
  r := pg_temp.t(r, 'S9 detecta a quien rechaza un turno terminado por su cuenta', pg_temp.usan(pat_cubrir, duenas_cubrir) like '%zz_copia_cubrir%');
  drop function private.zz_copia_cubrir();
  -- Como estaba en relief_decide: mira el estado por su cuenta y con eso decide cubrir el turno.
  execute $f$create or replace function private.zz_copia_cubrir() returns void language plpgsql as 'begin
    if private.shift_state(null) ->> ''state'' in (''programado'', ''esperando'') then perform private.shift_cover_do(null, null, now(), null, false, null); end if; end'$f$;
  r := pg_temp.t(r, 'S9 detecta a quien decide por el estado, por su cuenta, que cubre un turno', pg_temp.usan(pat_cubrir, duenas_cubrir) like '%zz_copia_cubrir%');
  drop function private.zz_copia_cubrir();
  execute $f$create or replace function private.zz_copia_cubrir() returns boolean language sql as 'select private.cover_allowed(null, null, null) and private.shift_cover_refusal(null) is null'$f$;
  r := pg_temp.t(r, 'S10 preguntar por un puesto o llamar a la dueña no es copia', coalesce(pg_temp.usan(pat_cubrir, duenas_cubrir), '') not like '%zz_copia_cubrir%');
  -- La misma copia escrita de todas estas formas; y lo que NO es copia no debe sonar.
  foreach v in array array[
    $f$now() >= s.starts_at - interval '2 hours'$f$, $f$s.starts_at <= now() + interval '2 hours'$f$, $f$now() + interval '2 hours' >= s.starts_at$f$,
    $f$now() >= s.starts_at - make_interval(hours => 2)$f$, $f$now() >= s.starts_at - make_interval(mins => 120)$f$, $f$now() >= s.starts_at - '2 hours'::interval$f$,
    $f$now() >= s.starts_at - interval '120 minutes'$f$, $f$now() >= s.starts_at - interval '02:00:00'$f$, $f$s.starts_at - now() <= interval '2 hours'$f$,
    $f$s.starts_at between now() and now() + interval '2 hours'$f$, $f$now() between s.starts_at -
      interval '2 hours' and s.ends_at$f$, $f$extract(epoch from s.starts_at - now()) <= 7200$f$] loop
    execute 'create or replace function private.zz_copia_ventana() returns int language sql as ' || quote_literal('select count(*)::int from public.shifts s where ' || v);
    r := pg_temp.t(r, 'S7 detecta la ventana copiada como ' || regexp_replace(v, '\s+', ' ', 'g'), pg_temp.copian_ventana(duenas_ventana) like '%zz_copia_ventana%');
  end loop;
  foreach v in array array[
    $f$now() >= private.arrival_from(s.starts_at) and s.ends_at > now() - interval '2 hours'$f$, $f$s.starts_at > now() - interval '24 hours'$f$,
    $f$s.starts_at <= now() + interval '12 hours'$f$] loop
    execute 'create or replace function private.zz_copia_ventana() returns int language sql as ' || quote_literal('select count(*)::int from public.shifts s where ' || v);
    r := pg_temp.t(r, 'S8 no confunde con la ventana: ' || v, coalesce(pg_temp.copian_ventana(duenas_ventana), '') not like '%zz_copia_ventana%');
  end loop;
  r := pg_temp.t(r, 'S4 una función que llama a la dueña no es copia', pg_temp.usan(pat_cola, duenas_cola) not like '%zz_copia_titular%');

  -- R9
  v := pg_temp.sobran('\mpost_on_way\s*\(', preguntan_camino);
  r := pg_temp.t(r, 'R9 quien guarda una cobertura pregunta quién va en camino a la dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran('\mcover_to_replace\s*\(', preguntan_cupo);
  r := pg_temp.t(r, 'R9 a quién se le quita el lugar (y si queda cupo) lo dice la dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('guards_on_duty[^;]{0,250}on_way|on_way[^;]{0,250}guards_on_duty', array['private.cover_to_replace']);
  r := pg_temp.t(r, 'R9 nadie más compara el cupo del puesto con los que van en camino' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran('\mpost_on_way_json\s*\(', dicen_camino);
  r := pg_temp.t(r, 'R9 las listas de qué cubrir y la tarjeta de relevo dicen quién va en camino' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran('\mcover_sender\s*\(', preguntan_quien_manda);
  r := pg_temp.t(r, 'R9 todo lo que deja mandar a cubrir pregunta quién puede mandar a la dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('CV001', array['private.shift_cover_do']);
  r := pg_temp.t(r, 'R9 solo quien guarda rechaza "ya va alguien en camino"' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('monitor_company\s*\(\)[^;]{0,200}cover|cover[^;]{0,200}monitor_company\s*\(\)', array['private.cover_sender']);
  r := pg_temp.t(r, 'R9 nadie más decide que monitoreo puede mandar a cubrir' || coalesce(' (' || v || ')', ''), v is null);
  -- R10
  v := pg_temp.sobran('\mcover_alert_sync\s*\(', array['public.cover_cant_arrive', 'private.cover_alert_tick']);
  r := pg_temp.t(r, 'R10 "No puedo llegar" y el reloj ponen la alerta al día con su dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('set[^;]{0,250}cover_state\s*=[^;]{0,80}''tarde''', array['private.cover_alert_sync', 'private.cover_arrival_tick']);
  r := pg_temp.t(r, 'R10 solo la dueña y el reloj de llegadas devuelven a rojo una alerta que estaba "en camino"' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R10 la dueña lee quién va de private.post_on_way, no de la persona anotada en la alerta',
    (select p.prosrc ~ '\mpost_on_way\s*\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_alert_sync'));
  r := pg_temp.t(r, 'R10 un solo reloj para quien iba a cubrir: el de las llegadas llama al de la regla, y no hay otra tarea que lo llame',
    exists (select 1 from cron.job j where j.jobname = 'cover-arrival' and j.command like '%private.cover_arrival_tick()%')
    and pg_temp.sobran('\mcover_alert_tick\s*\(', array['private.cover_arrival_tick']) is null
    and not exists (select 1 from cron.job j where j.command ~ 'cover_alert_tick'));
  r := pg_temp.t(r, 'R10 la dueña vuelve a leer la alerta después de tomarla (no decide con una copia de antes)',
    (select p.prosrc ~ 'for update;\s*select x\.\* into a from private\.cover_alert_rows' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_alert_sync'));
  r := pg_temp.t(r, 'R10 qué se dice del puesto cuando deja de ir quien iba lo dice una sola función, que mira quién está: la dueña no lo escribe por su cuenta',
    (select p.prosrc ~ '\mpost_guards\s*\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_gap_text')
    and pg_temp.sobran('\mcover_gap_text\s*\(', array['private.cover_alert_sync']) is null
    and (select p.prosrc !~* 'sin guarda' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_alert_sync'));
  r := pg_temp.t(r, 'R10 la dueña pregunta si el puesto todavía pide guarda (R19)',
    (select p.prosrc ~ '\mpost_needs_guard\s*\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_alert_sync'));
  v := pg_temp.sobran('\mcover_lock\s*\(', toman_candado);
  r := pg_temp.t(r, 'R10 todo lo que cambia quién va toma el candado' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('hashtextextended\s*\(\s*''cover:', array['private.cover_lock']);
  r := pg_temp.t(r, 'R10 y nadie lo toma por su cuenta, en otro orden' || coalesce(' (' || v || ')', ''), v is null);
  -- 6.ª vuelta: la llegada decide con el candado en la mano; cada sitio del reloj va aislado; el reloj no espera por un puesto.
  r := pg_temp.t(r, 'R10 la llegada vuelve a mirar que la cobertura siga en pie después de tomar el candado, y "Llegué" lo toma antes de leer quién cubre',
    (select p.prosrc ~ 'cover_lock\([^;]*\);\s*end if;\s*if not private\.cover_open\(p_event\) then\s*return false;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_arrive_do')
    and (select position('private.cover_lock(' in p.prosrc) between 1 and position('into cov from' in p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'shift_cover_arrive')
    and (select p.prosrc ~ 'if private\.cover_arrive_do\(' and p.prosrc !~ 'perform private\.cover_arrive_do\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_auto_arrive'));
  -- PR corto tras el 213: iniciar turno termina coberturas (cover_release), así que toma el candado ANTES de escribir nada.
  r := pg_temp.t(r, 'R10 iniciar turno toma el candado del sitio antes de guardar la llegada',
    (select position('private.cover_lock(p_site_id)' in p.prosrc) between 1 and position('insert into public.shift_verifications' in p.prosrc)
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'register_verification_do'));
  v := pg_temp.sobran('\mcover_excess\s*\(', array['private.cover_release']);
  r := pg_temp.t(r, 'R10 quién ya no cabe de los que van lo dice una sola función, y solo la usa el relevo que recibe' || coalesce(' (' || v || ')', ''), v is null);
  -- Revisión del PR 221: el aviso "Ya no vaya" no preguntaba si quien recibe es el relevo. La pregunta vive en una función y
  -- cover_release la hace igual para supervisor, administrador y guarda; no la escribe por su cuenta.
  r := pg_temp.t(r, 'R10 "¿esta recepción releva a esta cobertura?" lo dice private.cover_relieved_by, y cover_release la pregunta para todos sin copiarla',
    (select p.prosrc ~ 'private\.is_relief_for\(' and p.prosrc ~ 'private\.post_held_since\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_relieved_by')
    and (select (select count(*) from regexp_matches(p.prosrc, 'private\.cover_relieved_by\(', 'g')) = 2
                and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~ 'is_relief_for|post_held_since|arrival_from'
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_release'));
  -- La llegada solo deja de pedir el candado del sitio cuando la llama la recepción del puesto (que ya tiene tomada la fila del
  -- puesto). Nadie más puede saltárselo.
  r := pg_temp.t(r, 'R10 la llegada sin candado solo la pide el guarda que recibe el puesto (cover_release); los demás caminos lo toman',
    (select p.prosrc ~ 'if not p_holds_post then perform private\.cover_lock\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_arrive_do')
    and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                     where n.nspname in ('public', 'private') and p.proname <> 'cover_release'
                       and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ 'cover_arrive_do\([^;]*,\s*true\s*\)\s*(from|;)'
                       and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ 'cover_arrive_do\([^;]*''post''')
    and (select p.prosrc ~ 'kind = ''reception''\) then\s*perform private\.cover_arrive_do\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'private' and p.proname = 'cover_release'));
  r := pg_temp.t(r, 'R10 el supervisor que cubre o viene a cubrir un puesto solo queda libre si ya no cabe (la misma cuenta que el guarda)',
    (select regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ 'v_post is null or exists \(select 1 from private\.cover_excess\(p_site, v_post\) o where o\.event_id = e\.id\)'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_release'));
  r := pg_temp.t(r, 'R10 quien ya recibió el puesto no se cuenta también como "va en camino"',
    (select p.prosrc ~ 'g\.guard_id = c\.user_id and g\.reception_id is not null and g\.counts' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_excess'));
  -- Quién llegó a cubrir y sigue en el puesto lo dice private.post_guards (con private.post_cover). La cuenta de quién sobra
  -- no lo vuelve a decidir: con su propia copia contaba a quien ya había entregado, rotado o salido del sitio.
  r := pg_temp.t(r, 'R10 la cuenta de quién sobra no decide por su cuenta quién sigue en el puesto (se lo pregunta a post_guards), y con el puesto completo libera a quien llegó y ya no está',
    (select p.prosrc ~ 'from private\.post_cover\(p_post\) c' and p.prosrc ~ 'g\.guard_id = c\.user_id and g\.reception_id is null and g\.counts'
            and p.prosrc ~ 'not k\.here and n\.present >= n\.seats'
            and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~ 'guard_presence|cover_presence|post_handovers|cover_arrived|cover_open'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_excess'));
  -- "Ya está en…" va a monitoreo y a quien lo mandó (Isaac, 24 dic). Si la llegada volviera a avisar con cover_notify, le
  -- sonaría otra vez a toda la administración.
  r := pg_temp.t(r, 'R10 la llegada de quien cubre avisa a monitoreo y a quien lo mandó, no a toda la administración',
    (select regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~ 'cover_notify' and p.prosrc ~ 'cover_arrive:'
            and p.prosrc ~ 'p\.role::text = ''monitoreo'' or p\.id = \(select e\.actor_id from public\.shift_events e where e\.id = p_event\)'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_arrive_do'));
  r := pg_temp.t(r, 'R10 el aviso al supervisor cuando manda monitoreo o administración sale de alert_recipients (cada supervisor, sus sitios)',
    (select p.prosrc ~ 'cover_sent:' and p.prosrc ~ 'from private\.alert_recipients\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'shift_cover_do'));
  r := pg_temp.t(r, 'R10 el reloj aísla cada sitio y anota el fallo (un sitio no calla a los demás), en sus dos mitades',
    (select (select count(*) from regexp_matches(p.prosrc, 'exception when others then\s*perform private\.server_error\(', 'g')) >= 3
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_arrival_tick')
    and (select (select count(*) from regexp_matches(p.prosrc, 'exception when others then\s*perform private\.server_error\(', 'g')) >= 2
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_alert_tick'));
  r := pg_temp.t(r, 'R10 el reloj no espera por la fila de un puesto',
    (select p.prosrc ~ 'for key share nowait' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_lock'));
  v := pg_temp.sobran('\mcover_arrived_apply\s*\(', array['private.cover_arrived_alerts', 'private.cover_alert_sync']);
  r := pg_temp.t(r, 'R10 la llegada de quien cubre tiene una sola dueña, y la usan el disparador y el reloj' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_copia_camino(p_site uuid) returns void language plpgsql as $f$
  begin
    if exists (select 1 from public.shift_events e where e.site_id = p_site and e.needs_arrival) then
      raise exception 'ya va alguien' using errcode = 'CV001';
    end if;
  end $f$;
  r := pg_temp.t(r, 'S11 detecta a quien rechaza "ya va alguien en camino" por su cuenta', pg_temp.usan('CV001', array['private.shift_cover_do']) like '%zz_copia_camino%');

  raise exception E'\nINFORME:%', r;
end $$;
