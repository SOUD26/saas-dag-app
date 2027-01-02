import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/push/native_alarm.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// C11: administrador y supervisor oyen los cuatro sonidos en su teléfono, sin crear ninguna alerta.
void main() {
  setUpAll(FakeSupabase.start);

  final calls = <MethodCall>[];
  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (c) async {
      calls.add(c);
      return true;
    });
  });

  Future<void> choose(WidgetTester t, String label) async {
    await t.tap(find.byTooltip('Probar los sonidos'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(label));
    await t.tap(find.text(label));
    await t.pump(const Duration(milliseconds: 400));
  }

  testWidgets('C11: ofrece los cuatro, avisa que son 10 segundos y suena el que se eligió, sin tocar la base', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: TestAlarmButton())));
    FakeSupabase.sent.clear();
    for (final (label, method, sev) in [
      ('Aviso corto', 'testSound', ''),
      ('Naranja', 'testSound', 'orange'),
      ('Roja', 'testSound', 'red'),
      ('Pánico', 'testAlarm', null),
    ]) {
      calls.clear();
      await choose(t, label);
      expect(find.textContaining('$label: sonará en 10 segundos'), findsOneWidget);
      expect(calls, isEmpty, reason: 'da tiempo de bloquear el teléfono');
      await t.pump(const Duration(seconds: 10));
      expect(calls.single.method, method);
      expect((calls.single.arguments as Map?)?['sev'], sev);
      await t.pumpAndSettle();
    }
    expect(FakeSupabase.sent, isEmpty);
  });

  testWidgets('C11: cancelar no suena, y la ventana dice que es una prueba y qué puede callar una roja', (t) async {
    await checkLayout(t, () => const TestAlarmButton(), label: 'Probar los sonidos', afterPump: (t) async {
      await t.tap(find.byTooltip('Probar los sonidos'));
      await t.pumpAndSettle();
      expect(find.textContaining('Dirá "PRUEBA"'), findsOneWidget);
      expect(find.textContaining('sube sola el volumen de «Alarma»'), findsOneWidget);
      expect(find.textContaining('En una llamada vibra y suena al colgar'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
    });
    await t.pump(const Duration(seconds: 11));
    expect(calls, isEmpty);
  });
}
