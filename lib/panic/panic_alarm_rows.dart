import 'panic_route_view.dart';

/// Qué pánicos abiertos le tocan a esta persona como ALARMA para atender (pantalla roja y sirena).
///
/// Única regla de la app para eso; la usa [PanicHost]. El servidor ya decide a quién le suena
/// (`private.panic_audience`) y rechaza que alguien atienda el suyo (`private.panic_is_own`); esto evita
/// ofrecer en pantalla un botón que el servidor va a rechazar.
/// - El que envió uno mismo nunca es alarma: quien pide auxilio ve su pantalla de "enviado", no "VOY EN CAMINO".
/// - Cerrado: no se muestra ni suena.
/// - [adminWave]: a la administración solo le toca cuando el servidor lo subió (`escalated_at`).
/// - [supervisor]: el SOS de un guarda que no está de turno le toca al supervisor solo cuando el servidor lo subió a
///   los supervisores (`supervisors_at`); antes es de monitoreo ([PanicRouteView.waitsForSupervisors]).
List<Map<String, dynamic>> panicAlarmRows(
  Iterable<Map<String, dynamic>> rows, {
  required String? me,
  required bool adminWave,
  bool supervisor = false,
}) =>
    [
      for (final e in rows)
        if (e['closed_at'] == null &&
            (me == null || e['sender_id'] != me) &&
            (!adminWave || e['escalated_at'] != null) &&
            (!supervisor || !PanicRouteView(e).waitsForSupervisors))
          e,
    ];
