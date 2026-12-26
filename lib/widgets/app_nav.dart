import 'package:flutter/material.dart';

import '../theme.dart';
import 'line_icons.dart';

/// Una opción de la barra de abajo.
class AppNavItem {
  const AppNavItem({required this.id, required this.icon, required this.label, this.flex = 10, this.badge = 0});
  final int id;
  final LineIconData icon;
  final String label;
  final int flex; // ancho relativo (la del centro del guarda es un poco más ancha)
  final int badge; // número sobre el ícono (0 = ninguno)
}

/// Barra de abajo de toda la app, igual que la maqueta de Isaac: píldora blanca flotante de 90 px
/// de alto. La opción elegida se vuelve un círculo negro de 62 px que sobresale 6 px de la barra,
/// con su palabra debajo; las demás son un ícono de línea con su palabra. `leading` es una opción
/// especial al principio (el SOS del guarda).
///
/// Úsala como `bottomNavigationBar` de un Scaffold con `extendBody: true`, y deja unos 150 px de
/// espacio al final del contenido para que la barra no lo tape.
class AppNavBar extends StatelessWidget {
  const AppNavBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    this.leading,
    this.leadingFlex = 10,
  });
  final List<AppNavItem> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final Widget? leading;
  final int leadingFlex;

  static const double dock = 90; // alto de la barra
  static const double lift = 6; // cuánto sobresale el círculo por arriba
  static const double cell = dock + lift;

  @override
  Widget build(BuildContext context) {
    // Las palabras son cortas y la barra tiene alto fijo: la letra grande del teléfono se limita
    // aquí para que nada se desborde.
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.1)),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          // En pantalla ancha la barra no se estira de lado a lado: queda centrada.
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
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
                        BoxShadow(color: Color(0x2914161A), blurRadius: 26, offset: Offset(0, 12)),
                        BoxShadow(color: Color(0x0F14161A), blurRadius: 2, offset: Offset(0, 1)),
                      ],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Row(
                      children: [
                        if (leading != null) Expanded(flex: leadingFlex, child: leading!),
                        for (final it in items)
                          Expanded(
                            flex: it.flex,
                            child: _Cell(item: it, selected: it.id == selected, onTap: () => onSelect(it.id)),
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
        ),
      ),
    );
  }
}

const _navGray = Color(0xFF5C6370); // palabras e íconos sin elegir

/// Sin elegir: ícono de 25 px y palabra, dentro de la barra. Elegida: círculo negro de 62 px
/// (aro gris como el fondo) con el ícono de 28 px, y la palabra debajo.
class _Cell extends StatelessWidget {
  const _Cell({required this.item, required this.selected, required this.onTap});
  final AppNavItem item;
  final bool selected;
  final VoidCallback onTap;

  Widget _badge() => Container(
        constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(9)),
        alignment: Alignment.center,
        child: Text('${item.badge}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white, height: 1.1)),
      );

  // Si la palabra no cabe (letra grande, teléfono angosto), se encoge en vez de cortarse.
  Widget _label(Color c, FontWeight w) => SizedBox(
        height: 15,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(item.label, maxLines: 1, style: TextStyle(fontSize: 12, height: 1.25, fontWeight: w, color: c)),
        ),
      );

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => _build(c.maxWidth));

  Widget _build(double width) {
    // Con muchas opciones (administrador: 6) la celda es angosta: el círculo se achica para caber.
    final circle = width.isFinite ? (width - 2).clamp(40.0, 62.0) : 62.0;
    final ring = circle < 56 ? 4.0 : 5.0;
    if (selected) {
      return Semantics(
        button: true,
        selected: true,
        label: item.label,
        child: InkWell(
          borderRadius: BorderRadius.circular(40),
          onTap: onTap,
          child: SizedBox(
            height: AppNavBar.cell,
            child: Column(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      width: circle,
                      height: circle,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [AppColors.navyLight, AppColors.ink]),
                        border: Border.all(color: AppColors.bgBottom, width: ring),
                        boxShadow: const [BoxShadow(color: Color(0x5914161A), blurRadius: 14, offset: Offset(0, 6))],
                      ),
                      child: LineIcon(item.icon, size: circle < 56 ? 24 : 28, color: Colors.white),
                    ),
                    if (item.badge > 0) Positioned(top: -4, right: -4, child: _badge()),
                  ],
                ),
                const SizedBox(height: 4),
                _label(AppColors.ink, FontWeight.w700),
              ],
            ),
          ),
        ),
      );
    }
    // Sin elegir: solo la parte de adentro de la barra recibe el toque (arriba no hay nada que tocar).
    return SizedBox(
      height: AppNavBar.cell,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Semantics(
          button: true,
          label: item.label,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: SizedBox(
              height: AppNavBar.dock,
              width: double.infinity,
              child: Padding(
                padding: const EdgeInsets.only(top: 19),
                child: Column(
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        LineIcon(item.icon, size: 25, color: _navGray),
                        if (item.badge > 0) Positioned(top: -6, right: -10, child: _badge()),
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
