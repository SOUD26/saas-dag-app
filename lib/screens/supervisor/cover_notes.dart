import 'package:flutter/material.dart';

import '../../entry_qr/entry_qr.dart';
import '../../notebook/note_sender.dart';
import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import '../../supabase.dart';
import '../../util/clock.dart';
import '../guard/readers.dart' show newId;

/// Lo que dice quien va a cubrir. Se guarda en el cuaderno de la persona antes de enviarse, y lo que el servidor contesta se le dice en
/// una ventana, también si contesta horas después.
enum CoverNotice {
  arrive('cover_arrive', 'Su llegada'),
  cant('cover_cant', 'Su aviso de "No puedo llegar"'),
  delay('cover_delay', 'Su aviso de que se atrasa'),
  off('cover_off_close', 'Cerrar el aviso "Ya no vaya"');

  const CoverNotice(this.kind, this.label);
  final String kind;
  final String label;
}

/// Cómo quedó. [message]: por qué no, o lo que se contestó al recibirlo.
typedef CoverSaid = ({String id, NoteState state, Object? result, String? message});

abstract final class CoverNotes {
  /// Cambia cuando algo queda esperando o sale.
  static final Listenable changes = Listenable.merge([Notebook.changed, NoteSender.instance]);

  static final _answering = <String>{}; // lo que se acaba de tocar: lo dice quien lo tocó
  static final _told = <String>{};

  /// Lo que espera sobre ese turno (o, al cerrar "Ya no vaya", sobre ese envío).
  static Note? waiting(CoverNotice what, String ref) {
    final me = supabase.auth.currentUser?.id, book = Notebook.current;
    if (me == null || book == null) return null;
    return book.pendingOf(me).where((n) => n.kind == what.kind && !n.damaged && (n.data['p_shift'] ?? n.data['p_event']) == ref).firstOrNull;
  }

  /// Lo guarda y espera su respuesta, o a saber que por ahora no sale. Vacío: el teléfono está lleno, y ya se le dijo.
  static Future<CoverSaid?> say(BuildContext context, CoverNotice what, Map<String, dynamic> data, {String? id, String? site, Attached? attached}) async {
    final me = supabase.auth.currentUser?.id;
    if (me == null) throw StateError('sin sesión');
    id ??= newId();
    _answering.add(id);
    try {
      final book = await Notebook.open();
      if (!context.mounted) return null;
      final n = await saving(context, () => book.add(person: me, kind: what.kind, id: id, site: site, label: noteKindName(what.kind), data: data, attached: attached));
      if (n == null) return null;
      final state = await NoteSender.instance.settled(id);
      final end = book.endOf(id);
      await book.dismiss((n) => n.id == id);
      return (id: id, state: state, result: end?.result, message: _message(end));
    } finally {
      _answering.remove(id);
    }
  }

  static String? _message(NoteEnd? e) => switch (e?.result) {
        {'message': final String m} => m,
        _ => reasonOf(e).isEmpty ? null : reasonOf(e),
      };

  /// Le dice a la persona lo que se contestó después, y lo que se dañó en el teléfono. [phone]: a quién llama; [onArrive]: el botón
  /// "Llegué" del envío que tiene abierto.
  static Future<void> tellAll(BuildContext context, {String? phone, void Function(String phone)? onCall, VoidCallback? onArrive}) async {
    final me = supabase.auth.currentUser?.id, book = Notebook.current;
    if (me == null || book == null) return;
    final news = [...book.pendingOf(me).where((n) => n.damaged), ...book.answeredOf(me)].where((n) => n.cover && !_answering.contains(n.id)).toList();
    for (final n in news) {
      if (!context.mounted) return;
      if (_told.add(n.id)) await _tell(context, n, phone: phone, onCall: onCall, onArrive: onArrive);
      if (n.end != null) await book.dismiss((o) => o.id == n.id);
    }
  }

  static Future<void> _tell(BuildContext context, Note n, {String? phone, void Function(String phone)? onCall, VoidCallback? onArrive}) async {
    if (n.damaged) {
      final (String, String)? text = switch (n.kind) {
        'cover_arrive' => (
            'Su llegada no quedó guardada',
            'Su llegada de las ${timeOf(n.at)} no quedó guardada: se dañó en este teléfono. Si sigue en el sitio, toque «Llegué» otra vez. Si no, llame a quien lo mandó.'
          ),
        'cover_cant' => (
            'Su aviso no quedó guardado',
            'No quedó guardado que no puede llegar: se dañó en este teléfono. Quien lo mandó todavía lo espera. Tóquelo otra vez o llámelo.'
          ),
        'cover_delay' => (
            'Su aviso no quedó guardado',
            'No quedó guardado que se atrasa: se dañó en este teléfono. Quien lo mandó todavía lo espera. Tóquelo otra vez o llámelo.'
          ),
        'cover_photo' => ('Se dañó la foto de su llegada', 'Su llegada se envía aparte. No tiene que hacer nada.'),
        _ => null, // la tarjeta "Ya no vaya" vuelve a salir y se cierra otra vez
      };
      if (text == null) return;
      final actions = <(String, VoidCallback)>[
        if (n.kind == 'cover_arrive' && onArrive != null) ('Llegué', onArrive),
        if (n.kind != 'cover_photo' && phone != null && onCall != null) ('Llamar', () => onCall(phone)),
      ];
      final i = await tell(context, text.$1, text.$2, actions: [for (final a in actions) a.$1]);
      if (i != null) actions[i].$2();
      return;
    }
    if (n.kind == 'cover_photo') {
      // Si la llegada no entró, ella ya dijo lo suyo.
      if (n.end!.answer != NoteAnswer.refused || const {NoteAnswer.refused, NoteAnswer.review}.contains(Notebook.current?.endOf(n.after ?? '')?.answer)) return;
      await tell(context, 'La foto de su llegada no quedó guardada', reasonOf(n.end));
      return;
    }
    final what = CoverNotice.values.firstWhere((c) => c.kind == n.kind), said = _message(n.end);
    if (what == CoverNotice.arrive) {
      learnQr(n.site, n.end?.result);
      return arrivalNotCounted(context, n.end!.answer, said);
    }
    await tell(
        context,
        switch (n.end!.answer) {
          NoteAnswer.applied => 'Su aviso ya salió',
          NoteAnswer.review => '${what.label} quedó por revisar',
          _ => '${what.label} no se registró',
        },
        said ?? 'El servidor no lo aceptó.');
  }

  /// El servidor pide escanear el QR de la entrada: se recuerda cuál es.
  static bool learnQr(String? siteId, Object? result) {
    if (result is! Map || result['need_qr'] != true) return false;
    if (siteId != null && result['h'] != null) EntryQr.know(siteId, '${result['h']}');
    return true;
  }

  /// La llegada no cuenta: por qué y qué hacer.
  static Future<void> arrivalNotCounted(BuildContext context, NoteAnswer answer, String? message) => tell(
      context,
      switch (answer) {
        NoteAnswer.applied => 'Su llegada no cuenta como cobertura',
        NoteAnswer.review => 'Su llegada quedó por revisar',
        _ => 'La llegada no quedó marcada',
      },
      message ?? 'No se pudo marcar la llegada.');
}
