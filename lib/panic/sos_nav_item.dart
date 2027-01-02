import 'package:flutter/material.dart';

import '../models/profile.dart' show AppRole;
import '../widgets/app_nav.dart';
import 'panic.dart';

/// SOS en la barra de abajo: el único color permanente de la barra. Mantener 2 s (la lógica está en PanicButton).
/// Lo usan el guarda, el supervisor y el administrador (los dos últimos también andan en la calle: su SOS va en ruta).
class SosNavItem extends StatelessWidget {
  const SosNavItem({super.key, required this.role});
  final AppRole role;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: AppNavBar.cell,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(height: AppNavBar.dock, width: double.infinity, child: PanicButton(role: role, asMenuItem: true)),
      ),
    );
  }
}
