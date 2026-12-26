import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// La vista de prueba vive aparte: la app de siempre no la conoce, y un solo archivo suyo conoce al servidor.
void main() {
  Iterable<File> dart(String carpeta) =>
      Directory(carpeta).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));

  test('C7 nadie fuera de la vista la importa', () {
    final mal = [
      for (final f in dart('lib'))
        if (!f.path.startsWith('lib/vista/') && f.path != 'lib/main_vista.dart')
          if (RegExp(r'''import\s+['"][^'"]*(vista/|main_vista)''').hasMatch(f.readAsStringSync())) f.path,
    ];
    expect(mal, isEmpty);
  });

  test('C8 solo vista_datos.dart consulta al servidor y nombra sus campos', () {
    final datos = File('lib/vista/vista_datos.dart').readAsStringSync();
    // Los campos son las claves con las que vista_datos.dart lee una respuesta: f['lat'], 'full_name': …
    final campos = {
      for (final m in RegExp(r"""\['([a-z_0-9]+)'\]|'([a-z_0-9]+)':""").allMatches(datos)) m.group(1) ?? m.group(2)!,
    };
    expect(campos, containsAll(['on_duty', 'punctuality', 'going', 'inside_site', 'lat']));
    for (final f in dart('lib/vista')) {
      final t = f.readAsStringSync();
      expect(t.contains('cover_name'), isFalse, reason: '${f.path} nombra cover_name');
      if (f.path.endsWith('vista_datos.dart')) continue; // el código del QR lo da `patrol_editor`, y solo a quien puede editar
      expect(RegExp(r'''['", (]code['",)]''').hasMatch(t), isFalse, reason: '${f.path} nombra el código del QR');
      expect(RegExp(r'supabase\s*\.(from|rpc|auth|storage|functions|channel)|\.rpc\(|supabase_flutter').hasMatch(t), isFalse, reason: '${f.path} habla con el servidor');
      // vista_mapa.dart le escribe al mapa con sus propias palabras (lat, lng): ahí no se lee ninguna respuesta.
      // vista_modelo.dart lee el dibujo del sitio, que también tiene 'puntos': los del recorrido, no los de `site_rounds`.
      final suyos = f.path.endsWith('vista_modelo.dart') ? const {'puntos'} : const <String>{};
      final lee = [for (final c in campos.difference(suyos)) if (RegExp("\\['$c'\\]").hasMatch(t)) c];
      expect(lee, isEmpty, reason: '${f.path} lee campos del servidor');
    }
  });
}
