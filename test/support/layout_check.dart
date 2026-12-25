import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Revisión de diseño para pantallas nuevas (regla de CLAUDE.md "Texto en filas").
/// Pinta [build] en ancho de teléfono (360) y de escritorio (1280) y falla si:
///  - Flutter reporta un desborde (franja amarilla y negra), o
///  - algún texto quedó más angosto que su palabra más larga (se parte letra por letra).
/// Uso: await checkLayout(tester, (ctx) => MiPantalla(...), label: 'Mi pantalla');
Future<void> checkLayout(
  WidgetTester tester,
  Widget Function() build, {
  required String label,
  Future<void> Function(WidgetTester tester)? afterPump,
  List<Size> sizes = const [Size(360, 800), Size(1280, 800)],
}) async {
  for (final size in sizes) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // En las pruebas Flutter usa la fuente Ahem, donde cada letra mide el doble que en pantalla real:
    // se reduce el texto a la mitad para que el ancho se parezca al del teléfono.
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.55)),
        child: child!,
      ),
      home: Scaffold(body: SingleChildScrollView(child: build())),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    if (afterPump != null) await afterPump(tester);
    final err = tester.takeException();
    expect(err, isNull, reason: '$label a ${size.width.toInt()} px: $err');
    final broken = narrowTexts(tester);
    expect(broken, isEmpty, reason: '$label a ${size.width.toInt()} px: texto partido en pedazos menores a una palabra: $broken');
  }
}

/// Textos cuyo ancho real es menor que su palabra más larga.
List<String> narrowTexts(WidgetTester tester) {
  final out = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize) {
      final text = o.text.toPlainText();
      final longest = o.getMinIntrinsicWidth(double.infinity);
      // Un ícono es una sola letra de su fuente (aunque ocupe dos posiciones): no se parte.
      if (text.trim().runes.length > 1 && o.size.width + 0.5 < longest) {
        out.add('«${text.replaceAll('\n', ' ')}» (${o.size.width.toStringAsFixed(0)} px de ${longest.toStringAsFixed(0)})');
      }
    }
    o.visitChildren(visit);
  }

  visit(tester.binding.renderViews.first);
  return out;
}
