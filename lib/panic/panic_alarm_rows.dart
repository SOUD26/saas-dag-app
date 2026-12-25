import 'panic_route_view.dart';

/// ¿Este pánico lo envió [me]? Quien pide auxilio no es su propia ayuda (`private.panic_is_own` en el servidor).
bool panicIsOwn(Map<String, dynamic> e, String? me) => me != null && e['sender_id'] == me;

/// Qué pánicos abiertos le tocan a esta persona como ALARMA para atender (pantalla roja y sirena).
///
/// Única regla de la app para eso; la usa [PanicHost]. El servidor ya decide a quién le suena
/// (`private.panic_audience`) y rechaza que alguien atienda el suyo (`private.panic_is_own`); esto evita
/// ofrecer en pantalla un botón que el servidor va a rechazar.
/// - El que envió uno mismo nunca es alarma: quien pide auxilio ve su pantalla de "enviado", no "VOY EN CAMINO".
/// - Cerrado: no se muestra ni suena.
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
        if (e['closed_at'] == null &&
            !panicIsOwn(e, me) &&
            (!adminWave || e['escalated_at'] != null) &&
            (offDutyMine == null || !PanicRouteView(e).offDuty || offDutyMine.contains(e['id'])))
          e,
    ];
