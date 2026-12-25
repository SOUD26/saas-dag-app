import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/vista/ejemplo.dart';

/// C32: todo lo de los datos de ejemplo es inventado, y se nota.
void main() {
  double km(double lat, double lng) {
    final n = (lat - kCentroEjemplo.lat) * 111.32;
    final e = (lng - kCentroEjemplo.lng) * 111.32 * cos(lat * pi / 180);
    return sqrt(n * n + e * e);
  }

  test('C32 nombres con "Ejemplo", teléfonos 0000 0000 y todo cerca del centro inventado', () async {
    final v = EjemploVista(ahora: () => DateTime(2026, 12, 25, 15));
    final t = await v.tablero();
    final todo = <Object?>[await v.quien(), await v.empresas(), t.sites, await v.lugares(null)];
    final puntos = <String>{};
    for (final s in t.sites) {
      final id = '${s['id']}';
      final p = await v.puntos(id);
      puntos.addAll([for (final x in p) '${x['name']}']);
      todo.addAll([await v.reportes(id), await v.relevos(id), await v.lecturas(id), p]);
    }

    var nombres = 0, coordenadas = 0;
    void mirar(Object? o, String clave) {
      if (o is List) {
        for (final x in o) {
          mirar(x, clave);
        }
        return;
      }
      if (o is Map) {
        if (o['lat'] != null) {
          coordenadas++;
          expect(km(o['lat'] as double, o['lng'] as double), lessThan(5));
        }
        return o.forEach((k, x) => mirar(x, '$k'));
      }
      if (o is! String) return;
      if (const {'name', 'full_name', 'covered_by', 'for_name'}.contains(clave) && !puntos.contains(o)) {
        nombres++;
        expect(o, contains('Ejemplo'));
      }
      if (clave == 'address') expect(o.toLowerCase(), contains('ejemplo'));
      if (clave.contains('phone')) expect(o, '0000 0000');
      if (DateTime.tryParse(o) == null) {
        expect(RegExp(r'\d{4}').allMatches(o).every((m) => m.group(0) == '0000'), isTrue, reason: 'parece un teléfono: $o');
      }
    }

    mirar(jsonDecode(jsonEncode(todo)), '');
    expect(t.sites, hasLength(greaterThan(5)));
    expect(nombres, greaterThan(15));
    expect(coordenadas, greaterThan(10));
  });
}
