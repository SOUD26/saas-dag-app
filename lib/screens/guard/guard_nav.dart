import 'package:flutter/material.dart';

import '../../models/profile.dart' show AppRole;
import '../../panic/panic.dart';
import '../../widgets/app_nav.dart';
import '../../widgets/line_icons.dart';

/// Barra de abajo del guarda: la barra común de la app (widgets/app_nav.dart) con el SOS al
/// principio. Orden: SOS · Dentro · Inicio (al centro, un poco más ancha) · Bitácora · Supervisor.
/// SOS se mantiene 2 s, igual que antes.
///
/// `tab` usa la numeración de las pantallas: 0 Inicio, 1 Dentro, 2 Bitácora, 3 Supervisor.
class GuardNavBar extends StatelessWidget {
  const GuardNavBar({super.key, required this.tab, required this.onTab, this.inside = 0, this.docs = 0});
  final int tab;
  final ValueChanged<int> onTab;
  final int inside; // personas dentro (número sobre "Dentro")
  final int docs; // documentos pendientes (número sobre "Supervisor")

  @override
  Widget build(BuildContext context) {
    return AppNavBar(
      selected: tab,
      onSelect: onTab,
      leading: const _SosItem(),
      items: [
        AppNavItem(id: 1, icon: LineIcons.inside, label: 'Dentro', badge: inside),
        const AppNavItem(id: 0, icon: LineIcons.home, label: 'Inicio', flex: 12),
        const AppNavItem(id: 2, icon: LineIcons.log, label: 'Bitácora'),
        AppNavItem(id: 3, icon: LineIcons.supervisor, label: 'Supervisor', badge: docs),
      ],
    );
  }
}

/// SOS: el único color permanente de la barra. Mantener 2 s (la lógica está en PanicButton).
class _SosItem extends StatelessWidget {
  const _SosItem();
  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: AppNavBar.cell,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(height: AppNavBar.dock, width: double.infinity, child: PanicButton(role: AppRole.guard, asMenuItem: true)),
      ),
    );
  }
}
