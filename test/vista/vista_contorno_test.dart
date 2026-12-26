import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_contorno.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_edicion_base.dart';
import 'package:saas_dag_app/vista/vista_edicion_contorno.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';

import 'apoyo.dart';
import 'modelos.dart';

typedef Fila = Map<String, dynamic>;
typedef Esquinas = List<(double, double)>;

extension on VistaEstado {
  EdicionContorno get suya => edicion! as EdicionContorno;
}

/// El contorno de un sitio, como lo guarda la base: quitarlo deja la forma, y con cada cambio cambia la marca.
class Base {
  Esquinas esquinas = const [];
  bool activo = true;
  int version = 1;
  List<Fila> fuera = const [];

  /// Contesta esto en vez de guardar.
  http.Response? no;
  final List<Fila> guardados = [], revisados = [];

  Fila leida({bool puede = true}) => Respuesta.contorno(esquinas: esquinas, activo: activo, puede: puede, marca: 'c$version');

  Object guardar(http.Request q) {
    final f = jsonDecode(q.body) as Fila;
    guardados.add(f);
    if (no case final x?) return x;
    if (f['p_seen'] != 'c$version') return Nube.rechazo(400, 'RP001', 'Otra persona cambió el contorno');
    if (f['p_corners'] case final List l) esquinas = [for (final p in l.cast<List>()) (p[0] as double, p[1] as double)];
    activo = f['p_active'] as bool;
    version++;
    return const <Object>[];
  }

  Object revisar(http.Request q) {
    revisados.add(jsonDecode(q.body) as Fila);
    return fuera;
  }

  /// Entra, y la respuesta se pierde.
  http.Response entraSinRespuesta(http.Request q) {
    guardar(q);
    return http.Response('{}', 504, headers: {'content-type': 'application/json'});
  }

  /// La guarda otra persona.
  void otra(Esquinas l) {
    esquinas = l;
    activo = l.isNotEmpty;
    version++;
  }
}

/// Un cuadro de [lado] pasos, y el mismo con una esquina corrida.
const a = (14.6, -90.5), b = (14.6, -90.499), c = (14.599, -90.499), d = (14.599, -90.5), z = (14.598, -90.4985);
const kCuadro = [a, b, c, d];

const kNoSabemos = 'No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo.';
const kReferencia = 'Contorno: solo de referencia. La llegada y las alertas usan el círculo de 1,200 m.';
const kSoloSeVe = 'Por ahora solo se ve. La llegada y las alertas siguen usando el círculo de 1,200 m.';

/// Dibujar el contorno de un sitio (docs/disenos/vista-contorno.md): lo que lleva quien lo dibuja, cada mensaje en su momento y lo que se manda.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);

  group('C315 el borrador', () {
    BorradorContorno guardado({bool activo = true}) => BorradorContorno(FormaEditada(kCuadro, activo: activo));

    test('poner, cerrar, mover, agregar en un lado, quitar una esquina, y deshacer paso por paso hasta el principio', () {
      final x = BorradorContorno(null);
      final pasos = <String>[];
      void anota() => pasos.add('${x.cerrado} ${x.esquinas.join()}');
      anota();
      for (final hacer in <void Function()>[
        for (final p in kCuadro) () => x.agregar(p),
        x.cerrar,
        () => x.moverEsquina(2, z),
        () => x.partirLado(3, (14.5995, -90.5005)),
        () => x.quitarEsquina(0),
      ]) {
        hacer();
        anota();
      }
      expect(x.esquinas, [b, z, d, (14.5995, -90.5005)]);
      expect(x.cambios, 1, reason: 'es un solo contorno');
      while (pasos.length > 1) {
        pasos.removeLast();
        x.deshacer();
        expect('${x.cerrado} ${x.esquinas.join()}', pasos.last);
      }
      expect((x.puedeDeshacer, x.cambios), (false, 0));
    });

    test('sin cerrar está a medias; al quitar esquinas hasta dos se vuelve a dibujar', () {
      final x = BorradorContorno(null)..agregar(a);
      expect((x.aMedias, x.incompleta != null), (true, true));
      x
        ..agregar(b)
        ..agregar(c)
        ..cerrar();
      expect((x.aMedias, x.incompleta), (false, null));
      x.quitarEsquina(1);
      expect([x.cerrado, x.aMedias, x.esquinas], [false, true, [a, c]]);
    });

    test('no pasa de 100 esquinas, ni tocando ni partiendo un lado', () {
      final x = BorradorContorno(null);
      for (var i = 0; i < kEsquinas; i++) {
        expect(x.agregar((14.6 + i / 1e4, -90.5)), isTrue);
      }
      expect(x.agregar(a), isFalse);
      x.cerrar();
      expect([x.partirLado(0, a), x.esquinas.length], [false, kEsquinas]);
    });

    test('quitarlo deja la forma, y volver a ponerlo trae la misma; dejarlo como estaba no es un cambio', () {
      final x = guardado()..quitar(FormaEditada.kId);
      expect([x.esquinas, x.quitados.single.esquinas, x.cambios], [<(double, double)>[], kCuadro, 1]);
      x.volverAPoner(FormaEditada.kId);
      expect([x.esquinas, x.cerrado, x.cambios], [kCuadro, true, 0]);
      expect(guardado(activo: false).quitados.single.esquinas, kCuadro, reason: 'uno quitado antes');
    });

    test('otra persona guardó: vale entero el que se escoja, y con el propio se puede deshacer', () {
      final mio = guardado()..moverEsquina(2, z);
      final r = mio.juntar(BorradorContorno(const FormaEditada([a, b, d])));
      expect([r.borrador.esquinas, r.perdidos], [[a, b, z, d], <String>[]]);
      expect((r.borrador.cambios, r.borrador.puedeDeshacer), (1, true));
    });

    test('cuánto encierra y cuánto mide su orilla, en metros cuadrados o en hectáreas', () {
      expect(medidasDe(const [(0, 0), (50, 0), (50, 40), (0, 40)]), 'Encierra 2,000 m². Su orilla mide 180 m.');
      expect(medidasDe(const [(0, 0), (0, 400), (585, 400), (585, 0)]), 'Encierra 23.4 hectáreas. Su orilla mide 1,970 m.', reason: 'da igual hacia qué lado se dibujó');
      expect(medidasDe(const [(0, 0), (6000, 0), (6000, 1000), (0, 1000)]), endsWith('Su orilla mide 14.0 km.'));
    });
  });

  late Base base;
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
    base = Base()..esquinas = kCuadro;
  });

  void dar({String rol = 'company_admin', bool puede = true, Fila? lugar, Map<String, Object?> modelos = const {}, int puestos = 1, String puesto = 'Garita'}) {
    contestar(
      rol: rol,
      lugares: [lugar ?? {...Respuesta.lugar('s', '${empresaUno['id']}', 14.6, -90.5), 'radius_m': 1200}],
      modelos: modelos,
      sitios: [
        Respuesta.sitio('s', 'Los Pinos', puestos: puestos, deTurno: [Respuesta.guarda('juan', 'Juan', puesto, DateTime.now().subtract(const Duration(hours: 1)))]),
      ],
    );
    if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno, {...empresaUno, 'id': 'otra', 'name': 'Otra'}];
    Nube.respuestas['rpc/site_outline_view'] = (_) => base.leida(puede: puede);
    Nube.respuestas['rpc/site_outline_outside'] = base.revisar;
    Nube.respuestas['rpc/save_site_outline'] = base.guardar;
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

  Future<VistaEstado> editar(WidgetTester t, {Size tamano = const Size(1280, 2600)}) async {
    final e = await ficha(t, tamano: tamano);
    e.editarContorno();
    await asentar(t);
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
  }

  Future<void> mapa(WidgetTester t, VistaEstado e, String que, Object? v) async {
    e.tocado(que, v);
    await asentar(t);
  }

  /// Toca el mapa a tantos metros al este y al sur.
  Future<void> pone(WidgetTester t, VistaEstado e, List<(double, double)> donde) async {
    for (final (x, y) in donde) {
      await mapa(t, e, 'ponerPunto', [x, y]);
    }
  }

  const cuadro = [(-50.0, -50.0), (50.0, -50.0), (50.0, 50.0), (-50.0, 50.0)];

  group('C316 quién lo ve y quién lo cambia', () {
    for (final (rol, quien) in [('company_admin', 'administrador'), ('supervisor', 'supervisor del sitio'), ('super_admin', 'súper admin')]) {
      testWidgets('$quien: lo ve y lo cambia', (t) async {
        dar(rol: rol);
        final e = await ficha(t);
        dice(t, [kReferencia]);
        await toca(t, 'Contorno del sitio');
        dice(t, ['Arrastre una esquina para moverla. Arrastre el punto de en medio para agregar otra.', kSoloSeVe, 'Quitar el contorno'], ['Guardar']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('C320 monitoreo: lo ve en la ficha y en el mapa, y no tiene cómo cambiarlo', (t) async {
      dar(rol: 'monitoreo', puede: false);
      final e = await ficha(t);
      dice(t, [kReferencia]);
      expect(find.widgetWithText(FilledButton, 'Contorno del sitio'), findsNothing);
      final m = datosDelMapa(e)['contorno'] as Map;
      expect([m['cerrado'], (m['esquinas'] as List).length, m['radio']], [true, 4, 1200]);
      await cerrarVista(t, e);
    });

    testWidgets('sin contorno, a quien solo mira no le sale nada nuevo', (t) async {
      base.esquinas = const [];
      dar(rol: 'monitoreo', puede: false);
      final e = await ficha(t);
      dice(t, [], ['ontorno']);
      expect(datosDelMapa(e)['contorno'], isNull);
      await cerrarVista(t, e);
    });

    testWidgets('no cargó: lo dice, con Reintentar, y nunca que no tiene', (t) async {
      dar();
      Nube.caidas.add('rpc/site_outline_view');
      final e = await ficha(t);
      dice(t, ['No se pudo leer el contorno.', 'Reintentar'], ['no tiene contorno']);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, [kReferencia], ['No se pudo leer el contorno.']);
      await cerrarVista(t, e);
    });

    testWidgets('le quitaron el sitio mientras miraba: no abre, y lo dice', (t) async {
      dar();
      final e = await ficha(t);
      dar(puede: false);
      e.editarContorno();
      await asentar(t);
      expect(e.suya.paso, PasoEdicion.sinPermiso);
      await cerrarVista(t, e);
    });
  });

  group('C316 cada mensaje en su momento', () {
    testWidgets('dibujar: primera esquina, las siguientes, cerrar y guardar', (t) async {
      base.esquinas = const [];
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      dice(t, ['Toque en el mapa la primera esquina del terreno.', kSoloSeVe], ['Guardar']);
      await pone(t, e, cuadro.take(1).toList());
      dice(t, ['Toque la siguiente esquina.', 'Deshacer']);
      await pone(t, e, cuadro.skip(1).toList());
      dice(t, ['Siga por la orilla. Para terminar, toque la primera esquina o Cerrar.']);
      await toca(t, 'Cerrar');
      dice(t, ['Encierra 1.0 hectáreas. Su orilla mide 400 m.', 'Guardar']);
      await toca(t, 'Guardar');
      dice(t, ['Contorno guardado.']);
      expect([base.esquinas.length, base.activo, base.guardados.length], [4, true, 1]);
      await cerrarVista(t, e);
    });

    testWidgets('atrás con el dibujo a medias pregunta antes de perderlo', (t) async {
      base.esquinas = const [];
      dar();
      final e = await editar(t);
      await pone(t, e, const [(0, 0), (90, 0)]);
      e.atras!();
      await asentar(t);
      dice(t, ['Tiene cambios sin guardar.', 'Salir sin guardar']);
      expect(e.suya.esquinas, hasLength(2));
      await cerrarVista(t, e);
    });

    testWidgets('con una pregunta abierta no se cambia la forma: se contesta sobre lo que se ve', (t) async {
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      base.fuera = const [{'que': 'puesto', 'id': 'Garita'}];
      await toca(t, 'Guardar');
      final antes = e.suya.esquinas.toList();
      await mapa(t, e, 'moverPunto', ['e1', 50.0, 50.0]);
      expect(e.suya.esquinas, antes);
      dice(t, ['Guardar así']);
      await cerrarVista(t, e);
    });

    testWidgets('tocar la primera esquina también lo cierra; con dos, no', (t) async {
      base.esquinas = const [];
      dar();
      final e = await editar(t);
      await pone(t, e, cuadro.take(2).toList());
      await mapa(t, e, 'esquina', 'e0');
      expect(e.suya.cerrado, isFalse);
      await pone(t, e, cuadro.skip(2).toList());
      await mapa(t, e, 'esquina', 'e0');
      expect([e.suya.cerrado, e.suya.esquinas.length], [true, 4]);
      await cerrarVista(t, e);
    });

    testWidgets('una esquina abierta: se corre 1 metro con cada botón, se quita, y con el punto de en medio nace otra', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'esquina', 'e1');
      dice(t, ['Esquina 2 de 4', 'Arrástrela a su lugar, o muévala 1 metro con cada toque:']);
      final antes = e.suya.esquinas[1];
      await toca(t, 'Al norte');
      await toca(t, 'Al este');
      final (lat, lng) = e.suya.esquinas[1];
      expect((((lat - antes.$1) * 111320).round(), ((lng - antes.$2) * 107700).round()), (1, 1));
      await toca(t, 'Al sur');
      await toca(t, 'Al oeste');
      expect((e.suya.esquinas[1].$1 - antes.$1).abs() < 2e-7, isTrue);
      await toca(t, 'Quitar esquina');
      expect(e.suya.esquinas, [a, c, d]);
      await mapa(t, e, 'moverPunto', ['m0', 40.0, 90.0]);
      expect([e.suya.esquinas.length, e.suya.esquina], [4, 1]);
      dice(t, ['Esquina 2 de 4']);
      await cerrarVista(t, e);
    });

    for (final (nombre, porque, cual) in [
      ('los lados se cruzan', 'La línea se cruza. Mueva la esquina marcada en rojo.', 3),
      ('una esquina sobre otro lado', 'La esquina 4 cae sobre otro lado. Muévala o quítela.', 4),
      ('en la misma recta', 'Las esquinas están en línea recta y no encierran nada. Mueva la esquina 3.', 3),
      ('muy pequeño', 'Es muy pequeño para ser un sitio. Aléjelo o agregue esquinas.', null),
    ]) {
      testWidgets('$nombre: dice por qué, señala cuál, no guarda, y al corregir deja de decirlo', (t) async {
        dar();
        final e = await editar(t);
        await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
        Nube.respuestas['rpc/site_outline_outside'] = Nube.rechazo(400, '22023', porque, cual == null ? null : '$cual');
        await toca(t, 'Guardar');
        dice(t, [porque]);
        expect((e.suya.mala, base.guardados.length), (cual == null ? null : cual - 1, 0));
        expect((datosDelMapa(e)['editando'] as Map)['mala'], cual == null ? null : cual - 1);
        await mapa(t, e, 'moverPunto', ['e2', 80.0, 80.0]);
        dice(t, [], [porque]);
        expect(e.suya.mala, isNull);
        await cerrarVista(t, e);
      });
    }

    testWidgets('con 100 esquinas lo dice y no agrega', (t) async {
      base.esquinas = [for (var i = 0; i < 100; i++) (14.6 + i / 1e5, -90.5 + (i % 2) / 1e4)];
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['m3', 1.0, 1.0]);
      dice(t, ['Ya tiene 100 esquinas, que es el máximo. Quite una para agregar otra.']);
      expect(e.suya.esquinas.length, 100);
      await cerrarVista(t, e);
    });

    testWidgets('algo queda fuera: lo nombra antes de guardar; Corregir no guarda, y Guardar así sí', (t) async {
      base.fuera = [
        {'que': 'puesto', 'id': 'Garita'},
        {'que': 'punto', 'id': 'p1'},
        {'que': 'punto', 'id': 'p2'},
        {'que': 'camara', 'id': 'k'},
        {'que': 'sitio', 'id': 's'},
      ];
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      await toca(t, 'Guardar');
      const queda = 'Quedan fuera del contorno: Garita, 2 puntos de ronda y 1 cámara.';
      dice(t, [queda, 'La ubicación del sitio queda fuera del contorno. Desde ahí se mide la llegada. Corríjala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio.']);
      expect(base.guardados, isEmpty);
      expect({for (final p in base.revisados.single['p_posts'] as List) (p as Map)['id']}, {'Garita', 'Ronda'});
      expect((datosDelMapa(e)['editando'] as Map)['fuera'], unorderedEquals(['puesto Garita', 'punto p1', 'punto p2', 'camara k', 'sitio s']));
      await toca(t, 'Corregir');
      dice(t, ['Guardar'], [queda]);
      expect(base.guardados, isEmpty);
      await toca(t, 'Guardar');
      await toca(t, 'Guardar así');
      dice(t, ['Contorno guardado.']);
      expect(base.guardados, hasLength(1));
      await cerrarVista(t, e);
    });

    testWidgets('la ubicación queda fuera y quien dibuja no puede corregirla: se le manda a avisar', (t) async {
      base.fuera = [
        {'que': 'sitio', 'id': 's'},
      ];
      dar(rol: 'supervisor', modelos: {'s': modeloInventado()});
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      await toca(t, 'Guardar');
      dice(t, ['Desde ahí se mide la llegada. Avise a la administración.'], ['Corríjala']);
      await cerrarVista(t, e);
    });

    testWidgets('no se pudo revisar qué queda fuera: no guarda, y Reintentar sigue', (t) async {
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      Nube.caidas.add('rpc/site_outline_outside');
      await toca(t, 'Guardar');
      dice(t, ['No se pudo revisar qué queda fuera. No se guardó nada.']);
      expect(base.guardados, isEmpty);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Contorno guardado.']);
      await cerrarVista(t, e);
    });

    testWidgets('quitarlo pregunta, no revisa nada, queda la forma y se puede volver a poner', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Quitar el contorno');
      dice(t, ['El sitio vuelve a verse con su círculo. Puede volver a ponerlo cuando quiera.']);
      await toca(t, 'Cancelar');
      expect(e.suya.cerrado, isTrue);
      await toca(t, 'Quitar el contorno');
      await toca(t, 'Quitar');
      dice(t, ['Este sitio tuvo un contorno.', 'Volver a ponerlo', 'Guardar']);
      await toca(t, 'Guardar');
      dice(t, ['Contorno quitado.', 'Volver a ponerlo']);
      expect([base.activo, base.esquinas, base.guardados.single['p_corners'], base.revisados.length], [false, kCuadro, null, 0]);
      await toca(t, 'Volver a ponerlo');
      await toca(t, 'Guardar');
      await toca(t, 'Guardar así'); // sin modelo, los puestos no se revisan
      expect([base.activo, base.esquinas], [true, kCuadro]);
      await cerrarVista(t, e);
    });

    testWidgets('sitio sin ubicación: dice qué hacer, y tocar el mapa no pone nada', (t) async {
      base.esquinas = const [];
      dar(lugar: Respuesta.lugar('s', '${empresaUno['id']}', null, null));
      final e = await editar(t);
      expect(e.suya.poniendo, isFalse);
      dice(t, [], ['Toque en el mapa']);
      expect(loEscrito(t).toString(), contains('ubicación'));
      await cerrarVista(t, e);
    });

    for (final (equipo, tamano) in [('teléfono', const Size(392, 800)), ('PC', const Size(1280, 800))]) {
      testWidgets('en $equipo nada se sale de su lugar, dibujando y con una esquina abierta', (t) async {
        dar();
        final e = await editar(t, tamano: tamano);
        for (var i = 0; i < 2; i++) {
          await mapa(t, e, 'esquina', 'e1');
          expect(t.takeException(), isNull);
          e.suya.quitarEsquina();
          await asentar(t);
        }
        expect([e.suya.esquinas.length, e.suya.poniendo, t.takeException()], [2, true, null]);
        await cerrarVista(t, e);
      });
    }
  });

  group('C321 puestos sin lugar marcado: antes de guardar dice que no se revisaron', () {
    for (final (nombre, modelos, puestos, puesto, espera) in [
      ('sin modelo', <String, Object?>{}, 1, 'Garita', 'No se revisaron los puestos: su lugar no está marcado en este sitio. Mire que queden adentro.'),
      ('le falta uno, con su nombre', {'s': modeloInventado()}, 3, 'Patio', 'No se revisó Patio: su lugar no está marcado en este sitio. Mire que quede adentro.'),
      ('le falta uno y no se sabe cuál', {'s': modeloInventado()}, 3, 'Garita', 'No se revisaron algunos puestos: su lugar no está marcado en este sitio. Mire que queden adentro.'),
    ]) {
      testWidgets(nombre, (t) async {
        dar(modelos: modelos, puestos: puestos, puesto: puesto);
        final e = await editar(t);
        await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
        await toca(t, 'Guardar');
        dice(t, [espera, 'Guardar así', 'Corregir']);
        expect(base.guardados, isEmpty);
        await cerrarVista(t, e);
      });
    }
  });

  group('C322 entró y se perdió la respuesta', () {
    /// Mueve una esquina, guarda, entra y no contesta.
    Future<VistaEstado> sinRespuesta(WidgetTester t, {int veces = 1}) async {
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      Nube.respuestas['rpc/save_site_outline'] = base.entraSinRespuesta;
      for (var i = 0; i < veces; i++) {
        await mapa(t, e, 'moverPunto', ['e2', 10.0 + i, 10.0]);
        await toca(t, 'Guardar');
        dice(t, [kNoSabemos], ['Otra persona']);
      }
      expect(base.version, 1 + veces);
      Nube.respuestas['rpc/save_site_outline'] = base.guardar;
      return e;
    }

    /// Lo que hay en la base es lo que se ve.
    void iguales(VistaEstado e) => expect([base.activo ? base.esquinas : const [], e.suya.porGuardar], [e.suya.esquinas, false]);

    for (final veces in [1, 2]) {
      testWidgets('$veces ${veces == 1 ? 'envío' : 'envíos'} en duda y Guardar otra vez: confirma y no culpa a nadie', (t) async {
        final e = await sinRespuesta(t, veces: veces);
        await toca(t, 'Guardar');
        dice(t, ['Contorno guardado.'], ['Otra persona']);
        iguales(e);
        await cerrarVista(t, e);
      });

      testWidgets('$veces ${veces == 1 ? 'envío' : 'envíos'} en duda y deshacer hasta el principio: sigue Guardar, salir pregunta, y vuelve el de antes', (t) async {
        final e = await sinRespuesta(t, veces: veces);
        while (e.suya.borrador.puedeDeshacer) {
          await toca(t, 'Deshacer');
        }
        expect([e.suya.esquinas, e.suya.porGuardar], [kCuadro, true]);
        e.atras!();
        await asentar(t);
        expect(e.suya.pregunta, isNotNull);
        await toca(t, 'Seguir editando');
        await toca(t, 'Guardar');
        dice(t, ['Contorno guardado.'], ['Otra persona']);
        expect(base.esquinas, kCuadro);
        iguales(e);
        await cerrarVista(t, e);
      });

      testWidgets('$veces ${veces == 1 ? 'envío' : 'envíos'} en duda y quitar el contorno: queda quitado', (t) async {
        final e = await sinRespuesta(t, veces: veces);
        await toca(t, 'Quitar el contorno');
        await toca(t, 'Quitar');
        await toca(t, 'Guardar');
        dice(t, ['Contorno quitado.'], ['Otra persona']);
        expect(base.activo, isFalse);
        iguales(e);
        await cerrarVista(t, e);
      });
    }

    testWidgets('dibujó el primero, no contestó, y deshizo hasta no tener ninguno: la base también queda sin él', (t) async {
      base.esquinas = const [];
      dar();
      final e = await editar(t);
      await pone(t, e, cuadro);
      await toca(t, 'Cerrar');
      Nube.respuestas['rpc/save_site_outline'] = base.entraSinRespuesta;
      await toca(t, 'Guardar');
      await toca(t, 'Guardar así');
      dice(t, [kNoSabemos]);
      Nube.respuestas['rpc/save_site_outline'] = base.guardar;
      while (e.suya.borrador.puedeDeshacer) {
        await toca(t, 'Deshacer');
        expect(find.text('Guardar'), findsOneWidget, reason: 'con ${e.suya.esquinas.length} esquinas, lo mandado sigue en duda');
      }
      await toca(t, 'Guardar');
      dice(t, ['Contorno quitado.'], ['Otra persona']);
      expect([base.activo, base.esquinas.length], [false, 4]);
      await cerrarVista(t, e);
    });

    testWidgets('en duda, y ahora no se puede leer: no dice que no se guardó nada', (t) async {
      final e = await sinRespuesta(t);
      Nube.caidas.add('rpc/site_outline_view');
      await toca(t, 'Guardar');
      dice(t, ['No se pudo revisar qué queda fuera. Seguimos sin saber si se guardó lo que mandó antes.'], ['No se guardó nada.']);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Contorno guardado.']);
      iguales(e);
      await cerrarVista(t, e);
    });

    testWidgets('lo mandado sí había entrado: no vuelve a revisar ni a mandar', (t) async {
      final e = await sinRespuesta(t);
      final antes = (base.revisados.length, base.guardados.length);
      Nube.caidas.add('rpc/site_outline_outside');
      await toca(t, 'Guardar');
      dice(t, ['Contorno guardado.'], ['No se pudo revisar']);
      expect((base.revisados.length, base.guardados.length), antes);
      iguales(e);
      await cerrarVista(t, e);
    });

    testWidgets('lo mandado había entrado, dibujó más y no se pudo revisar: dice qué se guardó y qué no', (t) async {
      final e = await sinRespuesta(t);
      await mapa(t, e, 'moverPunto', ['e1', 30.0, 30.0]);
      Nube.caidas.add('rpc/site_outline_outside');
      await toca(t, 'Guardar');
      dice(t, ['No se pudo revisar qué queda fuera. Lo que mandó antes sí se guardó; lo último, no.'], ['No se guardó nada.']);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Contorno guardado.']);
      iguales(e);
      await cerrarVista(t, e);
    });

    testWidgets('otra persona guardó en medio: se dice, no se guarda nada, y se escoge uno', (t) async {
      final e = await sinRespuesta(t);
      base.otra([a, b, z]);
      final van = base.guardados.length;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió el contorno mientras usted editaba. No se guardó nada.', 'Usar el mío', 'Usar el nuevo']);
      expect(base.guardados, hasLength(van));
      await toca(t, 'Usar el mío');
      await toca(t, 'Guardar');
      dice(t, ['Contorno guardado.']);
      expect(base.esquinas, hasLength(4));
      iguales(e);
      await cerrarVista(t, e);
    });

    testWidgets('otra persona guardó, sin nada en duda: Usar el nuevo deja el de ella', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      base.otra([a, b, z]);
      await toca(t, 'Guardar');
      dice(t, ['Usar el nuevo']);
      await toca(t, 'Usar el nuevo');
      if (e.suya.pregunta != null) {
        e.suya.pregunta!.alSi();
        await asentar(t);
      }
      expect([e.suya.esquinas, e.suya.porGuardar, base.guardados.length], [[a, b, z], false, 0]);
      await cerrarVista(t, e);
    });
  });

  group('C323 el dibujo es de quien lo hace', () {
    testWidgets('pasa un minuto y sigue igual; salir de la cuenta lo borra', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      final antes = e.suya.esquinas;
      base.otra([a, b, z]);
      await t.pump(const Duration(seconds: 61));
      await asentar(t);
      expect(e.suya.esquinas, antes);
      expect((datosDelMapa(e)['contorno'] as Map)['esquinas'], hasLength(4), reason: 'en el mapa sigue el suyo');
      await asentarHasta(t, e.salir());
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });

    testWidgets('guardó y no pudo volver a leer: lo dice, no deja editar hasta leer, y salir no pregunta', (t) async {
      dar(modelos: {'s': modeloInventado()});
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['e2', 10.0, 10.0]);
      Nube.respuestas['rpc/save_site_outline'] = (http.Request q) {
        Nube.caidas.add('rpc/site_outline_view');
        return base.guardar(q);
      };
      await toca(t, 'Guardar');
      expect((e.suya.sinReleer, e.suya.editable, e.suya.porGuardar), (true, false, false));
      final van = e.suya.esquinas;
      await mapa(t, e, 'moverPunto', ['e2', 90.0, 90.0]);
      expect(e.suya.esquinas, van);
      e.suya.elegir(null);
      e.atras!();
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });
  });
}
