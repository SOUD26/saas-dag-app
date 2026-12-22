import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_access.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';
import 'package:saas_dag_app/screens/admin/client_form.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/screens/supervisor/supervisor_home.dart';
import 'package:saas_dag_app/screens/supervisor/cover_active.dart';
import 'package:saas_dag_app/widgets/app_sheet.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';

const wide = Size(900, 5000);
final update = find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Actualizar'));

/// Segunda vuelta del revisor al PR 202 (B1 a B3 fallaban en 22ae3d3): lo que se guarda como lista entera se lee del
/// servidor al abrir, no del panel, que puede ser viejo. B6 a B9 salieron al buscar la misma falla en el resto.
void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.answers.clear();
    FakeSupabase.sent.clear();
  });
  tearDown(() {
    FakeSupabase.failures.clear();
    FakeSupabase.allDown = null;
  });

  testWidgets('B1 Panel entero sin actualizar: "Sitios que supervisa" no se puede guardar encima', (t) async {
    FakeSupabase.answers.addAll(healthy());
    var saved = 0;
    FakeSupabase.answers['rpc/set_supervisor_sites'] = (Uri u) {
      saved++;
      return null;
    };
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)), size: wide);
    FakeSupabase.allDown = down; // modo avión
    await t.tap(update);
    await settle(t);
    expect(find.textContaining(notUpdated), findsWidgets);
    await t.tap(find.text('Personal').last);
    await settle(t);
    await t.tap(find.textContaining('Supervisores (').last);
    await settle(t);
    await t.tap(find.text('Supervisor Uno').last);
    await settle(t);
    await settle(t);
    final sheet = find.byType(Dialog);
    FakeSupabase.allDown = null; // vuelve la señal, la hoja sigue abierta
    final b = find.descendant(of: sheet, matching: find.ancestor(of: find.byIcon(Icons.edit_location_alt_rounded), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)));
    if (b.evaluate().isNotEmpty) await t.tap(b.first, warnIfMissed: false);
    await settle(t);
    if (find.text('Guardar').evaluate().isNotEmpty) await t.tap(find.text('Guardar').last);
    await settle(t);
    await t.pump(const Duration(seconds: 6));
    await FakeSupabase.closeScreen(t);
    expect(saved, 0, reason: 'guardó la lista vieja encima de la del servidor');
  });

  testWidgets('B2 Ficha del guarda: "Reintentar" del turno de hoy sirve de algo', (t) async {
    final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], stale: const {AdminPart.shifts: null});
    await show(t, ShiftLogSection(d: d, guardId: 'g1'), size: wide, page: false);
    expect(find.textContaining('turno de hoy'), findsOneWidget);
    await t.tap(retry.first); // el servidor ya contesta bien
    await settle(t);
    final still = find.textContaining('turno de hoy').evaluate().length;
    await FakeSupabase.closeScreen(t);
    expect(still, 0, reason: 'todo contesta bien y la franja no se va nunca');
  });

  testWidgets('B3 Cliente: con el panel viejo, guardar "Sitios del cliente" conserva el que otro le acaba de dar', (t) async {
    FakeSupabase.answers.addAll(healthy());
    FakeSupabase.answers['clients'] = [{'id': 'cl1', 'name': 'Cliente Uno', 'company_id': 'c1', 'active': true}];
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)), size: wide);
    FakeSupabase.allDown = down;
    await t.tap(update);
    await settle(t);
    FakeSupabase.allDown = null;
    // Mientras tanto otra persona creó el sitio s9 y se lo dio a este cliente.
    final panel = FakeSupabase.answers['sites'];
    FakeSupabase.answers['sites'] =
        (Uri u) => u.queryParameters['client_id'] == 'eq.cl1' ? [{'id': 's9', 'name': 'Sitio Nuevo'}] : panel;
    await t.tap(find.text('Clientes').last);
    await settle(t);
    await t.tap(find.text('Cliente Uno').last);
    await settle(t);
    await settle(t);
    expect(find.byType(ClientFormPage), findsOneWidget);
    expect(find.text('Sitio Nuevo'), findsOneWidget);
    await t.tap(find.text('Asignar').last);
    await settle(t);
    await t.tap(find.text('Guardar').last);
    await settle(t);
    await t.pump(const Duration(seconds: 6));
    await FakeSupabase.closeScreen(t);
    expect((FakeSupabase.sent['rpc/set_client_sites'] as Map)['p_sites'], ['s9']);
  });

  testWidgets('B3b Cliente: si sus sitios no cargaron, no hay ficha ni "Asignar"', (t) async {
    FakeSupabase.answers['clients'] = [{'id': 'cl1', 'name': 'Cliente Uno', 'company_id': 'c1', 'active': true}];
    FakeSupabase.failures['sites'] = down;
    await show(t, ClientFormPage(d: panel(), companyId: 'c1', reload: () async {}, clientId: 'cl1'), size: wide);
    expect(find.text('Asignar'), findsNothing);
    expect(find.text('Guardar cambios'), findsNothing);
    expect(find.text('Ninguno todavía.'), findsNothing);
    expect(retry, findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('B4 Rondas: si falla al refrescar, los ajustes quedan bloqueados y Reintentar los libera', (t) async {
    var saved = 0;
    FakeSupabase.answers['rpc/save_patrol_settings'] = (Uri u) {
      saved++;
      return {};
    };
    await show(t, const PatrolPage(siteId: 's1', siteName: 'S', asAdmin: true), size: wide);
    FakeSupabase.allDown = down;
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await settle(t);
    await settle(t);
    FakeSupabase.allDown = null;
    await t.tap(find.text('Guardar'), warnIfMissed: false);
    await settle(t);
    expect(saved, 0);
    await t.tap(retry.first);
    await settle(t);
    expect(find.textContaining(notUpdated), findsNothing);
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(saved, 1);
    await t.pump(const Duration(seconds: 6));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('B5 Quien cubre: si falla, su franja "Está cubriendo" y "Me voy" siguen', (t) async {
    FakeSupabase.answers['rpc/my_cover_pending'] = [];
    FakeSupabase.answers['rpc/my_cover_active'] = [
      {'event_id': 'e1', 'site_id': 's1', 'site': 'Casa', 'site_name': 'Casa', 'post_id': 'p1', 'post': 'Garita', 'since': '2026-12-22T12:00:00Z', 'arrived_at': '2026-12-22T12:00:00Z', 'alone': false, 'post_missing': false},
    ];
    await show(t, const CoverActiveBanner(), size: wide, page: false);
    final before = texts(t);
    FakeSupabase.allDown = down;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    final after = texts(t);
    await FakeSupabase.closeScreen(t);
    expect(before.any((x) => x.contains('cubriendo')), isTrue);
    for (final x in before) {
      expect(after, contains(x));
    }
  });

  testWidgets('B6 Supervisor: la ventana lee sus sitios al abrir y no pierde el que otro le acaba de dar', (t) async {
    FakeSupabase.answers['supervisor_sites'] = [
      {'site_id': 's1', 'sites': {'name': 'Sitio Uno'}},
      {'site_id': 's9', 'sites': {'name': 'Sitio Nuevo'}},
    ];
    await openAccess(t, 'supervisor'); // el panel solo conoce s1
    expect(find.text('Sitio Nuevo'), findsOneWidget);
    await t.tap(find.text('Asignar'));
    await settle(t);
    await t.tap(find.text('Guardar').last);
    await settle(t);
    await t.pump(const Duration(seconds: 6));
    await FakeSupabase.closeScreen(t);
    expect((FakeSupabase.sent['rpc/set_supervisor_sites'] as Map)['p_site_ids'], unorderedEquals(['s1', 's9']));
  });

  testWidgets('B7 Guarda: "Sitios y puesto" no le quita un sitio que el panel todavía no conoce', (t) async {
    FakeSupabase.failures['guard_sites'] = down; // la ventana no pudo leer sus sitios
    await openAccess(t, 'guard');
    expect(find.textContaining('sitios del guarda'), findsOneWidget);
    expect(find.textContaining('Sin sitio no puede iniciar turno'), findsNothing);
    FakeSupabase.failures.clear();
    FakeSupabase.answers['guard_sites'] = [
      {'site_id': 's1', 'post_id': null, 'sites': {'name': 'Sitio Uno'}},
      {'site_id': 's9', 'post_id': null, 'sites': {'name': 'Sitio Nuevo'}},
    ];
    await t.tap(find.text('Asignar'));
    await settle(t);
    await t.tap(find.text('Guardar').last);
    await settle(t);
    await t.pump(const Duration(seconds: 6));
    expect(find.textContaining(notUpdated), findsNothing); // al guardar se volvió a leer
    await FakeSupabase.closeScreen(t);
    final items = (FakeSupabase.sent['rpc/set_guard_sites'] as Map)['p_items'] as List;
    expect([for (final i in items) (i as Map)['site_id']], unorderedEquals(['s1', 's9']));
  });

  testWidgets('B8 Ventana abierta desde datos viejos: sabe que lo son', (t) async {
    late bool good;
    await show(t, LoadScope(good: false, child: Builder(builder: (c) => TextButton(
        onPressed: () => showAppSheet<void>(c, builder: (x) {
              good = LoadScope.of(x);
              return const NoneText('Ninguno.');
            }),
        child: const Text('Abrir')))), size: wide);
    await t.tap(find.text('Abrir'));
    await settle(t);
    expect(good, isFalse);
    expect(find.text('Ninguno.'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('B9 Novedades por sitio: si no se pudieron contar se dice, y Reintentar lo arregla', (t) async {
    FakeSupabase.answers['rpc/novelty_counts'] = [];
    FakeSupabase.failures['rpc/novelty_counts'] = down;
    for (final w in const [360.0, 1280.0]) {
      await show(t, SiteGrid(key: ValueKey(w), sites: const [site], onOpen: (_) {}), size: Size(w, 5000), page: false);
      expect(t.takeException(), isNull, reason: '$w px');
      expect(find.textContaining('novedades del guarda'), findsOneWidget);
      expect(find.text(kNoData), findsOneWidget);
    }
    FakeSupabase.failures.clear();
    await t.tap(retry);
    await settle(t);
    expect(find.textContaining(notUpdated), findsNothing);
    expect(find.text(kNoData), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('B10 Supervisor sin sitios: si luego falla, no dice "Aún no tienes sitios" y hay una sola franja', (t) async {
    FakeSupabase.answers.addAll({...healthy(), 'rpc/supervisor_overview': []});
    await show(t, SupervisorHome(profile: person(AppRole.supervisor)), size: wide);
    expect(find.textContaining('Aún no tienes sitios'), findsOneWidget);
    FakeSupabase.allDown = down;
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator).first).show();
    await settle(t);
    await settle(t);
    expect(find.textContaining('Aún no tienes sitios'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });
}

/// Un panel que se quedó viejo: solo conoce el sitio s1.
AdminData panel() => AdminData(
      companyId: 'c1', clients: const [], guards: const [], verifs: const [],
      sites: [const ASite(id: 's1', name: 'Sitio Uno', radius: 50, active: true, status: 'approved')],
      assign: const {'p1': {'s1'}}, supAssign: const {'p1': {'s1'}},
    );

Future<void> openAccess(WidgetTester t, String role) async {
  final p = AStaff(id: 'p1', name: 'Persona Uno', role: role, active: true);
  await show(t, Builder(builder: (c) => TextButton(onPressed: () => showAccessSheet(c, panel(), p, () async {}), child: const Text('Abrir'))),
      size: wide, page: false);
  await t.tap(find.text('Abrir'));
  await settle(t);
}
