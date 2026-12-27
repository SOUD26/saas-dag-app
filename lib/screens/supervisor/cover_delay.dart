import 'dart:async';

import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../util/clock.dart';
import 'cover_cant_arrive.dart';

/// "Me atraso": quien va a cubrir dice a qué hora llega y por qué. Lo toca un guarda, un supervisor o un administrador.
/// Qué pasa con la alerta lo decide el servidor (`cover_delay`): la primera vez lo esperan a la hora nueva; desde la segunda
/// le suena a quien decide si lo esperan. El aviso sale por la cola de [CoverOutbox].
const coverDelayLabel = 'Me atraso';

/// [guard] = quien va es un guarda: puede llamar a su supervisor.
String coverDelayWaitingHint(DateTime until, {bool guard = false}) =>
    'Su aviso NO ha salido: no hay señal. Lo siguen esperando a las ${timeOf(until)}. '
    'Sale solo al volver la señal${guard ? '; si puede, llame a su supervisor' : ''}.';

/// Las horas que se pueden elegir: después de la que ya tiene y sin pasar del máximo de la empresa, contado desde ahora.
List<DateTime> coverDelayOptions({required DateTime now, required DateTime until, required int maxMinutes}) {
  final last = now.add(Duration(minutes: maxMinutes));
  final from = until.isAfter(now) ? until : now;
  return [
    for (final m in const [5, 10, 15, 20, 30, 45, 60, 90, 120])
      if (!from.add(Duration(minutes: m)).isAfter(last)) from.add(Duration(minutes: m)),
  ];
}

/// Pregunta la hora y el motivo, y avisa. [item] es el envío tal como lo da el servidor (`my_cover_pending` o el `covering` del
/// guarda). Devuelve true si el aviso quedó enviado o guardado para salir al volver la señal.
Future<bool> askCoverDelay(BuildContext context, Map<String, dynamic> item, {bool guard = false}) async {
  final until = DateTime.parse('${item['deadline']}').toLocal();
  final max = (item['max_minutes'] as num).toInt();
  final options = coverDelayOptions(now: DateTime.now(), until: until, maxMinutes: max);
  if (options.isEmpty) {
    await tellCover(context, 'Todavía no puede cambiar su hora',
        'Lo esperan a las ${timeOf(until)} y se puede pedir hasta $max minutos desde ahora. '
        'Vuelva a intentarlo en unos minutos. Si no va a llegar, toque "$cantArriveLabel".');
    return false;
  }
  final moved = item['moved'] == true;
  final intro = moved
      ? 'La hora ya se cambió una vez. Si no llega a las ${timeOf(until)}, avise ahora: ${item['next'] ?? 'el supervisor'} decide si lo '
          'esperan o mandan a otra persona.${guard ? ' También puede llamar a su supervisor.' : ''}'
      : 'Puede cambiar su hora una sola vez. Si no llega a esa hora, se avisará para mandar a otra persona. ¿A qué hora llega y por qué?';
  DateTime? eta;
  var note = '';
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('¿Se atrasa?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(intro, style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final o in options)
                ChoiceChip(label: Text(timeOf(o)), selected: eta == o, onSelected: (_) => setS(() => eta = o)),
            ]),
            const SizedBox(height: 8),
            TextField(
              maxLength: 200,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Motivo. Ej.: hay tráfico.'),
              onChanged: (v) => note = v,
            ),
            if (error != null)
              Text(error!, key: const Key('cover-delay-error'), style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Llego a mi hora')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () {
              final missing = eta == null
                  ? 'Elija a qué hora llega.'
                  : note.trim().length < 3 ? 'Diga por qué se atrasa (mínimo 3 letras).' : null;
              if (missing != null) return setS(() => error = missing);
              Navigator.pop(ctx, true);
            },
            child: const Text('Avisar'),
          ),
        ],
      ),
    ),
  );
  if (ok != true) return false;
  final r = await CoverOutbox.delay(shiftId: '${item['shift_id']}', eta: eta!, note: note.trim());
  if (!context.mounted) return r.state != CoverNoticeState.refused;
  switch (r.state) {
    case CoverNoticeState.sent:
      await tellCover(context, 'Aviso recibido', r.message ?? 'Su aviso ya estaba registrado.');
    case CoverNoticeState.waiting:
      await tellCover(context, 'Guardado, sin señal', coverDelayWaitingHint(until, guard: guard));
    case CoverNoticeState.refused:
      await tellCover(context, '${r.kind.label} no se registró', r.message ?? 'El servidor no lo aceptó.');
  }
  return r.state != CoverNoticeState.refused;
}

/// El botón "Me atraso", junto a "No puedo llegar". Mientras su aviso espera señal, lo dice en vez del botón; y si lo que
/// espera es "No puedo llegar", ya no va: no hay hora que cambiar.
class CoverDelayButton extends StatelessWidget {
  const CoverDelayButton({super.key, required this.item, this.guard = false, this.onDone});
  final Map<String, dynamic> item;
  final bool guard;
  final FutureOr<void> Function()? onDone;

  @override
  Widget build(BuildContext context) {
    final shiftId = '${item['shift_id']}';
    // Un servidor anterior a este botón no manda la hora ni el máximo: no hay qué cambiar.
    if (item['deadline'] == null || item['max_minutes'] == null) return const SizedBox.shrink();
    return ValueListenableBuilder<Set<String>>(
      valueListenable: CoverOutbox.waiting,
      builder: (_, __, ___) => CoverOutbox.isWaiting(CoverNotice.cant, shiftId)
          ? const SizedBox.shrink()
          : CoverOutbox.isWaiting(CoverNotice.delay, shiftId)
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(coverDelayWaitingHint(DateTime.parse('${item['deadline']}').toLocal(), guard: guard),
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                )
              : Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: () async {
                      if (await askCoverDelay(context, item, guard: guard)) await onDone?.call();
                    },
                    icon: const Icon(Icons.schedule_rounded, size: 19),
                    label: const Text(coverDelayLabel),
                  ),
                ),
    );
  }
}
