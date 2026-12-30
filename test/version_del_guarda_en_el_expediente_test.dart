import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// C20 de docs/disenos/version-del-guarda-en-la-conversacion.md (regla base 36): lo que escribió el guarda al no aceptar una consecuencia lo
/// lee quien decide la falta. Quién es lo dice la base, que entrega o no ese renglón del historial; aquí, qué ve cada uno.
const _at = '2026-12-30T04:40:00Z';
const _hidden = 'El guarda no está de acuerdo. Su versión la lee la administración.';

Map<String, dynamic> _event(String kind, String role, String name, String note, String at) => {
      'kind': kind, 'actor_name': name, 'actor_role': role, 'consequence_kind': 'verbal', 'damage_amount': null, 'note': note, 'created_at': at,
    };

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> open(WidgetTester t, String role, double width, {String state = 'disagreed', List<Map<String, dynamic>> said = const []}) async {
    FakeSupabase.answers
      ..clear()
      ..addAll({
        'alerts': [
          {
            'id': 'a1', 'site_id': 's1', 'guard_id': 'g1', 'source': 'other', 'severity': 'orange', 'title': 'Ronda incompleta', 'created_at': _at,
            'case_state': 'closed', 'case_outcome': 'fault', 'fault_type': 'round_missed', 'case_no': 7, 'reopen_count': 0, 'escalated_auto': false, 'alert_admin_only': false,
            'closed_name': 'Josselyn', 'closed_at': _at, 'sites': {'name': 'Casa'}, 'alert_motor_estado': 'cerrada', 'alert_view_role': role,
            'alert_card': {'group': 'cerradas', 'color': 'verde', 'fault': {'decides': role == 'admin', 'clears': role == 'admin', 'pending': false, 'looks': 'round_missed'}},
          }
        ],
        'case_consequences': [
          {'kind': 'verbal', 'note': 'Se habló con él', 'state': state, 'decided_name': 'Josselyn', 'decided_role': 'admin', 'decided_at': _at, 'answered_at': _at}
        ],
        // Como contesta la base: del más nuevo al más viejo.
        'case_consequence_events': [...said, _event('decided', 'admin', 'Josselyn', 'Se habló con él', _at)],
      });
    t.view.physicalSize = Size(width, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')))));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('Consecuencia · '), findsOneWidget);
    expect(narrowTexts(t).where((x) => x.toLowerCase().contains('versión')), isEmpty);
    expect(t.takeException(), isNull);
  }

  Future<void> close(WidgetTester t) async {
    FakeSupabase.answers.clear();
    await FakeSupabase.closeScreen(t);
  }

  for (final width in [360.0, 1280.0]) {
    testWidgets('C20 a ${width.toInt()} px, el supervisor ve que no está de acuerdo y quién lee su versión', (t) async {
      await open(t, 'supervisor', width);
      expect(find.text(_hidden), findsOneWidget);
      expect(find.textContaining('Versión del guarda'), findsNothing);
      await close(t);
    });

    testWidgets('C20 a ${width.toInt()} px, la administración lee la última que escribió', (t) async {
      await open(t, 'admin', width, said: [
        _event('disagreed', 'guard', 'Beto', 'No me dormí', '2026-12-30T06:00:00Z'),
        _event('changed', 'admin', 'Josselyn', 'Queda escrita', '2026-12-30T05:30:00Z'),
        _event('disagreed', 'guard', 'Beto', 'Estaba en el baño', '2026-12-30T05:00:00Z'),
      ]);
      expect(find.text('Versión del guarda: "No me dormí"'), findsOneWidget);
      expect(find.text(_hidden), findsNothing);
      await close(t);
    });
  }

  testWidgets('C20 la consecuencia cambió y el guarda no ha contestado la nueva: no sale ninguna de las dos', (t) async {
    await open(t, 'admin', 360, state: 'notified', said: [_event('disagreed', 'guard', 'Beto', 'Estaba en el baño', '2026-12-30T05:00:00Z')]);
    expect(find.textContaining('Versión del guarda'), findsNothing);
    expect(find.text(_hidden), findsNothing);
    await close(t);
  });
}
