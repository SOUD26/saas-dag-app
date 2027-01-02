import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';
import 'support/shift_rows.dart';
import 'support/panel.dart';

/// El súper administrador ve todas las empresas, así que la base no le recorta nada: la app tiene que pedir solo los
/// turnos de la empresa que eligió, en los tres lugares que los piden (Panel, Historial y bitácora del guarda).
/// El servidor de mentira contesta igual que la base: si la app no manda la empresa, llegan los de las dos.
final DateTime t0 = todayStartUtc();
DateTime at(int h) => t0.add(Duration(hours: h));
final rows = [
  for (final c in ['c1', 'c2']) ...[
    shiftRow('$c-hoy', at(-6), at(6), company: c, arrived: at(-6)),
    shiftRow('$c-ayer', at(-30), at(-20), company: c, arrived: at(-30)),
  ],
  // Solo en la otra empresa, y de otro guarda.
  shiftRow('c2-otro', at(-54), at(-44), company: 'c2', guard: 'g2'),
];

AdminData chosen(String company, {bool shiftsFailed = false}) => AdminData(
      companyId: company, isSuper: true, clients: const [], assign: const {}, verifs: const [],
      companies: const [('c1', 'Empresa Uno'), ('c2', 'Empresa Dos')],
      guards: const [AGuard('g1', 'Beto Hernández López', true), AGuard('g2', 'Pedro Martínez', true)],
      sites: const [ASite(id: 's1', name: 'Bodega Zona 12', radius: 50, active: true, status: 'approved')],
      stale: shiftsFailed ? const {AdminPart.shifts: null} : const {},
    );

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy())
      ..['companies'] = [{'id': 'c1', 'name': 'Empresa Uno'}, {'id': 'c2', 'name': 'Empresa Dos'}]
      ..['profiles'] = ((Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}' ? [{'company_id': null, 'role': 'super_admin'}] : [])
      ..['shift_log'] = (Uri u) => answerShifts(u, rows);
  });

  test('Panel: solo los turnos de la empresa elegida', () async {
    for (final c in ['c1', 'c2']) {
      final d = await loadAdminData(selectedCompanyId: c);
      expect((d.isSuper, d.companyId), (true, c));
      expect([for (final x in d.shifts) x.id], ['$c-hoy']);
    }
  });

  testWidgets('Historial: solo los de la empresa elegida', (t) async {
    for (final (c, beto, pedro) in [('c1', 1, 0), ('c2', 1, 1)]) {
      await show(t, Scaffold(body: ShiftsView(key: ValueKey(c), d: chosen(c), reload: () async {}, refreshAll: () async {})), size: const Size(360, 3000));
      await t.tap(find.text('Historial'));
      await settle(t);
      expect(find.text('Beto Hernández López'), findsNWidgets(beto), reason: c);
      expect(find.text('Pedro Martínez'), findsNWidgets(pedro), reason: c);
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Bitácora del guarda: los pasados y los de hoy, solo de la empresa elegida', (t) async {
    await show(t, ShiftLogSection(d: chosen('c1', shiftsFailed: true), guardId: 'g1'), page: false);
    expect(find.text('1 turnos'), findsOneWidget); // el de ayer; el de hoy no cargó con el panel
    await t.tap(retry);
    await settle(t);
    expect(find.text('2 turnos'), findsOneWidget); // ayer y hoy, sin los de la otra empresa
    await FakeSupabase.closeScreen(t);
  });
}
