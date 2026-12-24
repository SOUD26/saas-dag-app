import 'package:flutter/material.dart';

import '../../theme.dart';
import '../../util/clock.dart';

// "Hablé con él: está en el puesto" en "Sin señales" (contrato de alertas, N8 y N9): por qué no reporta su teléfono
// y cuánto se espera. El tope, el comentario obligatorio y la única vez por alerta los hace cumplir public.alert_respond.

/// Minutos que se pueden esperar cuando el guarda se quedó sin internet (tope: private.call_wait_max_minutes).
const kCallWaitMinutes = [15, 30, 45, 60];

/// ¿Se pregunta por qué no reporta? Solo en "Sin señales" (igual que private.alert_kind = 'sin_senales').
bool alertAsksCallReason(Map<String, dynamic>? a) => a?['source'] == 'presence' && a?['title'] == 'Sin señales del guarda';

/// Lo que se manda a alert_respond: 'call_no_data' con comentario y hora, o 'call_ok' (15 minutos, sin motivo).
typedef CallAnswer = ({String kind, String? note, DateTime? eta});

/// Pregunta el motivo. Devuelve null si cancela.
Future<CallAnswer?> askCallReason(BuildContext context) =>
    showDialog<CallAnswer>(context: context, builder: (_) => const CallReasonDialog());

class CallReasonDialog extends StatefulWidget {
  const CallReasonDialog({super.key});

  @override
  State<CallReasonDialog> createState() => _CallReasonDialogState();
}

class _CallReasonDialogState extends State<CallReasonDialog> {
  final _note = TextEditingController();
  bool? _noData;
  int _min = 30;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _send() {
    if (_noData != true) return Navigator.pop(context, (kind: 'call_ok', note: null, eta: null));
    final note = _note.text.trim();
    if (note.isEmpty) return setState(() => _error = 'Escriba qué le dijo y qué acordaron.');
    Navigator.pop(context, (kind: 'call_no_data', note: note, eta: DateTime.now().add(Duration(minutes: _min))));
  }

  @override
  Widget build(BuildContext context) {
    const help = TextStyle(color: AppColors.muted, fontSize: 13);
    return AlertDialog(
      title: const Text('¿Por qué no reporta su teléfono?'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Solo si el guarda contestó y está en el puesto. Si no contesta, cancele: la alerta sigue sonando y toca ir o mandar a alguien.',
              style: help),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 4, children: [
            ChoiceChip(
                key: const Key('call-no-data'),
                label: const Text('Se quedó sin internet'),
                selected: _noData == true,
                onSelected: (_) => setState(() => _noData = true)),
            ChoiceChip(
                key: const Key('call-other'),
                label: const Text('Otro motivo'),
                selected: _noData == false,
                onSelected: (_) => setState(() => _noData = false)),
          ]),
          if (_noData == false) ...[
            const SizedBox(height: 10),
            const Text('Se espera 15 minutos a que su teléfono reporte. Si no, la alerta vuelve a sonar.', style: help),
          ],
          if (_noData == true) ...[
            const SizedBox(height: 14),
            const Text('¿Cuánto esperamos?', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final m in kCallWaitMinutes)
                ChoiceChip(label: Text('$m min'), selected: _min == m, onSelected: (_) => setState(() => _min = m)),
            ]),
            const SizedBox(height: 10),
            TextField(
              key: const Key('call-note'),
              controller: _note,
              minLines: 1,
              maxLines: 3,
              maxLength: 300,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                  labelText: 'Qué acordaron', hintText: 'Se queda en el sitio, le recargo saldo', errorText: _error),
            ),
            const SizedBox(height: 6),
            Text(
                'La alerta queda en espera hasta las ${timeOf(DateTime.now().add(Duration(minutes: _min)))}. '
                'Si su teléfono vuelve antes, termina sola. Si no, vuelve a sonar. Solo se puede esperar una vez.',
                style: help),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _noData == null ? null : _send, child: Text(_noData == null ? 'Elija el motivo' : 'Confirmar')),
      ],
    );
  }
}
