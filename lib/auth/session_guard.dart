import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/profile.dart';
import '../screens/guard/guard_store.dart' show GuardStore;
import '../supabase.dart';
import 'session_end.dart';

/// A quién le cerró la sesión el servidor en este equipo. Quien la cierra a mano no pasa por aquí.
@immutable
class EndedSession {
  const EndedSession({required String this.uid, this.role, this.gate = false, this.duty = false}) : elsewhere = false;

  /// Se cerró en otra pestaña de este navegador, que no dice por qué (puede ser a mano).
  const EndedSession.elsewhere()
      : uid = null,
        role = null,
        gate = false,
        duty = false,
        elsewhere = true;

  final String? uid;

  /// null = no se pudo leer (o es una garita, que no tiene rol).
  final AppRole? role;

  /// Computadora de garita vinculada con código.
  final bool gate;

  /// Este teléfono tenía un turno sin entregar. No dice si en la base sigue abierto.
  final bool duty;
  final bool elsewhere;

  bool get guard => role == AppRole.guard;

  Map<String, Object?> _toJson() => {'uid': uid, 'role': role?.name, 'gate': gate, 'duty': duty};

  static EndedSession? _parse(String? saved) {
    if (saved == null) return null;
    final m = jsonDecode(saved) as Map;
    return EndedSession(
        uid: m['uid'] as String, role: AppRole.values.asNameMap()[m['role']], gate: m['gate'] == true, duty: m['duty'] == true);
  }
}

/// Dueño de qué se le dice y qué puede hacer quien perdió la sesión, y de averiguar si el servidor la cerró (por ejemplo, el
/// administrador le cambió la clave).
/// La app trabaja con la ficha guardada y con un permiso (JWT) que dura cerca de una hora, así que sola no se entera:
/// hay que preguntarle al servidor. Solo se cierra si el servidor dice que ya no existe (`session_end.dart`), NUNCA por falta de señal.
class SessionGuard {
  SessionGuard._();

  static const _key = 'session_ended_v1';

  /// La sesión que el servidor cerró, hasta que alguien vuelva a entrar. La pantalla de entrar la escucha.
  static final ValueNotifier<EndedSession?> ended = ValueNotifier(null);

  static bool _closing = false;
  static int _entries = 0; // cuántas veces entró alguien: un aviso que venía de antes ya no vale

  /// La única puerta de un cierre que no pidió la persona. Puede llegar dos veces, por la librería y por [verify]: el primer aviso
  /// manda y el segundo no cambia nada. Queda guardado: la explicación y el SOS siguen si cierran y abren la app.
  static Future<void> closed({required String uid, required AppRole? role, bool gate = false}) async {
    final now = ended.value;
    if (_closing || now != null && !now.elsewhere) return;
    _closing = true;
    final entry = _entries;
    try {
      final duty = role == AppRole.guard && (await GuardStore.open(uid)).dutyPostId != null;
      if (entry != _entries) return;
      final e = EndedSession(uid: uid, role: role, gate: gate, duty: duty);
      ended.value = e;
      final p = await SharedPreferences.getInstance();
      if (entry == _entries) await p.setString(_key, jsonEncode(e._toJson()));
    } finally {
      _closing = false;
    }
  }

  /// La cerraron en otra pestaña: se dice y nada más. No guarda ni pisa lo que guardó la otra.
  static void closedElsewhere() => ended.value ??= const EndedSession.elsewhere();

  /// Alguien entró: lo del anterior desaparece.
  static Future<void> entered() async {
    _entries++;
    ended.value = null;
    await (await SharedPreferences.getInstance()).remove(_key);
  }

  /// Al abrir la app sin sesión: lo que quedó guardado de un cierre anterior.
  static Future<void> restore() async {
    if (supabase.auth.currentSession != null) return entered();
    final entry = _entries;
    final e = EndedSession._parse((await SharedPreferences.getInstance()).getString(_key));
    if (e != null && entry == _entries) ended.value ??= e;
  }

  /// ¿Este error significa "el servidor ya no reconoce la sesión"? Falta de señal, un fallo del servidor o una respuesta sin código
  /// no lo prueban. Tampoco `bad_jwt`: el servidor lo da también cuando el permiso solo VENCIÓ (app quieta más de una hora).
  static bool isRevokedError(Object e) =>
      e is AuthException && e is! AuthRetryableFetchException && e is! AuthSessionMissingException && sessionEnded(e.code);

  static bool _checking = false;

  /// Pregunta al servidor si la sesión sigue viva y, si no, la cierra en este teléfono (sin tocar turno ni cola).
  /// [role]: de quien está usando la app, para decirle lo que le toca.
  static Future<void> verify({required AppRole? role}) async {
    // Se toma antes de preguntar: la librería puede quitar la sesión antes de que aquí se lea quién era.
    final uid = supabase.auth.currentUser?.id;
    if (_checking || uid == null) return;
    _checking = true;
    try {
      await _ask();
    } catch (e) {
      if (isRevokedError(e)) {
        await closed(uid: uid, role: role);
        // Solo borra la sesión de este teléfono; el turno y lo pendiente por enviar quedan guardados.
        try {
          await supabase.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
      }
    } finally {
      _checking = false;
    }
  }

  /// Permiso vencido: primero se renueva (si la sesión fue cerrada, la renovación lo dice). Si el servidor lo rechaza sin probar que
  /// la sesión terminó (`bad_jwt`, o un 401/403 sin código), se renueva y se pregunta una sola vez más.
  static Future<void> _ask() async {
    if (supabase.auth.currentSession?.isExpired ?? false) await supabase.auth.refreshSession();
    try {
      await supabase.auth.getUser();
    } on AuthException catch (e) {
      final code = (e.code ?? '').toLowerCase();
      final unnamed = code.isEmpty && const {'401', '403'}.contains(e.statusCode);
      if (code != 'bad_jwt' && !unnamed) rethrow;
      await supabase.auth.refreshSession();
      await supabase.auth.getUser();
    }
  }
}
