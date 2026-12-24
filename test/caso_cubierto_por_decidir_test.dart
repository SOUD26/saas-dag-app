import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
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

  Future<void> open(WidgetTester t, String? cover, {String title = 'Puesto sin guarda', Map<String, dynamic>? card}) async {
    final at = DateTime.now().toUtc().toIso8601String();
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'company_admin'},
      ],
      'alerts': [
        {
          'id': 'a1', 'guard_id': 'g1', 'source': 'relief', 'title': title, 'created_at': at, 'case_no': 7,
          'case_state': 'escalated', 'escalated_auto': true, 'escalated_at': at, 'reopen_count': 0, 'alert_admin_only': false,
          'review_pending': true, 'suggested_fault': 'off_site', 'cover_state': cover, 'alert_card': card,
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
    await open(t, 'cubierto');
    expect(hint, findsOneWidget);
    await close(t);
  });

  testWidgets('subido y todavía sin cubrir: primero lo urgente, no la falta', (t) async {
    await open(t, null);
    expect(hint, findsNothing);
    await close(t);
    await open(t, null, card: const {'group': 'actuar_ya', 'color': 'rojo'});
    expect(hint, findsNothing);
    await close(t);
  });

  // F12: "Guarda fuera del puesto" ya pasada al administrador; lo urgente sigue en "Puesto sin guarda" y aquí solo falta decidir.
  testWidgets('la del guarda, subida y por decidir: ofrece la falta aunque nadie cubra', (t) async {
    await open(t, null, title: 'Guarda fuera del puesto', card: const {'group': 'por_decidir', 'color': 'naranja'});
    expect(hint, findsOneWidget);
    await close(t);
  });

  test('"Por decidir" no dice que el guarda llegó: puede que el puesto siga vacío', () {
    expect(kDecideHint, isNot(contains('llegó')));
    expect(kDecideHint, contains('Decida si fue falta o justifíquela'));
  });
}
