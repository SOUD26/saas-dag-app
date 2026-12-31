import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_return.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show settle;

/// Quién cerró un caso y por qué lo tiene la administración (casos 378 y 379 del 30 dic): quien reportó la falta la calló, pero la cerró
/// otra persona; y "nadie atendió" no puede salir donde alguien respondió.
void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Map<String, dynamic> row(Map<String, dynamic> x) => {
        'id': 'a1', 'title': 'Puesto sin guarda', 'guard_id': 'g1', 'source': 'relief', 'alert_view_role': 'admin', 'created_at': '2026-12-31T04:40:00Z',
        'case_state': 'escalated', 'alert_card': <String, Object?>{}, ...x,
      };

  Future<void> open(WidgetTester t, Map<String, dynamic> a) async {
    FakeSupabase.answers['alerts'] = [a];
    t.view.physicalSize = const Size(360, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: AlertChatPage(alertId: 'a1', key: UniqueKey())));
    await settle(t);
  }

  testWidgets('la reportó Sahir y la cerró Josselyn: dice Josselyn', (t) async {
    await open(t, row({
      'case_state': 'closed', 'resolved_at': '2026-12-31T04:52:00Z', 'resolved_name': 'Sahir', 'closed_name': 'Josselyn', 'closed_role': 'admin',
      'case_note': 'Llegó tarde',
    }));
    expect(find.textContaining('Este caso está cerrado por Josselyn: Llegó tarde. Un caso cerrado'), findsOneWidget);
    expect(find.textContaining('por Sahir'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('reportada y sin decidir: no dice que está cerrada, dice qué falta', (t) async {
    await open(t, row({
      'resolved_at': '2026-12-31T04:52:00Z', 'resolved_name': 'Sahir',
      'alert_card': {'fault': {'decides': true, 'clears': true, 'pending': true, 'looks': 'absent', 'reports': <Object>[]}},
    }));
    expect(find.textContaining('está cerrado'), findsNothing);
    expect(find.text('Ya no suena. Decida si fue falta o justifíquela.'), findsOneWidget);
    expect(find.text('Por revisar'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  test('cómo terminó: sola, por una persona, viva o a medias', () {
    expect(endedText({'case_state': 'open'}), isNull);
    expect(endedText(null), isNull);
    expect(endedText({'case_state': 'closed', 'closed_role': 'system', 'closed_name': 'Sistema', 'case_note': 'Llegó el relevo'}),
        startsWith('Este caso se cerró solo: Llegó el relevo. Un caso'));
    expect(endedText({'case_state': 'open', 'resolved_at': 'x'}), 'Ya no suena. El caso sigue abierto.');
    expect(caseClosed({'resolved_at': 'x'}), isTrue); // una alerta de antes de que hubiera casos
    expect(caseClosed({'case_state': 'escalated', 'resolved_at': 'x'}), isFalse);
    expect(alertOver({'case_state': 'escalated', 'resolved_at': 'x'}), isTrue);
    expect(alertOver({'case_state': 'closed'}), isTrue);
  });

  // El caso 379: "nadie atendió" al lado de "Atendida en 1 min por Sahir". El motivo lo dice la base, no la pantalla.
  final passed = <String, Map<String, dynamic>>{
    'Con el administrador': {'case_state': 'escalated', 'escalated_auto': true, 'escalated_at': '2026-12-31T04:50:03Z'},
    'Pasado al administrador': {'case_state': 'escalated', 'escalated_auto': false, 'escalated_at': '2026-12-31T04:50:03Z', 'escalated_name': 'Sahir'},
  };
  for (final e in passed.entries) {
    testWidgets('${e.key}: las tres pantallas dicen lo mismo y ninguna deduce por qué', (t) async {
      final a = row({...e.value, 'case_no': 379, 'first_response_at': '2026-12-31T04:50:00Z', 'first_response_name': 'Sahir'});
      FakeSupabase.answers['rpc/case_files'] = [a];
      for (final (screen, text) in <(Widget, Finder)>[
        (const AlertHistoryPage(), find.text(e.key)),
        (Scaffold(body: SiteAlertsCard(testRows: [a], includeEscalated: true)), find.textContaining('${e.key} desde ')),
        (const AlertChatPage(alertId: 'a1'), find.textContaining(' · ${e.key}')),
      ]) {
        FakeSupabase.answers['alerts'] = [a];
        t.view.physicalSize = const Size(800, 2000);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(MaterialApp(home: screen));
        await settle(t);
        expect(text, findsWidgets, reason: '${screen.runtimeType}');
        expect(find.textContaining('nadie atendió'), findsNothing);
        await FakeSupabase.closeScreen(t);
      }
    });
  }
}
