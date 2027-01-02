import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Un toque suelto no saca a nadie: la persona cierra sesión con `confirmSignOut` (lib/widgets/sign_out.dart) o con una
/// pregunta propia de su pantalla. Cada `signOut` directo va aquí con cuántos son y por qué. Condominios va en su PR.
const _allowed = <String, (int, String)>{
  'lib/widgets/sign_out.dart': (1, 'es la dueña: pregunta y cierra'),
  'lib/auth/session_guard.dart': (1, 'lo cierra el sistema: la sesión ya no vale'),
  'lib/vista/vista_datos.dart': (1, 'lo cierra el sistema en la vista de prueba'),
  'lib/screens/gate/gate_link_page.dart': (1, 'se pregunta antes de vincular la garita'),
  'lib/screens/gate/gate_home.dart': (2, 'uno pregunta antes; el otro es la garita ya desvinculada'),
  'lib/screens/monitor/monitor_home.dart': (1, 'turno de monitoreo abierto: pregunta con sus tres salidas'),
  'lib/screens/guard/guard_home.dart': (1, 'el guarda confirma antes (registros sin enviar o pregunta)'),
};

void main() {
  test('cada cierre de sesión directo está nombrado', () {
    final found = <String, int>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll('\\', '/');
      if (path.startsWith('lib/screens/condo/') || path.startsWith('lib/condominio/')) continue;
      final n = 'auth.signOut('.allMatches(f.readAsStringSync()).length;
      if (n > 0) found[path] = n;
    }
    expect(found, {for (final e in _allowed.entries) e.key: e.value.$1});
  });
}
