import 'dart:async';

// ignore: depend_on_referenced_packages, viene con flutter_test
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';

import 'apoyo.dart';

/// Lo que la vista cuenta es lo que contesta el servidor, sin sumarle ni quitarle.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
  });

  final hoy = DateTime.now();
  final tres = DateTime(hoy.year, hoy.month, hoy.day, 15, 5);
  Map<String, dynamic> guarda(String id, String nombre, String puesto) => Respuesta.guarda(id, nombre, puesto, tres);

  Future<VistaEstado> entrar() async {
    final e = VistaEstado(servidor: Nube.servidor);
    addTearDown(e.dispose);
    await e.verStaging();
    await e.entrar('persona@prueba.local', 'x');
    return e;
  }

  Set<String> enMapa(VistaEstado e) => {for (final s in datosDelMapa(e)['sitios'] as List) '${(s as Map)['id']}'};

  test('C9 color y palabra son los de SiteLevels', () async {
    final casos = [
      Respuesta.sitio('ok', 'A', deTurno: [guarda('g', 'Ana', 'Garita')]),
      Respuesta.sitio('roja', 'B', deTurno: [guarda('g', 'Ana', 'Garita')], alertas: 1, rojas: 1),
      Respuesta.sitio('vacio', 'C'),
      Respuesta.sitio('falta', 'D', llegada: Respuesta.llegada('missing', 'Ana', tres)),
      Respuesta.sitio('camino', 'E', llegada: Respuesta.llegada('covered_way', 'Ana', tres)),
      Respuesta.sitio('amarillo', 'F', deTurno: [guarda('g', 'Ana', 'Garita')], alertas: 1),
      Respuesta.sitio('sin', 'G', puestos: 0),
    ];
    contestar(sitios: casos);
    final e = await entrar();
    final base = {for (final s in (await loadSiteBoard()).sites) '${s['id']}': s};
    expect(e.sitios, hasLength(casos.length));
    for (final s in e.sitios) {
      final n = SiteLevels.of(base[s.id]!);
      expect(s.nivel, n);
      expect(s.palabra, SiteLevels.word(n));
      expect(s.detalle, SiteLevels.label(base[s.id]!, n));
      expect((s.color, s.fondo), (SiteLevels.colors(n).$1, SiteLevels.colors(n).$2));
    }
    expect(e.sitios.map((s) => s.nivel).toSet(), hasLength(4));
  });

  test('C11 dos puestos y dos guardas: los dos, cada uno en su puesto', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', puestos: 2, deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Ronda')])]);
    final s = (await entrar()).sitios.single;
    expect({for (final g in s.guardas) g.nombre: g.puesto}, {'Ana': 'Garita', 'Beto': 'Ronda'});
  });

  test('C12 dos en camino y uno tarde: los dos, y ninguno cuenta como presente', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', llegada: Respuesta.llegada('covered_way', 'Uno', tres))]);
    Nube.respuestas['rpc/relief_status'] = [
      Respuesta.relevos('Garita', [Respuesta.va('Uno', tres, tarde: true), Respuesta.va('Dos', tres)]),
    ];
    final e = await entrar();
    await e.elegir('s');
    expect({for (final v in e.ficha.enCamino) v.nombre: v.tarde}, {'Uno': true, 'Dos': false});
    expect(e.ficha.enCamino.map((v) => v.puesto).toSet(), {'Garita'});
    expect(e.sitio!.guardas, isEmpty);
    expect(e.sitio!.cubre, isNull);
  });

  test('C13 a quien le dijeron "Ya no vaya" no aparece', () async {
    contestar(sitios: [
      Respuesta.sitio('s', 'Sitio', llegada: {...Respuesta.llegada('covered_way', 'Titular', tres), 'covered_by': 'Dos'}),
    ]);
    Nube.respuestas['rpc/relief_status'] = [Respuesta.relevos('Garita', [Respuesta.va('Tres', tres)])];
    final e = await entrar();
    await e.elegir('s');
    expect(e.ficha.enCamino.map((v) => v.nombre), ['Tres']);
    expect([e.sitio!.cubre, e.sitio!.detalle, e.sitio!.llegada, datosDelMapa(e)].join(), isNot(contains('Dos')));
  });

  test('C14 sin nombre del servidor no se inventa uno; monitoreo ni lo pide', () async {
    final sitio = Respuesta.sitio('s', 'Sitio', llegada: Respuesta.llegada('covered_way', 'Titular', tres));
    contestar(sitios: [sitio]);
    var e = await entrar();
    await e.elegir('s');
    expect(e.ficha.enCamino, isEmpty);
    expect(e.sitio!.detalle, contains('Alguien va en camino a cubrir'));
    expect(Nube.veces('rpc/relief_status'), 1);

    await e.salir();
    Nube.pedidas.clear();
    contestar(rol: 'monitoreo', sitios: [sitio]);
    await e.entrar('monitoreo@prueba.local', 'x');
    await e.elegir('s');
    expect(e.sitio!.detalle, contains('Alguien va en camino a cubrir'));
    expect(Nube.pedidas, contains('rpc/site_guard_presence'));
    for (final r in ['rpc/relief_status', 'patrol_points', 'patrol_scans']) {
      expect(Nube.veces(r), 0, reason: r);
    }
  });

  test('C15 quien cubre y ya llegó: su nombre y desde cuándo', () async {
    contestar(sitios: [
      Respuesta.sitio('s', 'Sitio',
          deTurno: [guarda('a', 'Ana', 'Garita')], llegada: Respuesta.llegada('covered', 'Titular', tres, cubre: 'Ana', cubreDesde: tres)),
    ]);
    final s = (await entrar()).sitios.single;
    expect('Cubre ${s.cubre} desde ${fmtWhen(s.cubreDesde!)}', 'Cubre Ana desde 3:05 PM');
    expect(s.detalle, isNot(contains('en camino')));
  });

  test('C17 los reportes se leen en pasado y con hora, y no ponen un punto en el mapa', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Ronda')])]);
    final viejo = DateTime.now().subtract(const Duration(hours: 9));
    Nube.respuestas['rpc/site_guard_presence'] = [
      Respuesta.reporte('a', viejo, dentro: true, metros: 12),
      Respuesta.reporte('b', tres),
    ];
    final e = await entrar();
    await e.elegir('s');
    expect(e.ficha.reportes['a']!.texto, 'Último reporte ${fmtWhen(viejo)}: dentro del sitio, a 12 m del centro.');
    expect(e.ficha.reportes['b']!.texto, 'Último reporte 3:05 PM: sin ubicación.');
    expect(e.ficha.reportes['c'], isNull);
    expect(ReporteVista.sinReporte, 'Sin reportes en las últimas 24 horas.');
    final m = datosDelMapa(e);
    expect([m['puntos'], m['lecturas']], [isEmpty, isEmpty]);
  });

  test('C22 supervisor que cubre monitoreo: solo los sitios que le da supervisor_overview', () async {
    contestar(rol: 'supervisor', sitios: [
      Respuesta.sitio('mio', 'Mío')
    ], lugares: [
      for (final id in ['mio', 'otro1', 'otro2']) Respuesta.lugar(id, 'e1', 14.6, -90.5),
    ]);
    final e = await entrar();
    expect(e.sitios.map((s) => s.id), ['mio']);
    expect(enMapa(e), {'mio'});
  });

  test('C23 súper admin cambia de empresa: nada de la anterior, ni una respuesta tardía', () async {
    final uno = Respuesta.empresa('e1', 'Uno', horas: '24h'), dos = Respuesta.empresa('e2', 'Dos');
    contestar(rol: 'super_admin', sitios: [
      Respuesta.sitio('s1', 'De Uno'),
      Respuesta.sitio('s2', 'De Dos'),
    ]);
    Nube.respuestas['companies'] = [uno, dos];
    final lugares = [Respuesta.lugar('s1', 'e1', 14.6, -90.5), Respuesta.lugar('s2', 'e2', 14.6, -90.5)];
    Nube.respuestas['sites'] = lugares;
    final e = await entrar();
    expect((e.sitios.map((s) => s.id).join(), Clock.use24h), ('s1', true));

    // La vuelta de Uno se queda esperando y contesta después de cambiar a Dos.
    final tarde = Completer<Object?>();
    Nube.respuestas['rpc/supervisor_overview'] = (_) => tarde.future;
    final vieja = e.cargar();
    await pumpEventQueue(); // que la petición vieja salga antes de cambiar la respuesta
    contestar(rol: 'super_admin', sitios: [Respuesta.sitio('s2', 'De Dos')]);
    Nube.respuestas['sites'] = lugares;
    final antes = Nube.veces('rpc/supervisor_overview');
    final nueva = e.elegirEmpresa(e.empresas.last);
    expect((e.sitios.length, e.elegido, Clock.use24h), (0, null, false));
    await nueva;
    expect(Nube.veces('rpc/supervisor_overview'), greaterThan(antes));
    tarde.complete([Respuesta.sitio('s1', 'De Uno')]);
    await vieja;
    expect(e.sitios.map((s) => s.id), ['s2']);
    expect(enMapa(e), {'s2'});
  });

  test('C24 sale y entra otra cuenta: nada de la primera, ni una respuesta tardía', () async {
    contestar(sitios: [Respuesta.sitio('s1', 'Primera')]);
    final e = await entrar();
    await e.elegir('s1');
    final tarde = Completer<Object?>();
    Nube.respuestas['rpc/supervisor_overview'] = (_) => tarde.future;
    final vieja = e.cargar();
    await pumpEventQueue(); // que la petición vieja salga antes de cambiar la respuesta
    await e.salir();
    expect((e.paso, e.mensaje, e.sitios.length, e.quien, e.elegido), (PasoVista.entrar, null, 0, null, null));
    contestar(rol: 'supervisor', sitios: [Respuesta.sitio('s2', 'Segunda')]);
    await e.entrar('otra@prueba.local', 'x');
    tarde.complete([Respuesta.sitio('s1', 'Primera')]);
    await vieja;
    expect(e.sitios.map((s) => s.id), ['s2']);
    expect(e.elegido, isNull);
  });

  test('C25 una consulta que no contesta se corta a los 25 s, y mientras siga no sale otra vuelta', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    final e = await entrar();
    expect(e.sitios, hasLength(1));
    Nube.respuestas['rpc/supervisor_overview'] = (_) => Completer<Object?>().future;
    Nube.pedidas.clear();
    fakeAsync((reloj) {
      unawaited(e.cargar());
      reloj.flushMicrotasks();
      unawaited(e.cargar());
      reloj.elapse(const Duration(seconds: 24));
      expect(Nube.veces('rpc/supervisor_overview'), 1);
      expect(e.carga.failed, isFalse);
      reloj.elapse(const Duration(seconds: 2));
      expect(e.carga.failed, isTrue);
      expect(e.sitios, hasLength(1));
      expect(e.sitios.single.nivel, isNot(SiteLevel.ok));
      unawaited(e.cargar());
      reloj.elapse(const Duration(seconds: 1));
      expect(Nube.veces('rpc/supervisor_overview'), 2);
      reloj.elapse(const Duration(seconds: 26));
    });
  });

  test('C31 sin coordenadas: su maqueta va vacía y dice por qué; que la lectura fallara es otra cosa', () async {
    contestar(sitios: [
      Respuesta.sitio('con', 'Con'),
      Respuesta.sitio('sin', 'Sin'),
    ], lugares: [
      Respuesta.lugar('con', 'e1', 14.6, -90.5),
      Respuesta.lugar('sin', 'e1', null, null),
    ]);
    final e = await entrar();
    expect(e.sitios.map((s) => s.id).toSet(), {'con', 'sin'});
    Map sitio(String id) => (datosDelMapa(e)['sitios'] as List).cast<Map>().singleWhere((s) => s['id'] == id);
    expect(sitio('con'), allOf(containsPair('lat', 14.6), isNot(contains('nota'))));
    expect(sitio('sin'), allOf(isNot(contains('lat')), containsPair('nota', 'Este sitio no tiene ubicación guardada, por eso su maqueta está vacía.')));
    Nube.caidas.add('sites');
    await e.cargar();
    if (!e.sitios.any((s) => s.id == 'con' && s.enMapa)) {
      expect(sitio('con')['nota'], 'No se pudo leer la ubicación de este sitio.');
    }
    expect(sitio('sin')['nota'], 'No se pudo leer la ubicación de este sitio.');
  });

  test('C34 del ejemplo a staging y al revés: nada de lo anterior, y el ejemplo no pide nada', () async {
    contestar(sitios: [Respuesta.sitio('real', 'De staging')]);
    final e = await entrar();
    final tarde = Completer<Object?>();
    Nube.respuestas['rpc/supervisor_overview'] = (_) => tarde.future;
    final vieja = e.cargar();
    await pumpEventQueue(); // que la petición vieja salga antes de cambiar la respuesta
    Nube.pedidas.clear();
    await e.verEjemplo();
    await e.elegir('pinos');
    tarde.complete([Respuesta.sitio('real', 'De staging')]);
    await vieja;
    expect(e.esEjemplo, isTrue);
    expect(e.sitios.map((s) => s.nombre), isNot(contains('De staging')));
    expect(enMapa(e), isNot(contains('real')));
    expect(Nube.pedidas, isEmpty);

    contestar(sitios: [Respuesta.sitio('real', 'De staging')]);
    final vuelta = e.verStaging();
    expect((e.sitios.length, e.elegido, e.ficha.puntos.length), (0, null, 0));
    await vuelta;
    expect(e.esEjemplo, isFalse);
    expect(e.sitios.map((s) => s.id), ['real']);
    // C46: ninguna maqueta, marca ni dato inventado sobrevive al cambio.
    expect((e.muestra, e.marca, e.ciegos), (null, null, false));
    expect('${datosDelMapa(e)}', isNot(contains('maqueta')));
  });

  test('C41 el letrero cuenta guardas, nunca "de cuántos"; con alertas o sin orden dice eso, con su color', () async {
    contestar(sitios: [
      // Un puesto que pide dos: `posts` cuenta puestos, así que "2 de 1" sería mentira.
      Respuesta.sitio('dos', 'Dos', deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Garita')]),
      Respuesta.sitio('uno', 'Uno', puestos: 3, deTurno: [guarda('c', 'Caro', 'Garita')]),
      Respuesta.sitio('rojo', 'Rojo', deTurno: [guarda('d', 'Delia', 'Garita')], alertas: 2, rojas: 1),
      Respuesta.sitio('vacio', 'Vacío'),
    ]);
    final e = await entrar();
    final m = {for (final s in (datosDelMapa(e)['sitios'] as List).cast<Map>()) s['id']: s};
    expect(m['dos']!['estado'], '2 guardas de turno');
    expect(m['uno']!['estado'], '1 guarda de turno');
    expect(m['rojo']!['estado'], '2 alertas');
    expect(m['vacio']!['estado'], SiteLevels.word(e.sitios.singleWhere((s) => s.id == 'vacio').nivel));
    expect([m['rojo']!['tono'], m['rojo']!['tinta']], ['#e0222d', '#ffffff']);
    expect(m['dos']!['tinta'], isNull);
    expect('$m', isNot(matches(RegExp(r'\d+ de \d+'))));

    Nube.caidas.add('*');
    await e.cargar();
    for (final s in (datosDelMapa(e)['sitios'] as List).cast<Map>()) {
      // C18 en la escena: lo que estaba en orden queda sin confirmar; una alerta vieja no se apaga por falta de respuesta.
      expect(s['estado'], s['id'] == 'rojo' ? '2 alertas' : isNot(contains('de turno')), reason: '${s['id']}');
      expect(e.sitios.singleWhere((x) => x.id == s['id']).nivel, isNot(SiteLevel.ok));
    }
  });

  test('C45 a la escena de staging no le llega nada inventado, y dice que la fila no es un lugar', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita')])]);
    Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('a', tres, dentro: false, metros: 900)];
    Nube.respuestas['patrol_points'] = [Respuesta.punto('p', 'Portón', 14.6, -90.5)];
    Nube.respuestas['patrol_scans'] = [Respuesta.lectura('a', 'p', tres, 14.6, -90.5)];
    final e = await entrar();
    await e.elegir('s');
    final m = datosDelMapa(e), s = (m['sitios'] as List).cast<Map>().single;
    expect(s.keys.toSet(), {'id', 'nombre', 'estado', 'tono', 'tinta', 'lat', 'lng', 'radio', 'alcance', 'guardas'});
    expect((s['guardas'] as List).cast<Map>().single.keys.toSet(), {'id', 'nombre', 'puesto', 'color'});
    expect(m['textoFila'], 'Los guardas van en fila, afuera: no se sabe en qué punto están.');
    expect((m['lecturas'] as List).cast<Map>().single['texto'], 'Ana leyó Portón, 3:05 PM');
  });

  test('C62 un punto o una lectura que cae fuera de la maqueta no se manda a dibujar, y la ficha dice cuál', () async {
    // El sitio mide 100 m de radio y su base alcanza 113.6 m a cada lado: 0.001 grados al norte son 110.5 m, 0.0011 son 121.6 m.
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita')])]);
    Nube.respuestas['patrol_points'] = [
      Respuesta.punto('p', 'Portón', 14.6, -90.5),
      Respuesta.punto('n', 'Norte', 14.601, -90.5),
      Respuesta.punto('q', 'Quebrada', 14.6011, -90.5),
    ];
    Nube.respuestas['patrol_scans'] = [Respuesta.lectura('a', 'q', tres, 14.6011, -90.5)];
    final e = await entrar();
    await e.elegir('s');
    final m = datosDelMapa(e), s = e.sitio!;
    final en = [for (final p in (m['puntos'] as List).cast<Map>()) p['en']];
    expect(en.first, [0, 0]);
    expect((en[1] as List).cast<double>(), [closeTo(0, .01), closeTo(-110.54, .01)]);
    expect([en.last, (m['lecturas'] as List).cast<Map>().single['en']], [isNull, isNull]);

    final puntos = e.ficha.puntos, lejos = puntos.last;
    expect(textoPuntos(s, puntos.take(2).toList()), '2 puntos con ubicación, con su número en la maqueta.');
    expect(textoPuntos(s, puntos), '3 puntos con ubicación. 1 no sale en la maqueta porque queda lejos del centro del sitio: Quebrada.');
    expect(textoPuntos(s, [lejos]), '1 punto con ubicación. Ninguno sale en la maqueta porque queda lejos del centro del sitio: Quebrada.');
    expect(textoPuntos(s, [puntos.first, for (var i = 0; i < 5; i++) lejos]),
        '6 puntos con ubicación. 5 no salen en la maqueta porque quedan lejos del centro del sitio: Quebrada, Quebrada, Quebrada y 2 más.');
    Nube.respuestas['sites'] = [Respuesta.lugar('s', 'e1', null, null)];
    await e.cargar();
    expect(e.sitio!.enMapa, isFalse);
    expect(textoPuntos(e.sitio!, puntos), '3 puntos con ubicación. Sin la ubicación del sitio no se pueden poner en la maqueta.');
    expect((datosDelMapa(e)['puntos'] as List).cast<Map>().map((p) => p['en']), everyElement(isNull));
  });

  test('C57 un color por persona: distinto en su sitio, igual al actualizar, y ninguno es de estado ni de entrada', () async {
    List<Map<String, dynamic>> gente(int n) => [for (var i = 0; i < n; i++) guarda('g$i', 'Persona $i', 'Puesto $i')];
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', puestos: 8, deTurno: gente(kTintes.length))]);
    final e = await entrar();
    Map<String, Object?> colores() => {
          for (final g in ((datosDelMapa(e)['sitios'] as List).cast<Map>().single['guardas'] as List).cast<Map>()) '${g['id']}': g['color'],
        };
    final antes = colores();
    expect(antes.values.toSet(), hasLength(kTintes.length));
    for (final (i, c) in kTintes.indexed) {
      expect(e.colorDe('g$i'), c, reason: 'el mismo en la ficha');
    }
    // Sale el primero, entra otro y son más que los colores: nadie cambia el suyo.
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', puestos: 9, deTurno: gente(kTintes.length + 3).skip(1).toList())]);
    await e.cargar();
    final luego = colores();
    for (final id in antes.keys.skip(1)) {
      expect(luego[id], antes[id]);
    }
    expect(luego, hasLength(kTintes.length + 2));
  });

  test('C58 el guarda abierto sale de turno al actualizar: la ficha queda y lo dice, sin sus datos viejos', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Ronda')])]);
    final e = await entrar();
    await e.elegir('s');
    e.elegirGuarda('a');
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('b', 'Beto', 'Ronda')])]);
    await e.cargar();
    expect((e.elegido, e.guardaElegido, e.guarda), ('s', 'a', null));
    expect(datosDelMapa(e)['guarda'], isNull);
  });
}
