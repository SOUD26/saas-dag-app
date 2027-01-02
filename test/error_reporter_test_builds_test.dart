import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/auth/auth_return.dart';
import 'package:saas_dag_app/errors/error_reporter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('las versiones de prueba no escriben en la lista real de fallos', () {
    expect(isTestBuild('dev'), isTrue);
    expect(isTestBuild('maestro'), isTrue);
    expect(isTestBuild('f1acb6c'), isFalse);
    expect(isTestBuild('staging-f1acb6c'), isFalse); // el staging escribe en su propia base
  });

  test('el regreso vencido de Google es un aviso a la persona, no un fallo', () {
    const e = AuthException('OAuth state not found or expired', statusCode: 'bad_oauth_state', code: 'invalid_request');
    expect(authReturnNotice(e), contains('Google'));
    expect(authReturnNotice(const AuthException('Invalid login credentials', statusCode: '400')), isNull);
    expect(authReturnNotice(StateError('otra cosa')), isNull);
  });
}
