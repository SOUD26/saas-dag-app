import 'package:flutter/material.dart';

import '../../util/clock.dart';
import 'guard_ui.dart';

/// Turno doble (contrato de turnos R16): el guarda encadena dos turnos en el mismo puesto. Al empezar el segundo confirma
/// con un toque y una foto de su cara. Qué turnos son los dice el servidor (`guard_context.stay`); aquí solo se mira la hora
/// y lo que este teléfono ya mandó.
class StayShift {
  const StayShift({required this.id, required this.postId, required this.startsAt, required this.endsAt});
  final String id;
  final String postId;
  final DateTime startsAt;
  final DateTime endsAt;

  bool due(DateTime now) => !now.isBefore(startsAt) && now.isBefore(endsAt);
}

/// El siguiente turno por confirmar en el puesto que este teléfono tiene. [confirmedAt] = inicios de turno que ya salieron o
/// esperan señal en este teléfono: uno hecho después de que el turno empezó ya lo confirma.
StayShift? stayShiftOf(Object? stay,
    {required String? siteId, required String? postId, required DateTime now, Iterable<DateTime> confirmedAt = const []}) {
  if (stay is! List || siteId == null || postId == null) return null;
  for (final x in stay) {
    if (x is! Map || x['site_id'] != siteId || x['post_id'] != postId) continue;
    final from = DateTime.tryParse('${x['starts_at']}');
    final to = DateTime.tryParse('${x['ends_at']}');
    if (from == null || to == null || !now.isBefore(to)) continue;
    if (confirmedAt.any((at) => !at.isBefore(from))) continue;
    return StayShift(id: '${x['shift_id']}', postId: postId, startsAt: from, endsAt: to);
  }
  return null;
}

/// "Sigo en el puesto" cuando ya empezó el segundo turno; antes, solo el aviso de que viene.
class StayOnPostCard extends StatelessWidget {
  const StayOnPostCard({super.key, required this.shift, required this.now, required this.onConfirm, this.busy = false});
  final StayShift shift;
  final DateTime now;
  final VoidCallback onConfirm;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final from = timeOf(shift.startsAt.toLocal());
    final to = timeOf(shift.endsAt.toLocal());
    if (!shift.due(now)) {
      return GuardCard(
        child: Row(children: [
          const Icon(Icons.update_rounded, color: gNavy, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Text('Sigue con otro turno en este puesto, de $from a $to. A las $from toque "Sigo en el puesto" aquí mismo.',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ]),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      GuardMainButton(label: 'Sigo en el puesto', busy: busy, onTap: onConfirm),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
        child: Text('Empezó su siguiente turno ($from a $to). Confírmelo con una foto de su cara.',
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: gSoft)),
      ),
    ]);
  }
}
