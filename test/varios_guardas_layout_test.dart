import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

void main() {
  testWidgets('De turno por puesto: nombres largos, completo, falta uno y vacío', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: const Column(children: [
          DutyPostHeader(name: 'Garita principal del centro comercial, acceso norte', count: 2, cupo: 2),
          DutyPostHeader(name: 'Parqueo', count: 1, cupo: 3),
          DutyPostHeader(name: 'Entrada de proveedores', count: 0, cupo: 1),
        ]),
      ),
      label: 'Encabezado de puesto',
    );
  });

  testWidgets('Guarda: elegir puesto con cupo y aviso de puesto perdido', (tester) async {
    await checkLayout(
      tester,
      () => Column(children: [
        GuardButton(
            icon: Icons.shield_rounded,
            label: 'Garita principal del centro comercial',
            sub: 'Completo · Ciolyh Pichardo Hernández, Isaac Guarda',
            color: gNavy,
            onTap: () {}),
        GuardButton(icon: Icons.shield_rounded, label: 'Parqueo', sub: '1 de 2 · usted', color: gNavy, onTap: () {}),
        GuardButton(icon: Icons.shield_rounded, label: 'Entrada', sub: 'Libre · lleva 1 guarda', color: gNavy, onTap: () {}),
        const GuardAlertBanner(
          level: GuardAlertLevel.orange,
          icon: Icons.person_off_rounded,
          title: 'Ya no tiene el puesto Garita principal del centro comercial',
          sub: 'Ciolyh Pichardo Hernández lo recibió a las 19:05. Reciba otro puesto o llame a su supervisor.',
        ),
      ]),
      label: 'Puestos del guarda',
    );
  });
}
