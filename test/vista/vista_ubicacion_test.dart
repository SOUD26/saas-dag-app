import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_lugar.dart';
import 'package:saas_dag_app/vista/vista_mapa.dart';
import 'package:saas_dag_app/vista/vista_ronda.dart';

import 'apoyo.dart';
import 'modelos.dart' show modeloInventado;

/// Dónde está el guarda y por dónde caminó (docs/disenos/ubicacion-real-del-guarda.md, C537 a C539): cada mensaje en su caso, y qué se manda a la escena.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(Nube.iniciar);

  final hoy = DateTime.now(), cuatro = DateTime(hoy.year, hoy.month, hoy.day, 16);
  DateTime a(int minuto) => cuatro.add(Duration(minutes: minuto));
  late DateTime ya;
  setUp(() async {
    await Nube.limpiar();
    Clock.setFromDb(null);
    ya = a(12);
  });

  // El pin del sitio es 14.6, -90.5: una diezmilésima son unos 11 metros.
  Map<String, dynamic> paso(int minuto, {double norte = 0, double este = 0, num margen = 15, bool floja = false, bool hueco = false}) =>
      Respuesta.paso(a(minuto), 14.6 + norte / 10000, -90.5 + este / 10000, margen: margen, floja: floja, hueco: hueco);

  void dar({Object? lugar, Object? camino, List<Map<String, dynamic>> rondas = const [], bool conPuntos = false, bool conModelo = false}) {
    contestar(modelos: conModelo ? {'s': modeloInventado()} : const {}, sitios: [
      Respuesta.sitio('s', 'Los Pinos', deTurno: [Respuesta.guarda('m', 'Marvin', 'Garita', a(-60)), Respuesta.guarda('p', 'Pedro', 'Portón', a(-60))]),
    ]);
    Nube.respuestas['rpc/site_rounds'] =
        Respuesta.rondas(rondas: rondas, puntos: [if (conPuntos) Respuesta.punto('x', 'Parque', 14.6, -90.5, puesto: 'Garita')]);
    if (lugar != null) Nube.respuestas['rpc/guard_place'] = lugar;
    if (camino != null) Nube.respuestas['rpc/round_path'] = camino;
  }

  /// Al ancho del teléfono de Isaac.
  Future<VistaEstado> abrir(WidgetTester t, {String? guarda = 'm', double ancho = 392}) async {
    final e = await entrarVista(t, tamano: Size(ancho, 2600), ahora: () => ya);
    unawaited(e.elegir('s'));
    await asentar(t);
    e.elegirGuarda(guarda);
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

  Map<String, Object?>? enEscena(VistaEstado e) => datosDelMapa(e)['lugar'] as Map<String, Object?>?;
  const nada = ['Última ubicación', kAyuda, 'Esta zona', 'Iba hacia'];

  group('C539 la última ubicación', () {
    for (final (nombre, lugar, si, no) in [
      (
        'con todo',
        Respuesta.ubicacion(a(11), lugar: paso(11), rumbo: 90, hacia: 'hacia Parque', barras: 3, compania: 'Tigo', gps: 'casi_nunca', red: 'a_veces',
            frase: 'GPS bueno y señal buena. Es probable que sí esté fuera.'),
        ['GPS bueno y señal buena.\nEs probable que sí esté fuera.\n$kAyuda', '4:11 PM, margen de 15 m. Es aproximado.', 'Parque', 'Bueno, margen de 15 m', 'Con internet, 3 barras (Tigo)', 'El GPS casi nunca falla. El internet a veces falla'],
        ['Dirección desconocida', 'Tomada sin internet', 'Hacia'],
      ),
      ('sin dirección', Respuesta.ubicacion(a(11), lugar: paso(11)), ['Iba hacia', 'Dirección desconocida', 'Sin datos suficientes'], ['la flecha']),
      ('el GPS no dio, con una de antes', Respuesta.ubicacion(a(11), ubico: false, lugar: paso(8)), ['A las 4:11 PM el GPS no dio ubicación. La última es de las 4:08 PM.', 'No dio ubicación'], ['Es aproximado']),
      ('el GPS no dio, y no hay ninguna de antes', Respuesta.ubicacion(a(11), ubico: false), ['A las 4:11 PM el GPS no dio ubicación.'], ['La última es', 'Iba hacia', 'Esta zona', 'En el mapa']),
      ('ubicación falsa', Respuesta.ubicacion(a(11), falsa: true, lugar: paso(8)), ['A las 4:11 PM su teléfono dio una ubicación falsa. La última es de las 4:08 PM.', 'Ubicación falsa'], ['Es aproximado']),
      ('llegó tarde', Respuesta.ubicacion(a(11), llego: a(40), lugar: paso(11), internet: 'no_llega'), ['Tomada sin internet a las 4:11 PM. Llegó a las 4:40 PM.', 'Tiene internet, pero no llegó'], <String>[]),
      ('floja', Respuesta.ubicacion(a(11), lugar: paso(11, margen: 80, floja: true)), ['4:11 PM, margen de 80 m. Es aproximado.', 'Malo, margen de 80 m'], ['Bueno']),
      ('sin internet', Respuesta.ubicacion(a(11), lugar: paso(11), internet: 'sin'), ['Sin internet'], ['Con internet']),
      ('lo apagó', Respuesta.ubicacion(a(40), lugar: paso(40), internet: 'apagado', apagados: [(a(8), a(31))]), ['Lo apagó en el teléfono, o puso modo avión', 'De 4:08 a 4:31 PM tuvo el internet apagado en el teléfono.'], ['Con internet']),
      ('una barra', Respuesta.ubicacion(a(11), lugar: paso(11), barras: 1), ['Con internet, 1 barra'], ['1 barras']),
      ('una zona con datos de una sola cosa', Respuesta.ubicacion(a(11), lugar: paso(11), gps: 'seguido'), ['El GPS falla seguido. El internet, sin datos suficientes'], ['casi nunca falla']),
      ('lejos del sitio', Respuesta.ubicacion(a(11), lugar: paso(11, norte: 5000), lado: 'fuera'), ['4:11 PM, margen de 15 m', 'No sale en el mapa: queda lejos del sitio.'], ['el círculo es el margen']),
      ('no aceptó el aviso', Respuesta.sinUbicacion('sin_aviso'), ['Marvin no ha aceptado el aviso de ubicación. Pídale que abra la app y toque Entendido.'], nada),
      ('app vieja', Respuesta.sinUbicacion('sin_version'), ['Su teléfono no manda el recorrido. Necesita la versión nueva de la app.'], nada),
      ('cubre sin recibir', Respuesta.sinUbicacion('cubre'), ['Está cubriendo sin haber recibido el puesto. Su recorrido no se guarda.'], nada),
      ('sin lecturas', Respuesta.sinUbicacion('sin_lecturas'), ['Todavía no hay ubicaciones de este turno.'], nada),
      ('módulo apagado: nada nuevo', Respuesta.sinUbicacion('apagado'), <String>[], [...nada, 'ubicaciones', 'recorrido no se guarda']),
      ('fuera de turno: nada nuevo', Respuesta.sinUbicacion('fuera_de_turno'), <String>[], [...nada, 'ubicaciones']),
    ]) {
      testWidgets(nombre, (t) async {
        dar(lugar: lugar);
        final e = await abrir(t);
        dice(t, [...si, 'Marvin'], no);
        expect(t.takeException(), isNull);
        await cerrarVista(t, e);
      });
    }

    testWidgets('quien no puede verla no ve nada nuevo, y no se le dice que falló', (t) async {
      dar(lugar: Nube.rechazo(403, '42501', 'no autorizado'));
      final e = await abrir(t);
      dice(t, ['Marvin'], [...nada, 'No se pudo actualizar']);
      await cerrarVista(t, e);
    });

    testWidgets('no contestó: lo dice, con Reintentar; al volver, sale', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      Nube.caidas.add('rpc/guard_place');
      final e = await abrir(t, ancho: 1280);
      dice(t, ['No se pudo actualizar: la ubicación.'], nada);
      Nube.caidas.clear();
      await t.tap(find.text('Reintentar'));
      await asentar(t);
      dice(t, ['4:11 PM, margen de 15 m.'], ['No se pudo actualizar']);
      // Y si falla después, queda la que había y se dice que no se actualizó.
      Nube.caidas.add('rpc/guard_place');
      unawaited(e.cargar());
      await asentar(t);
      dice(t, ['4:11 PM, margen de 15 m.', 'No se pudo actualizar: la ubicación.']);
      await cerrarVista(t, e);
    });

    testWidgets('si fallan la ficha y la ubicación, dice desde cuándo la más vieja de las dos', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrir(t);
      Future<void> otra(int minuto, List<String> caen) async {
        ya = a(minuto);
        Nube.caidas.addAll(caen);
        unawaited(e.cargar());
        await asentar(t);
      }

      await otra(20, ['rpc/site_rounds']);
      expect(e.fichaDesde, a(12));
      await otra(25, ['rpc/guard_place']);
      expect(e.fichaDesde, a(12), reason: 'la ubicación es de las 4:20, pero las rondas son de las 4:12');
      await cerrarVista(t, e);
    });

    testWidgets('la respuesta de un guarda que llega tarde no sale en la ficha de otro', (t) async {
      final tarde = Completer<Object?>();
      dar();
      Nube.respuestas['rpc/guard_place'] = (q) => q.body.contains('"p_guard":"m"') ? tarde.future : Respuesta.sinUbicacion('sin_lecturas');
      final e = await abrir(t);
      e.elegirGuarda('p');
      await asentar(t);
      dice(t, ['Todavía no hay ubicaciones de este turno.']);
      tarde.complete(Respuesta.ubicacion(a(11), lugar: paso(11)));
      await asentar(t);
      dice(t, ['Pedro', 'Todavía no hay ubicaciones de este turno.'], ['margen de 15 m']);
      expect(enEscena(e), isNull);
      await cerrarVista(t, e);
    });
  });

  group('C537 lo que se manda a la escena', () {
    testWidgets('al pasar a otro guarda no se queda la ubicación del anterior, ni mientras contesta ni si no contesta', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrir(t);
      expect(enEscena(e), isNotNull);
      Nube.caidas.add('rpc/guard_place');
      e.elegirGuarda('p');
      expect(enEscena(e), isNull);
      await asentar(t);
      expect(enEscena(e), isNull);
      dice(t, ['Pedro', 'No se pudo actualizar: la ubicación.'], ['margen de 15 m']);
      await cerrarVista(t, e);
    });

    testWidgets('al editar el sitio el mapa es de lo que se edita: su círculo no sale', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrir(t);
      expect(enEscena(e), isNotNull);
      e.editarMarcas();
      await asentar(t);
      expect(e.edicion, isNotNull);
      expect(enEscena(e), isNull);
      await cerrarVista(t, e);
    });

    for (final (lado, sale) in [('dentro', true), ('no_se_sabe', true), ('fuera', false)]) {
      testWidgets('con su ubicación "$lado", su recorrido ${sale ? 'sigue' : 'se quita: si se fue, importa dónde está'}', (t) async {
        dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11), lado: lado), conPuntos: true, conModelo: true);
        final e = await abrir(t);
        expect(enEscena(e), isNotNull);
        expect(datosDelMapa(e)['recorrido'], sale ? isNotNull : isNull);
        await cerrarVista(t, e);
      });
    }

    testWidgets('si el mapa no abrió, la ficha no habla de un círculo que nadie ve', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrir(t);
      dice(t, ['En el mapa: el círculo es el margen de error.']);
      e.mapaFallo();
      await asentar(t);
      dice(t, ['4:11 PM, margen de 15 m. Es aproximado.'], ['En el mapa', 'el círculo']);
      await cerrarVista(t, e);
    });

    testWidgets('en Demo, quien tiene un aviso de muestra no lleva la ubicación de verdad al lado', (t) async {
      contestar(empresa: Respuesta.empresa(kEmpresaDemo, 'Demo'), sitios: [
        Respuesta.sitio('s', 'Sitio', puestos: 2, deTurno: [Respuesta.guarda('m', 'Marvin', 'Garita', a(-60)), Respuesta.guarda('p', 'Pedro', 'Ronda', a(-60))]),
      ], lugares: [Respuesta.lugar('s', kEmpresaDemo, 14.6, -90.5)], modelos: {'s': modeloInventado()});
      Nube.respuestas['rpc/guard_place'] = Respuesta.ubicacion(a(11), lugar: paso(11));
      final e = await abrir(t);
      expect(enEscena(e), isNotNull);
      e.elegirGuarda('p');
      await asentar(t);
      dice(t, ['Fuera del puesto (de muestra)'], nada);
      expect(enEscena(e), isNull);
      await cerrarVista(t, e);
    });

    testWidgets('su lugar en metros desde el pin, con su margen, las de antes y hacia dónde', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11, norte: 1), antes: [paso(8, norte: 2), paso(5, norte: 9000)], rumbo: 90, hacia: 'hacia Parque'), conPuntos: true);
      final e = await abrir(t);
      final l = enEscena(e)!, en = l['en']! as List<double>;
      expect(l['guarda'], 'm');
      expect(en[0].abs(), lessThan(.5));
      expect(en[1], closeTo(-11.06, .3)); // al norte es hacia atrás
      expect([l['margen'], l['rumbo'], (l['antes']! as List).length], [15, 90, 1], reason: 'la que queda a kilómetros no se dibuja');
      dice(t, ['En el mapa: el círculo es el margen de error; los puntos, sus ubicaciones anteriores; la flecha, hacia dónde iba.']);
      e.elegirGuarda(null);
      await asentar(t);
      expect(enEscena(e), isNull);
      await cerrarVista(t, e);
    });

    testWidgets('sin dirección no hay flecha; lejos del sitio, o sin ubicación, no hay círculo', (t) async {
      dar(lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrir(t);
      expect(enEscena(e)!['rumbo'], isNull);
      for (final l in [Respuesta.ubicacion(a(11), lugar: paso(11, norte: 9000)), Respuesta.ubicacion(a(11), ubico: false), Respuesta.sinUbicacion('sin_lecturas')]) {
        Nube.respuestas['rpc/guard_place'] = l;
        unawaited(e.cargar());
        await asentar(t);
        expect(enEscena(e), isNull, reason: '$l');
      }
      await cerrarVista(t, e);
    });
  });

  group('C538 por dónde caminó', () {
    Map<String, dynamic> ronda({String estado = 'done'}) => Respuesta.ronda('r', 'm', a(0), puesto: 'Garita', estado: estado,
        puntos: [Respuesta.deRonda('Muro', hora: a(2), por: 'm'), Respuesta.deRonda('Parque', hora: a(9), por: 'm')]);
    Future<VistaEstado> abrirRonda(WidgetTester t) async {
      final e = await abrir(t);
      e.elegirRonda('r');
      await asentar(t);
      e.moverRonda(1);
      await asentar(t);
      return e;
    }

    Map<String, Object?> escena(VistaEstado e) => datosDelMapa(e)['ronda']! as Map<String, Object?>;
    List<(int, bool)> rayas(VistaEstado e) => [for (final r in (escena(e)['camino']! as List).cast<Map<String, Object?>>()) ((r['via']! as List).length, r['hueco']! as bool)];

    testWidgets('línea seguida, corte aparte, y cuándo no hubo lecturas; la floja no dobla la línea', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [paso(1), paso(2, norte: 1), paso(3, norte: 40, floja: true, margen: 90), paso(4, norte: 2), paso(8, norte: 5, hueco: true), paso(9, norte: 6)])]);
      final e = await abrirRonda(t);
      dice(t, [kPorDondeCamino, 'Sin lecturas entre 4:04 y 4:08 PM'], ['No es el camino exacto', 'Sin lecturas entre 4:01', 'Sin lecturas entre 4:08']);
      expect(rayas(e), [(3, false), (2, true), (2, false)]);
      expect([escena(e)['nombre'], escena(e)['hora']], ['Marvin', 'aquí, 4:09 PM']);
      // A la mitad: solo lo que ya había caminado.
      e.moverRonda(.4);
      await asentar(t);
      expect(rayas(e).any((r) => r.$2), isFalse, reason: 'dibuja lo que todavía no había caminado');
      dice(t, ['Leyó Muro\nSu teléfono estaba aquí a las 4:02 PM, margen de 15 m.'], ['margen de 90 m']);
      expect(escena(e)['hora'], 'aquí, 4:02 PM', reason: 'la figura está en la última que sirve, no en la floja');
      // En medio del corte no se dice que estaba en un lugar.
      e.moverRonda(.6);
      await asentar(t);
      dice(t, ['Leyó Muro\nSin lecturas entre 4:04 y 4:08 PM.'], ['Su teléfono estaba aquí']);
      e.moverRonda(.12);
      await asentar(t);
      dice(t, ['Todavía no lee ningún punto.\nSu teléfono estaba aquí a las 4:01 PM, margen de 15 m.']);
      await cerrarVista(t, e);
    });

    testWidgets('se reproduce hasta su última lectura, aunque sea de después del último punto', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [paso(1), paso(11, norte: 1)])]);
      final e = await abrirRonda(t);
      expect(escena(e)['hora'], 'aquí, 4:11 PM');
      await cerrarVista(t, e);
    });

    testWidgets('si ninguna sirve para dibujar, une los puntos y no dice que esa es la línea del teléfono, ni que no se guardó', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [paso(1, floja: true, margen: 90), paso(3, norte: 9000)])]);
      final e = await abrirRonda(t);
      dice(t, [kNoEsElCamino], [kPorDondeCamino, 'no se guardó']);
      expect(escena(e)['camino'], isNull);
      await cerrarVista(t, e);
    });

    testWidgets('antes de la primera que sirve no hay línea, tampoco la de los puntos', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [paso(1, floja: true, margen: 90), paso(6, hueco: true), paso(9, norte: 1)])]);
      final e = await abrirRonda(t);
      e.moverRonda(.3);
      await asentar(t);
      expect([escena(e)['camino'], escena(e)['hora']], [isEmpty, 'leyó, 4:02 PM']);
      e.moverRonda(1);
      await asentar(t);
      expect(rayas(e), [(2, false)], reason: 'un rato sin lecturas antes de la primera no une nada');
      await cerrarVista(t, e);
    });

    testWidgets('si falta la lectura del corte por floja, el corte sigue siendo corte', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [paso(1), paso(2, norte: 1), paso(6, norte: 40, floja: true, hueco: true), paso(7, norte: 2), paso(9, norte: 3)])]);
      final e = await abrirRonda(t);
      expect(rayas(e), [(2, false), (2, true), (2, false)]);
      await cerrarVista(t, e);
    });

    testWidgets('dos guardas: dice a qué hora fue el cambio y no une a uno con otro', (t) async {
      dar(rondas: [ronda()], camino: [
        Respuesta.tramo('m', 'Marvin', a(-60), [paso(1), paso(3, norte: 1)]),
        Respuesta.tramo('p', 'Pedro', a(5), [paso(6, norte: 8), paso(9, norte: 9)]),
      ]);
      final e = await abrirRonda(t);
      dice(t, ['Cambio de guarda a las 4:05 PM']);
      expect(rayas(e), [(2, false), (2, false)]);
      expect([escena(e)['quien'], escena(e)['nombre']], ['p', 'Pedro']);
      e.moverRonda(.3);
      await asentar(t);
      expect(escena(e)['quien'], 'm', reason: 'antes del cambio la caminaba el otro');
      await cerrarVista(t, e);
    });

    testWidgets('muchos cortes: cinco a la vista y cuántos más', (t) async {
      dar(rondas: [ronda()], camino: [Respuesta.tramo('m', 'Marvin', a(-60), [for (var i = 1; i < 10; i++) paso(i, norte: i / 1, hueco: i > 1)])]);
      final e = await abrirRonda(t);
      dice(t, ['Sin lecturas entre 4:01 y 4:02 PM', 'Sin lecturas entre 4:05 y 4:06 PM', 'y 3 veces más'], ['Sin lecturas entre 4:06 y 4:07']);
      await cerrarVista(t, e);
    });

    testWidgets('no se guardó: une los puntos y lo dice; si no contestó, no afirma que no se guardó', (t) async {
      dar(rondas: [ronda()]);
      final e = await abrirRonda(t);
      dice(t, [kSinCamino]);
      expect(escena(e)['camino'], isNull);
      e.elegirRonda(null);
      Nube.caidas.add('rpc/round_path');
      e.elegirRonda('r');
      await asentar(t);
      dice(t, [kNoEsElCamino, 'No se pudo actualizar: por dónde caminó.'], ['no se guardó']);
      await cerrarVista(t, e);
    });

    testWidgets('mientras se ve la ronda, la figura va por ella: el círculo de ahora no sale', (t) async {
      dar(rondas: [ronda()], lugar: Respuesta.ubicacion(a(11), lugar: paso(11)));
      final e = await abrirRonda(t);
      expect(enEscena(e), isNull);
      await cerrarVista(t, e);
    });
  });

  test('dos horas juntas: AM o PM una vez si es la misma', () {
    expect(dosHoras(a(10), 'y', a(14)), '4:10 y 4:14 PM');
    expect(dosHoras(DateTime(2026, 1, 1, 11, 58), 'y', DateTime(2026, 1, 1, 12, 3)), '11:58 AM y 12:03 PM');
  });
}
