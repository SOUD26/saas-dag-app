import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_edicion_marcas.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_lugares.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';
import 'package:saas_dag_app/vista/vista_marcas.dart';
import 'package:saas_dag_app/vista/vista_modelo.dart' show TipoMarca;

import 'apoyo.dart';
import 'modelos.dart';

typedef Fila = Map<String, dynamic>;

extension on VistaEstado {
  EdicionMarcas get suya => edicion! as EdicionMarcas;
}

/// Las entradas y cámaras de un sitio, como las guarda la base: con cada cosa guardada cambia la marca.
class Base {
  List<Fila> marcas = [];
  bool sinCamaras = false;
  int version = 1;

  /// Contesta esto en vez de guardar.
  http.Response? no;
  final List<Fila> guardados = [];

  Fila leida({bool puede = true}) => Respuesta.marcas([for (final m in marcas) {...m}], puede: puede, marca: 'm$version', sinCamaras: sinCamaras);

  Object guardar(http.Request q) {
    final f = jsonDecode(q.body) as Fila;
    guardados.add(f);
    if (no case final x?) return x;
    if (f['p_seen'] != 'm$version') return Nube.rechazo(400, 'RP001', 'Otra persona cambió las entradas y cámaras');
    final hay = {for (final m in marcas) m['id']: m};
    // La que no se movió llega sin su lugar: se queda con el que tenía.
    final van = [for (final m in (f['p_marks'] as List).cast<Fila>()) {...m, if (m['lat'] == null) ...{'lat': hay[m['id']]!['lat'], 'lng': hay[m['id']]!['lng']}}];
    final ids = {for (final m in van) m['id']};
    marcas = [...van, ...marcas.where((m) => !ids.contains(m['id']))];
    sinCamaras = f['p_no_cameras'] as bool;
    version++;
    return const <Object>[];
  }

  Fila una(String id) => marcas.firstWhere((m) => m['id'] == id);
  List<Object?> get activas => [for (final m in marcas) if (m['active'] == true) m['name']];
}

const kNoSabemos = 'No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo.';
const kSinModelo = 'Sin el modelo 3D del sitio no se cuenta lo que tapan los edificios.';

/// Entradas y cámaras (docs/disenos/vista-entradas-y-camaras.md): lo que lleva quien las edita, cada mensaje en su momento y lo que se manda.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);

  group('C214 el borrador', () {
    MarcaEditada marca(String id, String nombre, [TipoMarca tipo = TipoMarca.camara]) =>
        MarcaEditada(id: id, nombre: nombre, tipo: tipo, rumbo: 0, alcance: tipo == TipoMarca.camara ? 25 : null, lat: 14.6, lng: -90.5);
    BorradorMarcas nuevo({bool sinCamaras = false}) => BorradorMarcas([marca('p', 'Portón', TipoMarca.ambas), marca('c', 'Patio')], sinCamaras: sinCamaras);

    test('poner numera por clase, y solo la cámara tiene alcance', () {
      final b = nuevo(), a = b.agregar(TipoMarca.camara, (14.7, -90.6), -90)!, s = b.agregar(TipoMarca.salida, (14.7, -90.6), 370)!;
      expect((a.nombre, a.rumbo, a.alcance), ('Cámara 2', 270, kAlcanceNuevo));
      expect((s.nombre, s.rumbo, s.alcance), ('Salida 1', 10, null));
      expect(b.agregar(TipoMarca.camara, (14.7, -90.6), 0)!.nombre, 'Cámara 3');
      expect(b.cambios, 3);
    });

    test('girar da la vuelta, el alcance no se sale de lo que la base acepta, y una entrada no lo recibe', () {
      final b = nuevo()
        ..apuntar('c', -15, 400)
        ..apuntar('p', 725, 30);
      expect((b.punto('c')!.rumbo, b.punto('c')!.alcance), (345, kAlcanceMayor));
      expect((b.punto('p')!.rumbo, b.punto('p')!.alcance), (5, null));
      b.apuntar('c', 0, 1);
      expect(b.punto('c')!.alcance, kAlcanceMenor);
      b.apuntar('c', 0, 25);
      expect(b.cambios, 1, reason: 'la cámara quedó como estaba');
    });

    test('mover, nombrar, quitar, deshacer y volver a poner', () {
      final b = nuevo()
        ..mover('c', (14.7, -90.6))
        ..renombrar('c', 'Fondo')
        ..quitar('c');
      expect((b.conCamaras, b.quitados.single.nombre), (false, 'Fondo'));
      b.deshacer();
      expect((b.punto('c')!.lat, b.punto('c')!.nombre, b.activos.length), (14.7, 'Fondo', 2));
      b.quitar('p');
      expect(b.volverAPoner('p'), isTrue);
      expect([for (final m in b.activos) m.id], ['c', 'p'], reason: 'vuelve al final');
    });

    test('que no tiene cámaras: con una puesta deja de estar dicho, y al quitarla vuelve a lo que la persona dijo', () {
      final b = BorradorMarcas([marca('p', 'Portón', TipoMarca.ambas)], sinCamaras: true);
      expect((b.sinCamaras, b.cambios), (true, 0));
      final c = b.agregar(TipoMarca.camara, (14.6, -90.5), 0)!;
      expect(b.sinCamaras, isFalse);
      b.quitar(c.id);
      expect((b.sinCamaras, b.cambios), (true, 0));
      b.sinCamaras = false;
      expect((b.sinCamaras, b.cambios), (false, 1));
    });

    test('juntar: cada una con lo suyo, dato por dato; lo que quitó la otra se dice', () {
      final mio = nuevo()
        ..apuntar('c', 90, 25)
        ..renombrar('p', 'Reja');
      final otra = nuevo()..mover('c', (14.7, -90.6));
      final r = mio.juntar(BorradorMarcas(otra.activos, sinCamaras: false));
      expect((r.borrador.punto('c')!.rumbo, r.borrador.punto('c')!.lat, r.borrador.punto('p')!.nombre, r.perdidos.length), (90, 14.7, 'Reja', 0));
      final sin = mio.juntar(BorradorMarcas([marca('p', 'Portón', TipoMarca.ambas), marca('c', 'Patio').con(activo: false)], sinCamaras: true));
      expect(sin.perdidos, ['Patio']);
      expect(sin.borrador.sinCamaras, isTrue);
    });

    test('juntar: que no tiene cámaras vale lo que dijo quien lo cambió; y si alguna puso una, ya no está dicho', () {
      BorradorMarcas solo({bool dicho = false}) => BorradorMarcas([marca('p', 'Portón', TipoMarca.ambas)], sinCamaras: dicho);
      expect((solo()..sinCamaras = true).juntar(solo()).borrador.sinCamaras, isTrue, reason: 'lo dije yo');
      expect(solo().juntar(solo(dicho: true)).borrador.sinCamaras, isTrue, reason: 'lo dijo la otra');
      expect((solo(dicho: true)..sinCamaras = false).juntar(solo(dicho: true)).borrador.sinCamaras, isFalse, reason: 'lo quité yo');
      expect((solo()..sinCamaras = true).juntar(nuevo()).borrador.sinCamaras, isFalse, reason: 'la otra puso una cámara');
    });

    test('entró lo mío solo si la base también dice lo mismo de "no tiene cámaras"', () {
      final b = BorradorMarcas([marca('p', 'Portón', TipoMarca.ambas)], sinCamaras: false)..sinCamaras = true;
      b.mandar();
      expect([b.esLoMandado(b.activos, dice: true), b.esLoMandado(b.activos, dice: false)], [true, false]);
    });
  });

  late Base base;
  Fila marca(String id, String nombre, {String tipo = 'camara', num rumbo = 0}) => Respuesta.marca(id, tipo, nombre, 14.6, -90.5, rumbo: rumbo);
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
    base = Base()..marcas = [marca('p', 'Portón', tipo: 'ambas', rumbo: 90), marca('c', 'Patio')];
  });

  void darBase({bool puede = true}) {
    Nube.respuestas['rpc/site_marks_view'] = (_) => base.leida(puede: puede);
    Nube.respuestas['rpc/save_site_marks'] = base.guardar;
  }

  void dar({String rol = 'company_admin', bool puede = true, List<Fila>? lugares, Map<String, Object?> modelos = const {}, int puestos = 1}) {
    contestar(rol: rol, lugares: lugares, modelos: modelos, sitios: [
      Respuesta.sitio('s', 'Los Pinos', puestos: puestos, deTurno: [Respuesta.guarda('juan', 'Juan', 'Garita', DateTime.now().subtract(const Duration(hours: 1)))]),
    ]);
    if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno, {...empresaUno, 'id': 'otra', 'name': 'Otra'}];
    darBase(puede: puede);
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
    e.editarMarcas();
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

  Future<void> escribe(WidgetTester t, String texto) async {
    await t.enterText(find.byType(TextField), texto);
    await asentar(t);
  }

  /// Lo que contesta la escena por las cámaras: qué puestos y qué entradas ve cada una.
  Future<void> ven(WidgetTester t, VistaEstado e, Map<String, (List<String>, List<String>)> que) =>
      mapa(t, e, 'ven', ['s', for (final MapEntry(:key, :value) in que.entries) [key, value.$1, value.$2]]);

  group('C215 quién las ve y quién las cambia', () {
    for (final (rol, quien) in [('company_admin', 'administrador'), ('supervisor', 'supervisor del sitio'), ('super_admin', 'súper admin')]) {
      testWidgets('$quien: las ve y las cambia', (t) async {
        dar(rol: rol);
        final e = await ficha(t);
        dice(t, ['Entradas y cámaras', 'Portón', 'Patio']);
        await toca(t, 'Entradas y cámaras');
        dice(t, ['Elija qué va a marcar.', 'Entrada', 'Salida', 'Ambas', 'Cámara', 'En este sitio'], ['Guardar']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('monitoreo las ve y no tiene cómo cambiarlas', (t) async {
      dar(rol: 'monitoreo', puede: false);
      final e = await ficha(t);
      dice(t, ['Portón', 'Patio']);
      expect(find.widgetWithText(FilledButton, 'Entradas y cámaras'), findsNothing);
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['La app sabe dónde está la cámara y hacia dónde mira. No muestra su video.', 'No conectado']);
      await cerrarVista(t, e);
    });

    testWidgets('nadie las ha marcado y no tiene no se dicen igual; y a monitoreo no se le manda a marcarlas', (t) async {
      base.marcas = [];
      dar();
      final e = await ficha(t);
      dice(t, ['Las cámaras de este sitio no están marcadas. Márquelas en Entradas y cámaras.']);
      base
        ..sinCamaras = true
        ..version += 1;
      unawaited(e.cargar());
      await asentar(t);
      dice(t, ['Este sitio no tiene cámaras.'], ['no están marcadas']);
      base.sinCamaras = false;
      dar(rol: 'monitoreo', puede: false);
      unawaited(e.cargar());
      await asentar(t);
      dice(t, ['Las cámaras de este sitio no están marcadas.'], ['Márquelas']);
      await cerrarVista(t, e);
    });

    testWidgets('no cargaron: se dice, con Reintentar, y nunca que no tiene', (t) async {
      dar();
      Nube.caidas.add('rpc/site_marks_view');
      final e = await ficha(t);
      dice(t, ['No se pudieron leer las entradas y cámaras.'], ['no tiene cámaras', 'no están marcadas']);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Patio'], ['No se pudieron leer']);
      await cerrarVista(t, e);
    });

    testWidgets('le quitaron el permiso antes de abrir el editor: no lo abre a medias', (t) async {
      dar();
      final e = await ficha(t);
      darBase(puede: false);
      e.editarMarcas();
      await asentar(t);
      dice(t, ['Ya no tiene permiso para editar las entradas y cámaras de este sitio.'], ['Elija qué va a marcar.']);
      await cerrarVista(t, e);
    });

    testWidgets('le quitaron el permiso mientras editaba', (t) async {
      dar();
      final e = await editar(t);
      e.suya
        ..elegir('c')
        ..girar(15);
      await asentar(t);
      base.no = Nube.rechazo(403, '42501', 'no autorizado');
      await toca(t, 'Guardar');
      dice(t, ['Ya no tiene permiso para editar las entradas y cámaras de este sitio. Si debe hacerlo, pídaselo al administrador.']);
      await cerrarVista(t, e);
    });

    for (final (rol, que) in [
      ('company_admin', 'Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio.'),
      ('super_admin', 'Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio.'),
      ('supervisor', 'Avise a la administración.'),
    ]) {
      testWidgets('sin ubicación no se puede poner ninguna, y a $rol se le dice qué le toca', (t) async {
        base.marcas = [];
        dar(rol: rol, lugares: [Respuesta.lugar('s', 'e1', null, null)]);
        final e = await editar(t);
        dice(t, ['Este sitio no tiene ubicación guardada, y sin ella una entrada o una cámara no tiene coordenada. $que'],
            ['Ambas', if (rol == 'supervisor') 'app de pruebas']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('no se pudo leer la ubicación: no se dice que no tiene, ni se manda a ponerla', (t) async {
      base.marcas = [];
      dar();
      Nube.caidas.add('sites');
      final e = await editar(t);
      dice(t, ['No se pudo leer la ubicación de este sitio.'], ['no tiene ubicación', 'Póngala', 'Ambas']);
      await cerrarVista(t, e);
    });
  });

  group('C215 poner, apuntar y guardar', () {
    testWidgets('cada clase dice qué tocar, y queda puesta y elegida; la base recibe su lugar, su rumbo y su alcance', (t) async {
      dar();
      final e = await editar(t);
      for (final (boton, lo) in [('Entrada', 'la entrada'), ('Salida', 'la salida'), ('Ambas', 'la entrada y salida'), ('Cámara', 'la cámara')]) {
        await toca(t, boton);
        dice(t, ['Toque en el mapa dónde está $lo.']);
      }
      await mapa(t, e, 'ponerPunto', [40, 0]); // al este del centro: mira al oeste
      dice(t, ['Cámara 2', 'Cámara. Hacia el oeste. Alcanza 25 m', 'Arrastre la cámara a su lugar. Luego arrastre el punto blanco hasta donde alcanza a ver.']);
      final id = e.suya.elegido!;
      await mapa(t, e, 'moverPunto', [id, 30, -20]);
      await mapa(t, e, 'girarMarca', [id, 180, 42.5]);
      dice(t, ['Cámara. Hacia el sur. Alcanza 43 m']);
      await toca(t, 'Girar a la izquierda');
      await toca(t, 'Más alcance');
      await escribe(t, 'Fondo');
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 entrada y 2 cámaras.'], ['Salir sin guardar']);
      final (lat, lng) = enElMundo(e.sitio!, 30, -20);
      final va = base.una(id);
      expect((va['kind'], va['name'], va['heading'], va['range_m'], va['active']), ('camara', 'Fondo', 165, 47.5, true));
      expect(((va['lat'] as num) - lat).abs() + ((va['lng'] as num) - lng).abs(), lessThan(1e-7));
      await cerrarVista(t, e);
    });

    testWidgets('mover una que ya estaba manda su lugar; las que no se movieron van sin él, y el orden es el de la lista', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['c', 30, -20]);
      await mapa(t, e, 'girarMarca', ['p', 180, 0]);
      await toca(t, 'Guardar');
      final van = {for (final m in (base.guardados.last['p_marks'] as List).cast<Fila>()) m['id']: m};
      final (lat, lng) = enElMundo(e.sitio!, 30, -20);
      expect(van.keys, ['p', 'c']);
      expect((van['p']!['lat'], van['p']!['lng'], van['p']!['heading']), (null, null, 180));
      expect(((van['c']!['lat'] as num) - lat).abs() + ((van['c']!['lng'] as num) - lng).abs(), lessThan(1e-7));
      await cerrarVista(t, e);
    });

    testWidgets('lo que se gira con el dedo se manda con dos decimales de rumbo y uno de alcance: vuelve de la base igual a como salió', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90.12678, 30.2678]);
      await toca(t, 'Guardar');
      expect((base.una('c')['heading'], base.una('c')['range_m']), (90.13, 30.3));
      await cerrarVista(t, e);
    });

    testWidgets('C204 las quitadas solo se ven entre las quitadas, al editar', (t) async {
      base.marcas = [marca('p', 'Portón', tipo: 'ambas'), marca('c', 'Patio'), {...marca('v', 'Vieja'), 'active': false}];
      dar();
      final e = await ficha(t);
      List<Object?> dibujadas() => [for (final m in datosDelMapa(e)['marcas']! as List) (m as Map)['id']];
      dice(t, ['Portón', 'Patio'], ['Vieja']);
      expect(dibujadas(), ['p', 'c']);
      e.editarMarcas();
      await asentar(t);
      expect(dibujadas(), ['p', 'c']);
      dice(t, ['Vieja', 'Volver a poner']);
      await cerrarVista(t, e);
    });

    testWidgets('una entrada: qué arrastrar, y una salida dice hacia dónde sale', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'marca', 'p');
      dice(t, ['Arrastre la flecha a su lugar. El punto blanco la gira.', 'Hacia el este'], ['alcance']);
      await toca(t, 'Salida');
      await mapa(t, e, 'ponerPunto', [40, 0]);
      dice(t, ['Salida. Hacia el este']);
      expect(e.suya.punto!.rumbo, 270, reason: 'la puerta mira hacia adentro, como una entrada');
      await cerrarVista(t, e);
    });

    testWidgets('quitar se deshace; sin ninguna cámara se puede decir que no tiene, y se guarda', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'marca', 'c');
      await toca(t, 'Quitar');
      dice(t, ['Quitó Patio.', 'Las cámaras de este sitio no están marcadas.']);
      await toca(t, 'Deshacer');
      dice(t, ['Patio'], ['Quitó', 'no están marcadas']);
      await mapa(t, e, 'marca', 'c');
      await toca(t, 'Quitar');
      await toca(t, 'Este sitio no tiene cámaras');
      dice(t, ['Quedará escrito que este sitio no tiene cámaras.']);
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 entrada.', 'Está escrito que no tiene.']);
      expect((base.sinCamaras, base.una('c')['active']), (true, false));
      await cerrarVista(t, e);
    });

    testWidgets('nombre corto y muy lejos: lo dice y abre cuál es', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'marca', 'c');
      await escribe(t, 'P');
      e.suya.elegir('c');
      await asentar(t);
      await toca(t, 'Guardar');
      dice(t, ['Póngale un nombre de 2 letras o más, para saber cuál es.']);
      expect((e.suya.elegido, base.guardados.length), ('c', 0));
      await escribe(t, 'Patio');
      await mapa(t, e, 'moverPunto', ['p', 2400, 0]);
      base.no = Nube.rechazo(400, '22023', 'Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.', 'p');
      e.suya.elegir('p');
      await asentar(t);
      await toca(t, 'Guardar');
      dice(t, ['Ese lugar queda a 2,400 m del sitio. Póngalo más cerca.']);
      expect(e.suya.elegido, 'p');
      await cerrarVista(t, e);
    });

    testWidgets('con 60 puestas no cabe otra, y lo dice', (t) async {
      base.marcas = [for (var i = 0; i < 60; i++) marca('c$i', 'Cámara $i')];
      dar();
      final e = await editar(t);
      await toca(t, 'Entrada');
      dice(t, ['Un sitio puede tener hasta 60 entradas y cámaras.']);
      await cerrarVista(t, e);
    });

    testWidgets('otra persona cambió: lo dice, y se junta lo de las dos', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      base
        ..una('p')['name'] = 'Reja'
        ..version = 7;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió las entradas y cámaras de este sitio mientras usted editaba. Lo suyo sigue aquí, sin guardar.']);
      await toca(t, 'Poner lo mío sobre lo nuevo');
      dice(t, ['Revise las entradas y cámaras en el mapa y toque Guardar.', 'Reja']);
      await toca(t, 'Guardar');
      expect((base.una('p')['name'], base.una('c')['heading'], base.una('c')['range_m']), ('Reja', 90, 30));
      await cerrarVista(t, e);
    });

    testWidgets('de entradas y cámaras a recorridos: con cambios sin guardar pregunta', (t) async {
      dar();
      Nube.respuestas['rpc/site_rounds'] = Respuesta.rondas(manages: true);
      Nube.respuestas['rpc/patrol_editor'] = Respuesta.editor(const [], puestos: {'Garita': 'Juan'});
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      await toca(t, 'Recorridos');
      dice(t, ['Tiene cambios sin guardar.', 'Salir sin guardar']);
      await toca(t, 'Seguir editando');
      expect(e.suya.punto!.rumbo, 90);
      await cerrarVista(t, e);
    });
  });

  group('C222 lo que no se sabe se dice', () {
    testWidgets('sin modelo: de los puestos no se sabe, de las entradas sí', (t) async {
      dar();
      final e = await ficha(t);
      await ven(t, e, {'c': (const [], ['p'])});
      dice(t, ['Ve: Portón', kSinModelo], ['Ninguna', 'No alcanza']);
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['Portón', 'El lugar de los puestos no está marcado: no se sabe si los ve.', kSinModelo]);
      e.elegirMarca('p');
      await asentar(t);
      dice(t, ['La ve: Patio.']);
      await ven(t, e, {'c': (const [], const [])});
      dice(t, ['Ninguna cámara la ve.']);
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['No alcanza ninguna entrada. El lugar de los puestos no está marcado: no se sabe si los ve.']);
      await cerrarVista(t, e);
    });

    testWidgets('con modelo: la cámara y el guarda dicen lo mismo', (t) async {
      dar(modelos: {'s': modeloInventado(muestra: false)});
      final e = await ficha(t);
      await ven(t, e, {'c': (['Garita'], const [])});
      e.elegirGuarda('juan');
      await asentar(t);
      dice(t, ['Cámara que lo ve', 'Patio']);
      await ven(t, e, {'c': (const [], const [])});
      dice(t, ['Ninguna']);
      e.elegirGuarda(null);
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['No alcanza ningún puesto ni entrada.']);
      await cerrarVista(t, e);
    });

    testWidgets('con modelo y un puesto sin lugar: se nombra, y de su guarda no se sabe', (t) async {
      final m = modeloInventado(muestra: false);
      (m['puestos'] as Map).remove('Garita');
      dar(modelos: {'s': m});
      final e = await ficha(t);
      await ven(t, e, {'c': (const [], const [])});
      e.elegirGuarda('juan');
      await asentar(t);
      dice(t, ['No se sabe: su puesto no está marcado en el mapa'], ['Ninguna']);
      e.elegirGuarda(null);
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['No alcanza ninguna entrada. El lugar de Garita no está marcado: no se sabe si lo ve.']);
      await cerrarVista(t, e);
    });

    testWidgets('con más puestos de los que el modelo marca, y ninguno con guarda para nombrarlo: se dice que faltan algunos', (t) async {
      dar(puestos: 9, modelos: {'s': modeloInventado(muestra: false)});
      final e = await ficha(t);
      await ven(t, e, {'c': (const [], const [])});
      e.elegirMarca('c');
      await asentar(t);
      dice(t, ['No alcanza ninguna entrada. El lugar de algunos puestos no está marcado: no se sabe si los ve.']);
      await ven(t, e, {'c': (['Garita'], const [])});
      dice(t, ['Garita', 'El lugar de algunos puestos no está marcado: no se sabe si los ve.'], ['No alcanza']);
      await cerrarVista(t, e);
    });
  });

  group('C226 una que no sale en el mapa', () {
    // Lo mismo que hace la escena: contesta por las cámaras que recibió, y por ninguna más.
    List<Object?> recibe(VistaEstado e) => [for (final m in datosDelMapa(e)['marcas']! as List) (m as Map)['id']];
    Future<void> escena(WidgetTester t, VistaEstado e, [Map<String, (List<String>, List<String>)> que = const {}]) => ven(t, e, {
          for (final m in (datosDelMapa(e)['marcas']! as List).cast<Map>())
            if (m['tipo'] == 'camara') '${m['id']}': que[m['id']] ?? const (<String>[], <String>[]),
        });
    Fila lejos(String id, String nombre, {String tipo = 'camara'}) => Respuesta.marca(id, tipo, nombre, 14.6 + 900 / 110540, -90.5);
    Future<void> abre(WidgetTester t, VistaEstado e, String? id) async {
      e.elegirMarca(id);
      await asentar(t);
    }

    const enSuFicha = 'corríjala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio. Si está bien, quite Vieja y póngala en su lugar.';
    for (final (rol, puede, que, no) in [
      ('company_admin', true, 'Si la ubicación del sitio está mal, $enSuFicha', 'Avise'),
      ('super_admin', true, 'Si la ubicación del sitio está mal, $enSuFicha', 'Avise'),
      ('supervisor', true, 'Si la ubicación del sitio está mal, avise a la administración. Si está bien, quite Vieja y póngala en su lugar.', 'corríjala'),
      ('monitoreo', false, 'Avise a la administración.', 'quite Vieja'),
    ]) {
      testWidgets('una cámara a 900 m, vista por $rol: las demás contestan, y de ella se dice por qué y qué hacer', (t) async {
        base.marcas.add(lejos('v', 'Vieja'));
        dar(rol: rol, puede: puede, modelos: {'s': modeloInventado(muestra: false)});
        final e = await ficha(t);
        expect(recibe(e), ['p', 'c']);
        await escena(t, e);
        await mapa(t, e, 'vigila', ['s', 40, 30, 30]);
        dice(t, ['No sale en el mapa', 'No cuenta Vieja: no sale en el mapa.'], ['Calculando']);
        await abre(t, e, 'v');
        dice(t, ['Vieja no sale en el mapa: está a 900 m del centro del sitio. $que'], [no, 'Calculando', 'Alcanza a ver']);
        await abre(t, e, 'p');
        dice(t, ['Ninguna cámara de las que salen en el mapa la ve.']);
        await abre(t, e, null);
        e.elegirGuarda('juan');
        await asentar(t);
        dice(t, ['Ninguna de las que salen en el mapa']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('una entrada lejos: la cámara que no ve nada habla de las que salen, con y sin el lugar de los puestos', (t) async {
      base.marcas.add(lejos('v', 'Vieja', tipo: 'salida'));
      dar(modelos: {'s': modeloInventado(muestra: false)});
      final e = await ficha(t);
      await escena(t, e);
      await abre(t, e, 'c');
      dice(t, ['No alcanza ningún puesto ni entrada de los que salen en el mapa.']);
      await abre(t, e, 'p');
      dice(t, ['Ninguna cámara la ve.'], ['de las que salen']); // todas las cámaras sí salen
      await cerrarVista(t, e);
    });

    testWidgets('una entrada lejos y sin modelo: de los puestos tampoco se sabe', (t) async {
      base.marcas.add(lejos('v', 'Vieja', tipo: 'entrada'));
      dar();
      final e = await ficha(t);
      await escena(t, e);
      await abre(t, e, 'c');
      dice(t, ['No alcanza ninguna entrada de las que salen en el mapa. El lugar de los puestos no está marcado: no se sabe si los ve.']);
      await cerrarVista(t, e);
    });

    testWidgets('no sale ninguna cámara: del guarda no se sabe, y no hay porcentajes', (t) async {
      base.marcas = [marca('p', 'Portón', tipo: 'ambas'), lejos('v', 'Vieja')];
      dar(modelos: {'s': modeloInventado(muestra: false)});
      final e = await ficha(t);
      await mapa(t, e, 'vigila', ['s', 0, 50, 50]);
      dice(t, ['No sale en el mapa'], ['Qué tanto se vigila', 'Calculando']);
      e.elegirGuarda('juan');
      await asentar(t);
      dice(t, ['No se sabe: las cámaras no salen en el mapa'], ['Ninguna de las']);
      await cerrarVista(t, e);
    });

    testWidgets('al corregir la ubicación del sitio vuelve a salir, y la ficha pregunta por ella', (t) async {
      base.marcas = [lejos('v', 'Vieja')];
      dar();
      final e = await ficha(t);
      expect(recibe(e), isEmpty);
      dar(lugares: [Respuesta.lugar('s', 'e1', 14.6 + 900 / 110540, -90.5)]);
      unawaited(e.cargar());
      await asentar(t);
      expect(recibe(e), ['v']);
      await abre(t, e, 'v');
      dice(t, ['Calculando qué ven las cámaras…'], ['no sale en el mapa']);
      await escena(t, e);
      dice(t, ['No alcanza ninguna entrada.'], ['Calculando']);
      await cerrarVista(t, e);
    });

    for (final (rol, puede, que) in [
      ('company_admin', true, 'Póngala en la app de pruebas (saas-dag-staging.pages.dev), en la ficha del sitio.'),
      ('supervisor', true, 'Avise a la administración.'),
      ('monitoreo', false, 'Avise a la administración.'),
    ]) {
      testWidgets('un sitio sin ubicación, visto por $rol', (t) async {
        dar(rol: rol, puede: puede, lugares: [Respuesta.lugar('s', 'e1', null, null)]);
        final e = await ficha(t);
        expect(recibe(e), isEmpty);
        dice(t, ['No sale en el mapa'], ['Calculando']);
        await abre(t, e, 'c');
        dice(t, ['Este sitio no tiene ubicación guardada, por eso Patio no sale en el mapa. $que'], [if (rol != 'company_admin') 'app de pruebas']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('no se pudo leer la ubicación: se dice eso, y a nadie se le manda a ponerla', (t) async {
      dar();
      Nube.caidas.add('sites');
      final e = await ficha(t);
      await abre(t, e, 'c');
      dice(t, ['No se pudo leer la ubicación de este sitio, por eso Patio no sale en el mapa.'], ['no tiene ubicación', 'Póngala', 'Avise']);
      await cerrarVista(t, e);
    });

    testWidgets('mientras se edita: la lista dice lo mismo, y quitarla y ponerla otra vez la trae al mapa', (t) async {
      base.marcas.add(lejos('v', 'Vieja'));
      dar();
      final e = await editar(t);
      e.suya.elegir('v');
      await asentar(t);
      dice(t, ['Vieja no sale en el mapa: está a 900 m del centro del sitio.']);
      await toca(t, 'Quitar');
      dice(t, [], ['no sale en el mapa: está']);
      await cerrarVista(t, e);
    });
  });

  group('C227 el guarda no está en su puesto', () {
    testWidgets('no se sabe qué cámara lo ve; con él adentro, sí', (t) async {
      dar(modelos: {'s': modeloInventado(muestra: false)});
      Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('juan', DateTime.now(), dentro: false, metros: 300)];
      final e = await ficha(t);
      await ven(t, e, {'c': (['Garita'], const [])});
      e.elegirGuarda('juan');
      await asentar(t);
      dice(t, ['Cámara que lo ve', 'No se sabe: no está en su puesto'], ['Patio', 'Ninguna']);
      Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('juan', DateTime.now(), dentro: true, metros: 3)];
      e.reintentarFicha();
      await asentar(t);
      dice(t, ['Patio'], ['No se sabe: no está']);
      await cerrarVista(t, e);
    });

    for (final (hay, que) in [(false, 'Sin marcar'), (true, 'Ninguna')]) {
      testWidgets('sin cámaras se lee "$que", esté donde esté', (t) async {
        base
          ..marcas = []
          ..sinCamaras = hay;
        dar(modelos: {'s': modeloInventado(muestra: false)});
        Nube.respuestas['rpc/site_guard_presence'] = [Respuesta.reporte('juan', DateTime.now(), dentro: false, metros: 300)];
        final e = await ficha(t);
        e.elegirGuarda('juan');
        await asentar(t);
        dice(t, [que], ['No se sabe: no está']);
        await cerrarVista(t, e);
      });
    }
  });

  testWidgets('C223 al salir del sitio y volver, lo que veía cada cámara se vuelve a calcular', (t) async {
    dar(modelos: {'s': modeloInventado(muestra: false)});
    final e = await ficha(t);
    e.sinMapa = false;
    await ven(t, e, {'c': ([], ['p'])});
    e.elegirMarca('c');
    await asentar(t);
    dice(t, [], ['Calculando']);
    unawaited(e.elegir(null));
    await asentar(t);
    unawaited(e.elegir('s'));
    await asentar(t);
    e.elegirMarca('c');
    await asentar(t);
    dice(t, ['Calculando qué ven las cámaras…']);
    await cerrarVista(t, e);
  });

  testWidgets('C223 el mapa está abriendo, o no abre: se dice, nunca "Ninguna"', (t) async {
    dar(modelos: {'s': modeloInventado(muestra: false)});
    final e = await ficha(t);
    e.sinMapa = false; // la prueba no tiene mapa: se hace como si estuviera abriendo
    e.elegirMarca('c');
    await asentar(t);
    dice(t, ['Calculando qué ven las cámaras…'], ['Ninguna', 'No alcanza']);
    // Una respuesta que llega tarde, de otro sitio, no es de este.
    await mapa(t, e, 'ven', ['otro', ['c', ['p1'], ['p']]]);
    dice(t, ['Calculando qué ven las cámaras…'], ['Ninguna', 'No alcanza']);
    e.mapaFallo();
    await asentar(t);
    dice(t, ['No se pudo calcular qué ven las cámaras: este equipo no abrió el mapa.']);
    e.elegirMarca('p');
    await asentar(t);
    dice(t, ['No se pudo calcular qué ven las cámaras'], ['Ninguna']);
    e.elegirMarca(null);
    e.elegirGuarda('juan');
    await asentar(t);
    dice(t, ['No se pudo calcular'], ['Ninguna']);
    await cerrarVista(t, e);
  });

  group('C224 entró y se perdió la respuesta', () {
    void entraSinRespuesta() => Nube.respuestas['rpc/save_site_marks'] = (http.Request q) {
          base.guardar(q);
          return http.Response('{}', 504, headers: {'content-type': 'application/json'});
        };

    testWidgets('quitó la que agregó: sigue Guardar, salir pregunta, y la base queda como la pantalla', (t) async {
      dar();
      final e = await editar(t);
      await toca(t, 'Cámara');
      await mapa(t, e, 'ponerPunto', [10, -10]);
      entraSinRespuesta();
      await toca(t, 'Guardar');
      dice(t, [kNoSabemos]);
      expect(base.activas, hasLength(3));
      await toca(t, 'Quitar');
      expect(e.suya.cambios, 0);
      dice(t, ['Guardar'], ['Salir sin guardar']);
      await toca(t, 'Salir');
      dice(t, ['No sabemos si se guardó lo último que mandó.', 'Salir así']);
      await toca(t, 'Seguir editando');
      darBase();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 entrada y 1 cámara.'], ['Otra persona']);
      expect(base.activas, ['Portón', 'Patio']);
      await cerrarVista(t, e);
    });

    testWidgets('quitó la última; dejó un nombre como estaba; cambió "no tiene cámaras"', (t) async {
      base.marcas = [marca('c', 'Patio')];
      dar();
      final e = await editar(t);
      await mapa(t, e, 'marca', 'c');
      await toca(t, 'Quitar');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      darBase();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. No queda ninguna entrada ni cámara.'], ['Otra persona']);
      expect(base.una('c')['active'], false);

      await toca(t, 'Este sitio no tiene cámaras');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      expect(base.sinCamaras, isTrue);
      await toca(t, 'Este sitio no tiene cámaras');
      expect(e.suya.porGuardar, isTrue);
      darBase();
      await toca(t, 'Guardar');
      dice(t, [], ['Otra persona']);
      expect((base.sinCamaras, e.suya.porGuardar), (false, false));

      await toca(t, 'Volver a poner');
      await mapa(t, e, 'marca', 'c');
      await escribe(t, 'Fondo');
      entraSinRespuesta();
      await toca(t, 'Guardar');
      await escribe(t, 'Patio');
      darBase();
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 cámara.'], ['Otra persona']);
      expect(base.activas, ['Patio']);
      await cerrarVista(t, e);
    });

    testWidgets('dos envíos sin respuesta y el primero entra tarde, después del segundo: el tercero va encima y no culpa a nadie', (t) async {
      dar();
      final e = await editar(t);
      late http.Request primero;
      Nube.respuestas['rpc/save_site_marks'] = (http.Request q) {
        primero = q; // se quedó en el camino: la base todavía no lo tiene
        return http.Response('{}', 504, headers: {'content-type': 'application/json'});
      };
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      await toca(t, 'Guardar');
      Nube.respuestas['rpc/save_site_marks'] = (http.Request q) => http.Response('{}', 504, headers: {'content-type': 'application/json'});
      await mapa(t, e, 'girarMarca', ['c', 180, 30]);
      await toca(t, 'Guardar');
      dice(t, [kNoSabemos]);
      expect(base.una('c')['heading'], 0, reason: 'ninguno de los dos había entrado cuando se mandó el segundo');
      base.guardar(primero);
      expect(base.una('c')['heading'], 90);
      darBase();
      await mapa(t, e, 'girarMarca', ['c', 270, 30]);
      await toca(t, 'Guardar');
      dice(t, ['Guardado. 1 entrada y 1 cámara.'], ['Otra persona']);
      expect(base.una('c')['heading'], 270);
      await cerrarVista(t, e);
    });

    testWidgets('C228 la que nadie tocó vuelve a salir con su rumbo tal como está en la base', (t) async {
      base.una('p')['heading'] = 10.1234; // con más decimales de los que pone la vista
      base.una('c')['range_m'] = 25.4321;
      dar();
      final e = await editar(t);
      await mapa(t, e, 'moverPunto', ['c', 5, 5]);
      entraSinRespuesta();
      await toca(t, 'Guardar');
      darBase();
      await toca(t, 'Guardar');
      dice(t, ['Guardado.'], ['Otra persona']);
      expect((base.una('p')['heading'], base.una('c')['range_m']), (10.1234, 25.4321));
      await cerrarVista(t, e);
    });

    testWidgets('otra persona guardó en medio: se dice y no se guarda nada', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      entraSinRespuesta();
      await toca(t, 'Guardar');
      base
        ..una('p')['name'] = 'Reja'
        ..version = 9;
      darBase();
      final antes = base.guardados.length;
      await toca(t, 'Guardar');
      dice(t, ['Otra persona cambió las entradas y cámaras']);
      expect(base.guardados, hasLength(antes));
      await toca(t, 'Poner lo mío sobre lo nuevo');
      dice(t, ['Lo suyo ya estaba guardado.', 'Reja']);
      await cerrarVista(t, e);
    });
  });

  group('C225 el borrador es de quien lo escribe', () {
    testWidgets('pasa un minuto y sigue igual; salir de la cuenta lo borra', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      base
        ..una('c')['heading'] = 45
        ..version += 1;
      await t.pump(const Duration(seconds: 61));
      await asentar(t);
      expect((e.suya.punto!.rumbo, e.marcas!.last.rumbo), (90, 90));
      await asentarHasta(t, e.salir());
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });

    testWidgets('cambiar de empresa lo borra', (t) async {
      dar(rol: 'super_admin');
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      unawaited(e.elegirEmpresa(e.empresas.firstWhere((x) => x.id != e.empresa!.id)));
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });

    testWidgets('guardó y no pudo volver a leer: lo dice, no deja editar hasta leer, y salir no pregunta', (t) async {
      dar();
      final e = await editar(t);
      await mapa(t, e, 'girarMarca', ['c', 90, 30]);
      Nube.respuestas['rpc/save_site_marks'] = (http.Request q) {
        Nube.caidas.add('rpc/site_marks_view');
        return base.guardar(q);
      };
      await toca(t, 'Guardar');
      dice(t, ['Guardado. No se pudo volver a leer las entradas y cámaras.', 'Reintentar'], [kNoSabemos]);
      await mapa(t, e, 'girarMarca', ['c', 10, 10]);
      expect(e.suya.punto?.rumbo ?? 90, 90);
      Nube.caidas.clear();
      await toca(t, 'Reintentar');
      dice(t, ['Guardado.'], ['No se pudo volver']);
      Nube.caidas.add('rpc/site_marks_view');
      e.salirDeEditar();
      await asentar(t);
      expect(e.edicion, isNull);
      await cerrarVista(t, e);
    });
  });
}
