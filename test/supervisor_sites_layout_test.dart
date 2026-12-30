import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;

import 'support/layout_check.dart';

/// Sitios como los manda supervisor_overview (lo que ven supervisor y monitoreo).
final _sites = <Map<String, dynamic>>[
  {
    'id': 'a',
    'name': 'Condominio Vista Verde con un nombre bastante largo',
    'posts': 2,
    'pending_alerts': 1,
    'pending_red': 0,
    'unanswered': 1,
    'unanswered_min': 2,
    'on_duty': [
      {'guard_id': 'g1', 'name': 'Ciolyh Pichardo Hernández de la Cruz', 'post': 'Garita', 'since': '2026-12-12T19:05:00', 'phone': '+50255555555'},
      {'guard_id': 'g2', 'name': 'Luis Pérez', 'post': 'Ronda', 'since': '2026-12-12T19:00:00'},
    ],
    'post_states': Respuesta.estados(2, [
      {'guard_id': 'g1', 'name': 'Ciolyh Pichardo Hernández de la Cruz', 'post': 'Garita', 'since': '2026-12-12T19:05:00'},
      {'guard_id': 'g2', 'name': 'Luis Pérez', 'post': 'Ronda', 'since': '2026-12-12T19:00:00'},
    ]),
    'photo_24h': {'done': 1, 'missed': 0},
    'inside': 2,
    'missing_emergency': 'Bomberos',
  },
  {
    'id': 'b',
    'name': 'Bodega Zona 12',
    'posts': 1,
    'pending_alerts': 0,
    'on_duty': const [],
    'active': false,
    'post_states': const [],
  },
  {'id': 'c', 'name': 'Casa', 'posts': 0, 'on_duty': const [], 'post_states': const []},
];

Widget _grid() => Theme(
      data: buildTheme(),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: SiteGrid(sites: _sites, onOpen: (_) {}, canMarkArrival: true),
      ),
    );

void main() {
  test('Mismo color y palabra que la lista del admin', () {
    final l = SiteLevels.of(_sites[0]);
    expect(l, SiteLevel.orange); // aviso sin respuesta nunca deja el sitio en verde
    expect(SiteLevels.word(l), 'Revisar hoy');
    expect(SiteLevels.of(_sites[2]), SiteLevel.ok);
  });

  testWidgets('Sitios del supervisor y monitoreo: una tarjeta por sitio, sin cuadro repetido (360 y 1280 px)',
      (tester) async {
    await checkLayout(tester, _grid, label: 'Sitios supervisor/monitoreo');
    // Cada sitio sale una sola vez (antes: cuadro + detalle repetían el nombre).
    expect(find.text('Bodega Zona 12'), findsOneWidget);
    expect(find.text('Abrir el sitio'), findsNWidgets(3));
    expect(find.text('Inactivo'), findsOneWidget);
  });
}
