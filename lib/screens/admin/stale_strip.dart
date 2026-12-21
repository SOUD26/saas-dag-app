import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../util/clock.dart';

/// Franja "no se pudo actualizar": la pantalla sigue mostrando lo último que cargó, y lo dice.
///
/// Sin esta franja un fallo de carga quedaba mudo cuando ya había datos: el panel parecía al día y no lo estaba.
class StaleStrip extends StatelessWidget {
  const StaleStrip({super.key, required this.since, required this.onRetry, this.busy = false});

  /// Hora de la última carga buena.
  final DateTime? since;
  final VoidCallback onRetry;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.danger,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(children: [
          const Icon(Icons.cloud_off_rounded, color: Colors.white, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
                'No se pudo actualizar. ${since == null ? 'Lo que ve puede estar viejo.' : 'Lo que ve es de las ${timeOf(since!)}.'}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
          ),
          TextButton(
            onPressed: busy ? null : onRetry,
            style: TextButton.styleFrom(foregroundColor: Colors.white, disabledForegroundColor: Colors.white70),
            child: Text(busy ? 'Actualizando…' : 'Reintentar'),
          ),
        ]),
      ),
    );
  }
}
