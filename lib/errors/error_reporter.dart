import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthRetryableFetchException;

import '../supabase.dart';

/// Versión del APK/web: la pone el CI con --dart-define=APP_BUILD=<commit>.
const appBuild = String.fromEnvironment('APP_BUILD', defaultValue: 'dev');

/// Lo único que viaja: versión, plataforma, dónde pasó y el error. Nada de nombres, documentos ni ubicación.
class ErrorReport {
  const ErrorReport({required this.area, required this.message, this.stack});
  final String area;
  final String message;
  final String? stack;
}

/// A dónde van los fallos. Hoy: nuestra propia base (Supabase). Para cambiar de proveedor se escribe otra
/// implementación y se asigna a [ErrorReporter.sink]; el resto de la app no se toca.
abstract class ErrorSink {
  Future<void> send(ErrorReport r);
}

/// Versiones que NO son de la gente: `dev` (alguien compilando en su máquina) y `maestro` (el robot de pruebas
/// del CI, en un teléfono simulado sin servicios de Google). Sus fallos no van a la lista real: 173 de los 395
/// "fallos" de diciembre eran del robot sin poder registrar avisos push, y parecían teléfonos reales.
bool isTestBuild(String build) => build == 'dev' || build == 'maestro';

class SupabaseErrorSink implements ErrorSink {
  @override
  Future<void> send(ErrorReport r) async {
    if (isTestBuild(appBuild)) {
      debugPrint('[fallo:${r.area}] ${r.message}'); // queda en el registro de la prueba, no en la base real
      return;
    }
    await supabase.rpc('report_app_error', params: {
      'p_build': appBuild,
      'p_platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
      'p_area': r.area,
      'p_message': r.message,
      'p_stack': r.stack,
    }).timeout(const Duration(seconds: 6));
  }
}

/// Reporte de fallos de toda la app. REGLA: nunca bloquea, demora ni hace fallar nada; si algo sale mal aquí, se ignora.
class ErrorReporter {
  static ErrorSink sink = SupabaseErrorSink();
  static final Map<String, DateTime> _last = {};
  static int _count = 0;

  /// Engancha los tres puntos donde Flutter deja escapar fallos. Llamar una vez, dentro de la zona de la app.
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      previous?.call(details);
      report(details.exception, details.stack, area: 'flutter');
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      report(error, stack, area: 'plataforma');
      return true;
    };
  }

  /// Anota un fallo. Sin esperar: nunca lanza.
  static void report(Object error, StackTrace? stack, {String area = 'app'}) {
    // La renovación del permiso que se va a repetir sola: con la base ahogada, reportarla le sumaba pedidos.
    if (error is AuthRetryableFetchException) return;
    try {
      if (kDebugMode) debugPrint('[$area] $error');
      final msg = _scrub(error.toString());
      // Un mismo fallo en bucle se manda una vez por minuto y a lo más 30 por sesión.
      final now = DateTime.now();
      final last = _last[msg];
      if (_count >= 30 || (last != null && now.difference(last).inMinutes < 1)) return;
      _last[msg] = now;
      _count++;
      unawaited(sink
          .send(ErrorReport(area: area, message: msg, stack: stack == null ? null : _scrub(stack.toString())))
          .then<void>((_) {}, onError: (_) {}));
    } catch (_) {
      // El reporte jamás causa otro fallo.
    }
  }

  /// Como [report], pero ignora lo que es solo "no hay señal" (eso es normal en el sitio y no es un fallo de la app).
  static void reportUnlessOffline(Object error, StackTrace? stack, {String area = 'app'}) {
    if (error is TimeoutException || isOffline(error)) return;
    report(error, stack, area: area);
  }

  /// El teléfono no logró ni conectarse. Que se tarde en contestar no lo prueba.
  static bool isOffline(Object error) {
    final t = error.toString();
    return const ['SocketException', 'ClientException', 'Failed host lookup', 'Connection', 'XMLHttpRequest'].any(t.contains);
  }

  /// Quita lo que pueda ser personal: correos, teléfonos/documentos (números largos) y coordenadas.
  static String _scrub(String s) {
    var t = s.length > 2500 ? s.substring(0, 2500) : s;
    t = t.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.-]+'), '<correo>');
    t = t.replaceAll(RegExp(r'-?\d{1,3}\.\d{4,}'), '<num>');
    t = t.replaceAll(RegExp(r'\d{6,}'), '<num>');
    return t;
  }
}
