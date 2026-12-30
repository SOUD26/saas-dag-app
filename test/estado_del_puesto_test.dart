import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/sites/post_state.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart';
import 'support/panel_server.dart';

// Cómo está cada puesto lo contesta la base (`post_states`); la app solo lo dice, igual en supervisor, monitoreo y administración
// (docs/disenos/estado-del-puesto.md, C8 y C14 a C17; reglas base 1, 15, 16 y 17).

final hoy = DateTime.now();
DateTime a(int h, [int m = 0]) => DateTime(hoy.year, hoy.month, hoy.day, h, m);
final otroDia = hoy.subtract(const Duration(days: 9)).copyWith(hour: 12, minute: 0);
Map<String, dynamic> gente(String nombre, DateTime desde, {bool cubre = false, String? fuera}) =>
    {'guard_id': nombre, 'name': nombre, 'since': desde.toUtc().toIso8601String(), 'cover': cubre, 'away': fuera};

Map<String, dynamic> sitio(List<Map<String, dynamic>>? estados, {int posts = 1}) =>
    {'id': 's1', 'name': 'Casa', 'posts': posts, 'pending_alerts': 0, 'pending_red': 0, if (estados != null) 'post_states': estados};

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() => Clock.setFromDb(null));
  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.saves.clear();
  });

  // La tabla "Mensajes" del diseño, renglón por renglón.
  final mensajes = <String, (Map<String, dynamic>, String)>{
    'con guarda': (Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Juan', a(6))]), 'Garita: Juan, desde las 6:00 AM.'),
    'con guarda desde otro día (turno de 7 días)': (
      Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Beto', otroDia)]),
      'Garita: Beto, desde el ${fmtDayName(otroDia)}, 12:00 PM.'
    ),
    'fuera del sitio': (
      Respuesta.estado('Garita', 'occupied', 'orange', gente: [gente('Juan', a(6), fuera: 'está fuera del sitio desde las 9:10 AM')]),
      'Garita: Juan, desde las 6:00 AM. Está fuera del sitio desde las 9:10 AM. Llámelo.'
    ),
    'callado': (
      Respuesta.estado('Garita', 'occupied', 'orange', gente: [gente('Juan', a(6), fuera: 'no reporta desde las 9:10 AM')]),
      'Garita: Juan, desde las 6:00 AM. No reporta desde las 9:10 AM. Llámelo.'
    ),
    'viene su relevo': (
      Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Beto', a(6))], viene: ('Pedro', a(22, 40), false)),
      'Garita: Beto, desde las 6:00 AM. Viene Pedro: debe llegar antes de las 10:40 PM.'
    ),
    'el relevo no llegó': (
      Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Beto', a(6))], viene: ('Pedro', a(22, 40), true)),
      'Garita: Beto, desde las 6:00 AM. Pedro debía llegar antes de las 10:40 PM y no ha llegado.'
    ),
    'alguien cubre': (
      Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Sahir', a(22, 40), cubre: true)]),
      'Garita: Sahir cubre, desde las 10:40 PM.'
    ),
    'cuentan dos': (
      Respuesta.estado('Garita', 'occupied', 'ok', gente: [gente('Juan', a(6)), gente('Sahir', a(22, 40), cubre: true)]),
      'Garita: Juan, desde las 6:00 AM, y Sahir cubre, desde las 10:40 PM.'
    ),
    'alguien va': (
      Respuesta.estado('Garita', 'coming', 'yellow', desde: a(21), viene: ('Pedro', a(22, 40), false)),
      'Garita sin guarda. Pedro va en camino: debe llegar antes de las 10:40 PM. Si tarda, llámelo.'
    ),
    'quien iba no llegó': (
      Respuesta.estado('Garita', 'empty', 'red', desde: a(21), viene: ('Pedro', a(22, 40), true)),
      'Garita sin guarda desde las 9:00 PM. Pedro debía llegar antes de las 10:40 PM y no ha llegado. Llámelo o mande a otra persona.'
    ),
    'sin guarda': (
      Respuesta.estado('Garita', 'empty', 'red', desde: a(21)),
      'Garita sin guarda desde las 9:00 PM. Llame a quien debía estar o mande a alguien.'
    ),
    'sin guarda y sin turno cargado': (
      Respuesta.estado('Garita', 'empty', 'red', desde: a(6), sinTurno: true),
      'Garita sin guarda y sin turno cargado. Mande a alguien y cargue el turno.'
    ),
    'acaba de quedar solo': (
      Respuesta.estado('Garita', 'empty', 'orange', desde: a(6), rojoA: a(6, 5)),
      'Garita sin guarda desde las 6:00 AM. Si nadie lo recibe, a las 6:05 AM suena la alerta.'
    ),
    'no pide guarda': (Respuesta.estado('Garita', 'off', 'ok'), 'Garita: no pide guarda a esta hora.'),
    'algo que esta versión no entiende': (Respuesta.estado('Garita', 'otra cosa', 'ok'), 'Garita: $kPostsUnread'),
  };

  for (final MapEntry(key: caso, value: (fila, texto)) in mensajes.entries) {
    testWidgets('C15 $caso: el texto completo, a 360 y a 1280', (t) async {
      final p = PostState(fila);
      await checkLayout(t, () => PostStateLine(p), label: caso, afterPump: (t) async => expect(texts(t), [texto]));
    });
  }

  test('C15 los avisos cuando no hay alertas: uno, varios, y con el nombre del sitio donde se ven muchos', () {
    PostState solo(String nombre, {String estado = 'empty', (String?, DateTime, bool)? viene}) =>
        PostState(Respuesta.estado(nombre, estado, estado == 'coming' ? 'yellow' : 'red', desde: a(21), viene: viene), site: 'Casa');
    final uno = [solo('Garita')], tres = [solo('Garita'), solo('Lobby'), solo('Parqueo')];
    expect(panelAlone(uno), 'No hay alertas por revisar, pero Garita, en Casa, está sin guarda desde las 9:00 PM. Toque para abrir el sitio.');
    expect(panelAlone([solo('Garita', estado: 'coming', viene: ('Pedro', a(22), false))]),
        'No hay alertas por revisar, pero Garita, en Casa, está sin guarda y Pedro va en camino. Toque para abrir el sitio.');
    expect(panelAlone(tres), 'No hay alertas por revisar, pero hay 3 puestos sin guarda. Toque para verlos.');
    expect(noAlertsButAlone(uno), 'No hay alertas abiertas, pero Garita sigue sin guarda.');
    expect(noAlertsButAlone(uno, manySites: true), 'No hay alertas abiertas, pero Garita, en Casa, sigue sin guarda.');
    expect(noAlertsButAlone(tres), 'No hay alertas abiertas, pero 3 puestos siguen sin guarda.');
    expect(noAlertsButAlone([PostState(mensajes['con guarda']!.$1), PostState(mensajes['no pide guarda']!.$1)]), isNull);
  });

  test('C8 dos puestos, uno vacío: el sitio toma el peor y nombra el vacío', () {
    for (final (color, nivel, palabra) in [('red', SiteLevel.red, 'Actuar ya'), ('orange', SiteLevel.orange, 'Revisar hoy')]) {
      final s = sitio([mensajes['con guarda']!.$1, Respuesta.estado('Lobby', 'empty', color, desde: a(21))], posts: 2);
      final l = SiteLevels.of(s);
      expect((l, SiteLevels.word(l), SiteLevels.label(s, l)), (nivel, palabra, 'Lobby sin guarda'));
    }
    final va = sitio([mensajes['con guarda']!.$1, Respuesta.estado('Lobby', 'coming', 'yellow', viene: ('Pedro', a(22), false))], posts: 2);
    expect((SiteLevels.of(va), SiteLevels.label(va, SiteLevel.yellow)), (SiteLevel.yellow, 'Pedro va en camino a Lobby'));
  });

  test('Falla 85: el del turno no inició y otro tiene el puesto. El sitio está en orden para todos', () {
    final s = sitio([mensajes['con guarda']!.$1])..['punctuality'] = {'status': 'missing', 'name': 'El del turno'};
    expect((SiteLevels.of(s), SiteLevels.label(s, SiteLevel.ok)), (SiteLevel.ok, 'Todo en orden'));
  });

  group('C14 sin alertas y con un puesto solo', () {
    testWidgets('la tarjeta de alertas no dice "Todo atendido", tampoco si no se sabe', (t) async {
      FakeSupabase.answers.addAll(healthy());
      for (final (posts, dice) in [
        ([PostState(mensajes['sin guarda']!.$1)], 'No hay alertas abiertas, pero Garita sigue sin guarda.'),
        (null, 'No hay alertas abiertas. $kPostsUnread'),
        ([PostState(mensajes['con guarda']!.$1)], kAllAttended),
      ]) {
        await show(t, SiteAlertsCard(key: UniqueKey(), siteId: 's1', posts: posts), page: false);
        expect(find.text(dice), findsOneWidget);
        if (dice != kAllAttended) expect(find.textContaining('Todo atendido'), findsNothing);
      }
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('el panel no dice "Nada pendiente": nombra el puesto, lo cuenta en su casilla y lleva al sitio', (t) async {
      PanelServer().install();
      await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
      expect(find.textContaining('Nada pendiente'), findsNothing);
      expect(find.text('Puestos sin guarda'), findsOneWidget);
      final aviso = find.text('No hay alertas por revisar, pero Puesto 1, en Sitio Uno, está sin guarda. Toque para abrir el sitio.');
      await t.ensureVisible(aviso);
      await t.tap(aviso);
      await settle(t);
      expect(find.byType(SiteDetailPage), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('con guarda en todos, el panel sí lo dice y no sale la casilla', (t) async {
      final server = PanelServer()..install();
      server.sites.first['on_duty'] = [gente('g1', a(0))..['post'] = 'Garita'];
      await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
      expect(find.text('Nada pendiente. Todo revisado.'), findsOneWidget);
      expect(find.text('Puestos sin guarda'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('C16 si no se sabe cómo están los puestos, nunca sale en orden', () {
    test('falta el dato, o la carga falló', () {
      for (final s in [sitio(null), sitio([mensajes['con guarda']!.$1])]) {
        markUnsure([s]);
        final l = SiteLevels.of(s);
        expect((l, SiteLevels.word(l)), (SiteLevel.unknown, 'Sin actualizar'));
      }
      expect(SiteLevels.of(sitio(null)), SiteLevel.unknown);
      expect(postsOfAll([sitio([mensajes['con guarda']!.$1]), sitio(null)]), isNull, reason: 'falta el de uno: no se sabe de todos');
      expect(SiteLevels.of(sitio([mensajes['algo que esta versión no entiende']!.$1])), SiteLevel.unknown);
    });

    testWidgets('el panel, si esa parte no llega: lo dice y la casilla no pone un cero', (t) async {
      PanelServer().install();
      FakeSupabase.failures['rpc/post_states'] = down;
      await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
      expect(find.textContaining('Nada pendiente'), findsNothing);
      expect(find.text(kPostsUnread), findsOneWidget);
      final casilla = find.ancestor(of: find.text('Puestos sin guarda'), matching: find.byType(Column)).first;
      expect(find.descendant(of: casilla, matching: find.text('0')), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  // `on_duty` dice quién recibió y `punctuality` cómo llegó el de UN turno: de ninguno se sabe si un puesto tiene guarda (falla 85).
  // Quien los lea en un lugar nuevo tiene que pasar por aquí y decir para qué.
  test('C17 ninguna pantalla deduce de on_duty ni de punctuality si hay guarda', () {
    const permitidos = {
      ('on_duty', 'lib/screens/supervisor/site_board.dart'): 1, // las fotos y el botón de cada guarda
      ('on_duty', 'lib/screens/supervisor/supervisor_home.dart'): 1, // a quién llamar
      ('on_duty', 'lib/screens/sites/site_detail.dart'): 1, // la fila de cada persona
      ('on_duty', 'lib/vista/vista_datos.dart'): 3, // a quién dibujar, y la respuesta de mentira
      ('on_duty', 'lib/screens/admin/monitor_settings_card.dart'): 1, // operadores de monitoreo, no guardas
      ('on_duty', 'lib/screens/monitor/monitor_home.dart'): 2, // operadores de monitoreo, no guardas
      ('on_duty', 'lib/screens/sites/photo_reports.dart'): 1, // si a esa persona se le puede pedir la foto
      ('punctuality', 'lib/screens/supervisor/site_board.dart'): 5, // llegó tarde, y la línea de su llegada
      ('punctuality', 'lib/screens/sites/site_detail.dart'): 3, // la línea de su llegada
      ('punctuality', 'lib/vista/vista_datos.dart'): 2, // la línea de su llegada, y la respuesta de mentira
    };
    final vistos = <(String, String), int>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final codigo = f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
      for (final campo in ['on_duty', 'punctuality']) {
        final n = RegExp('[\'"]$campo[\'"]').allMatches(codigo).length;
        if (n > 0) vistos[(campo, f.path)] = n;
      }
    }
    expect(vistos, permitidos, reason: 'si un puesto tiene guarda se pregunta con postsOf (post_states), no con estos campos');
  });
}
