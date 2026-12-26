import 'package:flutter/material.dart';

import '../../alerts/alert_card.dart' show alertToNext;
import '../../theme.dart';
import '../../util/clock.dart';

/// "Lo confirmé por llamada": quien atiende habló con el guarda y sabe que está en el puesto. La alerta se calla para todos hasta la hora que
/// se elija; si a esa hora el teléfono del guarda no volvió, suena otra vez y sube. Hasta cuánto se puede esperar lo dice el servidor
/// (`alert_card.call_max`) y es él quien lo hace cumplir.
const callConfirmLabel = 'Lo confirmé por llamada';

/// Hasta aquí basta con decir que está; para esperar más hay que escribir qué acordaron.
const _short = 15;

typedef CallConfirm = ({String kind, DateTime until, String? note});

List<int> callConfirmMinutes(int max) => [for (final m in const [5, 10, 15, 30, 45, 60]) if (m <= max) m];

Future<CallConfirm?> askCallConfirm(BuildContext context, {required int maxMinutes, int? step, String? next}) {
  final options = callConfirmMinutes(maxMinutes);
  var noData = false;
  var min = options.contains(_short) ? _short : options.last;
  var note = '';
  String? error;
  return showDialog<CallConfirm>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final until = DateTime.now().add(Duration(minutes: min));
        final needsNote = noData || min > _short;
        Widget option(bool v, String text) => RadioListTile<bool>(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: v,
              groupValue: noData,
              onChanged: (x) => setS(() => noData = x ?? false),
              title: Text(text),
            );
        return AlertDialog(
          title: const Text(callConfirmLabel),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Úselo solo si habló con el guarda y le dijo que está en el puesto.', style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 6),
              option(false, 'Hablé con él: está en el puesto'),
              if (maxMinutes > _short) option(true, 'Está en el puesto, pero sin internet'),
              const SizedBox(height: 6),
              const Text('¿Cuánto esperar a que vuelva su teléfono?', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final m in options)
                  ChoiceChip(label: Text(m == 60 ? '1 hora' : '$m min'), selected: min == m, onSelected: (_) => setS(() => min = m)),
              ]),
              const SizedBox(height: 6),
              Text(
                  'Deja de sonar para todos hasta las ${timeOf(until)}. Si a esa hora su teléfono no ha vuelto, suena otra vez'
                  '${step == 3 ? '' : ' y sube ${alertToNext(next)}'}.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              const SizedBox(height: 8),
              TextField(
                maxLength: 300,
                minLines: 1,
                maxLines: 3,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(hintText: 'Qué le dijo y qué acordaron${needsNote ? '' : ' (opcional)'}'),
                onChanged: (v) => note = v,
              ),
              if (error != null) Text(error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () {
                final n = note.trim();
                if (needsNote && n.length < 3) return setS(() => error = 'Escriba qué le dijo el guarda y qué acordaron.');
                Navigator.pop(ctx, (kind: noData ? 'call_no_data' : 'call_ok', until: DateTime.now().add(Duration(minutes: min)), note: n.isEmpty ? null : n));
              },
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    ),
  );
}
