import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/admin/supervisor_file_page.dart';
import 'package:saas_dag_app/screens/admin/supervisors_status_card.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/sites/emergency_card.dart';
import 'package:saas_dag_app/screens/sites/gate_card.dart';
import 'package:saas_dag_app/screens/sites/guard_assign.dart';
import 'package:saas_dag_app/screens/sites/relief_card.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/sites/site_supervisors_card.dart';
import 'package:saas_dag_app/screens/super/super_home.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/screens/supervisor/supervisor_home.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// "Fallo = todo bien" (auditoría C8, H-41 a H-44): sin internet o con la base caída, ninguna tarjeta y ningún número
/// dice que todo está atendido. Cada pantalla se abre con el servidor fallando, con datos buenos que luego fallan, y se
/// recupera con Reintentar.
const down = {'code': '57014', 'message': 'canceling statement due to statement timeout'};
const notUpdated = 'No se pudo actualizar';

/// Lo que nunca puede leerse mientras la carga falla.
final allGood = RegExp(
    r'Todo atendido|[Tt]odo en orden|Todo revisado|Todo cerrado|Todo al día|^En orden$|Nada pendiente|Nada por atender|^Activo$');

const site = {
  'id': 's1', 'company_id': 'c1', 'name': 'Sitio Uno', 'status': 'approved', 'active': true, 'posts': 1,
  'lat': 14.8, 'lng': -91.5, 'radius_m': 50, 'client_id': null, 'visitor_control': true, 'pending_alerts': 0, 'pending_red': 0,
  'on_duty': [
    {'post': 'Garita', 'guard_id': 'g1', 'name': 'Guarda Uno', 'phone': null, 'since': '2026-12-22T12:00:00Z'},
  ],
};

/// Un servidor sano y sin nada pendiente: aquí sí se dice "todo en orden".
Map<String, Object?> healthy() => {
      'alerts': [],
      'rpc/alert_engine_on': true,
      'rpc/supervisor_overview': [site],
      'rpc/sites_attention': [],
      'rpc/site_alerts_off': [],
      'rpc/site_inside': [],
      'rpc/relief_status': [],
      'rpc/document_alerts': [],
      'rpc/novelty_counts': [],
      'rpc/monitor_status': {'on_duty': [], 'required': false, 'presence_minutes': 20},
      'rpc/supervisors_status': {
        'limit_minutes': 30,
        'supervisors': [
          {'id': 'u2', 'name': 'Supervisor Uno', 'sites': ['Sitio Uno'], 'on_duty_sites': 1, 'idle_minutes': 2, 'idle': false, 'unanswered': 0},
        ],
      },
      'sites': [site],
      'site_posts': [
        {'id': 'p1', 'name': 'Garita', 'guards_required': 1, 'guards_on_duty': 1, 'days': [1, 2, 3, 4, 5, 6, 7]},
      ],
      'supervisor_sites': [
        {'supervisor_id': 'u2', 'site_id': 's1'},
      ],
      'profiles': (Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}'
          ? [{'company_id': 'c1', 'role': 'company_admin'}]
          : u.queryParameters['role'] == 'eq.guard'
              ? [{'id': 'g1', 'full_name': 'Guarda Uno', 'active': true, 'company_id': 'c1'}]
              : [{'id': 'u2', 'full_name': 'Supervisor Uno', 'role': 'supervisor', 'active': true, 'company_id': 'c1'}],
      'guard_sites': [
        {'guard_id': 'g1', 'site_id': 's1', 'post_id': 'p1', 'active': true},
      ],
    };

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 14; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    await t.pump(const Duration(milliseconds: 40));
  }
}

Future<void> show(WidgetTester t, Widget w, {Size size = const Size(360, 5000), bool page = true}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    builder: (c, child) =>
        MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
    home: page ? w : Scaffold(body: SingleChildScrollView(child: w)),
  ));
  await settle(t);
}

/// Se cae todo lo que la prueba sabe contestar.
void serverDown() => FakeSupabase.failures.addAll({for (final k in FakeSupabase.answers.keys) k: down});

/// El botón de la franja (el aviso de "notificaciones" tiene el suyo).
final retry = find.descendant(of: find.byType(StaleStrip), matching: find.text('Reintentar'));

List<String> texts(WidgetTester t) => [
      for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? w.textSpan?.toPlainText() ?? '',
    ];

void expectNoAllGood(WidgetTester t, String where) {
  expect(texts(t).where(allGood.hasMatch), isEmpty, reason: '$where: dice que todo está bien con la carga fallando');
  expect(find.textContaining(notUpdated), findsWidgets, reason: '$where: no dice que no se pudo actualizar');
  expect(retry, findsWidgets, reason: '$where: no deja reintentar');
}

Profile person(AppRole role) =>
    Profile(id: FakeSupabase.uid, role: role, fullName: 'Persona Prueba', active: true, companyId: 'c1', companyName: 'Empresa', companyCode: 'ABC');

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
  });
  tearDown(FakeSupabase.failures.clear);

  final screens = <String, (Widget Function(), bool)>{
    'Alertas del sitio': (() => const SiteAlertsCard(), false),
    'Supervisor': (() => SupervisorHome(profile: person(AppRole.supervisor)), true),
    'Monitoreo': (() => MonitorHome(profile: person(AppRole.monitoreo)), true),
    'Panel del administrador': (() => AdminHome(profile: person(AppRole.companyAdmin)), true),
    'Súper administrador': (() => SuperHome(profile: person(AppRole.superAdmin)), true),
    'Ficha del sitio': (() => const SiteDetailPage(siteId: 's1', asAdmin: true), true),
    'Supervisores': (() => const SupervisorsStatusCard(companyId: 'c1'), false),
    'Ficha del supervisor': (() => const SupervisorFilePage(supervisorId: 'u2'), true),
    'Relevo': (() => const ReliefSiteCard(siteId: 's1'), false),
  };

  for (final e in screens.entries) {
    testWidgets('${e.key}: si la primera carga falla no dice que todo está bien (360 y 1280 px)', (t) async {
      FakeSupabase.answers['rpc/supervisor_file'] = {'name': 'Supervisor Uno'};
      serverDown();
      for (final size in const [Size(360, 5000), Size(1280, 5000)]) {
        await show(t, KeyedSubtree(key: ValueKey(size), child: e.value.$1()), size: size, page: e.value.$2);
        expect(t.takeException(), isNull);
        expect(narrowTexts(t).where((x) => x.contains(RegExp('[A-Za-z]{2}.*»'))), isEmpty, reason: '${e.key} a ${size.width} px');
        expectNoAllGood(t, e.key);
      }
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('Alertas: con datos buenos lo dice, si luego falla lo retira con la hora, y Reintentar lo recupera', (t) async {
    final card = GlobalKey<SiteAlertsCardState>();
    await show(t, SiteAlertsCard(key: card), page: false);
    expect(find.text('Todo atendido.'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);

    serverDown();
    card.currentState!.reload();
    await settle(t);
    expectNoAllGood(t, 'Alertas');
    expect(find.textContaining('Lo que ve es de las'), findsOneWidget);

    FakeSupabase.failures.clear();
    await t.tap(retry.first);
    await settle(t);
    expect(find.text('Todo atendido.'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Alertas: lo pendiente que ya se veía se queda a la vista cuando falla', (t) async {
    FakeSupabase.answers['alerts'] = [
      {
        'id': 'a1', 'site_id': 's1', 'guard_id': 'g1', 'source': 'presence', 'severity': 'red', 'title': 'Puesto sin guarda',
        'created_at': DateTime.now().toUtc().toIso8601String(), 'case_state': 'open', 'sites': {'name': 'Sitio Uno'},
      },
    ];
    final card = GlobalKey<SiteAlertsCardState>();
    await show(t, SiteAlertsCard(key: card), page: false);
    expect(find.text('1 por atender'), findsOneWidget);
    serverDown();
    card.currentState!.reload();
    await settle(t);
    expect(find.text('1 por atender'), findsOneWidget);
    expect(find.textContaining('Puesto sin guarda'), findsOneWidget);
    expectNoAllGood(t, 'Alertas');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Supervisor: el sitio en verde pasa a "Sin actualizar" cuando falla, y vuelve al reintentar', (t) async {
    await show(t, SupervisorHome(profile: person(AppRole.supervisor)));
    expect(find.text('En orden'), findsOneWidget);
    serverDown();
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator).first).show();
    await settle(t);
    await settle(t);
    expectNoAllGood(t, 'Supervisor');
    expect(find.text('Sin actualizar'), findsOneWidget);
    expect(find.textContaining('Lo que ve es de las'), findsOneWidget);
    FakeSupabase.failures.clear();
    await t.tap(retry.first);
    await settle(t);
    expect(find.text('En orden'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Supervisor: sin carga puede ir a Más y cerrar sesión', (t) async {
    serverDown();
    await show(t, SupervisorHome(profile: person(AppRole.supervisor)));
    await t.tap(find.text('Más'));
    await settle(t);
    expect(find.text('Cerrar sesión'), findsOneWidget);
    expectNoAllGood(t, 'Supervisor, Más');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Sitios: si solo fallan los avisos sin respuesta, ningún sitio sale en orden', (t) async {
    FakeSupabase.failures['rpc/sites_attention'] = down;
    for (final w in [
      SupervisorHome(profile: person(AppRole.supervisor)),
      MonitorHome(profile: person(AppRole.monitoreo)),
      const SiteDetailPage(siteId: 's1', asAdmin: true),
    ]) {
      await show(t, w);
      expect(texts(t).where((x) => RegExp(r'[Tt]odo en orden|^En orden$').hasMatch(x)), isEmpty, reason: '$w');
      expect(find.textContaining(notUpdated), findsWidgets, reason: '$w');
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Panel: si solo fallan los documentos no pone 0, y la lista de Sitios no inventa', (t) async {
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
    expect(find.text('Nada pendiente. Todo revisado.'), findsOneWidget);
    expect(find.text(kNoData), findsNothing);
    await FakeSupabase.closeScreen(t);

    FakeSupabase.failures.addAll({'rpc/document_alerts': down, 'supervisor_sites': down, 'rpc/supervisor_overview': down});
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
    expect(find.textContaining('$notUpdated: documentos, supervisores de cada sitio.'), findsOneWidget);
    expect(find.text(kNoData), findsNWidgets(2)); // documentos y sitios sin supervisor
    await t.tap(find.text('Sitios'));
    await settle(t);
    expect(find.text('En orden'), findsNothing);
    expect(find.text('Sin actualizar'), findsOneWidget);
    expect(find.textContaining('sin asignar'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Panel: si falla con datos en pantalla, los ceros y "Todo revisado" se retiran', (t) async {
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
    serverDown();
    await t.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Actualizar')));
    await settle(t);
    expectNoAllGood(t, 'Panel');
    expect(find.text('0'), findsNothing);
    await t.tap(find.text('Alertas'));
    await settle(t);
    expectNoAllGood(t, 'Panel, Alertas');
    expect(find.text('0'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Ficha del sitio: lo que no cargó no se deja editar (guardar borraría lo que ya hay)', (t) async {
    final cards = <String, (Widget, String)>{
      'Editar': (const SiteEmergencyCard(siteId: 's1'), 'Falta: Policía'),
      'Asignar': (const SiteSupervisorsCard(siteId: 's1', companyId: 'c1', asAdmin: true), 'Sin supervisor'),
      'Asignar ': (const SiteGuardsCard(siteId: 's1', companyId: 'c1'), 'Sin guardas'),
    };
    FakeSupabase.answers.addAll({'site_emergency_numbers': [], 'rpc/site_supervisors': []});
    serverDown();
    for (final e in cards.entries) {
      await show(t, e.value.$1, page: false);
      final button = find.ancestor(of: find.text(e.key.trim()), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
      expect(t.widget<ButtonStyleButton>(button.first).onPressed, isNull, reason: e.value.$2);
      expect(find.textContaining(e.value.$2), findsNothing);
      expectNoAllGood(t, e.value.$2);
    }
    FakeSupabase.failures.clear();
    await t.tap(retry.first);
    await settle(t);
    final button = find.ancestor(of: find.text('Asignar'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
    expect(t.widget<ButtonStyleButton>(button.first).onPressed, isNotNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Garita: si falla no dice "Ninguna garita vinculada"', (t) async {
    FakeSupabase.answers.addAll({'rpc/gatekeepers_list': [], 'rpc/gate_devices_list': []});
    serverDown();
    await show(t, const GateSiteCard(siteId: 's1', asAdmin: true), page: false);
    expect(find.textContaining('Ninguna garita'), findsNothing);
    expect(find.textContaining('Sin porteros'), findsNothing);
    expectNoAllGood(t, 'Garita');
    await FakeSupabase.closeScreen(t);
  });

  test('SiteLevels: un sitio sin confirmar nunca es "ok", pero lo grave conocido se mantiene', () {
    final ok = Map<String, dynamic>.of(site), red = {...site, 'pending_red': 1, 'pending_alerts': 1};
    expect(SiteLevels.of(ok), SiteLevel.ok);
    markUnsure([ok, red]);
    expect(SiteLevels.of(ok), SiteLevel.unknown);
    expect(SiteLevels.of(red), SiteLevel.red);
  });

  test('LoadState: solo una carga completa y sin fallo posterior es buena', () {
    final s = LoadState();
    expect((s.good, s.waiting), (false, true));
    s.fail();
    expect((s.good, s.waiting, s.at), (false, false, null));
    s.ok(now: DateTime(2026, 12, 22, 9));
    expect((s.good, s.failed), (true, false));
    s.fail();
    expect((s.good, s.at), (false, DateTime(2026, 12, 22, 9)));
  });

  // Guardián: una pantalla nueva no puede volver a escribir "todo bien" por su cuenta.
  test('Las frases de "todo bien" solo salen de las piezas que saben si el dato es bueno', () {
    const allowed = {
      'lib/screens/sites/site_alerts_card.dart', // emptyPendingText, detrás de LoadState.good
      'lib/screens/supervisor/site_board.dart', // SiteLevels.label, nivel ok
      'lib/screens/admin/sites_view.dart', // compara con la etiqueta de SiteLevels
    };
    final phrase = RegExp(r"'[^']*(Todo atendido|[Tt]odo en orden|Todo revisado|Todo cerrado|Todo al día|Nada pendiente)[^']*'");
    final bad = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = f.path.replaceAll('\\', '/');
      // En la app del guarda "Todo en orden" lo dice el guarda, no el sistema.
      if (!path.endsWith('.dart') || path.startsWith('lib/screens/guard/') || allowed.contains(path)) continue;
      for (final line in f.readAsLinesSync()) {
        if (phrase.hasMatch(line) && !line.contains('AllGood(')) bad.add('$path: ${line.trim()}');
      }
    }
    expect(bad, isEmpty, reason: 'use AllGood dentro de un LoadScope (lib/widgets/load_state.dart)');
  });
}
