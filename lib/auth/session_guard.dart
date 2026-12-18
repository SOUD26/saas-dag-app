import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../supabase.dart';

/// Detecta que el servidor cerró la sesión de esta persona (por ejemplo, el administrador le cambió la clave).
/// La app trabaja con la ficha guardada y con un boleto (JWT) que dura cerca de una hora, así que sola no se entera:
/// hay que preguntarle al servidor. Solo se cierra la sesión si el servidor dice que ya no existe, NUNCA por falta de señal.
class SessionGuard {
  SessionGuard._();

  /// true desde que se detectó la sesión cerrada hasta que la persona vuelve a entrar.
  static final ValueNotifier<bool> revoked = ValueNotifier(false);

  /// La persona que perdió la sesión era guarda: la pantalla de entrar abre en "Acceso de guardas".
  static bool wasGuard = false;

  /// Quién era (para mandar, sin sesión, los pánicos que le quedaron en la cola).
  static String? lastUserId;

  /// ¿Este error significa "el servidor ya no reconoce la sesión"?
  /// Falta de señal o fallo del servidor (5xx, tiempo agotado) NO cuentan. Tampoco `bad_jwt`: el servidor lo da
  /// también cuando el boleto solo VENCIÓ (app quieta más de una hora), y eso se arregla renovándolo, no saliendo.
  /// La prueba de verdad es la renovación: si cerraron la sesión, falla con `refresh_token_not_found`/`session_not_found`.
  static bool isRevokedError(Object e) {
    if (e is AuthRetryableFetchException) return false;
    if (e is AuthSessionMissingException) return false;
    if (e is! AuthException) return false;
    final code = (e.code ?? '').toLowerCase();
    if (code == 'session_not_found' || code == 'refresh_token_not_found' || code == 'user_not_found') return true;
    if (code.isNotEmpty) return false; // bad_jwt y cualquier otro motivo con nombre: no es "sesión cerrada"
    final status = int.tryParse(e.statusCode ?? '');
    return status == 401 || status == 403;
  }

  static bool _checking = false;

  /// Pregunta al servidor si la sesión sigue viva y, si no, la cierra en este teléfono (sin tocar turno ni cola).
  /// [isGuard]: rol de quien está usando la app, para abrir la pantalla de entrar correcta.
  static Future<void> verify({required bool isGuard}) async {
    if (_checking || supabase.auth.currentSession == null) return;
    _checking = true;
    try {
      await _ask();
    } catch (e) {
      if (isRevokedError(e)) {
        wasGuard = isGuard;
        lastUserId = supabase.auth.currentUser?.id;
        revoked.value = true;
        // Solo borra la sesión de este teléfono; el turno y lo pendiente por enviar quedan guardados.
        try {
          await supabase.auth.signOut(scope: SignOutScope.local);
        } catch (_) {}
      }
    } finally {
      _checking = false;
    }
  }

  /// Boleto vencido: primero se renueva (si la sesión fue cerrada, la renovación lo dice). Si el servidor dice
  /// `bad_jwt` (venció justo entre medio), se renueva y se pregunta una sola vez más.
  static Future<void> _ask() async {
    if (supabase.auth.currentSession?.isExpired ?? false) await supabase.auth.refreshSession();
    try {
      await supabase.auth.getUser();
    } on AuthException catch (e) {
      if ((e.code ?? '').toLowerCase() != 'bad_jwt') rethrow;
      await supabase.auth.refreshSession();
      await supabase.auth.getUser();
    }
  }
}
