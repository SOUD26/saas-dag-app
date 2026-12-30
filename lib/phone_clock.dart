import 'package:flutter/foundation.dart' show visibleForTesting;

import 'push/native_alarm.dart';

/// El reloj del teléfono puede estar mal al tocar un botón y ya corregido al enviar. Por eso, además de la hora, se guarda el
/// contador interno de Android ("desde que encendió", que no cambia si se mueve la hora) y al enviar se dice cuánto pasó de verdad.
/// La regla de qué hora vale es del servidor (`private.note_hour`).
class PhoneClock {
  PhoneClock._();

  /// Lo que se guarda en el momento del toque. [goodAt] = la última vez que se supo la hora del servidor.
  static Future<Map<String, dynamic>> stamp({DateTime? goodAt}) async => {
        ...?await NativeAlarm.upClock(),
        if (goodAt != null) 'good_at': goodAt.toUtc().toIso8601String(),
      };

  /// Lo que se manda al enviar (`p_clock`). [stamp] = lo guardado en el toque; null si lo guardó una versión anterior de la app.
  static Future<Map<String, dynamic>> toSend(Map<String, dynamic>? stamp) async {
    final age = ageSeconds(stamp, await NativeAlarm.upClock());
    return {
      'sent': DateTime.now().toUtc().toIso8601String(),
      if (age != null) 'age_s': age,
      if (stamp?['good_at'] != null) 'good_at': stamp!['good_at'],
    };
  }

  /// Cuántos segundos pasaron. Null si el teléfono se reinició entre medio (el contador volvió a cero) o no lo dio.
  @visibleForTesting
  static int? ageSeconds(Map<String, dynamic>? before, Map<String, int>? now) {
    final a = before?['up_ms'], b = now?['up_ms'], boot = now?['boot'];
    if (a is! int || b == null || boot == null || boot < 0 || before?['boot'] != boot || b < a) return null;
    return (b - a) ~/ 1000;
  }
}
