import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart' show SiteLevel, SiteLevels;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_pantalla.dart';

import '../support/layout_check.dart';
import 'apoyo.dart';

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
  final verde = SiteLevels.word(SiteLevel.ok);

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

    unawaited(e.verEjemplo());
    await asentar(t);
    unawaited(e.elegir('s2'));
    await asentar(t);
    await asentar(t);
    await bajar(t, alertasDespues);
    expect(find.text(alertasDespues), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('C16 con un sitio en rojo, "no suena" se lee en la lista, la ficha y el mapa completo', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio rojo', alertas: 1, rojas: 1)]);
    final e = await entrarVista(t, tamano: const Size(360, 800));
    expect(find.text(SiteLevels.word(SiteLevel.red)), findsWidgets);
    expect(find.text(kFranjaPrueba).hitTestable(), findsOneWidget);
    await t.tap(find.text('Sitio rojo'));
    await asentar(t);
    expect(find.text('Todos los sitios'), findsOneWidget);
    expect(find.text(kFranjaPrueba).hitTestable(), findsOneWidget);
    e.ponerMapaCompleto(true);
    await asentar(t);
    expect(find.text('Ver ficha'), findsOneWidget);
    expect(find.text(kFranjaPrueba).hitTestable(), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('C18 si falla la carga, entera o en parte: se conserva lo visto y nada queda en verde', (t) async {
    contestar(sitios: [
      Respuesta.sitio('s', 'Sitio bien', deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres)]),
    ]);
    final e = await entrarVista(t);
    expect(find.text(verde), findsOneWidget);
    for (final cae in ['rpc/supervisor_overview', 'rpc/sites_attention', '*']) {
      Nube.caidas.add(cae);
      unawaited(e.cargar());
    await asentar(t);
      await asentar(t);
      expect(find.text('Sitio bien'), findsOneWidget, reason: cae);
      expect(find.text(verde), findsNothing, reason: cae);
      expect(find.text('Reintentar'), findsWidgets, reason: cae);
      Nube.caidas.clear();
      await t.tap(find.text('Reintentar').first);
      await asentar(t);
      expect(find.text(verde), findsOneWidget, reason: 'tras reintentar $cae');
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
    const inactiva = 'Esta cuenta no está activa en la base de pruebas. Entre con otra o mire los datos de ejemplo.';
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
    expect(find.text('Ve los sitios que supervisa. Si está cubriendo monitoreo, los demás no salen aquí.'), findsOneWidget);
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
        Respuesta.sitio('s', 'Sitio',
            deTurno: [Respuesta.guarda('a', 'Ana', 'Garita', tres, turno: (tres, tres), relevo: ('Beto', tres))],
            llegada: Respuesta.llegada('covered', 'Titular', tres, cubre: 'Ana', cubreDesde: tres),
            proximo: ('Beto', tres)),
      ]);
      Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('a', tres, dentro: true, metros: 3)];
      Nube.respuestas['rpc/relief_status'] = [Respuesta.relevos('Ronda', [Respuesta.va('Caro', tres)])];
      Nube.respuestas['patrol_points'] = [Respuesta.punto('p', 'Portón', 14.6, -90.5)];
      Nube.respuestas['patrol_scans'] = [Respuesta.lectura('a', 'p', tres, 14.6, -90.5)];
      final e = await entrarVista(t, tamano: const Size(1280, 2000));
      await t.tap(find.text('Sitio'));
      await asentar(t);
      final todo = loEscrito(t);
      for (final frase in [
        'Garita, desde $bien',
        'Turno de $bien a $bien',
        'Lo releva Beto, $bien',
        'Último reporte $bien: dentro',
        'Cubre Ana desde $bien',
        'Llega $bien',
        'Beto, $bien',
        'leyó Portón, $bien',
      ]) {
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
      await t.tap(find.textContaining('$largo 0').first);
      await asentar(t);
      bien('ficha');
      await t.drag(find.byType(Scrollable).last, const Offset(0, -1500));
      await asentar(t);
      bien('ficha, más abajo');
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
      unawaited(e.verEjemplo());
    await asentar(t);
      await asentar(t);
      bien('ejemplo');
      await cerrarVista(t, e);
    });
  }

  testWidgets('C31 el sitio sin ubicación dice por qué no sale en el mapa', (t) async {
    contestar(sitios: [Respuesta.sitio('s', 'Sitio')], lugares: [Respuesta.lugar('s', 'e1', null, null)]);
    final e = await entrarVista(t);
    await t.tap(find.text('Sitio'));
    await asentar(t);
    expect(find.text('Este sitio no tiene ubicación guardada, por eso no sale en el mapa.'), findsOneWidget);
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
    unawaited(otra.verStaging());
    await asentar(t);
    unawaited(otra.verEjemplo());
    await asentar(t);
    expect(otra.paso, PasoVista.termino);
    expect(Nube.pedidas, isEmpty);
    await cerrarVista(t, otra);
  });
}
