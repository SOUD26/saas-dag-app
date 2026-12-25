-- Una regla, un dueño (docs/contrato-y-revision.md §7, CLAUDE.md "contrato primero"): falla si una función del esquema
-- public o private reescribe por su cuenta una regla que ya tiene función dueña. Modelo: una_sola_regla_de_hora.sql.
-- Se mira el CÓDIGO de las funciones tal como quedan tras TODAS las migraciones (no el historial de archivos).
--
-- Reglas vigiladas y su dueña:
--   R1 Titular del puesto ("quién tiene el puesto y cuenta como presente"): dueña private.post_guards(puesto), sobre
--      private.post_holders. Lo reemplazado, post_occupants y post_holders, solo lo pueden nombrar las funciones de la lista
--      DEUDA_TITULAR (deuda conocida, docs/modulos-y-turnos.md "Pendiente (no unificado aún)"). Una función nueva que
--      los nombre falla; una de la lista que ya no los nombre también falla (hay que tacharla: la lista solo se achica).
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
--   R12 Una alerta no se calla gratis (24 dic): "¿algo frena la subida?" tiene una dueña, private.alert_hold (lee el estado
--      único); subir por la escalera, private.alert_climb; un compromiso caído, private.alert_hold_failed; los dos tiempos,
--      private.alert_step_minutes. Nadie más decide con first_response_at, ni sube por reloj, ni cuenta caídas.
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
--      en el mismo orden (private.cover_lock; la llegada, con private.cover_arrive_lock, que suma el sitio que deja; "Me voy", con
--      private.sites_lock). La llegada tiene una sola dueña (private.cover_arrived_apply).
--   R8 "¿Se puede cubrir ESTE TURNO ahora?" (corre, su estado lo admite y a su puesto le falta gente): dueña
--      private.shift_cover_refusal. Nadie más escribe la lista de estados que admiten cubrir, ni los textos del rechazo, ni le
--      pasa un turno a private.cover_allowed (que es la dueña de la pregunta por PUESTO). Los seis que antes tenían su copia
--      (quien guarda, la lista, el tablero, los contactos de la alerta, shift_apply y relief_decide) le preguntan. Tampoco decide
--      nadie por el estado del turno, por su cuenta, que lo cubre (shift_state ... then perform private.shift_cover_do). No ve lo que calcule la app.
--   R11 "Puesto sin guarda" (R19: un puesto vacío siempre tiene su roja, una sola): la abre y la repite private.post_empty_check, que
--      le pregunta a private.post_empty si está vacío y desde cuándo. private.duty_end la abre al instante cuando la administración
--      cierra un turno. Nadie más inserta ese título.
--   R12 "¿Quién toma la fila de un puesto o de un sitio, y cómo?" (docs/disenos/candado-del-puesto.md, K1 y K7; casos C119 y C120):
--      dueñas private.posts_lock y private.site_rows_lock, siempre "for no key update" y en orden fijo. Nadie más las toma, de ningún
--      modo, ni toma con "for update" una persona o una empresa: ese modo frena a quien solo la menciona, como un SOS. El reloj de los
--      permisos temporales (private.temp_assign_tick) conserva sus cuatro pasos en orden. El orden entre candados y el camino de cada
--      función los mira dos_conexiones/orden_de_candados.sh.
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

-- R12: ¿Qué funciones toman filas de esta tabla, y con qué modo? Quita comentarios y mira frase por frase: "for update of x" solo
-- cuenta si x es esa tabla. Vale para plpgsql y sql, con espera o sin ella.
create function pg_temp.toman(tabla text, modo text, permitidas text[]) returns text language sql as $f$
  select string_agg(distinct n.nspname || '.' || p.proname, ', ')
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   cross join lateral regexp_split_to_table(regexp_replace(regexp_replace(lower(p.prosrc), '--[^\n]*', '', 'g'), '\s+', ' ', 'g'), ';') frase
   cross join lateral regexp_matches(frase, '\mfor (no key update|key share|update|share)\M( of ([a-z0-9_]+(?: ?, ?[a-z0-9_]+)*))?', 'g') m
   where n.nspname in ('public', 'private') and p.prokind = 'f' and m[1] ~ ('^(' || modo || ')$')
     and (n.nspname || '.' || p.proname) <> all (permitidas)
     and frase ~ ('\m(from|join|,) *(only )?(public\.)?' || tabla || '\M')
     and (m[3] is null or exists (select 1 from regexp_split_to_table(m[3], ' *, *') x
                                   where btrim(x) = tabla or frase ~ ('\m' || tabla || ' (as )?' || btrim(x) || '\M'))) $f$;

-- R12 (C120): los cuatro pasos de private.temp_assign_tick, en su orden y cada uno con su salida.
create function pg_temp.pasos(codigo text) returns boolean language sql as $f$
  select regexp_replace(codigo, '--[^\n]*', '', 'g') ~ ('loop\s*if not private\.cover_lock\(t\.site_id, false\) then\s*continue;\s*end if;'
    || '\s*perform 1 from public\.guard_sites g where [^;]*for update skip locked;\s*if not found and exists \([^;]*\) then\s*continue;\s*end if;'
    || '\s*if exists \(select 1 from private\.guard_post_held\(t\.guard_id, t\.site_id\)\) then\s*continue;\s*end if;'
    || '\s*if not exists \(select 1 from public\.guard_temp_assignments o[^;]*\) then.*update public\.guard_sites set active = false') $f$;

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
  r text := ''; v text; w text;
  -- R1
  pat_titular constant text := '\m(post_occupants|post_holders)\M';
  deuda_titular constant text[] := array[
    'private.guard_duty_now', 'private.handover_displace', 'private.panic_peers',
    'private.patrol_alarm_missed', 'private.patrol_people', 'private.photo_on_duty', 'private.post_guards',
    'private.site_on_duty', 'private.trg_site_post_deactivate',
    'private.submit_handover_do', 'public.post_occupancy', 'public.rotate_post'];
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
                                          'public.shift_cover_arrive', 'private.register_verification_do',
                                          'public.shift_cover_leave', 'private.cover_arrive_lock'];
  dicen_camino constant text[] := array['public.site_cover_options', 'public.site_cover_shifts', 'public.relief_status'];
  preguntan_quien_manda constant text[] := array['private.shift_cover_do', 'public.site_cover_open', 'public.site_cover_options',
    'public.site_cover_shifts', 'public.site_cover_candidates', 'public.shift_cover_candidates', 'private.cover_can_replace'];
  pat_sube constant text := '''escalated'', *(escalated_at|now)|case_state\s*=\s*''escalated''\s*,';
  suben_sin_causa constant text[] := array['public.case_escalate', 'public.case_reopen', 'private.cover_release',
    'private.cover_arrived_apply', 'private.panic_case_to_admin'];
  -- R11 (sin ; de por medio: el título va en el mismo insert)
  pat_vacio constant text := 'insert into public\.alerts\M[^;]*''Puesto sin guarda''|v_title := ''Puesto sin guarda''';
  duenas_vacio constant text[] := array['private.post_empty_check', 'private.duty_end'];
begin
  -- Las dueñas existen (si alguien las renombra, las reglas quedarían sin dueño sin que nadie lo note).
  r := pg_temp.t(r, 'A1 existen post_guards, push_enqueue y presence_limits',
    (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('post_guards', 'post_holders', 'push_enqueue', 'presence_limits')) >= 4);

  v := pg_temp.usan(pat_titular, deuda_titular);
  r := pg_temp.t(r, 'R1 nadie nuevo lee post_occupants/post_holders: use private.post_guards' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_titular, deuda_titular);
  r := pg_temp.t(r, 'R1 la lista de deuda se achica: tache de deuda_titular' || coalesce(' (' || v || ')', ''), v is null);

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
  -- (24 dic) La escalera sube por una sola función, private.alert_climb: es ella la que pregunta si la causa terminó.
  r := pg_temp.t(r, 'R6 la escalera y el estado le preguntan a la dueña (alert_climb, alert_hold_failed, attend_tick, alert_status)',
    (select count(*) = 4 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('alert_climb', 'alert_hold_failed', 'attend_tick', 'alert_status')
        and p.prosrc ~ '\malert_cause_over\M'));

  -- Todo reloj que sube una alerta le pregunta a la dueña. Las excepciones no son relojes de la causa: las toca una persona
  -- (case_escalate, case_reopen, cover_release, cover_arrived_apply) o son del pánico, que nunca se congela (panic_case_to_admin).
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
  create function private.zz_copia_titular() returns int language sql as $f$ select count(*)::int from private.post_occupants(null) $f$;
  create function private.zz_copia_cola() returns void language sql as $f$ insert into public.push_outbox (user_id) values (null) $f$;
  create function private.zz_copia_senales() returns text language sql as $f$ select 'Sin señales del guarda'::text $f$;
  r := pg_temp.t(r, 'S1 detecta una copia de la regla del titular', pg_temp.usan(pat_titular, deuda_titular) like '%zz_copia_titular%');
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
  v := pg_temp.sobran('\m(cover_lock|cover_arrive_lock|sites_lock)\s*\(', toman_candado);
  r := pg_temp.t(r, 'R10 todo lo que cambia quién va toma el candado' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('hashtextextended\s*\(\s*''cover:', array['private.cover_lock']);
  r := pg_temp.t(r, 'R10 y nadie lo toma por su cuenta, en otro orden' || coalesce(' (' || v || ')', ''), v is null);
  -- 6.ª vuelta: la llegada decide con el candado en la mano; cada sitio del reloj va aislado; el reloj no espera por un puesto.
  r := pg_temp.t(r, 'R10 la llegada vuelve a mirar que la cobertura siga en pie después de tomar el candado, y "Llegué" lo toma antes de leer quién cubre',
    (select p.prosrc ~ 'cover_arrive_lock\([^;]*\);\s*end if;\s*if not private\.cover_open\(p_event\) then\s*return false;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_arrive_do')
    and (select position('private.cover_arrive_lock(' in p.prosrc) between 1 and position('into cov from' in p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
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
  r := pg_temp.t(r, 'R10 la llegada sin candado solo la pide el guarda que recibe el puesto (cover_release_from_handover); los demás caminos lo toman',
    (select p.prosrc ~ 'if not p_holds_post then perform private\.cover_arrive_lock\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_arrive_do')
    and not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                     where n.nspname in ('public', 'private') and p.proname <> 'cover_release_from_handover'
                       and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ 'cover_arrive_do\([^;]*,\s*true\s*\)\s*(from|;)'
                       and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') ~ 'cover_arrive_do\([^;]*''post''')
    and (select p.prosrc ~ 'if new\.kind = ''reception'' .*perform private\.cover_arrive_do\(.*''post'', true\).*perform private\.cover_release\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'private' and p.proname = 'cover_release_from_handover'));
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
  -- R12. Las filas de puestos y sitios (C119)
  v := pg_temp.toman('site_posts', 'update|no key update|share|key share', array['private.posts_lock']);
  r := pg_temp.t(r, 'R12 C119 solo private.posts_lock toma la fila de un puesto' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.toman('sites', 'update|no key update|share|key share', array['private.site_rows_lock']);
  r := pg_temp.t(r, 'R12 C119 solo private.site_rows_lock toma la fila de un sitio' || coalesce(' (' || v || ')', ''), v is null);
  v := concat_ws(', ', pg_temp.toman('site_posts', 'update', '{}'), pg_temp.toman('sites', 'update', '{}'),
                       pg_temp.toman('profiles', 'update', '{}'), pg_temp.toman('companies', 'update', '{}'));
  r := pg_temp.t(r, 'R12 C119 nadie toma con "for update" un puesto, un sitio, una persona o una empresa: frenaría un SOS' || coalesce(' (' || nullif(v, '') || ')', ''), v = '');
  r := pg_temp.t(r, 'R12 C119 las dos dueñas van en orden fijo y sin frenar al SOS; la del reloj, sin esperar',
    (select (select count(*) from regexp_matches(p.prosrc, 'order by sp\.site_id, sp\.id for no key update', 'g')) = 2
            and p.prosrc ~ 'if p_wait then\s*perform [^;]*for no key update;' and p.prosrc ~ 'for no key update nowait;'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'posts_lock')
    and (select p.prosrc ~ 'order by s\.id for no key update;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'private' and p.proname = 'site_rows_lock')
    and (select p.prosrc !~ '\mfor (no key update|key share|update|share)\M'
                and (select count(*) from regexp_matches(p.prosrc, 'private\.posts_lock\(', 'g')) = 2
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_lock'));
  r := pg_temp.t(r, 'R12 C120 el reloj de los permisos temporales conserva sus cuatro pasos y su orden: candado sin esperar, fila de la asignación, ¿tiene el puesto?, ¿hay otro envío?, y al final quita',
    (select pg_temp.pasos(p.prosrc) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'temp_assign_tick'));
  v := pg_temp.sobran('\mcover_arrived_apply\s*\(', array['private.cover_arrived_alerts', 'private.cover_alert_sync']);
  r := pg_temp.t(r, 'R10 la llegada de quien cubre tiene una sola dueña, y la usan el disparador y el reloj' || coalesce(' (' || v || ')', ''), v is null);
  -- ===== R12 (24 dic): una alerta no se calla gratis =====
  -- Qué frena la subida y la repetición: una sola pregunta, private.alert_hold. Los relojes se la hacen a ella.
  r := pg_temp.t(r, 'R12a [C274] los relojes que suben y repiten preguntan "¿algo la frena?" a private.alert_hold',
    (select count(*) = 3 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('case_escalate_tick', 'alarm_repeats', 'alert_escalate_unreachable')
        and p.prosrc ~ '\malert_hold\M'));
  -- "Alguien escribió algo" (first_response_at) ya no decide nada: queda como dato del historial (quién respondió
  -- primero y en cuánto tiempo), que escribe su disparador y leen la ficha del supervisor y los expedientes. La lista solo se achica.
  v := pg_temp.usan('\mfirst_response_at\M', array['private.alert_first_response', 'public.supervisor_file', 'public.case_files']);
  r := pg_temp.t(r, 'R12b [C275] nadie nuevo decide con "ya hubo una primera respuesta": use private.alert_hold' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R12i [C288] los tableros de "sin atender" y la fila de la alerta le preguntan a private.alert_hold',
    (select count(*) = 6 from pg_proc p where p.proname in ('supervisor_overview', 'alert_card', 'supervisor_idle_tick', 'supervisors_status', 'supervisor_file', 'sites_attention')
        and p.prosrc ~ '\malert_hold\M'));
  -- Subir por la escalera: solo private.alert_climb. Las demás que ponen el caso con el administrador son actos de una
  -- persona (suben_sin_causa) o el pánico.
  v := pg_temp.usan(pat_sube, suben_sin_causa || array['private.alert_climb']);
  r := pg_temp.t(r, 'R12c [C276] solo private.alert_climb sube una alerta por reloj' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('\mmonitor_at\s*=[^=]', array['private.alert_climb']);
  r := pg_temp.t(r, 'R12d solo private.alert_climb pasa una alerta a monitoreo' || coalesce(' (' || v || ')', ''), v is null);
  -- La llamada que confirma (N8 y N9): quién la acepta y cuánto espera se decide en un solo lugar.
  v := pg_temp.usan('\mcall_(confirmed_at|reason)\s*=[^=]\s*(now\(\)|case|'')', array['public.alert_respond', 'private.attend_tick', 'private.silent_cause_text']);
  r := pg_temp.t(r, 'R12h [C280] la llamada que confirma tiene una sola puerta, public.alert_respond' || coalesce(' (' || v || ')', ''), v is null);
  -- Compromiso caído: una sola dueña cuenta las caídas y decide a quién le suena.
  v := pg_temp.usan('\mhold_fails\s*=[^=]', array['private.alert_hold_failed']);
  r := pg_temp.t(r, 'R12e [C277] solo private.alert_hold_failed cuenta un compromiso caído' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R12e los cuatro que ven caer un compromiso pasan por ella (attend_tick, cover_arrival_tick, cover_alert_sync, post_empty_check)',
    (select count(*) = 4 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('attend_tick', 'cover_arrival_tick', 'cover_alert_sync', 'post_empty_check')
        and p.prosrc ~ '\malert_hold_failed\s*\('));
  -- "Entendido" por persona: lo anota quien responde y lo borra el sonido de un hecho nuevo. Nadie más.
  v := pg_temp.usan('\malert_acks\M', array['public.alert_respond', 'private.alert_ring']);
  r := pg_temp.t(r, 'R12f [C278] el "Entendido" de cada persona solo lo tocan alert_respond y alert_ring' || coalesce(' (' || v || ')', ''), v is null);
  -- Los tiempos de la escalera salen de una sola función. El tiempo anterior (alert_escalation_minutes) queda como
  -- espejo para la app vieja; lo lee todavía public.alert_arrive (plazo de "en el sitio"): deuda, solo se achica.
  v := pg_temp.usan('\malert_escalation_minutes\M', array['public.set_alert_steps', 'public.alert_arrive', 'private.companies_alert_times_guard']);
  r := pg_temp.t(r, 'R12g [C279] nadie nuevo lee el tiempo anterior de escalado: use private.alert_step_minutes' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('\malert_step_(sup|mon)_minutes\M', array['private.alert_step_minutes', 'public.set_alert_steps', 'public.set_alert_escalation', 'private.companies_alert_times_guard']);
  r := pg_temp.t(r, 'R12g los dos tiempos solo los lee private.alert_step_minutes y los escribe public.set_alert_steps' || coalesce(' (' || v || ')', ''), v is null);

  create function private.zz_copia_camino(p_site uuid) returns void language plpgsql as $f$
  begin
    if exists (select 1 from public.shift_events e where e.site_id = p_site and e.needs_arrival) then
      raise exception 'ya va alguien' using errcode = 'CV001';
    end if;
  end $f$;
  r := pg_temp.t(r, 'S11 detecta a quien rechaza "ya va alguien en camino" por su cuenta', pg_temp.usan('CV001', array['private.shift_cover_do']) like '%zz_copia_camino%');

  -- R12: funciones falsas, una por cada cosa que no puede pasar.
  create function private.zz_toma_puesto(p uuid) returns void language plpgsql as $f$
  begin perform 1 from public.site_posts x where x.id = p for no key update skip locked; end $f$;
  create function private.zz_toma_puesto_sql(p uuid) returns setof uuid language sql as $f$
    select x.id from public.sites s join public.site_posts x on x.site_id = s.id where s.id = p for update of x $f$;
  create function private.zz_toma_sitio(p uuid) returns void language plpgsql as $f$
  begin perform 1 from public.sites where id = p for key share nowait; end $f$;
  create function private.zz_toma_persona(p uuid) returns void language plpgsql as $f$
  begin perform 1 from public.profiles pr where pr.id = p for update; end $f$;
  create function private.zz_toma_empresa(p uuid) returns void language plpgsql as $f$
  declare c public.companies%rowtype;
  begin for c in select * from public.companies k where k.id = p for update of k loop null; end loop; end $f$;
  v := pg_temp.toman('site_posts', 'update|no key update|share|key share', array['private.posts_lock']);
  r := pg_temp.t(r, 'S12 C119 detecta a quien toma un puesto por su cuenta, también "skip locked" y en una función sql  [' || coalesce(v, 'nada') || ']', v = 'private.zz_toma_puesto, private.zz_toma_puesto_sql');
  v := pg_temp.toman('sites', 'update|no key update|share|key share', array['private.site_rows_lock']);
  r := pg_temp.t(r, 'S12 C119 detecta a quien toma un sitio por su cuenta  [' || coalesce(v, 'nada') || ']', v = 'private.zz_toma_sitio');
  v := pg_temp.toman('profiles', 'update', '{}') || ' / ' || pg_temp.toman('companies', 'update', '{}');
  r := pg_temp.t(r, 'S12 C119 detecta el "for update" sobre una persona y sobre una empresa  [' || coalesce(v, 'nada') || ']', v = 'private.zz_toma_persona / private.zz_toma_empresa');
  -- C120: sin cada paso, o con el candado después de la fila, la comprobación se pone en rojo.
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'temp_assign_tick';
  r := pg_temp.t(r, 'S12 C120 detecta si al reloj le falta un paso, si el candado espera o si cambian de orden',
    not pg_temp.pasos(replace(w, 'cover_lock(t.site_id, false)', 'cover_lock(t.site_id, true)'))
    and not pg_temp.pasos(replace(w, 'for update skip locked', 'for update'))
    and not pg_temp.pasos(replace(w, 'private.guard_post_held(t.guard_id, t.site_id)', 'private.otra_cosa(t.guard_id)'))
    and not pg_temp.pasos(regexp_replace(w, 'if not private\.cover_lock\(t\.site_id, false\) then\s*continue;\s*end if;', ''))
    and not pg_temp.pasos(regexp_replace(w, '(if not private\.cover_lock\(t\.site_id, false\) then\s*continue;\s*end if;)(.*?for update skip locked;)', '\2 \1'))
    and not pg_temp.pasos(replace(w, 'if not exists (select 1 from public.guard_temp_assignments o', 'if not exists (select 1 from public.guard_sites o')));

  raise exception E'\nINFORME:%', r;
end $$;
