import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/legal/terms_status_panel.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/admin/alert_catalog_card.dart';
import 'package:saas_dag_app/screens/admin/app_errors_card.dart';
import 'package:saas_dag_app/screens/admin/client_form.dart';
import 'package:saas_dag_app/screens/admin/company_license.dart';
import 'package:saas_dag_app/screens/admin/cover_now.dart';
import 'package:saas_dag_app/screens/admin/coverage_page.dart';
import 'package:saas_dag_app/screens/admin/escalation_card.dart';
import 'package:saas_dag_app/screens/admin/justifications_view.dart';
import 'package:saas_dag_app/screens/admin/monitor_settings_card.dart';
import 'package:saas_dag_app/screens/admin/phones_card.dart';
import 'package:saas_dag_app/screens/admin/push_people_card.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/admin/shift_face_photo.dart';
import 'package:saas_dag_app/screens/admin/staff_form.dart';
import 'package:saas_dag_app/screens/admin/time_format_card.dart';
import 'package:saas_dag_app/screens/condo/client_home.dart';
import 'package:saas_dag_app/screens/condo/client_novelties.dart';
import 'package:saas_dag_app/screens/condo/client_patrol.dart';
import 'package:saas_dag_app/screens/condo/client_visits.dart';
import 'package:saas_dag_app/screens/condo/resident_home.dart';
import 'package:saas_dag_app/screens/condo/residents_page.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/alert_timings_card.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/screens/sites/implement_catalog.dart';
import 'package:saas_dag_app/screens/sites/novelties.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/screens/sites/photo_reports.dart';
import 'package:saas_dag_app/screens/sites/photo_request.dart';
import 'package:saas_dag_app/screens/sites/site_form.dart';
import 'package:saas_dag_app/screens/sites/site_location.dart';
import 'package:saas_dag_app/screens/sites/site_phones_card.dart';
import 'package:saas_dag_app/screens/sites/visit_history.dart';
import 'package:saas_dag_app/screens/sites/visitor_companies.dart';
import 'package:saas_dag_app/screens/sites/visitor_photos.dart';
import 'package:saas_dag_app/screens/super/company_form.dart';
import 'package:saas_dag_app/screens/super/company_page.dart';
import 'package:saas_dag_app/screens/super/company_rules_card.dart';
import 'package:saas_dag_app/screens/supervisor/cover_active.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart';
import 'package:saas_dag_app/widgets/company_code_line.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';

/// Los 9 ataques del revisor al PR 202 (todos fallaban en 0f2f4a4) y los que salieron al barrer el resto de la app:
/// guardar encima de lo que no cargó, y un fallo parcial que borra lo que ya se veía.
const wide = Size(900, 5000);

AdminData data() =>
    AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const []);

/// Responde y cuenta cuántas veces se guardó.
int Function() countSaves(String rpc) {
  var n = 0;
  FakeSupabase.answers[rpc] = (Uri u) {
    n++;
    return {};
  };
  return () => n;
}

/// Toca el botón si está y está encendido, como lo haría una persona.
Future<void> tapIfThere(WidgetTester t, String text) async {
  final b = find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
  if (b.evaluate().isNotEmpty) await t.tap(b.last, warnIfMissed: false);
  await settle(t);
}

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.answers.clear();
  });
  tearDown(FakeSupabase.failures.clear);

  testWidgets('A1 Justificaciones: vacío bueno y luego fallo no dice "todas revisadas"', (t) async {
    final s = LoadState()..ok();
    await show(t, JustificationsView(items: const [], load: s, onChanged: () async {}), size: wide, page: false);
    expect(find.textContaining('Todas las justificaciones están revisadas'), findsOneWidget);
    s.fail();
    await show(t, JustificationsView(key: UniqueKey(), items: const [], load: s, onChanged: () async {}), size: wide, page: false);
    expect(find.textContaining('Todas las justificaciones están revisadas'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A2 Rondas: si no cargó no hay ajustes que guardar', (t) async {
    final saved = countSaves('rpc/save_patrol_settings');
    FakeSupabase.failures['patrol_points'] = down;
    await show(t, const PatrolPage(siteId: 's1', siteName: 'Sitio', asAdmin: true), size: wide);
    expect(find.text('Rondas encendidas'), findsNothing); // salía apagado: era inventado
    expect(find.textContaining(notUpdated), findsWidgets);
    FakeSupabase.failures.clear(); // vuelve la señal, la pantalla sigue abierta
    await tapIfThere(t, 'Guardar');
    expect(saved(), 0);
    await t.tap(retry.first);
    await settle(t);
    expect(find.text('Rondas encendidas'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A3 Tarjeta de rondas: la "hecha" de antes no se queda en verde si ya no se pudo actualizar', (t) async {
    FakeSupabase.answers['rpc/patrol_status'] = {
      'enabled': true, 'points': 2, 'every_minutes': 120, 'schedule_mode': 'fixed', 'method': 'qr', 'last_status': 'done',
      'last_due_at': '2026-12-22T12:00:00Z',
    };
    await show(t, const PatrolSiteCard(siteId: 's1', siteName: 'Sitio'), size: wide, page: false);
    expect(find.textContaining(notUpdated), findsNothing);
    FakeSupabase.failures.addAll({'rpc/patrol_status': down, 'patrol_points': down});
    await t.tap(find.text('Rondas'));
    await settle(t);
    await settle(t);
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(t);
    await settle(t);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A4 Central de monitoreo: sin saber quién está de turno no dice "Nadie de turno"', (t) async {
    FakeSupabase.answers['companies'] = [{'monitoring_required': true, 'monitor_presence_minutes': 20}];
    FakeSupabase.failures['rpc/monitor_status'] = down;
    await show(t, const MonitorSettingsCard(companyId: 'c1'), size: wide, page: false);
    expect(find.text('Nadie de turno'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A5 Panel: el documento vencido que ya se veía sigue a la vista si solo fallan los documentos', (t) async {
    FakeSupabase.answers.addAll({
      'profiles': (Uri u) =>
          u.queryParameters['id'] == 'eq.${FakeSupabase.uid}' ? [{'company_id': 'c1', 'role': 'company_admin'}] : [],
      'rpc/alert_engine_on': true,
      'rpc/document_alerts': [
        {'owner_kind': 'company', 'owner_id': 'c1', 'owner_name': 'Empresa', 'type_name': 'Licencia', 'type_key': 'digessp_license', 'status': 'expired', 'expires_on': '2026-12-01'},
      ],
    });
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)), size: wide);
    final before = texts(t).where((x) => x == '1').length;
    expect(before, greaterThan(0));
    FakeSupabase.failures['rpc/document_alerts'] = down;
    await t.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Actualizar')));
    await settle(t);
    expect(texts(t).where((x) => x == '1').length, before, reason: 'el vencido conocido desapareció');
    expect(find.textContaining('$notUpdated: documentos. Lo que ve es de las'), findsOneWidget, reason: 'sí había datos, y de hace un momento');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A6 Relevos cubiertos: vacío bueno y luego fallo lo dice', (t) async {
    FakeSupabase.answers['shift_coverages'] = [];
    await show(t, CoveragePage(d: data()), size: wide);
    expect(find.textContaining(notUpdated), findsNothing);
    FakeSupabase.failures['shift_coverages'] = down;
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await settle(t);
    await settle(t);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A7 Cliente: si la ficha no cargó no se puede guardar encima', (t) async {
    final saved = countSaves('rpc/save_client');
    FakeSupabase.failures['clients'] = down;
    await show(t, ClientFormPage(d: data(), companyId: 'c1', reload: () async {}, clientId: 'cl1'), size: wide);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    expect(saved(), 0);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A8 Ficha de personal: si no cargó no se puede guardar encima', (t) async {
    final saved = countSaves('rpc/save_staff_file');
    FakeSupabase.failures['profiles'] = down;
    await show(
        t,
        StaffFormPage(
            d: data(), companyId: 'c1', reload: () async {}, person: const AStaff(id: 'm1', name: 'Guarda Uno', role: 'guard', active: true)),
        size: wide);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    expect(saved(), 0);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('A9 Caso: si falla la consecuencia no dice "Por decidir" ni deja registrarla otra vez', (t) async {
    FakeSupabase.answers.addAll({
      'profiles': [{'role': 'company_admin', 'company_id': 'c1'}],
      'alerts': [
        {'id': 'a1', 'guard_id': 'g1', 'case_state': 'closed', 'case_outcome': 'fault', 'fault_type': 'abandoned', 'title': 'X', 'source': 'x',
          'severity': 'red', 'created_at': '2026-12-22T12:00:00Z', 'closed_at': '2026-12-22T13:00:00Z', 'closed_role': 'admin', 'closed_name': 'J'},
      ],
      'case_consequences': [
        {'kind': 'verbal', 'state': 'signed', 'note': 'n', 'decided_name': 'J', 'decided_role': 'admin', 'decided_at': '2026-12-22T13:00:00Z', 'answered_at': '2026-12-22T14:00:00Z'},
      ],
    });
    await show(t, const CasePanel(key: ValueKey(1), alertId: 'a1'), size: wide, page: false);
    expect(find.textContaining(notUpdated), findsNothing);
    FakeSupabase.failures['case_consequences'] = down;
    await show(t, const CasePanel(key: ValueKey(2), alertId: 'a1'), size: wide, page: false);
    expect(find.text('Registrar la consecuencia'), findsNothing);
    expect(find.textContaining('Por decidir'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  // ── Salieron al barrer el resto de la app ──

  testWidgets('Reportes con foto: si falla después de cargar, los puntos se ven pero no se dejan editar', (t) async {
    FakeSupabase.answers['photo_points'] = [
      {'id': 'p1', 'name': 'Portón norte', 'instructions': '', 'active': true, 'sort_order': 0},
    ];
    await show(t, const PhotoReportsPage(siteId: 's1', contacts: [], asAdmin: true), size: wide);
    Iterable<EditLock> locks() => t.widgetList<EditLock>(find.byType(EditLock));
    bool locked() => t
        .widgetList<AbsorbPointer>(find.descendant(of: find.byType(EditLock), matching: find.byType(AbsorbPointer)))
        .every((a) => a.absorbing);
    expect(locks(), isNotEmpty);
    expect(locked(), isFalse);
    FakeSupabase.failures['photo_tasks'] = down;
    t.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show();
    await settle(t);
    await settle(t);
    expect(locked(), isTrue);
    expect(find.textContaining('Portón norte'), findsWidgets);
    expect(find.textContaining('Aún no hay reportes'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Mapa del sitio: con el latido sin actualizar no dice que el guarda está dentro ni que no hay latido', (t) async {
    FakeSupabase.answers['rpc/site_guard_presence'] = [{'guard_id': 'g1', 'inside_site': true}];
    Widget card(int n) => SiteLocationCard(
        lat: 14.8, lng: -91.5, siteId: 's1', showTiles: false,
        onDuty: [for (var i = 1; i <= n; i++) {'guard_id': 'g$i', 'name': 'Guarda $i', 'post': 'Garita'}]);
    await show(t, card(1), size: wide, page: false);
    expect(find.text('El guarda de turno está dentro.'), findsOneWidget);
    FakeSupabase.failures['rpc/site_guard_presence'] = down;
    await show(t, card(2), size: wide, page: false); // cambia quién está de turno: vuelve a preguntar
    expect(find.textContaining('está dentro.'), findsNothing);
    expect(find.textContaining('guardas de turno dentro'), findsNothing);
    expect(find.textContaining('sin latido'), findsNothing);
    expect(find.textContaining('$notUpdated: quién está dentro'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Condominio: si fallan obras y avisos no dice que no hay ninguno', (t) async {
    FakeSupabase.answers['rpc/residents_overview'] = {'site': {}, 'areas': [], 'units': []};
    FakeSupabase.failures.addAll({'rpc/site_works_permits': down, 'rpc/site_notices_admin': down});
    await show(t, const ResidentsPage(siteId: 's1', siteName: 'Condominio'), size: wide);
    for (final tab in ['Obras', 'Avisos']) {
      await t.tap(find.text(tab));
      await settle(t);
      expect(find.textContaining('No hay permisos de obra'), findsNothing);
      expect(find.textContaining('Aún no hay avisos'), findsNothing);
      expect(find.textContaining(notUpdated), findsWidgets, reason: tab);
    }
    await FakeSupabase.closeScreen(t);
  });
  // ── Todo caído: cada pantalla que lee del servidor, una por una ──

  final client = person(AppRole.client);
  final outage = <String, (Widget Function(), bool)>{
    'Términos aceptados': (() => const TermsStatusPanel(companyId: 'c1'), false),
    'Catálogo de alertas': (() => const AlertCatalogCard(), false),
    'Escalera': (() => const EscalationCard(companyId: 'c1'), false),
    'Fallos de la app': (() => const AppErrorsCard(), false),
    'Quién recibe avisos': (() => const PushPeopleCard(), false),
    'Formato de hora': (() => const TimeFormatCard(companyId: 'c1'), false),
    'Teléfonos registrados': (() => const PhonesCard(companyId: 'c1'), false),
    'Teléfonos registrados, lista': (() => const PhonesPage(companyId: 'c1'), true),
    'Central de monitoreo': (() => const MonitorSettingsCard(companyId: 'c1'), false),
    'Licencia': (() => const CompanyLicensePage(companyId: 'c1'), true),
    'Relevos cubiertos': (() => CoveragePage(d: data()), true),
    'Relevo por llamar': (() => const ReliefContacts(alertId: 'a1', title: 'T', site: 'S'), false),
    'Va en camino': (() => const CoverNowBlock(alertId: 'a1', state: 'tarde', name: 'Ana'), false),
    'Foto de la llegada': (() => const ShiftFacePhoto(shiftId: 't1'), false),
    'Reglas de la empresa': (() => const CompanyRulesCard(companyId: 'c1'), false),
    'Empresa': (() => CompanyPage(companyId: 'c1', profile: person(AppRole.superAdmin)), true),
    'Empresa nueva': (() => const CompanyFormPage(), true),
    'Código de empresa': (() => const CompanyCodeLine(code: null, companyId: 'c1'), false),
    'Puestos que cubre': (() => const CoverActiveBanner(), false),
    'Llegué al sitio': (() => const CoverArriveButton(shiftId: 't1'), false),
    'Tiempos de alertas': (() => const SiteAlertTimingsCard(siteId: 's1'), false),
    'Teléfonos del sitio': (() => const SitePhonesCard(siteId: 's1'), false),
    'Novedades': (() => const NoveltiesCard(siteId: 's1'), false),
    'Expedientes': (() => const AlertHistoryPage(siteId: 's1'), true),
    'Expediente': (() => const CasePanel(alertId: 'a1'), false),
    'Chat de la alerta': (() => const AlertChat(alertId: 'a1'), false),
    'Historial de visitas': (() => const VisitHistoryPage(companyId: 'c1'), true),
    'Fotos de documentos': (() => const VisitorPhotosPage(companyId: 'c1'), true),
    'Catálogo de implementos': (() => const ImplementCatalogPage(companyId: 'c1'), true),
    'Empresas visitantes': (() => const VisitorCompaniesPage(companyId: 'c1'), true),
    'Rondas': (() => const PatrolPage(siteId: 's1', siteName: 'S', asAdmin: true), true),
    'Rondas, tarjeta': (() => const PatrolSiteCard(siteId: 's1', siteName: 'S'), false),
    'Reportes con foto': (() => const PhotoReportsPage(siteId: 's1', contacts: []), true),
    'Fotos pedidas': (() => const MyPhotoRequestsPage(siteId: 's1', siteName: 'S'), true),
    'Editar sitio': (() => const SiteFormPage(asAdmin: true, siteId: 's1', companyId: 'c1'), true),
    'Sitios del cliente': (() => ClientHome(profile: client), true),
    'Novedades del cliente': (() => const Scaffold(body: ClientNoveltiesTab(siteId: 's1')), true),
    'Rondas del cliente': (() => const Scaffold(body: ClientPatrolTab(siteId: 's1')), true),
    'Visitas del cliente': (() => const Scaffold(body: ClientVisitsTab(siteId: 's1')), true),
    'Condóminos': (() => const ResidentsPage(siteId: 's1', siteName: 'S'), true),
    'Mi condominio': (() => ResidentHome(profile: person(AppRole.resident)), true),
  };

  /// Decir "no hay" sin haber podido preguntar. ("Todavía no hay datos" es la franja misma.)
  final none = RegExp(
      r'^(No hay |Aún no |Todavía no hay |Ningun|Ningún|Nadie |Nada |Sin (?!actualizar|esa)|Todas? |Todos )|revisad[ao]s');

  for (final e in outage.entries) {
    testWidgets('Todo caído, ${e.key}: lo dice, no inventa y deja reintentar', (t) async {
      FakeSupabase.allDown = down;
      addTearDown(() => FakeSupabase.allDown = null);
      for (final size in const [Size(360, 5000), Size(1280, 5000)]) {
        await show(t, KeyedSubtree(key: ValueKey(size), child: e.value.$1()), size: size, page: e.value.$2);
        expect(t.takeException(), isNull, reason: '${size.width} px');
        expectNoAllGood(t, e.key);
        expect(texts(t).where(none.hasMatch), isEmpty, reason: '${size.width} px');
      }
      await FakeSupabase.closeScreen(t);
    });
  }
}
