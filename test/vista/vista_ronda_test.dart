import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';
import 'package:saas_dag_app/vista/vista_ronda.dart';

import 'apoyo.dart';

/// "Ver su ronda" (docs/disenos/vista-ver-su-ronda.md): cada mensaje en su caso, y el reproductor.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);

  // Las cuatro de la tarde de hoy: la hora que se lee no depende de cuándo corre la prueba.
  final hoy = DateTime.now(), cuatro = DateTime(hoy.year, hoy.month, hoy.day, 16);
  DateTime a(int minuto) => cuatro.add(Duration(minutes: minuto));
  late DateTime ya;
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
    ya = a(10);
  });

  Map<String, dynamic> leido(String nombre, int minuto, {String por = 'juan', bool tarde = false, bool lejos = false}) =>
      Respuesta.deRonda(nombre, hora: a(minuto), por: por, tarde: tarde, lejos: lejos);
  final falta = Respuesta.deRonda;
  Map<String, dynamic> ronda(List<Map<String, dynamic>> puntos,
          {String id = 'r', String? guarda = 'juan', String? puesto = 'Garita', String estado = 'done', int empieza = 0, bool enEspera = false, int? total, bool? alerta}) =>
      Respuesta.ronda(id, guarda, a(empieza), puesto: puesto, estado: estado, enEspera: enEspera, total: total, alerta: alerta, puntos: puntos);
  void dar({String rol = 'company_admin', List<Map<String, dynamic>> rondas = const [], String estado = 'encendidas', bool porPuesto = true, bool manages = true, bool conPuntos = true}) {
    contestar(rol: rol, sitios: [
      Respuesta.sitio('s', 'Los Pinos', deTurno: [Respuesta.guarda('juan', 'Juan', 'Garita', a(-60)), Respuesta.guarda('pedro', 'Pedro', 'Portón', a(-60))]),
    ]);
    Nube.respuestas['rpc/site_rounds'] =
        Respuesta.rondas(estado: estado, porPuesto: porPuesto, manages: manages, rondas: rondas, puntos: [if (conPuntos) Respuesta.punto('p', 'Parque', 14.6, -90.5, puesto: 'Garita')]);
  }

  Future<VistaEstado> abrir(WidgetTester t, {String guarda = 'juan'}) async {
    final e = await entrarVista(t, tamano: const Size(1280, 2600), ahora: () => ya);
    unawaited(e.elegir('s'));
    await asentar(t);
    e.elegirGuarda(guarda);
    await asentar(t);
    return e;
  }

  /// Abre la ronda del guarda y la deja en el final.
  Future<VistaEstado> abrirRonda(WidgetTester t, {String guarda = 'juan'}) async {
    final e = await abrir(t, guarda: guarda);
    await t.tap(find.text('Ver su ronda'));
    await t.pump();
    e.moverRonda(1);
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

  final seis = ['Muro', 'Esquina', 'Parque', 'Cisterna', 'Portón', 'Garita'];

  group('C14 abierta', () {
    testWidgets('a medias: cuántos van, el último, el plazo y que la línea no es el camino', (t) async {
      dar(rondas: [ronda(estado: 'pending', [for (final (i, n) in seis.indexed) i < 3 ? leido(n, 2 + i * 3) : falta(n)])]);
      final e = await abrirRonda(t);
      dice(t, ['3 de 6 puntos', 'Ronda de Garita, 4:00 PM. Los Pinos', 'Leyó Parque', 'Tiene hasta las 4:30 PM. Si no la termina, se avisa a su supervisor.', kNoEsElCamino, 'Falta'],
          ['No lo leyó', 'Ronda completa', 'Le toca ahora']);
      await cerrarVista(t, e);
    });

    testWidgets('sin ninguna lectura', (t) async {
      dar(rondas: [ronda(estado: 'pending', [for (final n in seis) falta(n)])]);
      final e = await abrirRonda(t);
      dice(t, ['0 de 6 puntos', 'Todavía no lee ningún punto.', 'Tiene hasta las 4:30 PM.'], ['No hizo la ronda']);
      await cerrarVista(t, e);
    });

    for (final (nombre, minuto, enEspera, si) in [
      ('más de 5 minutos sin leer', 14, false, 'Sin lecturas desde Parque.\nSe queda en el último punto que leyó: no se sabe por dónde va.'),
      ('recién vencida', 32, false, 'El plazo terminó a las 4:30 PM. Se espera 5 minutos por si llega algo sin señal.'),
      ('vencida y nadie la cerró', 36, false,
          'El plazo terminó a las 4:30 PM y la ronda sigue abierta: el sistema debió cerrarla a las 4:35 PM. Si no cambia en unos minutos, avise a SaaS-DAG.'),
      ('en espera, aunque esté vencida', 50, true, 'En espera: su teléfono no reporta. Se revisa cuando vuelva.'),
    ]) {
      testWidgets(nombre, (t) async {
        ya = a(minuto);
        dar(rondas: [ronda(estado: 'pending', enEspera: enEspera, [leido('Muro', 2), leido('Parque', 8), falta('Cisterna')])]);
        final e = await abrirRonda(t);
        dice(t, [si]);
        await cerrarVista(t, e);
      });
    }
  });

  group('C14 terminada', () {
    final todos = [for (final (i, n) in seis.indexed) leido(n, 3 + i * 3)];
    for (final (nombre, r, si, no) in [
      ('completa', ronda(todos), ['6 de 6 puntos', 'Ronda completa', '6 puntos en 18 min.'], ['Le toca ahora', 'Faltó']),
      ('faltó uno', ronda(estado: 'missed', [...todos.take(5), falta('Cisterna')]), ['5 de 6 puntos', 'Le toca ahora', 'Faltó Cisterna. Pregunte a Juan por qué.', 'No lo leyó'], ['Ronda completa']),
      // La base la dio por hecha y le falta un punto: manda el punto, no cómo quedó anotada.
      ('dada por hecha con un punto sin leer', ronda([...todos.take(5), falta('Cisterna')]), ['Faltó Cisterna'], ['Ronda completa']),
      ('faltaron dos', ronda(estado: 'missed', [...todos.take(4), falta('Portón'), falta('Garita')]), ['Faltaron 2 puntos. Pregunte a Juan por qué.'], ['Ronda completa']),
      ('ninguno', ronda(estado: 'missed', [for (final n in seis) falta(n)]), ['0 de 6 puntos', 'No hizo la ronda. Pregunte a Juan por qué.'], ['Ronda completa']),
      ('uno no contó', ronda(estado: 'missed', [...todos.take(5), falta('Cisterna', porque: 'lejos', por: 'juan')]), ['Cisterna no contó. Vea por qué en la lista de puntos.', 'No contó'], ['Faltó', 'No lo leyó']),
      ('dos no contaron', ronda(estado: 'missed', [...todos.take(4), falta('Portón', porque: 'lejos'), falta('Garita', porque: 'lejos')]), ['2 puntos no contaron'], ['Faltaron']),
      ('uno no contó y otro ni lo leyó', ronda(estado: 'missed', [...todos.take(4), falta('Portón', porque: 'lejos'), falta('Garita')]), ['Faltó Garita. Pregunte a Juan por qué.', 'No contó', 'No lo leyó'], ['Ronda completa']),
      ('llegó después del plazo, con su alerta abierta', ronda(estado: 'missed', alerta: true, todos),
          ['Los puntos llegaron después del plazo, por falta de señal. Los leyó a tiempo. Falta revisar su alerta.', 'Le toca ahora'], ['Faltó']),
      ('llegó después del plazo, con su alerta cerrada', ronda(estado: 'missed', alerta: false, todos), ['Los leyó a tiempo. Su alerta ya está cerrada.'], ['Le toca ahora', 'Falta revisar']),
      ('le faltó un punto que ya no está', ronda(estado: 'missed', total: 7, todos), ['6 de 7 puntos', 'Faltó 1 punto que ya no está en el recorrido.'], ['Ronda completa']),
    ]) {
      testWidgets(nombre, (t) async {
        ya = a(90);
        dar(rondas: [r]);
        final e = await abrirRonda(t);
        dice(t, [...si, kNoEsElCamino], no);
        await cerrarVista(t, e);
      });
    }
  });

  testWidgets('C14 por qué no contó cada punto, y lo que se dice de los que sí', (t) async {
    ya = a(90);
    dar(rondas: [
      ronda(estado: 'missed', [
        leido('Muro', 2, tarde: true),
        leido('Esquina', 4, por: 'pedro'),
        leido('Parque', 6, por: 'otro'),
        leido('Fuente', 8, lejos: true),
        falta('Cisterna', porque: 'lejos', por: 'juan'),
        falta('Tanque', porque: 'ubicacion_falsa', por: 'juan'),
        falta('Portón', porque: 'hora_vieja', por: 'juan'),
        falta('Garita', porque: 'otro_puesto', por: 'pedro'),
      ]),
    ]);
    final e = await abrirRonda(t);
    dice(t, [
      'Llegó tarde, sin señal; lo leyó Juan.',
      'Lo leyó Pedro.',
      'Lo leyó otro guarda.',
      'Lo leyó lejos de su lugar. En este sitio cuenta.',
      'Lo leyó lejos de su lugar: no cuenta.',
      'Su teléfono dio una ubicación falsa: no cuenta. Hay una alerta.',
      'Llegó tarde una lectura y no se pudo comprobar su hora: no cuenta, y no se sabe de qué ronda es. Hay una alerta.',
      'Lo leyó Pedro, que no tenía este puesto: no cuenta.',
    ]);
    await cerrarVista(t, e);
  });

  testWidgets('C14 lo que no se puede dibujar se dice, con su nombre', (t) async {
    ya = a(90);
    dar(rondas: [
      ronda([
        Respuesta.deRonda('Muro', hora: a(2), por: 'juan', lat: null, lng: null),
        Respuesta.deRonda('Finca', hora: a(4), por: 'juan', lat: 15.6),
      ]),
    ]);
    final e = await abrirRonda(t);
    dice(t, ['No sale en el mapa: Muro no tiene ubicación guardada.', 'No sale en el mapa: Finca queda lejos del sitio.']);
    await cerrarVista(t, e);
  });

  group('C14 sin ronda que ver', () {
    const enciende = 'Se encienden en Editar recorridos, en la ficha del sitio.', pida = 'Pídale al administrador que las encienda.';
    for (final (rol, estado, manages, si) in [
      ('company_admin', 'apagadas', true, 'Las rondas de este sitio están apagadas. $enciende'),
      ('supervisor', 'apagadas', true, 'Las rondas de este sitio están apagadas. $enciende'),
      ('supervisor', 'apagadas', false, 'Las rondas de este sitio están apagadas. $pida'),
      ('monitoreo', 'apagadas', false, 'Las rondas de este sitio están apagadas. $pida'),
      ('company_admin', 'sin_modulo', false, 'Esta empresa no tiene el módulo Rondas. Pídalo a SaaS-DAG.'),
      ('monitoreo', 'sin_modulo', false, 'Esta empresa no tiene el módulo Rondas. Pídaselo al administrador.'),
      ('monitoreo', 'encendidas', false, 'No tiene rondas en las últimas 24 horas.'),
    ]) {
      testWidgets('$rol, $estado${manages ? '' : ', sin poder encenderlas'}', (t) async {
        dar(rol: rol, estado: estado, manages: manages, conPuntos: estado != 'sin_modulo');
        final e = await abrir(t);
        dice(t, [si], ['Ver su ronda', 'No se pudo actualizar']);
        await cerrarVista(t, e);
      });
    }

    for (final (porPuesto, si) in [(true, 'Este puesto no tiene recorrido.'), (false, 'Este sitio no tiene puntos de ronda.')]) {
      testWidgets('sin puntos: $si', (t) async {
        dar(porPuesto: porPuesto, conPuntos: false);
        final e = await abrir(t);
        dice(t, [si], ['Ver su ronda']);
        await cerrarVista(t, e);
      });
    }

    testWidgets('las apagaron después de hacer una: se dice y el botón sigue', (t) async {
      dar(estado: 'apagadas', rondas: [ronda([leido('Muro', 2)])]);
      final e = await abrir(t);
      dice(t, ['Las rondas de este sitio están apagadas.', 'Ver su ronda']);
      await cerrarVista(t, e);
    });

    testWidgets('la base no contestó: se dice con Reintentar, y nunca "no tiene"', (t) async {
      dar(rondas: [ronda([leido('Muro', 2)])]);
      Nube.caidas.add('rpc/site_rounds');
      final e = await abrir(t);
      dice(t, ['No se pudo actualizar: la ronda.', 'Reintentar'], ['Ver su ronda', 'no tiene recorrido', 'No tiene rondas']);
      Nube.caidas.clear();
      await t.tap(find.text('Reintentar').first);
      await asentar(t);
      dice(t, ['Ver su ronda'], ['No se pudo actualizar']);
      await cerrarVista(t, e);
    });
  });

  testWidgets('C15 el botón abre la más nueva; Volver y el botón atrás regresan al guarda, y de ahí al sitio', (t) async {
    ya = a(90);
    dar(rondas: [ronda(id: 'nueva', empieza: 60, [leido('Muro', 62)]), ronda(id: 'vieja', [leido('Muro', 2)])]);
    final e = await abrirRonda(t);
    expect(e.rondaElegida, 'nueva');
    dice(t, ['Rondas de las últimas 24 horas']);
    await t.tap(find.text('4:00 PM'));
    await asentar(t);
    expect(e.rondaElegida, 'vieja');
    await t.tap(find.text('Juan').first);
    await asentar(t);
    expect((e.rondaElegida, e.guardaElegido), (null, 'juan'));
    dice(t, ['Ver su ronda']);
    e.elegirRonda('nueva');
    e.atras!();
    expect((e.rondaElegida, e.guardaElegido), (null, 'juan'));
    e.atras!();
    expect((e.guardaElegido, e.elegido), (null, 's'));
    await cerrarVista(t, e);
  });

  testWidgets('C15 una sola ronda por sitio: el botón sale aunque su puesto no tenga puntos, y dice quién la lleva', (t) async {
    dar(porPuesto: false, conPuntos: false, rondas: [ronda(puesto: null, guarda: 'pedro', estado: 'pending', [leido('Muro', 2, por: 'pedro'), falta('Parque')])]);
    final e = await abrir(t);
    dice(t, ['La ronda de todo el sitio la lleva Pedro.', 'Ver su ronda'], ['Este puesto no tiene recorrido.']);
    await t.tap(find.text('Ver su ronda'));
    await t.pump();
    dice(t, ['Ronda de todo el sitio, 4:00 PM. Los Pinos']);
    await cerrarVista(t, e);
  });

  testWidgets('C15 por puesto, y puntos que son de todo el sitio: esa ronda sale con su nombre, también en la ficha del compañero', (t) async {
    dar(rondas: [ronda(puesto: null, estado: 'pending', [leido('Muro', 2), falta('Parque')])]);
    final e = await abrir(t, guarda: 'pedro');
    dice(t, ['La ronda de todo el sitio la lleva Juan.', 'Ver su ronda'], ['No tiene rondas', 'no tiene recorrido']);
    await t.tap(find.text('Ver su ronda'));
    await t.pump();
    dice(t, ['Ronda de todo el sitio, 4:00 PM. Los Pinos', 'La ronda de todo el sitio la lleva Juan.']);
    await cerrarVista(t, e);
  });

  testWidgets('C16 la abierta se reproduce hasta ahora y se detiene; repetir empieza de cero; pausar y la barra funcionan', (t) async {
    dar(rondas: [ronda(estado: 'pending', [leido('Muro', 2), leido('Parque', 8), falta('Cisterna')])]);
    final e = await abrir(t);
    e.elegirRonda('r');
    await t.pump();
    expect((e.reproduciendo, e.miraRonda), (true, a(0)));
    dice(t, ['0 de 3 puntos', 'Todavía no lee ningún punto.']);
    await t.pump(kPasoRonda * 2.5);
    expect(e.miraRonda, a(2));
    dice(t, ['1 de 3 puntos', 'Leyó Muro']);
    await t.tap(find.bySemanticsLabel('Pausar'));
    await t.pump(kPasoRonda * 3);
    expect((e.reproduciendo, e.miraRonda), (false, a(2)));
    await t.tap(find.bySemanticsLabel('Reproducir'));
    await t.pump(kPasoRonda * 12);
    expect((e.reproduciendo, e.rondaAlFinal, e.miraRonda), (false, true, a(10)));
    await t.pump();
    dice(t, ['2 de 3 puntos', 'Leyó Parque']);
    await t.tap(find.bySemanticsLabel('Repetir'));
    await t.pump();
    expect((e.reproduciendo, e.miraRonda), (true, a(0)));
    e.moverRonda(.5);
    await t.pump();
    expect((e.reproduciendo, e.miraRonda), (false, a(5)));
    await cerrarVista(t, e);
  });

  testWidgets('C16 la terminada sale completa y quieta; mientras se repite, el que nunca leyó sigue en naranja', (t) async {
    ya = a(90);
    dar(rondas: [ronda(estado: 'missed', [leido('Muro', 2), falta('Cisterna'), leido('Parque', 8)])]);
    final e = await abrir(t);
    e.elegirRonda('r');
    await t.pump();
    expect((e.reproduciendo, e.miraRonda), (false, a(8)));
    List<Object?> estados() => [for (final p in ((datosDelMapa(e)['ronda'] as Map)['puntos'] as List).cast<Map>()) p['estado']];
    expect(estados(), ['leido', 'noLoLeyo', 'leido']);
    e.moverRonda(0);
    expect(estados(), ['falta', 'noLoLeyo', 'falta']);
    await cerrarVista(t, e);
  });

  testWidgets('C17 una actualización no reinicia ni cambia la ronda; si falla se conserva; si ya no llega, se dice', (t) async {
    final r = ronda(estado: 'pending', [leido('Muro', 2), falta('Parque')]);
    dar(rondas: [r]);
    final e = await abrir(t);
    e.elegirRonda('r');
    await t.pump(kPasoRonda * 3.5);
    final iba = e.miraRonda;
    dar(rondas: [ronda(id: 'otra', empieza: 9, estado: 'pending', [falta('Muro')]), r]);
    unawaited(e.cargar());
    await asentar(t);
    expect((e.rondaElegida, e.miraRonda, e.reproduciendo), ('r', iba, true));

    Nube.caidas.add('rpc/site_rounds');
    unawaited(e.cargar());
    await asentar(t);
    dice(t, ['No se pudo actualizar: la ronda.', 'Reintentar', 'de 2 puntos']);
    Nube.caidas.clear();

    dar();
    unawaited(e.cargar());
    await asentar(t);
    expect(e.reproduciendo, isFalse);
    dice(t, ['Esta ronda ya no está en la lista: se canceló, pasaron más de 24 horas o hay otras más nuevas.'], ['de 2 puntos']);
    await t.tap(find.text('Juan').first);
    await asentar(t);
    expect(e.rondaElegida, isNull);
    await cerrarVista(t, e);
  });

  testWidgets('C17 "no autorizado" quita la ronda, sin Reintentar; otro rechazo con el mismo código es una falla', (t) async {
    dar(rol: 'supervisor', rondas: [ronda([leido('Muro', 2)])]);
    final e = await abrirRonda(t);
    Nube.respuestas['rpc/site_rounds'] = Nube.rechazo(403, '42501');
    unawaited(e.cargar());
    await asentar(t);
    dice(t, ['No se pudo actualizar: la ronda.', '1 de 1 punto']);
    Nube.respuestas['rpc/site_rounds'] = Nube.rechazo(403, '42501', 'no autorizado');
    unawaited(e.cargar());
    await asentar(t);
    dice(t, [kSinPermisoRondas], ['Reintentar', '1 de 1 punto', 'Muro']);
    expect(datosDelMapa(e)['ronda'], isNull);
    e.elegirRonda(null);
    await asentar(t);
    dice(t, [kSinPermisoRondas], ['Ver su ronda', 'Reintentar']);
    await cerrarVista(t, e);
  });

  testWidgets('C18 relevo a media ronda: sale en la ficha de los dos, y cada punto dice quién lo leyó', (t) async {
    ya = a(90);
    dar(rondas: [ronda([leido('Muro', 2), leido('Parque', 8, por: 'pedro')])]);
    final e = await abrirRonda(t, guarda: 'pedro');
    dice(t, ['Ronda de Garita, 4:00 PM. Los Pinos', 'La ronda de Garita la llevó Juan.', 'Lo leyó Juan.', 'Lo leyó Pedro.'], ['de este puesto']);
    expect((datosDelMapa(e)['ronda'] as Map)['nombre'], 'Pedro');
    e.elegirGuarda('juan');
    await asentar(t);
    dice(t, ['Ver su ronda'], ['la llev']);
    await cerrarVista(t, e);
  });

  test('a la una se dice "la", y a las demás "las"; con horas de 24, a la 1:00 y a las 13:00', () {
    String plazo(int hora) {
      final d = DateTime(hoy.year, hoy.month, hoy.day, hora);
      return 'a ${lasHoras(d)}';
    }

    expect([plazo(13), plazo(16), plazo(1)], ['a la 1:00 PM', 'a las 4:00 PM', 'a la 1:00 AM']);
    Clock.setFromDb('24h');
    expect([plazo(13), plazo(1)], ['a las 13:00', contains('a la ')]);
  });
}
