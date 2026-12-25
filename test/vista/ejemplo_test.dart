import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/vista/ejemplo.dart';

/// C32: el ejemplo trae los nombres del diseño que Isaac aprobó, todos inventados. La lista está escrita a mano: el repositorio
/// es público, y un nombre que no esté aquí hay que mirarlo antes de agregarlo.
const _sitios = {'Villas del Encino', 'Residencial Los Pinos', 'Bodega Norte', 'Torre Sol', 'Colegio Monte Alto', 'Plaza La Ceiba'};
const _guardas = {
  'Iván', 'Sofía', 'Marvin', 'Delmy', 'Pedro', 'Juan', 'Mario', 'Carlos', 'Rosa', 'Elena', 'Hugo', 'Walter', 'Nery', 'Wilson', 'Ingrid', //
};

void main() {
  test('C32 los sitios y los guardas son los inventados del diseño, sin apellidos, teléfonos ni documentos', () async {
    final v = EjemploVista(ahora: () => DateTime(2026, 12, 25, 15));
    final t = await v.tablero();
    expect({for (final s in t.sites) s['name']}, _sitios);
    final deTurno = [for (final s in t.sites) for (final g in s['on_duty'] as List) g as Map];
    expect({for (final g in deTurno) g['name']}, _guardas);
    expect({for (final g in deTurno) ((g['duty'] as Map)['relief'] as Map)['name']}, everyElement(matches(RegExp(r'^\p{L}+$', unicode: true))));
    final m = v.muestra!;
    expect(m.sitios.keys.toSet(), {for (final s in t.sites) s['id']});
    expect(m.personas.keys.toSet(), {for (final g in deTurno) g['guard_id']});
    final todo = jsonEncode([await v.quien(), await v.empresas(), t.sites]);
    expect(RegExp(r'phone|dpi|email', caseSensitive: false).hasMatch(todo), isFalse);
  });

  test('C32 ni el ejemplo ni las maquetas llevan coordenadas de un lugar verdadero', () async {
    final v = EjemploVista(ahora: () => DateTime(2026, 12, 25, 15));
    for (final l in await v.lugares(null)) {
      expect((l['lat'], l['lng']), (kCentroEjemplo.lat, kCentroEjemplo.lng));
    }
    final coordenada = RegExp(r'\b1[3-7]\.\d{3,}|-(8|9)\d\.\d{3,}');
    expect(coordenada.hasMatch(File('vista_web/maquetas.js').readAsStringSync()), isFalse);
  });
}
