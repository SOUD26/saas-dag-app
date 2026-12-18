import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/auth/session_guard.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Cambio de clave: la app solo cierra la sesión si el servidor dice que ya no existe, nunca por falta de señal.
void main() {
  test('sesión borrada en el servidor = sesión revocada', () {
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '403', code: 'session_not_found')), isTrue);
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '401')), isTrue);
    expect(SessionGuard.isRevokedError(const AuthException('x', code: 'refresh_token_not_found')), isTrue);
  });

  test('sin señal o servidor caído NO cierra la sesión', () {
    expect(SessionGuard.isRevokedError(AuthRetryableFetchException(message: 'sin red')), isFalse);
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '500')), isFalse);
    expect(SessionGuard.isRevokedError(Exception('SocketException')), isFalse);
    expect(SessionGuard.isRevokedError(AuthSessionMissingException()), isFalse);
  });
}
