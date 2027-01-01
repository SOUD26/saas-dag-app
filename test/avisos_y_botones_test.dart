import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_live.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/panic/panic_open_banner.dart';
import 'package:saas_dag_app/panic/panic_screens.dart';
import 'package:saas_dag_app/push/phone_setup.dart';
import 'package:saas_dag_app/push/push.dart' show PushGate, SetupStrip;
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/case_rings.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/sites/site_parts.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, person, settle;
import 'support/panel_server.dart';

/// Diseño: docs/disenos/avisos-y-botones-de-las-pantallas.md. Los números son los de sus casos.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start(timed: true); // con el mismo aviso de "esto no está en kReads" que la app
    await FakeSupabase.signIn();
  });

  setUp(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
  });

  int asked(String path) => FakeSupabase.asked.where((p) => p == path).length;

  Future<void> wait(WidgetTester t, [Duration d = Duration.zero]) async {
    await t.pump(d);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 10));
    }
  }

  /// Un cambio en vivo.
  void changed() => AlertLive.instance.tick.value++;

  final navigator = GlobalKey<NavigatorState>();
  Future<void> open(WidgetTester t, Widget page) async {
    await t.pumpWidget(MaterialApp(navigatorKey: navigator, theme: buildTheme(), home: const SizedBox()));
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => page));
    await wait(t);
  }

  Future<void> cover(WidgetTester t) async {
    navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
    await wait(t, const Duration(seconds: 1));
  }

  Future<void> uncover(WidgetTester t) async {
    navigator.currentState!.pop();
    await wait(t, const Duration(seconds: 1));
    await wait(t, const Duration(seconds: 1)); // el primer cuadro arranca la salida; este la termina
  }

  testWidgets('C1 y C3: Expedientes se pone al día solo, con un mínimo de 60 s, y deja de pedir al cerrarse', (t) async {
    await open(t, const AlertHistoryPage());
    expect(asked('rpc/case_files'), 1);

    changed();
    changed();
    changed();
    await wait(t, const Duration(seconds: 50));
    expect(asked('rpc/case_files'), 1, reason: 'todavía no pasa el mínimo');
    await wait(t, const Duration(seconds: 15));
    expect(asked('rpc/case_files'), 2, reason: 'varios avisos, un pedido');

    await wait(t, const Duration(minutes: 2));
    expect(asked('rpc/case_files'), 2, reason: 'sin avisos no se pide');

    await cover(t);
    changed();
    await wait(t, const Duration(minutes: 2));
    expect(asked('rpc/case_files'), 2, reason: 'con otra página encima no pide');
    await uncover(t);
    expect(asked('rpc/case_files'), 3, reason: 'al volver, una vez');

    await uncover(t); // se cierra Expedientes
    await wait(t, const Duration(minutes: 2));
    changed();
    await wait(t, const Duration(minutes: 2));
    expect(asked('rpc/case_files'), 3);
  });

  testWidgets('C1: sin conexión en vivo, Expedientes se pone al día a los 5 minutos', (t) async {
    AlertLive.instance.start();
    await open(t, const AlertHistoryPage());
    final first = asked('rpc/case_files');
    await wait(t, const Duration(minutes: 4, seconds: 30));
    expect(asked('rpc/case_files'), first);
    await wait(t, const Duration(minutes: 1));
    expect(asked('rpc/case_files'), first + 1);
    await t.pumpWidget(const SizedBox());
    AlertLive.instance.stop();
    await wait(t, const Duration(minutes: 2));
  });

  test('C2: qué pide la ficha según por qué le avisan', () {
    expect(sitePartsOfLive(LiveWhy.minute), {SitePart.data, SitePart.board});
    expect(sitePartsOfLive(LiveWhy.notice), {SitePart.board, SitePart.log});
    expect(sitePartsOfLive(LiveWhy.own), {SitePart.board, SitePart.log});
    expect(sitePartsOfLive(LiveWhy.back), kWholeSite);
  });

  testWidgets('C2 y C3: la ficha abierta pide tablero y bitácora con un cambio, y nada al cerrarse', (t) async {
    PanelServer().install();
    t.view.physicalSize = const Size(1280, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t, const Scaffold(body: SiteDetailPage(siteId: 's1', asAdmin: true)));
    await wait(t, const Duration(seconds: 10));
    final (sites, log, board) = (asked('sites'), asked('site_log'), asked('rpc/supervisor_overview'));
    final visits = asked('rpc/site_inside');

    changed();
    await wait(t, const Duration(seconds: 10));
    expect(asked('rpc/supervisor_overview'), board + 1);
    expect(asked('site_log'), log + 1);
    expect(asked('sites'), sites, reason: 'los datos no cambian con una alerta');
    expect(asked('rpc/site_inside'), visits);

    await uncover(t);
    expect(find.byType(SiteDetailPage), findsNothing);
    FakeSupabase.asked.clear();
    changed();
    await wait(t, const Duration(minutes: 2));
    expect(FakeSupabase.asked, isEmpty);
  });

  /// La ficha del sitio abierta, con lo que conteste [PanelServer] más [extra].
  Future<void> openSite(WidgetTester t, [Map<String, Object?> extra = const {}]) async {
    PanelServer().install();
    FakeSupabase.answers.addAll(extra);
    t.view.physicalSize = const Size(1280, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await open(t, const Scaffold(body: SiteDetailPage(siteId: 's1', asAdmin: true)));
    await wait(t, const Duration(seconds: 10));
  }

  testWidgets('C2: a la vuelta del minuto la ficha abierta pide datos y tablero, sin visitas ni bitácora', (t) async {
    AlertLive.instance.start();
    await openSite(t);
    FakeSupabase.asked.clear();
    await wait(t, const Duration(minutes: 1, seconds: 10));
    expect(asked('sites'), greaterThan(0));
    expect(asked('rpc/supervisor_overview'), greaterThan(0));
    expect(asked('rpc/site_inside'), 0);
    expect(asked('site_log'), 0);
    await t.pumpWidget(const SizedBox());
    AlertLive.instance.stop();
    await wait(t, const Duration(minutes: 2));
  });

  testWidgets('C2: lo que falló en la ficha no se vuelve a pedir con cada aviso', (t) async {
    FakeSupabase.failures['rpc/site_alerts_off'] = Exception('lenta');
    await openSite(t);
    final off = asked('rpc/site_alerts_off');
    expect(off, greaterThan(0));
    changed();
    await wait(t, const Duration(seconds: 10));
    expect(asked('rpc/site_alerts_off'), off);
    await t.pumpWidget(const SizedBox());
    await wait(t, const Duration(minutes: 2));
  });

  testWidgets('C2: con una anotación sin señal, la bitácora se sigue pidiendo y pregunta por su hora', (t) async {
    await openSite(t, {
      'site_log': [
        {'id': 'n1', 'category': 'novedad', 'body': 'Portón abierto', 'happened_at': '2027-01-01T10:00:00Z', 'offline': true, 'author_name': 'Beto'},
      ],
      'rpc/note_doubts': <Object>[],
    });
    final doubts = asked('rpc/note_doubts');
    expect(doubts, greaterThan(0));
    changed();
    await wait(t, const Duration(seconds: 10));
    expect(asked('rpc/note_doubts'), doubts + 1);
    await t.pumpWidget(const SizedBox());
    await wait(t, const Duration(minutes: 2));
  });

  const me = FakeSupabase.uid;
  Map<String, dynamic> panic({String? by, String role = 'supervisor', String? arrivedBy, String? closed, int reopened = 0}) => {
        'created_at': '2027-01-01T10:00:00Z',
        'attended_at': by == null ? null : '2027-01-01T10:01:00Z',
        'attended_name': by == null ? null : 'Ana',
        'attended_by': by,
        'attended_role': by == null ? null : role,
        'help_arrived_at': arrivedBy == null ? null : '2027-01-01T10:05:00Z',
        'help_arrived_by': arrivedBy,
        'help_arrived_name': arrivedBy == null ? null : 'Ana',
        'closed_at': closed,
        'reopen_count': reopened,
        'sender_name': 'Beto',
      };

  String line(Map<String, dynamic> e, String? reader) {
    final s = PanicHelpStatus.fromRow(e);
    return s.how.line(s.who,
        PanicScreens.eyeOf(s.how, me: reader, attendedBy: e['attended_by'] as String?, arrivedBy: e['help_arrived_by'] as String?));
  }

  String big(String state, PanicEye eye) => PanicScreens.of(state, eye, name: 'Beto', at: '10:00').title;

  test('C4: quien va lee "Usted"; los demás, el nombre; quien pidió auxilio, como antes', () {
    expect(line(panic(by: 'ana'), 'ana'), 'Usted va en camino');
    expect(line(panic(by: 'ana'), 'julia'), 'Ana va en camino');
    expect(big('quedo', PanicEye.goes), 'USTED VA EN CAMINO');
    expect(big('quedo', PanicEye.peer), 'USTED VA EN CAMINO');
    final beto = PanicHelpStatus.fromRow(panic(by: 'ana')).screen(queued: false);
    expect((beto.title, beto.text.startsWith('Ana va hacia usted desde las')), ('AYUDA EN CAMINO', true));
  });

  testWidgets('C4: la franja dice "Usted va en camino" a quien va', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: PanicOpenBanner(rows: [panic(by: 'ana')], onOpen: (_) {}, me: 'ana'))));
    expect(find.text('PÁNICO · Usted va en camino'), findsOneWidget);
  });

  testWidgets('C5: quien llegó no es por fuerza quien atiende', (t) async {
    final e = panic(by: 'marta', role: 'monitoreo', arrivedBy: me);
    expect(line(e, me), 'Usted ya llegó');
    expect(line(e, 'marta'), 'Ana ya llegó');
    final alert = {'source': 'panic', 'attend_state': 'en_sitio', 'attend_name': 'Marta', 'attend_by': 'marta', 'site_id': 's'};
    expect(attendSummary(alert), 'La ayuda ya llegó');
    await t.pumpWidget(MaterialApp(home: Scaffold(body: attendCard(alert, panic: e))));
    expect(find.text('Usted ya llegó.'), findsOneWidget);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: attendCard(alert))));
    expect(find.text('La ayuda ya llegó.'), findsOneWidget);
    expect(big('llego', PanicEye.goes), 'USTED YA LLEGÓ');
  });

  test('C6: quien atiende a distancia, o sin rol conocido, también lee "Usted"', () {
    expect(line(panic(by: 'marta', role: 'monitoreo'), 'marta'), 'Usted lo atiende a distancia');
    expect(line(panic(by: 'x', role: 'otro'), 'x'), 'Usted lo atiende');
  });

  test('C7: "Ya nadie va hacia usted" solo si alguien iba', () {
    String text(Map<String, dynamic> e) => PanicHelpStatus.fromRow(e).screen(queued: false).text;
    const shut = '2027-01-01T10:10:00Z';
    for (final e in [
      panic(closed: shut),
      panic(by: 'marta', role: 'monitoreo', closed: shut),
      panic(reopened: 1, closed: shut),
      panic(by: 'ana', arrivedBy: 'ana', closed: shut),
    ]) {
      expect(text(e), 'Si todavía necesita ayuda, llame o presione el SOS otra vez.');
    }
    expect(text(panic(by: 'ana', closed: shut)), startsWith('Ya nadie va hacia usted.'));
  });

  double light(Color c) {
    double part(double s) => s <= .03928 ? s / 12.92 : pow((s + .055) / 1.055, 2.4).toDouble();
    return .2126 * part(c.r) + .7152 * part(c.g) + .0722 * part(c.b);
  }

  testWidgets('C8: los botones de la franja de permisos se leen', (t) async {
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: SetupStrip(text: 'Falta', onFix: () {}, onCall: () {}))));
    final label = find.text('LLAMAR A MI SUPERVISOR');
    final color = DefaultTextStyle.of(t.element(label)).style.color!;
    final background = t.widget<Material>(find.ancestor(of: label, matching: find.byType(Material)).first).color!;
    final (a, b) = (light(color), light(background));
    expect((max(a, b) + .05) / (min(a, b) + .05), greaterThanOrEqualTo(4.5));
  });

  testWidgets('C10: "ARREGLAR" los avisos abre las notificaciones de la app; otro permiso, los ajustes de la app', (t) async {
    const alarm = MethodChannel('saasdag/alarm'), permissions = MethodChannel('flutter.baseflow.com/permissions/methods');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final opened = <String>[];
    var lost = 17; // el código del permiso que falta: 17 avisos, 16 batería
    messenger.setMockMethodCallHandler(alarm, (c) async {
      if (c.method == 'openNotificationSettings') opened.add('avisos');
      return switch (c.method) { 'manufacturer' => 'samsung', 'canFullScreen' || 'canOverlay' => true, _ => null };
    });
    messenger.setMockMethodCallHandler(permissions, (c) async {
      if (c.method == 'checkPermissionStatus') return c.arguments == lost ? 0 : 1;
      if (c.method == 'requestPermissions') return {for (final p in c.arguments as List) p: p == lost ? 0 : 1};
      if (c.method == 'openAppSettings') opened.add('app');
      return true;
    });
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.addAll(healthy());
    final guard = person(AppRole.guard);
    await PreparedMark.set(await SharedPreferences.getInstance(), guard.id);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    for (final (code, want) in [(17, 'avisos'), (16, 'app')]) {
      lost = code;
      opened.clear();
      await t.pumpWidget(MaterialApp(theme: buildTheme(), home: PushGate(key: ValueKey(code), profile: guard, child: const Scaffold())));
      await settle(t);
      await t.tap(find.text('ARREGLAR'));
      await settle(t);
      expect(opened, [want]);
    }

    await t.pumpWidget(const SizedBox());
    await wait(t, const Duration(minutes: 2));
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(alarm, null);
    messenger.setMockMethodCallHandler(permissions, null);
  });

  test('C11: qué le falta al teléfono lo contesta un solo lugar', () {
    PhoneSetup guard(Set<SetupItem> missing) =>
        PhoneSetup(role: AppRole.guard, missing: missing, prepared: true, skipped: true);
    expect((guard({}).view, guard({}).warns), (SetupView.ready, null));
    expect((guard({SetupItem.xiaomi}).view, guard({SetupItem.xiaomi}).warns), (SetupView.notice, SetupItem.xiaomi));
    expect(guard({SetupItem.xiaomi, SetupItem.notifications}).warns, SetupItem.notifications);
    // La tarjeta aparte, que se volvía a llenar cada 45 s con el último latido, ya no existe.
    expect(File('lib/screens/guard/guard_home.dart').readAsStringSync(), isNot(contains('Falta activar en el teléfono')));
    expect(File('lib/screens/guard/guard_beat.dart').readAsStringSync(), isNot(contains('List<String> missing')));
  });

  testWidgets('C12: el aviso del SMS se entiende, y sin confirmar no es lo mismo que no salió', (t) async {
    Future<String> told(Map<String, dynamic> row) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: CasePanicSms(panic: row))));
      return t.widget<Text>(find.byType(Text)).data!;
    }

    const advice = 'A alguno no le salió el mensaje y el teléfono no dice a cuál';
    expect(await told({'sms_total': 2, 'sms_confirmed': 1, 'sms_missing': 1}), contains(advice));
    final unsure = await told({'sms_total': 2, 'sms_confirmed': 1, 'sms_unknown': 1});
    expect(unsure, contains('Puede que sí les haya llegado'));
    expect(unsure, isNot(contains(advice)));
  });
}
