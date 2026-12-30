import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/call_confirm.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/screens/sites/site_alert_steps_card.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/clock.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/quien_va.dart';

/// Una sola escalera de alertas en pantalla (docs/disenos/una-alerta-no-se-calla-gratis.md): la app dice lo que contesta el servidor.
void main() {
  setUpAll(() async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> pantalla(WidgetTester t, Widget home, {Size size = const Size(360, 1600)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: w!),
      home: home,
    ));
    await settle(t);
  }

  Map<String, dynamic> fila([Map<String, dynamic> mas = const {}]) => {
        'id': 'a1', 'site_id': 's1', 'post_id': 'p1', 'guard_id': null, 'source': 'relief', 'severity': 'red', 'title': 'Puesto sin guarda',
        'detail': 'Garita: nadie recibió el puesto.', 'created_at': DateTime.now().toUtc().toIso8601String(), 'case_state': 'open',
        'case_no': null, 'escalated_auto': false, 'reopen_count': 0, 'alert_admin_only': false, 'review_pending': false,
        'response_kind': null, 'resolved_at': null, 'sites': {'name': 'Casa'}, 'alert_view_role': 'supervisor',
        'alert_card': const {'group': 'actuar_ya', 'color': 'rojo', 'needs_cover': true, 'unattended': true, 'step': 1, 'next': 'monitoreo', 'fault': {'clears': true}},
        ...mas,
      };

  void servidor(Map<String, dynamic> alerta) => FakeSupabase.answers.addAll({
        'alerts': [alerta],
        'rpc/cover_arrival_minutes': 45,
      });

  group('C2: un tipo que la app no conoce', () {
    // Lo que agrega Isaac en la base: la app no tiene ese nombre escrito en ningún lado.
    final inventado = fila({
      'source': 'other', 'guard_id': 'g1', 'severity': 'orange', 'title': 'Portón eléctrico dañado', 'detail': 'No cierra.',
      'alert_card': const {'group': 'hoy', 'color': 'naranja', 'kind': 'porton_danado', 'needs_cover': false, 'unattended': true, 'step': 1, 'next': 'monitoreo'},
    });

    testWidgets('sale en la lista con su nombre y su color', (t) async {
      await pantalla(t, Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [inventado]))));
      expect(find.text('Portón eléctrico dañado'), findsOneWidget);
      final barras = t.widgetList<Icon>(find.byType(Icon)).where((i) => i.color == AppColors.orange);
      expect(barras, isNotEmpty, reason: 'naranja, el color de su fila en la tabla');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('y en su conversación, sin "Voy a cubrir"', (t) async {
      servidor(inventado);
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      expect(find.textContaining('Portón eléctrico dañado'), findsWidgets);
      expect(find.text('Sin atender'), findsOneWidget);
      expect(find.text('Voy a cubrir'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('C30: a quién le suena y cuándo, por sitio', () {
    Map<String, dynamic> tipo(String kind, String label, String color, int s, int m,
            {bool own = false, bool changeable = true, String source = 'fabrica', String who = 'supervisor'}) =>
        {
          'kind': kind, 'label': label, 'color': color, 'own': own, 'changeable': changeable, 'source': source, 'first_who': who,
          'wait_supervisor': s, 'wait_monitoreo': m, 'at_monitoreo': s, 'at_admin': s + m, 'def_supervisor': s, 'def_monitoreo': m,
          'min_supervisor': 5, 'max_supervisor': 60, 'min_monitoreo': 5, 'max_monitoreo': 60,
        };
    final filas = [
      tipo('naranja', 'Todas las naranjas', 'naranja', 16, 20, own: true),
      tipo('roja', 'Todas las rojas', 'roja', 8, 10, own: true),
      tipo('puesto_sin_guarda', 'Puesto sin guarda', 'roja', 8, 10),
      tipo('guarda_no_responde', 'Guarda no responde', 'roja', 2, 3, own: true),
      tipo('porton_danado', 'Portón eléctrico dañado', 'naranja', 16, 20),
      tipo('supervisor_sin_actividad', 'Supervisor sin actividad', 'naranja', 0, 0, own: true, changeable: false, who: 'supervisor,monitoreo,admin'),
    ];

    testWidgets('dice los minutos de cada uno, también de un tipo nuevo, y cabe en el teléfono y en la computadora', (t) async {
      await checkLayout(t, () => SiteAlertStepsCard(siteId: 's1', testRows: filas), label: 'A quién le suena');
      expect(find.text('Suena al supervisor de inmediato, a monitoreo a los 8 min y a la administración a los 18.'), findsNWidgets(2));
      expect(find.text('Suena al supervisor de inmediato, a monitoreo a los 16 min y a la administración a los 36.'), findsNWidgets(2));
      expect(find.text('Portón eléctrico dañado'), findsOneWidget);
      expect(find.text('No cambia estas, que tienen sus propios pasos: Guarda no responde.'), findsOneWidget);
      expect(find.text('Avisa una sola vez, al supervisor, a monitoreo y a la administración, a la vez. No tiene minutos que cambiar.'), findsOneWidget);
      expect(find.text('Cambiar minutos'), findsNWidgets(5), reason: 'el que avisa una sola vez no lleva botón');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('guarda el cambio, dice cómo queda antes de guardar y repite lo que contestó el servidor', (t) async {
      FakeSupabase.answers['rpc/site_alert_steps'] = filas;
      FakeSupabase.answers['rpc/set_site_alert_steps'] = 'Todas las rojas: suena al supervisor de inmediato, a monitoreo a los 12 min y a la administración a los 22.';
      await pantalla(t, const Scaffold(body: SingleChildScrollView(child: SiteAlertStepsCard(siteId: 's1'))));
      await t.tap(find.text('Cambiar minutos').first); // "Todas las rojas" va arriba
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '12');
      await t.pump();
      expect(find.textContaining('Quedaría así: Suena al supervisor de inmediato, a monitoreo a los 12 min y a la administración a los 22.'), findsOneWidget);
      await t.tap(find.text('Guardar'));
      await settle(t);
      expect(FakeSupabase.sent['rpc/set_site_alert_steps'], {'p_site': 's1', 'p_kind': 'roja', 'p_supervisor': 12, 'p_monitoreo': 10});
      expect(find.textContaining('a monitoreo a los 12 min y a la administración a los 22.'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('fuera de los límites: el motivo del servidor sale en la ventana y no se pierde lo escrito', (t) async {
      FakeSupabase.answers['rpc/site_alert_steps'] = filas;
      const motivo = 'El supervisor debe tener entre 5 y 60 minutos antes de que suba.';
      FakeSupabase.failures['rpc/set_site_alert_steps'] = {'code': '22023', 'message': motivo};
      await pantalla(t, const Scaffold(body: SingleChildScrollView(child: SiteAlertStepsCard(siteId: 's1'))));
      await t.tap(find.text('Cambiar minutos').first);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '4');
      await t.tap(find.text('Guardar'));
      await settle(t);
      expect(find.text(motivo), findsOneWidget);
      expect(find.widgetWithText(TextField, '4'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('quién va, hasta qué hora y qué toca hacer', () {
    testWidgets('va en camino: dice la hora y a quién le sube si no llega', (t) async {
      final a = conQuienVa(fila(), 'va', name: 'Persona B', who: const {'note': 'Voy saliendo'});
      await pantalla(t, Scaffold(body: attendCard(a)));
      final h = timeOf(DateTime.parse('${(a['alert_card'] as Map)['who']['until']}').toLocal());
      expect(find.text('Persona B va en camino a cubrir el puesto · llega a las $h.'), findsOneWidget);
      expect(find.text('Si a esa hora no llegó, vuelve a sonar y sube a monitoreo.'), findsOneWidget);
      expect(find.text('Motivo: Voy saliendo'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('pidió la segunda hora: quien decide puede esperarlo; se manda la misma persona con la hora que pidió', (t) async {
      final pide = DateTime.now().add(const Duration(minutes: 30));
      servidor(conQuienVa(fila(), 'tarde', name: 'Persona B',
          who: {'moved': true, 'asked': pide.toUtc().toIso8601String(), 'asked_note': 'Hay un choque en la ruta'}));
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      expect(find.textContaining('ahora dice que a las ${timeOf(pide)}'), findsOneWidget);
      expect(find.text('Motivo: Hay un choque en la ruta'), findsOneWidget);
      expect(find.text('Decida: esperar a Persona B o mandar a otra persona.'), findsOneWidget);
      await t.tap(find.text('Esperar a Persona B'));
      await settle(t);
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Ya viene cerca');
      await t.tap(find.text('Esperar'));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/shift_cover'] as Map?;
      expect(sent?['p_shift'], 't1');
      expect(sent?['p_covered_by'], 'u9');
      expect(DateTime.parse('${sent?['p_eta']}').difference(pide).inSeconds, 0);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('a quien no le toca decidir no le sale "Esperar a…": lee quién decide', (t) async {
      servidor(conQuienVa(fila(), 'tarde', name: 'Persona B', card: const {
        'wait': false, 'decides': 'La hora ya se cambió una vez. Ahora decide monitoreo si la esperan. Usted puede mandar a otra persona.',
      }));
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      expect(find.text('Esperar a Persona B'), findsNothing);
      expect(find.textContaining('Ahora decide monitoreo si la esperan'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('"Entendido" de otro no la muestra atendida mientras le siga sonando a alguien', (t) async {
      servidor(fila({'response_kind': 'ack', 'response_name': 'Persona C', 'first_response_at': '2026-12-25T06:00:00Z'}));
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      expect(find.text('Sin atender'), findsOneWidget);
      expect(find.text('En atención'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('"Lo confirmé por llamada"', () {
    Map<String, dynamic> callada(int? max) => fila({
          'guard_id': 'g1', 'source': 'presence', 'severity': 'orange', 'title': 'Sin señales del guarda',
          'alert_card': {'group': 'hoy', 'color': 'naranja', 'needs_cover': false, 'unattended': true, 'step': 1, 'next': 'monitoreo', 'call_max': max},
        });

    testWidgets('sale solo donde el servidor lo acepta', (t) async {
      servidor(callada(null));
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      expect(find.text(callConfirmLabel), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('sin internet y una hora: pide escribir qué acordaron, manda la hora y repite lo que contestó el servidor', (t) async {
      servidor(callada(60));
      FakeSupabase.answers['rpc/alert_respond'] = {'ok': true, 'message': 'Queda a su nombre hasta las 3:10.'};
      await pantalla(t, const AlertChatPage(alertId: 'a1'));
      await t.tap(find.text(callConfirmLabel));
      await t.pumpAndSettle();
      await t.tap(find.text('Está en el puesto, pero sin internet'));
      await t.tap(find.text('1 hora'));
      await t.pump();
      expect(find.textContaining('suena otra vez y sube a monitoreo'), findsOneWidget);
      await t.tap(find.text('Guardar'));
      await t.pump();
      expect(find.text('Escriba qué le dijo el guarda y qué acordaron.'), findsOneWidget);
      expect(FakeSupabase.sent['rpc/alert_respond'], isNull);
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Se queda; le mandan saldo');
      await t.tap(find.text('Guardar'));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/alert_respond'] as Map?;
      expect(sent?['p_kind'], 'call_no_data');
      expect(sent?['p_note'], 'Se queda; le mandan saldo');
      expect(DateTime.parse('${sent?['p_eta']}').difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
      expect(find.text('Queda a su nombre hasta las 3:10.'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    test('nunca ofrece más de lo que el servidor acepta', () {
      expect(callConfirmMinutes(15), [5, 10, 15]);
      expect(callConfirmMinutes(60), [5, 10, 15, 30, 45, 60]);
    });
  });

  group('el expediente', () {
    Widget panel() => Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')));

    testWidgets('antes de cerrarla con la causa viva dice qué va a pasar', (t) async {
      const aviso = 'Garita sigue sin guarda. Si la cierra, vuelve a sonar a los 30 minutos y le toca a monitoreo.';
      final a = fila();
      servidor({...a, 'alert_card': {...a['alert_card'] as Map, 'close_warning': aviso}});
      await pantalla(t, panel());
      await t.tap(find.text('Cerrar el caso con resultado'));
      await t.pumpAndSettle();
      expect(find.text(aviso), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si solo lo cierra el administrador lo dice al abrirlo, con el motivo del servidor', (t) async {
      const motivo = 'Quien iba a cubrir no llegó, así que esta alerta la cierra el administrador. Usted puede mandar a otra persona.';
      final a = fila({'alert_admin_only': true});
      servidor({...a, 'alert_card': {...a['alert_card'] as Map, 'admin_only': motivo}});
      await pantalla(t, panel());
      expect(find.text(motivo), findsOneWidget);
      expect(find.text('Cerrar el caso con resultado'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });
}
