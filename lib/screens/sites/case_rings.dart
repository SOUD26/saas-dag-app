import 'package:flutter/material.dart';

import '../../panic/panic_lane.dart' show panicSmsCount;
import '../../theme.dart';
import 'alert_chat.dart' show chatTime;

/// "A quién se avisó": cada vez que la alarma sonó, a quién le tocó y si de verdad tenía dónde recibirla.
///
/// Los datos los da el servidor (`alert_rings`): una fila por persona y por vez que sonó. Aquí solo se muestran.
class CaseRings extends StatelessWidget {
  const CaseRings({super.key, required this.rings});
  final List<Map<String, dynamic>> rings;

  static const _roles = {
    'company_admin': 'Administración',
    'supervisor': 'Supervisor',
    'monitoreo': 'Monitoreo',
    'guard': 'Guarda',
  };

  /// Texto y color de cómo le llegó a una persona.
  static (String, Color, IconData) reach(Map<String, dynamic> r) {
    final phone = r['phone'] == true, web = r['web'] == true;
    return switch (r['state']) {
      'ok' => (
          phone && web ? 'teléfono y página abierta' : (phone ? 'teléfono' : 'página abierta'),
          AppColors.ink,
          Icons.check_circle_outline_rounded
        ),
      'nowhere' => ('SIN dónde recibir avisos', AppColors.danger, Icons.notifications_off_rounded),
      'failed' => ('NO se pudo entregar', AppColors.danger, Icons.error_outline_rounded),
      'moot' => ('ya no hizo falta: se atendió antes de entregarlo', AppColors.muted, Icons.remove_circle_outline_rounded),
      _ => ('enviando…', AppColors.muted, Icons.schedule_rounded),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (rings.isEmpty) return const SizedBox.shrink();
    // Una tanda por cada vez que sonó, en orden de hora (el número lo pone el servidor; aquí solo agrupa).
    final byRing = <int, List<Map<String, dynamic>>>{};
    for (final r in rings) {
      byRing.putIfAbsent((r['ring'] as num?)?.toInt() ?? 0, () => []).add(r);
    }
    final order = byRing.keys.toList()
      ..sort((x, y) => '${byRing[x]!.first['at']}'.compareTo('${byRing[y]!.first['at']}'));
    final deaf = rings.where((r) => r['state'] == 'nowhere' || r['state'] == 'failed').length;
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: EdgeInsets.zero,
        dense: true,
        initiallyExpanded: deaf > 0,
        title: Text(
            'A quién se avisó · sonó ${order.length} ${order.length == 1 ? 'vez' : 'veces'}'
            '${deaf > 0 ? ' · $deaf sin recibir' : ''}',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: deaf > 0 ? AppColors.danger : null)),
        children: [
          for (final (i, n) in order.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${i == 0 ? 'Primer aviso' : 'Aviso ${i + 1}'} · ${chatTime(byRing[n]!.first['at'] as String?)}',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                for (final r in byRing[n]!) _row(r),
              ]),
            ),
        ],
      ),
    );
  }

  Widget _row(Map<String, dynamic> r) {
    final (text, color, icon) = reach(r);
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text('${r['name'] ?? 'Sin nombre'} (${_roles[r['role']] ?? r['role']}): $text',
              style: TextStyle(fontSize: 13, color: color, fontWeight: color == AppColors.danger ? FontWeight.w800 : FontWeight.w500)),
        ),
      ]),
    );
  }
}

/// El SMS de respaldo que mandó el teléfono de quien presionó el pánico: a cuántos se mandó, a cuántos lo confirmó la red y
/// a cuántos no les ha salido.
/// Lo cuenta el teléfono (`panic_events.sms_*`); si no mandó SMS o no lo ha dicho, no se muestra nada.
class CasePanicSms extends StatelessWidget {
  const CasePanicSms({super.key, required this.panic});
  final Map<String, dynamic>? panic;

  @override
  Widget build(BuildContext context) {
    final sent = (panic?['sms_total'] as num?)?.toInt() ?? 0;
    final missing = (panic?['sms_missing'] as num?)?.toInt() ?? 0;
    if (sent + missing == 0) return const SizedBox.shrink();
    final ok = (panic?['sms_confirmed'] as num?)?.toInt() ?? 0;
    final none = ok == 0; // que falte alguno es normal: la red no siempre avisa
    final color = none ? AppColors.danger : (missing > 0 ? AppColors.warn : AppColors.ink);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(none || missing > 0 ? Icons.sms_failed_outlined : Icons.sms_outlined, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
              'Mensaje de texto del teléfono: ${panicSmsCount(ok, sent, missing)}'
              '${none && sent > 0 ? '. Puede que sí les haya llegado: llame para asegurarse' : (missing > 0 ? '. A quien falta no le ha salido: llame para asegurarse' : '')}'
              '${panic?['sms_at'] == null ? '' : ' · ${chatTime(panic!['sms_at'] as String?)}'}',
              style: TextStyle(fontSize: 13, color: color, fontWeight: none || missing > 0 ? FontWeight.w800 : FontWeight.w500)),
        ),
      ]),
    );
  }
}
