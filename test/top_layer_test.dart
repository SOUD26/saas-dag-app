import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

void main() {
  testWidgets('la capa queda encima de una pantalla abierta y se quita sola', (t) async {
    final nav = GlobalKey<NavigatorState>();
    var show = false;
    final owner = Object();
    TopLayer.attach(owner, (_) => show ? const Material(child: Center(child: Text('PÁNICO'))) : const SizedBox.shrink());

    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      builder: (_, child) => TopLayer(child: child!),
      home: const Scaffold(body: Text('inicio')),
    ));
    var taps = 0;
    nav.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(body: Center(child: TextButton(onPressed: () => taps++, child: const Text('caso abierto')))),
    ));
    await t.pumpAndSettle();

    // Sin alarma no estorba: el botón de la pantalla responde.
    await t.tap(find.text('caso abierto'));
    expect(taps, 1);

    show = true;
    TopLayer.changed();
    await t.pump();
    expect(find.text('PÁNICO').hitTestable(), findsOneWidget);
    expect(find.text('caso abierto').hitTestable(), findsNothing);

    TopLayer.detach(owner);
    await t.pumpAndSettle();
    expect(find.text('PÁNICO'), findsNothing);
  });
}