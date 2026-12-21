import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// El supervisor también anda en la calle: su barra de abajo lleva el mismo SOS que la del guarda (PR 4).
/// Es una prueba del armado: la pantalla del supervisor necesita la base y no se monta aquí.
void main() {
  test('la barra del supervisor y la del guarda usan el mismo botón SOS', () {
    final sup = File('lib/screens/supervisor/supervisor_home.dart').readAsStringSync();
    final guard = File('lib/screens/guard/guard_nav.dart').readAsStringSync();
    expect(sup, contains('SosNavItem(role: AppRole.supervisor)'));
    expect(guard, contains('SosNavItem(role: AppRole.guard)'));
  });
}
