import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_about.dart';
import 'package:saas_dag_app/models/profile.dart' show AppRole;
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_lane.dart' show PanicProgress;
import 'package:saas_dag_app/panic/sos_nav_item.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart' show showAlertSheet;
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Dos fallas del SOS del supervisor y del administrador en la web (24 dic, guiones de auditoría):
/// 1. El botón solo escuchaba al dedo y al ratón: quien usaba el teclado mantenía Enter y no salía nada (P7, S8).
/// 2. La lista decidía "es del sitio, se cierra sola" mirando si la alerta tiene guarda; el SOS en ruta no tiene, así que
///    se abría como una falla del sitio (contrato: nadie cierra su propio pánico y se le dice por qué).
void main() {
  setUpAll(() async {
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

  void size(WidgetTester t, Size s) {
    t.view.physicalSize = s;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Widget app(Widget home) => MaterialApp(
        theme: buildTheme(),
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
        home: home,
      );

  group('SOS con el teclado: el mismo gesto que el dedo', () {
    late List<({String id, ValueNotifier<PanicProgress> progress})> sent;
    late List<String> cancelled;

    // Con el rol guarda el botón entrega el envío a PanicContext: aquí se cuenta lo que sale, sin servidor. El gesto es el
    // mismo widget para los tres roles.
    setUp(() {
      sent = [];
      cancelled = [];
      PanicContext.guardSend = (id, pos, progress) async {
        sent.add((id: id, progress: progress));
        return true;
      };
      PanicContext.guardCancel = (id) async => cancelled.add(id);
    });
    tearDown(() {
      PanicContext.guardSend = null;
      PanicContext.guardCancel = null;
      PanicCurtain.state.value = null;
    });

    Future<void> boton(WidgetTester t, {bool bar = true}) async {
      await t.pumpWidget(app(Scaffold(
        body: TextButton(onPressed: () {}, child: const Text('Otro')),
        bottomNavigationBar: bar ? const SosNavItem(role: AppRole.guard) : const PanicButton(role: AppRole.guard, size: 56),
      )));
      Focus.of(t.element(find.text('SOS'))).requestFocus();
      await t.pump();
    }

    // Mantiene la tecla como el sistema: primero "abajo" y luego repeticiones.
    Future<void> hold(WidgetTester t, LogicalKeyboardKey key, Duration d) async {
      await t.sendKeyDownEvent(key);
      for (var ms = 0; ms < d.inMilliseconds; ms += 100) {
        await t.pump(const Duration(milliseconds: 100));
        await t.sendKeyRepeatEvent(key);
      }
    }

    for (final (name, key) in [('Enter', LogicalKeyboardKey.enter), ('Espacio', LogicalKeyboardKey.space)]) {
      for (final bar in [true, false]) {
        testWidgets('mantener $name 2 s envía UN pánico (${bar ? 'barra' : 'botón redondo'})', (t) async {
          await boton(t, bar: bar);
          await hold(t, key, const Duration(milliseconds: 2300));
          await t.sendKeyUpEvent(key);
          await settle(t);
          expect(sent, hasLength(1));
          expect(find.text('FUE UN ERROR'), findsOneWidget, reason: 'la misma ventana para arrepentirse');
          await FakeSupabase.closeScreen(t);
        });
      }
    }

    testWidgets('soltar antes de los 2 s no envía nada', (t) async {
      await boton(t);
      await hold(t, LogicalKeyboardKey.enter, const Duration(milliseconds: 1500));
      await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await t.pump(const Duration(seconds: 3));
      expect(sent, isEmpty);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si a media presión se cambia de ventana o de control, no envía nada', (t) async {
      await boton(t);
      await hold(t, LogicalKeyboardKey.enter, const Duration(milliseconds: 1000));
      FocusManager.instance.primaryFocus!.unfocus();
      await t.pump(const Duration(seconds: 3));
      expect(sent, isEmpty);
      await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('seguir con la tecla abajo no aprieta "FUE UN ERROR" ni envía otro', (t) async {
      await boton(t);
      await hold(t, LogicalKeyboardKey.enter, const Duration(milliseconds: 2300));
      await settle(t);
      // El navegador puede dejar elegido el botón de la ventana recién abierta.
      Focus.of(t.element(find.text('FUE UN ERROR'))).requestFocus();
      await t.pump();
      for (var i = 0; i < 10; i++) {
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('FUE UN ERROR'), findsOneWidget);
      expect(cancelled, isEmpty);
      await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
      // Soltar y volver a apretar sí es una decisión.
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(cancelled, [sent.single.id]);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('con el teclado se ve que el SOS está elegido, y el lector lo anuncia como botón', (t) async {
      final handle = t.ensureSemantics();
      FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
      Finder ring() => find.descendant(
          of: find.byType(PanicButton), matching: find.byWidgetPredicate((w) => w is Container && w.foregroundDecoration != null));
      for (final bar in [true, false]) {
        await boton(t, bar: bar);
        expect(ring(), findsOneWidget);
        expect(t.getSemantics(find.text('SOS')), isSemantics(isButton: true, isFocusable: true, isFocused: true));
        FocusManager.instance.primaryFocus!.unfocus();
        await t.pump();
        await t.pump();
        expect(ring(), findsNothing);
      }
      handle.dispose();
      await FakeSupabase.closeScreen(t);
    });
  });

  // El SOS en ruta: sin guarda y sin sitio.
  Map<String, dynamic> sos([Map<String, dynamic> mas = const {}]) => {
        'id': 'a1', 'site_id': null, 'post_id': null, 'guard_id': null, 'source': 'panic', 'source_id': 'p1', 'severity': 'red', 'title': 'PÁNICO',
        'detail': 'SOS del supervisor Sahir Monterroso, en ruta (no está en un sitio).',
        'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 3)).toIso8601String(),
        'case_state': 'open', 'response_kind': null, 'resolved_at': null, 'cover_state': null, 'sites': null,
        ...mas,
      };

  test('de una persona: con guarda, o un pánico aunque no lo tenga; lo demás es del sitio', () {
    expect(alertAboutPerson(guardId: 'g', source: 'presence'), isTrue);
    expect(alertAboutPerson(guardId: null, source: 'panic'), isTrue);
    expect(alertAboutPerson(guardId: null, source: 'relief'), isFalse);
    expect(alertAboutPerson(guardId: null, source: 'other'), isFalse);
  });

  group('El SOS sin guarda se abre en su caso, no como una falla del sitio', () {
    Future<void> abrir(WidgetTester t, {required bool own, required Size s}) async {
      size(t, s);
      FakeSupabase.answers.addAll({
        'profiles': [
          {'role': 'supervisor'},
        ],
        'alerts': [sos({'alert_own_panic': own})],
        'panic_events': [
          {'id': 'p1', 'sender_id': own ? FakeSupabase.uid : 'otra-persona'},
        ],
      });
      await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [sos()], testRole: 'supervisor')))));
      await t.pump();
      await t.tap(find.text('PÁNICO'));
      await settle(t);
      await settle(t);
      expect(find.byType(AlertChatPage), findsOneWidget);
      expect(find.textContaining('se cierra sola'), findsNothing);
      expect(find.text('En ruta'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      expect(t.takeException(), isNull);
    }

    for (final s in const [Size(360, 1200), Size(1280, 900)]) {
      testWidgets('el propio a ${s.width.toInt()} px: dice quién lo cierra, deja escribir y no ofrece respuestas que el servidor rechaza', (t) async {
        await abrir(t, own: true, s: s);
        expect(find.text('Este pánico lo envió usted: el caso lo cierra otra persona.'), findsOneWidget);
        expect(find.text('Cerrar el caso con resultado'), findsNothing);
        expect(find.byType(ActionChip), findsNothing);
        await t.enterText(find.byType(TextField), 'Estoy herido');
        await t.tap(find.byIcon(Icons.send_rounded));
        await settle(t);
        expect(FakeSupabase.sent['rpc/alert_respond'], containsPair('p_kind', 'text'));
        await FakeSupabase.closeScreen(t);
      });

      testWidgets('el de otra persona a ${s.width.toInt()} px: "Entendido" como hasta hoy, y nada que prometa ir', (t) async {
        await abrir(t, own: false, s: s);
        expect([for (final c in t.widgetList<ActionChip>(find.byType(ActionChip))) (c.label as Text).data], ['Entendido']);
        expect(find.textContaining('lo envió usted'), findsNothing);
        await FakeSupabase.closeScreen(t);
      });
    }

    test('"En atención" solo si alguien respondió: lo que escribe quien pidió auxilio no cuenta', () {
      String pill(Map<String, dynamic> a) => (((alertStatusPill(a) as Container).child as Text).data)!;
      expect(pill(sos()), 'Sin atender');
      expect(pill(sos({'first_response_at': '2026-12-24T10:00:00Z'})), 'En atención');
    });

    testWidgets('el administrador único: en su propio SOS sí ve cómo cerrar el caso', (t) async {
      size(t, const Size(360, 1400));
      FakeSupabase.answers.addAll({
        'profiles': [
          {'role': 'company_admin'},
        ],
        'alerts': [sos({'alert_own_panic': false})],
        'panic_events': [
          {'id': 'p1', 'sender_id': FakeSupabase.uid},
        ],
      });
      await t.pumpWidget(app(const AlertChatPage(alertId: 'a1')));
      await settle(t);
      await settle(t);
      expect(find.textContaining('lo cierra otra persona'), findsNothing);
      expect(find.text('Cerrar el caso con resultado'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si no se pudo saber quién lo envió se dice, no se ofrecen respuestas rápidas y se puede escribir', (t) async {
      size(t, const Size(360, 1400));
      FakeSupabase.answers.addAll({
        'profiles': [
          {'role': 'supervisor'},
        ],
        'alerts': [sos()],
      });
      FakeSupabase.failures['panic_events'] = {'code': '57014', 'message': 'canceling statement due to statement timeout'};
      await t.pumpWidget(app(const AlertChatPage(alertId: 'a1')));
      await settle(t);
      await settle(t);
      expect(find.textContaining('No se pudo actualizar: quién envió este SOS.'), findsOneWidget);
      expect(find.byType(ActionChip), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('administrador: desde su hoja llega a la conversación del SOS, donde se lee lo que escribió quien pidió ayuda', (t) async {
      size(t, const Size(360, 1400));
      FakeSupabase.answers.addAll({
        'profiles': [
          {'role': 'company_admin'},
        ],
        'alerts': [sos()],
        'panic_events': [
          {'id': 'p1', 'sender_id': 'otra-persona'},
        ],
        'alert_messages': [
          {'author_id': 'otra-persona', 'author_name': 'Sahir', 'author_role': 'supervisor', 'kind': 'text', 'body': 'Estoy herido', 'created_at': '2026-12-24T10:00:00Z'},
        ],
      });
      final a = AAlert(id: 'a1', source: 'panic', severity: 'red', title: 'PÁNICO', createdAt: DateTime.now());
      final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
      await t.pumpWidget(app(Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showAlertSheet(c, d, a, () async {}), child: const Text('abrir'))))));
      await t.tap(find.text('abrir'));
      await settle(t);
      await t.tap(find.text('Abrir la conversación del caso'));
      await settle(t);
      await settle(t);
      expect(find.text('Estoy herido'), findsOneWidget);
      expect(find.text('Sitio sin nombre'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('motor viejo: un "Entendido" no pasa a "Atendidas" un SOS que sigue abierto', (t) async {
      await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [sos({'response_kind': 'ack', 'response_name': 'Ana'})])))));
      await t.pump();
      expect(find.text('1 por atender'), findsOneWidget);
      expect(find.text('Todo atendido.'), findsNothing);
    });

    testWidgets('una condición del sitio sigue diciendo que se cierra sola', (t) async {
      size(t, const Size(360, 900));
      final fila = sos({'source': 'other', 'title': 'Sitio sin números de emergencia', 'severity': 'orange', 'site_id': 's1', 'alert_card': {'needs_cover': false}});
      await t.pumpWidget(app(Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [fila])))));
      await t.pump();
      await t.tap(find.text('Sitio sin números de emergencia'));
      await t.pumpAndSettle();
      expect(find.textContaining('se cierra sola cuando se corrige'), findsOneWidget);
    });
  });
}
