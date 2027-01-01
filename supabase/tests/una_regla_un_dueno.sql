-- Una regla, un dueño (docs/contrato-y-revision.md §7, CLAUDE.md "contrato primero"): falla si una función del esquema
-- public o private reescribe por su cuenta una regla que ya tiene función dueña. Modelo: una_sola_regla_de_hora.sql.
-- Se mira el CÓDIGO de las funciones tal como quedan tras TODAS las migraciones (no el historial de archivos).
--
-- Reglas vigiladas y su dueña:
--   R1 "¿Quién está en este puesto?" (docs/disenos/quien-esta-en-el-puesto.md): dueña private.post_people(puesto), que lee las estancias
--      (R21; C21 de docs/disenos/quien-esta-en-el-puesto.md). Las cinco que antes lo volvían a deducir no existen. Leer las actas o las llegadas para otra cosa (guardarlas, saber qué se
--      entregó, qué turno se cubrió) es de las listas cerradas leen_actas y leen_llegadas: una función nueva falla, y la que deja de
--      leerlas se tacha.
--   R2 Cola de avisos al teléfono: dueña private.push_enqueue. Solo ella inserta en push_outbox (dedupe, vencimiento,
--      teléfono del puesto). Nadie más, nunca.
--   R3 Título "Sin señales...": la dueña de los textos y tiempos es private.presence_limits. Una función nueva que escriba ese
--      título entre comillas falla: para un aviso nuevo de esta familia se agrega a la lista a propósito y se dice en el PR por
--      qué no cabe en presence_limits. Nadie decide con él: qué pasó lo dice alerts.kind (R13).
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
--   R10 "¿Quién lleva esta alerta y hasta qué hora?" (docs/disenos/una-alerta-no-se-calla-gratis.md): la escribe private.alert_commit (y su
--      mano, private.alert_commit_write) y la contesta private.alert_hold. Todo lo que cambia quién va toma el mismo candado, en el mismo
--      orden (private.cover_lock; la llegada, con private.cover_arrive_lock, que suma el sitio que deja; "Me voy", con
--      private.sites_lock). La llegada tiene una sola dueña (private.cover_arrived_apply).
--   R8 "¿Se puede cubrir ESTE TURNO ahora?" (corre, su estado lo admite y a su puesto le falta gente): dueña
--      private.shift_cover_refusal. Nadie más escribe la lista de estados que admiten cubrir, ni los textos del rechazo, ni le
--      pasa un turno a private.cover_allowed (que es la dueña de la pregunta por PUESTO). Los seis que antes tenían su copia
--      (quien guarda, la lista, el tablero, los contactos de la alerta, shift_apply y relief_decide) le preguntan. Tampoco decide
--      nadie por el estado del turno, por su cuenta, que lo cubre (shift_state ... then perform private.shift_cover_do). No ve lo que calcule la app.
--   R11 "Puesto sin guarda" (R19: un puesto vacío siempre tiene su roja, una sola): la abre y la repite private.post_empty_check, que
--      le pregunta a private.post_empty (recorte de private.post_need) si está vacío y desde cuándo. private.duty_end la abre al instante cuando la administración
--      cierra un turno. Nadie más crea una alerta con ese hecho.
--   R12 "¿Quién toma la fila de un puesto o de un sitio, y cómo?" (docs/disenos/candado-del-puesto.md, K1 y K7; casos C119 y C120):
--      dueñas private.posts_lock y private.site_rows_lock, siempre "for no key update" y en orden fijo. Nadie más las toma, de ningún
--      modo, ni toma con "for update" una persona, una empresa o una alerta: ese modo frena a quien solo la menciona, como un SOS o quien
--      guarda una nota (docs/disenos/numero-de-caso-no-es-llave.md, C309). El reloj de los
--      permisos temporales (private.temp_assign_tick) conserva sus cuatro pasos en orden. El orden entre candados y el camino de cada
--      función los mira dos_conexiones/orden_de_candados.sh.
--   R13 "¿Qué hecho es esta alerta?" (docs/disenos/que-hecho-es-una-alerta.md, casos C30, C32 y C42): lo guarda alerts.kind. Solo
--      private.alert_open crea alertas y solo private.alert_fact les cambia el hecho o el título. El título es para mostrarlo:
--      toda función que nombra uno está en la lista cerrada pg_temp.titulos, con cuántas veces y por qué. Para decidir, lea el
--      hecho o la tabla private.alert_kinds.
--   R14 "¿Esta alerta es un caso, y con qué número?" (docs/disenos/numero-de-caso.md, C27): si lo es, lo dice private.alert_is_case, y si
--   R15 "Lo que es parte de la llave de una fila no se cambia" (docs/disenos/numero-de-caso-no-es-llave.md, C305): si otras tablas
--       apuntan a ella, cambiarlo espera a todo el que esté guardando algo suyo, y puede chocar con él. Llave es toda columna de un
--       índice único que cubre la tabla entera. Las anotadas en pg_temp.llaves_vistas no chocan, y ahí dice por qué.
--      nace siéndolo, private.alert_born_case con la tabla private.alert_kinds; las dos las pregunta private.alert_number_last, al
--      final de la acción. El número lo pone private.alert_number. El pánico, que no puede esperar, lo pide al nacer
--      (private.alert_assign_case_no) y en su segundo tiempo (private.panic_finish). Cómo se nombra: private.case_ref.
--   R15 "¿Quién puede ver la foto de perfil de esta persona?" (25 dic): dueña private.can_view_person. La política de lectura de
--      los archivos de avatars y public.person_photos solo le preguntan; ninguna suma por su cuenta a nadie.
--   R16 "¿Quién puede ver las rondas de un sitio, y qué puntos tiene cada una?" (docs/disenos/vista-ver-su-ronda.md, C12): dueñas
--      private.can_see_rounds, que solo le pregunta a private.site_role (R18), y
--      private.patrol_round_point_ids. public.site_rounds les pregunta a las dos. Los puntos que guarda una ronda al abrirse
--      (patrol_rounds.point_ids y points_total) los escribe solo private.trg_patrol_round_points.
--   R17 "¿Cuántos guardas a la vez lleva un puesto?" (25 dic): uno; dueña private.site_post_one_guard.
--   R18 "¿Con qué papel mira y actúa esta persona en este sitio?" (docs/disenos/sitios-al-cubrir-monitoreo.md, C16): para mirar,
--      private.site_role; para actuar, private.acting_role por el sitio y public.alert_view_role por la alerta. Quien cubre
--      monitoreo conserva su rol de supervisor, así que leer el rol de la cuenta contesta mal en un sitio que no es suyo. Toda
--      función que lo lee y toca un sitio, un puesto, un turno, una alerta o un pánico está en la lista cerrada leen_rol, y el
--      diseño dice por qué. Una nueva se suma ahí con su motivo, o mejor: pregunta a la dueña.
--   R19 "¿Está completa esta ronda?" (docs/disenos/ronda-completa.md, C16): qué puntos lleva una nueva, private.patrol_points_for, y solo
--      le pregunta el disparador; si le falta alguno, private.patrol_round_left; para qué ronda es una lectura, private.patrol_round_for;
--      qué rondas hay en curso, private.patrol_open_rounds. En qué ronda caminaba, private.track_round, es otra pregunta: la lectura del GPS
--      no trae punto, así que decide el puesto de su turno (docs/disenos/ubicacion-real-del-guarda.md, C541). Quien cuenta lo leído solo para mostrarlo está en una lista cerrada.
--   R20 "¿A quién le suena una alerta, en qué paso va y cuándo sube?" (docs/disenos/una-alerta-no-se-calla-gratis.md, C32 y C83): los pasos y
--      minutos los dice private.alert_alarm_plan; sube solo private.alert_climb (al nacer, el paso heredado lo pone private.alert_problem);
--      suena solo private.alert_ring; el único reloj es private.alert_ladder_tick. Las columnas cover_* de la alerta son un espejo para las
--      apps viejas: se escriben con el compromiso y nadie decide con ellas. "Ya no vaya" lo escribe solo private.cover_off_text.
--   R23 "¿Cómo está este puesto: pide guarda, está vacío, desde cuándo?" (docs/disenos/estado-del-puesto.md, C18) y "¿desde cuándo dice la alerta
--      lo que dice?" (docs/disenos/avisos-de-las-pruebas-6-y-7.md, C28): lo primero lo junta solo private.post_need. private.post_empty (la alerta),
--      private.post_off_hours (callar fuera de horario) y private.post_state (las pantallas) solo la recortan o la traducen. Lo segundo es
--      alerts.fact_at, que escribe solo private.alert_fact, al empeorar.
--   R21 "¿Quién está en este puesto, desde cuándo y hasta cuándo?", guardado (docs/disenos/estancias-en-el-puesto.md, C19): si una
--      estancia ya terminó lo decide solo private.post_stay_over; la escriben solo private.post_stay_open y private.post_stay_close.
--      Quién está lo contesta private.post_people (R1); en qué sitio y puesto está quien llegó a cubrir, private.cover_place, y
--      preguntárselo al turno es de las listas cerradas preguntan_turno (el puesto) y sitio_del_turno (el sitio); a qué puesto está
--      anotada una persona, private.guard_post_held; quién fue el último y por qué salió, private.post_last_out; si alguien entró después
--      de una hora, private.post_manned_since; si se quedó de un turno al otro, private.shift_double; de qué sitio es un reporte, private.guard_turn_site.
--   R22 "¿Cambió algo en este caso?" (docs/disenos/el-caso-abierto-no-se-pide-solo.md, C25): dueña public.alert_case_stamp. Arma la huella
--      preguntando a las mismas funciones que la pantalla (alert_card, alert_view_role, alert_admin_only, alert_own_panic, alert_rings y
--      alert_return_info): no copia sus reglas, y del pánico no mira la posición. Nadie más arma una huella de una alerta.
--   R24 "¿Este latido queda guardado, el turno es de este teléfono y ya se terminó lo que va después?"
--      (docs/disenos/el-latido-se-guarda-primero.md, C20): guarda el latido y la última ubicación solo private.guard_beat_store; de qué
--      teléfono es el turno lo contesta solo private.duty_phone_says; lo termina solo private.beat_settle, que llaman la que guarda y el
--      reloj private.beat_finish. Nada cuelga de la escritura de la última ubicación.
--   R25 "¿En qué reloj va cada tarea automática, y cómo queda anotada la que falla?" (docs/disenos/relojes-que-comparten-conexion.md, C11 y C18):
--      dueñas private.clock_lap y private.cron_note. Cada tarea está una sola vez: en private.clock_steps o con reloj propio.
--   R29 "¿Hasta cuándo tiene alguien el puesto?" (docs/disenos/ningun-reloj-saca-del-puesto.md, C18; reglas base 27 y 28): hasta que lo entrega, otro
--      lo recibe o administración cierra el turno. Si ya cumplió y no aparece lo dice private.post_people; cuándo suelta su teléfono, private.guard_duty_now.
--   R30 "¿De qué puesto es un turno, cuándo pide guarda el puesto y qué es una cobertura?" (docs/disenos/el-turno-dice-su-puesto.md, C19; reglas base 1,
--      3 y 6): el puesto de un turno lo pone private.shift_fits y lo lee private.shift_post; el horario de un puesto lo da private.post_hours; una
--      cobertura es public.shifts.is_cover, que marca solo public.site_cover_open; la llave del aviso de "no inició", private.late_key.
--   R32 "¿Quién cambia de puesto a un guarda y cuándo se puede?" (docs/disenos/el-puesto-lo-cambia-quien-manda.md, C21; reglas base 1 y 3): dueña
--      public.post_move. Quién puede lo contesta private.can_assign_post; si se puede, private.shift_move_block; lo hace private.shifts_to_post, la
--      única que cambia el puesto de un turno guardado o escribe public.shifts.part_of.
--   R33 "¿Puede esta persona recibir este puesto a esta hora?" (docs/disenos/entra-quien-tiene-turno.md, C28; reglas base 1 a 4): dueña
--      private.post_entry. Qué turnos y envíos tenía alguien a una hora se lo dice private.guard_slots; quién tenía el puesto, private.post_held_at.
--      Recibir e iniciar turno pasan por private.entry_gate. La entrada a un sitio que no es suyo la da solo private.site_access_give, y a quien
--      estaba lo saca solo private.handover_displace, antes de que se escriba la estancia.
--   R34 "¿Quién avisa que alguien llegó y no puede recibir, y quién lo deja entrar antes de su hora?" (docs/disenos/llego-y-no-puede-recibir.md,
--      C11; reglas base 4, 5 y 27): lo avisa solo public.guard_no_entry; el sí lo escribe solo public.shift_early_ok y lo lee private.post_entry;
--      desde cuándo espera lo dice private.waiting_since; el margen del relevo lo cambia solo public.set_site_relief_early. Una alerta que
--      venció sin que nadie la atendiera la cierra private.alert_expire, y solo se lo piden los relojes que saben cuándo vence cada una.
--   R26 "¿Quién decide si hubo falta?" (docs/disenos/quien-decide-la-falta.md, C23 y C39; regla base 36): dueña private.fault_decides. Le
--      preguntan las tres puertas (case_close, case_change y case_consequence_set) y el candado, private.alert_case_sync: nadie más pone un
--      resultado con nombre ni una consecuencia. Si una alerta está por decidir lo contesta solo private.fault_undecided; cómo queda,
--      private.fault_left; desde cuándo una persona la dio por terminada, private.ended_by_person_at.
--   R27 "¿A qué hora pasó algo que mandó un teléfono, y llegó tarde?" (docs/disenos/la-hora-del-toque.md, C15): dueña private.note_hour. La
--      constancia de lo que no se pudo comprobar la escribe solo private.note_take. Nadie más compara una hora que llega de fuera con la
--      del servidor; las excepciones de la lista contestan otra cosa y el diseño dice cuál.
--   R28 "¿Quién lee la versión del guarda sobre una falta?" (docs/disenos/version-del-guarda-en-la-conversacion.md, C21; regla base 36): dueña
--      private.is_fault_reply_recipient, que solo le pregunta a private.fault_decides. Le preguntan las dos tablas que la guardan
--      (alert_messages y case_consequence_events), la tarjeta, los mensajes sin leer y la lista de registros por revisar (private.note_can). En case_consequences no se copia. Al guarda sus
--      funciones le muestran solo lo que escribió él.
--   R29 "¿Entra lo que el teléfono tenía guardado, y a nombre de quién?" (docs/disenos/la-puerta-del-cuaderno.md, C25; regla base 33): dueñas
--      private.note_key_owner (de quién es una llave y para qué horas), private.note_verdict (qué se contesta), private.note_turn (cuántas a la vez),
--      private.note_photo_path (en qué archivo va la foto) y private.note_kinds (qué se acepta). Solo la puerta les pregunta.
--      Y lo que no entró solo (docs/disenos/aplicar-lo-que-no-entro.md): private.note_site (de qué sitio es), private.note_can (quién lo ve, lo aplica o
--      lo deja sin aplicar), private.note_run (la única que lo guarda, para la puerta y para "Aplicar"), private.note_fix (qué le toca a quien revisa,
--      sin decidir la causa) y private.op_alert_done (quita el aviso de algo que al final entró).
--   R35 "¿Quién respondió primero a una alerta, y a qué hora?" (docs/disenos/la-primera-respuesta-de-un-panico.md; regla base 24): dueña
--      private.alert_answered. Le avisan solo el mensaje firmado por una persona (private.alert_first_response) y quien atiende un pánico
--      (public.attend_panic). Los demás la leen.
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

-- R13: el código sin comentarios.
create function pg_temp.limpio(src text) returns text language sql as $f$
  select regexp_replace(regexp_replace(src, '/\*.*?\*/', ' ', 'g'), '--[^\n]*', ' ', 'g') $f$;
-- R13: ¿alguna orden de cambio sobre las alertas escribe el hecho o el título? Mira solo lo que va entre "set" y su "from", "where" o
-- "returning" (fuera de paréntesis y de comillas), de a una columna o varias a la vez, y lo que un disparador le pone a la fila nueva.
create function pg_temp.cambia_hecho(src text, disparador boolean) returns boolean language plpgsql as $f$
declare s text; m text[]; c text; d int; parte text; izq text;
begin
  s := regexp_replace(pg_temp.limpio(src), '''(?:[^'']|'''')*''', '''''', 'g');
  if disparador and s ~* '\mnew\.(title|kind)\s*:?=(?!=)' and s !~* '\mif\M[^;]*\mnew\.(title|kind)\s*=[^;]*\mthen\M' then return true; end if;
  if disparador and s ~* '\mnew\.(title|kind)\s*:=' then return true; end if;
  if s ~* '\mmerge\s+into\s+(only\s+)?(public\.)?"?alerts\M' then return true; end if;
  for m in select regexp_matches(s, '\mupdate\s+(?:only\s+)?(?:public\.)?"?alerts"?\M(?:\s+(?:as\s+)?(?!set\M)\w+)?\s+set\s+(.*?)(?=\mupdate\s+(?:only\s+)?(?:public\.)?"?alerts|$)', 'gi') loop
    parte := ''; d := 0;
    for i in 1..length(m[1]) loop
      c := substr(m[1], i, 1);
      if c = '(' then d := d + 1; elsif c = ')' then d := d - 1; end if;
      exit when d < 0 or c = ';' or (d = 0 and substr(m[1], i) ~* '^(from|where|returning)\M' and substr(m[1], greatest(i - 1, 1), 1) ~ '\s');
      parte := parte || c;
      -- Lo que queda a la izquierda de cada "=" de primer nivel: una columna, o varias entre paréntesis.
      if c = ',' and d = 0 then parte := left(parte, -1) || E'\n'; end if;
    end loop;
    foreach izq in array string_to_array(parte, E'\n') loop
      if split_part(izq, '=', 1) ~* '\m(title|kind)\M' then return true; end if;
    end loop;
  end loop;
  return false;
end $f$;
-- R15: qué función cambia una columna de la llave de una tabla a la que otras apuntan.
create table pg_temp.llaves_vistas (cambio text primary key, porque text not null);
insert into pg_temp.llaves_vistas values
  ('alerts.source_id en public.report_rejected_op', 'el aviso es del propio guarda y todas las alertas llevan ese dato: el índice no se puede limitar'),
  ('patrol_points.code en public.patrol_regenerate_code', 'un administrador cambia un solo punto y no toca nada más: puede esperar, no cruzarse');
create function pg_temp.cambian_llave() returns text language sql as $f$
  with llave as (
    select distinct i.indrelid as tabla, c.relname::text as nombre, a.attname::text as columna
      from pg_index i join pg_class c on c.oid = i.indrelid join pg_namespace n on n.oid = c.relnamespace
      join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any (i.indkey) and a.attnum > 0
     where n.nspname in ('public', 'private') and i.indisunique and i.indpred is null and i.indexprs is null
       and exists (select 1 from pg_constraint f where f.contype = 'f' and f.confrelid = i.indrelid)),
  funcion as (
    select p.oid, n.nspname || '.' || p.proname as nombre, lower(regexp_replace(p.prosrc, '--[^\n]*', '', 'g')) as texto
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prokind in ('f', 'p')),
  cambio as (
    select f.nombre as funcion, m[1] as tabla, m[2] as puesto
      from funcion f, regexp_matches(f.texto, '\mupdate\s+(?:only\s+)?(?:public\.|private\.)?"?(\w+)"?(?:\s+(?:as\s+)?(?!set\M)\w+)?\s+set\s+([^;]*?)(?:\mwhere\M|;|$)', 'g') m)
  select string_agg(x.que, ', ' order by x.que collate "C") from (
    select distinct l.nombre || '.' || l.columna || ' en ' || c.funcion as que from llave l join cambio c on c.tabla = l.nombre
     where c.puesto ~ ('(^|,)\s*' || l.columna || '\s*=') or c.puesto ~ ('^\s*\([^()]*\m' || l.columna || '\M[^()]*\)\s*=')
    union
    select distinct l.nombre || '.' || l.columna || ' en ' || f.nombre from llave l
      join pg_trigger g on g.tgrelid = l.tabla and not g.tgisinternal and (g.tgtype & 16) = 16 and (g.tgtype & 2) = 2 join funcion f on f.oid = g.tgfoid
     where f.texto ~ ('\mnew\.' || l.columna || '\s*:?=[^=]') and f.texto ~ ('(^|;|\mthen|\melse|\mbegin)\s*new\.' || l.columna || '\s*:?=')) x
   where not exists (select 1 from pg_temp.llaves_vistas v where v.cambio = x.que) $f$;
-- R14: quién hace por su cuenta algo del número de caso, y qué.
create function pg_temp.numeran() returns text language sql as $f$
  select string_agg(que || ': ' || quien, '; ' order by n) from (
    select n, que, (select string_agg(s.nspname || '.' || p.proname, ', ' order by s.nspname, p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
                     where s.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~* patron and s.nspname || '.' || p.proname <> all (duenas)) as quien
      from (values
        (1, 'pide un número', '\mnext_case_no"?\s*\(', array['private.alert_assign_case_no', 'private.alert_number', 'private.panic_finish']),
        (2, 'pone un número', '(\mset|,)\s*case_no\s*=|\mnew\.case_no\s*:?=(?!=)', array['private.alert_assign_case_no', 'private.alert_number', 'private.panic_finish']),
        (3, 'manda a numerar', '\malert_number"?\s*\(', array['private.alert_number_last', 'private.alert_number_tick', 'public.alert_case_open']),
        (4, 'pregunta si es un caso', '\malert_(is|born)_case"?\s*\(|\mborn_case\M', array['private.alert_number_last', 'private.alert_born_case', 'private.panic_finish']),
        (5, 'decide si es un caso', '\mfault_type\s+is\s+not\s+null', array['private.alert_is_case']),
        (6, 'nombra el caso', '#''\s*\|\|', array['private.case_ref', 'private.hand_cut_note', 'public.alert_case_open'])) l(n, que, patron, duenas)) x
   where quien is not null $f$;
-- R17: quién lee cuántos guardas a la vez lleva un puesto (función o vista), qué restricción lo limita, y quién sobra en la lista.
create function pg_temp.deciden_cupo(lista text[]) returns text language sql as $f$
  with leen as (
    select n.nspname || '.' || p.proname as quien from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~ '\mguards_on_duty\M'
    union select schemaname || '.' || viewname from pg_views where schemaname in ('public', 'private') and definition ~ '\mguards_on_duty\M')
  select string_agg(x, '; ' order by n) from (
    select 1, 'lee: ' || string_agg(quien, ', ' order by quien) from leen where quien <> all (lista)
    union all select 2, 'limita: ' || string_agg(c.conname, ', ' order by c.conname) from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any (c.conkey)
               where c.conrelid = 'public.site_posts'::regclass and a.attname = 'guards_on_duty' and c.contype <> 'n'
    union all select 3, 'ya no lee y sigue en la lista: ' || string_agg(l, ', ' order by l) from unnest(lista) l where l not in (select quien from leen)) y(n, x)
   where x is not null $f$;
-- R22: qué le falta preguntar a la huella del caso, qué lee de más, y quién más arma una huella de una alerta.
create function pg_temp.huella_mal(src text) returns text language sql as $f$
  select nullif(concat_ws('; ',
    'no pregunta: ' || (select string_agg(f, ', ' order by f) from unnest(array['alert_card', 'alert_view_role', 'alert_admin_only', 'alert_own_panic', 'alert_rings', 'alert_return_info']) f
                         where pg_temp.limpio(src) !~ ('\mpublic\.' || f || '\(')),
    case when pg_temp.limpio(src) !~ '\mto_jsonb\s*\(\s*a\s*\)' then 'no mira la fila de la alerta' end,
    'lee de más: ' || (select string_agg(x[1], ', ') from regexp_matches(pg_temp.limpio(src), '\m(pos_\w+|push_outbox|alert_returns|to_jsonb\(p\))', 'g') x),
    'otra huella: ' || (select string_agg(n.nspname || '.' || p.proname, ', ' order by 1) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                         where n.nspname in ('public', 'private') and p.proname <> 'alert_case_stamp'
                           and pg_temp.limpio(p.prosrc) ~* '\mmd5\s*\(\s*(\(?\s*select\M|(pg_catalog\.)?(jsonb?_|to_jsonb?|string_agg|array_to_string|concat))' and pg_temp.limpio(p.prosrc) ~ '\malert_messages\M|\malert_case_events\M|to_jsonb\s*\(\s*a\s*\)')), '') $f$;
-- R13: quién nombra un título, cuántas veces y por qué. Una función nueva, o una mención más en una de estas, sale en rojo.
create temp table titulos (funcion text primary key, veces int not null, razon text not null);
insert into pg_temp.titulos values
    ('private.alert_case_auto_event', 1, 'solo lo muestra'),
    ('private.alert_cause_resume', 4, 'solo lo muestra'),
    ('private.alert_climb', 2, 'solo lo muestra'),
    ('private.alert_commit', 6, 'solo lo muestra'),
    ('private.alert_fact', 3, 'dueña: cambia el título junto con el hecho'),
    ('private.alert_one_case', 5, 'copia el título a los avisos juntados y al historial del caso, y lo pasa a la dueña'),
    ('private.alert_open', 2, 'dueña: crea la alerta con el título que le dan'),
    ('private.alert_post_name', 1, 'mira si el título ya nombra el puesto, para no escribirlo dos veces'),
    ('private.alert_return_case', 2, 'solo lo muestra'),
    ('private.alert_return_join', 1, 'solo lo muestra'),
    ('private.alert_return_settle', 2, 'solo lo muestra'),
    ('private.alert_ring', 3, 'solo lo muestra'),
    ('private.cover_arrived_apply', 3, 'solo lo muestra'),
    ('private.cover_failed_open', 1, 'dice el título que se verá'),
    ('private.cover_link', 2, 'solo lo muestra'),
    ('private.cover_off_notify', 1, 'otro título: no es el de una alerta'),
    ('private.duty_end', 8, 'dice el título que se verá y lo copia a los avisos juntados'),
    ('private.duty_fault_case', 2, 'dice el título que se verá'),
    ('private.duty_phone_check', 2, 'dice el título que se verá'),
    ('private.emergency_gap_tick', 1, 'dice el título que se verá'),
    ('private.entry_alert_open', 3, 'dice el título que se verá'),
    ('private.entry_insert', 1, 'dice el título que se verá'),
    ('private.hand_cut_after_close', 2, 'dice el título que se verá'),
    ('private.location_flag', 2, 'dice el título que se verá'),
    ('private.monitor_gap_tick', 1, 'dice el título que se verá'),
    ('private.outside_to_case', 1, 'solo lo muestra'),
    ('private.overstay_tick', 2, 'dice el título que se verá'),
    ('private.panic_create', 3, 'dice el título que se verá'),
    ('private.panic_message_notify', 1, 'solo lo muestra'),
    ('private.panic_ring', 10, 'otro título: no es el de una alerta'),
    ('private.patrol_missed_alert', 5, 'dice el título que se verá'),
    ('private.patrol_record', 5, 'dice el título que se verá'),
    ('private.phone_sleep_check', 1, 'dice el título que se verá'),
    ('private.photo_request_alert', 1, 'dice el título que se verá'),
    ('private.photo_request_guard_msg', 1, 'solo lo muestra'),
    ('private.photo_request_outcome', 7, 'dice el título que se verá'),
    ('private.photo_tick', 3, 'dice el título que se verá'),
    ('private.post_empty_check', 1, 'dice el título que se verá'),
    ('private.post_guard_back', 3, 'dice el título que se verá'),
    ('private.post_no_shift_tick', 1, 'dice el título que se verá'),
    ('private.post_short_tick', 1, 'dice el título que se verá'),
    ('private.presence_check', 3, 'dice el título que se verá'),
    ('private.presence_just_track', 4, 'lo copia a la justificación y arma la llave que evita dos avisos iguales en un turno'),
    ('private.presence_rule', 1, 'otro título: no es el de una alerta'),
    ('private.push_enqueue', 2, 'otro título: no es el de una alerta'),
    ('private.relief_tick', 2, 'dice el título que se verá'),
    ('private.shift_end_close', 1, 'copia el título a los avisos juntados'),
    ('private.shift_end_tick', 1, 'dice el título que se verá'),
    ('private.shift_location_tick', 6, 'dice el título que se verá'),
    ('private.start_tick', 2, 'dice el título que se verá'),
    ('private.submit_handover_do', 6, 'dice el título que se verá'),
    ('private.supervisor_idle_tick', 3, 'dice el título que se verá'),
    ('private.verification_alert', 1, 'dice el título que se verá'),
    ('public.add_log_entry', 1, 'dice el título que se verá'),
    ('public.alert_arrive', 2, 'solo lo muestra'),
    ('public.alert_case_open', 1, 'solo lo muestra'),
    ('public.alert_reply', 2, 'solo lo muestra'),
    ('public.alert_respond', 2, 'solo lo muestra'),
    ('public.alert_unread', 3, 'solo lo muestra'),
    ('public.case_consequence_answer', 1, 'solo lo muestra'),
    ('public.case_consequence_set', 1, 'solo lo muestra'),
    ('public.case_change', 1, 'solo lo muestra'),
    ('public.case_close', 2, 'solo lo muestra'),
    ('public.case_escalate', 1, 'solo lo muestra'),
    ('public.case_files', 2, 'solo lo muestra'),
    ('public.case_reopen', 1, 'solo lo muestra'),
    ('public.close_shift_absence', 1, 'dice el título que se verá'),
    ('public.fault_reply', 1, 'solo lo muestra'),
    ('public.guard_alert_threads', 2, 'solo lo muestra'),
    ('public.guard_context', 2, 'solo lo muestra'),
    ('public.guard_faults', 2, 'solo lo muestra'),
    ('public.guard_no_entry', 1, 'dice el título que se verá'),
    ('public.guard_phone_claim', 1, 'dice el título que se verá'),
    ('public.my_cover_off', 2, 'otro título: no es el de una alerta'),
    ('public.my_notices', 2, 'otro título: no es el de una alerta'),
    ('public.novelty_to_incident', 1, 'dice el título que se verá'),
    ('public.photo_cannot_leave', 1, 'dice el título que se verá'),
    ('public.photo_submit', 1, 'dice el título que se verá'),
    ('public.publish_notice', 8, 'otro título: no es el de una alerta'),
    ('public.report_phone_setup', 3, 'dice el título que se verá'),
    ('public.report_rejected_op', 5, 'dice el título que se verá'),
    ('public.request_works_permit', 1, 'dice el título que se verá'),
    ('public.save_site', 4, 'otro título: no es el de una alerta'),
    ('public.site_alert_timing_history', 1, 'otro título: no es el de una alerta'),
    ('public.site_alert_timings', 1, 'otro título: no es el de una alerta'),
    ('public.site_alerts_off', 1, 'otro título: no es el de una alerta'),
    ('public.site_notices_admin', 2, 'otro título: no es el de una alerta'),
    ('public.submit_incident_report', 2, 'dice el título que se verá'),
    ('public.supervisor_file', 4, 'solo lo muestra'),
    ('public.web_listen', 2, 'otro título: no es el de una alerta');
-- R15: quién hace por su cuenta algo de la escalera, y qué. Y lo mismo al revés: qué dueña ya no lo hace.
create temp table escalera (n int primary key, que text not null, patron text not null, duenas text[] not null);
insert into pg_temp.escalera values
  (1, 'cambia el paso', '(\mset|,)\s*step\s*=|\mnew\.step\s*:?=(?!=)', array['private.alert_climb', 'private.alert_problem']),
  (2, 'la pasa a administración', '(\mset|,)\s*case_state\s*=[^;]{0,120}''escalated''(?!\s+into)|\mnew\.case_state\s*:=\s*''escalated''',
      array['private.alert_climb', 'private.alert_problem', 'private.panic_case_to_admin']),
  (3, 'escribe el compromiso', '(\mset|,)\s*attend_\w+\s*=|\m\w+\.attend_\w+\s*:=',
      -- El pánico tiene su propio motor; al reabrir un caso, el compromiso de antes se borra y quién va lo dice alert_who_goes, como al nacer.
      array['private.alert_commit', 'private.alert_commit_write', 'private.alert_problem', 'private.alert_who_goes', 'private.panic_arrive_do', 'private.panic_help_tick', 'public.attend_panic', 'public.case_reopen']),
  (4, 'lee el espejo', '\mcover_(state|by|name|eta|since)\M',
      -- cover_arrived_apply lo muestra: el nombre de quien llegó. Al reabrir un caso, case_reopen lo borra, y alert_true_color lo mira solo para
      -- saber si a una que se cerró antes la había pintado de amarillo quien la cubría.
      array['private.alert_commit', 'private.alert_commit_write', 'private.alert_who_goes', 'private.cover_arrived_apply', 'private.alert_true_color', 'public.case_reopen']),
  (5, 'decide si ya venció', '\mattend_eta\s*[<>]=?\s*now|now\(\)\s*[<>]=?\s*(\w+\.)?attend_eta', array['private.alert_hold', 'private.alert_ladder_tick', 'private.alert_problem']),
  (6, 'lee los pasos', '\m(alert_alarm_steps|site_alert_steps)\M',
      -- Las que muestran o guardan la tarjeta "A quién le suena y cuándo".
      array['private.alert_alarm_plan', 'private.alert_row', 'public.alert_catalog', 'public.set_site_alert_steps', 'public.site_alert_steps']),
  -- La puerta (R33) contesta otra pregunta a quien igual fue y quiere recibir: quién tiene el puesto ahora.
  (7, 'escribe "Ya no vaya"', 'Ya no vaya', array['private.cover_off_text', 'private.post_entry']),
  -- Todo lo que manda un aviso al teléfono. Una función nueva que mande uno tiene que entrar aquí a propósito: si es una alerta, no entra
  -- (la hace sonar private.alert_ring).
  (8, 'manda un aviso', '\mpush_enqueue\s*\(', array['public.post_move', 'public.guard_no_entry', 'public.shift_early_ok', 'private.alert_ring', 'private.alert_case_auto_event', 'private.alert_return_settle', 'private.cover_arrive_do', 'private.cover_arrived_apply', 'private.cover_keep',
      'private.cover_off_notify', 'private.entry_alert_open', 'private.entry_apply_pass', 'private.handover_displace', 'private.monitor_gap_tick', 'private.on_account_deactivated',
      'private.overstay_tick', 'private.panic_arrive_do', 'private.panic_message_notify', 'private.panic_ring', 'private.patrol_alarm_missed', 'private.patrol_notify',
      'private.photo_notify_one', 'private.photo_remind_due', 'private.photo_request_guard_msg', 'private.photo_request_outcome', 'private.presence_check',
      'private.relief_coverage_notify', 'private.relief_notify_due', 'private.shift_cover_do', 'private.start_tick', 'private.works_rejected_notify', 'public.alert_arrive',
      'public.alert_reply', 'public.alert_respond', 'public.attend_panic', 'public.case_change', 'public.case_close', 'public.case_consequence_answer',
      'public.case_consequence_set', 'public.case_escalate', 'public.case_reopen', 'public.cover_cant_arrive', 'public.duty_close_by_admin', 'public.entry_resident_reply',
      'public.fault_reply', 'public.password_reset_effects', 'public.phone_request', 'public.publish_notice', 'public.push_test_self', 'public.relief_ack',
      'public.submit_incident_report']),
  -- Qué termina una alerta lo dice una función por cada hecho: private.cover_ends (alguien cubre), private.start_ends (su guarda inició) y
  -- private.handover_ends (alguien recibió o entregó). La abierta se cierra y la reabierta se mira con la misma: quien no pregunte, decide aparte.
  (9, 'pregunta si iniciar turno o entregar termina la alerta', '\m(start_ends|handover_ends)\M', array['private.alert_who_goes', 'private.late_start_close', 'private.shift_end_close']);
create function pg_temp.escalan(de_mas boolean) returns text language sql as $f$
  select string_agg(l.que || ': ' || q.quien, '; ' order by l.n) from pg_temp.escalera l
   cross join lateral (select case when de_mas then
       (select string_agg(s.nspname || '.' || p.proname, ', ' order by s.nspname, p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~ l.patron and s.nspname || '.' || p.proname <> all (l.duenas))
     else (select string_agg(d, ', ' order by d) from unnest(l.duenas) d where not exists (select 1 from pg_proc p join pg_namespace s on s.oid = p.pronamespace
         where s.nspname || '.' || p.proname = d and pg_temp.limpio(p.prosrc) ~ l.patron)) end as quien) q
   where q.quien is not null $f$;
create function pg_temp.titulos_de_mas() returns text language sql as $f$
  select string_agg(coalesce(h.f, t.funcion) || ' (' || coalesce(h.n, 0) || ' veces, en la lista ' || coalesce(t.veces::text, 'no está') || ')', ', ' order by coalesce(h.f, t.funcion))
    from (select n.nspname || '.' || p.proname as f, sum((select count(*) from regexp_matches(pg_temp.limpio(p.prosrc), 'title', 'gi')))::int as n
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') group by 1) h
    full join pg_temp.titulos t on t.funcion = h.f
   where coalesce(h.n, 0) <> coalesce(t.veces, 0) $f$;
create function pg_temp.cambian_hecho() returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.prokind in ('f', 'p')
     and pg_temp.cambia_hecho(p.prosrc, exists (select 1 from pg_trigger g where g.tgfoid = p.oid and g.tgrelid = 'public.alerts'::regclass)) $f$;
-- R26: quién decide una falta por su cuenta, y qué. Las que siguen escribiendo un hecho (alguien llegó al puesto, la foto no se tomó) van con su nombre.
create temp table falta (n int primary key, que text not null, patron text not null, duenas text[] not null);
insert into pg_temp.falta values
  (1, 'pone un resultado con nombre', '(\mset|,)\s*(closed_by|case_outcome|fault_type)\s*=(?!\s*(null\M|''justified''))|\mnew\.(closed_by|case_outcome|fault_type)\s*:=(?!\s*(null\M|''justified''|old\.))',
      array['public.case_close', 'public.case_change', 'private.alert_case_sync']),
  (2, 'pone una consecuencia', '\m(insert\s+into|update|delete\s+from)\s+(only\s+)?(public\.)?case_consequences\M',
      -- case_consequence_answer guarda lo que contesta el guarda; consequence_void_on_change anula la que había al reabrir o corregir el caso.
      array['public.case_consequence_set', 'public.case_consequence_answer', 'private.consequence_void_on_change']),
  (3, 'dice si es la administración', '\msuggested_fault\s+is\s+(not\s+)?null[^;]*is_admin_of|is_admin_of[^;]*\msuggested_fault\s+is\s+(not\s+)?null', array['private.fault_decides']),
  (4, 'dice si está por decidir', '\mreview_pending\M[^;]*''cumplido''|''cumplido''[^;]*\mreview_pending\M|\mreview_pending\M(?!\s*:?=)[^;]*\mresolved_at\s+is\s+not\s+null|\mresolved_at\s+is\s+not\s+null[^;]*\mreview_pending\M(?!\s*:?=)',
      -- cover_arrived_apply y cover_release escriben el hecho: alguien llegó a cubrir y el que faltó no estaba.
      array['private.fault_undecided', 'private.cover_arrived_apply', 'private.cover_release']),
  (5, 'la deja por decidir', '\mreview_pending\s*:?=\s*(true|case)',
      array['private.fault_left', 'private.cover_arrived_apply', 'private.cover_release', 'private.photo_request_outcome']),
  (6, 'dice quién la terminó', '\mresolved_by\s+is\s+(not\s+)?null', array['private.ended_by_person_at', 'private.alert_case_sync']),
  -- C60: las dos puertas del guarda le preguntan a private.fault_hears; ninguna mira por su cuenta si ya hay una falta.
  (7, 'dice si el guarda puede dar su versión', '\mfrom\s+public\.alert_case_events\s+(\w+\s+)?where[^;]*\moutcome\s*=\s*''fault''\s*\)\s*then', array['private.fault_hears']),
  (8, 'le avisa al guarda que le reportaron algo', 'fault_pending:', array['private.alert_case_auto_event']);
create function pg_temp.deciden_falta() returns text language sql as $f$
  select string_agg(f.que || ': ' || q.quien, '; ' order by f.n) from pg_temp.falta f, lateral (
    select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname) as quien from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~ f.patron and n.nspname || '.' || p.proname <> all (f.duenas)) q where q.quien is not null $f$;
-- Qué dueña de esas listas ya no lo hace, y qué puerta dejó de preguntar.
create function pg_temp.falta_sobra() returns text language sql as $f$
  select string_agg(d || ' ya no ' || f.que, ', ' order by f.n, d) from pg_temp.falta f, unnest(f.duenas) d where not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname || '.' || p.proname = d and pg_temp.limpio(p.prosrc) ~ f.patron) $f$;
create function pg_temp.falta_puertas() returns text language sql as $f$
  select string_agg(x, ', ' order by x) from unnest(array['case_close', 'case_change', 'case_consequence_set', 'fault_reply', 'guard_faults']) x
   where x like 'case%' and not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = x and pg_temp.limpio(p.prosrc) ~ 'if not private\.fault_decides\(a, (p_outcome|''fault'')\) then')
     or x in ('fault_reply', 'guard_faults') and not exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = x and pg_temp.limpio(p.prosrc) ~ 'private\.fault_hears\(') $f$;
-- El candado: todo cierre con nombre le pregunta a la dueña, y todo "la vi" de una persona con una falta de por medio la deja por decidir. Nada más
-- mueve esa respuesta, y corre en cada cambio de una alerta.
create function pg_temp.candado_falta(codigo text) returns boolean language sql as $f$
  select c ~ 'if new\.case_state = ''closed'' and new\.closed_by is not null then v_leave := not private\.fault_decides\(old, new\.case_outcome\);'
     and c ~ 'elsif new\.reviewed_at is not null and old\.reviewed_at is null then v_leave := case when new\.reviewed_by is null then v_undecided else v_fault end;'
     and c ~ 'v_undecided := private\.fault_undecided\(old\); v_fault := v_undecided or coalesce\(old\.suggested_fault, new\.suggested_fault\) is not null;'
     and (select count(*) from regexp_matches(c, 'v_leave (boolean )?:=', 'g')) = 4 and c ~ 'if v_leave then'
    from (select regexp_replace(pg_temp.limpio(codigo), '\s+', ' ', 'g') as c) q $f$;
-- R28: lo que está mal en quién lee la versión del guarda. Nada = todo bien.
create function pg_temp.version_abierta() returns text language sql as $f$
  select string_agg(x, '; ' order by x) from (
    select 'la tabla ' || t.tabla || ' no le pregunta a la dueña' as x
      from (values ('alert_messages', 'fault_reply', 'author_id'), ('case_consequence_events', 'disagreed', 'actor_id')) t (tabla, clase, autor)
     where (select count(*) from pg_policies p where p.schemaname = 'public' and p.tablename = t.tabla and p.permissive = 'PERMISSIVE' and p.cmd in ('SELECT', 'ALL')) <> 1
        or not exists (select 1 from pg_class c where c.oid = ('public.' || t.tabla)::regclass and c.relrowsecurity)
        or not exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = t.tabla and p.cmd = 'SELECT' and regexp_replace(p.qual, '\s+', '', 'g') like
             'CASEWHEN(kind=''' || t.clase || '''::text)THEN((' || t.autor || '=(SELECTauth.uid()ASuid))ORprivate.is_fault_reply_recipient(alert_id))ELSE%')
    union all select 'la dueña contesta por su cuenta' from pg_proc p where p.oid = 'private.is_fault_reply_recipient(uuid)'::regprocedure
       and regexp_replace(pg_temp.limpio(p.prosrc), '\s+', '', 'g') <> 'selectexists(select1frompublic.alertsawherea.id=p_alert_idandprivate.fault_decides(a,''fault''))'
    union all select n.nspname || '.' || p.proname || case
             when p.proname in ('alert_unread', 'alert_card_fault', 'note_can') then ' ya no le pregunta a la dueña'
             when p.proname in ('guard_faults', 'guard_alert_threads') then ' muestra la que escribió otro'
             else ' lee mensajes con permisos propios' end
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace, lateral (select regexp_replace(pg_temp.limpio(p.prosrc), '\s+', ' ', 'g') as c) q
     where n.nspname in ('public', 'private') and case
             when p.proname in ('alert_unread', 'alert_card_fault', 'note_can') then q.c !~ 'private\.is_fault_reply_recipient\('
             when p.proname = 'guard_faults' then q.c !~ 'm\.kind = ''fault_reply'' and m\.author_id = \(select auth\.uid\(\)\)' or q.c ~ 'c\.guard_comment'
             when p.proname = 'guard_alert_threads' then (select count(*) from regexp_matches(q.c, 'from public\.alert_messages m', 'g'))
               <> 1 + (select count(*) from regexp_matches(q.c, '\(m\.kind <> ''fault_reply'' or m\.author_id = \(select auth\.uid\(\)\)\)', 'g'))
             -- Las demás que leen el texto de los mensajes o de los desacuerdos sin pasar por el permiso de quien mira. Ninguna se lo muestra a nadie: la que
             -- busca el desacuerdo de quien pregunta, y las cuatro que buscan su propio texto para no escribirlo dos veces.
             else p.prosecdef and q.c ~ '(from|join) public\.(alert_messages|case_consequence_events)\M' and q.c ~ '\m(m|e|x|z)\.(body|note)\M|to_jsonb?\((m|e|x|z)\)'
               and (q.c ~ '(from|join) public\.alert_messages\M' and q.c ~ '\mbody\M|to_jsonb' or q.c ~ '(from|join) public\.case_consequence_events\M')
               and n.nspname || '.' || p.proname <> all (array['private.consequence_disagreement', 'private.alert_case_sync', 'private.alert_nobody', 'private.late_start_close', 'public.alert_respond']) end
    union all select n.nspname || '.' || p.proname || ' copia la versión en la consecuencia' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~* '\mguard_comment\s*=(?!\s*null\M)|insert\s+into\s+(public\.)?case_consequences\s*\([^)]*\mguard_comment\M'
    union all select 'la consecuencia admite otra vez la versión' where not exists (select 1 from pg_constraint k where k.conrelid = 'public.case_consequences'::regclass
       and k.contype = 'c' and k.convalidated and pg_get_constraintdef(k.oid) = 'CHECK ((guard_comment IS NULL))')
  ) q $f$;
-- C42: las reglas de la copia sin datos personales. La prueba corre desde la raíz del repositorio.
\set reglas `cat ci/anonimizar-reglas.tsv`
select set_config('prueba.reglas', :'reglas', false) \g /dev/null
-- R15: políticas que dejan LEER archivos de avatars y no son exactamente "este bucket y lo que diga la dueña". Las que dejan leer sin
-- nombrar ningún bucket también abren avatars.
create function pg_temp.deciden_foto() returns text language sql as $f$
  select string_agg(policyname, ', ' order by policyname) from pg_policies
   where schemaname = 'storage' and tablename = 'objects' and permissive = 'PERMISSIVE' and cmd in ('SELECT', 'ALL')
     and (qual ~ 'avatars' or qual !~ 'bucket_id = ''[a-z_]+''::text')
     and regexp_replace(qual, '\s+', '', 'g') <> '((bucket_id=''avatars''::text)ANDprivate.can_view_person(private.try_uuid((storage.foldername(name))[1])))' $f$;
-- R16: site_rounds pregunta primero y corta, y sus puntos son los de la dueña; can_see_rounds es una pregunta a private.site_role y nada más.
create function pg_temp.rondas_pregunta(codigo text) returns boolean language sql as $f$
  select pg_temp.limpio(codigo) ~ 'begin\s+if not private\.can_see_rounds\(p_site\) then\s+raise exception'
     and pg_temp.limpio(codigo) ~ 'where p\.id in \(select private\.patrol_round_point_ids\(r\.id\)\)\) x\s'
     and pg_temp.limpio(codigo) !~ 'point_ids\M(?!\()' $f$;
create function pg_temp.rondas_decide(codigo text) returns boolean language sql as $f$
  select regexp_replace(pg_temp.limpio(codigo), '\s+', '', 'g') = 'selectprivate.site_role(p_site)isnotnull' $f$;
-- R18: con qué papel se mira un sitio es esa cuenta y ninguna otra.
create function pg_temp.papel_decide(codigo text) returns boolean language sql as $f$
  select regexp_replace(pg_temp.limpio(codigo), '\s+', '', 'g') = 'selectcasewhenprivate.photo_manages_site(p_site)then''manager'''
    || 'whenexists(select1frompublic.sitesswheres.id=p_siteands.company_id=private.monitor_company()'
    || 'andprivate.module_on(s.company_id,''monitoreo''))then''monitor''end' $f$;
-- R18: quién lee el rol de la cuenta y toca un sitio, un puesto, un turno, una alerta o un pánico.
create function pg_temp.leen_el_rol() returns text[] language sql as $f$
  select coalesce(array_agg(distinct q), '{}') from (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prokind = 'f') f
   where (c ~ 'private\.(user_role|monitor_company|alert_actor_role)\s*\(' or (c ~ 'public\.profiles' and c ~ '\mrole\M'))
     and c ~* '(site|post|shift|alert|panic)' $f$;
-- R18: de la lista "función > a quién le pregunta", las que no le preguntan (o no existen).
create function pg_temp.no_preguntan(lista text[]) returns text language sql as $f$
  select string_agg(x, ', ' order by x) from unnest(lista) x
   where not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                      where n.nspname || '.' || p.proname = split_part(x, ' > ', 1)
                        and strpos(pg_temp.limpio(p.prosrc), split_part(x, ' > ', 2) || '(') > 0) $f$;
-- R16: quién escribe los puntos que guarda una ronda, en un cambio de la tabla o en un disparador.
create function pg_temp.escriben_puntos() returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~* '(\mset|,)\s*"?point_ids"?\s*=|\mnew\."?point_ids"?\s*:?=(?!=)|insert\s+into\s+(public\.)?"?patrol_rounds"?\s*\([^)]*\mpoint_ids\M' $f$;
-- R19: quién escribe el total de una ronda, quién mira lo leído en una, quién busca la ronda de una lectura y quién llama a cada dueña.
create function pg_temp.ronda_completa() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private') and p.prosrc ~* 'patrol_|point_ids|points_total')
  select concat_ws('; ',
    'escribe el total: ' || (select string_agg(q, ', ' order by q) from f
       where c ~* '(\mset\M|,)\s*points_total\s*=|\mnew\.points_total\s*:?=(?!=)|insert\s+into\s+public\.patrol_rounds\s*\([^)]*\mpoints_total\M'),
    'mira lo leído en una ronda: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mpatrol_scans\M' and c ~* '(?<!attempt_)\mround_id\s*=\s*\w'),
    'busca la ronda de una lectura: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mpatrol_rounds\M' and c ~* '\mdue_at\s*<=\s*(?!now\(\)|new\.)\w'),
    'pide los de una nueva: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.patrol_points_for\s*\('),
    'pide lo que falta: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.patrol_round_left\s*\('),
    'pide la ronda de una lectura: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.patrol_round_for\s*\('),
    'pide las que hay en curso: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.patrol_open_rounds\s*\('),
    'cierra una ronda sin preguntar: ' || (select string_agg(q, ', ' order by q) from f
       where c ~* 'update\s+public\.patrol_rounds\M((?!\mwhere\M)[^;])*\mstatus\s*=\s*''(done|missed)''' and c !~* 'private\.patrol_round_left\s*\(')) $f$;
-- R17: el lugar de un punto de ronda. Quién habla del lugar del mapa, del que anota una ronda cerrada, quién resume los puntos de un sitio y
-- quién escribe un lugar sin preguntar si queda muy lejos.
create function pg_temp.lugar_del_punto() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private') and p.prosrc ~* 'patrol_|map_lat|point_spots')
  select concat_ws('; ',
    'lugar del mapa: ' || (select string_agg(q, ', ' order by q) from f where regexp_replace(c, '''[^'']*''', '''''', 'g') ~* '\mmap_(lat|lng)\M'),
    'lugar de una ronda cerrada: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mpoint_spots\M'),
    'resume los puntos: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mmd5\s*\([^;]*\mstring_agg\M[^;]*\mpatrol_points\M'),
    'pide el resumen: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.patrol_points_mark\s*\('),
    'escribe un lugar sin medirlo: ' || (select string_agg(q, ', ' order by q) from f
       where c ~* '(update\s+public\.patrol_points\M[^;]*\mset\M[^;]*\m(lat|map_lat)\s*=(?!\s*null))|insert\s+into\s+public\.patrol_points\s*\([^)]*\m(lat|map_lat)\M'
         and c !~* 'private\.patrol_check_place\s*\(')) $f$;
-- R18: entradas y cámaras. Quién las lee, quién las escribe, quién resume cómo están y quién pone un lugar sin preguntar si queda muy lejos.
create function pg_temp.entradas_y_camaras() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private') and p.prosrc ~* '\msite_marks')
  select concat_ws('; ',
    'lee: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(from|join)\s+(public\.)?"?site_marks(_sheets)?\M'),
    'escribe: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into)\s+(only\s+)?(public\.)?"?site_marks(_sheets)?\M'),
    'pide el resumen: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'private\.site_marks_stamp\s*\('),
    'escribe sin medir: ' || (select string_agg(q, ', ' order by q) from f
       where c ~* '\m(insert\s+into|update)\s+(only\s+)?(public\.)?"?site_marks\M' and c !~* 'private\.patrol_check_place\s*\(')) $f$;
-- R19: la ubicación del guarda. Quién la lee y la escribe, quién arma la frase, quién escribe un límite que es de private.track_limits y quién
-- decide con la regla del latido, que cuenta media hora antes y después del turno.
create function pg_temp.ubicacion() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private') and p.prosrc ~* 'guard_track|site_track_month|track_|zone_quality|place_advice|casi nunca falla|Confírmelo con una llamada'),
  t as (select * from f where q <> 'private.track_limits')
  select concat_ws('; ',
    'lee: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(from|join)\s+(private\.)?"?guard_track\M' and c !~* 'delete\s+from\s+private\.guard_track\M'),
    'escribe: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into)\s+(only\s+)?(private\.)?"?(guard_track|site_track_month)\M'),
    'arma la frase: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'casi nunca falla|Confírmelo con una llamada'),
    'escribe un límite: ' || (select string_agg(q, ', ' order by q) from t
       where regexp_replace(c, '''[^'']*''', '''''', 'g') ~ '(?<![\d.\w])(20|25|30|40|60|90|100|120|150|300|900|1800|3000|3600|86400)(?![\d.\w])'),
    'usa la regla del latido: ' || (select string_agg(q, ', ' order by q) from t where c ~* 'private\.guard_turn_site\s*\(')) $f$;
-- R19: el contorno. Quién lo lee, quién lo escribe, quién lo pide (ninguna de llegada, latido o alerta), y quién cuenta si un lugar queda dentro.
create function pg_temp.contorno() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private'))
  select concat_ws('; ',
    'lee: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(from|join)\s+(public\.)?"?site_outline(s|_corners)\M'),
    'escribe: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into)\s+(only\s+)?(public\.)?"?site_outline(s|_corners)\M'),
    'lo pide: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\msite_outline_view\s*\('),
    'pregunta si está dentro: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\moutline_has\s*\('),
    'revisa la forma: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\moutline_check\s*\('),
    'cuenta por su lado: ' || (select string_agg(q, ', ' order by q) from f where c ~* '(::\s*(polygon|path)\M|\mst_(contains|within|covers|intersects)\M|%\s*2\s*=\s*1)' and c ~* '\m(lat|lng)\M'),
    'escribe sin medir: ' || (select string_agg(q, ', ' order by q) from f
       where c ~* '\m(insert\s+into|update)\s+(only\s+)?(public\.)?"?site_outline_corners\M' and c !~* 'private\.patrol_check_place\s*\(')) $f$;
-- R23: quién toca el secreto, la llave y la pregunta "¿tiene un teléfono con la sesión abierta?" del pánico contestado desde la pantalla
-- bloqueada. public.push_outbox_tokens repite esa condición porque necesita las filas de los teléfonos, no un sí o un no: queda anotada.
create function pg_temp.llave_del_panico() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as x, pg_temp.limpio(p.prosrc) as q from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private'))
  select concat('secreto: ', (select string_agg(x, ', ' order by x) from f where q ~ 'panic_answer_secret'),
    '; llave: ', (select string_agg(x, ', ' order by x) from f where q ~ 'panic_answer_key\('),
    '; teléfono: ', (select string_agg(x, ', ' order by x) from f where q ~ 'has_live_phone\('),
    '; lo miran aparte: ', (select string_agg(x, ', ' order by x) from f where x <> 'private.has_live_phone'
       and q ~ 'device_tokens' and q ~* 'session_id\s+is\s+not\s+null' and q ~ 'platform\s*=\s*''android''')) $f$;
-- R24: quién escribe los latidos y la última ubicación, quién mira de qué teléfono es el turno, quién termina un latido y quién corre al escribir.
create function pg_temp.latidos() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private'))
  select concat_ws('; ',
    'latidos: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into|truncate(\s+table)?)\s+(only\s+)?(public\.)?"?guard_beats\M'),
    'ubicación: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into|truncate(\s+table)?)\s+(only\s+)?(public\.)?"?guard_presence\M'),
    'teléfono del turno: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mguard_duty_phone\M'),
    'terminado: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\msettled\M|\mbeat_settle"?\s*\('),
    'al escribir: ' || (select string_agg(t.tgname, ', ' order by t.tgname) from pg_trigger t
                         where not t.tgisinternal and t.tgrelid in ('public.guard_beats'::regclass, 'public.guard_presence'::regclass))) $f$;
-- R25: las tareas que están dos veces, las que nadie corre y las que apuntan a algo que no existe; quién arma la anotación de una falla y quién
-- lee la tabla; y qué puede tocar de eso alguien de la app. Una tarea es una función private.…_tick sin datos. panic_escalate_tick (las llamadas
-- de pánico, en pausa) y storage_orphans_tick están escritas y sin reloj a propósito.
-- R29: quién toca la puerta del cuaderno sin que le toque.
create function pg_temp.puerta_sobra() returns text language sql as $f$
  select nullif(concat_ws('; ',
    'escribe lo recibido: ' || pg_temp.usan('(?i)(insert\s+into|update|delete\s+from|merge\s+into)\s+(only\s+)?private\."?note_inbox', array['private.note_open', 'public.note_send', 'public.note_apply', 'public.note_leave', 'private.note_cleanup', 'public.photo_cleanup_done']),
    'usa las llaves: ' || pg_temp.usan('(?i)private\."?note_keys', array['public.note_key_issue', 'private.note_key_owner', 'private.note_key_close', 'private.note_cleanup', 'public.phone_key_link']),
    'pide la hora: ' || pg_temp.usan('(?i)private\.note_hour\s*\(', array['private.note_judged', 'private.note_read', 'private.note_open', 'public.note_key_issue', 'private.cover_beat_store', 'private.guard_beat_store',
      'private.panic_create', 'private.panic_position_set', 'private.panic_sms_note', 'private.track_store']),
    'decide la puerta: ' || pg_temp.usan('(?i)private\.(note_key_owner|note_turn|note_photo_path|note_kinds|note_open)\s*\(', array['private.note_open', 'private.note_run', 'public.note_send', 'public.note_apply', 'public.note_photo_open', 'public.note_key_issue']),
    'la guarda o dice qué pasó: ' || pg_temp.usan('(?i)private\.(note_verdict|note_do)\s*\(', array['private.note_run']),
    'la hace entrar: ' || pg_temp.usan('(?i)private\.note_run\s*\(', array['public.note_send', 'public.note_apply']),
    'dice de qué sitio es: ' || pg_temp.usan('(?i)private\.note_site\s*\(', array['private.note_open']),
    'dice quién la aplica: ' || pg_temp.usan('(?i)private\.note_can\s*\(', array['public.note_apply', 'public.note_leave', 'public.notes_review_count', 'public.notes_to_review']),
    'dice qué corregir: ' || pg_temp.usan('(?i)private\.note_fix\s*\(', array['public.note_apply', 'public.notes_to_review']),
    -- La causa la contesta su dueña: quien explica no vuelve a mirar turnos, estancias ni sitios asignados.
    case when exists (select 1 from pg_proc p where p.oid = to_regproc('private.note_fix') and pg_temp.limpio(p.prosrc) ~* 'public\.(shifts|post_\w+|guard_\w+|supervisor_sites)') then 'private.note_fix busca la causa por su cuenta' end,
    -- Ni recorta lo que se le dijo al guarda: private.post_entry entrega aparte el hecho.
    case when exists (select 1 from pg_proc p where p.oid = to_regproc('private.note_fix') and pg_temp.limpio(p.prosrc) ~* 'regexp_|substring|split_part\(why|p_note\.reason\s*(~|like|ilike)|\mx?\.?say\M') then 'private.note_fix lee el texto del motivo' end,
    'quita el aviso de lo que ya entró: ' || pg_temp.usan('(?i)private\.op_alert_done\s*\(', array['public.report_op_saved', 'public.note_apply']),
    'dice cuál es la anotación en curso: ' || pg_temp.usan('(?i)saas\.note', array['private.note_run', 'private.note_current']),
    'la pregunta: ' || pg_temp.usan('(?i)private\."?note_current', array['private.note_read', 'public.photo_submit']),
    'le pone la hora a un mensaje: ' || pg_temp.usan('(?i)private\."?note_said', array['public.alert_reply', 'public.fault_reply', 'public.case_consequence_answer']),
    -- report_rejected_op hace otra pregunta con la misma llave: si de esa anotación ya se avisó alguna vez, en cualquier estado. Y la usa para crear el aviso. note_apply quita el que haya, siga intentándose o no.
    'busca el aviso que se sigue intentando: ' || pg_temp.usan('(?i)private\."?op_retry_key', array['private.op_retry_alert', 'public.report_rejected_op', 'public.note_apply']),
    'busca la foto sin dueño: ' || pg_temp.usan('(?i)private\."?note_photo_used', array['public.photo_cleanup_batch', 'private.note_cleanup'])), '') $f$;
-- R27: funciones y procedimientos que comparan una hora que llega de fuera con la del servidor. De fuera es: un parámetro de hora, una hora sacada
-- de lo que mandó el teléfono (json), la que trae una fila nueva, y toda variable que nazca de ellas. No la ve si pasa por otra función: a
-- esa se la mira igual, porque la recibe como parámetro.
create function pg_temp.comparan_hora() returns text[] language plpgsql as $f$
declare f record; s text; de_fuera text[]; del_servidor text; pieza text; m text[]; v text[] := '{}'; antes int; nombres text; json text;
begin
  for f in select n.nspname || '.' || p.proname as fn, p.prosrc, p.proargnames, pg_get_function_arguments(p.oid) as firma,
                  coalesce(p.proallargtypes, p.proargtypes::oid[]) as tipos, coalesce(p.proargmodes, array_fill('i'::"char", array[p.pronargs])) as modos
             from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in ('public', 'private') and p.prokind in ('f', 'p') 
              and p.prosrc || pg_get_function_arguments(p.oid) ~* '\m(now|clock_timestamp|statement_timestamp|transaction_timestamp)\(\)|\mcurrent_timestamp\M' loop
    s := lower(regexp_replace(pg_temp.limpio(f.prosrc), '''(?:[^'']|'''')*''', '''x''', 'g'));
    select coalesce(array_agg(lower(a.nombre)), '{}') into de_fuera
      from unnest(f.proargnames, f.tipos, f.modos) a(nombre, tipo, modo) where a.tipo = 'timestamptz'::regtype and a.modo in ('i', 'b');
    select coalesce(string_agg(lower(a.nombre), '|'), 'zz_ninguna') into json
      from unnest(f.proargnames, f.tipos, f.modos) a(nombre, tipo, modo) where a.tipo in ('jsonb'::regtype, 'json'::regtype) and a.modo in ('i', 'b');
    -- Las columnas de hora de lo que llega como json.
    for m in select regexp_matches(s, '(?:\minto\s+(\w+)\s+from\s+)?\mjsonb_to_record(?:set)?\([^;]*?\)\s*(?:as\s+)?(\w+)\s*\(([^;]*?)\)', 'g') loop
      select de_fuera || coalesce(array_agg(coalesce(m[1], m[2]) || '\.' || c[1]), '{}') into de_fuera from regexp_matches(m[3], '(\w+)\s+timestamptz', 'g') c;
    end loop;
    del_servidor := '(?:\m(?:now|clock_timestamp|statement_timestamp|transaction_timestamp)\(\)|\mcurrent_timestamp\M';
    for m in select regexp_matches(s, '\m(\w+)(?:\s+(?:constant\s+)?timestamptz)?\s*:=\s*(?:now|clock_timestamp)\(\)\s*;', 'g') loop del_servidor := del_servidor || '|\m' || m[1] || '\M'; end loop;
    for m in select regexp_matches(f.firma, '(\w+) timestamp with time zone DEFAULT (?:now|clock_timestamp)\(\)', 'g') loop
      del_servidor := del_servidor || '|\m' || m[1] || '\M'; de_fuera := array_remove(de_fuera, lower(m[1]));
    end loop;
    del_servidor := del_servidor || ')';
    -- Las variables que nacen de una de ellas, y las que nacen de esas. La que contesta una función no cuenta: esa función decide. Un parámetro que vale "ahora" si no se da, es la hora del servidor.
    loop
      antes := cardinality(de_fuera);
      nombres := '\m(' || array_to_string(de_fuera || 'zz_ninguna'::text, '|') || ')\M|\m(' || json || ')\s*(->\s*''x''\s*)*->>\s*''x''\s*\)::timestamptz|\mnew\.(happened_at|at)\M';
      for m in select regexp_matches(s, '\m(\w+)(?:\s+(?:constant\s+)?timestamptz)?\s*:=\s*([^;]*);', 'g') loop
        if m[2] ~ nombres and m[2] !~ '\m(private|public)\.' and m[1] <> all (de_fuera) and s ~ ('\m' || m[1] || '\s+(constant\s+)?timestamptz') then de_fuera := de_fuera || m[1]; end if;
      end loop;
      exit when cardinality(de_fuera) = antes;
    end loop;
    foreach pieza in array regexp_split_to_array(s, ';|\m(?:and|or|when|then|else|where|loop)\M') loop
      if pieza ~ nombres and pieza ~ del_servidor and pieza ~ '[<>]|\m(least|greatest|between|age)\M|\s-\s' then v := v || f.fn::text; exit; end if;
    end loop;
  end loop;
  return (select array_agg(distinct x order by x) from unnest(v) x);
end $f$;
create function pg_temp.relojes() returns text language sql as $f$
  with r as (select 'private.' || step as f, clock as reloj from private.clock_steps
             union all select m[1], j.jobname from cron.job j, regexp_matches(j.command, '(private\.\w+)\s*\(') m),
  f as (select 'private.' || p.proname as q, p.oid, pg_temp.limpio(p.prosrc) as c, p.pronargs from pg_proc p where p.pronamespace = 'private'::regnamespace)
  select concat_ws('; ',
    'dos veces: ' || (select string_agg(x, ', ' order by x) from (select f || ' en ' || string_agg(reloj, ' y ' order by reloj) as x from r where f <> 'private.clock_lap' group by f having count(*) > 1) z),
    'sin reloj: ' || (select string_agg(q, ', ' order by q) from f where q ~ '_tick$' and pronargs = 0 and q not in (select r.f from r)
       and not exists (select 1 from f o where o.oid <> f.oid and strpos(o.c, f.q || '(') > 0) and q not in ('private.panic_escalate_tick', 'private.storage_orphans_tick')),
    'no existe: ' || (select string_agg(r.f, ', ' order by r.f) from r where not exists (select 1 from f where f.q = r.f and f.pronargs = 0) and r.f <> 'private.clock_lap'),
    'reloj apagado: ' || (select string_agg(distinct s.clock, ', ') from private.clock_steps s
       where not exists (select 1 from cron.job j where j.jobname = s.clock and j.active and j.command = 'call private.clock_lap(''' || s.clock || ''')')),
    'arma la anotación: ' || (select string_agg(q, ', ' order by q) from f where c ~* 'Falló la tarea automática|sin arrancar' and q <> 'private.cron_note'),
    'usa la tabla: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mclock_steps\M' and q <> 'private.clock_lap'),
    'abierto: ' || (select string_agg(x, ', ' order by x) from (
       select rol || ' ' || t as x from unnest(array['anon', 'authenticated']) rol, unnest(array['select', 'insert', 'update', 'delete']) t where has_table_privilege(rol, 'private.clock_steps', t)
       union all select rol || ' ' || p from unnest(array['anon', 'authenticated']) rol, unnest(array['private.clock_lap(text)', 'private.cron_note(text,text,text)']) p
        where has_function_privilege(rol, p::regprocedure, 'execute')) z)) $f$;
-- R29: ¿quién saca a alguien del puesto, o de cubrirlo, mirando cuántas horas pasaron? Funciones que terminan una estancia, un turno o una cobertura
-- y restan o suman horas o días escritos a mano; y las dos que dicen quién está, si vuelven a tener un tope así.
create function pg_temp.sacan_por_horas(permitidas text[]) returns text language sql as $f$
  select string_agg(q, ', ' order by q) from (
    select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private')) f
   where q <> all (permitidas)
     and (c ~* '\mprivate\.(duty_end|cover_leave|cover_stand_down|post_stay_close)\s*\(|insert\s+into\s+(public\.)?post_holder_ends\M|\m(update|delete\s+from)\s+(public\.)?post_stays\M'
          or c ~* 'insert\s+into\s+(public\.)?shift_events[^;]*''cover_ended''' or q in ('private.post_people', 'private.post_stay_over'))
     and c ~* '[-+]\s*(interval\s+''\d+\s+(hour|day)s?''|make_interval\s*\(\s*(hours|days)\s*=>\s*\d)' $f$;
-- R29: ¿quién le dice al teléfono que suelte el turno?
create function pg_temp.sueltan_telefono() returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~ '''(let_go|stale)''\s*,|->\s*''let_go''' $f$;
-- R29: de qué sitio es un reporte lo dice primero la estancia, de quien recibió y de quien cubre, sin horas de por medio.
create function pg_temp.reporte_con_horas(codigo text) returns boolean language sql as $f$
  select x !~ '\mpublic\.post_stays\M' or x ~ '\minterval\M|\mnow\s*\(|\mends_at\M' or x ~ '\mand\s+(s\.)?(reception_id|cover_event)\s+is\s'
    from (select split_part(lower(pg_temp.limpio(codigo)), 'public.shift', 1) as x) f $f$;
-- R32: funciones que cambian el puesto de un turno ya guardado o escriben de qué turno es una parte.
create function pg_temp.mueven_turno() returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname)
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private')
     and (p.prosrc ~* 'update\s+(only\s+)?(public\.)?shifts\M((?!\m(where|from)\M)[^;])*\m(post_id|part_of)\s*='
          or p.prosrc ~* 'insert\s+into\s+(public\.)?shifts\s*(as\s+\w+\s*)?\([^)]*\mpart_of\M') $f$;
-- R33: quién hace por su cuenta algo de "entra quien tiene turno", y qué puerta dejó de preguntar.
create function pg_temp.entran() returns text language sql as $f$
  select nullif(concat_ws('; ',
    'decide quién entra: ' || pg_temp.usan('private\.(guard_slots|post_held_at)\s*\(', array['private.post_entry', 'private.handover_displace']),
    'le pregunta a la dueña sin pasar por la puerta: ' || pg_temp.usan('private\.post_entry\s*\(', array['private.entry_gate', 'public.guard_context', 'public.guard_no_entry', 'public.shift_early_ok',
      -- Lo que no entró solo: anotan o explican la causa que ella da. Al aplicarlo pasa por la puerta como todo.
      'public.note_send', 'private.note_fix']),
    'usa la puerta: ' || pg_temp.usan('private\.entry_gate\s*\(', array['private.submit_handover_do', 'private.register_verification_do']),
    'lee cómo era un turno: ' || pg_temp.usan('private\.shift_was\M', array['private.guard_slots', 'private.shift_was_write']),
    'da la entrada a un sitio: ' || pg_temp.usan('(?i)insert\s+into\s+(public\.)?(guard_temp_assignments|guard_sites)\M', array['private.site_access_give', 'public.save_site', 'private.guard_site_put']),
    'saca a alguien del puesto: ' || pg_temp.usan('(?i)insert\s+into\s+(public\.)?post_holder_ends\M', array['private.handover_displace', 'private.duty_end']),
    'ya no pregunta en la puerta: ' || (select string_agg(n.nspname || '.' || p.proname, ', ' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('submit_handover_do', 'register_verification_do') and pg_temp.limpio(p.prosrc) !~ 'private\.entry_gate\s*\('),
    -- Los disparadores de una tabla corren por orden de nombre: primero quién se queda, después la estancia.
    case when (select array_agg(g.tgname::text order by g.tgname) from pg_trigger g where g.tgrelid = 'public.post_handovers'::regclass and g.tgname in ('a_handover_displace', 'a_post_stay')
                and g.tgenabled <> 'D' and (g.tgtype & 2) = 0) is distinct from array['a_handover_displace', 'a_post_stay']
           or exists (select 1 from pg_trigger g join pg_proc p on p.oid = g.tgfoid where g.tgrelid = 'public.post_handovers'::regclass and p.proname = 'handover_displace' and g.tgname <> 'a_handover_displace')
         then 'la estancia se escribe antes de decidir quién se queda' end), '') $f$;
-- R34: quién hace por su cuenta algo de "llegó y no puede recibir".
create function pg_temp.avisan_llegada() returns text language sql as $f$
  select nullif(concat_ws('; ',
    'abre o busca el aviso: ' || pg_temp.usan('''llego_sin_turno''', array['public.guard_no_entry', 'private.waiting_since', 'private.no_entry_tick', 'private.start_ends']),
    'usa el sí de antes de hora: ' || pg_temp.usan('''early_ok''', array['public.shift_early_ok', 'private.post_entry']),
    'pregunta desde cuándo espera: ' || pg_temp.usan('private\.waiting_since\s*\(', array['public.guard_no_entry', 'public.site_cover_open', 'private.shift_cover_do']),
    'usa el margen del relevo: ' || pg_temp.usan('\mrelief_early_min\M', array['public.set_site_relief_early', 'private.post_entry']),
    'cierra una vencida: ' || pg_temp.usan('private\.alert_expire\s*\(', array['private.no_entry_tick', 'private.location_marks_tick'])), '') $f$;
-- R30: funciones que vuelven a deducir algo que el turno o el puesto ya dicen. Una por pregunta; nada = todo bien.
create function pg_temp.turno_deducido(p_que text) returns text language sql as $f$
  select string_agg(q, ', ' order by q) from (
    select n.nspname || '.' || p.proname as q, lower(pg_temp.limpio(p.prosrc)) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private')) f
   where case p_que
     -- El puesto de un turno, sacado de la ficha del guarda.
     when 'puesto' then q not in ('private.guard_site_post', 'private.shift_fits') and c ~ '\mprivate\.guard_site_post\s*\('
     -- Turnos en curso buscados por cuándo empezaron: uno de 7 días desaparece al segundo.
     when 'empezó' then c ~ '\mstarts_at\s*(>=?|between)\s*(now\(\)|([a-z_]+\.)?created_at)\s*-\s*interval\s+''(\d+ hours|\d+ days?)''' and c !~ '\mends_at\s*>=?\s*now\(\)'
     when 'nota' then c ~ 'like\s+''cobertura' or c ~ '\mpublic\.shifts\M' and c ~ '(left|starts_with|strpos)\s*\([^)]*notes'
     -- El horario de un puesto. private.shift_fits lo escribe en su mensaje y private.post_need busca cuándo abrió por última vez.
     when 'horario' then q not in ('private.post_hours', 'private.shift_fits', 'private.post_need') and c ~ 'cover_from\s*(=|<|>|end|::)|[=<>]\s*([a-z_]+\.)?cover_from'
       and c ~ '\mcover_to\M' and c !~ 'update\s+public\.site_posts\M'
     when 'llave' then q <> 'private.late_key' and c ~ 'md5\s*\([^)]*''\|(late|30)'''
     when 'marca' then c ~ '\mis_cover\s*(:?=)\s*(true|false|p_|v_)|insert\s+into\s+(public\.)?shifts\s*\([^)]*\mis_cover\M' end $f$;
-- R31: cuándo se supo de una estancia (known_since, known_end). No es desde cuándo estuvo: solo sirve para comparar con una alerta o con quien va en camino.
create function pg_temp.leen_cuando_se_supo() returns text language sql as $f$
  select string_agg(n.nspname || '.' || p.proname, ', ' order by n.nspname, p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and replace(pg_temp.limpio(p.prosrc), 'post_known_since', '') ~* '\mknown_(since|end)\M' $f$;
-- R21: las estancias. Quién las escribe, quién las lee (función, vista o política) y quién pregunta si terminaron.
create function pg_temp.estancias() returns text language sql as $f$
  with f as (select n.nspname || '.' || p.proname as q, pg_temp.limpio(p.prosrc) as c from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('public', 'private') and p.prosrc ~* '\mpost_stay'),
  escribe as (select q from f where c ~* '\m(insert\s+into|update|delete\s+from|merge\s+into|truncate(\s+table)?)\s+(only\s+)?(public\.)?"?post_stays\M')
  select concat_ws('; ',
    'escribe: ' || (select string_agg(q, ', ' order by q) from escribe),
    'lee: ' || (select string_agg(q, ', ' order by q) from (
       select q from f where c ~* '\mpost_stays\M' and q not in (select q from escribe)
       union select schemaname || '.' || viewname from pg_views where schemaname in ('public', 'private') and definition ~* '\mpost_stays\M'
       union select 'política ' || policyname from pg_policies where concat(qual, with_check) ~* '\mpost_stays\M' or tablename = 'post_stays') x),
    'pregunta si terminó: ' || (select string_agg(q, ', ' order by q) from f where c ~* '\mpost_stay_over"?\s*\(')) $f$;
-- Quien mide o muestra un punto pregunta por su lugar y por si está confirmado: no lee sus columnas.
create function pg_temp.pregunta_lugar(codigo text) returns boolean language sql as $f$
  select pg_temp.limpio(codigo) ~ 'private\.patrol_(round_)?point_spot\(' and pg_temp.limpio(codigo) !~* '\m(p|pp)\.(map_)?(lat|lng|located_at)\M' $f$;
-- Y person_photos: su único filtro es la lista que le piden y la dueña.
create function pg_temp.foto_pregunta(codigo text) returns boolean language sql as $f$
  select codigo ~ 'where p\.id = any \(p_ids\) and private\.can_view_person\(p\.id\);' $f$;

-- R12: ¿Qué funciones toman filas de esta tabla, y con qué modo? Quita comentarios y mira frase por frase (lo que va
-- dentro de un "loop" es otra frase que la consulta que lo abre): "for update of x" solo cuenta si x es esa tabla. Vale para plpgsql y sql, con espera o sin ella.
create function pg_temp.toman(tabla text, modo text, permitidas text[]) returns text language sql as $f$
  select string_agg(distinct n.nspname || '.' || p.proname, ', ')
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   cross join lateral regexp_split_to_table(regexp_replace(regexp_replace(lower(p.prosrc), '--[^\n]*', '', 'g'), '\s+', ' ', 'g'), ';|\mloop\M') frase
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

-- Quién junta el horario o los turnos del puesto con quién está en él: eso es decidir cómo está el puesto.
-- No cuentan dos que preguntan otra cosa: si se puede mandar a cubrir (private.cover_allowed), y si a un puesto de dos le falta uno, que la
-- regla base 1 ya no deja crear (private.post_short_tick).
create function pg_temp.juntan_puesto() returns text language sql stable as $f$
  select string_agg(q.nombre, ', ' order by q.nombre) from (
    select n.nspname || '.' || p.proname as nombre, pg_temp.limpio(p.prosrc) as s from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'private')) q
   where q.s ~ '\mpost_needs_guard\s*\(' and q.s ~ '\m(post_people|post_guards|post_holders|post_empty|post_need|post_state)\s*\('
     and q.nombre <> all (array['private.cover_allowed', 'private.post_short_tick']) $f$;

do $$
declare
  r text := ''; v text; w text;
  -- R1
  pat_actas constant text := '\m(post_handovers|post_holder_ends)\M';
  leen_actas constant text[] := array[
    'private.alert_who_goes', 'private.case_admin_closed', 'private.cover_off_text', 'private.cover_release', 'private.cover_was_first',
    'private.duty_end', 'private.duty_fault_case', 'private.guard_duty_lost', 'private.handover_displace', 'private.handover_ends',
    -- Entra quien tiene turno (R33): la hora con que se juzga un acta, y lo que se le dice a quien relevaron. Ninguna dice quién está.
    'private.note_judged', 'private.post_lost_text',
    'private.patrol_tick', 'private.post_need', 'private.post_taken_after', 'private.post_no_shift',
    'private.post_stay_open', 'private.post_stay_over', 'private.post_stay_write', 'private.shift_end_close', 'private.submit_handover_do',
    'private.track_round', 'private.track_turn', 'public.duty_close_by_admin', 'public.guard_context', 'public.guard_duty_ended',
    'public.my_cover_off', 'public.record_handover', 'public.rotate_post'];
  pat_llegadas constant text := '''cover_arrived''';
  leen_llegadas constant text[] := array[
    'private.alert_commit', 'private.alert_ladder_tick', 'private.alert_who_goes', 'private.cover_arrival_due', 'private.cover_arrival_tick',
    'private.cover_arrive_do', 'private.cover_arrived_apply', 'private.cover_end_without_site', 'private.cover_off_text', 'private.cover_on_way',
    'private.cover_open', 'private.cover_place', 'private.cover_release', 'private.cover_relieved_by', 'private.cover_was_first', 'private.guard_covering',
    'private.my_covers', 'private.post_broken', 'private.post_people', 'private.post_no_shift', 'private.post_on_way', 'private.post_stay_open',
    'private.post_stay_place', 'private.post_stay_over', 'private.post_stay_write', 'private.shift_cover_do', 'private.shift_facts', 'public.alert_contacts',
    'public.cover_cant_arrive', 'public.cover_delay', 'public.shift_cover_arrive'];
  -- R21: a qué puesto iba o va un turno. Dónde está quien ya llegó no se le pregunta al turno: lo dice private.cover_place. Los de esta
  -- lista hablan de un turno, de quien va en camino o del momento de llegar.
  pat_turno constant text := '\mshift_post\s*\(';
  preguntan_turno constant text[] := array[
    'private.alert_commit', 'private.cover_arrive_do', 'private.cover_arrive_lock', 'private.cover_decides', 'private.cover_failed_open',
    'private.cover_link', 'private.cover_moved', 'private.cover_next', 'private.cover_not_yours', 'private.cover_place',
    'private.cover_was_first', 'private.post_need', 'private.post_stay_open', 'private.post_stay_place', 'private.shift_at_post',
    'private.shift_cover_do', 'private.shift_cover_refusal', 'private.shift_double', 'private.shift_for', 'private.start_tick',
    'public.close_shift_absence', 'public.cover_cant_arrive', 'public.site_cover_shifts',
    -- El cambio de puesto (R32) mueve turnos: tiene que mirar de qué puesto son.
    'private.cover_now', 'private.shift_move_block', 'public.post_move',
    -- Entra quien tiene turno (R33): qué puesto le toca a alguien, y a qué turno le toca lo que se recibió sin decirlo.
    'private.guard_slots', 'private.shift_unnamed'];
  -- R21: la otra mitad. Funciones que miran hechos del turno o coberturas y toman el sitio del turno (sh.) o del hecho (e., m., o.): solo para quien va en
  -- camino, para el momento de llegar o para contar el turno. El sitio de quien ya llegó lo dice private.cover_place.
  pat_sitio constant text := '^(?=.*(''covered''|''cover_arrived''|\mshift_events\M|\mcover_open\M|\mcover_on_way\M|\mmy_covers\M)).*\m(sh|e|m|o)\.site_id\M';
  sitio_del_turno constant text[] := array[
    'private.alert_commit', 'private.alert_ladder_tick', 'private.alert_who_goes', 'private.cover_arrival_tick',
    'private.cover_arrive_do', 'private.cover_arrive_lock', 'private.cover_decides', 'private.cover_failed_open', 'private.cover_keep',
    'private.cover_link', 'private.cover_moved', 'private.cover_next', 'private.cover_not_yours', 'private.cover_on_way',
    'private.cover_place', 'private.cover_temp_assign', 'private.flag_clock_arrivals', 'private.guard_turn_site',
    'private.panic_site_for', 'private.post_broken', 'private.post_no_shift', 'private.post_on_way', 'private.post_people', 'private.post_stay_place',
    'private.shift_apply', 'private.shift_cover_do', 'private.shift_double', 'private.shift_facts', 'private.track_turn',
    'public.alert_contacts', 'public.cover_cant_arrive', 'public.cover_delay', 'public.my_cover_pending', 'public.my_entry_qr',
    'public.shift_cover_arrive', 'private.guard_slots', 'private.shift_unnamed',
    -- Dejar entrar antes de hora (R34) es sobre un turno que todavía no empieza.
    'public.shift_early_ok'];
  -- R2
  pat_cola constant text := 'insert\s+into\s+(public\.|private\.)?push_outbox\M';
  duenas_cola constant text[] := array['private.push_enqueue'];
  -- R3
  pat_senales constant text := '''Sin se.ales';
  duenas_senales constant text[] := array['private.presence_limits',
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
    -- Que la causa terminó y se espera a una persona: no suena. Y desde cuándo, para saber si la alerta nueva es el mismo problema.
    'private.alert_hold', 'private.alert_problem',
    -- Crea la alerta con lo que le dicen; quién puede decirle que nace con la causa ya terminada lo mira la línea de abajo.
    'private.alert_open'];
  -- El caso de un corte a mano que se supo después de cerrar la alerta: nace con la causa ya terminada.
  pat_causa_al_nacer constant text := '\mp_cause_(hold|ended_at)\M';
  duenas_causa_al_nacer constant text[] := array['private.alert_open', 'private.hand_cut_after_close'];
  -- R7: private.shift_double y shift_double_gap miden la pausa entre los dos turnos de un turno doble (R16), otra regla.
  duenas_ventana constant text[] := array['private.arrival_from', 'private.shift_double', 'private.shift_double_gap'];
  -- R8
  pat_cubrir constant text := '''sin_llegada''[^;]{0,80}''ausente''[^;]{0,80}''en_puesto''|Este turno ya termin|ya no se puede cubrir|Ese turno todav.a no empieza|cover_allowed\s*\([^;]{0,60}shift_post|shift_state\s*\([^;]{0,200}then\s+perform\s+private\.shift_cover_do';
  duenas_cubrir constant text[] := array['private.shift_cover_refusal'];
  preguntan_cubrir constant text[] := array['private.shift_cover_do', 'public.site_cover_shifts', 'private.site_punctuality',
    'public.alert_contacts', 'private.shift_apply', 'public.relief_decide'];
  -- R9
  preguntan_camino constant text[] := array['private.shift_cover_do', 'private.cover_to_replace', 'public.relief_decide', 'private.alert_commit', 'private.alert_ladder_tick'];
  preguntan_cupo constant text[] := array['private.shift_cover_do', 'public.site_cover_open', 'private.post_on_way_json', 'public.site_cover_options'];
  -- R10
  toman_candado constant text[] := array['private.shift_cover_do', 'public.relief_decide', 'public.site_cover_open', 'public.cover_cant_arrive', 'private.cover_keep',
                                          'private.alert_commit', 'private.alert_ladder_tick', 'private.cover_arrive_do',
                                          'public.shift_cover_arrive', 'private.register_verification_do',
                                          'public.shift_cover_leave', 'private.cover_arrive_lock'];
  -- R17: las que leen el cupo salen con el paso 3 de la regla del puesto (docs/disenos/quien-esta-en-el-puesto.md). La lista solo se achica.
  leen_cupo constant text[] := array['private.site_post_one_guard', 'public.save_site',
    'private.post_short_tick', 'private.cover_gap_text', 'private.cover_excess', 'private.cover_to_replace', 'public.post_occupancy'];
  dicen_camino constant text[] := array['public.site_cover_options', 'public.site_cover_shifts', 'public.relief_status'];
  preguntan_quien_manda constant text[] := array['private.shift_cover_do', 'public.site_cover_open', 'public.site_cover_options',
    'public.site_cover_shifts', 'public.site_cover_candidates', 'public.shift_cover_candidates', 'private.cover_can_replace'];
  pat_sube constant text := '''escalated'', *(escalated_at|now)|case_state\s*=\s*''escalated''\s*,';
  suben_sin_causa constant text[] := array['private.panic_case_to_admin'];
  -- R11 (el hecho puede ir en la llamada o en una variable de la misma función)
  pat_vacio constant text := '\malert_open\s*\(.*''(puesto|sitio)_sin_guarda''|''(puesto|sitio)_sin_guarda''.*\malert_open\s*\(';
  duenas_vacio constant text[] := array['private.post_empty_check', 'private.duty_end'];
  -- R18: el porqué de cada una, por grupo, en docs/disenos/sitios-al-cubrir-monitoreo.md; las dos que suma la escalera, en
  -- docs/disenos/una-alerta-no-se-calla-gratis.md. private.note_open solo mira si esa cuenta usa la app para trabajar. Aquí están además las dos dueñas. private.panic_ring lo manda en la alarma solo para el
  -- texto de la pantalla, y public.panic_answer no lo lee: "role" es parte de la sesión que arma (R23).
  leen_rol constant text[] := array[
    'private.acting_role', 'private.alert_case_sync', 'private.alert_rings_data', 'private.can_manage_shifts',
    'private.can_upload_incident_photo', 'private.can_upload_photo_report', 'private.can_upload_visitor_doc',
    'private.can_view_incident_photo', 'private.can_view_patrol_photo', 'private.can_view_person',
    'private.can_view_photo_report', 'private.case_can_act', 'private.close_duty_on_deactivation',
    'private.condo_my_managed_sites', 'private.cover_arrive_do', 'private.cover_arrived_apply',
    'private.cover_end_without_site', 'private.cover_leave', 'private.cover_not_yours', 'private.cover_off_who',
    'private.cover_people', 'private.cover_release', 'private.cover_release_from_handover', 'private.cover_what_now',
    'private.guard_beat_store', 'private.manages_residents', 'private.monitor_gap_tick',
    'private.my_sites', 'private.note_open', 'private.my_supervised_guards', 'private.my_supervised_sites', 'private.novelty_can_manage',
    'private.panic_audience', 'private.panic_by_ticket', 'private.panic_helper_role', 'private.panic_peers', 'private.panic_ring',
    'private.panic_sms_chain', 'private.photo_asker', 'private.photo_client_requests_today', 'private.photo_guard_site',
    'private.photo_manages_site', 'private.photo_requester_kind', 'private.register_verification_do',
    'private.relief_decision_to_case', 'private.sees_site', 'private.shift_apply', 'private.shift_cover_do',
    'private.site_role', 'private.step_people', 'private.submit_handover_do', 'private.supervises_guard',
    'private.supervisor_idle_tick', 'private.supervisor_sees_alert', 'private.timing_site_company', 'public.add_log_entry',
    'public.alert_arrive', 'public.alert_case_open', 'public.alert_catalog', 'public.alert_contact_guard',
    'public.alert_engine_on', 'public.alert_guard_name', 'public.alert_respond', 'public.attend_panic',
    'public.case_escalate', 'public.case_files', 'public.client_novelties',
    'public.client_patrol_day', 'public.client_visits', 'public.deactivate_unit_member', 'public.gate_devices_list',
    'public.gate_link_create', 'public.gatekeepers_list', 'public.get_site_face_templates', 'public.guard_app_info',
    'public.guard_beat_ticket', 'public.guard_context', 'public.guard_duty_ended', 'public.guard_log_detail',
    'public.guard_no_entry', 'public.guard_phone_claim', 'public.guard_track_send', 'public.mark_arrival', 'public.mark_late_seen', 'public.monitor_start',
    'public.monitor_status', 'public.my_alert_counts', 'public.my_client_sites', 'public.my_entry_qr',
    'public.novelty_to_incident', 'public.panic_answer', 'public.panic_coming', 'public.panic_lane_info', 'public.panic_route',
    'public.panic_sms_contacts', 'public.panic_sms_report', 'public.panic_ticket_issue', 'public.password_reset_effects',
    'public.phone_check', 'public.phone_key_link', 'public.post_checklist', 'public.presence_justifications_list',
    'public.recognize_plate', 'public.record_handover', 'public.record_location_evidence', 'public.redeem_member_invite',
    'public.register_entry', 'public.register_exit', 'public.relief_ack', 'public.relief_decide', 'public.relief_status',
    'public.report_phone_setup', 'public.report_rejected_op', 'public.review_photo_misses', 'public.save_site',
    'public.save_site_emergency', 'public.save_site_survey', 'public.set_company_alert_engine', 'public.set_company_module',
    'public.set_company_shift_rules', 'public.set_guard_sites', 'public.set_site_guards', 'public.set_site_region',
    'public.set_supervisor_sites', 'public.shift_entry_scans', 'public.site_alerts_off', 'public.site_guard_presence',
    'public.site_inside', 'public.site_passes_now', 'public.submit_incident_report', 'public.supervisor_file',
    'public.supervisor_overview', 'public.supervisors_status', 'public.trigger_panic', 'public.web_listen'];
  preguntan_papel constant text[] := array[
    'public.supervisor_overview > private.site_role', 'public.post_states > private.site_role', 'public.my_alert_counts > private.site_role',
    'private.novelty_can_see > private.site_role', 'private.cover_sender > private.site_role',
    'private.can_see_rounds > private.site_role', 'private.acting_role > private.site_role',
    'private.shift_cover_do > private.acting_role', 'private.cover_link > private.acting_role',
    'private.cover_end_without_site > private.acting_role', 'public.cover_cant_arrive > private.acting_role',
    'public.shift_cover_arrive > private.acting_role', 'public.mark_arrival > private.acting_role',
    'public.shift_clock_review > private.acting_role', 'public.novelty_to_incident > private.acting_role',
    'public.alert_view_role > private.acting_role', 'public.alert_respond > public.alert_view_role',
    'public.alert_arrive > public.alert_view_role', 'public.alert_contact_guard > public.alert_view_role',
    'public.case_close > public.alert_view_role', 'public.case_escalate > public.alert_view_role',
    'public.case_consequence_set > public.alert_view_role', 'public.alert_case_open > private.case_can_act',
    'private.step_of > private.acting_role', 'private.commit_can_wait > private.step_of'];
begin
  -- Las dueñas existen (si alguien las renombra, las reglas quedarían sin dueño sin que nadie lo note).
  r := pg_temp.t(r, 'A1 existen post_people, cover_place, push_enqueue y presence_limits',
    (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('post_people', 'cover_place', 'post_guards', 'post_holders', 'push_enqueue', 'presence_limits')) >= 6);

  v := (select string_agg(p.proname, ', ' order by p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where n.nspname in ('public', 'private') and p.proname in ('post_occupants', 'post_cover', 'post_held_since', 'reception_stale', 'guard_duty_posts'));
  r := pg_temp.t(r, 'R1 las cinco que volvían a deducir quién está en el puesto no existen' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_actas, leen_actas);
  r := pg_temp.t(r, 'R1 nadie nuevo lee las actas ni las salidas: quién está lo dice private.post_people' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_actas, leen_actas);
  r := pg_temp.t(r, 'R1 la lista de quién lee las actas se achica: tache de leen_actas' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_llegadas, leen_llegadas);
  r := pg_temp.t(r, 'R1 nadie nuevo lee las llegadas a cubrir: quién está lo dice private.post_people' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_llegadas, leen_llegadas);
  r := pg_temp.t(r, 'R1 la lista de quién lee las llegadas se achica: tache de leen_llegadas' || coalesce(' (' || v || ')', ''), v is null);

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
  v := concat_ws(', ', pg_temp.usan(pat_causa_al_nacer, duenas_causa_al_nacer), pg_temp.sobran(pat_causa_al_nacer, duenas_causa_al_nacer));
  r := pg_temp.t(r, 'R6 solo el corte a mano que se supo tarde crea una alerta con la causa ya terminada' || coalesce(' (' || nullif(v, '') || ')', ''), v = '');
  r := pg_temp.t(r, 'R6 la escalera, el que dice si suena y el estado le preguntan a la dueña (alert_climb, alert_hold, alert_status)',
    (select count(*) = 3 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname in ('alert_climb', 'alert_hold', 'alert_status')
        and p.prosrc ~ '\malert_cause_over\M'));

  -- Todo lo que sube una alerta le pregunta a la dueña. La excepción es del pánico, que nunca se congela (panic_case_to_admin).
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
  create function private.zz_copia_titular() returns int language sql as $f$ select count(*)::int from public.post_handovers h where h.kind = 'reception' $f$;
  create function private.zz_copia_cola() returns void language sql as $f$ insert into public.push_outbox (user_id) values (null) $f$;
  create function private.zz_copia_senales() returns text language sql as $f$ select 'Sin señales del guarda'::text $f$;
  create function private.zz_copia_cubre() returns int language sql as $f$ select count(*)::int from public.shift_events e where e.event = 'cover_arrived' $f$;
  r := pg_temp.t(r, 'S1 detecta una copia de quién está en el puesto, por las actas y por las llegadas',
    pg_temp.usan(pat_actas, leen_actas) like '%zz_copia_titular%' and pg_temp.usan(pat_llegadas, leen_llegadas) like '%zz_copia_cubre%');
  r := pg_temp.t(r, 'S2 detecta una copia de la cola de avisos', pg_temp.usan(pat_cola, duenas_cola) like '%zz_copia_cola%');
  r := pg_temp.t(r, 'S3 detecta una copia del título "Sin señales"', pg_temp.usan(pat_senales, duenas_senales) like '%zz_copia_senales%');
  create function private.zz_copia_panico() returns void language sql as $f$ insert into public.panic_events (id) values (null) $f$;
  r := pg_temp.t(r, 'S5 detecta una copia de crear el pánico', pg_temp.usan(pat_panico, duenas_panico) like '%zz_copia_panico%');
  create function private.zz_copia_causa() returns int language sql as $f$ select count(*)::int from public.alerts a where a.cause_hold $f$;
  r := pg_temp.t(r, 'S6 detecta a quien decide por su cuenta si la causa terminó', pg_temp.usan(pat_causa, duenas_causa) like '%zz_copia_causa%');
  create function private.zz_copia_vacio() returns void language sql as $f$ select private.alert_open(p_kind => 'puesto_sin_guarda', p_company_id => null, p_source => 'relief', p_source_id => null, p_severity => 'red', p_title => 'x') $f$;
  r := pg_temp.t(r, 'S12 detecta a quien abre "Puesto sin guarda" por su cuenta', pg_temp.usan(pat_vacio, duenas_vacio) like '%zz_copia_vacio%');
  drop function private.zz_copia_vacio();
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
  v := pg_temp.sobran('\m(alert_commit|cover_link)\s*\(', array['public.cover_cant_arrive', 'public.cover_delay', 'private.cover_link', 'private.shift_cover_do', 'public.alert_respond', 'private.alert_ladder_tick', 'private.cover_keep', 'private.cover_arrived_apply']);
  r := pg_temp.t(r, 'R10 "Voy", "Me atraso", "No puedo llegar", la llegada y el reloj pasan por la dueña del compromiso' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R10 la dueña lee quién va de private.post_on_way, no de la persona anotada en la alerta',
    (select p.prosrc ~ '\mpost_on_way\s*\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'alert_commit'));
  r := pg_temp.t(r, 'R10 la dueña toma el sitio, después las alertas, y las lee ya tomadas (no decide con una copia de antes)',
    (select p.prosrc ~ 'cover_lock\(v_site\);.*for no key update\);.*foreach v_id in array v_ids loop\s*select \* into a from public\.alerts where id = v_id;'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'alert_commit'));
  r := pg_temp.t(r, 'R10 el aviso al supervisor cuando manda monitoreo o administración va a los supervisores de ese sitio (step_people)',
    (select p.prosrc ~ 'cover_sent:' and p.prosrc ~ '\mstep_people\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'shift_cover_do'));
  r := pg_temp.t(r, 'R10 el reloj aísla cada envío y cada alerta y anota el fallo (uno no calla a los demás), en sus dos mitades',
    (select (select count(*) from regexp_matches(p.prosrc, 'exception when others then\s*perform private\.server_error\(', 'g')) = 2
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'alert_ladder_tick'));
  r := pg_temp.t(r, 'R10 qué se dice del puesto cuando deja de ir quien iba lo dice una sola función, que mira quién está: la dueña no lo escribe por su cuenta',
    (select p.prosrc ~ '\mpost_guards\s*\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_gap_text')
    and pg_temp.sobran('\mcover_gap_text\s*\(', array['private.alert_commit']) is null
    and (select pg_temp.limpio(p.prosrc) !~* 'sin guarda' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'alert_commit'));
  r := pg_temp.t(r, 'R10 la dueña pregunta si el puesto todavía pide guarda (R19)',
    pg_temp.sobran('\mpost_off_hours\s*\(', array['private.alert_commit', 'private.alert_off_hours']) is null
    and pg_temp.sobran('\malert_off_hours\s*\(', array['private.alert_hold', 'private.alert_card_who']) is null);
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
    (select p.prosrc ~ 'private\.is_relief_for\(' and p.prosrc ~ 'private\.post_known_since\(' from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'private' and p.proname = 'cover_relieved_by')
    and (select (select count(*) from regexp_matches(p.prosrc, 'private\.cover_relieved_by\(', 'g')) = 2
                and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~ 'is_relief_for|held_since|arrival_from'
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
  -- Quién llegó a cubrir y sigue en el puesto lo dice private.post_people. La cuenta de quién sobra
  -- no lo vuelve a decidir: con su propia copia contaba a quien ya había entregado, rotado o salido del sitio.
  r := pg_temp.t(r, 'R10 la cuenta de quién sobra no decide por su cuenta quién sigue en el puesto (se lo pregunta a post_people), y con el puesto completo libera a quien llegó y ya no está',
    (select p.prosrc ~ 'from private\.post_people\(p_post\)' and p.prosrc ~ 'c\.counts as here'
            and p.prosrc ~ 'not k\.here and n\.present >= n\.seats'
            and regexp_replace(p.prosrc, '--[^\n]*', '', 'g') !~ 'guard_presence|cover_presence|post_handovers|cover_arrived|cover_open'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_excess'));
  -- "Ya está en…" va a monitoreo y a quien lo mandó (Isaac, 24 dic). A toda la administración no.
  r := pg_temp.t(r, 'R10 la llegada de quien cubre avisa a monitoreo y a quien lo mandó, no a toda la administración',
    (select p.prosrc ~ 'cover_arrive:'
            and p.prosrc ~ 'p\.role::text = ''monitoreo'' or p\.id = \(select e\.actor_id from public\.shift_events e where e\.id = p_event\)'
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'cover_arrive_do'));
  -- R12. Las filas de puestos y sitios (C119)
  v := pg_temp.toman('site_posts', 'update|no key update|share|key share', array['private.posts_lock']);
  r := pg_temp.t(r, 'R12 C119 solo private.posts_lock toma la fila de un puesto' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.toman('sites', 'update|no key update|share|key share', array['private.site_rows_lock']);
  r := pg_temp.t(r, 'R12 C119 solo private.site_rows_lock toma la fila de un sitio' || coalesce(' (' || v || ')', ''), v is null);
  v := concat_ws(', ', pg_temp.toman('site_posts', 'update', '{}'), pg_temp.toman('sites', 'update', '{}'),
                       pg_temp.toman('profiles', 'update', '{}'), pg_temp.toman('companies', 'update', '{}'));
  r := pg_temp.t(r, 'R12 C119 nadie toma con "for update" un puesto, un sitio, una persona o una empresa: frenaría un SOS' || coalesce(' (' || nullif(v, '') || ')', ''), v = '');
  v := pg_temp.toman('alerts', 'update', '{}');
  r := pg_temp.t(r, 'R12 C309 nadie toma con "for update" una alerta: frenaría a quien guarda una nota, y puede chocar con él' || coalesce(' (' || v || ')', ''), v is null);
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
  v := pg_temp.sobran('\mcover_arrived_apply\s*\(', array['private.cover_arrived_alerts']);
  r := pg_temp.t(r, 'R10 la llegada de quien cubre tiene una sola dueña, y la usan el disparador y el reloj' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_copia_camino(p_site uuid) returns void language plpgsql as $f$
  begin
    if exists (select 1 from public.shift_events e where e.site_id = p_site and e.needs_arrival) then
      raise exception 'ya va alguien' using errcode = 'CV001';
    end if;
  end $f$;
  r := pg_temp.t(r, 'S11 detecta a quien rechaza "ya va alguien en camino" por su cuenta', pg_temp.usan('CV001', array['private.shift_cover_do']) like '%zz_copia_camino%');
  drop function private.zz_copia_camino(uuid);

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
  create function private.zz_toma_alerta(p uuid) returns void language plpgsql as $f$
  declare a record; begin for a in select x.id from public.alerts x join public.companies c on c.id = x.company_id where c.id = p order by x.id for update of x skip locked loop null; end loop; end $f$;
  create function private.zz_toma_alerta_bien(p uuid) returns void language plpgsql as $f$
  begin perform 1 from public.alerts where id = p for no key update; perform 1 from public.alert_returns r where r.alert_id = p for update; end $f$;
  v := pg_temp.toman('alerts', 'update', '{}');
  r := pg_temp.t(r, 'S12 C309 detecta el "for update" sobre una alerta, y no el modo bueno ni el de otra tabla  [' || coalesce(v, 'nada') || ']', v = 'private.zz_toma_alerta');
  -- C120: sin cada paso, o con el candado después de la fila, la comprobación se pone en rojo.
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'temp_assign_tick';
  w := substr(w, strpos(w, 'for t in select * from public.guard_temp_assignments'));  -- la vuelta que quita; la de antes solo da la entrada
  r := pg_temp.t(r, 'S12 C120 detecta si al reloj le falta un paso, si el candado espera o si cambian de orden',
    not pg_temp.pasos(replace(w, 'cover_lock(t.site_id, false)', 'cover_lock(t.site_id, true)'))
    and not pg_temp.pasos(replace(w, 'for update skip locked', 'for update'))
    and not pg_temp.pasos(replace(w, 'private.guard_post_held(t.guard_id, t.site_id)', 'private.otra_cosa(t.guard_id)'))
    and not pg_temp.pasos(regexp_replace(w, 'if not private\.cover_lock\(t\.site_id, false\) then\s*continue;\s*end if;', ''))
    and not pg_temp.pasos(regexp_replace(w, '(if not private\.cover_lock\(t\.site_id, false\) then\s*continue;\s*end if;)(.*?for update skip locked;)', '\2 \1'))
    and not pg_temp.pasos(replace(w, 'if not exists (select 1 from public.guard_temp_assignments o', 'if not exists (select 1 from public.guard_sites o')));

  -- R13: qué hecho es una alerta.
  v := pg_temp.usan('(?i)\minsert\s+into\s+(public\.)?"?alerts\M', array['private.alert_open']);
  r := pg_temp.t(r, 'R13 C32 solo private.alert_open crea alertas' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.cambian_hecho();
  r := pg_temp.t(r, 'R13 C32 solo private.alert_fact cambia el hecho o el título (lo cambian: ' || coalesce(v, 'nadie') || ')', v = 'private.alert_fact');
  v := pg_temp.titulos_de_mas();
  r := pg_temp.t(r, 'R13 C30 solo nombran un título las funciones de la lista cerrada, y las mismas veces' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(c.table_schema || '.' || c.table_name || '.' || c.column_name, ', ') into v from information_schema.columns c
   where c.data_type = 'text' and ((c.table_schema, c.table_name) = ('private', 'alert_kinds') or (c.table_schema, c.table_name, c.column_name) = ('public', 'alerts', 'kind'))
     and not exists (select 1 from regexp_split_to_table(current_setting('prueba.reglas'), E'\n') l
                      where l = c.table_schema || '.' || c.table_name || E'\t' || c.column_name || E'\tkeep');
  r := pg_temp.t(r, 'R13 C42 la copia de pruebas conserva el hecho de cada alerta y la tabla de hechos' || coalesce(' (falta en ci/anonimizar-reglas.tsv: ' || v || ')', ''),
    v is null and current_setting('prueba.reglas') like '%public.alerts%');
  -- Funciones falsas, una por cada cosa que no puede pasar.
  create function private.zz_abre() returns void language sql as $f$ insert into public.alerts (company_id) values (null) $f$;
  r := pg_temp.t(r, 'S13 C32 detecta a quien crea una alerta por su cuenta',
    pg_temp.usan('(?i)\minsert\s+into\s+(public\.)?"?alerts\M', array['private.alert_open']) = 'private.zz_abre');
  create function private.zz_cambia_1(p uuid) returns void language plpgsql as $f$ begin update public.alerts a set severity = 'red', title = 'x' where a.id = p; end $f$;
  create function private.zz_cambia_2(p uuid) returns void language plpgsql as $f$ begin update public.alerts set (severity, kind) = ('red', 'otro') where id = p; end $f$;
  create function private.zz_cambia_3(p uuid) returns void language plpgsql as $f$
  begin UPDATE only alerts as a SET detail = (select 'x; where' from public.sites s where s.id = a.site_id limit 1), Title = 'x' from public.sites t where a.id = p; end $f$;
  create function private.zz_cambia_no(p uuid) returns void language plpgsql as $f$
  begin update public.alerts set detail = 'title = x' where id = p and kind = 'otro' and title = 'x'; end $f$;
  create function private.zz_cambia_4() returns trigger language plpgsql as $f$ begin new.kind := 'otro'; return new; end $f$;
  create trigger zz before insert on public.alerts for each row execute function private.zz_cambia_4();
  v := pg_temp.cambian_hecho();
  r := pg_temp.t(r, 'S13 C32 detecta a quien cambia el hecho o el título, solo o junto con el color, y no a quien nada más lo compara  [' || coalesce(v, 'nada') || ']',
    v = 'private.alert_fact, private.zz_cambia_1, private.zz_cambia_2, private.zz_cambia_3, private.zz_cambia_4');
  v := pg_temp.titulos_de_mas();
  r := pg_temp.t(r, 'S13 C30 detecta a quien nombra un título sin estar en la lista, lo escriba como lo escriba',
    v like '%private.zz_cambia_1 (1 veces, en la lista no está)%' and v like '%private.zz_cambia_3 (1 veces%' and v not like '%private.alert_ring%');
  update pg_temp.titulos set veces = veces - 1 where funcion = 'private.alert_ring';
  r := pg_temp.t(r, 'S13 C30 detecta una mención más en una función de la lista', pg_temp.titulos_de_mas() like '%private.alert_ring%');
  -- R15 (foto C13)
  v := pg_temp.deciden_foto();
  r := pg_temp.t(r, 'R15 foto C13 quién ve la foto de una persona solo lo decide private.can_view_person' || coalesce(' (' || v || ')', ''), v is null
    and exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects' and cmd = 'SELECT' and qual ~ 'can_view_person'));
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'person_photos';
  r := pg_temp.t(r, 'R15 foto C13 person_photos le pregunta a la dueña', pg_temp.foto_pregunta(w));
  r := pg_temp.t(r, 'S15 foto C13 detecta si person_photos deja de preguntar o suma a alguien',
    not pg_temp.foto_pregunta(replace(w, ' and private.can_view_person(p.id)', ''))
    and not pg_temp.foto_pregunta(replace(w, 'private.can_view_person(p.id);', 'private.can_view_person(p.id) or p.role = ''guard'';')));
  foreach v in array array[
    $f$bucket_id = 'avatars' and private.monitor_company() is not null$f$,
    $f$bucket_id = 'avatars' and (private.can_view_person(private.try_uuid((storage.foldername(name))[1])) or private.monitor_company() is not null)$f$,
    $f$private.monitor_company() is not null$f$] loop
    execute 'create policy zz_copia_foto on storage.objects for select to authenticated using (' || v || ')';
    r := pg_temp.t(r, 'S15 foto C13 detecta una política que decide por su cuenta: ' || v, pg_temp.deciden_foto() = 'zz_copia_foto');
    drop policy zz_copia_foto on storage.objects;
  end loop;

  -- R20: la escalera.
  v := pg_temp.escalan(true);
  r := pg_temp.t(r, 'R20 C32 C83 cada paso de la escalera tiene una sola dueña' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.escalan(false);
  r := pg_temp.t(r, 'R20 la lista no tiene funciones que ya no lo hacen' || coalesce(' (' || v || ')', ''), v is null);
  v := (select string_agg(j.jobname, ', ') from cron.job j, pg_proc p join pg_namespace n on n.oid = p.pronamespace
         where j.command ~ ('\m' || n.nspname || '\.' || p.proname || '\s*\(') and pg_temp.limpio(p.prosrc) ~ '\malert_climb\s*\(');
  r := pg_temp.t(r, 'R20 un solo reloj sube y repite: ' || coalesce(v, 'ninguno'), v = 'alert-ladder');

  -- R23: cómo está un puesto (si pide guarda y si está vacío), y desde cuándo dice la alerta lo que dice.
  v := pg_temp.juntan_puesto();
  r := pg_temp.t(r, 'R23 C18 si un puesto pide guarda y si está vacío lo junta una sola función: ' || coalesce(v, 'ninguna'), v = 'private.post_need');
  create function private.zz_vacio(p uuid) returns boolean language sql as $f$ select private.post_needs_guard(p) and not exists (select 1 from private.post_people(p) g where g.counts) $f$;
  create function private.zz_fuera(p uuid) returns boolean language sql as $f$ select exists (select 1 from private.post_empty(p)) and not private.post_needs_guard(p, now()) $f$;
  create function private.zz_solo(p uuid) returns boolean language plpgsql as $f$ begin return private.post_needs_guard(p) and not exists (select 1 from private.post_guards(p)); end $f$;
  create function private.zz_estado(p uuid) returns boolean language sql as $f$ select private.post_needs_guard(p) and exists (select 1 from private.post_state(p) s where s.state <> 'occupied') $f$;
  v := pg_temp.juntan_puesto();
  r := pg_temp.t(r, 'S23 C18 detecta a quien lo junta por su cuenta, con quién está, con el vacío, con un recorte o con el estado  [' || coalesce(v, 'nada') || ']',
    v = 'private.post_need, private.zz_estado, private.zz_fuera, private.zz_solo, private.zz_vacio');
  drop function private.zz_vacio(uuid); drop function private.zz_fuera(uuid); drop function private.zz_solo(uuid); drop function private.zz_estado(uuid);
  select string_agg(n.nspname || '.' || p.proname, ', ' order by p.proname) into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and pg_temp.limpio(p.prosrc) ~ '\mfact_at\s*(=|:=)\s*(now|case|coalesce|clock|p_|v_)';
  r := pg_temp.t(r, 'R23 C28 la hora del hecho la escribe una sola función: ' || coalesce(v, 'ninguna'), v = 'private.alert_fact');
  create function private.zz_sube(p uuid) returns void language plpgsql as $f$ begin update public.alerts set severity = 'red', step = 3 where id = p; end $f$;
  create function private.zz_pasa(p uuid) returns void language plpgsql as $f$ begin update public.alerts x set case_state = case when x.step = 3 then 'escalated' else x.case_state end where id = p; end $f$;
  create function private.zz_va(p uuid) returns void language plpgsql as $f$ begin update public.alerts set detail = 'x', attend_state = 'en_camino' where id = p; end $f$;
  create function private.zz_espejo(a public.alerts) returns boolean language sql as $f$ select a.cover_state = 'en_camino' $f$;
  create function private.zz_vence(a public.alerts) returns boolean language sql as $f$ select a.attend_eta < now() $f$;
  create function private.zz_pasos() returns int language sql as $f$ select count(*)::int from public.alert_alarm_steps $f$;
  create function private.zz_vaya() returns text language sql as $f$ select 'Ya no vaya, gracias.'::text $f$;
  create function private.zz_avisa(p uuid) returns void language plpgsql as $f$ begin perform private.push_enqueue(p, null, 'alert', 'x', 'x', 'x'); end $f$;
  v := pg_temp.escalan(true);
  r := pg_temp.t(r, 'S19 C32 detecta a quien sube, promete, avisa, lee el espejo o escribe "Ya no vaya" por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'cambia el paso: private.zz_sube; la pasa a administración: private.zz_pasa; escribe el compromiso: private.zz_va; lee el espejo: private.zz_espejo; '
        || 'decide si ya venció: private.zz_vence; lee los pasos: private.zz_pasos; escribe "Ya no vaya": private.zz_vaya; manda un aviso: private.zz_avisa');

  -- R16: las rondas.
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'site_rounds';
  r := pg_temp.t(r, 'R16 C12 site_rounds le pregunta a sus dos dueñas', pg_temp.rondas_pregunta(w));
  r := pg_temp.t(r, 'S16 C12 detecta si site_rounds deja de preguntar o elige los puntos por su cuenta',
    not pg_temp.rondas_pregunta(replace(w, 'if not private.can_see_rounds(p_site) then', 'if false then'))
    and not pg_temp.rondas_pregunta(replace(w, 'private.can_see_rounds(p_site) then', 'private.can_see_rounds(p_site) and auth.uid() is null then'))
    and not pg_temp.rondas_pregunta(replace(w, 'where p.id in (select private.patrol_round_point_ids(r.id))) x', 'where p.site_id = r.site_id and p.active) x'))
    and not pg_temp.rondas_pregunta(replace(w, 'where p.id in (select private.patrol_round_point_ids(r.id))) x', 'where p.id in (select private.patrol_round_point_ids(r.id)) or p.id = any (r.point_ids)) x')));
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'can_see_rounds';
  r := pg_temp.t(r, 'R16 C12 quién ve las rondas lo contesta private.site_role, y nadie más', pg_temp.rondas_decide(w));
  r := pg_temp.t(r, 'S16 C12 detecta si can_see_rounds decide sola',
    not pg_temp.rondas_decide(replace(w, 'is not null', 'is not null or private.user_role() = ''monitoreo''')));
  v := pg_temp.escriben_puntos();
  r := pg_temp.t(r, 'R16 C12 solo private.trg_patrol_round_points escribe los puntos de una ronda (los escribe: ' || coalesce(v, 'nadie') || ')', v = 'private.trg_patrol_round_points');
  create function private.zz_puntos_1(p uuid) returns void language plpgsql as $f$ begin update public.patrol_rounds set status = 'done', point_ids = '{}' where id = p; end $f$;
  create function private.zz_puntos_2() returns trigger language plpgsql as $f$ begin new.point_ids := '{}'; return new; end $f$;
  create function private.zz_puntos_no(p uuid) returns boolean language sql as $f$ select point_ids = '{}' from public.patrol_rounds where id = p $f$;
  v := pg_temp.escriben_puntos();
  r := pg_temp.t(r, 'S16 C12 detecta a quien los escribe por su cuenta, y no a quien los lee  [' || coalesce(v, 'nada') || ']', v = 'private.trg_patrol_round_points, private.zz_puntos_1, private.zz_puntos_2');
  drop function private.zz_puntos_1(uuid); drop function private.zz_puntos_2(); drop function private.zz_puntos_no(uuid);
  -- R19: cuándo está completa una ronda.
  v := pg_temp.ronda_completa();
  r := pg_temp.t(r, 'R19 C16 cada pregunta sobre una ronda tiene una sola dueña, y quien cuenta para mostrar está en la lista (' || v || ')',
    v = 'escribe el total: private.trg_patrol_round_points; '
      || 'mira lo leído en una ronda: private.patrol_my_missed, private.patrol_round_left, private.patrol_tick, public.client_patrol_day, public.patrol_guard_state, public.patrol_status, public.site_rounds; '
      || 'busca la ronda de una lectura: private.patrol_round_for, private.track_round; pide los de una nueva: private.trg_patrol_round_points; '
      || 'pide lo que falta: private.patrol_notify, private.patrol_open_rounds, private.patrol_record, private.patrol_tick; '
      || 'pide la ronda de una lectura: private.patrol_record; pide las que hay en curso: public.patrol_status');
  create function private.zz_total(p uuid) returns void language sql as $f$ update public.patrol_rounds set held_at = null, points_total = 2 where id = p $f$;
  create function private.zz_cuenta(p uuid) returns bigint language sql as $f$ select count(*) from public.patrol_scans x where x.round_id = p $f$;
  create function private.zz_busca(p timestamptz) returns uuid language sql as $f$ select id from public.patrol_rounds where due_at <= p and p <= expires_at limit 1 $f$;
  create function private.zz_elige(p uuid) returns bigint language sql as $f$ select count(*) from private.patrol_points_for(p, null, false) $f$;
  create function private.zz_cierra(p uuid) returns void language sql as $f$ update public.patrol_rounds set status = 'done' where id = p $f$;
  v := pg_temp.ronda_completa();
  r := pg_temp.t(r, 'S19 C16 detecta a quien escribe el total, cuenta lo leído, busca la ronda, elige los puntos o la cierra sin preguntar  [' || v || ']',
    v like 'escribe el total: %private.zz_total; mira lo leído en una ronda: %private.zz_cuenta%; busca la ronda de una lectura: %private.zz_busca; %private.zz_elige; %; cierra una ronda sin preguntar: private.zz_cierra');
  -- R17: el lugar de un punto de ronda.
  v := pg_temp.lugar_del_punto();
  r := pg_temp.t(r, 'R17 C122 cada regla del lugar de un punto tiene una sola dueña (' || v || ')',
    v = 'lugar del mapa: private.patrol_point_spot, private.patrol_points_mark, public.save_patrol_points; '
      || 'lugar de una ronda cerrada: private.patrol_round_point_spot, private.trg_patrol_round_points; '
      || 'resume los puntos: private.patrol_points_mark; pide el resumen: public.patrol_editor, public.save_patrol_points');
  create function private.zz_mapa(p uuid) returns double precision language sql as $f$ select coalesce(lat, map_lat) from public.patrol_points where id = p $f$;
  create function private.zz_ronda(p uuid) returns jsonb language sql as $f$ select point_spots from public.patrol_rounds where id = p $f$;
  create function private.zz_marca(p uuid) returns text language sql as $f$ select md5(string_agg(name, '')) from public.patrol_points where site_id = p $f$;
  create function private.zz_pone_lugar(p uuid) returns void language sql as $f$ update public.patrol_points set name = 'x', lat = 14, lng = -90 where id = p $f$;
  create function private.zz_quita_lugar(p uuid) returns void language sql as $f$ update public.patrol_points set lat = null, lng = null where id = p $f$;
  v := pg_temp.lugar_del_punto();
  r := pg_temp.t(r, 'S17 C122 detecta a quien decide el lugar, lee el de una ronda, resume los puntos o escribe un lugar sin medirlo, y no a quien lo quita  [' || v || ']',
    v like 'lugar del mapa: private.patrol_point_spot, private.patrol_points_mark, private.zz_mapa, public.%; lugar de una ronda cerrada: %, private.zz_ronda; '
      || 'resume los puntos: private.patrol_points_mark, private.zz_marca; %; escribe un lugar sin medirlo: private.zz_pone_lugar');
  foreach v in array array['private.patrol_record', 'public.site_rounds', 'public.patrol_editor'] loop
    select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname || '.' || p.proname = v;
    r := pg_temp.t(r, 'R17 C122 ' || v || ' pregunta dónde está el punto y si está confirmado', pg_temp.pregunta_lugar(w));
  end loop;
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'patrol_record';
  r := pg_temp.t(r, 'S17 C122 detecta si patrol_record decide por su cuenta si está confirmado',
    not pg_temp.pregunta_lugar(replace(w, 'not v_spot.confirmed', 'pp.lat is null')) and not pg_temp.pregunta_lugar(replace(w, 'private.patrol_point_spot(pp)', '(select 1)')));
  -- R18 (C210 de docs/disenos/vista-entradas-y-camaras.md): entradas y cámaras.
  v := pg_temp.entradas_y_camaras();
  r := pg_temp.t(r, 'R18 C210 entradas y cámaras: cada regla tiene una sola dueña (' || v || ')',
    v = 'lee: private.site_marks_stamp, private.track_heading, public.save_site_marks, public.site_marks_view, public.site_outline_outside; escribe: public.save_site_marks; '
      || 'pide el resumen: public.save_site_marks, public.site_marks_view');
  create function private.zz_ve_camaras(p uuid) returns bigint language sql as $f$ select count(*) from public.site_marks where site_id = p $f$;
  create function private.zz_mueve_camara(p uuid) returns void language sql as $f$ update public.site_marks set lat = 14, lng = -90 where id = p $f$;
  v := pg_temp.entradas_y_camaras();
  r := pg_temp.t(r, 'S18 C210 detecta a quien las lee, las escribe o las mueve sin medir por su cuenta  [' || v || ']',
    v like 'lee: private.site_marks_stamp, private.track_heading, private.zz_ve_camaras, %; escribe: private.zz_mueve_camara, %; %; escribe sin medir: private.zz_mueve_camara');
  -- R19 (docs/disenos/ubicacion-real-del-guarda.md): la ubicación del guarda. Ninguna función de alertas, turnos o pánico la lee.
  v := pg_temp.ubicacion();
  w := 'lee: private.track_heading, private.track_mode, private.track_phone_ok, private.track_store, private.zone_quality, public.guard_place, public.round_path; '
    || 'escribe: private.track_cleanup_tick, private.track_store; arma la frase: private.place_advice';
  r := pg_temp.t(r, 'R19 la ubicación del guarda: cada regla tiene una sola dueña (' || v || ')', v = w);
  create function private.zz_lee_camino(p uuid) returns bigint language sql as $f$ select count(*) from private.guard_track where guard_id = p $f$;
  create function private.zz_pone_camino(p uuid) returns void language sql as $f$ update private.guard_track set lat = 1 where id = p $f$;
  create function private.zz_frase() returns text language sql as $f$ select 'Aquí el GPS a veces falla. Confírmelo con una llamada.' $f$;
  create function private.zz_limite(p uuid) returns boolean language sql as $f$ select t.since > now() - make_interval(days => 90) from private.track_turn(p, now()) t $f$;
  create function private.zz_regla_latido(p uuid) returns boolean language sql as $f$ select private.guard_turn_site(p, now()) = t.site_id from private.track_turn(p, now()) t $f$;
  v := pg_temp.ubicacion();
  r := pg_temp.t(r, 'S19 detecta a quien la lee, la cambia, arma otra frase, escribe un límite o decide con la regla del latido  [' || v || ']',
    v like '%private.zone_quality, private.zz_lee_camino, %' and v like '%escribe: private.track_cleanup_tick, private.track_store, private.zz_pone_camino; %'
      and v like '%arma la frase: private.place_advice, private.zz_frase; escribe un límite: private.zz_limite; usa la regla del latido: private.zz_regla_latido');
  -- R19 (C312 de docs/disenos/vista-contorno.md): el contorno, que por ahora no decide nada.
  v := pg_temp.contorno();
  r := pg_temp.t(r, 'R19 C312 contorno: cada regla tiene una sola dueña, y ni la llegada, ni el latido, ni las alertas lo miran (' || v || ')',
    v = 'lee: public.save_site_outline, public.site_outline_view; escribe: public.save_site_outline; lo pide: public.save_site_outline; pregunta si está dentro: public.site_outline_outside; '
      || 'revisa la forma: public.save_site_outline, public.site_outline_outside; cuenta por su lado: private.outline_has');
  create function private.zz_llega(p uuid) returns boolean language sql as $f$ select private.outline_has((public.site_outline_view(p) -> 'esquinas'), 14, -90) $f$;
  create function private.zz_dentro(p uuid, lat float8, lng float8) returns boolean language sql as $f$
    select point($3, $2) <@ (select ('(' || string_agg(point(c.lng, c.lat)::text, ',') || ')')::polygon from public.site_outline_corners c where c.site_id = p) $f$;
  create function private.zz_mueve_esquina(p uuid) returns void language sql as $f$ update public.site_outline_corners set lat = 14, lng = -90 where site_id = p $f$;
  v := pg_temp.contorno();
  r := pg_temp.t(r, 'S19 C312 detecta a quien lo lee, lo mueve, lo usa para decidir o hace la cuenta por su lado  [' || v || ']',
    v like 'lee: private.zz_dentro, %; escribe: private.zz_mueve_esquina, %; lo pide: private.zz_llega, %; pregunta si está dentro: private.zz_llega, %; %; '
      || 'cuenta por su lado: private.outline_has, private.zz_dentro; escribe sin medir: private.zz_mueve_esquina');
  -- R14: el número de caso.
  v := pg_temp.numeran();
  r := pg_temp.t(r, 'R14 C27 cada paso del número de caso tiene una sola dueña' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_pide(p uuid) returns void language plpgsql as $f$ begin perform private.next_case_no(p); end $f$;
  create function private.zz_pone(p uuid) returns void language plpgsql as $f$ begin update public.alerts set severity = 'red', case_no = 7 where id = p; end $f$;
  create function private.zz_numera(p uuid) returns void language plpgsql as $f$ begin perform private.alert_number(p); end $f$;
  create function private.zz_pregunta(a public.alerts) returns boolean language sql as $f$ select private.alert_is_case(a) $f$;
  create function private.zz_decide(a public.alerts) returns boolean language sql as $f$ select a.case_state = 'escalated' or (a.case_state = 'closed' and a.fault_type is not null) $f$;
  create function private.zz_nombra(a public.alerts) returns text language sql as $f$ select 'el caso #' || a.case_no $f$;
  v := pg_temp.numeran();
  r := pg_temp.t(r, 'S14 C27 detecta a quien pide un número, lo pone, manda a ponerlo, decide si es un caso o lo nombra por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'pide un número: private.zz_pide; pone un número: private.zz_pone; manda a numerar: private.zz_numera; pregunta si es un caso: private.zz_pregunta; '
        || 'decide si es un caso: private.zz_decide; nombra el caso: private.zz_nombra');

  -- R15: la llave de una fila.
  v := pg_temp.cambian_llave();
  r := pg_temp.t(r, 'R15 C305 ninguna función cambia algo que es parte de la llave de una tabla a la que otras apuntan' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_llave_1(p uuid) returns void language plpgsql as $f$ begin UPDATE only public.alerts as a SET severity = 'red', source_id = p where a.id = p; end $f$;
  create function private.zz_llave_2(p uuid) returns void language plpgsql as $f$ begin update public.patrol_points set (name, code) = ('x', 'y') where id = p; end $f$;
  create function private.zz_llave_no(p uuid) returns void language plpgsql as $f$ begin update public.alerts set severity = 'red' where source_id = p; end $f$;
  delete from pg_temp.llaves_vistas;
  v := pg_temp.cambian_llave();
  r := pg_temp.t(r, 'S15 C305 detecta a quien la cambia, solo o con otra cosa, también a las dos anotadas, y no a quien nada más la compara  [' || coalesce(v, 'nada') || ']',
    v = 'alerts.source_id en private.zz_llave_1, alerts.source_id en public.report_rejected_op, patrol_points.code en private.zz_llave_2, patrol_points.code en public.patrol_regenerate_code');
  create unique index zz_llave on public.alerts (company_id, case_no);
  v := pg_temp.cambian_llave();
  r := pg_temp.t(r, 'S15 C305 con el índice de antes, detecta a quien pone el número de caso', v like '%alerts.case_no en private.alert_number,%' and v like '%alerts.case_no en private.panic_finish,%');
  drop index public.zz_llave;
  -- R18: con qué papel mira y actúa una persona en un sitio.
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'site_role';
  r := pg_temp.t(r, 'R18 C16 con qué papel se mira un sitio lo suman photo_manages_site y monitor_company con el módulo, y nadie más', pg_temp.papel_decide(w));
  r := pg_temp.t(r, 'S18 C16 detecta si site_role mira la cuenta o suelta el módulo',
    w is not null and not pg_temp.papel_decide(replace(w, 'private.photo_manages_site(p_site)', 'private.photo_manages_site(p_site) or private.user_role() = ''supervisor'''))
    and not pg_temp.papel_decide(regexp_replace(w, 'and private\.module_on\(s\.company_id, ''monitoreo''\)', '')));
  select string_agg(x, ', ' order by x) into v from unnest(pg_temp.leen_el_rol()) x where x <> all (leen_rol);
  r := pg_temp.t(r, 'R18 C16 nadie más lee el rol de la cuenta para algo de un sitio' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(x, ', ' order by x) into v from unnest(leen_rol) x where x <> all (pg_temp.leen_el_rol());
  r := pg_temp.t(r, 'R18 C16 la lista no trae de más' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.no_preguntan(preguntan_papel);
  r := pg_temp.t(r, 'R18 C16 las que pasaron a la dueña le preguntan' || coalesce(' (' || v || ')', ''), v is null);
  r := pg_temp.t(r, 'R18 C16 ya no existen las que decidían por la cuenta', not exists (select 1 from pg_proc where proname in ('alert_actor_role', 'counts_role')));
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'supervisor_overview';
  r := pg_temp.t(r, 'R18 C16 la lista de sitios dice cuáles son de los suyos', pg_temp.limpio(w) ~ '''mine'', q\.quien = ''manager''');
  create function private.zz_actua(p uuid) returns boolean language sql as $f$ select private.user_role() = 'supervisor' and exists (select 1 from public.sites where id = p) $f$;
  create function private.zz_actua_2(p uuid) returns boolean language sql as $f$
    select exists (select 1 from public.alerts a join public.profiles x on x.company_id = a.company_id where a.id = p and x.role = 'supervisor') $f$;
  create function private.zz_actua_no(p uuid) returns text language sql as $f$ select 'x' /* private.user_role() */ from public.sites where id = p $f$;
  select string_agg(x, ', ' order by x) into v from unnest(pg_temp.leen_el_rol()) x where x <> all (leen_rol);
  r := pg_temp.t(r, 'S18 C16 detecta una función nueva que decide por la cuenta, también con un join  [' || coalesce(v, 'nada') || ']', v = 'private.zz_actua, private.zz_actua_2');
  r := pg_temp.t(r, 'S18 C16 detecta a quien deja de preguntarle', pg_temp.no_preguntan(array['private.zz_actua > private.site_role', 'private.novelty_can_see > private.site_role']) = 'private.zz_actua > private.site_role');
  drop function private.zz_actua(uuid); drop function private.zz_actua_2(uuid); drop function private.zz_actua_no(uuid);

  -- R17 (C311 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md): cuántos guardas a la vez lleva un puesto lo decide private.site_post_one_guard.
  v := pg_temp.deciden_cupo(leen_cupo);
  r := pg_temp.t(r, 'R17 C311 un puesto, un guarda: nadie más lee ni limita cuántos a la vez' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_cupo(p uuid) returns boolean language sql as $f$ select guards_on_duty > 1 from public.site_posts where id = p $f$;
  alter table public.site_posts add constraint zz_tope check (guards_on_duty <= 3);
  v := pg_temp.deciden_cupo(leen_cupo);
  r := pg_temp.t(r, 'S17 C311 detecta una función nueva que lee el cupo y otra restricción sobre esa columna  [' || coalesce(v, 'nada') || ']',
    v = 'lee: private.zz_cupo; limita: zz_tope');
  drop function private.zz_cupo(uuid); alter table public.site_posts drop constraint zz_tope;

  -- R21 (C19 de docs/disenos/estancias-en-el-puesto.md): quién está en cada puesto, guardado.
  v := pg_temp.estancias();
  r := pg_temp.t(r, 'R21 C19 C21 las estancias tienen dos que escriben, y las leen solo quien dice quién está, quien dice quién fue el último y quien las mantiene (' || v || ')',
    v = 'escribe: private.post_stay_close, private.post_stay_open; lee: private.can_deliver, private.cover_place, private.guard_covering, private.guard_post_held, private.guard_turn_site, private.handover_displace, private.patrol_round_for, '
      || 'private.post_entry, private.post_held_at, private.post_known_since, private.post_last_out, private.post_manned_since, private.post_move_lock, private.post_need, private.post_people, private.post_stay_place, '
      || 'private.post_stay_write, private.shift_double, private.shift_unnamed, private.track_turn; pregunta si terminó: private.post_stay_close, private.post_stay_open');
  v := pg_temp.usan(pat_turno, preguntan_turno);
  r := pg_temp.t(r, 'R21 C21 nadie nuevo le pregunta el puesto al turno: dónde está quien llegó lo dice private.cover_place' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_turno, preguntan_turno);
  r := pg_temp.t(r, 'R21 la lista de quién le pregunta el puesto al turno se achica: tache de preguntan_turno' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan(pat_sitio, sitio_del_turno);
  r := pg_temp.t(r, 'R21 C21 nadie nuevo le pregunta el sitio al turno: dónde está quien llegó lo dice private.cover_place' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sobran(pat_sitio, sitio_del_turno);
  r := pg_temp.t(r, 'R21 la lista de quién le pregunta el sitio al turno se achica: tache de sitio_del_turno' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_sitio(p uuid) returns uuid language sql as $f$
    select sh.site_id from public.shifts sh join public.shift_events e on e.shift_id = sh.id where e.event = 'covered' and e.covered_by = p $f$;
  r := pg_temp.t(r, 'S20 detecta a quien le pregunta el sitio al turno', pg_temp.usan(pat_sitio, sitio_del_turno) like '%private.zz_sitio%');
  drop function private.zz_sitio(uuid);
  -- La forma que tenía private.cover_off_notify: el sitio del envío, sin nombrar ninguna clase de hecho.
  create function private.zz_aviso(p uuid) returns uuid language sql as $f$ select e.site_id from public.shift_events e where e.id = p $f$;
  r := pg_temp.t(r, 'S20 detecta a quien toma el sitio del aviso de envío', pg_temp.usan(pat_sitio, sitio_del_turno) like '%private.zz_aviso%');
  drop function private.zz_aviso(uuid);
  create function private.zz_termina(p uuid) returns void language sql as $f$ update public.post_stays set ended_at = now(), reason = 'moved' where id = p $f$;
  create function private.zz_quien(p uuid) returns uuid language sql as $f$ select guard_id from public.post_stays where post_id = p and ended_at is null limit 1 $f$;
  create function private.zz_termino(p uuid) returns boolean language sql as $f$ select exists (select 1 from private.post_stay_over(p, p, null, now())) $f$;
  create view private.zz_estan as select post_id, guard_id from public.post_stays where ended_at is null;
  v := pg_temp.estancias();
  r := pg_temp.t(r, 'S20 C19 detecta a quien las escribe, las lee para decidir (también una vista) o pregunta por su cuenta  [' || v || ']',
    v like 'escribe: %, private.zz_termina; lee: %, private.zz_estan, private.zz_quien; pregunta si terminó: %, private.zz_termino');
  drop view private.zz_estan; drop function private.zz_termina(uuid); drop function private.zz_quien(uuid); drop function private.zz_termino(uuid);
  -- R29 (C18 de docs/disenos/ningun-reloj-saca-del-puesto.md, reglas base 27 y 28): del puesto se sale entregando, porque otro lo recibe o porque
  -- administración cierra el turno; de cubrir, yéndose o cuando lo relevan. Las dos de la lista miran horas solo de quien no ha llegado.
  v := pg_temp.sacan_por_horas(array['private.cover_end_without_site', 'private.cover_release']);
  r := pg_temp.t(r, 'R29 C18 ningún reloj saca a nadie por las horas que lleva' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.sueltan_telefono();
  r := pg_temp.t(r, 'R29 C18 cuándo suelta el teléfono lo decide solo private.guard_duty_now, y public.guard_context lo repite (' || v || ')',
    v = 'private.guard_duty_now, public.guard_context');
  create function private.zz_saca(p uuid) returns void language sql as $f$
    insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at)
    select h.company_id, h.site_id, h.post_id, h.id, h.actor_id, 'abandoned', now() from public.post_handovers h where h.post_id = p and h.created_at < now() - interval '14 hours' $f$;
  create function private.zz_echa(p uuid) returns void language plpgsql as $f$
    begin perform private.cover_leave(e.covered_by, p, 'Pasaron 12 horas.') from public.shift_events e where e.event = 'covered' and e.happened_at + make_interval(hours => 12) < now(); end $f$;
  create function private.zz_suelta(p uuid) returns jsonb language sql as $f$ select jsonb_build_object('stale', p is not null) $f$;
  v := pg_temp.sacan_por_horas(array['private.cover_end_without_site', 'private.cover_release']) || '; ' || pg_temp.sueltan_telefono();
  r := pg_temp.t(r, 'S29 C18 detecta a quien saca por horas, del puesto o de cubrir, y a quien decide por su cuenta cuándo suelta el teléfono  [' || v || ']',
    v = 'private.zz_echa, private.zz_saca; private.guard_duty_now, private.zz_suelta, public.guard_context');
  drop function private.zz_saca(uuid); drop function private.zz_echa(uuid); drop function private.zz_suelta(uuid);
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'private' and p.proname = 'guard_turn_site';
  r := pg_temp.t(r, 'R29 C27 de qué sitio es un reporte lo contesta la estancia, de quien recibió y de quien cubre, sin horas', not pg_temp.reporte_con_horas(w));
  r := pg_temp.t(r, 'S29 C27 detecta si vuelve a mirar solo a quien recibió, o a ponerle horas',
    pg_temp.reporte_con_horas(replace(w, 's.guard_id = p_guard and p_at', 's.guard_id = p_guard and s.reception_id is not null and p_at'))
    and pg_temp.reporte_con_horas(replace(w, 'p_at >= s.since', 'p_at >= s.since and p_at < now() + interval ''30 minutes''')));
  -- R30 (C19 de docs/disenos/el-turno-dice-su-puesto.md, reglas base 1, 3 y 6): lo que el turno y el puesto ya dicen no se deduce otra vez.
  select string_agg(k || ': ' || pg_temp.turno_deducido(k), '; ' order by k) into v from unnest(array['puesto', 'empezó', 'nota', 'horario', 'llave']) k;
  r := pg_temp.t(r, 'R30 C19 nadie más deduce el puesto de un turno, su cobertura, el horario del puesto ni la llave de su aviso' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.turno_deducido('marca');
  r := pg_temp.t(r, 'R30 C19 una cobertura la marca solo public.site_cover_open, y la quita solo el cambio de puesto (' || coalesce(v, 'nadie') || ')', v = 'private.shifts_to_post, public.site_cover_open');
  create function private.zz_puesto(p uuid) returns uuid language sql as $f$ select coalesce(sh.post_id, private.guard_site_post(sh.guard_id, sh.site_id)) from public.shifts sh where sh.id = p $f$;
  create function private.zz_curso(p uuid) returns uuid language sql as $f$ select sh.id from public.shifts sh where sh.site_id = p and sh.starts_at > now() - interval '24 hours' and sh.starts_at <= now() $f$;
  create function private.zz_nota(p uuid) returns boolean language sql as $f$ select sh.notes like 'Cobertura:%' from public.shifts sh where sh.id = p $f$;
  create function private.zz_hora(p uuid) returns boolean language sql as $f$ select sp.cover_from = sp.cover_to or now()::time between sp.cover_from and sp.cover_to from public.site_posts sp where sp.id = p $f$;
  create function private.zz_llave(p uuid) returns uuid language sql as $f$ select md5(p::text || '|late')::uuid $f$;
  create function private.zz_tapa(p uuid) returns void language sql as $f$ update public.shifts set is_cover = true where id = p $f$;
  select string_agg(pg_temp.turno_deducido(k), ', ' order by k collate "C") into v from unnest(array['puesto', 'empezó', 'nota', 'horario', 'llave', 'marca']) k;
  r := pg_temp.t(r, 'S30 C19 detecta a quien vuelve a deducir cada una de las seis  [' || v || ']',
    v = 'private.zz_curso, private.zz_hora, private.zz_llave, private.shifts_to_post, private.zz_tapa, public.site_cover_open, private.zz_nota, private.zz_puesto');
  drop function private.zz_puesto(uuid); drop function private.zz_curso(uuid); drop function private.zz_nota(uuid); drop function private.zz_hora(uuid); drop function private.zz_llave(uuid); drop function private.zz_tapa(uuid);
  -- R31 (C12 de docs/disenos/la-estancia-guarda-la-hora-del-toque.md): desde cuándo estuvo alguien lo dice la hora del toque.
  v := pg_temp.leen_cuando_se_supo();
  r := pg_temp.t(r, 'R31 C12 cuándo se supo de una estancia solo lo leen quien la escribe, la espera de la roja y quien compara con una alerta (' || v || ')',
    v = 'private.post_known_since, private.post_manned_since, private.post_need, private.post_stay_close, private.post_stay_open');
  create function private.zz_desde(p uuid) returns timestamptz language sql as $f$ select s.known_since from public.post_stays s where s.id = p $f$;
  r := pg_temp.t(r, 'S31 C12 detecta a quien la use para decir desde cuándo está', pg_temp.leen_cuando_se_supo() ~ 'private\.zz_desde');
  drop function private.zz_desde(uuid);
  -- R22 (C25 de docs/disenos/el-caso-abierto-no-se-pide-solo.md): si cambió algo en un caso lo contesta public.alert_case_stamp.
  select p.prosrc into w from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = 'alert_case_stamp';
  v := pg_temp.huella_mal(w);
  r := pg_temp.t(r, 'R22 C25 la huella del caso le pregunta a las funciones de la pantalla y nadie más arma otra' || coalesce(' (' || v || ')', ''), w is not null and v is null);
  create function private.zz_huella(p uuid) returns text language sql as $f$ select md5(string_agg(m.body, '')) from public.alert_messages m where m.alert_id = p $f$;
  v := pg_temp.huella_mal(replace(replace(w, 'public.alert_rings(a.id)', '(select count(*) from public.push_outbox)'), 'p.sms_total', 'p.pos_at'));
  r := pg_temp.t(r, 'S22 C25 detecta a quien deja de preguntar, mira la posición o arma otra huella  [' || coalesce(v, 'nada') || ']',
    v = 'no pregunta: alert_rings; lee de más: push_outbox, pos_at; otra huella: private.zz_huella');
  r := pg_temp.t(r, 'S22 C25 detecta que la huella deje de mirar la fila de la alerta', pg_temp.huella_mal(replace(w, 'to_jsonb(a)', 'null')) like 'no mira la fila de la alerta%');
  drop function private.zz_huella(uuid);
  -- R24 (C20 de docs/disenos/el-latido-se-guarda-primero.md): el latido se guarda, se decide de qué teléfono es y se termina en un solo lugar.
  -- Del teléfono del turno: duty_phone_says contesta; duty_phone_check lo anota; guard_phone_claim lo suelta al terminar el turno;
  -- phone_key_link le cambia el nombre al mismo teléfono; las demás solo leen desde qué hora es.
  w := 'latidos: private.beat_settle, private.guard_beat_store; ubicación: private.guard_beat_store; '
    || 'teléfono del turno: private.beat_settle, private.duty_phone_check, private.duty_phone_guard, private.duty_phone_says, private.guard_beat_store, public.guard_phone_claim, public.phone_key_link; '
    || 'terminado: private.beat_finish, private.beat_settle, private.guard_beat_store; al escribir: trg_hand_cut_after_close';
  v := pg_temp.latidos();
  r := pg_temp.t(r, 'R24 C20 el latido, su teléfono y lo que va después tienen una sola dueña cada uno' || case when v <> w then ' (' || v || ')' else '' end, v = w);
  create function private.zz_latido(p uuid) returns void language sql as $f$ update public.guard_presence set last_beat_at = now() where guard_id = p; delete from public.guard_beats where guard_id = p $f$;
  create function private.zz_telefono(p uuid, k uuid) returns boolean language sql as $f$ select exists (select 1 from private.guard_duty_phone where guard_id = p and phone_key = k) $f$;
  create procedure private.zz_termina_latidos() language sql as $f$ select private.beat_settle(id, false) from public.guard_beats $f$;
  create trigger zz_colgado after update on public.guard_presence for each row execute function private.hand_cut_after_close();
  v := pg_temp.latidos();
  r := pg_temp.t(r, 'S24 C20 detecta a quien escribe latidos, decide el teléfono, termina uno o cuelga algo de la ubicación  [' || v || ']',
    v = replace(replace(replace(replace(replace(w, 'private.guard_beat_store; ubicación: private.guard_beat_store', 'private.guard_beat_store, private.zz_latido; ubicación: private.guard_beat_store, private.zz_latido'),
      'private.guard_beat_store, public.guard_phone_claim', 'private.guard_beat_store, private.zz_telefono, public.guard_phone_claim'),
      'private.guard_beat_store; al escribir', 'private.guard_beat_store, private.zz_termina_latidos; al escribir'), 'trg_hand_cut_after_close', 'trg_hand_cut_after_close, zz_colgado'), '  ', ' '));
  drop trigger zz_colgado on public.guard_presence; drop procedure private.zz_termina_latidos(); drop function private.zz_latido(uuid); drop function private.zz_telefono(uuid, uuid);

  -- R25 (C11 y C18 de docs/disenos/relojes-que-comparten-conexion.md): cada tarea automática en un solo reloj, y nada de eso al alcance de la app.
  v := pg_temp.relojes();
  r := pg_temp.t(r, 'R25 C11 C18 cada tarea está una sola vez, con un reloj que corre, y nadie de la app llega a la tabla, la vuelta ni la anotación' || case when v <> '' then ' (' || v || ')' else '' end, v = '');
  create function private.zz_nueva_tick() returns int language sql as $f$ select count(*)::int from private.clock_steps $f$;
  create function private.zz_anota() returns text language sql as $f$ select 'Falló la tarea automática' $f$;
  insert into private.clock_steps (step, clock) values ('panic_admin_tick', 'reloj-minuto'), ('zz_nadie_tick', 'reloj-minuto'), ('zz_anota', 'reloj-zz');
  grant select on private.clock_steps to authenticated; grant execute on procedure private.clock_lap(text) to anon; grant execute on function private.cron_note(text, text, text) to authenticated;
  v := pg_temp.relojes();
  r := pg_temp.t(r, 'S25 C11 C18 detecta la que está dos veces, la nueva sin reloj, la que no existe, el reloj que no corre, otra anotación y una puerta abierta  [' || v || ']',
    v = 'dos veces: private.panic_admin_tick en panic-admin y reloj-minuto; sin reloj: private.zz_nueva_tick; no existe: private.zz_nadie_tick; reloj apagado: reloj-zz; '
      || 'arma la anotación: private.zz_anota; usa la tabla: private.zz_nueva_tick; abierto: anon private.clock_lap(text), authenticated private.cron_note(text,text,text), authenticated select');
  revoke select on private.clock_steps from authenticated; revoke execute on procedure private.clock_lap(text) from anon; revoke execute on function private.cron_note(text, text, text) from authenticated;
  delete from private.clock_steps where step in ('panic_admin_tick', 'zz_nadie_tick', 'zz_anota'); drop function private.zz_nueva_tick(); drop function private.zz_anota();

  -- R27 (C15 de docs/disenos/la-hora-del-toque.md): a qué hora pasó algo lo decide solo private.note_hour. Excepciones, por motivo:
  -- una hora que elige una persona hacia adelante; un "desde cuándo buscar"; avisar que el reloj está mal; y quién está de turno sin horario.
  v := array_to_string(pg_temp.comparan_hora(), ', ');
  w := 'private.alert_commit, private.flag_clock_arrivals, private.guard_duty, private.note_hour, private.shift_cover_do, '
    || 'public.alert_respond, public.case_files, public.entry_resident_reply, public.guard_clock_check, public.site_cover_open';
  r := pg_temp.t(r, 'R27 C15 la hora del toque la decide una sola función' || case when v is distinct from w then ' (' || coalesce(v, 'nada') || ')' else '' end, v = w);
  select string_agg(n.nspname || '.' || p.proname, ', ') into v from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('public', 'private') and p.proname in ('device_time', 'device_time_stale', 'entry_at', 'is_offline');
  r := pg_temp.t(r, 'R27 C15 las cuatro de antes ya no existen' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('(?i)(insert\s+into|update|delete\s+from|merge\s+into)\s+(only\s+)?private\."?note_receipts', array['private.note_take']);
  r := pg_temp.t(r, 'R27 C15 la constancia la escribe solo private.note_take' || coalesce(' (' || v || ')', ''),
    v is null and exists (select 1 from pg_proc where proname = 'note_take' and prosrc ~ 'insert into private.note_receipts'));
  create function private.zz_tarde(p_at timestamptz) returns boolean language sql as $f$ select p_at < now() - interval '7 minutes' $f$;
  create procedure private.zz_recorta(p jsonb) language plpgsql as $f$ declare v timestamptz := (p ->> 'at')::timestamptz; w timestamptz := v; begin perform greatest(w, now() - interval '3 hours'); end $f$;
  create function private.zz_lecturas(p jsonb) returns int language plpgsql as $f$ declare x record; begin
    select * into x from jsonb_to_record(p) as y(id uuid, visto timestamptz); if x.visto > now() then return 1; end if; return 0; end $f$;
  create function private.zz_reloj_propio(p_at timestamptz, p_now timestamptz default now()) returns timestamptz language sql as $f$ select least(p_at, p_now) $f$;
  v := array_to_string(pg_temp.comparan_hora(), ', ');
  r := pg_temp.t(r, 'S27 C15 detecta a quien compara la hora por su cuenta: directo, por una variable en un procedimiento, desde una lista, o con el reloj de parámetro  [' || v || ']',
    v = replace(w, 'private.shift_cover_do, ', 'private.shift_cover_do, private.zz_lecturas, private.zz_recorta, private.zz_reloj_propio, private.zz_tarde, '));
  drop function private.zz_tarde(timestamptz); drop procedure private.zz_recorta(jsonb); drop function private.zz_lecturas(jsonb); drop function private.zz_reloj_propio(timestamptz, timestamptz);

  -- R23 (docs/disenos/atender-avisa-antes-de-callar.md): quién firma y quién usa la llave con que se contesta un pánico desde la pantalla
  -- bloqueada, y quién contesta si alguien tiene un teléfono con la sesión abierta.
  v := pg_temp.llave_del_panico();
  r := pg_temp.t(r, 'R23 C43 el secreto lo lee solo su dueña, la llave la usan la alarma y la puerta, y el teléfono con sesión lo contesta una sola (' || v || ')',
    v = 'secreto: private.panic_answer_key; llave: private.panic_ring, public.panic_answer; teléfono: private.can_hear, public.panic_answer; '
      || 'lo miran aparte: public.push_outbox_tokens');
  create function private.zz_r23_firma(p uuid) returns text language sql as $f$ select s.secret || p::text from private.panic_answer_secret s $f$;
  create function private.zz_r23_pide(p uuid) returns text language sql as $f$ select private.panic_answer_key(p, p) $f$;
  create function private.zz_r23_vivo(p uuid) returns boolean language sql as $f$
    select exists (select 1 from public.device_tokens t where t.session_id is not null and t.user_id = p and t.platform = 'android') $f$;
  v := pg_temp.llave_del_panico();
  r := pg_temp.t(r, 'S23 C43 detecta a quien lee el secreto, pide la llave o decide por su cuenta si hay teléfono  [' || v || ']',
    v = 'secreto: private.panic_answer_key, private.zz_r23_firma; llave: private.panic_ring, private.zz_r23_pide, public.panic_answer; '
      || 'teléfono: private.can_hear, public.panic_answer; lo miran aparte: private.zz_r23_vivo, public.push_outbox_tokens');
  drop function private.zz_r23_firma(uuid); drop function private.zz_r23_pide(uuid); drop function private.zz_r23_vivo(uuid);

  -- R26 (C23 y C39 de docs/disenos/quien-decide-la-falta.md, regla base 36): la falta la decide una sola función, y el candado siempre le pregunta.
  v := concat_ws('; ', pg_temp.deciden_falta(), pg_temp.falta_sobra(), 'no pregunta: ' || pg_temp.falta_puertas());
  select p.prosrc into w from pg_proc p where p.oid = 'private.alert_case_sync'::regproc;
  r := pg_temp.t(r, 'R26 C23 C39 nadie más pone un resultado con nombre ni una consecuencia, ni dice si está por decidir o quién la terminó' || case when v <> '' then ' (' || v || ')' else '' end, v = '');
  r := pg_temp.t(r, 'R26 C23 el candado corre en todo cambio de una alerta y le pregunta a la dueña', pg_temp.candado_falta(w)
    and exists (select 1 from pg_trigger t where t.tgfoid = 'private.alert_case_sync'::regproc and t.tgrelid = 'public.alerts'::regclass and t.tgenabled = 'O' and t.tgqual is null and t.tgtype = 23));
  create function private.zz_pone_falta(p uuid) returns void language sql as $f$ update public.alerts set case_state = 'closed', case_outcome = 'fault', closed_by = p where id = p $f$;
  create function private.zz_castiga(p uuid) returns void language sql as $f$ delete from public.case_consequences where alert_id = p $f$;
  create function private.zz_deja_poner(a public.alerts) returns boolean language sql as $f$ select private.is_admin_of(a.company_id) or a.suggested_fault is null $f$;
  create function private.zz_pendiente(a public.alerts) returns boolean language sql as $f$ select a.review_pending and a.resolved_at is not null $f$;
  create function private.zz_deja(p uuid) returns void language sql as $f$ update public.alerts set review_pending = true where id = p $f$;
  create function private.zz_persona(a public.alerts) returns boolean language sql as $f$ select a.resolved_by is not null $f$;
  create function private.zz_oye(p uuid) returns void language plpgsql as $f$ begin if not exists (select 1 from public.alert_case_events e where e.alert_id = p and e.outcome = 'fault') then raise exception 'no'; end if; end $f$;
  create function private.zz_le_avisa(p uuid) returns text language sql as $f$ select 'fault_pending:' || p $f$;
  v := pg_temp.deciden_falta();
  r := pg_temp.t(r, 'S26 C23 C39 detecta a quien cierra con falta, toca una consecuencia o contesta por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'pone un resultado con nombre: private.zz_pone_falta; pone una consecuencia: private.zz_castiga; dice si es la administración: private.zz_deja_poner; '
      || 'dice si está por decidir: private.zz_pendiente; la deja por decidir: private.zz_deja; dice quién la terminó: private.zz_persona; '
      || 'dice si el guarda puede dar su versión: private.zz_oye; le avisa al guarda que le reportaron algo: private.zz_le_avisa');
  drop function private.zz_pone_falta(uuid); drop function private.zz_castiga(uuid); drop function private.zz_deja_poner(public.alerts); drop function private.zz_pendiente(public.alerts);
  drop function private.zz_deja(uuid); drop function private.zz_persona(public.alerts); drop function private.zz_oye(uuid); drop function private.zz_le_avisa(uuid);
  r := pg_temp.t(r, 'S26 C23 detecta si el candado deja de preguntar en un cierre o en un "la vi", o si contesta otra cosa después', w is not null
    and not pg_temp.candado_falta(replace(w, 'not private.fault_decides(old, new.case_outcome)', 'false')) and not pg_temp.candado_falta(replace(w, 'v_undecided else v_fault end', 'v_undecided else v_undecided end'))
    and not pg_temp.candado_falta(replace(w, '    if v_leave then', '    if new.source = ''photo'' then v_leave := false; end if;' || E'\n    if v_leave then')));

  -- R32 (C21 de docs/disenos/el-puesto-lo-cambia-quien-manda.md, reglas base 1 y 3): el puesto lo cambia quien manda, por una sola puerta.
  v := pg_temp.mueven_turno();
  r := pg_temp.t(r, 'R32 C21 solo private.shifts_to_post cambia el puesto de un turno guardado o lo parte (' || coalesce(v, 'nadie') || ')', v = 'private.shifts_to_post');
  v := pg_temp.usan('private\.(shifts_to_post|shift_move_block)\s*\(', array['public.post_move']);
  r := pg_temp.t(r, 'R32 C21 si a un guarda se le puede cambiar el puesto lo decide y lo hace solo public.post_move' || coalesce(' (' || v || ')', ''), v is null);
  v := pg_temp.usan('puestos\.asignar', array['private.can_assign_post']);
  r := pg_temp.t(r, 'R32 C21 quién puede cambiarlo lo contesta solo private.can_assign_post' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_r32_pasa(p uuid, q uuid) returns void language sql as $f$ update public.shifts s set ends_at = now(), post_id = q where s.id = p $f$;
  create function private.zz_r32_parte(p uuid) returns void language sql as $f$ update public.shifts set part_of = p where id = p $f$;
  create function private.zz_r32_no(p uuid, q uuid) returns void language sql as $f$ update public.shifts set cancelled = true where post_id = q $f$;
  create function private.zz_r32_atajo(p uuid, q uuid) returns void language sql as $f$ select private.shifts_to_post(array[p], array[q], now()) $f$;
  v := concat_ws('; ', pg_temp.mueven_turno(), pg_temp.usan('private\.(shifts_to_post|shift_move_block)\s*\(', array['public.post_move']));
  r := pg_temp.t(r, 'S32 C21 detecta a quien cambia el puesto de un turno, lo parte o se salta la puerta, y no a quien solo lo busca  [' || coalesce(v, 'nada') || ']',
    v = 'private.shifts_to_post, private.zz_r32_parte, private.zz_r32_pasa; private.zz_r32_atajo');
  drop function private.zz_r32_pasa(uuid, uuid); drop function private.zz_r32_parte(uuid); drop function private.zz_r32_no(uuid, uuid); drop function private.zz_r32_atajo(uuid, uuid);

  -- R33 (C28 de docs/disenos/entra-quien-tiene-turno.md, reglas base 1 a 4): entra quien tiene turno, y lo contesta una sola función.
  v := pg_temp.entran();
  r := pg_temp.t(r, 'R33 C28 quién entra a un puesto lo decide solo private.post_entry' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_r33_entra(p uuid) returns boolean language sql as $f$ select exists (select 1 from private.guard_slots(p, now()) g where not g.over) $f$;
  create function private.zz_r33_ocupado(p uuid) returns uuid language sql as $f$ select h.guard_id from private.post_held_at(p, now()) h $f$;
  create function private.zz_r33_pregunta(p uuid, q uuid) returns boolean language sql as $f$ select bool_or(e.ok) from private.post_entry(p, q) e $f$;
  create function private.zz_r33_puerta(p uuid, q uuid) returns uuid language sql as $f$ select private.entry_gate(p, q, null, now()) $f$;
  create function private.zz_r33_era(p uuid) returns uuid language sql as $f$ select w.post_id from private.shift_was w where w.shift_id = p limit 1 $f$;
  create function private.zz_r33_sitio(p uuid, q uuid) returns void language sql as $f$ insert into public.guard_sites (guard_id, site_id, company_id, temp) select p, q, s.company_id, true from public.sites s where s.id = q $f$;
  create function private.zz_r33_saca(p uuid) returns void language sql as $f$ insert into public.post_holder_ends (company_id, site_id, post_id, reception_id, guard_id, reason, ended_at)
    select h.company_id, h.site_id, h.post_id, h.id, h.actor_id, 'displaced', now() from public.post_handovers h where h.id = p $f$;
  v := pg_temp.entran();
  r := pg_temp.t(r, 'S33 C28 detecta a quien decide quién entra, se salta la puerta, da la entrada a un sitio o saca a alguien por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'decide quién entra: private.zz_r33_entra, private.zz_r33_ocupado; le pregunta a la dueña sin pasar por la puerta: private.zz_r33_pregunta; usa la puerta: private.zz_r33_puerta; '
      || 'lee cómo era un turno: private.zz_r33_era; da la entrada a un sitio: private.zz_r33_sitio; saca a alguien del puesto: private.zz_r33_saca');
  drop function private.zz_r33_entra(uuid); drop function private.zz_r33_ocupado(uuid); drop function private.zz_r33_pregunta(uuid, uuid); drop function private.zz_r33_puerta(uuid, uuid);
  drop function private.zz_r33_era(uuid); drop function private.zz_r33_sitio(uuid, uuid); drop function private.zz_r33_saca(uuid);
  select pg_get_functiondef('private.submit_handover_do'::regproc) into w;
  execute replace(w, 'private.entry_gate(', 'private.otra_puerta(');
  alter trigger a_handover_displace on public.post_handovers rename to b_handover_displace;
  v := pg_temp.entran();
  r := pg_temp.t(r, 'S33 C28 detecta si recibir deja de preguntar en la puerta y si el orden vuelve a ser el de antes  [' || coalesce(v, 'nada') || ']',
    v = 'ya no pregunta en la puerta: private.submit_handover_do; la estancia se escribe antes de decidir quién se queda');
  alter trigger b_handover_displace on public.post_handovers rename to a_handover_displace;
  execute w;

  -- R34 (C11 de docs/disenos/llego-y-no-puede-recibir.md, reglas base 4, 5 y 27): quien llegó y no puede recibir.
  v := pg_temp.avisan_llegada();
  r := pg_temp.t(r, 'R34 C11 quién avisa que alguien llegó y quién lo deja entrar antes lo decide una sola función cada cosa' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_r34_avisa(p uuid) returns void language sql as $f$ select private.alert_open(p_kind => 'llego_sin_turno', p_company_id => p, p_source => 'other', p_source_id => p, p_severity => 'yellow', p_title => 'x') $f$;
  create function private.zz_r34_deja(p uuid) returns void language sql as $f$ select private.shift_apply(p, 'early_ok', 'manual', now()) $f$;
  create function private.zz_r34_espera(p uuid, q uuid) returns timestamptz language sql as $f$ select private.waiting_since(p, q) $f$;
  create function private.zz_r34_margen(p uuid) returns void language sql as $f$ update public.sites set relief_early_min = 45 where id = p $f$;
  create function private.zz_r34_vence(p uuid) returns void language sql as $f$ select private.alert_expire(p, 'x') $f$;
  v := pg_temp.avisan_llegada();
  r := pg_temp.t(r, 'S34 C11 detecta a quien abre ese aviso, autoriza, cambia el margen o cierra por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'abre o busca el aviso: private.zz_r34_avisa; usa el sí de antes de hora: private.zz_r34_deja; pregunta desde cuándo espera: private.zz_r34_espera; '
      || 'usa el margen del relevo: private.zz_r34_margen; cierra una vencida: private.zz_r34_vence');
  drop function private.zz_r34_avisa(uuid); drop function private.zz_r34_deja(uuid); drop function private.zz_r34_espera(uuid, uuid); drop function private.zz_r34_margen(uuid); drop function private.zz_r34_vence(uuid);

  -- R28 (C21 de docs/disenos/version-del-guarda-en-la-conversacion.md, regla base 36): la versión del guarda la lee quien diga la dueña.
  v := pg_temp.version_abierta();
  r := pg_temp.t(r, 'R28 C21 la versión del guarda la lee solo quien decide la falta, por cualquier puerta' || coalesce(' (' || v || ')', ''), v is null);
  create function private.zz_r27_cuenta(p uuid) returns text language sql security definer as $f$ select string_agg(m.body, ' ') from public.alert_messages m where m.alert_id = p $f$;
  create function private.zz_r27_copia(p uuid) returns void language sql as $f$ update public.case_consequences set guard_comment = 'x' where alert_id = p $f$;
  create policy zz_todos on public.case_consequence_events for select to authenticated using (true);
  alter table public.case_consequences drop constraint case_consequences_guard_comment_empty;
  execute replace(pg_get_functiondef('private.alert_card_fault(public.alerts)'::regprocedure), 'private.is_fault_reply_recipient(a.id)', 'true');
  execute replace(pg_get_functiondef('public.guard_faults()'::regprocedure), 'and m.author_id = (select auth.uid())', '');
  select pg_get_functiondef(to_regproc('private.note_can')) into w; execute coalesce(replace(w, 'private.is_fault_reply_recipient(p_alert)', 'x.suyo'), 'select 1');
  v := pg_temp.version_abierta();
  r := pg_temp.t(r, 'S28 C21 detecta una tabla que no pregunta, una función que la cuenta o la copia, y la columna abierta  [' || coalesce(v, 'nada') || ']',
    v = 'la consecuencia admite otra vez la versión; la tabla case_consequence_events no le pregunta a la dueña; private.alert_card_fault ya no le pregunta a la dueña; private.note_can ya no le pregunta a la dueña; '
      || 'private.zz_r27_copia copia la versión en la consecuencia; private.zz_r27_cuenta lee mensajes con permisos propios; public.guard_faults muestra la que escribió otro');
  -- R29 (C25 de docs/disenos/la-puerta-del-cuaderno.md, regla base 33): la puerta del cuaderno tiene cinco dueñas y nadie más escribe en lo recibido,
  -- lee una llave para decidir, la cierra ni le pregunta la hora a private.note_hour.
  v := pg_temp.puerta_sobra();
  r := pg_temp.t(r, 'R29 C25 la puerta: cada tabla y cada pregunta, solo quien le toca' || coalesce(' (' || v || ')', ''), v is null);
  select string_agg(x, ', ') into v from unnest(array['note_key_owner', 'note_verdict', 'note_turn', 'note_photo_path', 'note_kinds', 'note_read', 'note_key_close', 'note_open', 'note_do', 'note_send', 'note_photo_open', 'note_current', 'note_said', 'note_photo_used', 'op_retry_alert',
    'note_site', 'note_can', 'note_run', 'note_fix', 'op_alert_done', 'note_apply', 'note_leave']) x
   where (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.proname = x) <> 1;
  r := pg_temp.t(r, 'R29 C25 de una anotación no puede haber dos avisos abiertos: la base lo impide', exists (select 1 from pg_index i where i.indrelid = 'public.alerts'::regclass and i.indisunique and i.indpred is null and pg_get_indexdef(i.indexrelid) ~ '\(source, source_id\)$'));
  r := pg_temp.t(r, 'R29 C25 las dueñas están, cada una una sola vez' || coalesce(' (' || v || ')', ''), v is null);
  v := null;
  if to_regclass('private.note_keys') is not null then
    select string_agg(a.attname, ', ') into v from pg_attribute a where a.attrelid = 'private.note_keys'::regclass and a.attnum > 0 and not a.attisdropped
      and a.attname not in ('key_hash', 'person_id', 'company_id', 'phone_key', 'issued_at', 'entered_at', 'closed_at', 'closed_why');
  end if;
  r := pg_temp.t(r, 'R29 C25 de la llave solo se guarda su huella, y desde la app no se toca ninguna de las dos tablas' || coalesce(' (' || v || ')', ''),
    v is null and to_regclass('private.note_keys') is not null and exists (select 1 from pg_proc where proname = 'note_key_issue' and prosrc ~ 'digest\(v_token')
    and not exists (select 1 from unnest(array['private.note_keys', 'private.note_inbox']) c, unnest(array['anon', 'authenticated']) q where to_regclass(c) is not null and has_table_privilege(q, c, 'select, insert, update, delete')));
  create function private.zz_recibe(p uuid) returns void language plpgsql as $f$ begin update private.note_inbox set answer = 'aplicada' where id = p; end $f$;
  create function private.zz_mira_llave(p text) returns int language plpgsql as $f$ begin return (select count(*) from private.note_keys where key_hash = p); end $f$;
  create function private.zz_pide_hora(p timestamptz) returns timestamptz language plpgsql as $f$ begin return (select h.at from private.note_hour(p) h); end $f$;
  create function private.zz_contesta(p text) returns text language plpgsql as $f$ begin return (select x.answer from private.note_verdict('todas', p) x); end $f$;
  create function private.zz_en_curso(p uuid) returns void language plpgsql as $f$ begin perform set_config('saas.note', p::text, true); end $f$;
  create function private.zz_agrega(p text) returns text language plpgsql as $f$ begin return private.note_said(p, null, now(), now(), true, true); end $f$;
  create function private.zz_busca(p uuid) returns uuid language plpgsql as $f$ begin return (select a.id from public.alerts a where a.source_id = private.op_retry_key(p)); end $f$;
  create function private.zz_guarda(p private.note_inbox) returns jsonb language plpgsql as $f$ begin return private.note_do(p.kind, p.body, p.said_at, p.clock, p.phone_key, null, null); end $f$;
  create function private.zz_aplica(p private.note_inbox) returns text language plpgsql as $f$ begin return (select x.answer from private.note_run(p, p.body) x); end $f$;
  create function private.zz_puede(p uuid) returns boolean language plpgsql as $f$ begin return (select c.applies from private.note_can(p, null, 'log', null, false) c); end $f$;
  create function private.zz_explica(p private.note_inbox) returns text language plpgsql as $f$ begin return (select f.why from private.note_fix(p, true, true) f); end $f$;
  create function private.zz_quita(p uuid) returns boolean language plpgsql as $f$ begin return private.op_alert_done(p, 'x'); end $f$;
  select pg_get_functiondef(to_regproc('private.note_fix')) into w;
  execute coalesce(replace(w, 'v_off := coalesce(', 'perform 1 from public.shifts sh where sh.guard_id = p_note.person_id; why := regexp_replace(why, ''x'', ''''); v_off := coalesce('), 'select 1');
  v := pg_temp.puerta_sobra();
  r := pg_temp.t(r, 'S29 C25 detecta a quien escribe en lo recibido, mira una llave, pide la hora, la guarda, la aplica o contesta por su cuenta  [' || coalesce(v, 'nada') || ']',
    v = 'escribe lo recibido: private.zz_recibe; usa las llaves: private.zz_mira_llave; pide la hora: private.zz_pide_hora; la guarda o dice qué pasó: private.zz_contesta, private.zz_guarda; la hace entrar: private.zz_aplica; '
      || 'dice quién la aplica: private.zz_puede; dice qué corregir: private.zz_explica; private.note_fix busca la causa por su cuenta; private.note_fix lee el texto del motivo; quita el aviso de lo que ya entró: private.zz_quita; dice cuál es la anotación en curso: private.zz_en_curso; le pone la hora a un mensaje: private.zz_agrega; busca el aviso que se sigue intentando: private.zz_busca');
  drop function private.zz_recibe(uuid); drop function private.zz_mira_llave(text); drop function private.zz_pide_hora(timestamptz); drop function private.zz_contesta(text); drop function private.zz_en_curso(uuid); drop function private.zz_agrega(text); drop function private.zz_busca(uuid);
  drop function private.zz_guarda(private.note_inbox); drop function private.zz_aplica(private.note_inbox); drop function private.zz_puede(uuid); drop function private.zz_explica(private.note_inbox); drop function private.zz_quita(uuid);
  execute coalesce(w, 'select 1');

  -- R35: escribir la primera respuesta, o avisarle a la dueña, sin que le toque.
  v := concat_ws('; ', pg_temp.usan('(\mset|,)\s*first_response_\w+\s*=|\mset\s*\([^)]*first_response_|\mnew\.first_response_\w+\s*:?=(?!=)', array['private.alert_answered']),
                       pg_temp.usan('\malert_answered"?\s*\(', array['private.alert_first_response', 'public.attend_panic']));
  r := pg_temp.t(r, 'R35 la primera respuesta la escribe solo su dueña, y solo le avisan el mensaje firmado y quien atiende un pánico' || coalesce(' (' || nullif(v, '') || ')', ''), v = '');
  v := concat_ws('; ', pg_temp.sobran('first_response_at\s*=(?!=)', array['private.alert_answered']), pg_temp.sobran('\malert_answered"?\s*\(', array['private.alert_first_response', 'public.attend_panic']));
  r := pg_temp.t(r, 'R35 la dueña está y las dos le avisan' || coalesce(' (' || nullif(v, '') || ')', ''), v = '' and to_regproc('private.alert_answered') is not null);
  create function private.zz_responde_primero(p uuid) returns void language plpgsql as $f$ begin update public.alerts set first_response_at = now() where id = p; end $f$;
  create function private.zz_avisa_primero(p uuid) returns void language plpgsql as $f$ begin perform private.alert_answered(p, null, null, 'admin', now()); end $f$;
  v := concat_ws('; ', pg_temp.usan('(\mset|,)\s*first_response_\w+\s*=|\mset\s*\([^)]*first_response_|\mnew\.first_response_\w+\s*:?=(?!=)', array['private.alert_answered']),
                       pg_temp.usan('\malert_answered"?\s*\(', array['private.alert_first_response', 'public.attend_panic']));
  r := pg_temp.t(r, 'S35 detecta a quien la escribe o avisa por su cuenta  [' || v || ']', v = 'private.zz_responde_primero; private.zz_avisa_primero');
  drop function private.zz_responde_primero(uuid); drop function private.zz_avisa_primero(uuid);

  raise exception E'\nINFORME:%', r;
end $$;
