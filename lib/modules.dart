import 'package:shared_preferences/shared_preferences.dart';

import 'supabase.dart';

/// Módulos que tiene contratados la empresa de quien entró (los activa el súper admin).
/// Se lee una vez al entrar y se guarda en el teléfono para el modo sin señal.
/// Sin dato todavía (primera vez y sin señal) se muestra todo: la base de datos rechaza de todos modos
/// lo que la empresa no tiene.
class AppModules {
  static Set<String>? _on;
  static const _kKey = 'app_modules';

  static bool on(String key) => _on == null || _on!.contains(key);

  static Future<void> load() async {
    try {
      final r = await supabase.rpc('my_modules');
      _on = {for (final k in (r as List<dynamic>)) k as String};
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_kKey, _on!.toList());
    } catch (_) {
      await loadSaved();
    }
  }

  /// Lo último que se supo, sin preguntar al servidor.
  static Future<void> loadSaved() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getStringList(_kKey);
      if (saved != null) _on = saved.toSet();
    } catch (_) {}
  }

  static void clear() => _on = null;
}
