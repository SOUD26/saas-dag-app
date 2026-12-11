import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/theme.dart';

// El tema pinta blancos los botones con borde: sobre rojo, un texto blanco sin fondo propio no se ve.
void main() {
  testWidgets('el botón Cerrar de Emergencia se lee', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showEmergencyCalls(context, queued: true),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Cerrar'), 300);
    final button = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Cerrar'));
    expect(button.style?.backgroundColor?.resolve({}), Colors.transparent);
    expect(button.style?.foregroundColor?.resolve({}), Colors.white);
  });
}