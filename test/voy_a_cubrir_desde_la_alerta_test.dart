import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/alert_cover.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// "Voy a cubrir" sale según la alerta, tenga o no guarda (contrato de turnos R15 y R17: se cubre desde la alerta del puesto).
/// Fallas que lo originaron (22 dic, puntos 5 a 7): la roja que nace cuando quien cubría toca "Me voy" no tiene guarda y se
/// abría una hoja sin el botón; y cuando guardar fallaba, el motivo quedaba escondido detrás de la ventana.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  // La roja de "Me voy": del puesto, sin guarda a quien culpar.
  Map<String, dynamic> roja([Map<String, dynamic> mas = const {}]) => {
        'id': 'a1',
        'site_id': 's1',
        'post_id': 'p1',
        'guard_id': null,
        'source': 'relief',
        'severity': 'red',
        'title': 'Puesto sin guarda',
        'detail': 'Garita: Sahir lo cubría y ya no está desde las 6:05 PM. No ha llegado el relevo.',
        'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 6)).toIso8601String(),
        'case_state': 'open',
        'response_kind': null,
        'resolved_at': null,
        'cover_state': null,
        'sites': {'name': 'Casa'},
        ...mas,
      };

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tarjeta(WidgetTester t, {Size size = const Size(360, 900)}) async {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'supervisor'},
      ],
      'rpc/site_cover_options': {
        'posts': [
          {'id': 'p1', 'name': 'Garita'},
        ],
        'shifts': <Object>[],
      },
      'rpc/site_cover_candidates': <Object>[],
      'rpc/cover_arrival_minutes': 45,
    });
    addTearDown(FakeSupabase.answers.clear);
    addTearDown(FakeSupabase.failures.clear);
    addTearDown(FakeSupabase.sent.clear);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) =>
          MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: TopLayer(child: child!)),
      home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [roja()]))),
    ));
    await t.pump(const Duration(milliseconds: 50));
  }

  test('cuándo se ofrece "Voy a cubrir"', () {
    expect(alertOffersCover(roja(), 'supervisor'), isTrue, reason: 'una roja de puesto sin guarda, aunque no tenga guarda');
    expect(alertOffersCover(roja(), 'admin'), isTrue);
    expect(alertOffersCover(roja({'guard_id': 'g1'}), 'supervisor'), isTrue);
    expect(alertOffersCover(roja({'source': 'late_start', 'title': 'El guarda no ha iniciado su turno'}), 'supervisor'), isTrue);
    expect(alertOffersCover(roja({'cover_state': 'tarde'}), 'supervisor'), isTrue, reason: 'dijo que iba y no llegó: se manda a otro');
    expect(alertOffersCover(roja(), 'monitor'), isFalse, reason: 'monitoreo no va al sitio');
    expect(alertOffersCover(roja({'cover_state': 'en_camino'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'cover_state': 'cubierto'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'case_state': 'closed'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'resolved_at': '2026-12-22T10:00:00Z'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'source': 'config', 'title': 'Sitio sin números de emergencia'}), 'supervisor'), isFalse);
    expect(alertOffersCover(null, 'supervisor'), isFalse);
  });

  for (final size in const [Size(360, 900), Size(1280, 900)]) {
    testWidgets('la roja de "Me voy" (sin guarda) trae "Voy a cubrir" y guarda el puesto, a ${size.width.toInt()} px', (t) async {
      await tarjeta(t, size: size);
      await t.tap(find.text('Puesto sin guarda'));
      await t.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Voy a cubrir'), findsOneWidget, reason: 'la hoja de una alerta sin guarda no trae el botón');
      expect(find.textContaining('El puesto está sin guarda'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);

      await t.tap(find.text('Voy a cubrir'));
      await settle(t);
      // Con el turno terminado el servidor ofrece el puesto: se abre directo, sin elegir un turno que ya no se puede cubrir.
      expect(find.text('Cubrir Garita'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      expect(t.takeException(), isNull);
      await t.enterText(find.byType(TextField), 'No llegó el relevo');
      await t.tap(find.text('Guardar'));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/site_cover_open'] as Map?;
      expect(sent?['p_site'], 's1');
      expect(sent?['p_post'], 'p1', reason: 'se cubre el puesto de la alerta');
      expect(find.text('Cubrir Garita'), findsNothing, reason: 'guardó: la ventana se cierra');
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('si no se puede guardar, el motivo se lee encima de la ventana', (t) async {
    await tarjeta(t);
    const motivo = 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.';
    FakeSupabase.failures['rpc/site_cover_open'] = {'code': '22023', 'message': motivo};
    await t.tap(find.text('Puesto sin guarda'));
    await t.pumpAndSettle();
    await t.tap(find.text('Voy a cubrir'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'No llegó el relevo');
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(find.text('Cubrir Garita'), findsOneWidget, reason: 'no guardó: la ventana sigue abierta');
    expect(find.text(motivo).hitTestable(), findsOneWidget, reason: 'el motivo quedó tapado por la ventana');
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('la conversación de una alerta sin guarda también trae "Voy a cubrir"', (t) async {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'company_admin'},
      ],
      'alerts': [roja()],
    });
    addTearDown(FakeSupabase.answers.clear);
    t.view.physicalSize = const Size(360, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: const AlertChatPage(alertId: 'a1'),
    ));
    await settle(t);
    expect(find.widgetWithText(FilledButton, 'Voy a cubrir'), findsOneWidget);
    // No hay guarda a quien escribirle: no se ofrece el cuadro de texto.
    expect(find.byType(TextField), findsNothing);
    expect(t.takeException(), isNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('contactos de la alerta: "Cubrir turno" sale solo si el servidor dice que ese turno se puede cubrir', (t) async {
    Map<String, Object?> debia(String id, String name, bool? canCover) => {
          'id': id, 'name': name, 'phone': '55550000', 'shift_id': 't$id',
          // Los dos turnos ya empezaron: la hora del teléfono no decide nada.
          'starts_at': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String(), 'state': 'sin_llegada',
          if (canCover != null) 'can_cover': canCover,
        };
    FakeSupabase.answers['rpc/alert_contacts'] = {
      'cover': null,
      'guard': null,
      'due': [debia('1', 'Guarda Uno', true), debia('2', 'Guarda Dos', false)],
      'supervisors': <Object>[],
    };
    addTearDown(FakeSupabase.answers.clear);
    t.view.physicalSize = const Size(360, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: const Scaffold(body: SingleChildScrollView(child: ReliefContacts(alertId: 'a1', title: 'Puesto sin guarda', site: 'Casa'))),
    ));
    await settle(t);
    expect(find.text('Guarda Uno'), findsOneWidget);
    expect(find.text('Guarda Dos'), findsOneWidget);
    expect(find.text('Cubrir turno'), findsOneWidget, reason: 'solo junto al turno que el servidor acepta');
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });
}
