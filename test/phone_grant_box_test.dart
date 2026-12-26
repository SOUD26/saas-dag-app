import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/phone_grant_box.dart';

import 'support/layout_check.dart';

void main() {
  final cases = <String, Map<String, dynamic>>{
    'con teléfono pedido': {'applies': true, 'guard_name': 'Guarda de Prueba con un Nombre Muy Largo Para Probar', 'has_pending_phone': true},
    'sin pedido (para siempre apagado)': {'applies': true, 'guard_name': 'Guarda', 'has_pending_phone': false},
  };
  for (final e in cases.entries) {
    testWidgets('Aprobar teléfono desde la alerta (${e.key}): sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
      await checkLayout(tester, () => PhoneGrantBox(alertId: 'x', initialInfo: e.value), label: 'Aprobar teléfono ${e.key}');
      expect(find.text('Aprobar, una sola vez'), findsOneWidget);
      expect(find.text('Aprobar varias veces'), findsOneWidget);
    });
  }

  testWidgets('otra alerta: no se dibuja nada', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: PhoneGrantBox(alertId: 'x', initialInfo: {'applies': false}))));
    expect(find.text('Aprobar, una sola vez'), findsNothing);
  });
}
