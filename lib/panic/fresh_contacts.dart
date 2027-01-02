import 'package:flutter/foundation.dart' show visibleForTesting;

/// UNA regla para "la lista de números del SMS de pánico está vieja", igual para el guarda y el supervisor: pasaron 5 min
/// desde la última vez que el servidor la dio, o cambió de quién es ([key]). Tiene su propio reloj: no depende de cada
/// cuánto se refresca la pantalla que la llama.
class FreshContacts {
  FreshContacts({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const every = Duration(minutes: 5);

  @visibleForTesting
  static bool old({required DateTime? freshAt, required String? freshFor, required String now, required DateTime at}) =>
      freshAt == null || freshFor != now || at.difference(freshAt).abs() >= every;

  final DateTime Function() _now;
  DateTime? _freshAt;
  String? _freshFor;
  bool _loading = false;

  /// Renueva la lista con [load] si está vieja, o ya con [force] (al abrir, al volver a la app, al iniciar turno). Si no
  /// se pudo (false), sigue contando como vieja: la próxima vuelta lo intenta otra vez.
  Future<void> keep(String key, Future<bool> Function() load, {bool force = false}) async {
    if (_loading || (!force && !old(freshAt: _freshAt, freshFor: _freshFor, now: key, at: _now()))) return;
    _loading = true;
    try {
      if (await load()) {
        _freshAt = _now();
        _freshFor = key;
      } else {
        _freshAt = null;
      }
    } finally {
      _loading = false;
    }
  }
}
