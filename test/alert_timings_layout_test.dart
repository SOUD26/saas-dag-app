import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/alert_timings_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _row(String kind, String title,
        {int o = 30, int r = 600, bool custom = false, bool enabled = true, String? note}) =>
    {
      'kind': kind,
      'title': title,
      'orange_s': o,
      'red_s': r,
      'def_orange': 30,
      'def_red': 600,
      'min_orange': 30,
      'max_orange': 3600,
      'min_red': 600,
      'max_red': 7200,
      'custom': custom,
      'enabled': enabled,
      'note': note,
      'updated_by_name': 'Administrador de Prueba',
    };

void main() {
  final rows = [
    _row('gps', 'Guarda sin ubicación'),
    _row('outside', 'Guarda fuera del puesto', o: 900, r: 1800, custom: true),
    _row('silent', 'Sin señales del guarda', enabled: false, note: 'Túnel sin señal en el sótano del edificio', custom: true),
  ];
  final history = [
    {
      'at': '2026-12-12T14:00:00Z',
      'kind': 'silent',
      'title': 'Sin señales del guarda',
      'old_orange_s': 600,
      'old_red_s': 1800,
      'new_orange_s': 600,
      'new_red_s': 1800,
      'old_enabled': true,
      'new_enabled': false,
      'note': 'Túnel sin señal en el sótano del edificio',
      'actor_name': 'Administrador de Prueba Con Nombre Largo',
    },
  ];

  testWidgets('Tiempos de alertas: sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SiteAlertTimingsCard(siteId: 's', testRows: rows, testHistory: history),
        ),
      ),
      label: 'Tiempos de alertas',
    );
  });

  testWidgets('Tiempos de alertas con un cambio sin guardar (Cancelar y Guardar en la fila)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SiteAlertTimingsCard(siteId: 's', testRows: rows, testHistory: history),
        ),
      ),
      label: 'Tiempos de alertas (cambio sin guardar)',
      afterPump: (t) async {
        await t.tap(find.text('Tolerancia larga (1 h)').first);
        await t.pump();
      },
    );
  });
}
