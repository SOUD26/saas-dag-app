import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/vista/vista_borrador.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';

/// Lo que se lleva cambiado en un recorrido, y cómo se junta con lo que cambió otra persona (docs/disenos/vista-editar-recorridos.md).
void main() {
  PuntoEditado p(String id, {String? nombre, String? puesto = 'garita', bool activo = true, bool confirmado = false, String? revisar, double lat = 14.6}) =>
      PuntoEditado(id: id, nombre: nombre ?? 'Punto $id', puestoId: puesto, activo: activo, codigo: 'codigo-$id', lat: lat, lng: -90.5, confirmado: confirmado, instrucciones: revisar);
  Borrador de(List<PuntoEditado> l, {bool porPuesto = true}) => Borrador(l, vivos: const {'garita', 'patio'}, porPuesto: porPuesto);
  List<String> ids(Iterable<PuntoEditado> l) => [for (final x in l) x.id];
  List<String> nombres(Iterable<PuntoEditado> l) => [for (final x in l) x.nombre];

  group('C125 el borrador', () {
    test('agregar: al final de su puesto, con nombre libre, nuevo y sin código', () {
      final b = de([p('a', nombre: 'Punto 2'), p('b'), p('c', puesto: 'patio')]);
      final n = b.agregar('garita', (14.7, -90.6))!;
      expect(ids(b.activos), ['a', 'b', n.id, 'c']);
      expect((n.nombre, n.nuevo, n.codigo, n.confirmado, n.lat, n.lng), ('Punto 3', true, null, false, 14.7, -90.6));
      expect(b.cambios, 1);
      expect(b.agregar('patio', (14.7, -90.6))!.nombre, 'Punto 2');
    });

    test('mover quita la confirmación y conserva el código; renombrar y ordenar no la tocan', () {
      final b = de([p('a', confirmado: true), p('b', confirmado: true)]);
      b.mover('a', (14.61, -90.51));
      expect((b.punto('a')!.confirmado, b.punto('a')!.movido, b.punto('a')!.codigo), (false, true, 'codigo-a'));
      b
        ..renombrar('b', 'Cisterna')
        ..pasar('b', -1, 'garita');
      expect((b.punto('b')!.confirmado, b.punto('b')!.movido, b.cambios), (true, false, 2));
      expect(nombres(b.de('garita')), ['Cisterna', 'Punto a']);
    });

    test('ordenar solo mueve dentro del recorrido de su puesto, y no se sale de la lista', () {
      final b = de([p('a'), p('x', puesto: 'patio'), p('b')]);
      b.pasar('a', 1, 'garita');
      expect([ids(b.de('garita')), ids(b.de('patio'))], [['b', 'a'], ['x']]);
      b.pasar('a', 1, 'garita');
      expect(ids(b.de('garita')), ['b', 'a']);
      b.pasar('a', -1, 'garita');
      expect([ids(b.activos), b.cambios], [['a', 'x', 'b'], 0], reason: 'volver a como estaba no es un cambio');
    });

    test('quitar y deshacer: vuelve a su lugar; uno nuevo solo desaparece', () {
      final b = de([p('a'), p('b'), p('c')]);
      b.quitar('b');
      expect([ids(b.de('garita')), ids(b.quitadosDe('garita')), b.ultimoQuitado?.id, b.cambios], [['a', 'c'], ['b'], 'b', 1]);
      b.deshacer();
      expect([ids(b.de('garita')), b.ultimoQuitado, b.cambios], [['a', 'b', 'c'], null, 0]);
      final n = b.agregar('garita', (14.7, -90.6))!;
      b.quitar(n.id);
      expect([b.quitadosDe('garita'), b.cambios, ids(b.envio)], [isEmpty, 0, ['a', 'b', 'c']]);
      b.deshacer();
      expect(ids(b.de('garita')), ['a', 'b', 'c', n.id]);
    });

    test('volver a poner: al final, con el mismo código; el de un puesto cerrado queda como de todo el sitio', () {
      final b = de([p('a', activo: false), p('b'), p('z', puesto: 'cerrado', activo: false)]);
      expect([ids(b.quitadosDe('garita')), ids(b.quitadosDe(null))], [['a'], ['z']]);
      expect((b.volverAPoner('a'), b.volverAPoner('z')), (true, true));
      expect([ids(b.de('garita')), ids(b.de(null)), b.punto('a')!.codigo, b.punto('z')!.puestoId], [['b', 'a'], ['z'], 'codigo-a', null]);
    });

    test('60 es el tope: ni agregar ni volver a poner; quitando uno, cabe otro', () {
      final b = de([for (var i = 0; i < 60; i++) p('$i'), p('viejo', activo: false)]);
      expect((b.lleno, b.agregar('garita', (14.7, -90.6)), b.volverAPoner('viejo')), (true, null, false));
      b.quitar('0');
      expect(b.agregar('garita', (14.7, -90.6)), isNotNull);
    });

    test('se manda la lista entera en su orden y los que se quitaron; los que ya estaban quitados, no', () {
      final b = de([p('a'), p('b'), p('viejo', activo: false), p('c', puesto: 'patio')]);
      b
        ..pasar('b', -1, 'garita')
        ..quitar('c');
      expect([for (final x in b.envio) (x.id, x.activo)], [('b', true), ('a', true), ('c', false)]);
    });

    test('el lugar viaja solo en los nuevos y los movidos, y las instrucciones como estaban', () async {
      final b = de([p('a', revisar: 'La chapa'), p('b')]);
      b
        ..mover('b', (14.61, -90.51))
        ..renombrar('a', 'Cisterna');
      final n = b.agregar('garita', (14.7, -90.6))!, f = _Fuente();
      await VistaDatos(f).guardarPuntos('s', b.envio, 'm1');
      expect(f.marca, 'm1');
      expect(f.puntos, [
        {'id': 'a', 'name': 'Cisterna', 'instructions': 'La chapa', 'post_id': 'garita', 'active': true},
        {'id': 'b', 'name': 'Punto b', 'instructions': null, 'post_id': 'garita', 'active': true, 'map_lat': 14.61, 'map_lng': -90.51},
        {'id': n.id, 'name': 'Punto 3', 'instructions': null, 'post_id': 'garita', 'active': true, 'map_lat': 14.7, 'map_lng': -90.6},
      ]);
    });

    test('un nombre de menos de 2 letras se encuentra, salvo en uno quitado', () {
      final b = de([p('a'), p('b')])..renombrar('b', ' x ');
      expect(b.sinNombre?.id, 'b');
      expect((b..quitar('b')).sinNombre, isNull);
    });

    test('con una sola ronda por sitio, el recorrido es de todos', () => expect(ids(de([p('a'), p('c', puesto: 'patio')], porPuesto: false).de(null)), ['a', 'c']));
  });

  group('C126 lo mío sobre lo que cambió otra persona', () {
    ({Borrador borrador, List<String> perdidos}) sobre(Borrador b, List<PuntoEditado> ahora) => b.sobre(ahora, vivos: const {'garita', 'patio'});

    test('ella renombra y mueve, yo cambio lo que se revisa: quedan las tres cosas', () {
      final b = de([p('a', confirmado: true)])..instruir('a', 'La bomba');
      final r = sobre(b, [p('a', nombre: 'Cisterna', lat: 14.65)]);
      final a = r.borrador.punto('a')!;
      expect((a.nombre, a.lat, a.instrucciones, a.movido, a.confirmado), ('Cisterna', 14.65, 'La bomba', false, false));
      expect([r.perdidos, r.borrador.cambios], [isEmpty, 1]);
    });

    test('las dos movieron el mismo: vale lo mío', () {
      final r = sobre(de([p('a')])..mover('a', (14.7, -90.6)), [p('a', lat: 14.65)]);
      expect((r.borrador.punto('a')!.lat, r.borrador.punto('a')!.movido), (14.7, true));
    });

    test('las dos agregaron: quedan los dos, el mío al final de su puesto', () {
      final b = de([p('a'), p('c', puesto: 'patio')]);
      final n = b.agregar('garita', (14.7, -90.6))!;
      expect(ids(sobre(b, [p('a'), p('suyo'), p('c', puesto: 'patio')]).borrador.activos), ['a', 'suyo', n.id, 'c']);
    });

    test('ella quitó el que yo cambié: se dice, y no vuelve; si no lo toqué, no se dice nada', () {
      final b = de([p('a', nombre: 'Cisterna'), p('b')])..instruir('a', 'La bomba');
      final r = sobre(b, [p('a', nombre: 'Cisterna', activo: false), p('b', activo: false)]);
      expect([r.perdidos, r.borrador.activos], [['Cisterna'], isEmpty]);
    });

    test('yo quité uno que ella renombró: sigue quitado', () {
      final r = sobre(de([p('a'), p('b')])..quitar('a'), [p('a', nombre: 'Cisterna'), p('b')]);
      expect([ids(r.borrador.activos), r.perdidos], [['b'], isEmpty]);
    });

    test('el orden: el mío si lo cambié, el suyo si no', () {
      final leido = [p('a'), p('b'), p('c')], suyo = [p('c'), p('a'), p('b'), p('d')];
      expect(ids(sobre(de(leido)..pasar('b', -1, 'garita'), suyo).borrador.activos), ['b', 'a', 'c', 'd']);
      expect(ids(sobre(de(leido)..renombrar('b', 'Cisterna'), suyo).borrador.activos), ['c', 'a', 'b', 'd']);
    });

    test('se perdió la respuesta de mi envío y ella guardó después: lo mío no entra dos veces, y lo que cambié luego sigue', () {
      final b = de([p('a')]);
      final n = b.agregar('garita', (14.7, -90.6))!;
      b.mandar();
      b.renombrar(n.id, 'Cisterna');
      final guardado = PuntoEditado(id: n.id, nombre: n.nombre, puestoId: 'garita', codigo: 'puesto-por-la-base', lat: 14.7, lng: -90.6);
      expect(b.esLoMandado([p('a'), guardado]), isTrue);
      expect(b.esLoMandado([p('a'), guardado, p('suyo')]), isFalse);
      final r = sobre(b, [p('a', nombre: 'Portón'), guardado, p('suyo')]).borrador;
      expect(nombres(r.activos), ['Portón', 'Cisterna', 'Punto suyo']);
      expect((r.punto(n.id)!.codigo, r.punto(n.id)!.movido, r.cambios), ('puesto-por-la-base', false, 1));
    });

    test('se perdió la respuesta y después quité el que había agregado: si entró, se quita', () {
      final b = de([p('a')]);
      final n = b.agregar('garita', (14.7, -90.6))!;
      b
        ..mandar()
        ..quitar(n.id);
      final r = sobre(b, [p('a'), PuntoEditado(id: n.id, nombre: n.nombre, puestoId: 'garita', lat: 14.7, lng: -90.6)]).borrador;
      expect([ids(r.activos), [for (final x in r.envio) (x.id, x.activo)]], [['a'], [('a', true), (n.id, false)]]);
    });

    test('entró sin respuesta y después dejé todo como estaba: sigue habiendo qué guardar, y al leer lo que entró vuelve a lo mío', () {
      final leido = [p('a'), p('b'), p('c', activo: false)];
      final b = de(leido)
        ..renombrar('a', 'Cisterna')
        ..instruir('a', 'La bomba')
        ..pasar('b', -1, 'garita')
        ..volverAPoner('c');
      expect((b.dudoso, b.porGuardar), (false, true));
      b
        ..mandar()
        ..renombrar('a', 'Punto a')
        ..instruir('a', '')
        ..pasar('b', 1, 'garita')
        ..quitar('c');
      expect((b.cambios, b.dudoso, b.porGuardar), (0, true, true));
      final entro = [p('b'), p('a', nombre: 'Cisterna', revisar: 'La bomba'), p('c')];
      expect(b.esLoMandado(entro), isTrue);
      final r = sobre(b, entro).borrador;
      expect([for (final x in r.envio) (x.id, x.nombre, x.instrucciones, x.activo)], [('a', 'Punto a', null, true), ('b', 'Punto b', null, true), ('c', 'Punto c', null, false)]);
      expect((r.dudoso, r.porGuardar), (false, true));
      // Si no entró, no hay nada de lo mío que poner.
      final nada = sobre(b, leido).borrador;
      expect((nada.cambios, nada.dudoso, nada.porGuardar), (0, false, false));
    });

    test('quité uno, entró sin respuesta, y lo volví a poner: vuelve', () {
      final b = de([p('a'), p('b')])
        ..quitar('a')
        ..mandar()
        ..deshacer();
      expect((b.cambios, b.porGuardar), (0, true));
      expect(ids(sobre(b, [p('b'), p('a', activo: false)]).borrador.activos), unorderedEquals(['a', 'b']));
    });

    test('no haber mandado nada no es haber mandado una lista vacía', () {
      final b = de([p('a')]);
      expect(b.esLoMandado(const []), isFalse);
      b
        ..quitar('a')
        ..mandar();
      expect([b.esLoMandado([p('a', activo: false)]), b.esLoMandado([p('a')])], [true, false]);
    });

    test('es lo mandado solo si dice lo mismo: nombre, qué revisar, puesto y lugar', () {
      final b = de([p('a')])
        ..renombrar('a', 'Cisterna')
        ..mandar();
      expect(b.esLoMandado([p('a', nombre: 'Cisterna')]), isTrue);
      expect([
        b.esLoMandado([p('a')]),
        b.esLoMandado([p('a', nombre: 'Cisterna', revisar: 'La bomba')]),
        b.esLoMandado([p('a', nombre: 'Cisterna', puesto: 'patio')]),
        b.esLoMandado([p('a', nombre: 'Cisterna', lat: 14.65)]),
      ], [false, false, false, false]);
    });

    test('la base dijo que no: ese envío no cuenta, pero uno anterior sin respuesta sigue en duda', () {
      final b = de([p('a')])
        ..renombrar('a', 'Cisterna')
        ..mandar();
      b
        ..renombrar('a', 'Tanque')
        ..mandar()
        ..rechazado();
      expect([b.dudoso, b.esLoMandado([p('a', nombre: 'Cisterna')]), b.esLoMandado([p('a', nombre: 'Tanque')])], [true, true, false]);
      b.rechazado();
      expect(b.dudoso, isFalse);
    });

    test('mi punto era de un puesto que ella cerró: queda como de todo el sitio', () {
      final b = de([p('a')]);
      final n = b.agregar('patio', (14.7, -90.6))!;
      expect(b.sobre([p('a')], vivos: const {'garita'}).borrador.punto(n.id)!.puestoId, isNull);
    });
  });

  test('C127 de metros a coordenada y de vuelta da el mismo lugar, a menos de 10 cm', () {
    final s = SitioVista(const {'id': 's', 'name': 'Los Pinos'}, lugar: const {'lat': 14.6, 'lng': -90.5, 'radius_m': 100}), alcanza = alcance(s);
    for (final (este, sur) in [(0.0, 0.0), (alcanza / 2, -alcanza / 3), (-alcanza * .8, alcanza * .8)]) {
      final (lat, lng) = enElMundo(s, este, sur);
      final (x, y) = enMaqueta(s, PuntoVista(id: 'p', nombre: 'P', lat: lat, lng: lng, puestoId: null))!;
      expect([x, y], [closeTo(este, .1), closeTo(sur, .1)]);
    }
  });
}

class _Fuente implements FuenteVista {
  List<Map<String, dynamic>>? puntos;
  String? marca;
  @override
  Future<void> guardarPuntos(String sitio, List<Map<String, dynamic>> puntos, String marca) async {
    this.puntos = puntos;
    this.marca = marca;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
