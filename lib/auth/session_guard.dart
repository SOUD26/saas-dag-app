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

  /// ¿Este error de `getUser()` significa "el servidor ya no reconoce la sesión"?
  /// Falta de señal o fallo del servidor (5xx, tiempo agotado) NO cuentan.
  static bool isRevokedError(Object e) {
    if (e is AuthRetryableFetchException) return false;
    if (e is AuthSessionMissingException) return false;
    if (e is! AuthException) return false;
    final code = (e.code ?? '').toLowerCase();
    if (code == 'session_not_found' || code == 'refresh_token_not_found' || code == 'bad_jwt' || code == 'user_not_found') {
      return true;
    }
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
      await supabase.auth.getUser();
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
}
