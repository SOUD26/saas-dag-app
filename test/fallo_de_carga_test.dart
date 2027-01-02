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
import 'support/load_fail.dart';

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
    await show(t, SiteAlertsCard(key: card, posts: const []), page: false);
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
    await show(t, SiteAlertsCard(key: card, posts: const []), page: false);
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
    expect(find.textContaining('$notUpdated: supervisores de cada sitio, documentos.'), findsOneWidget);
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
}
