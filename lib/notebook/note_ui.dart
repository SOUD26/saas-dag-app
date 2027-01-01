import 'package:flutter/material.dart';

import '../screens/guard/guard_ui.dart';
import 'note_sender.dart';
import 'notebook.dart';

const notSavedText = 'El teléfono está lleno. Borre fotos o videos y toque otra vez.';
const badPhotoText = 'No se pudo leer la foto. Tómela otra vez.';

/// Guarda lo que la persona acaba de tocar. Si el teléfono está lleno, o la foto no sirve, lo dice y devuelve vacío: la pantalla se
/// queda como está, con lo escrito.
Future<T?> saving<T extends Object>(BuildContext context, Future<T> Function() save) async {
  try {
    return await save();
  } on BadPhoto {
    if (context.mounted) await tell(context, 'No se guardó', badPhotoText);
    return null;
  } on NotSaved {
    if (context.mounted) await tell(context, 'No se guardó', notSavedText);
    return null;
  }
}

/// Una ventana que se queda hasta que la persona la lea. [actions]: lo que puede hacer, además de cerrarla. Devuelve la que tocó.
Future<int?> tell(BuildContext context, String title, String message, {List<String> actions = const [], String close = 'Entendido'}) => showDialog<int>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(message)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: Text(close)),
          for (final (i, a) in actions.indexed)
            FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => Navigator.pop(d, i), child: Text(a)),
        ],
      ),
    );

/// Por qué lo que se acaba de guardar no ha salido.
String get waitingWhy => switch (NoteSender.instance.trouble) {
      SendTrouble.noSignal => 'Sin señal: se envía solo cuando vuelva.',
      SendTrouble.noAnswer => 'El sistema no contesta: se envía solo.',
      SendTrouble.none => 'Todavía no sale: se sigue intentando solo.',
    };

/// El motivo que dio la base, como una frase.
String reasonOf(NoteEnd? e) {
  final r = (e?.reason ?? '').trim();
  return r.isEmpty ? '' : r[0].toUpperCase() + (r.endsWith('.') ? r.substring(1) : '${r.substring(1)}.');
}

/// A quién le toca moverse. Dice que el supervisor ya tiene el aviso solo si la base contestó que avisó.
String whoKnows(NoteEnd? e, {bool gate = false}) =>
    gate ? 'Avise a la administración.' : e?.told == true ? 'Su supervisor ya tiene el aviso.' : 'Llame a su supervisor.';

/// Cómo quedó lo que el guarda acaba de tocar. [title] y [sub]: lo que se dice cuando entró o espera.
Future<void> showSent(BuildContext context, Notebook book, Note n, NoteState state, {required String title, String? sub, Color color = gGreen, IconData? icon, bool gate = false}) =>
    switch (state) {
      NoteState.applied => showDone(context, title: title, sub: sub, color: color, icon: icon ?? Icons.check_circle_rounded),
      NoteState.waiting => showDone(context, title: title, sub: [sub, waitingWhy].nonNulls.join('\n'), color: color, icon: icon ?? Icons.check_circle_rounded),
      NoteState.review => showDone(context,
          title: 'Quedó por revisar',
          sub: '${reasonOf(book.endOf(n.id))}\nYa está en el sistema con su hora y lo va a revisar ${gate ? 'la administración' : 'su supervisor'}.'.trim(),
          color: gOrange,
          icon: Icons.fact_check_rounded),
      NoteState.refused => showDone(context,
          title: 'No se aceptó', sub: '${reasonOf(book.endOf(n.id))}\n${whoKnows(book.endOf(n.id), gate: gate)}'.trim(), color: gRed, icon: Icons.error_rounded),
    };
