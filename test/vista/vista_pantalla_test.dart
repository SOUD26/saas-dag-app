import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/screens/supervisor/site_board.dart' show SiteLevel, SiteLevels;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_piezas.dart';
import 'package:saas_dag_app/vista/vista_pantalla.dart';
import 'package:saas_dag_app/vista/vista_persona.dart';
import 'package:saas_dag_app/vista/vista_sitios.dart';

import '../support/layout_check.dart';
import 'apoyo.dart';
import 'modelos.dart';

/// Lo que se lee en la vista de prueba.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
  });

  const alertasDespues =
      'La lista de alertas llega después. Aquí solo ve cuántas hay por sitio; para leerlas y atenderlas, use la app de siempre.';
  final hoy = DateTime.now();
  final tres = DateTime(hoy.year, hoy.month, hoy.day, 15, 5);
  final sinConfirmar = SiteLevels.label(const {}, SiteLevel.unknown);

  Future<void> bajar(WidgetTester t, String texto) => t.scrollUntilVisible(find.text(texto), 200,
      scrollable: find.byType(Scrollable).last, duration: const Duration(milliseconds: 5));

  testWidgets('C10 donde irá la lista de alertas sale su mensaje, y no se piden ni se inventan', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio rojo', alertas: 2, rojas: 1)]);
    final e = await entrarVista(t);
    await t.tap(find.text('Sitio rojo'));
    await asentar(t);
    await bajar(t, alertasDespues);
    expect(find.text(alertasDespues), findsOneWidget);
    expect(Nube.pedidas.where((p) => p.contains('alert')), isEmpty);
    await cerrarVista(t, e);
  });

  testWidgets('C16 con un sitio en rojo, "no suena" se lee en la lista, la ficha y el mapa completo', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio rojo', alertas: 1, rojas: 1)]);
    final e = await entrarVista(t, tamano: const Size(360, 800));
    expect(find.text('1 alerta'), findsWidgets);
    expect(find.text(kFranjaCorta).hitTestable(), findsOneWidget);
    unawaited(e.elegir('s'));
    await asentar(t);
    expect(find.text('Todos los sitios'), findsOneWidget);
    expect(find.text(kFranjaCorta).hitTestable(), findsOneWidget);
    e.ponerMapaCompleto(true);
    await asentar(t);
    expect(find.text(kFranjaCorta).hitTestable(), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('C18 si falla la carga, entera o en parte: se conserva lo visto y nada queda en verde', (t) async {
    contestar(sitios: [
      Respuesta.sitio('s', 'Sitio bien', deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres)]),
    ]);
    final e = await entrarVista(t);
    expect(find.text(sinConfirmar), findsNothing);
    for (final cae in ['rpc/supervisor_overview', 'rpc/sites_attention', '*']) {
      Nube.caidas.add(cae);
      unawaited(e.cargar());
    await asentar(t);
      await asentar(t);
      expect(find.text('Sitio bien'), findsOneWidget, reason: cae);
      expect(find.text(sinConfirmar), findsWidgets, reason: cae);
      expect(e.sitios.map((s) => s.nivel), isNot(contains(SiteLevel.ok)), reason: cae);
      expect(find.text('Reintentar'), findsWidgets, reason: cae);
      Nube.caidas.clear();
      await t.tap(find.text('Reintentar').first);
      await asentar(t);
      expect(find.text(sinConfirmar), findsNothing, reason: 'tras reintentar $cae');
      expect(e.sitios.single.nivel, SiteLevel.ok);
    }
    Nube.caidas.add('rpc/site_guard_presence');
    await t.tap(find.text('Sitio bien'));
    await asentar(t);
    expect(find.text('Ana'), findsOneWidget);
    expect(loEscrito(t), contains('los reportes de los guardas'));
    expect(find.text(ReporteVista.sinReporte), findsNothing);
    await cerrarVista(t, e);
  });

  testWidgets('C19 lista vacía por carga buena y por fallo se leen distinto', (t) async {
    contestar();
    final e = await entrarVista(t);
    const vacia = 'Todavía no hay sitios en esta empresa.';
    expect(find.text(vacia), findsOneWidget);
    unawaited(e.salir());
    await asentar(t);
    Nube.caidas.add('rpc/supervisor_overview');
    await asentar(t);
    await escribirClave(t);
    expect(find.text(vacia), findsNothing);
    expect(find.text('Reintentar'), findsOneWidget);
    await cerrarVista(t, e);
  });

  for (final rol in ['guard', 'client', 'resident']) {
    testWidgets('C20 $rol: mensaje, y ninguna consulta de sitios', (t) async {
      contestar(rol: rol, sitios: [Respuesta.sitio('s', 'Sitio')]);
      final e = await entrarVista(t);
      expect(find.text('Esta vista es para administrador, supervisor y monitoreo. Use la app de siempre.'), findsOneWidget);
      expect(Nube.pedidas.toSet().difference({'auth/token', 'auth/user', 'profiles'}), isEmpty);
      await cerrarVista(t, e);
    });
  }

  testWidgets('C21 sin ficha, desactivada, empresa desactivada y supervisor sin sitios', (t) async {
    const inactiva = 'Esta cuenta no está activa en la base de pruebas. Entre con otra.';
    contestar();
    Nube.respuestas['profiles'] = [];
    final e = await entrarVista(t);
    expect(find.text(inactiva), findsOneWidget, reason: 'sin ficha');
    for (final (activo, empresa) in [(false, true), (true, false)]) {
      contestar(activo: activo, empresaActiva: empresa);
      await t.tap(find.text('Entrar con otra cuenta'));
      await asentar(t);
      await escribirClave(t);
      expect(find.text(inactiva), findsOneWidget, reason: 'activo $activo, empresa $empresa');
    }
    contestar(rol: 'supervisor');
    await t.tap(find.text('Entrar con otra cuenta'));
    await asentar(t);
    await escribirClave(t);
    expect(find.text('No tiene sitios asignados en la base de pruebas.'), findsOneWidget);
    expect(find.text('Ve los sitios que supervisa. Mientras cubre monitoreo salen todos los de la empresa.'), findsOneWidget);
    await cerrarVista(t, e);
  });

  for (final rol in ['company_admin', 'monitoreo', 'super_admin']) {
    testWidgets('C22 la frase de los sitios que supervisa es del supervisor: $rol no la ve', (t) async {
      contestar(rol: rol, sitios: [Respuesta.sitio('s', 'Los Pinos')]);
      if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno];
      final e = await entrarVista(t);
      expect(find.text('Toque uno para ver su ficha.'), findsOneWidget);
      expect(loEscrito(t), allOf(isNot(contains('supervisa')), isNot(contains('ubre monitoreo'))));
      await cerrarVista(t, e);
    });
  }

  testWidgets('C22 la ficha pregunta por el sitio y no por la cuenta: en uno ajeno no pide lo que la base no da a monitoreo; en uno suyo sí, y si falla lo dice', (t) async {
    final mio = Respuesta.sitio('mio', 'Los Pinos', deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', DateTime.now())]);
    final otro = Respuesta.sitio('otro', 'El Roble', deTurno: [Respuesta.guarda('b', 'Beto', 'Portón', DateTime.now())], suyo: false);
    const franja = 'No se pudo actualizar';
    contestar(rol: 'supervisor', sitios: [mio, otro]);
    // Como la base: a quien cubre, en un sitio que no lleva, le contesta igual que al operador.
    Nube.respuestas['rpc/relief_status'] = (http.Request q) =>
        q.body.contains('otro') ? Nube.rechazo(403, '42501', 'no autorizado') : [Respuesta.relevos('Garita', [Respuesta.va('Caro', tres)])];
    final e = await entrarVista(t);
    final fichas = Nube.veces('profiles');

    await asentarHasta(t, e.elegir('otro'));
    expect((Nube.veces('rpc/relief_status'), Nube.veces('profiles') - fichas), (0, 0));
    expect(loEscrito(t), allOf(contains('Beto'), isNot(contains(franja)), isNot(contains('En camino'))));
    e.elegirGuarda('b');
    await asentar(t);
    expect(loEscrito(t), allOf(contains('a monitoreo se le muestra solo la de los guardas activos'), isNot(contains('asignado a sus sitios'))));

    await asentarHasta(t, e.elegir('mio'));
    expect((Nube.veces('rpc/relief_status'), Nube.veces('profiles') - fichas), (1, 1));
    expect(loEscrito(t), allOf(contains('En camino'), contains('Caro'), isNot(contains(franja))));
    Nube.caidas.add('rpc/relief_status');
    await asentarHasta(t, e.reintentarFicha());
    expect(loEscrito(t), allOf(contains('$franja: quién va en camino'), contains('Caro')));
    await cerrarVista(t, e);
  });

  testWidgets('C22 le quitan el sitio con su ficha abierta, mientras cubre: "En camino" ya no sale, porque nadie se lo va a actualizar', (t) async {
    Map<String, dynamic> pinos(bool suyo) => Respuesta.sitio('s', 'Los Pinos', suyo: suyo);
    contestar(rol: 'supervisor', sitios: [pinos(true)]);
    Nube.respuestas['rpc/relief_status'] = [Respuesta.relevos('Garita', [Respuesta.va('Caro', tres)])];
    final e = await entrarVista(t);
    await asentarHasta(t, e.elegir('s'));
    expect(loEscrito(t), contains('Caro'));
    contestar(rol: 'supervisor', sitios: [pinos(false)]);
    await t.pump(const Duration(seconds: 61));
    await asentar(t);
    expect(e.sitio?.ajeno, isTrue);
    expect(Nube.veces('rpc/relief_status'), 1);
    expect(loEscrito(t), allOf(contains('Los Pinos'), isNot(contains('En camino')), isNot(contains('Caro')), isNot(contains('No se pudo'))));
    await cerrarVista(t, e);
  });

  testWidgets('C22 se acaba el relevo con la ficha de un sitio ajeno abierta: vuelve a la lista, con los suyos y sin ningún error', (t) async {
    final mio = Respuesta.sitio('mio', 'Los Pinos');
    contestar(rol: 'supervisor', sitios: [mio, Respuesta.sitio('otro', 'El Roble', suyo: false)]);
    final e = await entrarVista(t);
    await asentarHasta(t, e.elegir('otro'));
    expect(loEscrito(t), contains('El Roble'));
    contestar(rol: 'supervisor', sitios: [mio]);
    await t.pump(const Duration(seconds: 61));
    await asentar(t);
    expect(e.sitio, isNull);
    expect(loEscrito(t), allOf(contains('Ve los sitios que supervisa.'), contains('Los Pinos'), isNot(contains('El Roble')), isNot(contains('No se pudo'))));
    await cerrarVista(t, e);
  });

  testWidgets('C22 supervisor que cubre monitoreo: la lista dice por qué salen todos; al terminar, solo los suyos', (t) async {
    const cubre = 'Cubre monitoreo: ve todos los sitios de la empresa. Al terminar, solo los que supervisa.';
    const solo = 'Ve los sitios que supervisa. Mientras cubre monitoreo salen todos los de la empresa.';
    final mio = Respuesta.sitio('mio', 'Los Pinos');
    contestar(rol: 'supervisor', sitios: [mio, Respuesta.sitio('otro', 'El Roble', suyo: false)]);
    final e = await entrarVista(t);
    expect(find.text(cubre), findsOneWidget);
    expect(find.text('El Roble'), findsWidgets);
    contestar(rol: 'supervisor', sitios: [mio]);
    await t.pump(const Duration(seconds: 61));
    await asentar(t);
    expect(find.text(solo), findsOneWidget);
    expect(find.text(cubre), findsNothing);
    expect(find.text('El Roble'), findsNothing);
    await cerrarVista(t, e);
  });

  const claveMala = 'El correo o la contraseña no coinciden. Aquí van los de la base de pruebas, no los de siempre.';

  testWidgets('C26 base caída o que no contesta al entrar: no se culpa a la contraseña', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    Nube.caidas.add('auth/token');
    final e = await entrarVista(t);
    expect(find.text(kSinRespuesta), findsOneWidget);
    expect(find.text(claveMala), findsNothing);

    Nube.caidas.clear();
    Nube.respuestas['auth/token'] = (_) => Completer<Object?>().future;
    await escribirClave(t);
    expect(find.text('Entrando…'), findsOneWidget);
    await t.pump(const Duration(seconds: 26));
    await asentar(t);
    expect(find.text(kSinRespuesta), findsOneWidget);
    expect(find.text(claveMala), findsNothing);

    Nube.respuestas['auth/token'] = Nube.rechazo(400, 'invalid_credentials');
    await escribirClave(t);
    expect(find.text(claveMala), findsOneWidget);
    expect(find.text(kSinRespuesta), findsNothing);
    await cerrarVista(t, e);
  });

  testWidgets('C27 permiso vencido: se renueva solo y sigue', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    Nube.vencido = true;
    final e = await entrarVista(t);
    await t.pump(const Duration(seconds: 61));
    await asentar(t);
    expect(Nube.veces('auth/token'), greaterThan(1));
    expect(find.text('Sitio'), findsOneWidget);
    expect(e.carga.failed, isFalse);
    await cerrarVista(t, e);
  });

  testWidgets('C27 sin señal, o con una renovación que no contesta, no saca a nadie', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    final e = await entrarVista(t);
    for (final falla in ['caída', 'muda']) {
      falla == 'caída' ? Nube.caidas.add('*') : Nube.respuestas['auth/user'] = (_) => Completer<Object?>().future;
      await t.pump(const Duration(minutes: 6));
      await t.pump(const Duration(seconds: 26));
      await asentar(t);
      expect(e.paso, PasoVista.tablero, reason: falla);
      expect(find.text('Sitio'), findsOneWidget, reason: falla);
      Nube.caidas.clear();
      Nube.respuestas.remove('auth/user');
    }
    await cerrarVista(t, e);
  });

  testWidgets('C27 si la sesión se cerró, vuelve a la entrada y lo dice', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    final e = await entrarVista(t);
    Nube.respuestas['auth/user'] = Nube.rechazo(403, 'session_not_found');
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 60));
      await asentar(t);
    }
    expect(find.text('Su sesión se cerró. Entre otra vez.'), findsOneWidget);
    expect(find.text('Sitio'), findsNothing);
    await cerrarVista(t, e);
  });

  testWidgets('C28 oculta no pide nada; al volver, se actualiza', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    final e = await entrarVista(t);
    Nube.pedidas.clear();
    await t.pump(const Duration(seconds: 60));
    await asentar(t);
    expect(Nube.veces('rpc/supervisor_overview'), 1);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    Nube.pedidas.clear();
    await t.pump(const Duration(minutes: 10));
    await asentar(t);
    expect(Nube.pedidas, isEmpty);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await asentar(t);
    expect(Nube.veces('rpc/supervisor_overview'), 1);
    await cerrarVista(t, e);
  });

  for (final (formato, bien, mal) in [('12h', '3:05 PM', '15:05'), ('24h', '15:05', 'PM')]) {
    testWidgets('C29 empresa en $formato: todas las horas en su formato', (t) async {
      contestar(empresa: Respuesta.empresa('e1', 'Empresa Uno', horas: formato), sitios: [
        Respuesta.sitio('s', 'Sitio de horas',
            deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres, turno: (tres, tres), relevo: ('Beto', tres))],
            estados: [Respuesta.estado('Garita', 'occupied', 'ok', gente: [{'guard_id': 'a', 'name': 'Ana', 'since': tres.toUtc().toIso8601String(), 'cover': true}])],
            llegada: Respuesta.llegada('covered', 'Titular', tres, cubre: 'Ana', cubreDesde: tres),
            proximo: ('Beto', tres)),
      ]);
      Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('a', tres, dentro: true, metros: 3)];
      Nube.respuestas['rpc/relief_status'] = [Respuesta.relevos('Ronda', [Respuesta.va('Caro', tres)])];
      Nube.respuestas['rpc/site_rounds'] =
          Respuesta.rondas(puntos: [Respuesta.punto('p', 'Portón', 14.6, -90.5)], lecturas: [Respuesta.lectura('a', 'Portón', tres, 14.6, -90.5)]);
      final e = await entrarVista(t, tamano: const Size(1280, 2000));
      await t.tap(find.text('Sitio de horas').first);
      await asentar(t);
      var todo = loEscrito(t);
      for (final frase in [
        'Garita, $bien a $bien',
        'Próximo cambio de turno: $bien',
        'Ana entrega a Beto',
        'Garita: Ana cubre, desde las $bien.',
        'Llega $bien',
        'Ana leyó Portón',
      ]) {
        expect(todo, contains(frase));
      }
      expect(todo, isNot(contains(mal)));
      e.elegirGuarda('a');
      await asentar(t);
      todo = loEscrito(t);
      for (final frase in ['En su puesto desde $bien', '$bien a $bien', 'Beto, $bien', 'Dentro del sitio', 'Portón']) {
        expect(todo, contains(frase));
      }
      expect(todo, isNot(contains(mal)));
      await cerrarVista(t, e);
    });
  }

  for (final ancho in [360.0, 1280.0]) {
    testWidgets('C30 a ${ancho.toInt()} px nada se corta ni se sale', (t) async {
      const largo = 'Residencial de nombre muy largo que ocupa más de un renglón entero en cualquier teléfono';
      final guardas = [
        for (var i = 0; i < 6; i++)
          Respuesta.guarda('g$i', 'Persona de Nombre y Apellidos Muy Largos Número $i', 'Garita principal de proveedores y visitas $i', tres,
              turno: (tres, tres), relevo: ('Persona de Relevo con Apellidos Largos', tres), cubre: (null, tres)),
      ];
      contestar(empresa: Respuesta.empresa('e1', largo), sitios: [
        for (var i = 0; i < 40; i++)
          Respuesta.sitio('s$i', '$largo $i',
              direccion: '$largo, $largo', puestos: 6, deTurno: guardas, alertas: 4, rojas: 1, sinRespuesta: 3, minutos: 90, proximo: (largo, tres)),
      ]);
      Nube.respuestas['rpc/relief_status'] = [Respuesta.relevos(largo, [Respuesta.va(largo, tres, tarde: true)])];
      void bien(String donde) {
        expect(t.takeException(), isNull, reason: donde);
        expect(narrowTexts(t), isEmpty, reason: donde);
      }

      final e = await entrarVista(t, tamano: Size(ancho, 800));
      bien('lista');
      unawaited(e.elegir('s0'));
      await asentar(t);
      bien('ficha');
      await t.drag(find.byType(Scrollable).last, const Offset(0, -1500));
      await asentar(t);
      bien('ficha, más abajo');
      e.elegirGuarda('g0');
      await asentar(t);
      bien('guarda');
      e.ponerMapaCompleto(true);
      await asentar(t);
      bien('mapa completo');
      unawaited(e.salir());
    await asentar(t);
      await asentar(t);
      bien('entrada');
      contestar();
      await escribirClave(t);
      bien('ningún sitio');
      unawaited(e.salir());
      await asentar(t);
      contestar(empresa: Respuesta.empresa(kEmpresaDemo, 'Demo'), sitios: [
        Respuesta.sitio('m', largo, direccion: '$largo, $largo', puestos: 2, deTurno: [
          Respuesta.guarda('ga', 'Persona de Nombre y Apellidos Muy Largos', 'Garita', tres, turno: (tres, tres), relevo: ('Persona de Relevo', tres)),
          Respuesta.guarda('gb', 'Otra Persona de Nombre y Apellidos Largos', 'Ronda', tres, turno: (tres, tres)),
        ]),
      ], lugares: [
        Respuesta.lugar('m', kEmpresaDemo, 14.6, -90.5),
      ], modelos: {'m': modeloInventado()});
      await escribirClave(t);
      bien('sitio con modelo');
      for (final s in [...e.sitios]) {
        unawaited(e.elegir(s.id));
        e.ponerHoja(2);
        await asentar(t);
        bien(s.nombre);
        for (final g in s.guardas) {
          e.elegirGuarda(g.id);
          await asentar(t);
          bien('${s.nombre}, ${g.nombre}');
        }
        for (final m in [...e.marcas!]) {
          e.elegirMarca(m.id);
          await asentar(t);
          bien('${s.nombre}, ${m.nombre}');
        }
      }
      await cerrarVista(t, e);
    });
  }

  testWidgets('C31 el sitio sin ubicación dice por qué su maqueta está vacía', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')], lugares: [Respuesta.lugar('s', 'e1', null, null)]);
    final e = await entrarVista(t);
    await t.tap(find.text('Sitio').first);
    await asentar(t);
    expect(find.text('Este sitio no tiene ubicación guardada, por eso su maqueta está vacía.'), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('C45 y M6 sin modelo la ficha dice lo que la base no guarda y lo que falta del guarda, y no inventa nada', (t) async {
    contestar(sitios: [
      Respuesta.sitio('s', 'Sitio', deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres)]),
    ]);
    final e = await entrarVista(t, tamano: const Size(1280, 2000));
    unawaited(e.elegir('s'));
    await asentar(t);
    expect(find.text(kLoQueNoGuarda), findsOneWidget);
    for (final inventado in ['Ver puntos ciegos', 'Ingresos', 'Supervisor']) {
      expect(find.textContaining(inventado), findsNothing, reason: inventado);
    }
    await t.tap(find.text('Ana').last);
    await asentar(t);
    expect(find.text(kLoQueNoTrae), findsOneWidget);
    expect(find.text('Batería'), findsNothing);
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    unawaited(e.cargar());
    await asentar(t);
    expect(find.text('Ya no está de turno en este sitio.'), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('M6, M7, M8 y M11 con modelo: en Demo lo de muestra se dice, lo de la base manda; en otra empresa nada es inventado', (t) async {
    final sitios = [
      Respuesta.sitio('s', 'Sitio', puestos: 2, deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres), Respuesta.guarda('b', 'Beto', 'Ronda', tres)]),
    ];
    Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('b', DateTime.now(), dentro: true, bateria: 37)];
    contestar(empresa: Respuesta.empresa(kEmpresaDemo, 'Demo'), sitios: sitios, lugares: [
      Respuesta.lugar('s', kEmpresaDemo, 14.6, -90.5),
    ], modelos: {'s': modeloInventado()});
    Nube.respuestas['rpc/site_marks_view'] = Respuesta.marcas([
      Respuesta.marca('p', 'ambas', 'Portón', 14.6, -90.5),
      Respuesta.marca('c', 'camara', 'Cámara patio', 14.6, -90.5, alcance: 30),
    ]);
    final e = await entrarVista(t, tamano: const Size(1280, 2600));
    int etiquetas(String x) => find.descendant(of: find.byKey(const ValueKey('sitio-s')), matching: find.text(x)).evaluate().length;
    expect(etiquetas('1 alerta\n(de muestra)'), 1, reason: 'en la lista también se dice');
    unawaited(e.elegir('s'));
    await asentar(t);
    var todo = loEscrito(t);
    expect(find.byType(BarraAviso), findsOneWidget, reason: 'la del guarda; la de alertas de la base no sale por un aviso inventado');
    for (final frase in ['1 abierta (de muestra)', 'Entradas y cámaras', 'Cámara patio', 'Medidas inventadas.', 'Rosa', '12 visitas, 3 adentro', 'Fuera del puesto, 7 min (de muestra)',
      'Son de muestra: supervisor, ingresos y el aviso.', 'Cada guarda se dibuja en su puesto: no es dónde está su teléfono.']) {
      expect(todo, contains(frase));
    }
    expect(todo, isNot(contains(kLoQueNoGuarda)));
    e.elegirGuarda('b');
    await asentar(t);
    todo = loEscrito(t);
    for (final frase in ['Fuera del puesto (de muestra)', 'A 60 m de su puesto (de muestra)', '37 %', 'Son de muestra: faltas, documentos y aviso.']) {
      expect(todo, contains(frase));
    }
    unawaited(e.salir());
    await asentar(t);

    contestar(sitios: sitios, modelos: {'s': modeloInventado()});
    await escribirClave(t);
    unawaited(e.elegir('s'));
    await asentar(t);
    todo = loEscrito(t);
    expect(todo, contains('Las cámaras de este sitio no están marcadas.'));
    for (final inventado in ['muestra', 'Rosa', 'Ingresos', 'Fuera del puesto']) {
      expect(todo, isNot(contains(inventado)));
    }
    contestar(sitios: sitios, lugares: [
      Respuesta.lugar('s', 'e1', 14.6, -90.5, cambio: '2027-01-02'),
    ], modelos: {'s': modeloInventado()});
    Nube.respuestas['rpc/site_marks_view'] = Respuesta.marcas(const [], sinCamaras: true);
    unawaited(e.cargar());
    await asentar(t);
    expect(loEscrito(t), contains('Este sitio no tiene cámaras.'));
    await cerrarVista(t, e);
  });

  test('M16c "hasta el…" dice cuándo se va quien está varios días seguidos, no cuándo acaba el turno de hoy; con 12 h diarias, su horario', () {
    final ahora = DateTime.now(), hoy = DateTime(ahora.year, ahora.month, ahora.day, 12);
    String? dice(DateTime termina, {(DateTime, int)? estadia}) =>
        horario(GuardaVista(Respuesta.guarda('a', 'Ana', 'Portón', hoy, turno: (hoy.subtract(const Duration(hours: 24)), termina), estadia: estadia)));
    final sale = DateTime(hoy.year, hoy.month, hoy.day + 3, 12);
    const dias = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
    expect(dice(hoy, estadia: (sale, 7)), '24 horas, hasta el ${dias[sale.weekday - 1]} al mediodía');
    expect(dice(hoy, estadia: (hoy, 7)), '24 horas, hasta hoy al mediodía');
    expect(dice(hoy.subtract(const Duration(hours: 12))), '12:00 PM a 12:00 AM');
  });

  testWidgets('C50 a 360 px la ficha sube y baja con su botón y con el dedo, y la lista de adentro se mueve sola', (t) async {
    contestar(sitios: [for (var i = 0; i < 6; i++) Respuesta.sitio('s$i', 'Sitio $i')]);
    final e = await entrarVista(t, tamano: const Size(360, 800));
    double borde() => t.getTopLeft(find.text('6 sitios')).dy;
    Future<void> quieta() async => t.pump(const Duration(seconds: 1));
    await quieta();
    final abajo = borde();
    await t.dragFrom(Offset(180, abajo + 10), const Offset(0, -300));
    await quieta();
    expect((e.hoja, borde() < abajo - 150), (1, true));
    final asa = find.bySemanticsLabel('Bajar la ficha');
    await t.dragFrom(t.getCenter(asa), const Offset(0, -300));
    await quieta();
    expect(e.hoja, 2);
    await t.dragFrom(Offset(180, borde() + 10), const Offset(0, 500));
    await quieta();
    expect(e.hoja, lessThan(2));
    e.ponerHoja(1);
    await quieta();
    await t.tapAt(t.getCenter(asa));
    await quieta();
    expect(e.hoja, 0);
    await t.tapAt(t.getCenter(find.bySemanticsLabel('Subir la ficha')));
    await quieta();
    expect(e.hoja, 1);
    expect(find.text(kFranjaCorta).hitTestable(), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('C65 el botón atrás cierra lo abierto, de adentro hacia afuera, y nunca la sesión', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio', deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres)])]);
    final e = await abrirVista(t, tamano: const Size(360, 800));
    unawaited(e.abrir());
    await asentar(t);
    expect((e.paso, e.atras), (PasoVista.entrar, null), reason: 'en la entrada no queda nada que cerrar: se sale');
    await escribirClave(t);
    Future<bool> atras() async {
      final cerro = await t.binding.handlePopRoute();
      await asentar(t);
      return cerro;
    }

    unawaited(e.elegir('s'));
    await asentar(t);
    e.ponerMapaCompleto(true);
    e.elegirGuarda('a');
    await asentar(t);
    expect((await atras(), e.guardaElegido, e.mapaCompleto), (true, null, true));
    expect((await atras(), e.mapaCompleto, e.elegido != null), (true, false, true));
    expect((await atras(), e.elegido, e.paso), (true, null, PasoVista.tablero));
    expect(e.atras, isNull, reason: 'con una cuenta, atrás no cierra la sesión');
    await cerrarVista(t, e);
  });

  testWidgets('M1 una sola entrada: correo y contraseña, y ningún ejemplo', (t) async {
    final e = await abrirVista(t, tamano: const Size(360, 800));
    unawaited(e.abrir());
    await asentar(t);
    expect(find.text('Entrar a la base de pruebas'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));
    expect(find.byType(FilledButton), findsOneWidget);
    expect(loEscrito(t).toLowerCase(), isNot(contains('ejemplo')));
    await cerrarVista(t, e);
  });

  testWidgets('C39 un día antes funciona; ese día solo dice que terminó y no pide nada', (t) async {
    const fin = 'La vista de prueba terminó. Use la app de siempre.';
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')]);
    var ahora = DateTime(2027, 2, 27, 23, 59);
    final e = await entrarVista(t, ahora: () => ahora);
    expect(find.text('Sitio'), findsOneWidget);
    ahora = DateTime(2027, 2, 28);
    Nube.pedidas.clear();
    await t.pump(const Duration(seconds: 61));
    await asentar(t);
    expect(find.text(fin), findsOneWidget);
    expect(find.text('Sitio'), findsNothing);
    await t.pump(const Duration(minutes: 5));
    expect(Nube.pedidas, isEmpty);
    await cerrarVista(t, e);

    final otra = await abrirVista(t, ahora: () => ahora);
    expect(find.text(fin), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    unawaited(otra.abrir());
    await asentar(t);
    expect(otra.paso, PasoVista.termino);
    expect(Nube.pedidas, isEmpty);
    await cerrarVista(t, otra);
  });
}
