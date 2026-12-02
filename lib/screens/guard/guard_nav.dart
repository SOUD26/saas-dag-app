import 'package:flutter/material.dart';

import '../../models/profile.dart' show AppRole;
import '../../panic/panic.dart';
import 'guard_icons.dart';
import 'guard_ui.dart';

/// Barra de abajo del guarda, igual que la maqueta de Isaac: píldora blanca flotante de 90 px de
/// alto. Orden: SOS · Dentro · Inicio (al centro) · Bitácora · Supervisor. La opción elegida se
/// vuelve un círculo negro de 62 px que sobresale 6 px de la barra, con su palabra debajo.
/// SOS se mantiene 2 s, igual que antes.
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

  static const double dock = 90; // alto de la barra
  static const double lift = 6; // cuánto sobresale el círculo por arriba
  static const double cell = dock + lift;

  @override
  Widget build(BuildContext context) {
    // Las palabras de la barra son cortas y la barra tiene alto fijo: la letra grande del teléfono
    // se limita aquí para que nada se desborde.
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.1)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          child: SizedBox(
            height: cell,
            child: Stack(
              clipBehavior: Clip.none, // la sombra de la barra no se corta
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: dock,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: const Color(0xFFE1E3E7)),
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
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      children: [
                        const Expanded(flex: 10, child: _SosItem()),
                        Expanded(
                          flex: 10,
                          child: _Item(
                              data: GuardIcons.inside,
                              label: 'Dentro',
                              selected: tab == 1,
                              badge: inside,
                              onTap: () => onTab(1)),
                        ),
                        Expanded(
                          flex: 12,
                          child: _Item(
                              data: GuardIcons.home,
                              label: 'Inicio',
                              selected: tab == 0,
                              onTap: () => onTab(0)),
                        ),
                        Expanded(
                          flex: 10,
                          child: _Item(
                              data: GuardIcons.log,
                              label: 'Bitácora',
                              selected: tab == 2,
                              onTap: () => onTab(2)),
                        ),
                        Expanded(
                          flex: 10,
                          child: _Item(
                              data: GuardIcons.supervisor,
                              label: 'Supervisor',
                              selected: tab == 3,
                              badge: docs,
                              onTap: () => onTab(3)),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

const _navGray = Color(0xFF5C6370); // palabras e íconos sin elegir

/// Una opción de la barra. Sin elegir: ícono de 25 px y palabra, dentro de la barra. Elegida:
/// círculo negro de 62 px (aro gris como el fondo) con el ícono de 28 px, y la palabra debajo.
class _Item extends StatelessWidget {
  const _Item(
      {required this.data,
      required this.label,
      required this.selected,
      required this.onTap,
      this.badge = 0});
  final GuardIconData data;
  final String label;
  final bool selected;
  final int badge;
  final VoidCallback onTap;

  Widget _badge() => Container(
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration:
            BoxDecoration(color: gInk, borderRadius: BorderRadius.circular(9)),
        alignment: Alignment.center,
        child: Text('$badge',
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                height: 1.1)),
      );

  // Si la palabra no cabe (letra grande, teléfono angosto), se encoge en vez de cortarse.
  Widget _label(Color c, FontWeight w) => SizedBox(
        height: 15,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              maxLines: 1,
              style: TextStyle(
                  fontSize: 12, height: 1.25, fontWeight: w, color: c)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (selected) {
      return Semantics(
        button: true,
        selected: true,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(40),
          onTap: onTap,
          child: SizedBox(
            height: GuardNavBar.cell,
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: 62,
                      height: 62,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0xFF2B2F36), gInk]),
                        border: Border.all(color: gBgBottom, width: 5),
                        boxShadow: const [
                          BoxShadow(
                              color: Color(0x5914161A),
                              blurRadius: 14,
                              offset: Offset(0, 6))
                        ],
                      ),
                      child: GuardIcon(data, size: 28, color: Colors.white),
                    ),
                    if (badge > 0)
                      Positioned(top: -4, right: -4, child: _badge()),
                  ],
                ),
                const SizedBox(height: 4),
                _label(gInk, FontWeight.w700),
              ],
            ),
          ),
        ),
      );
    }
    // Sin elegir: solo la parte de adentro de la barra recibe el toque (arriba no hay nada que tocar).
    return SizedBox(
      height: GuardNavBar.cell,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Semantics(
          button: true,
          label: label,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: SizedBox(
              height: GuardNavBar.dock,
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.only(top: 19),
                child: Column(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        GuardIcon(data, size: 25, color: _navGray),
                        if (badge > 0)
                          Positioned(top: -6, right: -10, child: _badge()),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _label(_navGray, FontWeight.w600),
                  ],
                ),
              ),
            ),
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
      height: GuardNavBar.cell,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
            height: GuardNavBar.dock,
            width: double.infinity,
            child: PanicButton(role: AppRole.guard, asMenuItem: true)),
      ),
    );
  }
}
