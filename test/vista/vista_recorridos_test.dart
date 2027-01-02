import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_edicion.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_lugares.dart';
import 'package:saas_dag_app/vista/vista_pantalla.dart';
import 'package:saas_dag_app/vista/vista_piezas.dart';

import 'apoyo.dart';

typedef Fila = Map<String, dynamic>;

extension on VistaEstado {
  EdicionRecorridos get suya => edicion! as EdicionRecorridos;
}

/// Los puntos y ajustes de un sitio, como los guarda la base: guardar suma códigos y cambia la marca.
class Base {
  List<Fila> puntos = [];
  /// Los puestos del sitio, con quien hizo la última ronda de cada uno: no es quien está hoy.
  Map<String, String?> puestos = {'Garita': null, 'Patio': 'Beto'};
  bool encendidas = true, porPuesto = true;
  String? metodo = 'qr';
  int version = 1;
  List<Fila> enCurso = [];

  /// Contesta esto en vez de guardar.
  http.Response? no;
  final List<Fila> guardados = [], ajustados = [];

  Fila get leida => Respuesta.editor([for (final p in puntos) {...p}], marca: 'm$version', encendidas: encendidas, porPuesto: porPuesto, metodo: metodo, puestos: puestos, enCurso: enCurso);

  Object guardar(http.Request q) {
    final f = jsonDecode(q.body) as Fila;
    guardados.add(f);
    if (no case final x?) return x;
    if (f['p_seen'] != 'm$version') return Nube.rechazo(400, 'RP001', 'Otra persona cambió los puntos');
    final antes = {for (final p in puntos) p['id']: p}, van = [for (final p in f['p_points'] as List) p as Fila];
    puntos = [
      for (final p in van)
        {
          ...antes.remove(p['id']) ?? Respuesta.editado('${p['id']}', '', null, null),
          for (final k in ['name', 'instructions', 'post_id', 'active']) k: p[k],
          if (p.containsKey('map_lat')) ...{'lat': p['map_lat'], 'lng': p['map_lng'], 'confirmed': false},
        },
      ...antes.values,
    ];
    version++;
    return const <Object>[];
  }

  Object ajustar(http.Request q) {
    final f = (jsonDecode(q.body) as Fila)['p_data'] as Fila;
    ajustados.add(f);
    if (no case final x?) return x;
    encendidas = f['enabled'] as bool? ?? encendidas;
    porPuesto = f['by_zone'] as bool? ?? porPuesto;
    metodo = f['method'] as String? ?? metodo;
    return Respuesta.ajustado(encendidas: encendidas, porPuesto: porPuesto, metodo: metodo);
  }
}

const kNoSabemos = 'No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo.';

/// Editar los recorridos desde el mapa (docs/disenos/vista-editar-recorridos.md): cada mensaje en su momento, y lo que se manda.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);
  late Base base;
  Fila punto(String id, String nombre, {String? puesto = 'Garita', bool confirmado = false, bool activo = true}) =>
      Respuesta.editado(id, nombre, 14.6, -90.5, puesto: puesto, confirmado: confirmado, activo: activo);

  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
    base = Base()..puntos = [punto('a', 'Cisterna', confirmado: true), punto('b', 'Portón'), punto('c', 'Muro', puesto: 'Patio')];
  });

  void dar({String rol = 'company_admin', bool puede = true, List<Fila> rondas = const [], String estado = 'encendidas', List<Fila>? lugares, List<String> enGarita = const ['Juan']}) {
    final gente = [for (final n in enGarita) Respuesta.guarda(n.toLowerCase(), n, 'Garita', DateTime.now().subtract(const Duration(hours: 1)))];
    contestar(rol: rol, lugares: lugares, sitios: [
      Respuesta.sitio('s', 'Los Pinos', deTurno: gente, estados: [
        if (gente.isEmpty) Respuesta.estado('Garita', 'empty', 'red') else ...Respuesta.estados(1, gente),
        Respuesta.estado('Patio', 'empty', 'red'),
      ]),
    ]);
    Nube.respuestas['rpc/site_rounds'] = (_) => Respuesta.rondas(estado: estado, porPuesto: base.porPuesto, manages: puede, rondas: rondas, puntos: [
          for (final p in base.puntos)
            if (p['active'] == true) Respuesta.punto('${p['id']}', '${p['name']}', p['lat'] as double?, p['lng'] as double?, puesto: '${p['post_id']}'.replaceFirst('puesto-', '')),
        ]);
    Nube.respuestas['rpc/patrol_editor'] = (_) => base.leida;
    Nube.respuestas['rpc/save_patrol_points'] = base.guardar;
    Nube.respuestas['rpc/save_patrol_settings'] = base.ajustar;
  }

  Future<VistaEstado> ficha(WidgetTester t, {Size tamano = const Size(1280, 2600)}) async {
    final e = await entrarVista(t, tamano: tamano);
    unawaited(e.elegir('s'));
    await asentar(t);
    return e;
  }

  Future<void> toca(WidgetTester t, String texto) async {
    await t.ensureVisible(find.text(texto).last);
    await t.tap(find.text(texto).last);
    await asentar(t);
  }

  Future<VistaEstado> editar(WidgetTester t) async {
    final e = await ficha(t);
    await toca(t, 'Editar recorridos');
    return e;
  }

  void dice(WidgetTester t, List<String> si, [List<String> no = const []]) {
    final todo = loEscrito(t);
    for (final x in si) {
      expect(todo, contains(x));
    }
    for (final x in no) {
      expect(todo, isNot(contains(x)));
    }
    expect(todo, isNot(matches(RegExp(r'saas-dag\.pages\.dev|app de siempre, en'))), reason: 'nunca manda a la app de siempre a hacer algo');
  }

  Future<void> mapa(WidgetTester t, VistaEstado e, String que, Object? v) async {
    e.tocado(que, v);
    await asentar(t);
  }

  Future<void> escribe(WidgetTester t, int campo, String texto) async {
    await t.enterText(find.byType(TextField).at(campo), texto);
    await asentar(t);
  }

  List<Fila> enviado() => [for (final p in base.guardados.last['p_points'] as List) p as Fila];

  group('C131 entrar y ver', () {
    for (final (rol, quien) in [('company_admin', 'administrador'), ('supervisor', 'supervisor del sitio'), ('super_admin', 'súper admin')]) {
      testWidgets('$quien: la franja, de quién es, qué puntos y el horario', (t) async {
        dar(rol: rol);
        if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno];
        final e = await editar(t);
        dice(t, [
          'Recorridos',
          'El recorrido es del puesto. Si cambia el guarda, el nuevo lo recibe igual.',
          'Garita, hoy con Juan',
          '2 puntos',
          'Cisterna',
          'El guarda escanea el QR pegado en cada punto.',
          'Cada 2 h, con 30 min para hacerla.',
          'El horario se cambia en Rondas, en la app de pruebas (saas-dag-staging.pages.dev)',
        ], ['Muro', 'Guardar']);
        await toca(t, 'Patio');
        dice(t, ['Patio, hoy sin guarda', 'Muro'], ['Cisterna']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('dos personas de turno en el mismo puesto: salen las dos', (t) async {
      dar(enGarita: ['Juan', 'Beto']);
      final e = await editar(t);
      dice(t, ['Garita, hoy con Juan y Beto']);
      await cerrarVista(t, e);
    });

    testWidgets('la franja dice que no suena', (t) async {
      dar();
      final e = await editar(t);
      expect(kFranjaPrueba, 'Vista de prueba: no suena. Si hay una emergencia, use la app de siempre.');
      await cerrarVista(t, e);
    });

    testWidgets('una sola ronda por sitio: los puntos de todos, sin escoger puesto', (t) async {
      base.porPuesto = false;
      dar();
      final e = await editar(t);
      dice(t, [kUnaRonda, 'Todo el sitio', 'Cisterna', 'Muro'], ['Garita, hoy con Juan', 'El recorrido es del puesto']);
      await cerrarVista(t, e);
    });

    testWidgets('sin puntos empieza poniéndolos', (t) async {
      base.puntos = [];
      dar();
      final e = await editar(t);
      dice(t, ['Este puesto no tiene recorrido.', 'Toque en el mapa el primer punto.', 'Terminar de poner puntos']);
      await mapa(t, e, 'ponerPunto', [10, -20]);
      dice(t, ['Toque el lugar del siguiente punto.', '1 punto']);
      await cerrarVista(t, e);
    });

    testWidgets('hay una ronda en curso ahí, y no en el otro puesto', (t) async {
      dar(rondas: [Respuesta.ronda('r', 'juan', DateTime.now(), puesto: 'Garita', puntos: [Respuesta.deRonda('Cisterna')])]);
      final e = await editar(t);
      dice(t, ['Hay una ronda en curso: termina con los puntos que tenía. Agregar o quitar vale desde la siguiente.']);
      await toca(t, 'Patio');
      dice(t, [], ['Hay una ronda en curso']);
      await cerrarVista(t, e);
    });

    testWidgets('sitio sin ubicación: lo dice, y no deja poner puntos', (t) async {
      dar(lugares: [Respuesta.lugar('s', 'e1', null, null)]);
      final e = await editar(t);
      dice(t, ['Este sitio no tiene ubicación guardada, y sin ella un punto no tiene coordenada. Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio.'], ['Poner puntos']);
      await cerrarVista(t, e);
    });

    testWidgets('sin ubicación, al supervisor se le dice que avise', (t) async {
      dar(rol: 'supervisor', lugares: [Respuesta.lugar('s', 'e1', null, null)]);
      final e = await editar(t);
      dice(t, ['Este sitio no tiene ubicación guardada, y sin ella un punto no tiene coordenada. Avise a la administración.'], ['Póngala', 'Poner puntos']);
      await cerrarVista(t, e);
    });

    testWidgets('no se pudo leer la ubicación: se dice eso, y no se manda a ponerla', (t) async {
      dar();
      Nube.caidas.add('sites');
      final e = await editar(t);
      dice(t, ['No se pudo leer la ubicación de este sitio.'], ['no tiene ubicación', 'Póngala', 'Poner puntos']);
      await cerrarVista(t, e);
    });

    testWidgets('no abrió: lo dice, con Reintentar; una falla no se ve como un recorrido vacío', (t) async {
      dar();
      Nube.caidas.add('rpc/patrol_editor');
      final e = await editar(t);
      dice(t, ['No se pudo abrir el recorrido.'], ['no tiene recorrido']);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Cisterna'], ['No se pudo abrir']);
      await cerrarVista(t, e);
    });

    testWidgets('le quitaron el permiso', (t) async {
      dar();
      Nube.respuestas['rpc/patrol_editor'] = Nube.rechazo(403, '42501', 'no autorizado');
      final e = await editar(t);
      dice(t, ['Ya no tiene permiso para editar los recorridos de este sitio. Si debe hacerlo, pídaselo al administrador.'], ['Reintentar']);
      await cerrarVista(t, e);
    });

    for (final (rol, resuelve) in [
      ('super_admin', 'Se enciende en Súper admin, en los módulos de la empresa.'),
      ('company_admin', 'Pídalo a SaaS-DAG.'),
      ('supervisor', 'Pídaselo al administrador.'),
    ]) {
      testWidgets('la empresa no tiene el módulo, $rol', (t) async {
        dar(rol: rol);
        if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno];
        base.no = Nube.rechazo(403, '42501', 'Este módulo no está activo en su empresa');
        final e = await editar(t);
        await mapa(t, e, 'punto', 'b');
        await toca(t, 'Quitar');
        await toca(t, 'Guardar');
        dice(t, ['Esta empresa no tiene el módulo Rondas. $resuelve']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('rondas apagadas: en el panel y en la ficha del guarda', (t) async {
      base.encendidas = false;
      dar(estado: 'apagadas');
      final e = await editar(t);
      dice(t, ['Las rondas de este sitio están apagadas: nadie tiene que hacer el recorrido.']);
      e.salirDeEditar();
      e.elegirGuarda('juan');
      await asentar(t);
      dice(t, ['Se encienden en Editar recorridos, en la ficha del sitio.']);
      await cerrarVista(t, e);
    });
  });

  group('C131 un punto', () {
    testWidgets('sin confirmar y confirmado, con su coordenada y su QR; moverlo lo dice', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      dice(t, [
        'Sin confirmar con GPS: por ahora se acepta dentro del sitio o cerca de donde lo puso. Para exigir 30 m, párese en el punto con la app de pruebas (saas-dag-staging.pages.dev) y toque Marcar el lugar, en Rondas.',
        '14.60000, -90.50000',
      ]);
      expect(find.bySemanticsLabel('QR de Portón'), findsOneWidget);
      await toca(t, 'Cisterna');
      dice(t, ['Confirmado con GPS. Se acepta a 30 m o menos.']);
      await mapa(t, e, 'moverPunto', ['a', 30, 40]);
      dice(t, ['Lo movió: hay que confirmarlo otra vez con GPS. El QR sigue siendo el mismo. Si el punto cambió de lugar de verdad, mueva también el QR pegado.', 'Sin confirmar con GPS']);
      expect(find.bySemanticsLabel('QR de Cisterna'), findsOneWidget);
      await cerrarVista(t, e);
    });

    testWidgets('quitar: qué pasa con su historial y su QR, con Deshacer; el último avisa que nadie hará ronda', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Cisterna');
      await toca(t, 'Quitar');
      dice(t, ['Cisterna: al guardar, ya no sale en rondas nuevas. Su QR solo sirve para terminar una ronda que ya lo tenía. Su historial queda.', 'Quitados'], ['Sin puntos nadie']);
      await toca(t, 'Deshacer');
      dice(t, ['2 puntos'], ['ya no sale en rondas nuevas', 'Quitados']);
      await toca(t, 'Patio');
      await toca(t, 'Muro');
      await toca(t, 'Quitar');
      dice(t, ['Sin puntos no habrá rondas nuevas aquí. La que está en curso termina con los puntos que tenía y, si falta alguno, se avisará.', 'Este puesto no tiene recorrido.']);
      await toca(t, 'Volver a poner');
      dice(t, ['1 punto'], ['Sin puntos nadie']);
      await cerrarVista(t, e);
    });

    testWidgets('uno nuevo todavía no tiene QR, y se puede nombrar, ordenar y decir qué revisar', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Poner puntos');
      await mapa(t, e, 'ponerPunto', [50, 60]);
      await toca(t, 'Terminar de poner puntos');
      await toca(t, 'Punto 3');
      dice(t, ['Su QR sale al guardar.']);
      await escribe(t, 0, 'Bomba');
      await escribe(t, 1, 'La presión');
      await toca(t, 'Pasa antes');
      await toca(t, 'Guardar');
      final (lat, lng) = enElMundo(e.sitio!, 50, 60);
      expect([for (final p in enviado()) p['name']], ['Cisterna', 'Bomba', 'Portón', 'Muro']);
      expect(enviado()[1], {'id': isA<String>(), 'name': 'Bomba', 'instructions': 'La presión', 'post_id': 'puesto-Garita', 'active': true, 'map_lat': lat, 'map_lng': lng});
      expect(enviado()[0].containsKey('map_lat'), isFalse);
      dice(t, ['Guardado. 3 puntos en Garita.'], ['Salir sin guardar']);
      expect(find.bySemanticsLabel('QR de Bomba'), findsOneWidget, reason: 'ya tiene el código que le dio la base');
      await cerrarVista(t, e);
    });

    testWidgets('sin nombre no se manda, y se abre ese punto', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'P');
      await toca(t, 'Patio');
      await toca(t, 'Guardar');
      dice(t, ['Póngale un nombre de 2 letras o más, para que el guarda sepa cuál es.', 'Garita, hoy con Juan']);
      expect(e.suya.elegido, 'b');
      expect(base.guardados, isEmpty);
      await cerrarVista(t, e);
    });

    testWidgets('muy lejos: lo dice con los metros que da la base, y abre ese punto', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['b', 2400, 0]);
      await mapa(t, e, 'punto', 'b');
      base.no = Nube.rechazo(400, '22023', 'Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.', 'b');
      await toca(t, 'Guardar');
      dice(t, ['Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.', 'Guardar']);
      expect(e.suya.elegido, 'b');
      await cerrarVista(t, e);
    });

    testWidgets('al llegar a 60 lo dice', (t) async {
      base.puntos = [for (var i = 0; i < 59; i++) punto('p$i', 'Punto $i')];
      dar();
      final e = await editar(t);
      await toca(t, 'Poner puntos');
      await mapa(t, e, 'ponerPunto', [1, 1]);
      dice(t, [], ['Un sitio puede tener']);
      await mapa(t, e, 'ponerPunto', [2, 2]);
      dice(t, ['Un sitio puede tener hasta 60 puntos.', '60 puntos']);
      await cerrarVista(t, e);
    });

    testWidgets('los QR: el aviso de que son de prueba, los que faltan y, donde no se puede imprimir, cómo hacerlo', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Poner puntos');
      await mapa(t, e, 'ponerPunto', [50, 60]);
      await toca(t, 'Terminar de poner puntos');
      await toca(t, 'Ver los QR para imprimir');
      dice(t, ['Son de prueba. No los pegue en un sitio real: ahí no sirven.', 'Falta 1: su QR sale al guardar.', 'Para imprimirlos, abra la vista en una computadora.', '1. Cisterna', '2. Portón'], ['Muro']);
      await t.tap(find.text('Recorridos'));
      await asentar(t);
      dice(t, ['En este orden']);
      await cerrarVista(t, e);
    });
  });

  group('aviso a quien cambia el recorrido mientras alguien hace la ronda', () {
    const lleva = 'Beto está haciendo una ronda.\nLleva 2 de 3 puntos y la termina con los que tenía. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente.';

    testWidgets('quitar un punto: pregunta con quién y cuánto lleva; Volver no guarda, y Guardar sí', (t) async {
      dar();
      final e = await editar(t);
      // Empezó después de abrir la pantalla: se pregunta a la base al guardar.
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      await toca(t, 'Guardar');
      dice(t, [lleva]);
      expect(base.guardados, isEmpty);
      await toca(t, 'Volver');
      dice(t, ['1 punto', 'Portón'], ['Beto está haciendo']);
      expect(base.guardados, isEmpty);
      await toca(t, 'Guardar');
      await toca(t, 'Guardar'); // el de la pregunta
      dice(t, ['Guardado. 1 punto en Garita.']);
      expect(base.guardados, hasLength(1));
      await cerrarVista(t, e);
    });

    testWidgets('con la pregunta abierta el mapa no cambia nada: se guarda lo que se preguntó', (t) async {
      dar();
      base.enCurso = [Respuesta.enCurso()];
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      await toca(t, 'Guardar');
      await mapa(t, e, 'moverPunto', ['a', 5.0, 5.0]);
      dice(t, [lleva]);
      expect(e.suya.borrador.punto('a')!.movido, isFalse);
      await toca(t, 'Guardar');
      expect(enviado().firstWhere((p) => p['id'] == 'a').containsKey('map_lat'), isFalse);
      await cerrarVista(t, e);
    });

    testWidgets('no se guarda sin preguntar de más: otro puesto, un nombre o nadie en ronda', (t) async {
      dar();
      base.enCurso = [Respuesta.enCurso(puesto: 'Patio')];
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 punto en Garita.']);
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Cisterna');
      await escribe(t, 0, 'Tanque');
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 punto en Garita.'], ['Beto']);
      expect(base.puntos.first['name'], 'Tanque');
      await cerrarVista(t, e);
    });

    testWidgets('no se pudo preguntar: no guarda, lo dice, y Reintentar sigue', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      Nube.caidas.add('rpc/patrol_editor');
      await toca(t, 'Guardar');
      dice(t, ['No se pudo revisar si alguien está haciendo una ronda. No se guardó nada.']);
      expect(base.guardados, isEmpty);
      Nube.caidas.clear();
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Reintentar');
      dice(t, [lleva]);
      expect(base.guardados, isEmpty);
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 punto en Garita.']);
      await cerrarVista(t, e);
    });

    /// Entra en la base, y la respuesta se pierde.
    void sinRespuesta() => Nube.respuestas['rpc/save_patrol_points'] = (http.Request q) {
          base.guardar(q);
          return http.Response('{}', 504, headers: {'content-type': 'application/json'});
        };

    testWidgets('con un envío en duda y sin poder preguntar, no dice que no se guardó nada: pudo entrar', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      sinRespuesta();
      await toca(t, 'Guardar');
      dice(t, [kNoSabemos]);
      Nube.caidas.add('rpc/patrol_editor');
      await toca(t, 'Guardar');
      dice(t, ['No se pudo revisar si alguien está haciendo una ronda. Seguimos sin saber si se guardó lo que mandó antes.'], ['No se guardó nada']);
      await toca(t, 'Volver');
      dice(t, ['Guardar']);
      expect(e.suya.borrador.dudoso, isTrue);
      await cerrarVista(t, e);
    });

    testWidgets('otra persona cambió la ronda de Beto y esta solo Patio: se dice eso, no que su cambio la toca', (t) async {
      dar();
      final e = await editar(t);
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Patio');
      await toca(t, 'Muro');
      await toca(t, 'Quitar');
      base
        ..puntos[1]['active'] = false
        ..version = 9;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió los puntos de este sitio mientras usted editaba.'], ['Beto']);
      expect(base.guardados, isEmpty);
      await toca(t, 'Poner lo mío sobre lo nuevo');
      await toca(t, 'Guardar');
      dice(t, ['Guardado.'], ['Beto']); // Patio no tiene ronda
      expect(base.puntos.where((p) => p['active'] == true).map((p) => p['id']), ['a']);
      await cerrarVista(t, e);
    });

    testWidgets('lo quita, guarda y lo vuelve a poner: pregunta otra vez, contra lo que ya guardó', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 punto en Garita.']);
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Volver a poner');
      await toca(t, 'Guardar');
      dice(t, [lleva]);
      expect(base.guardados, hasLength(1));
      await cerrarVista(t, e);
    });

    testWidgets('un envío en duda que sí entró: guardar otra vez no pregunta por lo que ya está puesto', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      sinRespuesta();
      await toca(t, 'Guardar');
      base.enCurso = [Respuesta.enCurso()]; // empezó con el cambio ya puesto
      Nube.respuestas['rpc/save_patrol_points'] = base.guardar;
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 punto en Garita.'], ['Beto', 'Otra persona']);
      await cerrarVista(t, e);
    });

    testWidgets('un envío en duda y lo deshace: queda como al abrir, pero la base ya cambió, y pregunta', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      sinRespuesta();
      await toca(t, 'Guardar');
      base.enCurso = [Respuesta.enCurso()];
      await toca(t, 'Volver a poner');
      Nube.respuestas['rpc/save_patrol_points'] = base.guardar;
      await toca(t, 'Guardar');
      dice(t, [lleva], ['Otra persona']);
      expect(base.guardados, hasLength(1));
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.']);
      await cerrarVista(t, e);
    });

    testWidgets('sale de la edición con la pregunta en camino: no se manda nada', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      final espera = Completer<Object>();
      Nube.respuestas['rpc/patrol_editor'] = (_) => espera.future;
      final suya = e.suya;
      await t.tap(find.text('Guardar').last);
      await t.pump();
      expect(suya.ocupada, isTrue);
      suya.cerrar();
      espera.complete(base.leida);
      await asentar(t);
      expect(base.guardados, isEmpty);
      expect(suya.pregunta, isNull);
      await cerrarVista(t, e);
    });

    testWidgets('le quitaron el permiso mientras editaba: se dice al preguntar', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      Nube.respuestas['rpc/patrol_editor'] = Nube.rechazo(403, '42501', 'no autorizado');
      await toca(t, 'Guardar');
      expect(e.suya.paso, PasoEdicion.sinPermiso);
      expect(base.guardados, isEmpty);
      await cerrarVista(t, e);
    });
  });

  group('C130 el borrador es de quien lo escribe', () {
    testWidgets('pasa un minuto y sigue igual', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Portón nuevo');
      await t.pump(const Duration(seconds: 61));
      await asentar(t);
      dice(t, ['Portón nuevo', 'Guardar']);
      expect(Nube.veces('rpc/patrol_editor'), 1);
      await cerrarVista(t, e);
    });

    testWidgets('salir de la cuenta lo borra', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Portón nuevo');
      await asentarHasta(t, e.salir());
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });
  });

  group('C132 guardar que falla', () {
    testWidgets('no contestó: el borrador queda, y Guardar otra vez sirve', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      Nube.caidas.add('rpc/save_patrol_points');
      await toca(t, 'Guardar');
      dice(t, [kNoSabemos, 'Reja']);
      Nube.caidas.clear();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.']);
      expect(base.puntos[1]['name'], 'Reja');
      await cerrarVista(t, e);
    });

    testWidgets('entró y se perdió la respuesta: Guardar otra vez no lo repite ni culpa a otra persona', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      Nube.respuestas['rpc/save_patrol_points'] = (http.Request q) {
        base.guardar(q);
        return http.Response('{}', 504, headers: {'content-type': 'application/json'});
      };
      await toca(t, 'Guardar');
      dice(t, [kNoSabemos], ['No se guardó']);
      Nube.respuestas['rpc/save_patrol_points'] = base.guardar;
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.'], ['Otra persona']);
      expect(base.puntos, hasLength(3));
      await cerrarVista(t, e);
    });

    /// Entra en la base, y la respuesta se pierde.
    void entraSinRespuesta() => Nube.respuestas['rpc/save_patrol_points'] = (http.Request q) {
          base.guardar(q);
          return http.Response('{}', 504, headers: {'content-type': 'application/json'});
        };

    testWidgets('agregué uno, entró sin respuesta y lo quité: sigue Guardar, salir pregunta, y al guardar se quita de la base', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Poner puntos');
      await mapa(t, e, 'ponerPunto', [10, -10]);
      final nuevo = e.suya.recorrido.last;
      entraSinRespuesta();
      if (e.suya.elegido != nuevo.id) e.suya.elegir(nuevo.id);
      await asentar(t);
      await toca(t, 'Guardar');
      expect(base.puntos, hasLength(4));
      await toca(t, 'Quitar');
      expect(e.suya.cambios, 0);
      dice(t, ['Guardar'], ['Salir sin guardar']);
      await toca(t, 'Salir');
      dice(t, ['No sabemos si se guardó lo último que mandó. Para confirmarlo, siga editando y toque Guardar.', 'Salir así'], ['Tiene cambios sin guardar']);
      await toca(t, 'Seguir editando');
      dar();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.'], ['Otra persona']);
      expect([for (final p in base.puntos) if (p['active'] == true) p['name']], ['Cisterna', 'Portón', 'Muro']);
      expect(e.suya.porGuardar, isFalse);
      await cerrarVista(t, e);
    });

    testWidgets('cambié un nombre, entró sin respuesta y lo dejé como estaba: al guardar vuelve el de antes', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      expect(base.puntos[1]['name'], 'Reja');
      await escribe(t, 0, 'Portón');
      dar();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.'], ['Otra persona']);
      expect(base.puntos[1]['name'], 'Portón');
      await cerrarVista(t, e);
    });

    testWidgets('quité el último del sitio y entró sin respuesta: Guardar otra vez lo confirma y no culpa a nadie', (t) async {
      base.puntos = [punto('b', 'Portón')];
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await toca(t, 'Quitar');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      dar();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 0 puntos en Garita.'], ['Otra persona']);
      expect(base.puntos.single['active'], false);
      await cerrarVista(t, e);
    });

    testWidgets('entró sin respuesta y otra persona guardó después: se dice, y no se guarda nada', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      base
        ..puntos[0]['name'] = 'Tanque'
        ..version = 9;
      dar();
      final antes = base.guardados.length;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió los puntos de este sitio mientras usted editaba.']);
      expect(base.guardados, hasLength(antes));
      await toca(t, 'Poner lo mío sobre lo nuevo');
      dice(t, ['Lo suyo ya estaba guardado.', 'Tanque', 'Reja']);
      expect(e.suya.porGuardar, isFalse);
      await cerrarVista(t, e);
    });

    testWidgets('el envío sin respuesta entra tarde, mientras viaja el segundo: no culpa a otra persona', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      late http.Request primero;
      Nube.respuestas['rpc/save_patrol_points'] = (http.Request q) {
        primero = q;
        return http.Response('{}', 504, headers: {'content-type': 'application/json'});
      };
      await toca(t, 'Guardar');
      await escribe(t, 0, 'Verja');
      var falta = true;
      Nube.respuestas['rpc/save_patrol_points'] = (http.Request q) {
        if (falta) base.guardar(primero);
        falta = false;
        return base.guardar(q);
      };
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 2 puntos en Garita.'], ['Otra persona']);
      expect(base.puntos[1]['name'], 'Verja');
      await cerrarVista(t, e);
    });

    testWidgets('mientras guarda no se puede cambiar nada: se perdería al volver a leer', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      final x = e.suya, va = x.guardar();
      expect(x.ocupada, isTrue);
      x
        ..renombrar('Verja')
        ..quitar()
        ..pasar(-1)
        ..mover('b', (14.7, -90.6))
        ..poner(true);
      expect((x.punto!.nombre, x.punto!.activo, x.punto!.lat, x.recorrido.first.id, x.poniendo), ('Reja', true, 14.6, 'a', false));
      await asentar(t);
      await va;
      expect(base.puntos[1]['name'], 'Reja');
      await cerrarVista(t, e);
    });

    testWidgets('guardó y no se pudo volver a leer: lo dice, y no deja editar hasta leer', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      Nube.caidas.add('rpc/patrol_editor');
      await toca(t, 'Guardar');
      dice(t, ['Guardado. No se pudo volver a leer el recorrido.'], ['Salir sin guardar']);
      expect((e.suya.editable, e.suya.porGuardar), (false, false), reason: 'ya está guardado: salir no pregunta');
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      expect(e.suya.editable, isTrue);
      await cerrarVista(t, e);
    });
  });

  group('C133 otra persona cambió los puntos', () {
    Future<VistaEstado> choca(WidgetTester t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      base
        ..puntos[0]['name'] = 'Tanque'
        ..version = 9;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió los puntos de este sitio mientras usted editaba. Lo suyo sigue aquí, sin guardar.', 'Reja', 'Cisterna'], ['Tanque']);
      final van = base.guardados.length;
      unawaited(e.suya.guardar());
      await asentar(t);
      expect(base.guardados, hasLength(van), reason: 'primero se escoge qué hacer con lo de la otra persona');
      expect(e.suya.borrador.dudoso, isFalse, reason: 'la base contestó que no entró');
      return e;
    }

    testWidgets('poner lo mío sobre lo nuevo, y guardar: quedan los dos cambios', (t) async {
      final e = await choca(t);
      await toca(t, 'Poner lo mío sobre lo nuevo');
      dice(t, ['Revise el recorrido en el mapa y toque Guardar.', 'Tanque', 'Reja'], ['Otra persona']);
      await toca(t, 'Guardar');
      expect([for (final p in base.puntos) p['name']], ['Tanque', 'Reja', 'Muro']);
      await cerrarVista(t, e);
    });

    testWidgets('quitaron el que yo cambié: se dice', (t) async {
      final e = await choca(t);
      base.puntos[1]['active'] = false;
      await toca(t, 'Poner lo mío sobre lo nuevo');
      dice(t, ['Quitaron Portón: su cambio ahí no se puede poner. Lo suyo ya estaba guardado.'.split('. ').first]);
      await cerrarVista(t, e);
    });

    testWidgets('descartar lo mío pide confirmar', (t) async {
      final e = await choca(t);
      await toca(t, 'Descartar lo mío');
      dice(t, ['Se pierde el punto que cambió.']);
      await toca(t, 'Cancelar');
      dice(t, ['Reja', 'Otra persona']);
      await toca(t, 'Descartar lo mío');
      await toca(t, 'Descartar');
      dice(t, ['Tanque', 'Portón'], ['Reja', 'Otra persona']);
      await cerrarVista(t, e);
    });
  });

  group('C134 cómo se hacen las rondas', () {
    const cancela = 'La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio.';

    testWidgets('foto o QR: pregunta, manda solo ese dato y los puntos sin guardar siguen', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      await toca(t, 'Foto');
      dice(t, [cancela]);
      await toca(t, 'Cancelar');
      expect(base.ajustados, isEmpty);
      await toca(t, 'Foto');
      await toca(t, 'Cambiar');
      expect(base.ajustados, [{'method': 'photo'}]);
      dice(t, ['El guarda toma una foto en cada punto. No hay nada que imprimir.', 'Reja', 'Guardar'], ['Ver los QR para imprimir']);
      expect(base.guardados, isEmpty);
      await toca(t, 'QR');
      await toca(t, 'Cambiar');
      dice(t, ['Cada punto necesita su QR impreso y pegado. Hasta entonces nadie podrá marcarlos.']);
      await cerrarVista(t, e);
    });

    testWidgets('por puesto: pregunta y manda solo ese dato', (t) async {
      dar();
      final e = await editar(t);
      await t.tap(find.byType(Interruptor).last);
      await asentar(t);
      dice(t, [cancela]);
      await toca(t, 'Cambiar');
      expect(base.ajustados, [{'by_zone': false}]);
      dice(t, [kUnaRonda, 'Muro']);
      await cerrarVista(t, e);
    });

    testWidgets('encender: primero el método, después un punto guardado; apagar pregunta', (t) async {
      base
        ..encendidas = false
        ..metodo = null
        ..puntos = [];
      dar(estado: 'apagadas');
      final e = await editar(t);
      await mapa(t, e, 'ponerPunto', [10, 10]);
      await toca(t, 'Terminar de poner puntos');
      Future<void> tocaEncender() async {
        await t.tap(find.byType(Interruptor).first);
        await asentar(t);
      }

      await tocaEncender();
      dice(t, ['Elija primero cómo se marca cada punto: foto o QR.']);
      await toca(t, 'QR');
      expect(base.ajustados, [{'method': 'qr'}], reason: 'apagadas no hay ronda que cancelar: no pregunta');
      await tocaEncender();
      dice(t, ['Ponga y guarde al menos un punto antes de encender las rondas.']);
      await toca(t, 'Guardar');
      await tocaEncender();
      expect(base.ajustados.last, {'enabled': true});
      dice(t, ['Encendidas. Cada 2 h, con 30 min para hacerla.']);
      await tocaEncender();
      dice(t, ['Nadie tendrá que hacer el recorrido hasta que las encienda otra vez.']);
      await toca(t, 'Apagar');
      expect(base.ajustados.last, {'enabled': false});
      await cerrarVista(t, e);
    });

    testWidgets('no respondió: lo dice y sigue como estaba', (t) async {
      dar();
      final e = await editar(t);
      Nube.caidas.add('rpc/save_patrol_settings');
      await toca(t, 'Foto');
      await toca(t, 'Cambiar');
      dice(t, ['No se cambió: la base de pruebas no respondió. Toque otra vez.', 'El guarda escanea el QR']);
      await cerrarVista(t, e);
    });
  });

  group('C135 y C138 quién entra y cómo se sale', () {
    for (final (rol, quien) in [('monitoreo', 'monitoreo'), ('supervisor', 'supervisor de otro sitio')]) {
      testWidgets('a $quien no le salen los botones', (t) async {
        dar(rol: rol, puede: false);
        final e = await ficha(t);
        dice(t, [], ['Editar recorridos']);
        e.elegirGuarda('juan');
        await asentar(t);
        dice(t, ['Su ronda'], ['Cambiar el recorrido', 'Crear su recorrido']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('desde el guarda se entra al recorrido de su puesto, y se vuelve a él', (t) async {
      dar();
      final e = await ficha(t);
      e.elegirGuarda('juan');
      await asentar(t);
      await toca(t, 'Cambiar el recorrido');
      dice(t, ['Garita, hoy con Juan']);
      await toca(t, 'Juan');
      expect((e.edicion, e.guarda?.id), (null, 'juan'));
      base.puntos = [];
      await asentarHasta(t, e.reintentarFicha());
      await asentar(t);
      dice(t, ['Crear su recorrido']);
      await cerrarVista(t, e);
    });

    testWidgets('salir y el botón atrás: con cambios preguntan; sin cambios, salen', (t) async {
      dar();
      final e = await editar(t);
      e.atras!();
      await asentar(t);
      expect(e.edicion, isNull);
      await toca(t, 'Editar recorridos');
      await toca(t, 'Portón');
      await escribe(t, 0, 'Reja');
      e.atras!();
      await asentar(t);
      e.atras?.call();
      await asentar(t);
      dice(t, ['Tiene cambios sin guardar.']);
      await toca(t, 'Seguir editando');
      expect(e.suya.cambios, 1);
      await toca(t, 'Salir sin guardar');
      await toca(t, 'Salir sin guardar');
      expect(e.edicion, isNull);
      expect(base.guardados, isEmpty);
      await cerrarVista(t, e);
    });

    for (final (nombre, tamano) in [('teléfono', const Size(392, 800)), ('PC', const Size(1280, 800))]) {
      testWidgets('en $nombre nada se sale de su lugar, y Terminar se alcanza sin subir la ficha', (t) async {
        dar();
        final e = await ficha(t, tamano: tamano);
        e.editarRecorridos();
        await asentar(t);
        await toca(t, 'Poner puntos');
        expect(e.hoja, 0);
        final boton = t.getRect(find.widgetWithText(FilledButton, 'Terminar de poner puntos'));
        expect(boton.bottom, lessThanOrEqualTo(tamano.height));
        await mapa(t, e, 'ponerPunto', [10, 10]);
        await toca(t, 'Terminar de poner puntos');
        await toca(t, 'Guardar');
        dice(t, ['Guardado. 3 puntos en Garita.']);
        expect(t.takeException(), isNull);
        await cerrarVista(t, e);
      });
    }
  });
}
