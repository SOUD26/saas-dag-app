import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../supabase.dart';

/// Qué hacer al comparar el número de sesión guardado en el teléfono con el del servidor.
enum SessionVerdict { adopt, ok, revoked }

/// Cambiar la clave de alguien debe cerrarle la sesión en el teléfono. El servidor revoca las sesiones, pero el
/// teléfono sigue con su token de acceso (vale ~1 hora) y con la ficha guardada. Por eso el servidor lleva un número de
/// sesión por usuario (`my_session_epoch`, sube solo al cambiar la clave) y la app lo compara: al abrir, al volver a
/// primer plano, cada minuto y cuando llega el aviso "despertar". Si cambió, la app pasa a la pantalla "Su clave cambió"
/// SIN cerrar el turno (el turno es del servidor; el guarda vuelve a entrar y sigue). Sin señal no se decide nada.
class SessionGuard {
  SessionGuard._();
  static final SessionGuard instance = SessionGuard._();

  /// Verdadero cuando hay que pedir la clave de nuevo. Sobrevive a cerrar la app (queda guardado en el teléfono).
  final ValueNotifier<bool> revoked = ValueNotifier(false);

  static String _epochKey(String userId) => 'session_epoch1:$userId';
  static String _flagKey(String userId) => 'session_revoked1:$userId';

  /// Decisión pura (probada sin red): sin número guardado se adopta el del servidor; igual = bien; distinto = revocada.
  @visibleForTesting
  static SessionVerdict decide({required int? saved, required int server}) {
    if (saved == null) return SessionVerdict.adopt;
    return saved == server ? SessionVerdict.ok : SessionVerdict.revoked;
  }

  bool _busy = false;

  Future<int?> _serverEpoch() async {
    try {
      final v = await supabase.rpc('my_session_epoch');
      return v is int ? v : (v is num ? v.toInt() : null);
    } catch (_) {
      return null; // sin señal o servidor sin la función todavía: no se decide nada
    }
  }

  /// Se llama al entrar con la clave: lo que hay en el servidor ahora es lo de ESTA sesión.
  Future<void> adopt() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    final server = await _serverEpoch();
    final p = await SharedPreferences.getInstance();
    await p.remove(_flagKey(uid));
    if (server != null) await p.setInt(_epochKey(uid), server);
    revoked.value = false;
  }

  /// Al abrir la app: si ya estaba marcada como revocada, vuelve a mostrarse la pantalla aunque no haya señal.
  Future<void> restore() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    final p = await SharedPreferences.getInstance();
    if (p.getBool(_flagKey(uid)) == true) revoked.value = true;
  }

  /// Compara con el servidor. Nunca lanza; sin señal no hace nada.
  Future<void> check() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null || _busy || revoked.value) return;
    _busy = true;
    try {
      final server = await _serverEpoch();
      if (server == null) return;
      final p = await SharedPreferences.getInstance();
      final verdict = decide(saved: p.getInt(_epochKey(uid)), server: server);
      switch (verdict) {
        case SessionVerdict.adopt:
          await p.setInt(_epochKey(uid), server);
        case SessionVerdict.ok:
          break;
        case SessionVerdict.revoked:
          await p.setBool(_flagKey(uid), true);
          if (supabase.auth.currentUser?.id == uid) revoked.value = true;
      }
    } finally {
      _busy = false;
    }
  }

  /// Al cerrar sesión: se limpia la marca (la siguiente entrada adopta el número nuevo).
  Future<void> clear(String userId) async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_flagKey(userId));
    await p.remove(_epochKey(userId));
    revoked.value = false;
  }
}
