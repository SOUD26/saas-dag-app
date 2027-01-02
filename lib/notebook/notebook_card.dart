import 'package:flutter/material.dart';

import '../screens/guard/guard_store.dart';
import '../screens/guard/guard_ui.dart';
import 'note_sender.dart';
import 'note_ui.dart';
import 'notebook.dart';

/// Cómo va lo que esta persona ha guardado, arriba de su inicio: lo que falta por subir, lo que quedó por revisar y lo que no se aceptó.
/// Lo usan el guarda y la garita. Lo que dijo quien va a cubrir no sale aquí: se le contesta en ventanas.
class NotebookCard extends StatelessWidget {
  const NotebookCard({super.key, required this.store, required this.online, this.known = true, this.gate = false, this.onCall});
  final GuardStore store;
  final bool online;

  /// Ya se supo si hay señal.
  final bool known;
  final bool gate;

  /// Llama a su supervisor. Vacío: no hay a quién.
  final VoidCallback? onCall;

  static String _n(int n, String one, String many) => n == 1 ? '1 $one' : '$n $many';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([Notebook.changed, NoteSender.instance]),
        builder: (context, _) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _rows(context)),
      );

  List<Widget> _rows(BuildContext context) {
    final book = store.book, sender = NoteSender.instance;
    final pending = [for (final n in book.pendingOf(store.person)) if (!n.cover) n];
    final answered = [for (final n in book.answeredOf(store.person)) if (!n.cover && !n.read) n];
    final broken = [...pending, ...answered].where((n) => n.damaged).toList();
    final start = answered.where((n) => n.kind == 'verification' && n.end!.answer == NoteAnswer.review).lastOrNull;
    final review = [for (final n in answered) if (!n.damaged && n.end!.answer == NoteAnswer.review && n.kind != 'verification') n];
    final refused = [for (final n in answered) if (!n.damaged && n.end!.answer == NoteAnswer.refused) n];
    final panicsRefused = gate ? const <GuardOp>[] : store.refusedPanics;
    final whole = [for (final n in pending) if (!n.damaged && !n.silent) n];
    final failing = [for (final n in whole) if (n.failing != null) n];
    final left = whole.length - failing.length + (gate ? 0 : store.panics.length);
    final no = refused.length + panicsRefused.length;

    final out = <Widget>[
      if (sender.stuckOld > 0)
        _card(gRed, Icons.sd_card_alert_rounded,
            'Hay ${_n(sender.stuckOld, 'registro guardado que no puede salir', 'registros guardados que no pueden salir')}: el teléfono está lleno. '
            'Borre fotos o videos. ${sender.stuckOld == 1 ? 'No se ha perdido.' : 'No se han perdido.'}',
            onTap: sender.tryNow),
      if (book.unwrittenOf(store.person).length case final k when k > 0)
        _card(gRed, Icons.sd_card_alert_rounded,
            '${_n(k, 'registro ya llegó', 'registros ya llegaron')} al sistema, pero en este teléfono no cabe la respuesta. '
            'Borre fotos o videos. ${k == 1 ? 'No se ha perdido.' : 'No se han perdido.'}',
            onTap: sender.tryNow),
      if (start != null)
        _card(
          gOrange,
          Icons.fact_check_rounded,
          'Su inicio de las ${hhmm(start.at)} ya está guardado en el sistema, pero no cuenta todavía: ${_why(start)} '
          'Llame a su supervisor para que lo revise.',
          buttons: [
            if (onCall != null) FilledButton(style: _small, onPressed: onCall, child: const Text('Llamar')),
            OutlinedButton(style: _small, onPressed: () => book.read([start]), child: const Text('Entendido')),
          ],
        ),
      for (final n in broken)
        _card(
          n.kind == 'evidence' ? gAmber : gRed,
          Icons.report_problem_rounded,
          _brokenText(n, [...pending, ...answered]),
          buttons: [
            if (n.kind == 'no_entry' && onCall != null) FilledButton(style: _small, onPressed: onCall, child: const Text('Llamar')),
            if (n.end != null) OutlinedButton(style: _small, onPressed: () => book.read([n]), child: const Text('Entendido')),
          ],
        ),
      if (no > 0)
        _card(gRed, Icons.error_rounded, '${_n(no, 'registro no se aceptó', 'registros no se aceptaron')}. Toque para ver cuál y por qué.',
            onTap: () => _list(context, 'No se aceptaron', [
                  for (final o in panicsRefused) '${dayHhmm(o.at)} · ${o.label}\n${o.error ?? ''}\n${o.reported ? 'Su supervisor ya tiene el aviso.' : 'Llame a su supervisor.'}',
                  for (final n in refused) '${dayHhmm(n.at)} · ${n.label}\n${[reasonOf(n.end), whoKnows(n.end, gate: gate)].where((t) => t.isNotEmpty).join('\n')}',
                ], () async {
                  await book.read(refused);
                  await store.clearRefusedPanics();
                  Notebook.changed.value++;
                })),
      if (review.isNotEmpty)
        _card(
            gOrange,
            Icons.fact_check_rounded,
            '${_n(review.length, 'registro ya está en el sistema y lo va a revisar', 'registros ya están en el sistema y los va a revisar')} '
            '${gate ? 'la administración' : 'su supervisor'}. Toque para ver ${review.length == 1 ? 'cuál' : 'cuáles'}.',
            onTap: () => _list(context, 'Por revisar', [for (final n in review) '${dayHhmm(n.at)} · ${n.label}\n${reasonOf(n.end)}'.trim()], () => book.read(review))),
      if (failing.isNotEmpty) _failing(failing),
      if (left > 0) _left(left, sender),
    ];
    if (out.isNotEmpty) return out;
    return [
      _card(gGreen, !known ? Icons.cloud_sync_rounded : (online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded),
          !known ? 'Revisando la conexión…' : (online ? 'Todo enviado' : 'Sin señal · nada pendiente')),
    ];
  }

  static String _why(Note n) {
    final r = reasonOf(n.end);
    return r.isEmpty ? 'falta que lo revisen.' : r[0].toLowerCase() + r.substring(1);
  }

  /// De lo dañado solo queda lo que dice el nombre de su archivo.
  String _brokenText(Note n, List<Note> all) {
    final at = hhmm(n.at);
    if (n.kind == 'evidence') {
      // La ubicación lleva la misma hora que su registro.
      final of = all.where((o) => o.at == n.at && o.kind != 'evidence').firstOrNull;
      final what = of == null ? 'un registro' : 'un registro: ${noteKindName(of.kind)}';
      return 'Se dañó la ubicación de $what, $at. El registro se envía aparte. No tiene que hacer nada.';
    }
    if (n.kind == 'no_entry') {
      return 'No se pudo avisar que usted llegó a las $at: se dañó en este teléfono. Llame a su supervisor y dígale que ya está en el sitio.';
    }
    final what = '${noteKindName(n.kind)}, $at';
    if (gate) return 'Un registro se dañó en este aparato y no se pudo enviar: $what. Anótelo otra vez y avise a la administración.';
    final end = n.end;
    return end == null
        ? 'Un registro se dañó en este teléfono: $what. Si lo recuerda, anótelo otra vez. Se le avisa a su supervisor cuando haya señal.'
        : 'Un registro se dañó en este teléfono y no se pudo enviar: $what. '
            '${end.told ? 'Su supervisor ya tiene el aviso.' : 'Llame a su supervisor para contarle.'} Si lo recuerda, anótelo otra vez.';
  }

  Widget _failing(List<Note> l) {
    final told = l.every((n) => n.failing!.told);
    return _card(
        told ? gRed : gAmber,
        Icons.sync_problem_rounded,
        '${_n(l.length, 'registro no se ha podido guardar', 'registros no se han podido guardar')}. '
        'Es una falla del sistema, no de su señal. Se sigue intentando solo. '
        '${gate ? 'Si sigue así 10 minutos, avise a la administración.' : told ? 'Su supervisor ya fue avisado.' : 'Si sigue así 10 minutos, se le avisa a su supervisor.'}',
        onTap: NoteSender.instance.tryNow);
  }

  Widget _left(int n, NoteSender sender) {
    final saved = _n(n, 'guardado, sin enviar', 'guardados, sin enviar'), goes = n == 1 ? 'Se envía solo' : 'Se envían solos';
    return switch (sender.trouble) {
      SendTrouble.noAnswer => _card(gAmber, Icons.cloud_off_rounded, '$saved. El sistema no contesta. Se vuelve a intentar solo.',
          buttons: [OutlinedButton(style: _small, onPressed: sender.sending ? null : sender.tryNow, child: const Text('Intentar ahora'))]),
      SendTrouble.none when online => _card(gAmber, Icons.cloud_sync_rounded, 'Enviando ${_n(n, 'guardado', 'guardados')}.', onTap: sender.tryNow),
      _ => _card(gAmber, Icons.cloud_off_rounded, '$saved. $goes cuando haya señal.', onTap: sender.tryNow),
    };
  }

  static final _small = FilledButton.styleFrom(minimumSize: const Size(0, 48));

  Widget _card(Color color, IconData icon, String text, {VoidCallback? onTap, List<Widget> buttons = const []}) => GuardCard(
        color: color == gRed
            ? const Color(0xFFFDECEA)
            : color == gGreen
                ? const Color(0xFFE8F5E9)
                : const Color(0xFFFFF4E5),
        border: color,
        child: InkWell(
          onTap: onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: color, size: 30),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: color))),
            ]),
            if (buttons.isNotEmpty) ...[const SizedBox(height: 10), Wrap(spacing: 10, runSpacing: 8, children: buttons)],
          ]),
        ),
      );

  Future<void> _list(BuildContext context, String title, List<String> lines, Future<void> Function() read) => showDialog<void>(
        context: context,
        builder: (ctx) => guardFrame(
          ctx,
          AlertDialog(
            title: Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
            content: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(l, style: const TextStyle(fontSize: 17))),
              ]),
            ),
            actions: [
              TextButton(
                onPressed: () async {
                  await read();
                  if (ctx.mounted) Navigator.of(ctx).pop();
                },
                child: const Text('Ya lo leí, quitar', style: TextStyle(fontSize: 17)),
              ),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar', style: TextStyle(fontSize: 17))),
            ],
          ),
        ),
      );
}
