import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_ui.dart';

/// Regresión (2026-12-19): seis tarjetas del panel llevaban la misma llave (solo la empresa). Al recargar el
/// panel y aparecer o quitarse una tarjeta de arriba, Flutter las confundía y una quedaba sin dibujar:
/// "Null check operator used on a null value" + "RenderBox was not laid out" en la lista de fallos.
class _Card extends StatefulWidget {
  const _Card(this.name, {super.key});
  final String name;
  @override
  State<_Card> createState() => _CardState();
}

int _starts = 0; // cuántas veces una tarjeta arrancó de cero (cada arranque = vuelve a pedir sus datos)

class _CardState extends State<_Card> {
  @override
  void initState() {
    super.initState();
    _starts++;
  }

  @override
  Widget build(BuildContext context) => SizedBox(height: 60, child: Text(widget.name));
}

Widget _panel(bool withGaps, Key Function(String) key) => MaterialApp(
      home: Scaffold(
        body: ListView(children: [
          const Text('Estado y ajustes'),
          if (withGaps) const Text('Fichas incompletas'),
          _Card('Escalado', key: key('escalado')),
          _Card('Formato de hora', key: key('formato-hora')),
          _Card('Teléfonos', key: key('telefonos')),
        ]),
      ),
    );

void main() {
  test('cardKey: distinta por tarjeta, igual para la misma tarjeta y empresa', () {
    expect(cardKey('escalado', 'e1'), cardKey('escalado', String.fromCharCodes('e1'.codeUnits)));
    expect(cardKey('escalado', 'e1'), isNot(cardKey('telefonos', 'e1')));
    expect(cardKey('escalado', 'e1'), isNot(cardKey('escalado', 'e2')));
    expect(cardKey('escalado', null), isNot(cardKey('telefonos', null))); // súper admin sin empresa elegida
  });

  test('duplicateKeys encuentra las repetidas', () {
    const k = ValueKey('e1');
    expect(duplicateKeys(const [Text('a', key: k), Text('b'), Text('c', key: k)]), [k]);
    expect(duplicateKeys([Text('a', key: cardKey('a', 'e1')), Text('b', key: cardKey('b', 'e1'))]), isEmpty);
  });

  testWidgets('AdminPage rechaza tarjetas con la misma llave', (t) async {
    const k = ValueKey('e1');
    expect(() => AdminPage(onRefresh: () async {}, children: const [Text('a', key: k), Text('b', key: k)]),
        throwsAssertionError);
  });

  testWidgets('con cardKey la lista aguanta que aparezca y se quite una tarjeta arriba', (t) async {
    Key k(String name) => cardKey(name, 'e1');
    await t.pumpWidget(_panel(false, k));
    await t.pumpWidget(_panel(true, k));
    await t.pumpWidget(_panel(false, k));
    expect(t.takeException(), isNull);
    expect(find.text('Escalado'), findsOneWidget);
    expect(find.text('Teléfonos'), findsOneWidget);
  });

  // El panel se redibuja con cada aviso de alertas (cada pocos segundos). Con llaves repetidas, cada redibujo
  // reiniciaba las tarjetas (medido: 3 arranques pasaban a 6 en 5 redibujos) y cada una volvía a pedir sus datos:
  // por eso Monitoreo, Formato de hora y Teléfonos "se recargaban todo el tiempo" y la página se trababa.
  testWidgets('las tarjetas no arrancan de cero cuando el panel se redibuja', (t) async {
    Key k(String name) => cardKey(name, 'e1');
    _starts = 0;
    await t.pumpWidget(_panel(false, k));
    expect(_starts, 3);
    for (var i = 0; i < 5; i++) {
      await t.pumpWidget(_panel(i.isEven, k));
      await t.pump();
    }
    expect(t.takeException(), isNull);
    expect(_starts, 3);
  });
}
