import 'package:flutter/material.dart';

import '../../models/profile.dart' show AppRole;
import '../../panic/panic.dart';
import 'guard_ui.dart';

/// Barra de abajo del guarda: píldora blanca flotante. Orden (Isaac): SOS · Dentro · Inicio (al
/// centro, botón negro elevado) · Bitácora · Supervisor. SOS se mantiene 2 s, igual que antes.
///
/// `tab` usa la numeración de las pantallas: 0 Inicio, 1 Dentro, 2 Bitácora, 3 Supervisor.
class GuardNavBar extends StatelessWidget {
  const GuardNavBar(
      {super.key,
      required this.tab,
      required this.onTab,
      this.inside = 0,
      this.docs = 0});
  final int tab;
  final ValueChanged<int> onTab;
  final int inside; // personas dentro (número sobre "Dentro")
  final int docs; // documentos pendientes (número sobre "Supervisor")

  static const double _dock = 66;
  static const double _lift = 34;

  @override
  Widget build(BuildContext context) {
    // Las palabras de la barra son cortas y la barra tiene alto fijo: la letra grande de la app
    // (guardFrame sube 20 %) se limita aquí para que nada se desborde.
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.1)),
      child: _bar(context),
    );
  }

  Widget _bar(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: SizedBox(
          height: _dock + _lift,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _dock,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: gLine),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x2914161A),
                          blurRadius: 26,
                          offset: Offset(0, 12)),
                      BoxShadow(
                          color: Color(0x0F14161A),
                          blurRadius: 2,
                          offset: Offset(0, 1)),
                    ],
                  ),
                ),
              ),
              Positioned.fill(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Expanded(flex: 10, child: _SosItem()),
                    Expanded(
                        flex: 10,
                        child: _Item(
                            icon: Icons.groups_rounded,
                            label: 'Dentro',
                            selected: tab == 1,
                            badge: inside,
                            onTap: () => onTab(1))),
                    Expanded(
                        flex: 12,
                        child: _HomeItem(
                            selected: tab == 0, onTap: () => onTab(0))),
                    Expanded(
                        flex: 10,
                        child: _Item(
                            icon: Icons.menu_book_rounded,
                            label: 'Bitácora',
                            selected: tab == 2,
                            onTap: () => onTab(2))),
                    Expanded(
                        flex: 10,
                        child: _Item(
                            icon: Icons.support_agent_rounded,
                            label: 'Supervisor',
                            selected: tab == 3,
                            badge: docs,
                            onTap: () => onTab(3))),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  const _Item(
      {required this.icon,
      required this.label,
      required this.selected,
      required this.onTap,
      this.badge = 0});
  final IconData icon;
  final String label;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = selected ? gInk : gSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: SizedBox(
          height: GuardNavBar._dock,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 5),
              decoration: BoxDecoration(
                  color: selected ? gTile : Colors.transparent,
                  borderRadius: BorderRadius.circular(16)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(icon, size: 25, color: c),
                      if (badge > 0)
                        Positioned(
                          top: -5,
                          right: -10,
                          child: Container(
                            constraints: const BoxConstraints(
                                minWidth: 18, minHeight: 18),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                                color: gInk,
                                borderRadius: BorderRadius.circular(9)),
                            alignment: Alignment.center,
                            child: Text('$badge',
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1.1)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  // Si la palabra no cabe (letra grande, teléfono angosto), se encoge en vez de cortarse.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label,
                        maxLines: 1,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: c)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inicio: círculo negro que sobresale de la barra.
class _HomeItem extends StatelessWidget {
  const _HomeItem({required this.selected, required this.onTap});
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: 'Inicio',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          height: GuardNavBar._dock + GuardNavBar._lift,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [gBlue, gInk]),
                  border: Border.all(color: Colors.white, width: 5),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x5914161A),
                        blurRadius: 14,
                        offset: Offset(0, 6))
                  ],
                ),
                child: const Icon(Icons.home_rounded,
                    size: 29, color: Colors.white),
              ),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Inicio',
                    maxLines: 1,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            selected ? FontWeight.w800 : FontWeight.w700,
                        color: gInk)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// SOS: el único color permanente de la barra. Mantener 2 s (la lógica está en PanicButton).
class _SosItem extends StatelessWidget {
  const _SosItem();
  @override
  Widget build(BuildContext context) {
    return const SizedBox(
        height: GuardNavBar._dock,
        child:
            Center(child: PanicButton(role: AppRole.guard, asMenuItem: true)));
  }
}
