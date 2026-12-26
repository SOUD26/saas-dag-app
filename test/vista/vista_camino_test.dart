import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/vista/vista_camino.dart';
import 'package:saas_dag_app/vista/vista_modelo.dart';

import 'modelos.dart';

/// C128 y C127 (con giro): por dónde va la línea del recorrido. El modelo inventado tiene una calle de este a oeste, una casa y una nave.
void main() {
  ModeloSitio modelo([void Function(Map<String, dynamic> m)? cambia]) {
    final m = modeloInventado();
    cambia?.call(m);
    return ModeloSitio.leer(m, demo: true)!;
  }

  /// En metros del modelo, que es como se lee mejor.
  List<Lugar> va(ModeloSitio m, Lugar a, Lugar b) => [for (final q in Caminos.de(m).entre(m.plano.aPin(a), m.plano.aPin(b))) m.plano.dePin(q)];
  Matcher en(Lugar q) => isA<Lugar>().having((x) => x.$1, 'x', closeTo(q.$1, .01)).having((x) => x.$2, 'z', closeTo(q.$2, .01));

  test('C127 con el modelo girado, ida y vuelta da el mismo lugar', () {
    final p = modelo().plano;
    expect(p.giro, isNot(0));
    for (final q in const [(0.0, 0.0), (-35.0, 12.0), (40.0, -20.0)]) {
      expect(p.dePin(p.aPin(q)), en(q));
    }
  });

  test('C128 va por la calle, y al mover un punto cambia', () {
    final m = modelo(), c = va(m, (-30, 8), (30, -4));
    expect([c.first, c.last], [en((-30, 8)), en((30, -4))]);
    expect(c.length, greaterThan(3));
    for (final q in c.sublist(1, c.length - 1)) {
      expect(q.$2, closeTo(0, .01), reason: 'fuera de la calle: $q');
    }
    expect(c[1], en((-30, 0)), reason: 'entra a la calle de frente, sin ir y volver');
    expect(va(m, (-10, 8), (30, -4))[1], en((-10, 0)));
  });

  test('C128 dos calles que se cruzan se siguen; dos que no se tocan, recto', () {
    final cruz = modelo((m) => m['calles'] = [
          [6, [[-40, 0], [40, 0]]],
          [6, [[0, -28], [0, 28]]],
        ]);
    final c = va(cruz, (-40, 0), (0, 28));
    expect(c.every((q) => q.$1.abs() < 8 || q.$2.abs() < .01), isTrue, reason: '$c');
    expect(Caminos.metros(c), closeTo(68, 6));
    final sueltas = modelo((m) => m['calles'] = [
          [6, [[-40, 0], [-20, 0]]],
          [6, [[20, 0], [40, 0]]],
        ]);
    expect(va(sueltas, (-40, 2), (40, 2)), hasLength(2));
  });

  test('C128 sin calles rodea los edificios, y si nada estorba va recto', () {
    final m = modelo((m) => m['calles'] = []), c = va(m, (-20, -25), (-20, -2));
    expect(c.length, greaterThan(2));
    // La casa va de -26 a -14 y de -19.5 a -10.5.
    for (var i = 1; i < c.length; i++) {
      for (var t = 0.0; t <= 1; t += .02) {
        final x = c[i - 1].$1 + (c[i].$1 - c[i - 1].$1) * t, z = c[i - 1].$2 + (c[i].$2 - c[i - 1].$2) * t;
        expect(x > -26 && x < -14 && z > -19.5 && z < -10.5, isFalse, reason: 'pasa por dentro de la casa en ($x, $z)');
      }
    }
    expect(va(m, (-40, 10), (0, 10)), hasLength(2));
  });

  test('C128 sin modelo, recta', () => expect(Caminos.de(null).entre((0, 0), (30, 40)), [(0, 0), (30, 40)]));

  test('cuánto se camina', () {
    final c = Caminos.de(null);
    expect(c.texto(const [], 0), '0 puntos');
    expect(c.texto(const [(0, 0)], 1), '1 punto');
    expect(c.texto(const [(0, 0), (30, 40)], 3), '3 puntos, 50 m, unos 1 min caminando');
    expect(c.texto(const [(0, 0), (0, 1200)], 2), '2 puntos, 1.2 km, unos 18 min caminando');
  });
}
