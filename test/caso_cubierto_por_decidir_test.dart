import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';

import 'support/fake_supabase.dart';

/// El caso ya había subido al administrador y llegó el relevo: queda "Cubierto" y solo falta decidir la falta. El
/// administrador la ve sugerida, igual que en un caso abierto (contrato de turnos R15).
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> open(WidgetTester t, String? cover) async {
    final at = DateTime.now().toUtc().toIso8601String();
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'company_admin'},
      ],
      'alerts': [
        {
          'id': 'a1', 'alert_view_role': 'admin', 'guard_id': 'g1', 'source': 'relief', 'title': 'Puesto sin guarda', 'created_at': at, 'case_no': 7,
          'case_state': 'escalated', 'escalated_auto': true, 'escalated_at': at, 'reopen_count': 0, 'alert_admin_only': false,
          'review_pending': true, 'suggested_fault': 'off_site', 'attend_state': cover,
        },
      ],
    });
    t.view.physicalSize = const Size(360, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')))));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester t) async {
    FakeSupabase.answers.clear();
    await FakeSupabase.closeScreen(t);
  }

  final hint = find.textContaining('Posible falta: Fuera del sitio');

  testWidgets('subido y cubierto: ofrece la falta sugerida', (t) async {
    await open(t, 'cumplido');
    expect(hint, findsOneWidget);
    await close(t);
  });

  testWidgets('subido y todavía sin cubrir: primero lo urgente, no la falta', (t) async {
    await open(t, null);
    expect(hint, findsNothing);
    await close(t);
  });
}
