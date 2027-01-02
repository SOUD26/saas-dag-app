import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/super/company_rules_card.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/widgets/company_code_line.dart';

import 'support/layout_check.dart';

void main() {
  testWidgets('Código de empresa en el inicio del admin y del supervisor: cabe a 360 y 1280 px', (tester) async {
    await checkLayout(tester, () => const CompanyCodeLine(code: 'K7Q2ZP', skipLoad: true), label: 'Código de empresa');
    expect(find.textContaining('K7Q2ZP', findRichText: true), findsOneWidget);
  });

  testWidgets('Sin código no se muestra nada', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: CompanyCodeLine(skipLoad: true))));
    expect(find.textContaining('Código de empresa', findRichText: true), findsNothing);
  });

  testWidgets('Reglas de la empresa (súper admin): cabe y muestra estado y alertas sin interruptor', (tester) async {
    const rules = CompanyRules(
      newEngine: true,
      strictStart: false,
      strictEnd: true,
      alwaysOn: ['Pánico', 'Puesto sin guarda', 'Sin señales'],
    );
    await checkLayout(tester, () => const CompanyRulesCard(companyId: 'x', testRules: rules), label: 'Reglas de la empresa');
    expect(find.text('Motor nuevo de alertas'), findsOneWidget);
    expect(find.text('Fin de turno estricto'), findsOneWidget);
    expect(find.textContaining('Siempre encendidas'), findsOneWidget);
    final sw = tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).map((s) => s.value).toList();
    expect(sw, [true, false, true]);
  });

  test('Hora del chat del guarda: hoy solo la hora, otro día con fecha', () {
    final now = DateTime(2026, 12, 18, 21, 15);
    final hoy = DateTime(2026, 12, 18, 9, 10);
    expect(fmtWhen(hoy, now: now), timeOf(hoy));
    expect(fmtWhen(DateTime(2026, 12, 15, 21, 2), now: now), contains('15/12'));
  });
}
