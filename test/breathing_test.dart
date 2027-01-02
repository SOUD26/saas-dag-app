import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/widgets/breathing.dart';

void main() {
  test('los pasos de la respiración cubren una vuelta', () {
    final base = DateTime.fromMillisecondsSinceEpoch(0);
    expect(breathStep(base), 0);
    expect(breathStep(base.add(kBreathPeriod ~/ 2)), kBreathSteps ~/ 2);
    expect(breathStep(base.add(kBreathPeriod - const Duration(milliseconds: 1))), kBreathSteps - 1);
    expect(breathValueOfStep(0), closeTo(0, 1e-9));
    expect(breathValueOfStep(kBreathSteps ~/ 2), closeTo(1, 1e-9));
  });

  test(
      'la respiración va de 0 a 1 y vuelve, igual para todos en el mismo instante',
      () {
    final base = DateTime.fromMillisecondsSinceEpoch(0);
    expect(breathValue(base), closeTo(0, 1e-9));
    expect(breathValue(base.add(kBreathPeriod ~/ 2)), closeTo(1, 1e-9));
    expect(breathValue(base.add(kBreathPeriod)), closeTo(0, 1e-9));
    for (var ms = 0; ms < kBreathPeriod.inMilliseconds; ms += 97) {
      final x = breathValue(base.add(Duration(milliseconds: ms)));
      expect(x, inInclusiveRange(0, 1));
    }
    // Dos widgets que preguntan al mismo tiempo reciben el mismo valor.
    final t = DateTime.fromMillisecondsSinceEpoch(1234567);
    expect(breathValue(t), breathValue(t));
  });

  testWidgets('una alerta roja anima y se recorta en el borde de la tarjeta',
      (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Center(
        child: SizedBox(
            width: 200,
            height: 80,
            child: BreathingSurface(child: ColoredBox(color: Colors.red))),
      ),
    ));
    // Respira con un reloj de pocos pasos, NO con un cuadro nuevo por refresco de pantalla (congelaba la web).
    expect(t.binding.transientCallbackCount, 0);
    await t.pump(const Duration(milliseconds: 700));
    expect(t.takeException(), isNull);
    // El recorte existe: nada se pinta fuera de la tarjeta.
    expect(
        find.descendant(
            of: find.byType(BreathingSurface),
            matching: find.byType(ClipRRect)),
        findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('sin alerta no hay animación', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Center(
          child: BreathingSurface(
              active: false, child: SizedBox(width: 50, height: 50))),
    ));
    expect(t.hasRunningAnimations, isFalse);
    expect(find.byType(ClipRRect), findsNothing);
  });

  testWidgets('con "reducir movimiento" la alerta se queda quieta', (t) async {
    await t.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: MaterialApp(
        home: Center(child: BreathingDot()),
      ),
    ));
    expect(t.hasRunningAnimations, isFalse);
    expect(find.byType(BreathingDot), findsOneWidget);
  });

  testWidgets('el punto respira con un resplandor pequeño', (t) async {
    await t.pumpWidget(const MaterialApp(home: Center(child: BreathingDot())));
    await t.pump(const Duration(milliseconds: 1200));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
