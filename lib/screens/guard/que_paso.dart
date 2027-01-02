import 'dart:async';

import 'package:flutter/material.dart';

import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import '../../supabase.dart';
import 'guard_session.dart';
import 'guard_ui.dart';

/// "¿Qué pasó?": el teléfono volvió después de un corte y el guarda dice por qué.
/// Qué cortes se preguntan lo decide el servidor (`guard_return_pending`); aquí solo se muestra y se contesta.
/// La respuesta va por la cola del guarda (sin señal se manda después) y el servidor la guarda una sola vez.
class ReturnQuestionBanner extends StatefulWidget {
  const ReturnQuestionBanner({super.key, required this.session});
  final GuardSession session;

  @override
  State<ReturnQuestionBanner> createState() => _ReturnQuestionBannerState();
}

class _ReturnQuestionBannerState extends State<ReturnQuestionBanner> with WidgetsBindingObserver {
  /// Preguntas que ya se abrieron solas: si el guarda se salió, queda la franja y no se le vuelve a encimar.
  static final _opened = <String>{};

  List<Map<String, dynamic>> _items = [];
  Timer? _timer;
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    // Con la aplicación abierta: la pregunta puede nacer unos minutos después de volver la señal.
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      final st = WidgetsBinding.instance.lifecycleState;
      if (st == null || st == AppLifecycleState.resumed) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    List<Map<String, dynamic>> rows;
    try {
      final r = await supabase.rpc('guard_return_pending');
      rows = [for (final x in (r as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return; // sin señal: se queda lo que ya estaba a la vista y se vuelve a preguntar en la próxima vuelta
    }
    if (!mounted) return;
    setState(() => _items = rows);
    final next = _pending;
    if (next.isNotEmpty && !_opened.contains(next.first['alert_id'])) unawaited(_ask(next.first));
  }

  /// Sin las que ya contestó y esperan señal en la cola.
  List<Map<String, dynamic>> get _pending {
    final sent = {for (final n in widget.session.store.pendingNotes) if (n.kind == 'return_answer') n.data['p_alert']};
    return [for (final x in _items) if (!sent.contains(x['alert_id'])) x];
  }

  Future<void> _ask(Map<String, dynamic> item) async {
    // Nunca encima de un ingreso, una ronda u otra pantalla en curso.
    if (_showing || ModalRoute.of(context)?.isCurrent != true) return;
    _showing = true;
    _opened.add(item['alert_id'] as String);
    try {
      final a = await Navigator.of(context)
          .push<ReturnAnswer>(MaterialPageRoute(builder: (_) => ReturnQuestionPage(span: (item['span'] as String?) ?? '')));
      if (a == null || !mounted) return;
      final s = widget.session;
      final now = DateTime.now();
      final n = await saving(
          context,
          () => s.note(
              kind: 'return_answer',
              label: 'Respuesta a "¿Qué pasó?"',
              at: now,
              data: {'p_alert': item['alert_id'], 'p_reason': a.reason, 'p_note': a.note}));
      if (n == null) return;
      if (mounted) setState(() {});
      final state = await s.sent(n);
      await _load();
      if (mounted && (state == NoteState.refused || state == NoteState.review)) await showSent(context, s.store.book, n, state, title: '');
    } finally {
      _showing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _pending;
    if (p.isEmpty) return const SizedBox.shrink();
    return GuardAlertBanner(
      level: GuardAlertLevel.orange,
      icon: Icons.help_rounded,
      title: '¿Qué pasó con el teléfono?',
      sub: 'Estuvo ${p.first['span'] ?? 'sin señal'}. Toque para contestar.',
      onTap: () => _ask(p.first),
    );
  }
}

class ReturnAnswer {
  const ReturnAnswer(this.reason, [this.note]);
  final String reason; // apagado | sin_bateria | sin_cobertura | otro
  final String? note;
}

/// Cuatro respuestas de un toque; "Otro motivo" pide escribirlo.
class ReturnQuestionPage extends StatefulWidget {
  const ReturnQuestionPage({super.key, required this.span});
  final String span;

  @override
  State<ReturnQuestionPage> createState() => _ReturnQuestionPageState();
}

class _ReturnQuestionPageState extends State<ReturnQuestionPage> {
  final _note = TextEditingController();
  bool _other = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Widget _option(IconData icon, String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: GuardButton(icon: icon, label: label, color: gNavy, onTap: onTap),
      );

  void _answer(String reason, [String? note]) => Navigator.of(context).pop(ReturnAnswer(reason, note));

  @override
  Widget build(BuildContext context) {
    final note = _note.text.trim();
    return GuardPage(
      title: '¿Qué pasó?',
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 14),
          child: Text(
              'El teléfono estuvo ${widget.span.isEmpty ? 'sin señal' : widget.span}. Díganos por qué para que no quede como pendiente.',
              style: const TextStyle(fontSize: 18, height: 1.35)),
        ),
        _option(Icons.power_settings_new_rounded, 'Se apagó', () => _answer('apagado')),
        _option(Icons.battery_alert_rounded, 'Se quedó sin batería', () => _answer('sin_bateria')),
        _option(Icons.signal_cellular_off_rounded, 'No había señal', () => _answer('sin_cobertura')),
        if (!_other)
          _option(Icons.edit_rounded, 'Otro motivo', () => setState(() => _other = true))
        else ...[
          TextField(
            controller: _note,
            autofocus: true,
            minLines: 2,
            maxLines: 4,
            maxLength: 300,
            style: const TextStyle(fontSize: 19),
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'Escriba qué pasó'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          GuardMainButton(label: 'Enviar', onTap: note.length < 3 ? null : () => _answer('otro', note)),
          if (note.length < 3)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Escriba el motivo para poder enviar.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: gSoft)),
            ),
        ],
      ],
    );
  }
}
