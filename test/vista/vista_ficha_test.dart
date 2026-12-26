import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/supabase.dart' show kHistoryRows;
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_ficha.dart';
import 'package:saas_dag_app/vista/vista_piezas.dart';

import '../support/layout_check.dart';
import 'apoyo.dart';

/// La foto y los incidentes de un guarda (docs/disenos/vista-foto-e-incidentes.md).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);

  const ana = '1b2c3d4e-0000-4000-8000-00000000000a', beto = '1b2c3d4e-0000-4000-8000-00000000000b';
  const caro = '1b2c3d4e-0000-4000-8000-00000000000c';
  const fotoAna = 'avatars/$ana/uno.png';
  final ahora = DateTime.now();
  DateTime hace(Duration d) => ahora.subtract(d);

  /// Quién es cada uno y dónde está su foto. Como el servidor, solo contesta por quien se le pide.
  ({String id, String? nombre, String? foto}) ficha(String id, String? nombre, {String? foto}) => (id: id, nombre: nombre, foto: foto);
  void fichas(List<({String id, String? nombre, String? foto})> filas) {
    final propia = Nube.respuestas['profiles']; // la sesión pide la suya por la misma ruta: esa trae el rol
    Nube.respuestas['profiles'] = (http.Request q) {
      final p = q.url.queryParameters;
      return '${p['select']}'.contains('role') ? propia : [for (final f in filas) if (p['id']!.contains(f.id)) Respuesta.nombre(f.id, f.nombre)];
    };
    Nube.respuestas['rpc/person_photos'] = (http.Request q) {
      final pide = (jsonDecode(q.body) as Map)['p_ids'] as List;
      return [for (final f in filas) if (pide.contains(f.id)) Respuesta.foto(f.id, f.foto)];
    };
  }

  void sitio(String rol, {List<Map<String, dynamic>>? deTurno}) => contestar(rol: rol, sitios: [
        Respuesta.sitio('s', 'Sitio', deTurno: deTurno ?? [Respuesta.guarda(ana, 'Ana', 'Garita', hace(const Duration(hours: 2)))]),
      ]);

  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
  });

  Future<VistaEstado> abrir(WidgetTester t, {String? guarda = ana, Size tamano = const Size(1280, 2400)}) async {
    final e = await entrarVista(t, tamano: tamano);
    await asentarHasta(t, e.elegir('s'));
    if (guarda != null) e.elegirGuarda(guarda);
    await asentar(t);
    return e;
  }

  Finder foto() => find.byWidgetPredicate((w) => w is RawImage && w.image != null);
  const mensajes = ['No tiene foto', 'No puede ver su foto', 'ya no está guardada', 'no se puede abrir'];
  void soloDice(WidgetTester t, String? cual) {
    final todo = loEscrito(t);
    for (final m in mensajes) {
      expect(todo.contains(m), cual != null && cual.contains(m), reason: m);
    }
    if (cual != null) expect(todo, contains(cual));
  }

  for (final rol in ['company_admin', 'super_admin', 'supervisor']) {
    testWidgets('F2 $rol ve la foto y los incidentes, en la lista y en la ficha', (t) async {
      sitio(rol);
      if (rol == 'super_admin') Nube.respuestas['companies'] = [empresaUno];
      fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
      Nube.respuestas[fotoAna] = Nube.foto;
      Nube.respuestas['site_log'] = [Respuesta.incidente('i', ana, hace(const Duration(hours: 1)), 'Portón abierto', cliente: true)];
      final e = await abrir(t, guarda: null);
      expect(foto(), findsOneWidget);
      expect(find.text('Portón abierto'), findsOneWidget);
      expect(find.text('Ana. Lo ve el cliente'), findsOneWidget);
      e.elegirGuarda(ana);
      await asentar(t);
      expect(foto(), findsOneWidget);
      expect(find.bySemanticsLabel('Foto de Ana'), findsOneWidget);
      expect(find.text('Portón abierto'), findsOneWidget);
      expect(find.text('Lo ve el cliente'), findsOneWidget);
      soloDice(t, null);
      await cerrarVista(t, e);
    });
  }

  testWidgets('F3 y foto C10 monitoreo ve los incidentes y la foto del guarda, en la lista y en la ficha, sin pedir su fila de profiles', (t) async {
    sitio('monitoreo');
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
    Nube.respuestas[fotoAna] = Nube.foto;
    Nube.respuestas['site_log'] = [
      Respuesta.incidente('i', ana, hace(const Duration(hours: 1)), 'Portón abierto'),
      Respuesta.incidente('j', beto, hace(const Duration(hours: 2)), 'Lámpara quemada'),
    ];
    final e = await abrir(t, guarda: null);
    expect(find.text('Quien lo reportó no está de turno aquí ahora'), findsOneWidget);
    expect(foto(), findsOneWidget);
    e.elegirGuarda(ana);
    await asentar(t);
    expect(foto(), findsOneWidget);
    soloDice(t, null);
    expect(find.text('Portón abierto'), findsOneWidget);
    expect(find.text('Lámpara quemada'), findsNothing);
    expect(Nube.veces('profiles'), 1, reason: 'solo la suya, al entrar');
    await cerrarVista(t, e);
  });

  for (final (rol, sin, borrada, danada) in [
    (
      'company_admin',
      'No tiene foto. Se sube en su ficha, en la app de siempre.',
      'Su foto ya no está guardada. Súbala otra vez en su ficha, en la app de siempre.',
      'Su foto no se puede abrir. Súbala otra vez en su ficha, en la app de siempre.',
    ),
    for (final rol in ['supervisor', 'monitoreo']) (
      rol,
      'No tiene foto. Pídale a la administración que la suba.',
      'Su foto ya no está guardada. Pídale a la administración que la suba otra vez.',
      'Su foto no se puede abrir. Pídale a la administración que la suba otra vez.',
    ),
  ]) {
    for (final (caso, contesta, mensaje) in [
      ('F4 sin foto', null, sin),
      ('F5b el archivo no está', Nube.sinFoto(400, 'not_found'), borrada),
      ('F9 el archivo está dañado', http.Response('esto no es una imagen', 200), danada),
    ]) {
      testWidgets('$caso (foto C11), $rol: su mensaje, la figura lisa, y no se vuelve a pedir', (t) async {
        sitio(rol);
        fichas([ficha(ana, 'Ana', foto: contesta == null ? null : '$ana/uno.png')]);
        Nube.respuestas[fotoAna] = contesta;
        final e = await abrir(t);
        soloDice(t, mensaje);
        expect(foto(), findsNothing);
        expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
        expect(find.text('Reintentar'), findsNothing);
        await e.cargarYa(t);
        expect(Nube.veces(fotoAna), contesta == null ? 0 : 1, reason: mensaje);
        await cerrarVista(t, e);
      });
    }
  }

  for (final (rol, mensaje) in [
    ('supervisor', 'No puede ver su foto: no es un guarda asignado a sus sitios. Pídala a la administración.'),
    ('monitoreo',
      'No puede ver su foto: a monitoreo se le muestra solo la de los guardas activos, y con el módulo Monitoreo encendido. Pídala a la administración.'),
    ('company_admin',
      'No puede ver su foto: la base no le da la ficha de esta persona. Búsquela en Personal, en la app de siempre. Si no aparece ahí, no es de esta empresa: revise quién la puso de turno.'),
  ]) {
    testWidgets('F4b (foto C11) $rol: de quien la base no le muestra la foto dice que no puede verla, no que no tiene', (t) async {
      sitio(rol);
      fichas([]);
      final e = await abrir(t);
      soloDice(t, mensaje);
      await cerrarVista(t, e);
    });
  }

  for (final (caso, rol, caidas, dice) in [
    ('monitoreo, que no pide nombres', 'monitoreo', ['rpc/person_photos'], 'las fotos'),
    ('administrador, sin ninguna de las dos', 'company_admin', ['rpc/person_photos', 'nombres'], 'los nombres y las fotos'),
    ('administrador, solo sin las fotos', 'company_admin', ['rpc/person_photos'], 'las fotos'),
    ('administrador, solo sin los nombres', 'company_admin', ['nombres'], 'los nombres'),
  ]) {
    testWidgets('foto C11 si la base no contesta se dice qué faltó, con Reintentar, y nunca "No tiene foto": $caso', (t) async {
      sitio(rol);
      fichas([ficha(ana, 'Ana')]);
      if (caidas.contains('nombres')) {
        final buena = Nube.respuestas['profiles'] as Function;
        Nube.respuestas['profiles'] = (http.Request q) => '${q.url.queryParameters['select']}'.contains('role') ? buena(q) : http.Response('{}', 500);
      }
      Nube.caidas.addAll(caidas);
      final e = await abrir(t);
      expect(loEscrito(t), contains('No se pudo actualizar: $dice.'));
      expect(find.text('Reintentar'), findsOneWidget);
      soloDice(t, caidas.contains('rpc/person_photos') ? null : 'No tiene foto. Se sube en su ficha, en la app de siempre.');
      await cerrarVista(t, e);
    });
  }

  for (final (nombre, contesta) in [
    ('error del servidor', http.Response('<html>', 502)),
    ('permiso malo', Nube.sinFoto(400, 'Bucket not found')),
    ('muda', (http.Request _) => Completer<Object?>().future),
  ]) {
    testWidgets('F5 la foto sin respuesta ($nombre): se dice, lo demás sigue, y Reintentar la trae', (t) async {
      sitio('company_admin');
      fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
      Nube.respuestas[fotoAna] = contesta;
      final e = await abrir(t);
      if (nombre == 'muda') await t.pump(const Duration(seconds: 26));
      await asentar(t);
      expect(loEscrito(t), contains('No se pudo actualizar: la foto.'), reason: nombre);
      soloDice(t, null);
      expect(find.text('Ninguno en 30 días.'), findsOneWidget, reason: nombre);
      Nube.respuestas[fotoAna] = Nube.foto;
      await t.tap(find.text('Reintentar'));
      await asentar(t);
      await asentar(t);
      expect(foto(), findsOneWidget, reason: nombre);
      expect(find.text('Reintentar'), findsNothing, reason: nombre);
      await cerrarVista(t, e);
    });
  }

  group('con cuatro de turno', () {
    const dina = '1b2c3d4e-0000-4000-8000-00000000000d';
    const todos = [(ana, 'Ana', 3), (beto, 'Beto', 4), (caro, 'Caro', 5), (dina, 'Dina', 6)];
    String ruta(String id) => 'avatars/$id/uno.png';
    void cuatro() {
      sitio('company_admin',
          deTurno: [for (final (id, nombre, _) in todos) Respuesta.guarda(id, nombre, 'Puesto de $nombre', hace(const Duration(hours: 2)))]);
      fichas([for (final (id, nombre, _) in todos) ficha(id, nombre, foto: '$id/uno.png')]);
      for (final (id, _, ancho) in todos) {
        Nube.respuestas[ruta(id)] = Nube.fotoDe(ancho);
      }
    }

    /// El ancho de la foto que se ve junto a esa persona. Nulo: la figura lisa.
    int? junto(WidgetTester t, String id) {
      final i = find.descendant(of: find.byWidgetPredicate((w) => w is RetratoDe && w.guarda.id == id), matching: find.byType(RawImage));
      return i.evaluate().isEmpty ? null : t.widget<RawImage>(i).image?.width;
    }

    testWidgets('F2 cada quien con su foto, y se piden de dos en dos hasta la última', (t) async {
      cuatro();
      final sueltas = {for (final (id, _, _) in todos) id: Completer<Object?>()};
      for (final (id, _, _) in todos) {
        Nube.respuestas[ruta(id)] = (http.Request _) => sueltas[id]!.future;
      }
      List<String> pedidas() => [for (final (id, _, _) in todos) if (Nube.veces(ruta(id)) > 0) id];
      final e = await abrir(t, guarda: null);
      expect(pedidas(), [ana, beto]);
      sueltas[beto]!.complete(Nube.fotoDe(4));
      await asentar(t);
      expect(pedidas(), [ana, beto, caro]);
      expect((junto(t, ana), junto(t, beto)), (null, 4));
      for (final (id, _, ancho) in todos) {
        if (id != beto) sueltas[id]!.complete(Nube.fotoDe(ancho));
      }
      await asentar(t);
      for (final (id, nombre, ancho) in todos) {
        expect(junto(t, id), ancho, reason: '$nombre en la lista');
      }
      for (final (id, nombre, ancho) in todos) {
        e.elegirGuarda(id);
        await asentar(t);
        expect(junto(t, id), ancho, reason: 'la ficha de $nombre');
        expect(Nube.veces(ruta(id)), 1);
      }
      await cerrarVista(t, e);
    });

    testWidgets('F5 la franja dice de quién falta la foto, o cuántas; la ficha de cada uno, solo la suya', (t) async {
      cuatro();
      Nube.respuestas[ruta(beto)] = http.Response('<html>', 502);
      final e = await abrir(t, guarda: null);
      expect(loEscrito(t), contains('No se pudo actualizar: la foto de Beto.'));
      e.elegirGuarda(ana);
      await asentar(t);
      expect(find.text('Reintentar'), findsNothing);
      e.elegirGuarda(beto);
      await asentar(t);
      expect(loEscrito(t), contains('No se pudo actualizar: la foto.'));
      Nube.respuestas['avatars/$dina/dos.png'] = http.Response('<html>', 502);
      fichas([
        for (final (id, nombre, _) in todos) ficha(id, nombre, foto: id == dina ? '$id/dos.png' : '$id/uno.png'),
      ]);
      e.elegirGuarda(null);
      await e.cargarYa(t);
      expect(loEscrito(t), contains('No se pudo actualizar: 2 fotos.'));
      expect(junto(t, dina), 6, reason: 'cambió su foto y la nueva no contesta: sigue la que se veía');
      await cerrarVista(t, e);
    });
  });

  testWidgets('F4b de quien acaba de entrar de turno no se afirma nada hasta que la base conteste', (t) async {
    sitio('supervisor');
    fichas([ficha(ana, 'Ana')]);
    final e = await abrir(t);
    sitio('supervisor', deTurno: [
      Respuesta.guarda(ana, 'Ana', 'Garita', hace(const Duration(hours: 2))),
      Respuesta.guarda(beto, 'Beto', 'Portón', hace(Duration.zero)),
    ]);
    final tarde = Completer<Object?>();
    Nube.respuestas['rpc/person_photos'] = (http.Request _) => tarde.future;
    unawaited(e.cargar());
    await asentar(t);
    e.elegirGuarda(beto);
    await asentar(t);
    expect(loEscrito(t), contains('Beto'));
    soloDice(t, null);
    tarde.complete([Respuesta.foto(ana, null), Respuesta.foto(beto, null)]);
    await asentar(t);
    soloDice(t, 'No tiene foto. Pídale a la administración que la suba.');
    await cerrarVista(t, e);
  });

  testWidgets('F5 Reintentar dice "Actualizando…" hasta que la foto termine; la actualización de cada minuto no la espera', (t) async {
    sitio('company_admin');
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
    Nube.respuestas[fotoAna] = http.Response('<html>', 502);
    final e = await abrir(t);
    var tarde = Completer<Object?>();
    Nube.respuestas[fotoAna] = (http.Request _) => tarde.future;
    await t.tap(find.text('Reintentar'));
    await asentar(t);
    await t.pump(const Duration(seconds: 10));
    expect((find.text('Actualizando…').evaluate().length, find.text('Reintentar').evaluate().length), (1, 0));
    var lista = false;
    unawaited(e.cargar().then((_) => lista = true));
    await asentar(t);
    expect(lista, isTrue);
    expect(find.text('Actualizando…'), findsOneWidget);
    // Si otra vez no contesta, se puede volver a tocar.
    await t.pump(const Duration(seconds: 26));
    await asentar(t);
    expect(find.text('Reintentar'), findsOneWidget);
    tarde = Completer<Object?>();
    await t.tap(find.text('Reintentar'));
    await asentar(t);
    expect(find.text('Actualizando…'), findsOneWidget);
    tarde.complete(Nube.foto);
    await asentar(t);
    expect((find.text('Actualizando…').evaluate().length, foto().evaluate().length), (0, 1));
    await cerrarVista(t, e);
  });

  testWidgets('El lector de pantalla lee el título de una parte solo, sin lo que trae debajo', (t) async {
    final voz = t.ensureSemantics();
    sitio('company_admin');
    final e = await abrir(t);
    const titulo = 'Incidentes que reportó en este sitio, últimos 30 días';
    expect(t.getSemantics(find.text(titulo)).label, titulo);
    await cerrarVista(t, e);
    voz.dispose();
  });

  testWidgets('F5 si no cargan las fichas no se afirma que no tiene foto, y lo ya visto se conserva', (t) async {
    sitio('company_admin');
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png'), ficha(beto, 'Beto')]);
    Nube.respuestas[fotoAna] = Nube.foto;
    Nube.respuestas['site_log'] = [Respuesta.incidente('i', beto, hace(const Duration(hours: 1)), 'Portón abierto')];
    final buena = Nube.respuestas['profiles'];
    Nube.respuestas['profiles'] =
        (http.Request q) => '${q.url.queryParameters['select']}'.contains('role') ? (buena as Function)(q) : http.Response('{}', 500);
    Nube.caidas.add('rpc/person_photos');
    final e = await abrir(t);
    soloDice(t, null);
    expect(loEscrito(t), contains('No se pudo actualizar: los nombres y las fotos.'));
    Nube.respuestas['profiles'] = buena;
    Nube.caidas.clear();
    await e.cargarYa(t);
    expect(foto(), findsOneWidget);
    Nube.caidas.addAll(['profiles', 'rpc/person_photos']);
    await e.cargarYa(t);
    expect(foto(), findsOneWidget);
    e.elegirGuarda(null);
    await asentar(t);
    expect(find.text('Beto'), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('F6 si fallan los incidentes se dice, nunca "Ninguno", y los que se veían siguen', (t) async {
    sitio('company_admin');
    Nube.caidas.add('site_log');
    final e = await abrir(t);
    expect(loEscrito(t), allOf(contains('No se pudo actualizar: los incidentes.'), isNot(contains('Ninguno'))));
    Nube.caidas.clear();
    Nube.respuestas['site_log'] = [Respuesta.incidente('i', ana, hace(const Duration(hours: 1)), 'Portón abierto')];
    await e.cargarYa(t);
    expect(find.text('Portón abierto'), findsOneWidget);
    expect(find.text('Reintentar'), findsNothing);
    Nube.caidas.add('site_log');
    await e.cargarYa(t);
    expect(find.text('Portón abierto'), findsOneWidget);
    expect(loEscrito(t), contains('No se pudo actualizar: los incidentes.'));
    Nube.caidas.clear();
    Nube.respuestas['site_log'] = [];
    await e.cargarYa(t);
    expect(find.text('Ninguno en 30 días.'), findsOneWidget);
    e.elegirGuarda(null);
    await asentar(t);
    expect(find.text('Ninguno en 24 horas.'), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('F7 y F7b el filtro va en la petición: el servidor escoge los incidentes, no la pantalla', (t) async {
    sitio('company_admin');
    late Uri pedida;
    Nube.respuestas['site_log'] = (http.Request q) {
      pedida = q.url;
      return [];
    };
    final e = await abrir(t);
    final q = pedida.queryParameters;
    expect(q['select']!.replaceAll(' ', ''), 'id,author_id,body,happened_at,client_visible');
    expect(q['site_id'], 'eq.s');
    expect(q['or'], '(category.eq.incidente,converted_at.not.is.null)');
    expect(q['order'], startsWith('happened_at.desc'));
    expect(q['limit'], '$kHistoryRows');
    final desde = DateTime.parse(q['happened_at']!.replaceFirst('gte.', ''));
    expect(desde.difference(ahora.toUtc().subtract(const Duration(days: 30))).inMinutes.abs(), lessThan(2));
    await cerrarVista(t, e);
  });

  for (final rol in ['company_admin', 'supervisor']) {
    testWidgets('F7c $rol: quien ya no está de turno sale con su nombre; si la base no lo da, se dice', (t) async {
      sitio(rol);
      fichas([ficha(ana, 'Ana'), ficha(beto, 'Beto')]);
      Nube.respuestas['site_log'] = [
        Respuesta.incidente('i', beto, hace(const Duration(hours: 1)), 'Portón abierto'),
        Respuesta.incidente('j', caro, hace(const Duration(hours: 2)), 'Lámpara quemada'),
        Respuesta.incidente('k', beto, hace(const Duration(hours: 30)), 'De antier'),
      ];
      final e = await abrir(t, guarda: null);
      expect(find.text('Beto'), findsOneWidget, reason: rol);
      expect(find.text('Quien lo reportó no está de turno aquí ahora'), findsOneWidget, reason: rol);
      expect(find.text('De antier'), findsNothing, reason: 'el sitio muestra 24 horas');
      await cerrarVista(t, e);
    });
  }

  for (final (cuantos, boton) in [(5, null), (6, 'Ver el otro'), (8, 'Ver los otros 3')]) {
    testWidgets('F8 con $cuantos incidentes salen cinco, y los demás se abren ahí mismo, en la persona y en el sitio', (t) async {
      sitio('company_admin');
      Nube.respuestas['site_log'] = [
        for (var i = 0; i < cuantos; i++) Respuesta.incidente('i$i', ana, hace(Duration(minutes: i + 1)), 'Incidente $i'),
      ];
      final e = await abrir(t);
      for (final g in [ana, null]) {
        e.elegirGuarda(g);
        await asentar(t);
        expect(find.textContaining('Incidente '), findsNWidgets(5));
        expect(find.textContaining('Ver '), boton == null ? findsNothing : findsOneWidget);
        if (boton == null) continue;
        await t.tap(find.text(boton));
        await asentar(t);
        expect(find.textContaining('Incidente '), findsNWidgets(cuantos));
        expect(find.textContaining('más antiguos'), findsNothing);
      }
      await cerrarVista(t, e);
    });
  }

  testWidgets('F8 con el tope de filas no se dice cuántos ni "Ninguno en 30 días"', (t) async {
    sitio('company_admin');
    const viejos = 'Puede haber más antiguos que no salen aquí.';
    List<Map<String, dynamic>> tope(int deAna, Duration cada) => [
          for (var i = 0; i < kHistoryRows; i++) Respuesta.incidente('i$i', i < deAna ? ana : beto, hace(cada * (i + 1)), 'Incidente $i'),
        ];
    Nube.respuestas['site_log'] = tope(7, const Duration(minutes: 1));
    final e = await abrir(t, tamano: const Size(1280, 3000));
    expect(find.text(viejos), findsNothing);
    await t.tap(find.text('Ver los demás'));
    await asentar(t);
    expect(find.textContaining('Incidente '), findsNWidgets(7));
    expect(find.text(viejos), findsOneWidget);
    Nube.respuestas['site_log'] = tope(0, const Duration(minutes: 1));
    await e.cargarYa(t);
    expect(find.text('Ninguno entre los más recientes del sitio.'), findsOneWidget);
    expect(find.text('Ninguno en 30 días.'), findsNothing);
    // En el sitio, si lo último que llegó ya pasa de 24 horas, no falta ninguno.
    Nube.respuestas['site_log'] = tope(0, const Duration(hours: 1));
    await e.cargarYa(t);
    e.elegirGuarda(null);
    await asentar(t);
    expect(find.text('Ver los otros 18'), findsOneWidget);
    await cerrarVista(t, e);
  });

  testWidgets('F10 y F11 la foto se pide una vez, otra si cambia, y se suelta al salir de turno y al salir de la cuenta', (t) async {
    sitio('company_admin');
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
    Nube.respuestas[fotoAna] = Nube.foto;
    Nube.respuestas['avatars/$ana/dos.png'] = Nube.foto;
    Nube.respuestas['site_log'] = [Respuesta.incidente('i', ana, hace(const Duration(hours: 1)), 'Portón abierto')];
    final e = await abrir(t);
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 60));
      await asentar(t);
    }
    expect(Nube.veces('site_log'), greaterThan(3));
    expect(Nube.veces(fotoAna), 1);
    sitio('company_admin');
    fichas([ficha(ana, 'Ana', foto: '$ana/dos.png')]);
    await e.cargarYa(t);
    expect((Nube.veces(fotoAna), Nube.veces('avatars/$ana/dos.png')), (1, 1));
    expect(foto(), findsOneWidget);

    sitio('company_admin', deTurno: []);
    await e.cargarYa(t);
    expect(e.fotos.de(ana), isNull);
    expect(find.text('Ya no está de turno en este sitio.'), findsOneWidget);
    expect(find.text('Portón abierto'), findsNothing);

    sitio('company_admin');
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
    await e.cargarYa(t);
    expect(e.fotos.de(ana)?.imagen, isNotNull);
    unawaited(e.salir());
    await asentar(t);
    expect(e.fotos.de(ana), isNull);
    expect((e.ficha.incidentes.length, e.ficha.nombres.length, e.ficha.fotos.length), (0, 0, 0));
    await cerrarVista(t, e);
  });

  testWidgets('F10 una foto que llega tarde, ya con otra empresa, no se queda', (t) async {
    sitio('super_admin');
    Nube.respuestas['companies'] = [empresaUno, Respuesta.empresa('e2', 'Empresa Dos')];
    fichas([ficha(ana, 'Ana', foto: '$ana/uno.png')]);
    final tarde = Completer<Object?>();
    Nube.respuestas[fotoAna] = (http.Request _) => tarde.future;
    final e = await abrir(t);
    expect(Nube.veces(fotoAna), 1);
    unawaited(e.elegirEmpresa(e.empresas.last));
    await asentar(t);
    tarde.complete(Nube.foto);
    await asentar(t);
    expect(e.fotos.de(ana), isNull);
    await cerrarVista(t, e);
  });

  testWidgets('F12 a 360 px un incidente de 2,000 letras se corta en cuatro renglones, se abre entero y nada se sale', (t) async {
    sitio('company_admin');
    fichas([ficha(ana, 'Ana')]);
    final largo = 'Se encontró la puerta abierta. ' * 65;
    Nube.respuestas['site_log'] = [
      Respuesta.incidente('i', ana, hace(const Duration(days: 2)), largo, cliente: true),
      Respuesta.incidente('j', ana, hace(const Duration(days: 3)), null),
    ];
    final e = await abrir(t, tamano: const Size(360, 800));
    e.ponerHoja(2);
    await asentar(t);
    await t.scrollUntilVisible(find.text('Ver completo'), 100,
        scrollable: find.byType(Scrollable).last, duration: const Duration(milliseconds: 5));
    final corto = t.getSize(find.byType(TextoLargo).first).height;
    expect(narrowTexts(t), isEmpty);
    await t.tap(find.text('Ver completo'));
    await asentar(t);
    expect(t.getSize(find.byType(TextoLargo).first).height, greaterThan(corto * 4));
    await t.scrollUntilVisible(find.text('Sin descripción.'), 200,
        scrollable: find.byType(Scrollable).last, duration: const Duration(milliseconds: 5));
    expect(narrowTexts(t), isEmpty);
    expect(t.takeException(), isNull);
    await cerrarVista(t, e);
  });

  testWidgets('foto C11 si la base contestó y a la siguiente vez no, no sigue diciendo que no tiene foto', (t) async {
    sitio('monitoreo');
    fichas([ficha(ana, 'Ana')]);
    final e = await abrir(t);
    soloDice(t, 'No tiene foto. Pídale a la administración que la suba.');
    Nube.caidas.add('rpc/person_photos');
    await e.cargarYa(t);
    soloDice(t, null);
    expect(loEscrito(t), contains('No se pudo actualizar: las fotos.'));
    await cerrarVista(t, e);
  });

  testWidgets('foto C11 si faltan solo los nombres no dice que quien lo reportó no está de turno', (t) async {
    sitio('company_admin');
    fichas([ficha(ana, 'Ana')]);
    Nube.respuestas['site_log'] = [Respuesta.incidente('i', beto, hace(const Duration(hours: 1)), 'Portón abierto')];
    final buena = Nube.respuestas['profiles'] as Function;
    Nube.respuestas['profiles'] = (http.Request q) => '${q.url.queryParameters['select']}'.contains('role') ? buena(q) : http.Response('{}', 500);
    final e = await abrir(t, guarda: null);
    expect(find.text('Portón abierto'), findsOneWidget);
    expect(find.text('Quien lo reportó no está de turno aquí ahora'), findsNothing);
    await cerrarVista(t, e);
  });
}

extension on VistaEstado {
  Future<void> cargarYa(WidgetTester t) async {
    await asentarHasta(t, cargar());
  }
}
