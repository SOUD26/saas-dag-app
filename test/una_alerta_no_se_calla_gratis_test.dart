import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/escalation_card.dart';
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

/// Una alerta no se calla gratis (24 dic): los dos tiempos del administrador y la llamada que confirma.
void main() {
  Widget card() => Theme(
        data: buildTheme(),
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: EscalationCard(companyId: 'c1', testCompany: {
              'alert_step_sup_minutes': 20,
              'alert_step_mon_minutes': 25,
              'supervisor_idle_minutes': 30,
              'cover_arrival_minutes': 45,
            }),
          ),
        ),
      );

  testWidgets('Tiempos de alerta: la pantalla dice el resultado y no se desborda (360 y 1280 px)', (tester) async {
    await checkLayout(tester, card, label: 'Tiempos de alerta', afterPump: (tester) async {
      await tester.pumpAndSettle();
      expect(find.text('Si nadie responde, a usted le suena a los 45 minutos.'), findsOneWidget);
      expect(find.text('Supervisor: 20 min'), findsOneWidget);
      expect(find.text('Monitoreo: 25 min'), findsOneWidget);
    });
  });

  testWidgets('Tiempos de alerta: cada botón abre su campo y un valor fuera de 5 a 60 no se guarda', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: card())));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('alert-step-mon')));
    await tester.pumpAndSettle();
    expect(find.text('Minutos de monitoreo'), findsOneWidget);
    expect(find.text('Minutos antes de pasar al administrador (5 a 60)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '61');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    // Sigue abierto y dice por qué: no se mandó nada.
    expect(find.text('Minutos de monitoreo'), findsOneWidget);
    expect(find.text('Escriba un número de 5 a 60.'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Minutos de monitoreo'), findsNothing);
  });

  group('La llamada que confirma', () {
    final sinSenales = <String, dynamic>{
      'source': 'presence',
      'guard_id': 'g1',
      'site_id': 's1',
      'attend_state': null,
      'cover_state': null,
      'call_confirmed_at': null,
      'resolved_at': null,
      'case_state': 'open',
    };

    test('se ofrece en "Sin señales" de un guarda, sin nadie comprometido y una sola vez', () {
      expect(alertCanCallConfirm(sinSenales), isTrue);
      expect(alertCanCallConfirm({...sinSenales, 'call_confirmed_at': '2026-12-24T08:10:00Z', 'attend_state': 'tarde'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'attend_state': 'en_camino'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'cover_state': 'en_camino'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'source': 'relief'}), isFalse, reason: 'un puesto vacío no se confirma por llamada');
      expect(alertCanCallConfirm({...sinSenales, 'guard_id': null}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'case_state': 'closed'}), isFalse);
    });

    test('la fila dice quién llamó y que falta el teléfono; un "voy" normal no se confunde con la llamada', () {
      final llamada = {
        ...sinSenales,
        'attend_state': 'tomada',
        'attend_name': 'Sahir',
        'attend_eta': '2026-12-24T08:25:00Z',
        'attend_since': '2026-12-24T08:10:00Z',
        'call_confirmed_at': '2026-12-24T08:10:00Z',
      };
      expect(alertCallHold(llamada), isTrue);
      expect(attendSummary(llamada), startsWith('Confirmado por llamada: Sahir · falta el teléfono antes de '));
      final voy = {...llamada, 'attend_since': '2026-12-24T08:40:00Z'};
      expect(alertCallHold(voy), isFalse);
      expect(attendSummary(voy), startsWith('Tomada por Sahir'));
    });
  });
}
