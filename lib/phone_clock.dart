import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'config.dart';
import 'errors/error_reporter.dart';
import 'push/native_alarm.dart';

/// El contador interno de Android: milisegundos desde que encendió, y cuál encendido es.
typedef PhoneMark = Map<String, int>;

/// El reloj del teléfono puede estar mal al tocar un botón y ya corregido al enviar, y un envío puede quedarse en el aire. Por eso, además
/// de la hora, se guarda el contador interno de Android ("desde que encendió", que no cambia si se mueve la hora), y al enviar se dice
/// cuánto pasó de verdad y qué hora es en el servidor. La regla de qué hora vale es del servidor (`private.note_hour`).
class PhoneClock {
  PhoneClock._();

  /// Una respuesta que tardó más no dice qué hora es: el error posible es la mitad del viaje.
  static const _longest = Duration(seconds: 20);
  static const _fresh = Duration(minutes: 1);

  /// La única anotación de la hora del servidor: cuál era y qué marcaba el contador.
  static ({DateTime server, int upMs, int boot})? _seen;

  @visibleForTesting
  static http.Client client = http.Client();
  @visibleForTesting
  static void forget() => _seen = null;

  /// Qué marca el contador. Null donde no hay (la web).
  static Future<PhoneMark?> mark() => NativeAlarm.upClock();

  /// Lo que se guarda en el momento del toque. [goodAt] = la última vez que se supo la hora del servidor.
  static Future<Map<String, dynamic>> stamp({DateTime? goodAt}) async => {
        ...?await mark(),
        if (goodAt != null) 'good_at': goodAt.toUtc().toIso8601String(),
      };

  /// Lo que se manda al enviar (`p_clock`). [stamp] = lo guardado en el toque; null si lo guardó una versión anterior de la app.
  /// Si desde que abrió la app no contestó nadie, primero pregunta la hora; sin respuesta falla, como cualquier envío sin señal.
  static Future<Map<String, dynamic>> toSend(Map<String, dynamic>? stamp) async {
    if (_seen == null) await _ask();
    final up = await mark(), sent = DateTime.now(), age = ageSeconds(stamp, up), server = _serverAt(up);
    return {
      'sent': sent.toUtc().toIso8601String(),
      if (server != null) 'server': server.toIso8601String(),
      if (age != null) 'age_s': age,
      if (stamp?['good_at'] != null) 'good_at': stamp!['good_at'],
    };
  }

  /// Llegó una respuesta del servidor con su hora ([date], el encabezado). [left] = el contador al pedirla.
  static Future<void> heard(String? date, Future<PhoneMark?> left) async {
    final from = _up(await left), seen = _seen, server = serverDate(date);
    if (from == null || server == null) return;
    if (seen != null && from.boot == seen.boot && from.ms - seen.upMs < _fresh.inMilliseconds) return;
    final now = _up(await mark());
    if (now == null || now.boot != from.boot) return;
    final took = now.ms - from.ms;
    if (took < _longest.inMilliseconds) _seen = (server: server, upMs: from.ms + took ~/ 2, boot: now.boot);
  }

  static ({int ms, int boot})? _up(PhoneMark? m) => switch ((m?['up_ms'], m?['boot'])) {
        (final ms?, final boot?) => (ms: ms, boot: boot),
        _ => null,
      };

  /// Sirve cualquier respuesta, también un error: todas traen la hora.
  static Future<void> _ask() async {
    final left = mark();
    if (_up(await left) == null) return;
    final r = await client.get(Uri.parse('${AppConfig.supabaseUrl}/auth/v1/health'), headers: const {'apikey': AppConfig.supabaseKey}).timeout(_longest);
    await heard(r.headers['date'], left);
    if (_seen != null) return;
    if (serverDate(r.headers['date']) != null) throw TimeoutException('El servidor tardó en decir la hora', _longest);
    ErrorReporter.report(StateError('el servidor contestó ${r.statusCode} sin su hora'), StackTrace.current, area: 'reloj');
  }

  static DateTime? _serverAt(PhoneMark? mark) {
    final seen = _seen, up = _up(mark);
    return seen == null || up?.boot != seen.boot ? null : seen.server.add(Duration(milliseconds: up!.ms - seen.upMs));
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /// `Sat, 02 Jan 2027 04:17:10 GMT`. Null si no viene así.
  @visibleForTesting
  static DateTime? serverDate(String? text) {
    final m = RegExp(r'^\w{3}, (\d{2}) (\w{3}) (\d{4}) (\d{2}):(\d{2}):(\d{2}) GMT$').firstMatch(text ?? '');
    final month = m == null ? -1 : _months.indexOf(m[2]!);
    if (m == null || month < 0) return null;
    int n(int i) => int.parse(m[i]!);
    return DateTime.utc(n(3), month + 1, n(1), n(4), n(5), n(6));
  }

  /// Cuántos segundos pasaron. Null si el teléfono se reinició entre medio (el contador volvió a cero) o no lo dio.
  @visibleForTesting
  static int? ageSeconds(Map<String, dynamic>? before, PhoneMark? now) {
    final a = before?['up_ms'], b = now?['up_ms'], boot = now?['boot'];
    if (a is! int || b == null || boot == null || boot < 0 || before?['boot'] != boot || b < a) return null;
    return (b - a) ~/ 1000;
  }
}
