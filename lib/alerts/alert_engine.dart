import '../supabase.dart';
import '../util/timed_http.dart';

/// Interruptor por empresa "motor nuevo de alertas" (contrato v2, paso 2).
///
/// Encendido: las pantallas cuentan con el estado único del servidor (`alert_motor_estado`, `alert_counts`):
/// mismo número para supervisor, monitoreo, administrador y Sitios, sin ventanas de tiempo.
/// Apagado: la regla de siempre. Si no se pudo preguntar, la carga falla: no se adivina con qué regla contar.
/// Lo cambia solo el súper admin.
class AlertEngine {
  AlertEngine._();
  static bool? _on;
  static String? _uid; // de quién es la respuesta: otra cuenta (otra empresa) vuelve a preguntar
  static String? _company; // empresa que mira el súper admin
  static Future<bool>? _loading;

  static String? get _me => supabase.auth.currentUser?.id;

  /// Último valor conocido para la cuenta actual (falso hasta que se pregunte).
  static bool get on => _uid == _me && (_on ?? false);

  static String? get _key => _me == null ? null : '$_me/${_company ?? ''}';
  static String? _askedKey;

  /// Pregunta una vez por sesión. Un fallo se le pasa a quien preguntó (con la regla vieja, una alerta abierta de más de
  /// 7 días desaparecía y la tarjeta decía "Todo atendido") y se vuelve a preguntar la próxima vez.
  /// [company]: solo la usa el súper admin (la empresa que está mirando); para los demás manda su propia empresa.
  static Future<bool> load({String? company}) {
    if (company != null) _company = company;
    if (_on != null && _askedKey == _key) return Future.value(_on!);
    _uid = _me;
    _askedKey = _key;
    // La comparten varias pantallas: que se cierre una no se la quita a las demás.
    return _loading ??= ReadScope.shared<Future<bool>>(() async {
      try {
        final r = await supabase.rpc('alert_engine_on', params: {'p_company': _company});
        _on = r == true;
        return _on!;
      } catch (_) {
        _askedKey = null; // se vuelve a preguntar la próxima vez
        rethrow;
      } finally {
        _loading = null;
      }
    });
  }
}
