import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart';

/// La lista de Sitios que se abre desde una tarjeta del Panel. Vacía puede querer decir tres cosas, y cada una se lee
/// distinto: no hay sitios, a ninguno le falta eso, o no se pudo saber (con Reintentar). Se mira desde el Panel, a 360 y
/// a 1280 px, tocando la tarjeta de verdad.
const noSites = 'Aún no hay sitios aprobados. Crea uno o aprueba la propuesta de un supervisor.';
const checkCard = 'Sitios donde ningún guarda verificó en turnos de hoy';
const supCard = 'Sitios sin supervisor';
const allChecked = 'En todos los sitios activos ya verificó un guarda en turnos de hoy.';
const allSupervised = 'Todos los sitios activos tienen supervisor.';
final notSure = find.byType(NotSure);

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

  Future<void> open(WidgetTester t, String card, double width) async {
    await show(t, AdminHome(profile: person(AppRole.companyAdmin)), size: Size(width, 5000));
    await t.tap(find.text(card));
    await settle(t);
    expect(find.textContaining('Mostrando: '), findsOneWidget);
  }

  void reads(WidgetTester t, {String? text, bool site = false}) {
    for (final x in [noSites, allChecked, allSupervised]) {
      expect(find.text(x), x == text ? findsOneWidget : findsNothing, reason: x);
    }
    expect(find.text('Sitio Uno'), site ? findsOneWidget : findsNothing);
    expect(notSure, text == null && !site ? findsOneWidget : findsNothing);
    expect(narrowTexts(t), isEmpty);
  }

  for (final width in [360.0, 1280.0]) {
    testWidgets('${width.toInt()} px: no hay sitios aprobados', (t) async {
      FakeSupabase.answers['sites'] = [];
      await open(t, checkCard, width);
      reads(t, text: noSites);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('${width.toInt()} px: en ninguno falta verificar', (t) async {
      FakeSupabase.answers['shift_verifications'] = [
        {'id': 'v1', 'kind': 'shift_start', 'flagged': false, 'created_at': DateTime.now().toUtc().toIso8601String(), 'guard_id': 'g1', 'site_id': 's1'},
      ];
      await open(t, checkCard, width);
      reads(t, text: allChecked);
      await FakeSupabase.closeScreen(t);
    });

    for (final (card, table, what) in [(checkCard, 'shift_log', 'turnos'), (supCard, 'supervisor_sites', 'supervisores de cada sitio')]) {
      testWidgets('${width.toInt()} px: $table no carga: no se sabe, y Reintentar lo arregla', (t) async {
        FakeSupabase.failures[table] = down;
        await open(t, card, width);
        reads(t);
        expect(find.textContaining('No se pudo actualizar: $what.'), findsOneWidget);
        FakeSupabase.failures.clear();
        await t.tap(retry);
        await settle(t);
        // Los turnos cargan y nadie verificó: sale el sitio. Los supervisores cargan y el sitio tiene el suyo.
        table == 'shift_log' ? reads(t, site: true) : reads(t, text: allSupervised);
        expect(retry, findsNothing);
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('${width.toInt()} px: lo último que se vio sin supervisor se sigue mostrando si no se pudo renovar', (t) async {
      FakeSupabase.answers['supervisor_sites'] = [];
      await open(t, supCard, width);
      reads(t, site: true);
      FakeSupabase.failures['supervisor_sites'] = down;
      t.state<RefreshIndicatorState>(find.byType(RefreshIndicator).first).show();
      await settle(t);
      expect(retry, findsWidgets);
      reads(t, site: true);
      await FakeSupabase.closeScreen(t);
    });
  }

  test('sitesMissing dice cuándo se sabe', () {
    AdminData data(Map<AdminPart, DateTime?> stale, {bool sup = true}) => AdminData(
          companyId: 'c1', clients: const [], guards: const [], assign: const {}, verifs: const [], stale: stale,
          sites: const [ASite(id: 's1', name: 'Bodega', radius: 50, active: true, status: 'approved')],
          supAssign: sup ? const {'u2': {'s1'}} : const {},
        );
    (int, bool) of(AdminData d, SiteGap g) => (d.sitesMissing(g).sites.length, d.sitesMissing(g).known);
    final at = DateTime.now();
    expect(of(data(const {}), SiteGap.guards), (1, true));
    expect(of(data(const {}), SiteGap.supervisor), (0, true));
    expect(of(data({AdminPart.supervisors: at}), SiteGap.supervisor), (0, false), reason: 'lo viejo no asegura que a ninguno le falte');
    expect(of(data({AdminPart.supervisors: null}, sup: false), SiteGap.supervisor), (0, false), reason: 'nunca cargó');
    expect(of(data({AdminPart.shifts: at}), SiteGap.check), (0, false));
  });
}
