import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_nav.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';

void main() {
  Future<void> pumpBar(WidgetTester t,
      {required Size size,
      required ValueChanged<int> onTab,
      int tab = 0}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        extendBody: true,
        body: const SizedBox.expand(),
        bottomNavigationBar:
            GuardNavBar(tab: tab, onTab: onTab, inside: 3, docs: 1),
      ),
    ));
  }

  testWidgets('la barra del guarda muestra sus 5 opciones y cada una responde',
      (t) async {
    final taps = <int>[];
    await pumpBar(t, size: const Size(380, 800), onTab: taps.add);
    expect(t.takeException(), isNull); // sin desbordes
    for (final w in ['SOS', 'Dentro', 'Inicio', 'Bitácora', 'Supervisor']) {
      expect(find.text(w), findsOneWidget, reason: w);
    }
    expect(find.text('3'), findsOneWidget); // personas dentro
    expect(find.text('1'), findsOneWidget); // documentos pendientes
    await t.tap(find.text('Dentro'));
    await t.tap(find.text('Inicio'));
    await t.tap(find.text('Bitácora'));
    await t.tap(find.text('Supervisor'));
    expect(taps, [1, 0, 2, 3]);
  });

  testWidgets('la barra cabe en un teléfono angosto y con letra grande',
      (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpBar(t, size: const Size(320, 640), onTab: (_) {});
    expect(t.takeException(), isNull);
  });

  testWidgets('alertas: los tres niveles se muestran con su texto', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: const [
          GuardAlertBanner(
              level: GuardAlertLevel.red,
              icon: Icons.warning_rounded,
              title: 'Rojo'),
          GuardAlertBanner(
              level: GuardAlertLevel.orange,
              icon: Icons.schedule_rounded,
              title: 'Naranja',
              sub: 'Revisar hoy'),
          GuardAlertBanner(
              level: GuardAlertLevel.yellow,
              icon: Icons.info_rounded,
              title: 'Amarillo'),
        ]),
      ),
    ));
    expect(find.text('Rojo'), findsOneWidget);
    expect(find.text('Naranja'), findsOneWidget);
    expect(find.text('Amarillo'), findsOneWidget);
  });
}
