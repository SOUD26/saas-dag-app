import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/time_format_card.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/widgets/time_field.dart';

import 'support/layout_check.dart';

void main() {
  tearDown(() => Clock.setFromDb(null));

  test('por defecto se muestra en 12 horas', () {
    expect(Clock.use24h, isFalse);
    expect(timeOf(DateTime(2026, 12, 13, 15, 5)), '3:05 PM');
  });

  test('12 horas: medianoche, mediodía y la tarde', () {
    expect(Clock.hm(0, 0), '12:00 AM');
    expect(Clock.hm(0, 30), '12:30 AM');
    expect(Clock.hm(9, 7), '9:07 AM');
    expect(Clock.hm(12, 0), '12:00 PM');
    expect(Clock.hm(13, 0), '1:00 PM');
    expect(Clock.hm(23, 59), '11:59 PM');
  });

  test('24 horas: siempre dos dígitos', () {
    Clock.setFromDb('24h');
    expect(Clock.hm(0, 0), '00:00');
    expect(Clock.hm(9, 7), '09:07');
    expect(Clock.hm(15, 5), '15:05');
    expect(timeOf(DateTime(2026, 12, 13, 23, 59)), '23:59');
  });

  test('un valor desconocido de la base se trata como 12 horas', () {
    Clock.setFromDb('24h');
    Clock.setFromDb('cualquier cosa');
    expect(Clock.use24h, isFalse);
    Clock.setFromDb(null);
    expect(Clock.use24h, isFalse);
  });

  test('fecha con hora sigue el formato', () {
    final d = DateTime(2026, 12, 3, 18, 40);
    expect(fmtDayTime(d), '03/12 6:40 PM');
    expect(fmtFullDateTime(d), '03/12/2026 6:40 PM');
    Clock.setFromDb('24h');
    expect(fmtDayTime(d), '03/12 18:40');
    expect(fmtFullDateTime(d), '03/12/2026 18:40');
  });

  test('horas guardadas como texto se muestran en el formato y lo guardado no cambia', () {
    expect(fmtTimeText('07:00'), '7:00 AM');
    expect(fmtTimeText('18:30:00'), '6:30 PM');
    expect(fmtTimeText('lo que sea'), 'lo que sea');
    expect(fmtTimeText('25:00'), '25:00');
    expect(fmtTimeText(null), '');
    Clock.setFromDb('24h');
    expect(fmtTimeText('07:00'), '07:00');
    expect(Clock.store(7, 5), '07:05'); // lo que se guarda es siempre 24 h
    Clock.setFromDb('12h');
    expect(Clock.store(19, 5), '19:05');
  });

  testWidgets('el campo de hora muestra 12 h y guarda HH:mm', (tester) async {
    final c = TextEditingController(text: '19:05');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: TimeField(controller: c, label: 'Desde', onChanged: (_) {})),
    ));
    expect(find.text('7:05 PM'), findsOneWidget);
    expect(c.text, '19:05');
  });

  testWidgets('Formato de hora: sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
    for (final f in ['12h', '24h']) {
      await checkLayout(tester, () => TimeFormatCard(companyId: 'x', initialFormat: f), label: 'Formato de hora $f');
    }
  });
}
