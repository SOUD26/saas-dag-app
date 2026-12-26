import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart';

void main() {
  testWidgets('De turno por puesto: nombres largos, con guarda y vacío', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: const Column(children: [
          DutyPostHeader(name: 'Garita principal del centro comercial, acceso norte', empty: false),
          DutyPostHeader(name: 'Parqueo de visitas del centro comercial, acceso norte', empty: true),
          DutyPostHeader(name: 'Entrada de proveedores', empty: true),
        ]),
      ),
      label: 'Encabezado de puesto',
    );
  });

  // C320 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md
  testWidgets('C320 De turno ahora: "Sin guarda" donde no hay nadie; con una o dos personas, sus nombres y ningún número', (tester) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
    Map<String, Object?> puesto(String id, String nombre, int orden) =>
        {'id': id, 'site_id': 's1', 'name': nombre, 'sort_order': orden, 'active': true, 'guards_required': 1, 'days': [1, 2, 3, 4, 5, 6, 7]};
    Map<String, Object?> guarda(String id, String nombre, String post) =>
        {'post_id': post, 'post': 'x', 'guard_id': id, 'name': nombre, 'phone': null, 'since': '2026-12-22T12:00:00Z'};
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy())
      ..addAll({
        'site_posts': [puesto('p1', 'Garita', 0), puesto('p2', 'Lobby', 1), puesto('p3', 'Parqueo', 2)],
        'rpc/supervisor_overview': [
          {...site, 'on_duty': [guarda('g1', 'Beto Uno', 'p1'), guarda('g2', 'Carla Dos', 'p2'), guarda('g3', 'Delia Tres', 'p2')]},
        ],
      });
    await show(tester, const SiteDetailPage(siteId: 's1', asAdmin: true), size: const Size(1280, 6000));
    for (final n in ['Beto Uno', 'Carla Dos', 'Delia Tres']) {
      expect(find.textContaining(n), findsWidgets, reason: n);
    }
    final cabezas = tester.widgetList<DutyPostHeader>(find.byType(DutyPostHeader));
    expect([for (final h in cabezas) (h.name, h.empty)], [('Garita', false), ('Lobby', false), ('Parqueo', true)]);
    expect(find.descendant(of: find.byType(DutyPostHeader), matching: find.text('Sin guarda')), findsOneWidget);
    expect(texts(tester).where((x) => RegExp(r'\d de \d|nadie ·').hasMatch(x)), isEmpty);
    await FakeSupabase.closeScreen(tester);
  });

  testWidgets('Guarda: elegir puesto con cupo y aviso de puesto perdido', (tester) async {
    await checkLayout(
      tester,
      () => Column(children: [
        GuardButton(
            icon: Icons.shield_rounded,
            label: 'Garita principal del centro comercial',
            sub: 'Completo · Ciolyh Pichardo Hernández, Isaac Guarda',
            color: gNavy,
            onTap: () {}),
        GuardButton(icon: Icons.shield_rounded, label: 'Parqueo', sub: '1 de 2 · usted', color: gNavy, onTap: () {}),
        GuardButton(icon: Icons.shield_rounded, label: 'Entrada', sub: 'Libre · lleva 1 guarda', color: gNavy, onTap: () {}),
        const GuardAlertBanner(
          level: GuardAlertLevel.orange,
          icon: Icons.person_off_rounded,
          title: 'Ya no tiene el puesto Garita principal del centro comercial',
          sub: 'Ciolyh Pichardo Hernández lo recibió a las 19:05. Reciba otro puesto o llame a su supervisor.',
        ),
      ]),
      label: 'Puestos del guarda',
    );
  });
}
