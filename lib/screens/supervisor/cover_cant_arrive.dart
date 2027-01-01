import 'dart:async';

import 'package:flutter/material.dart';

import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import '../../theme.dart';
import 'cover_notes.dart';

/// "No puedo llegar" (Isaac, 23 dic): quien va en camino a cubrir un puesto avisa que no llega. El servidor
/// (`cover_cant_arrive`) devuelve la alerta a rojo al instante, con el motivo, sin esperar a que venza su hora, y la
/// persona deja de estar "en camino". No es una falta: queda en el caso para que la administración decida.
///
/// El aviso se guarda en el cuaderno antes de enviarse (`CoverNotes`): sin señal queda esperando y la pantalla lo dice.

/// Motivos, en un toque. La llave es la que entiende el servidor.
const cantArriveReasons = <String, String>{
  'averia': 'Accidente o avería',
  'emergencia': 'Emergencia',
  'otro': 'Otro motivo',
};

const cantArriveLabel = 'No puedo llegar';

/// Lo que se dice en vez del botón mientras el aviso espera señal.
const cantArriveWaitingHint =
    'Sin señal: su aviso de que no puede llegar está guardado y sale solo al volver la señal. Si puede, avise también por teléfono.';

/// Pregunta el motivo y avisa. Devuelve true si el aviso quedó enviado o guardado para salir al volver la señal.
/// Lo que pasó se dice en una ventana que se queda hasta que la persona la lea.
Future<bool> askCantArrive(BuildContext context, {required String shiftId, String? siteName}) async {
  var reason = 'averia';
  var note = '';
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('¿No puede llegar?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                'La alerta de ${siteName ?? 'ese puesto'} vuelve a rojo ahora mismo para que manden a otra persona. '
                'Usted deja de ir.',
                style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 4),
            for (final e in cantArriveReasons.entries)
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: e.key,
                groupValue: reason,
                onChanged: (v) => setS(() => reason = v ?? reason),
                title: Text(e.value),
              ),
            TextField(
              maxLength: 200,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: reason == 'otro' ? '¿Qué pasó?' : '¿Qué pasó? (opcional)'),
              onChanged: (v) => note = v,
            ),
            if (error != null)
              Text(error!, key: const Key('cant-arrive-error'), style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Sí voy a llegar')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: AppColors.danger),
            onPressed: () {
              if (reason == 'otro' && note.trim().length < 3) {
                setS(() => error = 'Escriba qué pasó (mínimo 3 letras).');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Avisar que no llego'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  final said = await CoverNotes.say(context, CoverNotice.cant, {'p_shift': shiftId, 'p_reason': reason, 'p_note': note.trim().isEmpty ? null : note.trim()});
  if (said == null) return false;
  if (context.mounted) {
    switch (said.state) {
      case NoteState.applied:
        await tellCover(context, 'Avisado', 'La alerta volvió a rojo y ya saben que usted no llega. Van a mandar a otra persona.');
      case NoteState.waiting:
        await tellCover(context, 'Guardado, sin enviar', cantArriveWaitingHint);
      case NoteState.review:
        await tellCover(context, '${CoverNotice.cant.label} quedó por revisar', said.message ?? 'Avise también por teléfono.');
      case NoteState.refused:
        await tellCover(context, 'El aviso no se registró', said.message ?? 'El servidor no lo aceptó.');
    }
  }
  return said.state == NoteState.applied || said.state == NoteState.waiting;
}

/// Lo que pasó con un aviso, en una ventana que se queda hasta que la persona la lea.
Future<void> tellCover(BuildContext context, String title, String message) => tell(context, title, message);

/// El botón "No puedo llegar" de quien va en camino. Mientras su aviso espera señal, lo dice en vez del botón.
/// Es una acción secundaria (botón de texto), siempre debajo de la de llegar: nunca tapa ni compite con el SOS.
class CantArriveButton extends StatelessWidget {
  const CantArriveButton({super.key, required this.shiftId, this.siteName, this.onDone});
  final String shiftId;
  final String? siteName;
  final FutureOr<void> Function()? onDone;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: CoverNotes.changes,
        builder: (_, __) => CoverNotes.waiting(CoverNotice.cant, shiftId) != null
            ? const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(cantArriveWaitingHint, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              )
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: AppColors.danger),
                  onPressed: () async {
                    if (await askCantArrive(context, shiftId: shiftId, siteName: siteName)) await onDone?.call();
                  },
                  icon: const Icon(Icons.report_gmailerrorred_rounded, size: 19),
                  label: const Text(cantArriveLabel),
                ),
              ),
      );
}
