import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/modules.dart';
import 'package:saas_dag_app/push/notice_router.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/screens/supervisor/supervisor_home.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart';

/// Quien cubre monitoreo, en la app (docs/disenos/sitios-al-cubrir-monitoreo.md, C21 a C32 y C40).
/// Ejemplo: Sahir lleva Uno; Dos es de otra supervisora. Qué sitio es suyo y en qué va su relevo lo dice la base: aquí el
/// servidor es de mentira y contesta eso mismo. Lo que contesta de verdad lo mira supabase/tests/sitios_al_cubrir_monitoreo.sql.
const ancho = Size(1280, 6000);
const angosto = Size(360, 6000);

Map<String, dynamic> sitio(String id, String name, {required bool mine, int alertas = 0, Map<String, dynamic>? punct}) => {
      ...site,
      'id': id,
      'name': name,
      'mine': mine,
      'pending_alerts': alertas,
      if (punct != null) 'punctuality': punct,
    };

/// La hora de término, siempre 8:00 PM de este teléfono.
String ochoPm() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, 20).toUtc().toIso8601String();
}

void relevo(String estado) => FakeSupabase.answers['rpc/monitor_relief_state'] = {
      'state': estado,
      'until': estado == 'ninguno' ? null : ochoPm(),
    };

void servidor({String estado = 'vigente', List<Map<String, dynamic>>? sitios}) {
  FakeSupabase.answers.addAll({
    ...healthy(),
    'rpc/supervisor_overview': sitios ?? [sitio('s1', 'Uno', mine: true, alertas: 1), sitio('s2', 'Dos', mine: false, alertas: 2)],
    'monitor_shifts': [
      {'id': 'm1', 'started_at': '2026-12-26T12:00:00Z'},
    ],
    'rpc/monitor_beat': {'on_duty': true},
    'rpc/monitor_cover_end': null,
  });
  relevo(estado);
}

SupervisorHome inicio() => SupervisorHome(profile: person(AppRole.supervisor));
MonitorHome cubriendo() => MonitorHome(profile: person(AppRole.supervisor), covering: true);

/// "Cubriendo monitoreo" abierta desde otra pantalla, para que "Volver" tenga a dónde.
Future<void> abrirCubriendo(WidgetTester t, {Size size = ancho}) async {
  await show(t, Builder(builder: (c) => TextButton(
      onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => cubriendo())), child: const Text('Entrar'))), size: size);
  await t.tap(find.text('Entrar'));
  await settle(t);
}

final franja = find.textContaining('Está cubriendo monitoreo hasta las 8:00');
final otros = find.textContaining('Los demás sitios de la empresa');
const hojaConFotos = 'Este sitio no es de los suyos. Puede pedir una foto o tocar el nombre del guarda para llamarlo. '
    'La ficha la abren su supervisor y el administrador.';
const hojaSinFotos = 'Este sitio no es de los suyos. Toque el nombre del guarda para llamarlo. '
    'La ficha la abren su supervisor y el administrador.';

Finder abrirSitio(String name) =>
    find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(SiteDetailsPanel)), matching: find.text('Abrir el sitio'));

int globoDeAlertas(WidgetTester t) => t.widget<AppNavBar>(find.byType(AppNavBar)).items.firstWhere((i) => i.id == 1).badge;

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.allDown = null;
    NoticeRouter.instance.pending.value = null;
    AppModules.clear();
  });

  group('C21: abrir un sitio', () {
    testWidgets('uno ajeno abre la hoja corta, con sus fotos', (t) async {
      servidor();
      await abrirCubriendo(t);
      await t.tap(abrirSitio('Dos'));
      await settle(t);
      expect(find.text(hojaConFotos), findsOneWidget);
      expect(find.text('Pedir foto al guarda'), findsOneWidget);
      expect(find.text('Fotos que pedí'), findsOneWidget);
      expect(find.byType(SiteDetailPage), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('con el módulo Fotos apagado no ofrece fotos ni las nombra', (t) async {
      servidor();
      FakeSupabase.answers['rpc/my_modules'] = ['monitoreo'];
      await t.runAsync(AppModules.load);
      await abrirCubriendo(t);
      await t.tap(abrirSitio('Dos'));
      await settle(t);
      expect(find.text(hojaSinFotos), findsOneWidget);
      expect(find.text('Pedir foto al guarda'), findsNothing);
      expect(find.text('Fotos que pedí'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('uno suyo abre la ficha completa, también desde "Cubriendo monitoreo"', (t) async {
      servidor();
      await abrirCubriendo(t);
      await t.tap(abrirSitio('Uno'));
      await settle(t);
      expect(find.byType(SiteDetailPage), findsOneWidget);
      expect(find.text(hojaConFotos), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('C22: los botones de la tarjeta', () {
    for (final (estado, boton, soloSuyo) in const [('late', 'Visto', true), ('clock', 'Revisar hora', true), ('missing', 'Marcar llegada', false)]) {
      testWidgets('"$boton" ${soloSuyo ? 'solo en el suyo' : 'en los dos'}, y "Cubrir turno" solo en el suyo', (t) async {
        final p = {'status': estado, 'shift_id': 't1', 'name': 'Pedro', 'starts_at': '2026-12-26T12:00:00Z', 'can_cover': true};
        for (final mine in [true, false]) {
          servidor(sitios: [sitio('s1', 'Uno', mine: mine, punct: p)]);
          await show(t, inicio(), size: ancho);
          expect(find.text(boton), mine || !soloSuyo ? findsOneWidget : findsNothing, reason: 'mine: $mine');
          expect(find.text('Cubrir turno'), mine ? findsOneWidget : findsNothing, reason: 'mine: $mine');
          await FakeSupabase.closeScreen(t);
        }
      });
    }
  });

  group('C23: los botones de una alerta salen del papel que contesta la base', () {
    Map<String, dynamic> alerta(String papel, {required bool puesto}) => {
          'id': 'a1', 'site_id': 's2', 'post_id': 'p1', 'guard_id': null, 'source': puesto ? 'relief' : 'round', 'severity': 'red',
          'title': 'Aviso', 'detail': 'Detalle.', 'created_at': DateTime.now().toUtc().toIso8601String(), 'case_state': 'open',
          'sites': {'name': 'Dos'}, 'alert_view_role': papel, 'alert_card': {'needs_cover': puesto, 'kind': puesto ? 'puesto_sin_guarda' : 'ronda'},
        };

    void cubrir(String sender) => FakeSupabase.answers.addAll({
          'profiles': [
            {'company_id': 'c1'},
          ],
          'rpc/site_cover_options': {
            'sender': sender,
            'posts': [
              {'id': 'p1', 'name': 'Garita', 'on_way': null},
            ],
            'shifts': <Object>[],
          },
          'rpc/site_cover_candidates': [
            {'id': 'u-pedro', 'name': 'Pedro', 'assigned': true},
          ],
          'rpc/cover_arrival_minutes': 45,
        });

    for (final (papel, sender, boton, yo) in const [('monitor', 'monitor', 'Mandar a alguien', false), ('supervisor', 'manager', 'Voy a cubrir', true)]) {
      testWidgets('puesto sin guarda, como $papel: "$boton", ${yo ? 'con' : 'sin'} "Yo", en la hoja y en la conversación', (t) async {
        cubrir(sender);
        await show(t, SiteAlertsCard(testRows: [alerta(papel, puesto: true)]), size: ancho, page: false);
        await t.tap(find.text('Aviso'));
        await settle(t);
        await t.tap(find.text(boton));
        await settle(t);
        expect(find.text('Pedro'), findsOneWidget);
        expect(find.text('Yo'), yo ? findsOneWidget : findsNothing);
        await FakeSupabase.closeScreen(t);

        FakeSupabase.answers['alerts'] = [alerta(papel, puesto: true)];
        await show(t, const AlertChatPage(alertId: 'a1'), size: ancho);
        expect(find.text(boton), findsOneWidget);
        expect(find.text(yo ? 'Mandar a alguien' : 'Voy a cubrir'), findsNothing);
        await FakeSupabase.closeScreen(t);
      });

      testWidgets('una que se atiende yendo, como $papel: ${yo ? 'ofrece' : 'no ofrece'} "Voy en camino" y "Llegué"', (t) async {
        await show(t, SiteAlertsCard(testRows: [alerta(papel, puesto: false)]), size: ancho, page: false);
        await t.tap(find.text('Aviso'));
        await settle(t);
        expect(find.text('Entendido, ya lo veo'), findsOneWidget, reason: 'la hoja sí se abrió');
        expect(find.text('Voy en camino'), yo ? findsOneWidget : findsNothing);
        expect(find.text('Llegué al sitio'), yo ? findsOneWidget : findsNothing);
        await FakeSupabase.closeScreen(t);

        FakeSupabase.answers['alerts'] = [
          {...alerta(papel, puesto: false), 'guard_id': 'g1'},
        ];
        await show(t, const AlertChatPage(alertId: 'a1'), size: ancho);
        expect(find.text('Entendido'), findsOneWidget, reason: 'la conversación sí se abrió');
        expect(find.text('Llegué al sitio'), yo ? findsWidgets : findsNothing);
        expect(find.text('Voy en camino'), yo ? findsOneWidget : findsNothing);
        await FakeSupabase.closeScreen(t);
      });
    }
  });

  group('Inicio con el relevo vigente', () {
    testWidgets('C24: sale con "atrás", ve la franja y los dos grupos, y vuelve sin código', (t) async {
      servidor(estado: 'ninguno', sitios: [sitio('s1', 'Uno', mine: true)]);
      FakeSupabase.answers['rpc/monitor_code_redeem'] = {'ok': true};
      await show(t, inicio(), size: ancho);
      expect(franja, findsNothing);
      expect(otros, findsNothing);
      await t.tap(find.text('Más'));
      await settle(t);
      await t.tap(find.text('Cubrir monitoreo'));
      await settle(t);
      await t.enterText(find.byType(TextField), 'ABCD1234');
      servidor(); // al canjear el código la base ya contesta que cubre
      await t.tap(find.text('Entrar'));
      await settle(t);
      expect(find.text('Cubriendo monitoreo'), findsOneWidget);
      expect(find.text('Sitios (2)'), findsOneWidget);
      expect(find.text('Mientras cubre ve todos los sitios de la empresa. Al terminar el relevo vuelve a ver solo los suyos.'), findsOneWidget);
      await t.pageBack();
      await settle(t);
      await t.tap(find.text('Inicio'));
      await settle(t);
      expect(franja, findsOneWidget);
      expect(find.text('Sus sitios (1)'), findsOneWidget);
      expect(find.text('Los demás sitios de la empresa (1)'), findsOneWidget);
      expect(t.getTopLeft(find.text('Uno')).dy, lessThan(t.getTopLeft(find.text('Dos')).dy), reason: 'primero los suyos');
      await t.tap(find.text('Volver a monitoreo'));
      await settle(t);
      expect(find.byType(TextField), findsNothing, reason: 'no pide otro código');
      expect(find.text('Cubriendo monitoreo'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: reabre la app y sigue cubriendo', (t) async {
      servidor();
      await show(t, inicio(), size: ancho);
      expect(franja, findsOneWidget);
      expect(find.text('Sus sitios (1)'), findsOneWidget);
      expect(find.text('Los demás sitios de la empresa (1)'), findsOneWidget);
      await t.tap(find.text('Alertas'));
      await settle(t);
      expect(find.textContaining('Alertas de todos los sitios'), findsOneWidget);
      await t.tap(find.text('Más'));
      await settle(t);
      await t.tap(find.text('Cubrir monitoreo'));
      await settle(t);
      expect(find.byType(TextField), findsNothing, reason: 'tampoco desde Más pide otro código');
      expect(find.text('Cubriendo monitoreo'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: si no lleva ningún sitio lo dice, y ve los demás', (t) async {
      servidor(sitios: [sitio('s2', 'Dos', mine: false)]);
      await show(t, inicio(), size: ancho);
      expect(find.text('No tiene sitios asignados. Mientras cubre ve los de toda la empresa.'), findsOneWidget);
      expect(find.text('Dos'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C26: termina desde Inicio y queda solo lo suyo', (t) async {
      servidor();
      await show(t, inicio(), size: ancho);
      await t.tap(find.text('Terminar relevo'));
      await settle(t);
      expect(find.text('¿Terminar el relevo?'), findsOneWidget);
      expect(find.text('Dejará de ver los demás sitios y sus alertas. Para volver a cubrir necesitará otro código.'), findsOneWidget);
      await t.tap(find.text('Seguir cubriendo'));
      await settle(t);
      expect(franja, findsOneWidget);
      await t.tap(find.text('Terminar relevo'));
      await settle(t);
      servidor(estado: 'terminado', sitios: [sitio('s1', 'Uno', mine: true)]);
      await t.tap(find.text('Terminar'));
      await settle(t);
      expect(franja, findsNothing);
      expect(otros, findsNothing);
      expect(find.text('Dos'), findsNothing);
      expect(find.text('Uno'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C26: si no se pudo terminar, sigue cubriendo y lo dice', (t) async {
      servidor();
      FakeSupabase.failures['rpc/monitor_cover_end'] = down;
      await show(t, inicio(), size: ancho);
      await t.tap(find.text('Terminar relevo'));
      await settle(t);
      await t.tap(find.text('Terminar'));
      await settle(t);
      expect(find.text('No se pudo terminar el relevo: sigue cubriendo. Revise su conexión y tóquelo otra vez.'), findsOneWidget);
      expect(franja, findsOneWidget);
      expect(find.text('Dos'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C27: venció con la app cerrada: su mensaje y solo sus sitios', (t) async {
      servidor(estado: 'vencio', sitios: [sitio('s1', 'Uno', mine: true)]);
      await show(t, inicio(), size: ancho);
      expect(find.textContaining('Su relevo de monitoreo venció a las 8:00'), findsOneWidget);
      expect(find.textContaining('Ya solo ve sus sitios.'), findsOneWidget);
      expect(franja, findsNothing);
      expect(find.text('Volver a monitoreo'), findsNothing);
      expect(otros, findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C28: el número de Alertas suma los mismos sitios que trae la lista', (t) async {
      servidor();
      await show(t, inicio(), size: ancho);
      expect(globoDeAlertas(t), 3, reason: 'uno en Uno y dos en Dos');
      await FakeSupabase.closeScreen(t);
      servidor(estado: 'ninguno', sitios: [sitio('s1', 'Uno', mine: true, alertas: 1)]);
      await show(t, inicio(), size: ancho);
      expect(globoDeAlertas(t), 1);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si solo falla la pregunta por el relevo, sus sitios se ven y dice que no se pudo actualizar', (t) async {
      servidor();
      FakeSupabase.failures['rpc/monitor_relief_state'] = down;
      await show(t, inicio(), size: ancho);
      expect(find.text('Uno'), findsOneWidget);
      expect(find.textContaining(notUpdated), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('C29: con "Cubriendo monitoreo" abierta, el relevo deja de estar vigente', () {
    for (final (estado, texto) in const [
      ('vencio', 'Ya solo ve sus sitios. Para seguir cubriendo, pida otro código a monitoreo o al administrador.'),
      ('terminado', 'Su relevo de monitoreo ya se terminó. Ya solo ve sus sitios. Para volver a cubrir, pida otro código.'),
      ('modulo_apagado', 'Su empresa ya no tiene activo Monitoreo. Ya solo ve sus sitios. Si cree que es un error, llame al administrador.'),
    ]) {
      testWidgets('$estado: su mensaje, sin "Sin respuesta" y sin más latidos', (t) async {
        servidor();
        await abrirCubriendo(t);
        expect(find.text('Conectado'), findsOneWidget);
        // La base rechaza el latido de quien ya no cubre.
        var latidos = 0;
        FakeSupabase.failures['rpc/monitor_beat'] = (Object? _) {
          latidos++;
          return const {'code': '42501', 'message': 'no autorizado'};
        };
        relevo(estado);
        await t.pump(const Duration(seconds: 46));
        await settle(t);
        expect(latidos, 1);
        expect(find.textContaining(texto), findsOneWidget);
        expect(find.textContaining('Sin respuesta'), findsNothing);
        expect(find.text('Terminar relevo'), findsNothing);
        await t.pump(const Duration(minutes: 3));
        await settle(t);
        expect(latidos, 1, reason: 'el latido se detuvo');
        await t.tap(find.text('Volver a mis sitios'));
        await settle(t);
        expect(find.text('Entrar'), findsOneWidget, reason: 'volvió a la pantalla de antes');
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('si solo se cae la conexión, no dice que terminó', (t) async {
      servidor();
      await abrirCubriendo(t);
      FakeSupabase.allDown = down;
      await t.pump(const Duration(seconds: 46));
      await settle(t);
      expect(find.text('Sin respuesta'), findsOneWidget);
      expect(find.text('Volver a mis sitios'), findsNothing);
      expect(find.text('Terminar relevo'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('Tocar un aviso del teléfono', () {
    void aviso(String sitio) => NoticeRouter.instance.open({'kind': 'relief_cover', 'site_id': sitio});

    testWidgets('C30: con la app abierta, uno ajeno abre la hoja corta y uno suyo la ficha', (t) async {
      servidor();
      await show(t, inicio(), size: ancho);
      aviso('s2');
      await settle(t);
      expect(find.text(hojaConFotos), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      await settle(t);
      aviso('s1');
      await settle(t);
      expect(find.byType(SiteDetailPage), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    for (final (id, suyo) in const [('s2', false), ('s1', true)]) {
      testWidgets('C31: abre la app cerrada: espera la lista y abre ${suyo ? 'la ficha' : 'la hoja corta'}', (t) async {
        servidor();
        aviso(id);
        await show(t, inicio(), size: ancho);
        await settle(t);
        expect(find.text(hojaConFotos), suyo ? findsNothing : findsOneWidget);
        expect(find.byType(SiteDetailPage), suyo ? findsOneWidget : findsNothing);
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C31: si la lista no carga lo dice, y "Reintentar" lo abre', (t) async {
      servidor();
      FakeSupabase.failures['rpc/supervisor_overview'] = down;
      aviso('s2');
      await show(t, inicio(), size: ancho);
      await settle(t);
      expect(find.text('No se pudo abrir el sitio. Revise su conexión.'), findsOneWidget);
      FakeSupabase.failures.clear();
      await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Reintentar')));
      await settle(t);
      expect(find.text(hojaConFotos), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C31: un sitio que ya no ve: lo dice', (t) async {
      servidor(estado: 'terminado', sitios: [sitio('s1', 'Uno', mine: true)]);
      await show(t, inicio(), size: ancho);
      aviso('s2');
      await settle(t);
      expect(find.text('Ya no tiene este sitio a cargo. Si necesita algo, llame a la administración.'), findsOneWidget);
      expect(find.byType(SiteDetailPage), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  for (final size in const [angosto, ancho]) {
    testWidgets('C32: los textos y botones caben a ${size.width.toInt()} px', (t) async {
      void cabe(String que) {
        expect(t.takeException(), isNull, reason: que);
        expect(narrowTexts(t), isEmpty, reason: que);
      }

      servidor();
      await show(t, inicio(), size: size);
      expect(franja, findsOneWidget);
      cabe('Inicio con el relevo vigente');
      await t.tap(find.text('Terminar relevo'));
      await settle(t);
      cabe('¿Terminar el relevo?');
      await FakeSupabase.closeScreen(t);

      servidor(estado: 'vencio');
      await show(t, inicio(), size: size);
      cabe('Inicio con el relevo vencido');
      await FakeSupabase.closeScreen(t);

      servidor();
      await abrirCubriendo(t, size: size);
      cabe('Cubriendo monitoreo');
      await t.tap(abrirSitio('Dos'));
      await settle(t);
      expect(find.text(hojaConFotos), findsOneWidget);
      cabe('hoja corta');
      await FakeSupabase.closeScreen(t);

      for (final e in ['vencio', 'terminado', 'modulo_apagado']) {
        servidor(estado: e);
        await abrirCubriendo(t, size: size);
        expect(find.text('Volver a mis sitios'), findsOneWidget);
        cabe('dejó de cubrir: $e');
        await FakeSupabase.closeScreen(t);
      }
    });
  }

  for (final (quien, asAdmin) in const [('el operador', false), ('el administrador de turno', true)]) {
    testWidgets('C40: $quien no pregunta por un relevo, su latido sigue y no ve mensajes de relevo', (t) async {
      servidor(estado: 'ninguno');
      var preguntas = 0, latidos = 0;
      FakeSupabase.answers['rpc/monitor_relief_state'] = (Uri _) {
        preguntas++;
        return {'state': 'ninguno', 'until': null};
      };
      FakeSupabase.answers['rpc/monitor_beat'] = (Uri _) {
        latidos++;
        return {'on_duty': true};
      };
      await show(t, MonitorHome(profile: person(asAdmin ? AppRole.companyAdmin : AppRole.monitoreo), asAdmin: asAdmin), size: ancho);
      for (var i = 0; i < 2; i++) {
        await t.pump(const Duration(seconds: 46));
        await settle(t);
      }
      expect(latidos, greaterThanOrEqualTo(2));
      expect(preguntas, 0);
      expect(find.text('Conectado'), findsOneWidget);
      expect(find.textContaining('relevo de monitoreo'), findsNothing);
      expect(find.textContaining('Mientras cubre'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  }
}
