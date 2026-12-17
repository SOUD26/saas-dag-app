import '../supabase.dart';

/// Interruptor por empresa "motor nuevo de alertas" (contrato v2, paso 2).
///
/// Encendido: las pantallas cuentan con el estado único del servidor (`alert_motor_estado`, `alert_counts`):
/// mismo número para supervisor, monitoreo, administrador y Sitios, sin ventanas de tiempo.
/// Apagado (o si no se pudo preguntar): la regla de siempre. Lo cambia solo el súper admin.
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

  /// Pregunta una vez por sesión; un fallo de red deja la regla de siempre y se vuelve a preguntar después.
  /// [company]: solo la usa el súper admin (la empresa que está mirando); para los demás manda su propia empresa.
  static Future<bool> load({String? company}) {
    if (company != null) _company = company;
    if (_on != null && _askedKey == _key) return Future.value(_on!);
    _uid = _me;
    _askedKey = _key;
    return _loading ??= () async {
      try {
        final r = await supabase.rpc('alert_engine_on', params: {'p_company': _company});
        _on = r == true;
        return _on!;
      } catch (_) {
        _askedKey = null; // se vuelve a preguntar la próxima vez
        return false;
      } finally {
        _loading = null;
      }
    }();
  }
}
