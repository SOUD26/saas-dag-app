import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// M17: el repositorio es público. Los únicos sitios con forma, nombre y gente que puede haber aquí son inventados, y esta lista
/// está escrita a mano: un nombre que no esté hay que mirarlo antes de agregarlo.
const _sitios = {'Villas del Encino', 'Bodega Norte'};
const _guardas = {'Hugo', 'Noemí', 'Óscar', 'Delia', 'Abner', 'Berta', 'Karla', 'Raúl', 'Saúl', 'Rufino'};

void main() {
  final modelos = File('e2e/vista-modelos.js').readAsStringSync();

  test('M17 los modelos de prueba son de los sitios inventados, con gente inventada', () {
    List<String> comillas(String t) => [for (final m in RegExp("'([^']+)'").allMatches(t)) m[1]!];
    final nombres = comillas(RegExp(r'nombres = \[(.*?)\]').firstMatch(modelos)![1]!);
    expect(nombres.toSet(), _sitios);
    final gente = RegExp(r'gente = \[\[(.*?)\]\]').firstMatch(modelos)![1]!.split('], [').map(comillas);
    expect({for (final g in gente) ...g.skip(1)}, _guardas);
  });

  test('M17 ningún modelo trae latitud ni longitud, y no hay otro modelo en el repositorio', () {
    final coordenada = RegExp(r'\b1[3-7]\.\d{3,}|-(8|9)\d\.\d{3,}');
    for (final f in ['e2e/vista-modelos.js', 'test/vista/modelos.dart', 'vista_web/modelo.js', 'vista_web/mapa.js', 'lib/vista/vista_modelo.dart']) {
      expect(coordenada.hasMatch(File(f).readAsStringSync()), isFalse, reason: f);
    }
    final conModelo = [
      for (final d in ['e2e', 'lib', 'vista_web', 'test', 'supabase', 'docs', 'ci'])
        for (final f in Directory(d).listSync(recursive: true).whereType<File>())
          if (RegExp(r'\.(js|mjs|json|dart|sql|py|md|sh)$').hasMatch(f.path) && RegExp(r'''['"]?limites['"]?\s*:\s*\[\s*-?\d''').hasMatch(f.readAsStringSync())) f.path,
    ]..sort();
    expect(conModelo, ['e2e/vista-modelos.js', 'test/vista/modelos.dart']);
  });

  test('M1 no queda ningún ejemplo en lo que se publica', () {
    for (final f in [...Directory('lib/vista').listSync(), ...Directory('vista_web').listSync()].whereType<File>()) {
      if (!RegExp(r'\.(js|dart|css|html)$').hasMatch(f.path)) continue;
      expect(f.readAsStringSync(), isNot(matches(RegExp(r'datos de ejemplo|esEjemplo|verEjemplo'))), reason: f.path);
    }
  });
}
