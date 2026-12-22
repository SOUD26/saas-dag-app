import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../util/clock.dart';

// "¿Este dato es bueno, y de cuándo?" Dueño único de la respuesta para toda la app (docs/pantallas-y-diseno.md).
//
// La regla: si no se pudo cargar se dice "No se pudo actualizar", con la hora del último dato bueno y un botón para
// reintentar. Nunca se pinta como "todo bien": una lista vacía solo significa "nada pendiente" si [LoadState.good].
//
// Antes cada pantalla guardaba por su lado los datos, "ya cargó" y "falló"; un fallo terminaba en una lista vacía y la
// lista vacía en "Todo atendido".

/// Estado de una carga. Cada pantalla o tarjeta que lee del servidor tiene el suyo y lo cambia dentro de `setState`.
class LoadState {
  DateTime? _at;
  bool _failed = false;

  /// La carga llegó completa.
  void ok({DateTime? now}) {
    _at = now ?? DateTime.now();
    _failed = false;
  }

  /// La carga falló, entera o en parte. Lo que ya se veía se conserva, pero deja de darse por bueno.
  void fail() => _failed = true;

  /// Se cambió de empresa o de sitio: lo cargado ya no corresponde a lo que se está viendo.
  void reset() {
    _at = null;
    _failed = false;
  }

  /// Hora del último dato bueno (null = todavía no hubo ninguno).
  DateTime? get at => _at;
  bool get failed => _failed;

  /// Primera carga todavía en camino.
  bool get waiting => _at == null && !_failed;

  /// Lo único que permite decir "todo en orden", "nada pendiente" o "0".
  bool get good => _at != null && !_failed;
}

/// Le dice a todo lo que está debajo si sus datos son buenos, para no pasarlo de mano en mano.
class LoadScope extends InheritedWidget {
  const LoadScope({super.key, required this.good, required super.child});
  final bool good;

  /// Sin nadie arriba que lo diga, el dato es de quien pinta y responde por él.
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<LoadScope>()?.good ?? true;

  @override
  bool updateShouldNotify(LoadScope old) => old.good != good;
}

/// Lo que se escribe en lugar de un número que no se pudo confirmar.
const kNoData = '—';

/// Una cuenta: el cero solo se escribe si está confirmado.
String countText(int n, {required bool good}) => n == 0 && !good ? kNoData : '$n';

/// Franja "No se pudo actualizar", con la hora del último dato bueno y Reintentar.
/// [StaleStrip] va de lado a lado arriba de la pantalla; [StaleStrip.card] va dentro de una tarjeta o de una lista.
class StaleStrip extends StatefulWidget {
  const StaleStrip({super.key, required this.since, required this.onRetry, this.what}) : inCard = false;
  const StaleStrip.card({super.key, required this.since, required this.onRetry, this.what}) : inCard = true;

  /// Hora de la última carga buena; null = nunca cargó.
  final DateTime? since;
  final FutureOr<void> Function() onRetry;

  /// Qué parte falló, si no fue todo ("documentos").
  final String? what;
  final bool inCard;

  @override
  State<StaleStrip> createState() => _StaleStripState();
}

class _StaleStripState extends State<StaleStrip> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String get _text {
    final head = widget.what == null ? 'No se pudo actualizar.' : 'No se pudo actualizar: ${widget.what}.';
    final d = widget.since;
    if (d == null) return '$head Todavía no hay datos: no quiere decir que todo esté bien.';
    final n = DateTime.now();
    final today = d.year == n.year && d.month == n.month && d.day == n.day;
    return '$head Lo que ve es de las ${timeOf(d)}${today ? '' : ' del ${d.day}/${d.month}'}.';
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.inCard ? AppColors.danger : Colors.white;
    return Material(
      color: widget.inCard ? AppColors.danger.withValues(alpha: 0.08) : AppColors.danger,
      borderRadius: widget.inCard ? BorderRadius.circular(12) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(children: [
          Icon(Icons.cloud_off_rounded, color: ink, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(_text,
                style: TextStyle(color: ink, fontWeight: FontWeight.w800, fontSize: widget.inCard ? 13 : 14)),
          ),
          TextButton(
            onPressed: _busy ? null : _retry,
            style: TextButton.styleFrom(foregroundColor: ink, disabledForegroundColor: ink.withValues(alpha: 0.7)),
            child: Text(_busy ? 'Actualizando…' : 'Reintentar'),
          ),
        ]),
      ),
    );
  }
}

/// Pantalla completa que todavía no tiene nada que mostrar: cargando, o "No se pudo actualizar" con Reintentar.
class FirstLoad extends StatelessWidget {
  const FirstLoad({super.key, required this.load, required this.onRetry});
  final LoadState load;
  final FutureOr<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: load.failed
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: StaleStrip.card(since: load.at, onRetry: onRetry),
                ),
              )
            : const CircularProgressIndicator(color: AppColors.navy),
      );
}

/// Aviso de "nada pendiente" que solo se pinta como bueno si el dato lo es ([LoadScope]).
class AllGood extends StatelessWidget {
  const AllGood(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    final good = LoadScope.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      child: Column(children: [
        Icon(good ? Icons.verified_rounded : Icons.cloud_off_rounded, size: 40, color: AppColors.line),
        const SizedBox(height: 10),
        Text(good ? text : 'No se pudo actualizar. Puede haber algo pendiente que aquí no se ve.',
            textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
      ]),
    );
  }
}
