import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;
import 'support/layout_check.dart';

// PR A (fallas de las pruebas 2026-12-15): pantallas que cambiaron, a 360 y 1280 px.
void main() {
  final eta = DateTime(2026, 12, 16, 21, 40);
  for (final (name, st) in [
    ('enviado', const PanicHelpStatus(received: true)),
    ('ayuda en camino', PanicHelpStatus(received: true, attendedName: 'Sahir Supervisor Con Nombre Largo', attendedRole: 'supervisor', eta: eta)),
    ('la ayuda llegó', const PanicHelpStatus(received: true, attendedName: 'Sahir', attendedRole: 'supervisor', arrivedName: 'Sahir')),
    ('cerrado', const PanicHelpStatus(received: true, closed: true)),
  ]) {
    testWidgets('pantalla de emergencia del guarda: $name', (tester) async {
      await checkLayout(
        tester,
        () => SizedBox(
          height: 1400,
          child: EmergencyCallsPage(
            queued: false,
            local: const [],
            supervisorName: 'Sahir',
            supervisorPhone: '55551234',
            panicId: 'x',
            testStatus: st,
          ),
        ),
        label: 'Emergencia ($name)',
      );
    });
  }

  testWidgets('el guarda ve quién va en camino', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: EmergencyCallsPage(
        queued: false,
        local: const [],
        panicId: 'x',
        testStatus: PanicHelpStatus(received: true, attendedName: 'Sahir', attendedRole: 'supervisor', eta: eta),
      ),
    ));
    await tester.pump();
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    expect(find.textContaining('Sahir'), findsWidgets);
  });

  test('un sitio con casos abiertos no dice "Todo en orden" (#29)', () {
    final s = <String, dynamic>{
      'name': 'Casa',
      'posts': 1,
      'pending_red': 0,
      'pending_alerts': 0,
      'on_duty': [
        {'guard_id': 'g', 'name': 'Ana'}
      ],
      'post_states': Respuesta.estados(1, [{'guard_id': 'g', 'name': 'Ana', 'post': 'Garita'}]),
      'photo_24h': {'done': 1, 'missed': 0},
      'open_cases': 2,
      'held_cases': 1,
    };
    final l = SiteLevels.of(s);
    expect(l, SiteLevel.yellow);
    final label = SiteLevels.label(s, l);
    expect(label, isNot(contains('Todo en orden')));
    expect(label, contains('2 casos abiertos'));
    expect(label, contains('1 con el administrador'));
  });
}
