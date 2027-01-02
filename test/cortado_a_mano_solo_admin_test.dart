import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';

import 'support/fake_supabase.dart';

/// Un corte a mano solo lo cierra el administrador (revisión del PR 193, F1). Aquí, lo que ve el supervisor; que la base
/// lo rechace está en `supabase/tests/la_causa_termino.sql` (P1).
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> open(WidgetTester t, {required bool adminOnly, required String state, String ret = 'preguntando'}) async {
    final at = DateTime.now().toUtc().toIso8601String();
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'supervisor'},
      ],
      'alerts': [
        {
          'id': 'a1', 'alert_view_role': 'supervisor', 'guard_id': 'g1', 'source': 'presence', 'title': 'Sin señales del guarda', 'created_at': at,
          'case_state': state, 'escalated_auto': state == 'escalated', 'escalated_at': at, 'case_no': 7, 'reopen_count': 0,
          'alert_admin_only': adminOnly, 'alert_card': {'fault': {'clears': true}},
        },
      ],
      'rpc/alert_return_info': {
        'kind': 'sin_senales', 'from': at, 'to': at, 'minutes': 19, 'span': 'sin señal', 'hold': state == 'open', 'state': ret,
        'by_hand': adminOnly, 'phone': {'reason': 'modo_avion', 'label': 'modo avión activado a mano'},
      },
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

  final closeButton = find.text('Cerrar el caso con resultado');

  testWidgets('en pausa: el supervisor no la cierra, se la puede pasar ya al administrador', (t) async {
    await open(t, adminOnly: true, state: 'open');
    await t.tap(find.text('Resolverla sin esperar al guarda'));
    await t.pump();
    expect(closeButton, findsNothing);
    expect(find.textContaining('solo lo cierra el administrador'), findsOneWidget);
    expect(find.text('Pasar al administrador'), findsOneWidget);
    await close(t);
  });

  testWidgets('ya subida y el guarda no contestó: no la cierra, y no dice que nadie la atendió', (t) async {
    await open(t, adminOnly: true, state: 'escalated', ret: 'sin_respuesta');
    expect(closeButton, findsNothing);
    expect(find.textContaining('solo lo cierra el administrador'), findsOneWidget);
    expect(find.textContaining('Nadie la atendió'), findsNothing);
    expect(find.textContaining('sin atender'), findsNothing);
    await close(t);
  });

  testWidgets('sin corte a mano sigue como siempre: lo que subió el reloj también lo cierra el supervisor', (t) async {
    await open(t, adminOnly: false, state: 'escalated', ret: 'sin_respuesta');
    expect(closeButton, findsOneWidget);
    await close(t);
  });

  testWidgets('Expedientes: subió sola, sin inventar por qué: el motivo lo dice la base dentro del caso', (t) async {
    final at = DateTime.now().toUtc().toIso8601String();
    Map<String, dynamic> row(int no, Object? ret) => {
          'id': 'c$no', 'case_no': no, 'title': 'Sin señales del guarda', 'created_at': at, 'case_state': 'escalated',
          'escalated_auto': true, 'alert_return_card': ret,
        };
    Map<String, dynamic> ret(String state, {bool byHand = false}) => {'to': at, 'state': state, 'by_hand': byHand};
    FakeSupabase.answers['rpc/case_files'] = [
      row(1, ret('a_mano', byHand: true)),
      row(2, ret('revisar')),
      row(3, ret('sin_respuesta', byHand: true)),
      row(4, null),
    ];
    t.view.physicalSize = const Size(800, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: AlertHistoryPage()));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Con el administrador'), findsNWidgets(4));
    expect(find.textContaining('nadie atendió'), findsNothing);
    await close(t);
  });
}
