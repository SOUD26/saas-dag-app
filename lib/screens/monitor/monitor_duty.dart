import '../../util/clock.dart';

/// Dueña de qué dice monitoreo de su propio turno: un solo título, una etiqueta, un mensaje y el renglón "De turno ahora"
/// (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md). Antes se decidía en tres sitios de la pantalla que no se miraban, y salían
/// juntos "Dejó de contar" y "Está de turno".
class MonitorDuty {
  const MonitorDuty._({required this.title, required this.label, this.message, required this.counting, required this.bad});

  /// Cuánto sin respuesta deja de contar: el de `private.monitor_on_duty`.
  static const silenceLimit = Duration(minutes: 2);

  /// [since]: desde cuándo está de turno. [confirmed]: contestó el "¿Sigue ahí?".
  /// [silentSince]: última vez que el sistema recibió su señal, si ahora no contesta; null = contesta.
  factory MonitorDuty.of({required DateTime? since, required bool confirmed, required DateTime? silentSince, required DateTime now}) {
    final silent = silentSince != null;
    final counting = confirmed && (!silent || now.difference(silentSince) < silenceLimit);
    final quiet = silent ? 'l sistema no contesta desde las ${timeOf(silentSince.toLocal())}' : '';
    return MonitorDuty._(
      counting: counting,
      bad: silent || !confirmed,
      title: !counting
          ? 'Su turno sigue abierto, pero no está contando'
          : since == null
              ? 'Está de turno'
              : 'Está de turno ${fmtSince(since)}',
      label: silent ? 'Sin respuesta' : (confirmed ? 'Conectado' : 'Falta confirmar'),
      message: switch ((confirmed, silent)) {
        (true, false) => null,
        (true, true) when counting => 'E$quiet. Se reintenta solo.',
        (true, true) => 'E$quiet y aquí pueden faltar alertas. Si necesita saber algo, llame a los sitios. '
            'Deje esta página abierta: cuando conteste, vuelve a contar sola.',
        (false, false) => 'No confirmó que sigue ahí. Toque Volver al turno para que el monitoreo siga cubierto.',
        (false, true) => 'No confirmó que sigue ahí y e$quiet. Toque Volver al turno: contará cuando el sistema conteste. '
            'Mientras tanto aquí pueden faltar alertas; si necesita saber algo, llame a los sitios.',
      },
    );
  }

  final String title;
  final String label;

  /// Qué pasa y qué hacer. null = todo bien.
  final String? message;

  /// El sistema lo cuenta como de turno.
  final bool counting;

  /// Algo no está bien: la etiqueta va en rojo.
  final bool bad;

  /// "De turno ahora". [names]: los que dijo el servidor. [me]: esta persona, si tiene el turno abierto; sale solo mientras cuenta,
  /// aunque el servidor tarde en reflejarlo. [good]: la lista es de ahora; si no, se dice de qué hora es ([at]) y nunca "nadie".
  static ({String text, bool nobody}) now({
    required List<String> names,
    required ({String name, bool counting})? me,
    required bool good,
    required DateTime? at,
  }) {
    final list = [
      if (me != null && me.counting && !names.contains(me.name)) me.name,
      for (final n in names)
        if (!good || me == null || me.counting || n != me.name) n,
    ];
    if (!good) {
      final when = 'a las ${timeOf(at ?? DateTime.now())}';
      return (text: list.isEmpty ? 'No había ninguna persona de turno $when' : 'De turno $when: ${list.join(', ')}', nobody: false);
    }
    return (text: 'De turno ahora: ${list.isEmpty ? 'nadie' : list.join(', ')}', nobody: list.isEmpty);
  }
}
