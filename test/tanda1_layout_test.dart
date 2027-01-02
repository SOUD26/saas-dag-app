import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/condo/client_novelties.dart';
import 'package:saas_dag_app/screens/sites/novelties.dart';
import 'package:saas_dag_app/screens/sites/site_phones_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _n(String id, String body, {bool isNew = false, bool visible = false, bool converted = false, int? caseNo}) => {
      'id': id,
      'body': body,
      'happened_at': '2026-12-15T19:35:00Z',
      'created_at': '2026-12-15T19:35:02Z',
      'author_name': 'Isaac Guarda',
      'client_visible': visible,
      'converted_at': converted ? '2026-12-15T20:00:00Z' : null,
      'case_no': caseNo,
      'is_new': isNew,
    };

Widget _wrap(Widget w) => Theme(data: buildTheme(), child: Padding(padding: const EdgeInsets.all(16), child: w));

void main() {
  final rows = [
    _n('1', 'Puerta del lado norte con la chapa floja', isNew: true),
    _n('2', 'Una persona preguntó por el apartamento 4B y no dejó nombre; se fue a pie hacia la avenida principal ' * 2, visible: true),
    _n('3', 'Se dañó una lámpara', converted: true, caseNo: 123),
  ];

  testWidgets('Novedades del guarda (supervisor/admin): sin desbordes a 360 y 1280 px', (tester) async {
    await checkLayout(tester, () => _wrap(NoveltiesCard(siteId: 's', canManage: true, testRows: rows)), label: 'Novedades (administra)');
  });

  testWidgets('Novedades del guarda (monitoreo, solo mira y convierte)', (tester) async {
    await checkLayout(tester, () => _wrap(NoveltiesCard(siteId: 's', testRows: rows)), label: 'Novedades (monitoreo)');
  });

  testWidgets('Novedades del guarda: vacío', (tester) async {
    await checkLayout(tester, () => _wrap(const NoveltiesCard(siteId: 's', canManage: true, testRows: [])), label: 'Novedades vacío');
  });

  testWidgets('Contador discreto de novedades', (tester) async {
    await checkLayout(
        tester,
        () => _wrap(const Row(children: [Flexible(child: NoveltyBadge(1)), SizedBox(width: 8), Flexible(child: NoveltyBadge(12))])),
        label: 'Contador');
  });

  testWidgets('Pestaña Novedades del cliente', (tester) async {
    await checkLayout(
        tester,
        () => _wrap(SizedBox(height: 600, child: ClientNoveltiesTab(siteId: 's', testRows: [_n('1', 'Revisamos el portón y quedó reparado.')]))),
        label: 'Cliente novedades');
  });

  for (final policy in ['inherit', 'allow', 'registered_only']) {
    testWidgets('Teléfonos personales del sitio ($policy)', (tester) async {
      await checkLayout(
          tester,
          () => _wrap(SitePhonesCard(siteId: 's', testData: {'policy': policy, 'company_required': true, 'effective': policy != 'allow'})),
          label: 'Teléfonos personales ($policy)');
    });
  }
}
