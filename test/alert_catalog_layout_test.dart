import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/alert_catalog_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _t(String kind, String label, String level,
        {bool lock = false, bool alarm = true, num? today, num? floor, num? max, String? timer, List<Map<String, dynamic>>? steps}) =>
    {
      'kind': kind,
      'label': label,
      'level': level,
      'enabled': true,
      'can_disable': !lock,
      'alarm': alarm,
      'timer_label': timer,
      'today_min': today,
      'floor_min': floor,
      'super_floor_min': 1,
      'max_min': max,
      'steps': steps ??
          [
            {'step': 1, 'audience': 'supervisor', 'minutes': 5, 'parallel': false},
            {'step': 2, 'audience': 'monitoreo', 'minutes': 5, 'parallel': true},
            {'step': 3, 'audience': 'admin', 'minutes': null, 'parallel': false},
          ],
    };

void main() {
  final rows = [
    _t('panic', 'Pánico', 'red', lock: true, today: 2, floor: 0, max: 5, timer: 'Llega al admin si nadie atiende', steps: [
      {'step': 1, 'audience': 'supervisor', 'minutes': 2, 'parallel': false},
      {'step': 2, 'audience': 'monitoreo', 'minutes': 2, 'parallel': true},
      {'step': 3, 'audience': 'admin', 'minutes': null, 'parallel': false},
    ]),
    _t('sin_senales', 'Sin señales del guarda', 'orange', lock: true, today: 6, floor: 4, max: 30, timer: 'Sin latido antes de la alerta naranja'),
    _t('sin_ubicacion', 'Guarda sin ubicación', 'orange', today: 0.5, max: 30, timer: 'Sin GPS antes de la naranja'),
    _t('telefono_no_molestar', 'Teléfono sin permiso «No molestar» con un nombre bastante largo', 'yellow', alarm: false, steps: const []),
  ];

  testWidgets('Alertas y tiempos: sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(data: buildTheme(), child: Padding(padding: const EdgeInsets.all(16), child: AlertCatalogCard(testRows: rows))),
      label: 'Alertas y tiempos',
    );
    expect(find.text('Protege al guarda, no se puede apagar'), findsNWidgets(2));
    expect(find.textContaining('al instante: supervisor y monitoreo → a los 2 min: administrador'), findsOneWidget);
    expect(find.text('Se ve en la bandeja, no suena'), findsOneWidget);
    expect(find.textContaining('Hoy: 30 s'), findsOneWidget);
  });
}
