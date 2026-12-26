import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_nav.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';

void main() {
  testWidgets('sin control de visitas el guarda no ve la pestaña "Dentro"', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: GuardNavBar(tab: 0, onTab: (_) {}, visits: false))));
    expect(find.text('Dentro'), findsNothing);
    expect(find.text('Inicio'), findsOneWidget);
  });

  testWidgets('en pantalla ancha la barra de abajo queda centrada y no crece en alto', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: GuardNavBar(tab: 0, onTab: (_) {}))));
    expect(t.getSize(find.byType(AppNavBar)).height, lessThan(130));
    expect(t.getCenter(find.text('Inicio')).dx, inInclusiveRange(400, 880));
    expect(t.getTopLeft(find.text('Dentro')).dx, greaterThan(300));
  });
}
