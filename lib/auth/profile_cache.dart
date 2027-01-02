import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/profile.dart';
import '../screens/guard/guard_store.dart';

/// La última ficha de quien entró, guardada en el teléfono: sin señal la app abre igual,
/// con su pantalla y su botón de pánico. Los permisos los sigue haciendo cumplir el servidor.
class ProfileCache {
  static String _key(String userId) => 'profile1:$userId';

  static Future<void> save(String userId, Map<String, dynamic> row) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key(userId), jsonEncode(row));
  }

  static Future<void> remove(String userId) async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_key(userId));
  }

  static Future<Profile?> read(String userId) async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getString(_key(userId));
    if (saved != null) {
      try {
        return Profile.fromRow(Map<String, dynamic>.from(jsonDecode(saved) as Map));
      } catch (_) {
        // Dato dañado: se intenta con lo del guarda.
      }
    }
    // Teléfono que se actualizó y aún no ha entrado con señal: los datos que el guarda ya
    // tenía para trabajar sin señal bastan para abrir su pantalla.
    final ctx = (await GuardStore.open(userId)).context;
    final guard = ctx?['guard'];
    if (guard is! Map) return null;
    return Profile(id: userId, role: AppRole.guard, fullName: (guard['name'] as String?) ?? '', active: true);
  }
}
