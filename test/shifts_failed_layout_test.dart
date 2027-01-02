import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/layout_check.dart';

void main() {
  testWidgets('Aviso "No se pudo actualizar: turnos": sin desbordes (360 y 1280 px) y reintenta', (tester) async {
    var retried = 0;
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: StaleStrip.card(since: DateTime(2026, 12, 22, 9), what: 'turnos', onRetry: () async => retried++),
        ),
      ),
      label: 'Turnos no cargaron',
      afterPump: (t) async {
        await t.tap(find.text('Reintentar'));
        await t.pump();
      },
    );
    expect(retried, greaterThan(0));
  });
}
