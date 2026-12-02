import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// "Respiración" de las alertas rojas (Isaac, 2026-12-03): el brillo sube y baja despacio, SOLO por
/// dentro de la tarjeta (se recorta en su borde) y con el mismo rojo. Un punto suelto respira como una
/// luz. Todas las alertas respiran a la vez (el ritmo sale del reloj, no de cada una) para que la
/// pantalla se vea ordenada. Con "reducir movimiento" activado en el teléfono se quedan quietas.
const kBreathPeriod = Duration(milliseconds: 2400);

/// 0 → 1 → 0, suave, igual para todos los widgets en el mismo instante.
double breathValue([DateTime? now]) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch %
      kBreathPeriod.inMilliseconds;
  final phase = ms / kBreathPeriod.inMilliseconds;
  return (1 - math.cos(2 * math.pi * phase)) / 2;
}

/// Reloj que repinta a los widgets que respiran. No lleva la cuenta él mismo: solo avisa.
/// Solo corre mientras el widget está activo y el teléfono no pidió "reducir movimiento".
mixin _BreathTicker<T extends StatefulWidget>
    on State<T>, SingleTickerProviderStateMixin<T> {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: kBreathPeriod);
  bool _still = false;

  bool get wantsBreath;

  void _sync() {
    _still = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (wantsBreath && !_still) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant T oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double get v => _still ? 0.5 : breathValue();
}

/// Envuelve una tarjeta con la respiración roja interna. Si `active` es falso, devuelve la tarjeta tal cual.
/// `glow`: el color del brillo interior (rojo sobre fondos claros; blanco sobre un fondo ya rojo).
class BreathingSurface extends StatefulWidget {
  const BreathingSurface({
    super.key,
    required this.child,
    this.active = true,
    this.radius = 18,
    this.glow = AppColors.danger,
  });
  final Widget child;
  final bool active;
  final double radius;
  final Color glow;

  @override
  State<BreathingSurface> createState() => _BreathingSurfaceState();
}

class _BreathingSurfaceState extends State<BreathingSurface>
    with SingleTickerProviderStateMixin, _BreathTicker {
  @override
  bool get wantsBreath => widget.active;

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    final r = BorderRadius.circular(widget.radius);
    return ClipRRect(
      borderRadius: r,
      child: Stack(
        fit: StackFit
            .passthrough, // la tarjeta conserva su ancho y alto; el brillo solo se pinta encima
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  final x = v;
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: r,
                      // Brillo que sube desde los bordes hacia adentro: nunca sale de la tarjeta.
                      gradient: RadialGradient(
                        radius: 1.15,
                        colors: [
                          widget.glow.withValues(alpha: 0),
                          widget.glow.withValues(alpha: 0.05 + 0.26 * x)
                        ],
                        stops: const [0.45, 1],
                      ),
                      border: Border.all(
                          color: widget.glow.withValues(alpha: 0.15 + 0.55 * x),
                          width: 2),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Punto rojo que respira como una luz (el resplandor es pequeño: 3 px como máximo).
class BreathingDot extends StatefulWidget {
  const BreathingDot(
      {super.key,
      this.size = 12,
      this.color = AppColors.danger,
      this.active = true});
  final double size;
  final Color color;
  final bool active;

  @override
  State<BreathingDot> createState() => _BreathingDotState();
}

class _BreathingDotState extends State<BreathingDot>
    with SingleTickerProviderStateMixin, _BreathTicker {
  @override
  bool get wantsBreath => widget.active;

  @override
  Widget build(BuildContext context) {
    if (!widget.active) {
      return Container(
          width: widget.size,
          height: widget.size,
          decoration:
              BoxDecoration(color: widget.color, shape: BoxShape.circle));
    }
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final x = v;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                  color: widget.color.withValues(alpha: 0.35 + 0.3 * x),
                  blurRadius: 2 + 7 * x,
                  spreadRadius: 3 * x)
            ],
          ),
        );
      },
    );
  }
}
