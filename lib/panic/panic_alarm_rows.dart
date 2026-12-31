import 'panic_route_view.dart';

/// ¿Este pánico lo envió [me]? Quien pide auxilio no es su propia ayuda (`private.panic_is_own` en el servidor).
bool panicIsOwn(Map<String, dynamic> e, String? me) => me != null && e['sender_id'] == me;

/// Hasta cuándo un pánico sin cerrar suena, o sigue en "ayuda en camino". Después queda solo en la franja.
const kPanicFresh = Duration(hours: 12);

/// Sin una hora que se entienda cuenta como reciente: de más, nunca de menos.
bool panicIsFresh(Map<String, dynamic> e, DateTime now) {
  final at = DateTime.tryParse('${e['created_at']}');
  return at == null || at.isAfter(now.subtract(kPanicFresh));
}

/// Qué es cada pánico sin cerrar para [me], de una sola respuesta de la base. Única regla de la app para eso; la usa [PanicHost].
/// - [waiting]: nadie lo atiende y es reciente. A quién de verdad le suena lo dice [panicAlarmRows].
/// - [mine]: lo atiendo yo y es reciente ("ayuda en camino").
/// La franja los lleva todos. Diseño: `docs/disenos/una-sola-pregunta-de-panicos.md`.
({List<Map<String, dynamic>> waiting, List<Map<String, dynamic>> mine}) panicParts(
  Iterable<Map<String, dynamic>> rows, {
  required String? me,
  required DateTime now,
}) =>
    (
      waiting: [for (final e in rows) if (e['attended_at'] == null && panicIsFresh(e, now)) e],
      mine: [for (final e in rows) if (me != null && e['attended_at'] != null && e['attended_by'] == me && panicIsFresh(e, now)) e],
    );

/// Qué pánicos abiertos le tocan a esta persona como ALARMA para atender (pantalla roja y sirena).
///
/// Única regla de la app para eso; la usa [PanicHost]. El servidor ya decide a quién le suena
/// (`private.panic_audience`) y rechaza que alguien atienda el suyo (`private.panic_is_own`); esto evita
/// ofrecer en pantalla un botón que el servidor va a rechazar.
/// - El que envió uno mismo nunca es alarma: quien pide auxilio ve su pantalla de "enviado", no "VOY EN CAMINO".
/// - [adminWave]: a la administración solo le toca cuando el servidor lo subió (`escalated_at`).
/// - [offDutyMine]: el SOS de un guarda que no está de turno le toca al supervisor solo si el servidor dice que le
///   toca (`public.panic_off_duty_mine`: la misma audiencia del aviso). La app no vuelve a decidirlo por el rol: el
///   supervisor que cubre monitoreo lo recibe desde el primer segundo; los demás, cuando no hay nadie de monitoreo conectado.
///   `null` = no se pregunta (monitoreo y administración, que siguen con sus reglas de arriba).
List<Map<String, dynamic>> panicAlarmRows(
  Iterable<Map<String, dynamic>> rows, {
  required String? me,
  required bool adminWave,
  Set<String>? offDutyMine,
}) =>
    [
      for (final e in rows)
        if (!panicIsOwn(e, me) &&
            (!adminWave || e['escalated_at'] != null) &&
            (offDutyMine == null || !PanicRouteView(e).offDuty || offDutyMine.contains(e['id'])))
          e,
    ];
