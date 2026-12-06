import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/widgets/time_field.dart';

void main() {
  test('la hora se guarda como HH:mm de 24 h', () {
    expect(TimeField.format(const TimeOfDay(hour: 7, minute: 0)), '07:00');
    expect(TimeField.format(const TimeOfDay(hour: 19, minute: 5)), '19:05');
  });

  testWidgets('tocar el campo abre el reloj y deja la hora elegida', (tester) async {
    final c = TextEditingController(text: '07:00');
    String? got;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: TimeField(controller: c, label: 'Desde', onChanged: (v) => got = v)),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(got, '07:00');
    expect(c.text, '07:00');
  });
}
