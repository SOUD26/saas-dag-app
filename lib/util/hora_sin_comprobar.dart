import 'package:flutter/material.dart';

import '../supabase.dart';
import '../theme.dart';
import 'clock.dart';

/// La hora que dijo un teléfono y no se pudo comprobar se muestra junto a la hora en que llegó al sistema. Qué hora
/// tiene duda lo decide solo la base (`private.note_hour`, docs/disenos/la-hora-del-toque.md): aquí no se compara nada.

/// Donde queda la duda dentro de cada fila.
const _key = 'hour_doubts';

/// Las mismas [rows], cada una con las dudas de su hora. Una sola consulta por lista, y solo por las que dicen "sin señal"
/// en una de las columnas [late] (todas, si la lista no trae ese dato y [late] va vacía): si no hay ninguna, no se pide nada.
/// [refs]: las columnas con el registro al que se refiere la duda. Si no carga, falla con la lista: una hora sin
/// comprobar no se muestra como si lo estuviera.
Future<List<Map<String, dynamic>>> withHourDoubts(List<Map<String, dynamic>> rows,
    {List<String> refs = const ['id'], List<String> late = const ['offline']}) async {
  Set<String> of(Map<String, dynamic> r) => {for (final c in refs) if (r[c] case final String id) id};
  final asked = {for (final r in rows) if (late.isEmpty || late.any((c) => r[c] == true)) ...of(r)};
  if (asked.isEmpty) return rows;
  final said = await supabase.rpc('note_doubts', params: {'p_refs': [...asked]}) as List<dynamic>;
  return [
    for (final r in rows) {...r, _key: [for (final d in said) if (of(r).contains((d as Map)['ref_id'])) d]},
  ];
}

/// "8:05 AM según su teléfono. Llegó al sistema a las 6:10 PM. No se pudo comprobar la hora". Con el día si no es de hoy.
String hourDoubtText(DateTime said, DateTime arrived, {DateTime? now}) {
  final day = now ?? DateTime.now();
  final got = DateUtils.isSameDay(arrived, day) ? 'a las ${timeOf(arrived)}' : 'el ${fmtDayTime(arrived)}';
  return '${fmtWhen(said, now: day)} según su teléfono. Llegó al sistema $got. No se pudo comprobar la hora';
}

/// Lo que se dice de la hora de una fila: nada si se comprobó. Una visita puede tener duda en la entrada, en la salida o en las dos.
class HourDoubt extends StatelessWidget {
  const HourDoubt(this.row, {super.key});
  final Map<String, dynamic> row;

  static const _which = {'entry': 'Entrada: ', 'exit': 'Salida: '};

  @override
  Widget build(BuildContext context) {
    DateTime at(Map<dynamic, dynamic> d, String k) => DateTime.parse(d[k] as String).toLocal();
    final said = {
      for (final d in (row[_key] as List<dynamic>? ?? const []).cast<Map<dynamic, dynamic>>())
        '${_which[d['kind']] ?? ''}${hourDoubtText(at(d, 'said_at'), at(d, 'arrived_at'))}',
    };
    if (said.isEmpty) return const SizedBox.shrink();
    return Text(said.join('\n'), style: const TextStyle(color: AppColors.muted, fontSize: 13, fontStyle: FontStyle.italic));
  }
}
