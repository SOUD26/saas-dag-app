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

  test('C31 sin coordenadas: en la lista sí, en el mapa no', () async {
    contestar(sitios: [
      Respuesta.sitio('con', 'Con'),
      Respuesta.sitio('sin', 'Sin'),
    ], lugares: [
      Respuesta.lugar('con', 'e1', 14.6, -90.5),
      Respuesta.lugar('sin', 'e1', null, null),
    ]);
    final e = await entrar();
    expect(e.sitios.map((s) => s.id).toSet(), {'con', 'sin'});
    expect(enMapa(e), {'con'});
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
    await e.elegir('s1');
    tarde.complete([Respuesta.sitio('real', 'De staging')]);
    await vieja;
    expect(e.esEjemplo, isTrue);
    expect(e.sitios.map((s) => s.nombre), everyElement(contains('Ejemplo')));
    expect(enMapa(e), isNot(contains('real')));
    expect(Nube.pedidas, isEmpty);

    contestar(sitios: [Respuesta.sitio('real', 'De staging')]);
    final vuelta = e.verStaging();
    expect((e.sitios.length, e.elegido, e.ficha.puntos.length), (0, null, 0));
    await vuelta;
    expect(e.esEjemplo, isFalse);
    expect(e.sitios.map((s) => s.id), ['real']);
  });
}
