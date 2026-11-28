import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

// Piezas compartidas del diseño aprobado por Isaac (2026-11-28, `plan-front` del Project).
// Regla: todo cambio de diseño vale para TODAS las interfaces, así que las pantallas usan estas
// piezas en lugar de dibujar las suyas.

/// Tarjeta de información: blanca, borde cálido y sombra muy suave.
class DsCard extends StatelessWidget {
  const DsCard({super.key, required this.child, this.padding = const EdgeInsets.all(18), this.onTap, this.radius = 22});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: r,
        border: Border.all(color: AppColors.line),
        boxShadow: const [BoxShadow(color: Color(0x0F0F172A), blurRadius: 10, offset: Offset(0, 2))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(borderRadius: r, onTap: onTap, child: Padding(padding: padding, child: child)),
      ),
    );
  }
}

/// Tipos de tarjeta de estado: verde = todo bien, naranja = revisar, rojo = actuar ya.
enum StatusKind { green, orange, red }

StatusKind? statusKindOf(String? severity) => switch (severity) {
      'red' => StatusKind.red,
      'orange' => StatusKind.orange,
      'green' => StatusKind.green,
      _ => null,
    };

class _Grad {
  const _Grad(this.light, this.mid, this.deep);
  final Color light, mid, deep;
}

const _grads = {
  StatusKind.green: _Grad(Color(0xFF2FB36B), Color(0xFF1B7F3B), Color(0xFF135E2B)),
  StatusKind.orange: _Grad(Color(0xFFE0701A), Color(0xFFB54A00), Color(0xFF8A3800)),
  StatusKind.red: _Grad(Color(0xFFE5383B), Color(0xFFB3261E), Color(0xFF7F1A14)),
};

/// Color principal de cada tipo (para la letra de un botón blanco dentro de la tarjeta).
Color statusColor(StatusKind k) => _grads[k]!.mid;

/// Tarjeta de estado: degradado completo de su color y texto blanco. La roja respira (3.5 s):
/// las orillas se aclaran y un halo rojo crece y se encoge. Solo la roja.
class StatusCard extends StatefulWidget {
  const StatusCard({super.key, required this.kind, required this.child, this.padding = const EdgeInsets.all(18), this.onTap});
  final StatusKind kind;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  State<StatusCard> createState() => _StatusCardState();
}

class _StatusCardState extends State<StatusCard> with TickerProviderStateMixin {
  AnimationController? _breath;

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant StatusCard old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind) _sync();
  }

  void _sync() {
    if (widget.kind == StatusKind.red) {
      _breath ??= AnimationController(vsync: this, duration: const Duration(milliseconds: 1750))..repeat(reverse: true);
    } else {
      _breath?.dispose();
      _breath = null;
    }
  }

  @override
  void dispose() {
    _breath?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final g = _grads[widget.kind]!;
    final r = BorderRadius.circular(22);
    final reduce = MediaQuery.of(context).disableAnimations;
    Widget body(double t) => DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: r,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [g.light, g.mid, g.deep],
              stops: const [0, 0.55, 1],
            ),
            boxShadow: [
              BoxShadow(color: g.mid.withValues(alpha: 0.25 + 0.2 * t), blurRadius: 20 + 8 * t, offset: const Offset(0, 8)),
              if (t > 0) BoxShadow(color: g.light.withValues(alpha: 0.22 * t), spreadRadius: 9 * t),
            ],
          ),
          child: ClipRRect(
            borderRadius: r,
            child: Stack(
              children: [
                // Brillo suave arriba a la izquierda.
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(-1, -1),
                        radius: 1.1,
                        colors: [Color(0x2EFFFFFF), Color(0x00FFFFFF)],
                      ),
                    ),
                  ),
                ),
                // Respiración: las orillas se aclaran.
                if (t > 0)
                  Positioned.fill(
                    child: Opacity(
                      opacity: t,
                      child: const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.85,
                            colors: [Color(0x1AFF9696), Color(0x59FFA0A0), Color(0xBFFFC8C8)],
                            stops: [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: r,
                    onTap: widget.onTap,
                    child: Padding(
                      padding: widget.padding,
                      child: DefaultTextStyle.merge(
                        style: const TextStyle(color: Colors.white),
                        child: IconTheme.merge(data: const IconThemeData(color: Colors.white), child: widget.child),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
    final b = _breath;
    if (b == null || reduce) return body(0);
    return AnimatedBuilder(
      animation: b,
      builder: (context, _) => body(Curves.easeInOut.transform(b.value)),
    );
  }
}

/// Etiqueta de nivel dentro de una tarjeta de estado ("ROJA · ACTUAR YA").
class StatusLabel extends StatelessWidget {
  const StatusLabel(this.text, {super.key, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 18, color: Colors.white), const SizedBox(width: 8)],
        Flexible(
          child: Text(text.toUpperCase(),
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 1.0)),
        ),
      ],
    );
  }
}

/// Botón blanco dentro de una tarjeta de color: la letra lleva el color de la tarjeta.
class StatusButton extends StatelessWidget {
  const StatusButton({super.key, required this.kind, required this.label, this.onPressed, this.icon, this.outlined = false, this.height = 52});
  final StatusKind kind;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool outlined;
  final double height;

  @override
  Widget build(BuildContext context) {
    final fg = outlined ? Colors.white : statusColor(kind);
    final style = OutlinedButton.styleFrom(
      minimumSize: Size.fromHeight(height),
      backgroundColor: outlined ? Colors.transparent : Colors.white,
      foregroundColor: fg,
      side: BorderSide(color: outlined ? Colors.white.withValues(alpha: 0.7) : Colors.white, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
    );
    return icon == null
        ? OutlinedButton(onPressed: onPressed, style: style, child: Text(label))
        : OutlinedButton.icon(onPressed: onPressed, style: style, icon: Icon(icon), label: Text(label));
  }
}

/// Alerta naranja o amarilla en una lista: tinte suave en degradado, círculo de color con ícono.
/// La intensidad del color dice la urgencia (la roja va en [StatusCard]).
class AlertSoftTile extends StatelessWidget {
  const AlertSoftTile({super.key, required this.severity, required this.title, this.subtitle, this.trailing, this.onTap});
  final String severity; // 'orange' | 'yellow'
  final String title;
  final String? subtitle;
  final String? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final orange = severity != 'yellow';
    final tint = orange ? const [Color(0xFFFFF0E3), Color(0xFFFFE0C2)] : const [Color(0xFFFFF8D9), Color(0xFFFFEFAE)];
    final badge = orange ? const [Color(0xFFE0701A), Color(0xFFB54A00)] : const [Color(0xFFFFD54A), Color(0xFFE6B800)];
    final badgeFg = orange ? Colors.white : const Color(0xFF3D2E00);
    final soft = orange ? const Color(0xFF7A3A0A) : AppColors.yellowInk;
    final r = BorderRadius.circular(18);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: tint),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: r,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(colors: badge)),
                  child: Icon(orange ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 21, color: badgeFg),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppColors.ink)),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(subtitle!, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: soft)),
                        ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 8),
                  Text(trailing!, style: TextStyle(fontSize: 14, color: soft, fontFeatures: const [FontFeature.tabularFigures()])),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Una opción de la barra flotante.
class DsNavItem {
  const DsNavItem(this.icon, this.label, {this.badge = 0});
  final IconData icon;
  final String label;
  final int badge; // número rojo sobre el ícono (0 = sin número)
}

/// Número rojo sobre un ícono.
Widget _withBadge(Widget icon, int n) {
  if (n <= 0) return icon;
  return Stack(
    clipBehavior: Clip.none,
    children: [
      icon,
      Positioned(
        right: -10,
        top: -6,
        child: Container(
          constraints: const BoxConstraints(minWidth: 20),
          height: 20,
          padding: const EdgeInsets.symmetric(horizontal: 5),
          decoration: BoxDecoration(
            color: AppColors.red,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white, width: 1.5),
          ),
          alignment: Alignment.center,
          child: Text(n > 9 ? '9+' : '$n', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white)),
        ),
      ),
    ],
  );
}

/// Barra de menú flotante (píldora blanca). Al tocar una opción, la barra sube en un semicírculo
/// que rodea por completo un círculo blanco con el ícono. [center] (p. ej. el pánico del guarda)
/// va en el medio, más grande que la barra y con su propio semicírculo.
class DsNavBar extends StatelessWidget {
  const DsNavBar({super.key, required this.items, required this.index, required this.onTap, this.center});
  final List<DsNavItem> items;
  final int index;
  final ValueChanged<int> onTap;
  final Widget? center;

  static const double height = 124;
  static const double _barTop = 46;
  static const double _pad = 12;
  static const double _selR = 36; // semicírculo de la opción elegida
  static const double _dot = 56; // círculo blanco con el ícono
  static const double _centerR = 50; // semicírculo del centro
  static const double centerSize = 88;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        // heightFactor 1: la barra mide solo su alto (sin esto se iba a la mitad de la pantalla).
        child: Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: SizedBox(
              height: height,
              child: LayoutBuilder(builder: (context, c) {
                final w = c.maxWidth;
                final hasCenter = center != null;
                final cols = items.length + (hasCenter ? 1 : 0);
                final colW = (w - _pad * 2) / cols;
                final mid = items.length ~/ 2;
                int colOf(int i) => hasCenter && i >= mid ? i + 1 : i;
                double cxOf(int i) => _pad + (colOf(i) + 0.5) * colW;
                final target = cxOf(index.clamp(0, items.length - 1));
                return TweenAnimationBuilder<double>(
                  tween: Tween(end: target),
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                  builder: (context, cx, _) {
                    final cells = <Widget>[];
                    for (var i = 0; i < items.length; i++) {
                      if (hasCenter && i == mid) cells.add(const Expanded(child: SizedBox()));
                      final on = i == index;
                      final it = items[i];
                      cells.add(Expanded(
                        child: Semantics(
                          button: true,
                          selected: on,
                          label: it.label,
                          child: InkResponse(
                            onTap: () => onTap(i),
                            radius: 36,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  AnimatedOpacity(
                                    opacity: on ? 0 : 1,
                                    duration: const Duration(milliseconds: 200),
                                    child: _withBadge(Icon(it.icon, size: 25, color: AppColors.muted), it.badge),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    it.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: on ? FontWeight.w800 : FontWeight.w700,
                                      color: on ? const Color(0xFF0B1222) : AppColors.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ));
                    }
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: CustomPaint(painter: _BarPainter(selCx: cx, centerCx: hasCenter ? w / 2 : null)),
                        ),
                        Positioned(
                          left: _pad,
                          right: _pad,
                          bottom: 0,
                          height: height - _barTop,
                          child: Row(children: cells),
                        ),
                        // Círculo de la opción elegida, dentro del semicírculo.
                        Positioned(
                          left: cx - _dot / 2,
                          top: _barTop - _dot / 2,
                          width: _dot,
                          height: _dot,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                                border: Border.all(color: AppColors.line, width: 1.5),
                                boxShadow: const [BoxShadow(color: Color(0x2E0F172A), blurRadius: 16, offset: Offset(0, 6))],
                              ),
                              child: Center(
                                child: _withBadge(
                                  Icon(items[index.clamp(0, items.length - 1)].icon, size: 30, color: const Color(0xFF0B1222)),
                                  items[index.clamp(0, items.length - 1)].badge,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (hasCenter)
                          Positioned(
                            left: w / 2 - centerSize / 2,
                            top: _barTop - centerSize / 2,
                            width: centerSize,
                            height: centerSize,
                            child: center!,
                          ),
                      ],
                    );
                  },
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  _BarPainter({required this.selCx, this.centerCx});
  final double selCx;
  final double? centerCx;

  static const top = DsNavBar._barTop;

  Path _bump(double c, double r, double w) {
    var p = Path()..addOval(Rect.fromCircle(center: Offset(c, top), radius: r));
    // Esquinas suaves donde el semicírculo se une a la barra.
    final ex = math.cos(math.pi / 6) * r, ey = top - r / 2;
    const radius = (DsNavBar.height - top) / 2; // radio de las puntas de la píldora
    if (c - r - 14 >= radius) {
      p = Path.combine(
          PathOperation.union,
          p,
          Path()
            ..moveTo(c - r - 14, top)
            ..cubicTo(c - r - 4, top, c - ex - 4, ey + 7, c - ex, ey)
            ..lineTo(c - ex, top)
            ..close());
    }
    if (c + r + 14 <= w - radius) {
      p = Path.combine(
          PathOperation.union,
          p,
          Path()
            ..moveTo(c + r + 14, top)
            ..cubicTo(c + r + 4, top, c + ex + 4, ey + 7, c + ex, ey)
            ..lineTo(c + ex, top)
            ..close());
    }
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    var path = Path()..addRRect(RRect.fromLTRBR(0, top, w, h, Radius.circular((h - top) / 2)));
    if (centerCx != null) path = Path.combine(PathOperation.union, path, _bump(centerCx!, DsNavBar._centerR, w));
    // La opción elegida NO levanta la barra: la barra se hunde por debajo del círculo, con una separación mínima (Isaac).
    path = Path.combine(PathOperation.difference, path,
        Path()..addOval(Rect.fromCircle(center: Offset(selCx, top), radius: DsNavBar._dot / 2 + 5)));
    canvas.drawShadow(path, const Color(0x660F172A), 10, false);
    canvas.drawPath(path, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _BarPainter old) => old.selCx != selCx || old.centerCx != centerCx;
}

/// Respiración suave alrededor de un botón (un halo de su color que crece y se encoge, 3.5 s).
/// Para la acción que el usuario tiene que hacer ahora; nunca dos a la vez en la misma pantalla.
class Breathe extends StatefulWidget {
  const Breathe({super.key, required this.child, required this.color, this.enabled = true, this.radius = 16, this.front});
  final Widget child;
  /// Se dibuja ENCIMA de la animación (p. ej. la letra del botón), sin recibir toques.
  final Widget? front;
  final Color color;
  final bool enabled;
  final double radius;

  @override
  State<Breathe> createState() => _BreatheState();
}

class _BreatheState extends State<Breathe> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1750));

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant Breathe old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !_c.isAnimating) _c.repeat(reverse: true);
    if (!widget.enabled && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MediaQuery.of(context).disableAnimations) {
      return widget.front == null ? widget.child : Stack(children: [widget.child, Positioned.fill(child: IgnorePointer(child: Center(child: widget.front)))]);
    }
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_c.value);
        // Igual que la alerta roja (Isaac, 2026-11-28), en el color del botón: halo que crece y orillas que se aclaran.
        final r = BorderRadius.circular(widget.radius);
        final light = Color.lerp(widget.color, Colors.white, 0.25)!;
        final vivid = HSLColor.fromColor(widget.color).withLightness((HSLColor.fromColor(widget.color).lightness + 0.12).clamp(0, 1)).toColor();
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: r,
            // Tres halos (Isaac): anillos que se abren juntos, cada uno más ancho y más tenue.
            boxShadow: [
              BoxShadow(color: light.withValues(alpha: 0.10 * t), blurRadius: 3, spreadRadius: 18 * t),
              BoxShadow(color: light.withValues(alpha: 0.16 * t), blurRadius: 3, spreadRadius: 12 * t),
              BoxShadow(color: light.withValues(alpha: 0.26 * t), blurRadius: 3, spreadRadius: 6 * t),
              BoxShadow(color: widget.color.withValues(alpha: 0.25 + 0.15 * t), blurRadius: 18, offset: const Offset(0, 8)),
            ],
          ),
          child: Stack(
            children: [
              child!,
              Positioned.fill(
                child: IgnorePointer(
                  child: ClipRRect(
                    borderRadius: r,
                    // Las orillas se aclaran en un verde más vivo, no en blanco, para no perder el color.
                    child: Opacity(
                      opacity: t,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            radius: 0.85,
                            colors: [vivid.withValues(alpha: 0), vivid.withValues(alpha: 0.35), vivid.withValues(alpha: 0.7)],
                            stops: const [0, 0.55, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.front != null) Positioned.fill(child: IgnorePointer(child: Center(child: widget.front))),
            ],
          ),
        );
      },
    );
  }
}
