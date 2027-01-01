import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import '../../supabase.dart';
import '../../util/clock.dart';

import 'guard_faults_page.dart';
import 'guard_session.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

/// Conversación de una alerta, para el guarda: letra grande, burbujas por persona y respuestas
/// rápidas de un toque. Sin señal, lo que escribe queda en cola y sale solo.
class GuardAlertChatPage extends StatefulWidget {
  const GuardAlertChatPage({super.key, required this.session, required this.thread});
  final GuardSession session;
  final Map<String, dynamic> thread;

  @override
  State<GuardAlertChatPage> createState() => _GuardAlertChatPageState();
}

const _roleNames = {
  'supervisor': 'Supervisor',
  'staff': 'Supervisor',
  'admin': 'Administración',
  'monitor': 'Monitoreo',
  'guard': 'Yo',
  'system': 'Sistema',
};

const _roleColors = {
  'supervisor': Color(0xFF1555A8),
  'staff': Color(0xFF1555A8),
  'admin': Color(0xFF6A1B9A),
  'monitor': Color(0xFF00695C),
  'guard': Color(0xFF8A5A00),
  'system': Color(0xFF455A64),
};

class _GuardAlertChatPageState extends State<GuardAlertChatPage> with WidgetsBindingObserver {
  final _text = TextEditingController();
  late List<Map<String, dynamic>> _msgs;
  bool _sending = false;
  RealtimeChannel? _channel;
  Timer? _poll;
  bool _reloading = false;

  String get _alertId => widget.thread['alert_id'] as String;
  late Map<String, dynamic> _thread = widget.thread;
  // Se vuelve a leer en cada recarga: si el supervisor cierra el caso con el chat abierto, se nota aquí.
  bool get _closed => GuardSession.isThreadClosed(_thread);

  @override
  void initState() {
    super.initState();
    _msgs = [for (final m in (widget.thread['messages'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
    widget.session.markThreadRead(_alertId);
    // Mensajes nuevos de ESTE caso: en vivo mientras el chat está abierto, al volver a la app, y cada 30 s de respaldo.
    WidgetsBinding.instance.addObserver(this);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _reload());
    try {
      _channel = supabase
          .channel('guard-chat-${DateTime.now().microsecondsSinceEpoch}')
          .onPostgresChanges(
              event: PostgresChangeEvent.insert,
              schema: 'public',
              table: 'alert_messages',
              filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'alert_id', value: _alertId),
              callback: (_) => _reload())
          .subscribe();
    } catch (_) {
      // Sin conexión en vivo, la recarga cada 30 s lo cubre.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _reload();
  }

  /// Baja las conversaciones y junta los mensajes nuevos; lo que el guarda escribió y aún no llegó al servidor se conserva.
  Future<void> _reload() async {
    if (_reloading || !mounted) return;
    _reloading = true;
    try {
      await widget.session.refreshThreads();
      if (!mounted) return;
      final fresh = widget.session.alertThreads.where((t) => t['alert_id'] == _alertId);
      if (fresh.isEmpty) return;
      _thread = fresh.first;
      final server = [for (final m in (fresh.first['messages'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
      final serverGuardBodies = {for (final m in server) if (m['role'] == 'guard') m['body']};
      final pending = [
        for (final m in _msgs)
          if (m['role'] == 'guard' && m['local'] == true && !serverGuardBodies.contains(m['body'])) m
      ];
      final grew = server.length > _msgs.where((m) => m['local'] != true).length;
      setState(() => _msgs = [...server, ...pending]);
      if (grew) unawaited(widget.session.markThreadRead(_alertId));
    } finally {
      _reloading = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(String body) async {
    final t = body.trim();
    if (t.isEmpty || _sending) return;
    setState(() => _sending = true);
    final s = widget.session;
    final id = newId();
    final n = await saving(context,
        () => s.note(id: id, kind: 'alert_reply', label: 'Respuesta al supervisor', data: {'p_id': id, 'p_alert_id': _alertId, 'p_body': t}));
    if (!mounted) return;
    if (n == null) return setState(() => _sending = false);
    setState(() {
      _msgs.add({'role': 'guard', 'name': null, 'kind': 'guard_reply', 'body': t, 'at': DateTime.now().toUtc().toIso8601String(), 'local': true});
      _text.clear();
    });
    final state = await s.sent(n);
    await s.refresh();
    if (!mounted) return;
    setState(() => _sending = false);
    if (state == NoteState.refused || state == NoteState.review) return showSent(context, s.store.book, n, state, title: '');
    // El supervisor ya había cerrado el caso: el mensaje SÍ quedó guardado y se le avisó, pero el guarda debe saberlo.
    final res = s.store.book.endOf(id)?.result;
    if (res is Map && res['closed'] == true) {
      await _reload();
      if (!mounted) return;
      await showDone(context,
          title: 'Este caso ya estaba cerrado',
          sub: 'Su mensaje quedó guardado en el caso y se avisó a su supervisor. '
              'Si pasa algo nuevo, repórtelo desde Inicio o use el botón de pánico.',
          color: gOrange,
          icon: Icons.info_rounded);
    }
  }

  /// Hora del mensaje; si no es de hoy, con su fecha ("15/12 9:10 PM"): un mensaje viejo no debe parecer de hoy.
  String _time(String? iso) {
    final d = DateTime.tryParse(iso ?? '');
    return d == null ? '' : fmtWhen(d.toLocal());
  }

  Widget _bubble(Map<String, dynamic> m, bool last) {
    final role = (m['role'] as String?) ?? 'staff';
    final mine = role == 'guard';
    final color = _roleColors[role] ?? gBlue;
    if (m['kind'] == 'resolved') {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFC8E6C9), borderRadius: BorderRadius.circular(16)),
        child: Text('${m['body']}\n${_roleNames[role] ?? ''}${m['name'] != null ? ' · ${m['name']}' : ''} · ${_time(m['at'] as String?)}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gGreen)),
      );
    }
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.85),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFFFFF3E0) : const Color(0xFFE3F2FD),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color, width: last ? 3 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_roleNames[role] ?? ''}${!mine && m['name'] != null ? ' · ${m['name']}' : ''}',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 4),
          Text(m['body'] as String? ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(_time(m['at'] as String?), style: const TextStyle(fontSize: 14, color: gSoft)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GuardPage(
      title: 'Mi supervisor',
      children: [
        Text(_thread['title'] as String? ?? 'Alerta', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        if (_thread['site'] != null)
          Text(_thread['site'] as String, style: const TextStyle(fontSize: 17, color: gSoft)),
        const SizedBox(height: 10),
        for (var i = 0; i < _msgs.length; i++) _bubble(_msgs[i], i == _msgs.length - 1),
        if (_closed)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Este caso ya está cerrado.', style: TextStyle(fontSize: 18, color: gSoft)),
          ),
        if (_thread['case_outcome'] == 'fault')
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: gRed, minimumSize: const Size(0, 58)),
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => GuardFaultsPage(session: widget.session))),
              icon: const Icon(Icons.gavel_rounded),
              label: const Text('Se registró una falta. Ver y dar mi versión', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ),
      ],
      bottom: _closed
          ? null
          : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Wrap(spacing: 8, runSpacing: 6, children: [
                for (final q in const ['Todo en orden', 'Ya voy', 'Necesito ayuda'])
                  ActionChip(
                    label: Text(q, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    onPressed: _sending ? null : () => _send(q),
                  ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 600,
                    buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                    style: const TextStyle(fontSize: 19),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(hintText: 'Escriba su respuesta'),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: gGreen, minimumSize: const Size(60, 60)),
                  onPressed: _sending ? null : () => _send(_text.text),
                  icon: const Icon(Icons.send_rounded, size: 28),
                ),
              ]),
            ]),
    );
  }
}

/// Historial discreto de casos cerrados.
class GuardClosedCasesPage extends StatelessWidget {
  const GuardClosedCasesPage({super.key, required this.session});
  final GuardSession session;

  static String _caseLine(Map<String, dynamic> t) {
    final no = t['case_no'];
    final at = DateTime.tryParse('${t['created_at'] ?? t['resolved_at'] ?? ''}')?.toLocal();
    return [
      if (no != null) 'Caso $no',
      if (at != null) fmtDayTime(at),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final list = session.closedThreads;
    return GuardPage(
      title: 'Casos anteriores',
      showPanic: false,
      children: [
        if (list.isEmpty) const Text('No hay casos cerrados.', style: TextStyle(fontSize: 19, color: gSoft)),
        for (final t in list)
          GuardCard(
            child: InkWell(
              onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => GuardAlertChatPage(session: session, thread: t))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // Número de caso y fecha para poder nombrarlo al hablar con el supervisor (#10/M23).
                Text(_caseLine(t), style: const TextStyle(fontSize: 15, color: gSoft, fontWeight: FontWeight.w600)),
                Text(
                  '${t['title'] ?? 'Alerta'}\nResuelto${t['resolved_name'] != null ? ' por ${t['resolved_name']}' : ''}',
                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                ),
              ]),
            ),
          ),
      ],
    );
  }
}
