import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/cover_patrol.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _pt(String id, String name, String? post, {String? ins, bool active = true}) =>
    {'id': id, 'name': name, 'instructions': ins, 'code': 'CODIGO${id}000000000', 'active': active, 'post_id': post};

void main() {
  final posts = [
    {'id': 'f1', 'name': 'Fase 1'},
    {'id': 'f2', 'name': 'Fase 2'},
    {'id': 'f3', 'name': 'Fase 3 con un nombre de zona bastante largo'},
    {'id': 'cc1', 'name': 'Casa club 1'},
    {'id': 'gar', 'name': 'Garita'},
  ];
  final points = [
    _pt('1', 'Bodega', 'f1'),
    _pt('2', 'Piscina', 'f1', ins: 'Revisar que el portón de la piscina quede con candado'),
    _pt('3', 'Parque infantil', 'f2'),
    _pt('4', 'Muro perimetral norte', 'f3', active: false),
    _pt('5', 'Portón principal', null),
  ];
  final rounds = [
    {'id': 'r1', 'due_at': '2026-12-15T14:00:00Z', 'status': 'missed', 'points_total': 2, 'post_id': 'f1', 'zoned': true},
    {'id': 'r2', 'due_at': '2026-12-15T13:00:00Z', 'status': 'done', 'points_total': 1, 'post_id': null, 'zoned': true},
    {'id': 'r3', 'due_at': '2026-12-15T12:00:00Z', 'status': 'pending', 'points_total': 3, 'post_id': null, 'zoned': false},
  ];

  Widget page({required bool byZone}) => Theme(
        data: buildTheme(),
        child: SizedBox(
          height: 2400,
          child: PatrolPage(siteId: 's', siteName: 'Xelagardens', testData: {
            'points': points,
            'posts': posts,
            'settings': {'enabled': true, 'by_zone': byZone, 'every_minutes': 120, 'window_minutes': 30},
            'zones': [
              {'post_id': 'f2', 'every_minutes': 60, 'window_minutes': 15},
            ],
            'rounds': rounds,
            'scanned': {'r1': 1, 'r2': 1},
          }),
        ),
      );

  testWidgets('Rondas por zona encendidas: zonas, puntos agrupados e historial', (tester) async {
    await checkLayout(tester, () => page(byZone: true), label: 'Rondas por zona');
    expect(find.text('Rondas por zona'), findsOneWidget);
    expect(find.text('Zonas'), findsOneWidget);
    expect(find.text('Todo el sitio'), findsOneWidget);
  });

  testWidgets('Rondas sin zonas: como antes, con la zona escrita en cada punto', (tester) async {
    await checkLayout(tester, () => page(byZone: false), label: 'Rondas sin zonas');
    expect(find.text('Zonas'), findsNothing);
  });

  testWidgets('Ronda de quien cubre un puesto (supervisor)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: CoverPatrolCard(siteId: 's', testRound: {
            'id': 'r',
            'post_name': 'Fase 3 con un nombre de zona bastante largo',
            'expires_at': DateTime.now().toUtc().add(const Duration(minutes: 12)).toIso8601String(),
            'points': [
              {'id': 'a', 'name': 'Muro perimetral norte junto a la casa club', 'h': 'x', 'done': true},
              {'id': 'b', 'name': 'Bodega', 'h': 'y', 'done': false},
            ],
            'others': [],
          }),
        ),
      ),
      label: 'Ronda de quien cubre',
    );
    expect(find.text('1 de 2'), findsOneWidget);
  });
}
