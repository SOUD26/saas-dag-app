import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/quien_va.dart';
import 'support/layout_check.dart';

/// Monitoreo no sale de su puesto, así que no ve "Voy a cubrir"; pero sí manda a un guarda (Isaac, 23 dic): en la alerta
/// de puesto sin guarda tiene "Mandar a alguien", con la misma lista que el supervisor y sin la opción de ir él.
/// Cómo estaba: monitoreo no tenía ningún botón en esa alerta y el servidor le contestaba "no autorizado".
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

  for (final size in const [Size(360, 900), Size(1280, 900)]) {
    testWidgets('monitoreo: "Mandar a alguien", sin "Yo", y manda al guarda elegido, a ${size.width.toInt()} px', (t) async {
      FakeSupabase.answers.addAll({
        'profiles': [
          {'role': 'monitoreo'},
        ],
        'rpc/site_cover_options': {
          'sender': 'monitor',
          'posts': [
            {'id': 'p1', 'name': 'Garita', 'on_way': null},
          ],
          'shifts': <Object>[],
        },
        'rpc/site_cover_candidates': [
          {'id': 'u-pedro', 'name': 'Pedro', 'assigned': true},
          {'id': 'u-juan', 'name': 'Juan', 'assigned': false},
        ],
        'rpc/cover_arrival_minutes': 45,
      });
      addTearDown(FakeSupabase.answers.clear);
      addTearDown(FakeSupabase.sent.clear);
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(),
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: w!),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SiteAlertsCard(testRows: [
              {
                'id': 'a1', 'site_id': 's1', 'post_id': 'p1', 'guard_id': null, 'source': 'relief', 'severity': 'red',
                'title': 'Puesto sin guarda', 'detail': 'Garita: nadie recibió el puesto.',
                'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 6)).toIso8601String(),
                'case_state': 'open', 'response_kind': null, 'resolved_at': null,
                'sites': {'name': 'Casa'}, 'alert_view_role': 'monitor', 'alert_card': {'needs_cover': true}, // lo que contesta la base de este hecho
              },
            ]),
          ),
        ),
      ));
      await settle(t);
      await t.tap(find.text('Puesto sin guarda'));
      await t.pumpAndSettle();
      expect(find.text('Voy a cubrir'), findsNothing, reason: 'monitoreo no va al sitio');
      expect(find.widgetWithText(FilledButton, 'Mandar a alguien'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);

      await t.tap(find.text('Mandar a alguien'));
      await settle(t);
      expect(find.text('Yo'), findsNothing, reason: 'monitoreo no cubre en persona');
      expect(find.text('Pedro'), findsOneWidget);
      expect(find.text('Juan'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      await t.tap(find.text('Juan'));
      await settle(t);
      await t.enterText(find.byType(TextField), 'El supervisor no contesta');
      await t.tap(find.text('Guardar'));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/site_cover_open'] as Map?;
      expect(sent?['p_covered_by'], 'u-juan');
      expect(sent?['p_post'], 'p1');
      expect(sent?['p_replace'], isFalse);
      await FakeSupabase.closeScreen(t);
    });
  }

  // "Queda quién lo mandó y el supervisor del sitio lo ve en la fila" (Isaac, 23 dic).
  testWidgets('el supervisor ve en la fila quién va y que lo mandó otra persona', (t) async {
    t.view.physicalSize = const Size(360, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Map<String, dynamic> fila(String id, String mando) => conQuienVa({
          'id': id, 'site_id': 's1', 'post_id': 'p1', 'guard_id': null, 'source': 'relief', 'severity': 'red',
          'title': 'Puesto sin guarda', 'detail': 'Garita: nadie recibió el puesto.',
          'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 6)).toIso8601String(),
          'case_state': 'open', 'response_kind': 'on_way', 'response_name': mando, 'resolved_at': null,
          'alert_view_role': 'supervisor',
        }, 'va', name: 'Juan');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SiteAlertsCard(testRows: [fila('a1', 'Ana Monitoreo'), fila('a2', 'Juan')]),
        ),
      ),
    ));
    await settle(t);
    await t.tap(find.textContaining('Atendidas en 48 h'));
    await t.pumpAndSettle();
    expect(find.textContaining(RegExp(r'En camino: Juan · llega .* · lo mandó Ana Monitoreo')), findsOneWidget);
    expect(find.textContaining('lo mandó Juan'), findsNothing, reason: 'si va él mismo no se repite su nombre');
    expect(narrowTexts(t), isEmpty);
  });
}
