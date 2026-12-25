import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/vista/vista_modelo.dart';

import 'modelos.dart';

/// M4: `ModeloSitio.leer` es quien decide si un modelo sirve. Entero, o nada.
void main() {
  FallaModelo? falla(Object? crudo) {
    try {
      ModeloSitio.leer(crudo, demo: true);
      return null;
    } on ModeloMalo catch (e) {
      return e.falla;
    }
  }

  test('M4 un sitio sin modelo no es una falla', () => expect(ModeloSitio.leer(null, demo: true), isNull));

  test('M4 un modelo entero se lee igual después de pasar por la base, y a la escena no le llega lo de muestra', () {
    final m = ModeloSitio.leer(jsonDecode(jsonEncode(modeloInventado())), demo: true)!;
    expect(m.puestos, {'Garita', 'Ronda'});
    expect([for (final x in m.marcas) (x.tipo, x.nombre)], [(TipoMarca.ambas, 'Portón'), (TipoMarca.camara, 'Cámara patio')]);
    expect((m.camaraDe('Garita'), m.camaraDe('Ronda')), ('Cámara patio', null));
    expect(m.recorridos['Ronda']!.texto, '2 puntos, 80 m, unos 2 min caminando');
    expect(m.muestra!.puestos['Ronda']!.aviso!.corto, 'Fuera del puesto, 7 min (de muestra)');
    expect(m.escena, isNot(anyOf(contains('muestra'), contains('Rosa'), contains('Fuera del puesto'))));
  });

  // Qué se cambia del modelo inventado, y lo que se dice.
  final malos = <String, (void Function(Map<String, dynamic> m), FallaModelo)>{
    'otra versión': ((m) => m['version'] = 2, FallaModelo.incompleto),
    'sin suelo': ((m) => m.remove('suelo'), FallaModelo.incompleto),
    'sin cómo se mira': ((m) => m.remove('vista'), FallaModelo.incompleto),
    'una medida en letras': ((m) => m['casas'] = [['a', 0, 1, 1, 0]], FallaModelo.incompleto),
    'una medida de cero': ((m) => m['casas'] = [[0, 0, 0, 1, 0]], FallaModelo.incompleto),
    'una pieza a la que le falta un dato': ((m) => m['casas'] = [[0, 0, 1, 1]], FallaModelo.incompleto),
    'algo a más de 2 km del pin': ((m) => m['casas'] = [[2100, 0, 5, 5, 0]], FallaModelo.incompleto),
    'un material que no existe': ((m) => (m['suelo'] as List).first['material'] = 'oro', FallaModelo.incompleto),
    'una clase de marca que no existe': ((m) => (m['marcas'] as List).first['tipo'] = 'ventana', FallaModelo.incompleto),
    'una marca sin nombre': ((m) => (m['marcas'] as List).first['nombre'] = ' ', FallaModelo.incompleto),
    'una cámara sin alcance': ((m) => (m['marcas'] as List).last.remove('alcance'), FallaModelo.incompleto),
    'dice que no tiene cámaras y trae una': ((m) => m['camaras'] = 'no tiene', FallaModelo.incompleto),
    'una nave con la punta más baja que los hombros': ((m) => (m['naves'] as List).first['punta'] = 5, FallaModelo.incompleto),
    'límites al revés': ((m) => (m['vista'] as Map)['limites'] = [90, -90, -60, 60], FallaModelo.incompleto),
    'un color que no es color': ((m) => ((m['muestra'] as Map)['puestos'] as Map)['Garita']['color'] = 'red', FallaModelo.incompleto),
    'piezas de más': ((m) => m['casas'] = [for (var i = 0; i <= kTopePiezas; i++) [0, 0, 1, 1, 0]], FallaModelo.grande),
    'pesa de más': ((m) => m['sobra'] = 'x' * kTopeBytes, FallaModelo.grande),
  };
  malos.forEach((nombre, caso) {
    test('M4 $nombre: no se dibuja a medias', () {
      final m = modeloInventado();
      caso.$1(m);
      expect(falla(m), caso.$2);
    });
  });
  test('M9 lo de muestra no trae ninguna hora que pueda no haber llegado: solo hace cuántos minutos, y nunca menos de cero', () {
    expect(jsonEncode(modeloInventado()['muestra']), isNot(matches(RegExp(r'\d{1,2}:\d{2}|\d{4}-\d{2}'))));
    final m = modeloInventado();
    ((((m['muestra'] as Map)['puestos'] as Map)['Ronda'] as Map)['aviso'] as Map)['minutos'] = -1;
    expect(falla(m), FallaModelo.incompleto);
  });
  test('M4 algo que no es un modelo', () {
    for (final x in ['texto', 5, [], <String, Object>{}]) {
      expect(falla(x), FallaModelo.incompleto, reason: '$x');
    }
  });

  test('M4 cada falla dice algo distinto, y qué se ve mientras', () {
    expect({for (final f in FallaModelo.values) f.texto}, hasLength(FallaModelo.values.length));
  });
}
