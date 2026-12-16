import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/guard/guard_progress.dart';
import 'support/layout_check.dart';

// PR B2 (fallas de las pruebas 2026-12-15): pantallas que cambiaron, a 360 y 1280 px.
void main() {
  testWidgets('tarjeta de alerta del Panel: el título no se parte por las etiquetas (#46)', (tester) async {
    final d = AdminData(companyId: 'c', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const []);
    final a = AAlert(
      id: 'a1',
      source: 'presence',
      severity: 'orange',
      title: 'Sin señales del teléfono del guarda',
      detail: 'Casa: Isaac Guarda · sin señales desde las 10:00',
      createdAt: DateTime(2026, 12, 16, 10, 5),
      caseState: 'escalated',
      escalatedAuto: true,
      caseNo: 1234,
    );
    await checkLayout(tester, () => AlertTile(d: d, a: a, reload: () async {}), label: 'Alerta del Panel');
  });

  testWidgets('barra del turno con registros por enviar no dice "Al día" (#8)', (tester) async {
    GuardProgress.reset();
    await checkLayout(tester, () => const ShiftProgressBar(reportId: null, unsent: 3), label: 'Barra del turno');
    expect(find.textContaining('Al día'), findsNothing);
    expect(find.textContaining('falta enviar 3 registros'), findsOneWidget);
  });
}
