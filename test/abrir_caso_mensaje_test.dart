import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';

import 'support/fake_supabase.dart';

/// "Abrir caso (darle número)": la pantalla dice lo que contestó el servidor. Si otra persona lo abrió un segundo antes, se
/// lee quién y a qué hora, con el número verdadero (docs/disenos/candado-del-puesto.md, K11 y C135).
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tapOpen(WidgetTester t, Map<String, Object?>? answer, {Map<String, Object?>? failure}) async {
    final at = DateTime.now().toUtc().toIso8601String();
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'company_admin'},
      ],
      'alerts': [
        {
          'id': 'a1', 'alert_view_role': 'admin', 'guard_id': 'g1', 'source': 'relief', 'title': 'Puesto sin guarda', 'created_at': at, 'case_no': null,
          'case_state': 'open', 'escalated_auto': false, 'reopen_count': 0, 'alert_admin_only': false, 'review_pending': false,
        },
      ],
      'rpc/alert_case_open': answer,
    });
    if (answer == null) FakeSupabase.failures['rpc/alert_case_open'] = failure ?? {'code': 'XX000', 'message': 'deadlock detected'};
    t.view.physicalSize = const Size(360, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')))));
    await settle(t);
    await t.tap(find.text('Abrir caso (darle número)'));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    await FakeSupabase.closeScreen(t);
  }

  testWidgets('lo abre quien toca', (t) async {
    await tapOpen(t, {'case_no': 12, 'already': false, 'message': 'Se abrió el caso #12.'});
    expect(find.text('Se abrió el caso #12.'), findsOneWidget);
    expect(FakeSupabase.sent['rpc/alert_case_open'], {'p_alert': 'a1'});
    await close(t);
  });

  testWidgets('otra persona lo abrió primero: dice quién y a qué hora', (t) async {
    const said = 'El caso #12 ya estaba abierto: lo abrió Sahir a las 14:05. No se creó otro: siga en este mismo caso.';
    await tapOpen(t, {'case_no': 12, 'already': true, 'message': said});
    expect(find.text(said), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });

  testWidgets('el servidor falla: no muestra el error técnico', (t) async {
    await tapOpen(t, null);
    expect(find.textContaining('No se pudo abrir el caso'), findsOneWidget);
    expect(find.textContaining('deadlock'), findsNothing);
    await close(t);
  });

  // docs/disenos/numero-de-caso.md, C33.
  testWidgets('la numeración está ocupada: dice qué pasó y qué hacer, como lo escribió el servidor', (t) async {
    const said = 'No se pudo abrir el caso porque el sistema está ocupado en este momento. No cambió nada: espere unos segundos y tóquelo otra vez.';
    await tapOpen(t, null, failure: {'code': '22023', 'message': said});
    expect(find.text(said), findsOneWidget);
    expect(t.takeException(), isNull);
    await close(t);
  });
}
