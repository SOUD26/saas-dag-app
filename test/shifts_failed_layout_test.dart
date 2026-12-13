import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

void main() {
  testWidgets('Aviso "La lista de turnos no cargó": sin desbordes (360 y 1280 px)', (tester) async {
    var retried = 0;
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ShiftsFailedNotice(onRetry: () async => retried++),
        ),
      ),
      label: 'Turnos no cargaron',
      afterPump: (t) async {
        await t.tap(find.text('Volver a cargar'));
        await t.pump();
      },
    );
    expect(retried, greaterThan(0));
  });
}
