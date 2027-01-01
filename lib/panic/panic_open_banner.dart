import 'package:flutter/material.dart';

import '../util/clock.dart';
import 'emergency_calls.dart' show PanicHelpStatus;
import 'panic_page.dart';
import 'panic_route_view.dart';
import 'panic_screens.dart';

/// Franja roja fija arriba mientras la empresa tenga un pánico abierto (administración, supervisor y monitoreo,
/// en cualquier pantalla). Dice quién, dónde, a qué hora y en qué va, con UN botón que abre el caso.
/// En qué va lo dice `PanicHelpStatus` (la misma lectura de `panic_events` que ve el guarda), con la frase corta de la tabla.
/// Se quita sola cuando el pánico se cierra (deja de venir en [rows]).
class PanicOpenBanner extends StatelessWidget {
  const PanicOpenBanner({super.key, required this.rows, required this.onOpen, this.me});

  /// Quien mira.
  final String? me;

  /// Pánicos abiertos (sin `closed_at`), el más urgente primero: ver [sortForBanner].
  final List<Map<String, dynamic>> rows;
  final void Function(Map<String, dynamic> e) onOpen;

  /// Alto de la franja sin contar la barra de estado: lo que se baja el resto de la pantalla.
  static const double height = 56;

  /// Primero los que nadie atiende, luego en camino, luego con ayuda en el sitio; dentro de cada grupo, el más nuevo.
  static List<Map<String, dynamic>> sortForBanner(Iterable<Map<String, dynamic>> open) {
    int rank(Map<String, dynamic> e) => e['help_arrived_at'] != null ? 2 : (e['attended_at'] != null ? 1 : 0);
    final l = [...open];
    l.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : '${b['created_at']}'.compareTo('${a['created_at']}');
    });
    return l;
  }

  @override
  Widget build(BuildContext context) {
    if (rows.isEmpty) return const SizedBox.shrink();
    final e = rows.first;
    final site = PanicRouteView(e).place; // el sitio, o "En ruta" si va por la persona
    final name = e['sender_name'] as String? ?? 'Alguien';
    final at = DateTime.tryParse('${e['happened_at'] ?? e['created_at']}')?.toLocal();
    final more = rows.length - 1;
    final status = PanicHelpStatus.fromRow(e);
    final eye = PanicScreens.eyeOf(status.how,
        me: me, attendedBy: e['attended_by'] as String?, arrivedBy: e['help_arrived_by'] as String?);
    final state = status.how.line(status.who, eye);
    final red = PanicTone.red.fill;
    return Material(
      color: red,
      elevation: 6,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              const Icon(Icons.warning_rounded, color: Colors.white, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('PÁNICO · $state${more > 0 ? ' · y $more más' : ''}',
                      key: const Key('panic-banner-state'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                  Text('$name · $site${at == null ? '' : ' · ${timeOf(at)}'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                ]),
              ),
              const SizedBox(width: 8),
              FilledButton(
                key: const Key('panic-banner-open'),
                style: FilledButton.styleFrom(
                    backgroundColor: Colors.white, foregroundColor: red, minimumSize: const Size(72, 40)),
                onPressed: () => onOpen(e),
                child: const Text('Abrir', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
