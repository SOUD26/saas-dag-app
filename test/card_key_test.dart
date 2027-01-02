import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regresión: las tarjetas del panel no deben reiniciarse (volver a "cargando") cuando el panel
/// recarga y el id de la empresa llega como otro objeto String con el mismo texto.
class _Probe extends StatefulWidget {
  const _Probe({super.key});
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int built = 0;
  @override
  void initState() {
    super.initState();
    built++;
  }

  @override
  Widget build(BuildContext context) => Text('creada $built');
}

Widget _host(Key key) => MaterialApp(home: _Probe(key: key));

void main() {
  testWidgets('ValueKey mantiene el estado aunque el String sea otro objeto', (t) async {
    final a = String.fromCharCodes('empresa-1'.codeUnits);
    final b = String.fromCharCodes('empresa-1'.codeUnits);
    expect(identical(a, b), isFalse);
    await t.pumpWidget(_host(ValueKey(a)));
    final s1 = t.state<_ProbeState>(find.byType(_Probe));
    await t.pumpWidget(_host(ValueKey(b)));
    expect(identical(s1, t.state<_ProbeState>(find.byType(_Probe))), isTrue);
  });

  testWidgets('ObjectKey sí reinicia (el fallo que veía Isaac)', (t) async {
    final a = String.fromCharCodes('empresa-1'.codeUnits);
    final b = String.fromCharCodes('empresa-1'.codeUnits);
    await t.pumpWidget(_host(ObjectKey(a)));
    final s1 = t.state<_ProbeState>(find.byType(_Probe));
    await t.pumpWidget(_host(ObjectKey(b)));
    expect(identical(s1, t.state<_ProbeState>(find.byType(_Probe))), isFalse);
  });
}
