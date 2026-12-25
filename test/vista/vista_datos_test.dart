import 'dart:async';

// ignore: depend_on_referenced_packages, viene con flutter_test
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';
import 'package:saas_dag_app/vista/vista_modelo.dart';

import 'apoyo.dart';
import 'modelos.dart';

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
    await e.abrir();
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

  test('C17 cada reporte trae su hora y no dice dentro ni fuera sin saberlo, y no pone un punto en el mapa', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Ronda')])]);
    final viejo = DateTime.now().subtract(const Duration(hours: 9));
    Nube.respuestas['rpc/site_guard_presence'] = [
      Respuesta.reporte('a', viejo, dentro: true, metros: 12),
      Respuesta.reporte('b', tres),
    ];
    final e = await entrar();
    await e.elegir('s');
    final a = e.ficha.reportes['a']!, b = e.ficha.reportes['b']!;
    expect((a.dentro, a.fuera, a.metros, a.hora!.difference(viejo).inSeconds), (true, false, 12, 0));
    expect((b.dentro, b.fuera, b.metros, fmtWhen(b.hora!)), (false, false, null, '3:05 PM'));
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
    darLugares(lugares);
    final e = await entrar();
    expect((e.sitios.map((s) => s.id).join(), Clock.use24h), ('s1', true));

    // La vuelta de Uno se queda esperando y contesta después de cambiar a Dos.
    final tarde = Completer<Object?>();
    Nube.respuestas['rpc/supervisor_overview'] = (_) => tarde.future;
    final vieja = e.cargar();
    await pumpEventQueue(); // que la petición vieja salga antes de cambiar la respuesta
    contestar(rol: 'super_admin', sitios: [Respuesta.sitio('s2', 'De Dos')]);
    darLugares(lugares);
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
    expect(sitio('con'), containsPair('lat', 14.6));
    expect(sitio('sin'), isNot(contains('lat')));
    expect(sinLugar(e), 'Este sitio no tiene ubicación guardada, por eso su maqueta está vacía.');
    Nube.caidas.add('sites');
    await e.cargar();
    expect(sinLugar(e), 'No se pudo leer la ubicación de este sitio.');
  });

  test('M2 con la sesión guardada abre en los sitios, sin pasar por la entrada', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    (await entrar());
    final otra = VistaEstado(servidor: Nube.servidor);
    addTearDown(otra.dispose);
    final pasos = <PasoVista>{};
    otra.addListener(() => pasos.add(otra.paso));
    await otra.abrir();
    expect((otra.paso, otra.sitios.length), (PasoVista.tablero, 1));
    expect(pasos, isNot(contains(PasoVista.entrar)));
  });

  // ─────────── Sitios con su propio modelo ───────────

  final deDemo = Respuesta.empresa(kEmpresaDemo, 'Demo');
  final lugarDemo = Respuesta.lugar('s', kEmpresaDemo, 14.6, -90.5);
  List<Map<String, dynamic>> conGente({int alertas = 0}) => [
        Respuesta.sitio('s', 'Sitio', puestos: 2, alertas: alertas, deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Ronda')]),
      ];
  Map deLaEscena(VistaEstado e) => (datosDelMapa(e)['sitios'] as List).cast<Map>().single;

  test('M5 el modelo se pide una vez, otra si cambia el sitio, y si falla se dice y se vuelve a pedir', () async {
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()});
    final e = await entrar();
    await e.elegir('s');
    expect((modelosPedidos(), e.fallaModelo), (1, null));
    expect(e.sitio!.modelo?.puestos, {'Garita', 'Ronda'});
    await e.cargar();
    expect(modelosPedidos(), 1);

    final movido = Respuesta.lugar('s', 'e1', 14.6, -90.5, cambio: '2027-01-02');
    darLugares([movido]);
    final bien = Nube.respuestas['sites'] as Function;
    Nube.respuestas['sites'] = (http.Request q) => q.url.query.contains('modelo') ? Nube.rechazo(500, 'caído') : bien(q);
    await e.cargar();
    expect((modelosPedidos() > 1, e.fallaModelo, e.sitio!.modelo != null), (true, FallaModelo.noCargo, true), reason: 'se queda el que tenía, y lo dice');
    darLugares([movido], {'s': modeloInventado()..['puestos'] = {'Garita': [0, 0]}});
    await e.cargar();
    expect(e.fallaModelo, isNull);
    expect(e.sitio!.modelo!.puestos, {'Garita'});
  });

  test('M5b lo borran con la vista abierta: lo suelta y lo dice', () async {
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()});
    final e = await entrar();
    await e.elegir('s');
    darLugares([Respuesta.lugar('s', 'e1', 14.6, -90.5, cambio: '2027-01-02')]);
    await e.cargar();
    expect((e.sitio!.modelo, e.fallaModelo), (null, FallaModelo.borrado));
    expect(modelosDelMapa(e), isEmpty);
  });

  test('M4 y M4b un modelo que no sirve, o que la escena no pudo dibujar: el sitio queda sin modelo, y dice por qué', () async {
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()..remove('suelo')});
    final e = await entrar();
    await e.elegir('s');
    expect((e.sitio!.modelo, e.fallaModelo), (null, FallaModelo.incompleto));

    darLugares([Respuesta.lugar('s', 'e1', 14.6, -90.5, cambio: '2027-01-02')], {'s': modeloInventado()});
    await e.cargar();
    expect(e.sitio!.modelo, isNotNull);
    e.tocado('sinModelo', 's');
    expect((e.sitio!.modelo, e.fallaModelo, e.sitio!.enMapa), (null, FallaModelo.incompleto, true));
    await e.cargar();
    expect(e.sitio!.modelo, isNull, reason: 'el mismo modelo no se vuelve a intentar');
  });

  test('M12 y M14 cambiar de empresa suelta el modelo anterior, también el que llegue tarde', () async {
    contestar(rol: 'super_admin', sitios: [Respuesta.sitio('s1', 'De Uno'), Respuesta.sitio('s2', 'De Dos')]);
    Nube.respuestas['companies'] = [Respuesta.empresa('e1', 'Uno'), Respuesta.empresa('e2', 'Dos')];
    final lugares = [Respuesta.lugar('s1', 'e1', 14.6, -90.5), Respuesta.lugar('s2', 'e2', 14.6, -90.5)];
    darLugares(lugares, {'s1': modeloInventado(), 's2': modeloInventado()});
    final e = await entrar();
    expect(modelosDelMapa(e).keys, ['s1']);
    final tarde = Completer<Object?>(), bien = Nube.respuestas['sites'] as Function;
    darLugares([Respuesta.lugar('s1', 'e1', 14.6, -90.5, cambio: '2027-01-02'), lugares.last], {'s1': modeloInventado()});
    final nuevo = Nube.respuestas['sites'] as Function;
    Nube.respuestas['sites'] = (http.Request q) => q.url.query.contains('modelo') ? tarde.future : nuevo(q);
    final vieja = e.cargar();
    await pumpEventQueue();
    Nube.respuestas['sites'] = bien;
    await e.elegirEmpresa(e.empresas.last);
    tarde.complete([Respuesta.modelo('s1', modeloInventado())]);
    await vieja;
    expect(modelosDelMapa(e).keys, ['s2']);
    await e.salir();
    expect(modelosDelMapa(e), isEmpty);
  });

  test('M6 y M8 el aviso de muestra: solo en la empresa Demo, dicho en todas partes, y se va con quien está en el puesto', () async {
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()});
    var e = await entrar();
    expect((e.sitios.single.muestra, deLaEscena(e)['estado']), (null, '2 de 2'), reason: 'otra empresa no enseña nada inventado');
    expect('${datosDelMapa(e)}', isNot(contains('muestra')));
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()..['muestra'] = 'mal escrito'}, lugares: [Respuesta.lugar('s', 'e1', 14.6, -90.5, cambio: '2027-01-03')]);
    await e.cargar();
    expect((e.sitios.single.falla, modelosDelMapa(e).keys.single), (null, 's'), reason: 'y ahí tampoco le quita el modelo');
    await e.salir();

    contestar(empresa: deDemo, sitios: conGente(), lugares: [lugarDemo], modelos: {'s': modeloInventado()});
    e = await entrar();
    expect((deLaEscena(e)['estado'], e.sitios.single.cuantos, e.sitios.single.abiertas), ('1 alerta (de muestra)', '1 de 2', '1 abierta (de muestra)'));
    await e.elegir('s');
    final beto = (deLaEscena(e)['guardas'] as List).cast<Map>().singleWhere((g) => g['id'] == 'b');
    expect('$beto', contains('Fuera del puesto, 7 min (de muestra)'));
    expect((e.sitio!.alertasReales, e.sitio!.nivelReal), (0, SiteLevel.ok), reason: 'no cuenta como alerta de la base');

    contestar(empresa: deDemo, sitios: [
      Respuesta.sitio('s', 'Sitio', puestos: 2, deTurno: [guarda('a', 'Ana', 'Garita')]),
    ], lugares: [lugarDemo], modelos: {'s': modeloInventado()});
    await e.cargar();
    expect((deLaEscena(e)['estado'], '${datosDelMapa(e)}'.contains('de muestra')), ('1 de 2', false));
  });

  test('M1 un sitio apagado no sale en la lista ni en la escena', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio'), Respuesta.sitio('x', 'Apagado')..['active'] = false]);
    final e = await entrar();
    expect((e.sitios.single.id, '${datosDelMapa(e)}'.contains('Apagado')), ('s', false));
  });

  test('M7 lo verdadero gana: una alerta de la base se suma a la de muestra y manda su color', () async {
    contestar(empresa: deDemo, sitios: [
      Respuesta.sitio('s', 'Sitio', puestos: 2, alertas: 1, rojas: 1, deTurno: [guarda('b', 'Beto', 'Ronda')]),
    ], lugares: [lugarDemo], modelos: {'s': modeloInventado()});
    final e = await entrar();
    expect((deLaEscena(e)['estado'], deLaEscena(e)['tono']), ('2 alertas (1 de muestra)', '#e0222d'));
    expect((e.sitios.single.abiertas, e.sitios.single.avisosReales), ('2 abiertas (1 de muestra)', '1 alerta'));
  });

  test('M10b un reporte de fuera del sitio: se dibuja afuera, y en su puesto si no lo es', () async {
    contestar(sitios: conGente(), modelos: {'s': modeloInventado()});
    Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('a', tres, dentro: false, metros: 900), Respuesta.reporte('b', tres, dentro: true)];
    final e = await entrar();
    await e.elegir('s');
    final g = {for (final x in (deLaEscena(e)['guardas'] as List).cast<Map>()) x['id']: x};
    expect((g['a']!['fuera'], g['b']!['fuera'] ?? false), (true, false));
  });

  test('M14b monitoreo abre un sitio con modelo sin pedir rondas ni quién va en camino', () async {
    contestar(rol: 'monitoreo', sitios: conGente(), modelos: {'s': modeloInventado()});
    final e = await entrar();
    await e.elegir('s');
    expect((e.sitio!.modelo != null, modelosDelMapa(e).length), (true, 1));
    for (final r in ['rpc/relief_status', 'patrol_points', 'patrol_scans']) {
      expect(Nube.veces(r), 0, reason: r);
    }
  });

  test('C41 el letrero dice en cuántos puestos hay alguien, sin contar dos veces el mismo; con alertas o sin orden dice eso, con su color', () async {
    contestar(sitios: [
      // Dos guardas en el mismo puesto: es un puesto cubierto, no "2 de 1".
      Respuesta.sitio('dos', 'Dos', deTurno: [guarda('a', 'Ana', 'Garita'), guarda('b', 'Beto', 'Garita')]),
      Respuesta.sitio('uno', 'Uno', puestos: 3, deTurno: [guarda('c', 'Caro', 'Garita')]),
      Respuesta.sitio('rojo', 'Rojo', deTurno: [guarda('d', 'Delia', 'Garita')], alertas: 2, rojas: 1),
      Respuesta.sitio('vacio', 'Vacío'),
    ]);
    final e = await entrar();
    final m = {for (final s in (datosDelMapa(e)['sitios'] as List).cast<Map>()) s['id']: s};
    expect(m['dos']!['estado'], '1 de 1');
    expect(m['uno']!['estado'], '1 de 3');
    expect(m['rojo']!['estado'], '2 alertas');
    expect(m['vacio']!['estado'], SiteLevels.word(e.sitios.singleWhere((s) => s.id == 'vacio').nivel));
    expect([m['rojo']!['tono'], m['rojo']!['tinta']], ['#e0222d', '#ffffff']);
    expect(m['dos']!['tinta'], isNull);

    Nube.caidas.add('*');
    await e.cargar();
    for (final s in (datosDelMapa(e)['sitios'] as List).cast<Map>()) {
      // C18 en la escena: lo que estaba en orden queda sin confirmar; una alerta vieja no se apaga por falta de respuesta.
      expect(s['estado'], s['id'] == 'rojo' ? '2 alertas' : isNot(matches(RegExp(r'\d+ de \d+'))), reason: '${s['id']}');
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
    expect(s.keys.toSet(), {'id', 'nombre', 'estado', 'tono', 'tinta', 'modelo', 'lat', 'lng', 'radio', 'alcance', 'guardas'});
    expect(s['modelo'], isFalse);
    expect((s['guardas'] as List).cast<Map>().single, containsPair('fuera', true));
    expect((s['guardas'] as List).cast<Map>().single.keys.toSet(), {'id', 'nombre', 'puesto', 'color', 'fuera'});
    expect(m['textoFila'], 'Los guardas van en fila, afuera: no se sabe en qué punto están.');
    expect((m['lecturas'] as List).cast<Map>().single['texto'], 'Ana leyó Portón, 3:05 PM');
  });

  test('los puntos de ronda se piden en su orden, del primero al último', () async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [guarda('a', 'Ana', 'Garita')])]);
    final e = await entrar();
    await e.elegir('s');
    expect(Nube.direcciones.singleWhere((u) => u.path.endsWith('/patrol_points')).queryParameters['order'], startsWith('sort_order.asc'));
  });

  test('los guardas van en el orden de las zonas del modelo, y sin modelo como los da la base', () {
    final f = Respuesta.sitio('s', 'Sitio', deTurno: [guarda('b', 'Beto', 'Ronda'), guarda('c', 'Caro', 'Otro'), guarda('a', 'Ana', 'Garita')]);
    final m = ModeloSitio.leer({
      ...modeloInventado(),
      'zonas': [['Garita', 0, 0, 40, 40], ['Ronda', 10, 0, 40, 40]],
    }, demo: true);
    expect([for (final g in SitioVista(f, modelo: ModeloDe(modelo: m)).guardas) g.nombre], ['Ana', 'Beto', 'Caro']);
    expect([for (final g in SitioVista(f).guardas) g.nombre], ['Beto', 'Caro', 'Ana']);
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
    darLugares([Respuesta.lugar('s', 'e1', null, null)]);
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
