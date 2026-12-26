import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/alert_timings_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _row(String kind, String title,
        {int o = 30, int r = 600, bool custom = false, bool enabled = true, String? note}) =>
    {
      'kind': kind,
      'title': title,
      'orange_s': o,
      'red_s': r,
      'def_orange': 30,
      'def_red': 600,
      'min_orange': 30,
      'max_orange': 3600,
      'min_red': 600,
      'max_red': 7200,
      'custom': custom,
      'enabled': enabled,
      'note': note,
      'min_gap': kind == 'outside' ? 180 : 300,
      'single': false,
      'updated_by_name': 'Administrador de Prueba',
    };

void main() {
  final rows = [
    _row('gps', 'Guarda sin ubicación'),
    _row('outside', 'Guarda fuera del puesto', o: 60, r: 420, custom: true),
    _row('silent', 'Sin señales del guarda', enabled: false, note: 'Túnel sin señal en el sótano del edificio', custom: true),
  ];
  // El plazo único: no se apaga y va de 6 a 60 min.
  final reopen = {
    ..._row('reopen', 'Si cierran la alerta y sigue el problema', o: 1800, r: 1800),
    'def_orange': 1800, 'def_red': 1800, 'min_orange': 360, 'max_orange': 3600, 'min_red': 360, 'max_red': 3600,
    'min_gap': 0, 'single': true,
  };
  // Lo que manda el servidor para "fuera del puesto": 6 y 10 de fábrica, 27 y 30 como máximo.
  final outside = {
    ..._row('outside', 'Guarda fuera del puesto', o: 360, r: 600),
    'def_orange': 360, 'def_red': 600, 'min_orange': 360, 'max_orange': 1620, 'min_red': 540, 'max_red': 1800,
  };
  rows.add(reopen);
  final history = [
    {
      'at': '2026-12-23T14:00:00Z',
      'kind': 'reopen',
      'title': 'Si cierran la alerta y sigue el problema',
      'old_orange_s': 1800,
      'old_red_s': 1800,
      'new_orange_s': 360,
      'new_red_s': 360,
      'old_enabled': true,
      'new_enabled': true,
      'actor_name': 'Administrador de Prueba Con Nombre Largo',
    },
    {
      'at': '2026-12-12T14:00:00Z',
      'kind': 'silent',
      'title': 'Sin señales del guarda',
      'old_orange_s': 600,
      'old_red_s': 1800,
      'new_orange_s': 600,
      'new_red_s': 1800,
      'old_enabled': true,
      'new_enabled': false,
      'note': 'Túnel sin señal en el sótano del edificio',
      'actor_name': 'Administrador de Prueba Con Nombre Largo',
    },
  ];

  testWidgets('Tiempos de alertas: sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SiteAlertTimingsCard(siteId: 's', testRows: rows, testHistory: history),
        ),
      ),
      label: 'Tiempos de alertas',
    );
  });

  testWidgets('Tiempos de alertas con un cambio sin guardar (Cancelar y Guardar en la fila)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SiteAlertTimingsCard(siteId: 's', testRows: rows, testHistory: history),
        ),
      ),
      label: 'Tiempos de alertas (cambio sin guardar)',
      afterPump: (t) async {
        await t.tap(find.textContaining('Tolerancia larga').first);
        await t.pump();
      },
    );
  });

  Future<void> open(WidgetTester tester, List<Map<String, dynamic>> r) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Scaffold(body: SingleChildScrollView(child: SiteAlertTimingsCard(siteId: 's', testRows: r, testHistory: history))),
    ));
    await tester.pump();
  }

  testWidgets('El plazo de la alerta cerrada es un solo tiempo, dice sus límites y no se apaga', (tester) async {
    await open(tester, [reopen]);
    expect(find.text('Vuelve a los'), findsOneWidget);
    expect(find.text('Naranja a los'), findsNothing);
    expect(find.text('Roja a los'), findsNothing);
    expect(find.text('Mínimo 6 minutos, máximo 60 minutos. No se puede apagar.'), findsOneWidget);
    expect(find.text('Normal: 30 minutos'), findsOneWidget);
    expect(find.text('Apagar esta alerta'), findsNothing);
    expect(find.textContaining('Tolerancia larga'), findsNothing);
    expect(find.text('Si cierran la alerta y sigue el problema: 30 minutos → 6 minutos'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    expect(find.text('5 minutos'), findsNothing);
    expect(find.text('90 minutos'), findsNothing);
    await tester.tap(find.text('6 minutos').last);
    await tester.pumpAndSettle();
    expect(find.text('Guardar'), findsOneWidget);
  });

  testWidgets('Fuera del puesto: 6 y 10 es válido y nada pasa de 30 min', (tester) async {
    await open(tester, [outside]);
    expect(find.text('Naranja: de 6 minutos a 27 minutos. Roja: de 9 minutos a 30 minutos.'), findsOneWidget);
    expect(find.textContaining('El rojo debe llegar'), findsNothing);
    await tester.tap(find.byType(DropdownButton<int>).first);
    await tester.pumpAndSettle();
    expect(find.text('30 minutos'), findsNothing);
    // La naranja a los 25 corre la roja sola a los 30: nunca queda una pareja que el servidor rechace.
    await tester.tap(find.text('25 minutos').last);
    await tester.pumpAndSettle();
    expect(find.text('30 minutos'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tolerancia larga (27 / 30 min)'));
    await tester.pumpAndSettle();
    expect(find.text('27 minutos'), findsOneWidget);
    expect(find.textContaining('El rojo debe llegar'), findsNothing);
  });
}
