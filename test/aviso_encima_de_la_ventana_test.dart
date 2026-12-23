import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_ui.dart' show toast;
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/layout_check.dart';

/// Un aviso corto (`toast`) se lee siempre: sale por encima de la ventana o la hoja que esté abierta.
/// Falla que lo originó (22 dic, punto 7): "Voy a cubrir" no guardaba y el motivo quedaba escondido detrás de la ventana;
/// solo asomaba "Es…". El aviso era un SnackBar, que se dibuja en la pantalla de abajo.
void main() {
  const largo = 'Este turno ya terminó. Vuelva a tocar "Voy a cubrir": se cubre el puesto, que es lo que está sin guarda.';

  Widget app(Widget home) => MaterialApp(
        theme: buildTheme(),
        builder: (_, child) => TopLayer(child: child!),
        home: home,
      );

  // Una pantalla con un botón que abre una ventana alta; dentro, "Guardar" avisa de un error sin cerrarla.
  Widget pantalla({bool hoja = false}) => Scaffold(
        body: Builder(
          builder: (c) => Center(
            child: TextButton(
              child: const Text('abrir'),
              onPressed: () {
                Widget cuerpo(BuildContext ctx) => Column(mainAxisSize: MainAxisSize.min, children: [
                      const SizedBox(height: 600, child: Text('Motivo, hora de llegada y quién cubre')),
                      FilledButton(onPressed: () => toast(ctx, largo), child: const Text('Guardar')),
                    ]);
                if (hoja) {
                  showModalBottomSheet<void>(context: c, isScrollControlled: true, builder: (ctx) => SafeArea(child: cuerpo(ctx)));
                } else {
                  showDialog<void>(context: c, builder: (ctx) => AlertDialog(content: SingleChildScrollView(child: cuerpo(ctx))));
                }
              },
            ),
          ),
        ),
      );

  // Deja terminar la entrada o la salida del aviso (150 ms) sin mover el reloj que lo quita.
  Future<void> asienta(WidgetTester t) async {
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
  }

  Future<void> tamano(WidgetTester t, Size s) async {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  for (final hoja in [false, true]) {
    for (final size in const [Size(360, 800), Size(1280, 800)]) {
      testWidgets('el aviso se lee encima de ${hoja ? 'una hoja' : 'una ventana'} abierta, a ${size.width.toInt()} px', (t) async {
        await tamano(t, size);
        await t.pumpWidget(app(pantalla(hoja: hoja)));
        await t.tap(find.text('abrir'));
        await t.pumpAndSettle();
        await t.tap(find.text('Guardar'));
        await asienta(t);

        // No basta con que exista: tiene que estar arriba de todo, donde un toque le llega a él y no a la ventana.
        expect(find.text(largo).hitTestable(), findsOneWidget, reason: 'el aviso quedó tapado por la ventana');
        expect(narrowTexts(t), isEmpty);
        expect(t.takeException(), isNull);
        // La ventana sigue abierta: el aviso no la cierra.
        expect(find.text('Guardar'), findsOneWidget);

        // Se quita solo.
        await t.pump(const Duration(seconds: 11));
        await asienta(t);
        expect(find.text(largo), findsNothing);
      });
    }
  }

  testWidgets('un aviso nuevo reemplaza al anterior, y tocarlo lo quita', (t) async {
    await tamano(t, const Size(360, 800));
    await t.pumpWidget(app(Scaffold(
      body: Builder(
        builder: (c) => Column(children: [
          TextButton(onPressed: () => toast(c, 'Primero'), child: const Text('uno')),
          TextButton(onPressed: () => toast(c, 'Segundo'), child: const Text('dos')),
        ]),
      ),
    )));
    await t.tap(find.text('uno'));
    await asienta(t);
    expect(find.text('Primero'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.tap(find.text('dos'));
    await asienta(t);
    expect(find.text('Primero'), findsNothing);
    expect(find.text('Segundo'), findsOneWidget);
    // El primero vencía ahora: no se lleva al segundo, que acaba de salir.
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Segundo'), findsOneWidget);
    await t.tap(find.text('Segundo'));
    await asienta(t);
    expect(find.text('Segundo'), findsNothing);
  });

  testWidgets('sin aviso no estorba: los botones de la pantalla responden', (t) async {
    await tamano(t, const Size(360, 800));
    var toques = 0;
    await t.pumpWidget(app(Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: TextButton(onPressed: () => toques++, child: const Text('abajo'))),
    )));
    await t.tap(find.text('abajo'));
    expect(toques, 1);
  });

  testWidgets('la alarma de pánico va por encima del aviso', (t) async {
    await tamano(t, const Size(360, 800));
    final dueno = Object();
    TopLayer.attach(dueno, (_) => const Material(color: Colors.red, child: SizedBox.expand(child: Center(child: Text('PÁNICO')))));
    addTearDown(() => TopLayer.detach(dueno));
    await t.pumpWidget(app(Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => toast(c, 'Guardado'), child: const Text('x'))))));
    toast(t.element(find.byType(Scaffold)), 'Guardado');
    await asienta(t);
    expect(find.text('PÁNICO').hitTestable(), findsOneWidget);
    expect(find.text('Guardado').hitTestable(), findsNothing);
    TopLayer.detach(dueno);
    await t.pump(const Duration(seconds: 11));
    await asienta(t);
  });
}
