import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/condo/client_patrol.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

// Contrato de rondas v1.2: configuración (método, horario al azar, GPS, lo que ve el cliente) y vista del cliente.
void main() {
  Map<String, dynamic> pt(String id, String name, {bool located = false}) => {
        'id': id,
        'name': name,
        'instructions': null,
        'code': 'CODIGO${id}000000000',
        'active': true,
        'post_id': null,
        'lat': located ? 14.6 : null,
        'lng': located ? -90.5 : null,
        'radius_m': 30,
      };

  Widget page({required bool asAdmin, String method = 'photo', String mode = 'random'}) => Theme(
        data: buildTheme(),
        child: SizedBox(
          height: 2600,
          child: PatrolPage(siteId: 's', siteName: 'Xelagardens', asAdmin: asAdmin, testData: {
            'points': [pt('1', 'Piscina de la casa club', located: true), pt('2', 'Parqueo de visitas')],
            'posts': const [],
            'settings': {
              'enabled': true,
              'by_zone': false,
              'every_minutes': 120,
              'window_minutes': 30,
              'method': method,
              'schedule_mode': mode,
              'min_rounds_per_shift': 5,
              'min_gap_minutes': 60,
              'shift_hours': 12,
              'gps_mode': 'validate',
              'client_view': 'detail',
              'photo_retention_days': 30,
            },
            'zones': const [],
            'rounds': [
              {'id': 'r1', 'due_at': '2026-12-18T14:00:00Z', 'status': 'done', 'points_total': 2, 'post_id': null, 'zoned': false},
            ],
            'scanned': {'r1': 2},
          }),
        ),
      );

  testWidgets('Administrador: rondas con foto, al azar y lo que ve el cliente', (tester) async {
    await checkLayout(tester, () => page(asAdmin: true), label: 'Rondas foto al azar (admin)');
    expect(find.text('Foto en cada punto'), findsOneWidget);
    expect(find.text('Lo que ve el cliente'), findsOneWidget);
    expect(find.text('Imprimir todos los QR'), findsNothing);
    expect(find.textContaining('Lugar marcado (30 m)'), findsOneWidget);
    expect(find.textContaining('Sin lugar marcado'), findsOneWidget);
  });

  testWidgets('Supervisor: ve lo del cliente pero no lo cambia', (tester) async {
    await checkLayout(tester, () => page(asAdmin: false, method: 'qr', mode: 'fixed'), label: 'Rondas QR fijo (supervisor)');
    expect(find.textContaining('Solo el administrador lo cambia'), findsOneWidget);
    expect(find.text('Código QR en cada punto'), findsOneWidget);
  });

  Widget client(Map<String, dynamic> data) =>
      Theme(data: buildTheme(), child: SizedBox(height: 900, child: ClientPatrolTab(siteId: 's', testData: data)));

  testWidgets('Cliente: resumen', (tester) async {
    await checkLayout(tester, () => client({'enabled': true, 'view': 'summary', 'done': 5, 'missed': 1, 'pending': 0, 'rounds': []}),
        label: 'Cliente rondas resumen');
    expect(find.text('5 de 6 hechas'), findsOneWidget);
  });

  testWidgets('Cliente: detalle sin nombre del guarda', (tester) async {
    await checkLayout(
        tester,
        () => client({
              'enabled': true,
              'view': 'detail',
              'done': 1,
              'missed': 0,
              'pending': 1,
              'rounds': [
                {
                  'id': 'r1',
                  'due_at': '2026-12-18T14:00:00Z',
                  'status': 'done',
                  'zone': 'Casa club 1 con un nombre de zona largo',
                  'total': 2,
                  'points': [
                    {'name': 'Piscina', 'at': '2026-12-18T14:05:00Z', 'method': 'photo', 'photo': null},
                    {'name': 'Parqueo de visitas junto al portón principal', 'at': '2026-12-18T14:09:00Z', 'method': 'photo', 'photo': null},
                  ],
                },
              ],
            }),
        label: 'Cliente rondas detalle');
    expect(find.text('Hecha'), findsOneWidget);
  });
}
