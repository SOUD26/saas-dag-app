import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme.dart';

/// "Respiración" de las alertas rojas (Isaac, 2026-12-03): el brillo sube y baja despacio, SOLO por
/// dentro de la tarjeta (se recorta en su borde) y con el mismo rojo. Un punto suelto respira como una
/// luz. Todas las alertas respiran a la vez (el ritmo sale del reloj, no de cada una) para que la
/// pantalla se vea ordenada. Con "reducir movimiento" activado en el teléfono se quedan quietas.
const kBreathPeriod = Duration(milliseconds: 2400);

/// Pasos por vuelta. La respiración se repinta solo cuando cambia de paso (unas 7 veces por segundo, a la
/// vista sigue siendo suave por lo lenta), no en cada cuadro: repintar 60 veces por segundo una alerta roja
/// congelaba la web del administrador (medido 2026-12-06: 9 veces más tiempo bloqueado que sin la animación).
const kBreathSteps = 16;

/// 0 → 1 → 0, suave, igual para todos los widgets en el mismo instante.
double breathValue([DateTime? now]) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch %
      kBreathPeriod.inMilliseconds;
  final phase = ms / kBreathPeriod.inMilliseconds;
  return (1 - math.cos(2 * math.pi * phase)) / 2;
}

/// Lo mismo, pero en pasos de 1/[kBreathSteps] de vuelta, para repintar solo cuando cambia.
int breathStep([DateTime? now]) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch %
      kBreathPeriod.inMilliseconds;
  return ms * kBreathSteps ~/ kBreathPeriod.inMilliseconds;
}

double breathValueOfStep(int step) =>
    (1 - math.cos(2 * math.pi * step / kBreathSteps)) / 2;

/// Reloj que repinta a los widgets que respiran. No lleva la cuenta él mismo: solo avisa.
/// Solo corre mientras el widget está activo y el teléfono no pidió "reducir movimiento".
///
/// Va con un Timer (unas 7 veces por segundo) y NO con un AnimationController: el controlador pide un cuadro
/// nuevo en cada refresco de pantalla (60 por segundo) y la web de Flutter vuelve a dibujar toda la pantalla
/// en cada cuadro. Con alertas rojas abiertas eso dejaba la web del administrador congelada.
mixin _BreathTicker<T extends StatefulWidget> on State<T> {
  /// Paso actual de la respiración: quien lo escucha se repinta solo cuando cambia de paso.
  late final ValueNotifier<int> _stepN = ValueNotifier<int>(breathStep());
  Timer? _timer;
  bool _still = false;

  bool get wantsBreath;

  void _onTick() {
    final st = breathStep();
    if (st != _stepN.value) _stepN.value = st;
  }

  void _sync() {
    _still = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (wantsBreath && !_still) {
      _timer ??= Timer.periodic(
          Duration(milliseconds: kBreathPeriod.inMilliseconds ~/ kBreathSteps), (_) => _onTick());
    } else {
      _timer?.cancel();
      _timer = null;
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
    _timer?.cancel();
    _stepN.dispose();
    super.dispose();
  }

  double get v => _still ? 0.5 : breathValueOfStep(_stepN.value);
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
    with _BreathTicker {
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
              // Capa propia: cada paso repinta solo el brillo, no la tarjeta ni lo que la rodea.
              child: RepaintBoundary(
                  child: AnimatedBuilder(
                animation: _stepN,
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
              )),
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
    with _BreathTicker {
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
    return RepaintBoundary(
        child: AnimatedBuilder(
      animation: _stepN,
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
    ));
  }
}
