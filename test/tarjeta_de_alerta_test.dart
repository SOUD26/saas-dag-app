import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// La tarjeta de la alerta como la ven administración, supervisión y monitoreo (Isaac, 2026-12-22): el veredicto se
/// lee sin abrirla, un solo botón de ubicación, y nada que contradiga lo que pasó.
String t(int h, int m) => DateTime(2026, 12, 21, h, m).toUtc().toIso8601String();

Map<String, dynamic> back([Map<String, dynamic> more = const {}]) => {
      'kind': 'sin_senales', 'from': t(21, 51), 'to': t(22, 10), 'minutes': 19,
      'span': 'sin señal de 9:51 PM a 10:10 PM (19 min)', 'hold': false, 'state': 'revisar', 'mismatch': true,
      'partial': false, 'by_hand': true, 'repeat_days': 7,
      'guard': {'reason': 'sin_bateria', 'label': 'se quedó sin batería', 'note': null},
      'phone': {
        'reason': 'apagado_a_mano', 'label': 'apagado o reiniciado a mano', 'from': t(21, 52), 'to': t(22, 10),
        'battery': 64, 'model': 'Redmi 14C', 'android': '15', 'build': 901,
      },
      ...more,
    };

Map<String, dynamic> alert(Map<String, dynamic>? ret, [Map<String, dynamic> more = const {}]) => {
      'id': 'a1', 'site_id': 's1', 'guard_id': 'g1', 'source': 'presence', 'severity': 'orange',
      'title': 'Sin señales del guarda', 'detail': 'El guarda lleva 6 min sin dar señales.', 'created_at': t(21, 57),
      'case_state': 'escalated', 'case_no': 331, 'escalated_auto': true, 'escalated_at': t(22, 12),
      'sites': {'name': 'Casa'}, 'alert_motor_estado': 'nueva', 'alert_card': {'group': 'actuar_ya', 'color': 'rojo'}, 'alert_return_card': ret, 'reopen_count': 0, ...more,
    };

void main() {
  final opened = <String>[];

  setUpAll(FakeSupabase.start);
  setUp(() {
    opened.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (c) async {
      opened.add((c.arguments as Map)['url'] as String);
      return true;
    });
  });

  Future<void> openCard(WidgetTester tester, Map<String, dynamic> ret, Map<String, dynamic> row) async {
    FakeSupabase.answers
      ..clear()
      ..addAll({
        'alerts': [row],
        'rpc/alert_return_info': ret,
        'rpc/alert_guard_location': [
          {'phone': '55550000', 'guard_name': 'Guarda Uno', 'lat': 14.8, 'lng': -91.5, 'beat_at': t(22, 10), 'battery_pct': 64},
        ],
        'sites': [
          {'lat': 14.9, 'lng': -91.6},
        ],
      });
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: const AlertChatPage(alertId: 'a1'),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> closeCard(WidgetTester tester) => FakeSupabase.closeScreen(tester);

  testWidgets('El veredicto se lee en la lista, sin abrir la alerta', (tester) async {
    await checkLayout(tester, () => SiteAlertsCard(testRows: [alert(back())], includeEscalated: true), label: 'Lista');
    expect(find.textContaining('No coincide', findRichText: true), findsOneWidget);
    expect(find.textContaining('el guarda dijo "se quedó sin batería"', findRichText: true), findsOneWidget);
    expect(find.textContaining('apagado o reiniciado a mano (9:52 PM a 10:10 PM)', findRichText: true), findsOneWidget);
    expect(find.text('Sin señales del guarda · 19 min'), findsOneWidget);
    expect(find.textContaining('Nadie la atendió'), findsNothing);
  });

  testWidgets('Volvió sola sin respuesta: grupo gris, nunca "Todo atendido"', (tester) async {
    final wait = back({'hold': true, 'state': 'preguntando', 'mismatch': false, 'guard': null, 'ask_until': t(22, 20)});
    await checkLayout(tester,
        () => SiteAlertsCard(testRows: [alert(wait, {'alert_motor_estado': 'volvio_sola', 'alert_card': {'group': 'volvio_sola', 'color': 'gris'}, 'case_state': 'open'})]),
        label: 'Volvió sola');
    expect(find.textContaining('Volvió sola · falta la respuesta del guarda (1)'), findsOneWidget);
    expect(find.textContaining('Todo atendido'), findsNothing);
    expect(find.textContaining('Atendidas en 48 h'), findsNothing);
    expect(find.textContaining('por atender', skipOffstage: false), findsOneWidget); // "Nada por atender por usted, pero 1…"
  });

  testWidgets('Tarjeta abierta: veredicto antes del expediente, un solo botón Ubicación', (tester) async {
    await openCard(tester, back(), alert(back()));
    expect(find.text('No coincide'), findsOneWidget);
    expect(tester.getTopLeft(find.text('No coincide')).dy, lessThan(tester.getTopLeft(find.textContaining('Expediente #331')).dy));
    expect(tester.getTopLeft(find.text('No coincide')).dy, lessThan(tester.getTopLeft(find.textContaining('Llamar al guarda')).dy));
    expect(find.text('Ubicación'), findsOneWidget);
    expect(find.text('Google Maps'), findsNothing);
    expect(find.text('Waze'), findsNothing);
    expect(find.textContaining('Nadie la atendió'), findsNothing);

    // En Android el enlace geo: deja que la persona elija Maps, Waze o la que tenga.
    await tester.tap(find.text('Ubicación'));
    await tester.pump();
    expect(opened, ['geo:14.8,-91.5?q=14.8,-91.5']);
    await closeCard(tester);
  });

  testWidgets('Alerta cerrada: no dice "última del guarda hace N min" y lleva al sitio', (tester) async {
    await openCard(
        tester,
        back({'state': 'coincide', 'mismatch': false}),
        alert(null, {'case_state': 'closed', 'closed_role': 'system', 'case_outcome': 'justified', 'closed_at': t(22, 13), 'resolved_at': t(22, 13)}));
    expect(find.textContaining('ltima del guarda'), findsNothing);
    expect(find.textContaining('ltima ubicación del guarda'), findsNothing);
    expect(find.textContaining('Se cerró sola'), findsOneWidget);
    expect(find.textContaining('Justificada'), findsNothing);
    await tester.tap(find.text('Ubicación'));
    await tester.pump();
    expect(opened.single, startsWith('geo:14.9,-91.6'));
    await closeCard(tester);
  });

  testWidgets('En pausa: la tarjeta espera al guarda y no empuja a cerrar', (tester) async {
    final wait = back({'hold': true, 'state': 'preguntando', 'mismatch': false, 'guard': null, 'ask_until': t(22, 20)});
    await openCard(tester, wait, alert(wait, {'alert_motor_estado': 'volvio_sola', 'alert_card': {'group': 'volvio_sola', 'color': 'gris'}, 'case_state': 'open', 'case_no': null}));
    expect(find.text('Falta la respuesta del guarda'), findsOneWidget);
    expect(find.textContaining('Tiene hasta las 10:20 PM'), findsOneWidget);
    expect(find.text('Volvió sola'), findsOneWidget);
    expect(find.text('Cerrar el caso con resultado'), findsNothing);
    await closeCard(tester);
  });

  test('Ningún texto pide un grosor que la letra no trae', () {
    // InstrumentSans llega a 700: con w900 el sistema la engorda a la fuerza y la "i" parece "l" ("Expediente").
    // `lib/screens/condo` es del módulo Condominios: se corrige en su propio PR.
    final bad = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && !f.path.contains('/condo/') && f.readAsStringSync().contains('FontWeight.w900')) f.path,
    ];
    expect(bad, isEmpty);
  });
}
