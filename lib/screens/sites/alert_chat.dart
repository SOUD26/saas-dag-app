import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast, kOk;
import 'site_data.dart' show kOrange;

/// Conversación de una alerta de un guarda, como un chat: burbujas por persona (guarda, supervisor,
/// administración, monitoreo) con hora, el último mensaje destacado y el estado arriba.
/// Con [canAct] el supervisor, la administración y la central escriben, usan respuestas rápidas y
/// marcan "resuelta". Sin [canAct] solo se lee (historial).
class AlertChat extends StatefulWidget {
  const AlertChat({super.key, required this.alertId, this.canAct = false, this.onChanged});
  final String alertId;
  final bool canAct;
  final VoidCallback? onChanged;

  @override
  State<AlertChat> createState() => _AlertChatState();
}

class _Role {
  const _Role(this.label, this.color, this.bg);
  final String label;
  final Color color;
  final Color bg;
}

const _roles = {
  'supervisor': _Role('Supervisor', Color(0xFF1565C0), Color(0xFFE3F2FD)),
  'staff': _Role('Supervisión', Color(0xFF1565C0), Color(0xFFE3F2FD)),
  'admin': _Role('Administración', Color(0xFF6A1B9A), Color(0xFFF3E5F5)),
  'monitor': _Role('Monitoreo', Color(0xFF00695C), Color(0xFFE0F2F1)),
  'guard': _Role('Guarda', Color(0xFFE65100), Color(0xFFFFF3E0)),
};

const _quick = {
  'ack': 'Entendido',
  'on_way': 'Voy en camino',
  'calling': 'Lo llamo ahora',
  'help': 'Envío apoyo',
};

String chatTime(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final t = '${two(d.hour)}:${two(d.minute)}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'hoy $t';
  return '${two(d.day)}/${two(d.month)} $t';
}

class _AlertChatState extends State<AlertChat> {
  Map<String, dynamic>? _alert;
  List<Map<String, dynamic>> _msgs = [];
  bool _loaded = false;
  bool _failed = false;
  bool _busy = false;
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final a = await supabase
          .from('alerts')
          .select('id, title, guard_id, resolved_at, resolved_name, resolved_note')
          .eq('id', widget.alertId)
          .maybeSingle();
      final rows = await supabase
          .from('alert_messages')
          .select('author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at');
      if (!mounted) return;
      setState(() {
        _alert = a == null ? null : Map<String, dynamic>.from(a);
        _msgs = [for (final r in rows) Map<String, dynamic>.from(r)];
        _loaded = true;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _respond(String kind, {String? note}) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('alert_respond', params: {'p_alert_id': widget.alertId, 'p_kind': kind, 'p_note': note});
      _text.clear();
      await _load();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) toast(context, 'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resolve() async {
    final c = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar como resuelta'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'Cómo se resolvió (opcional)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Resuelta')),
        ],
      ),
    );
    if (note == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('alert_resolve', params: {'p_alert_id': widget.alertId, 'p_note': note.isEmpty ? null : note});
      await _load();
      widget.onChanged?.call();
      if (mounted) toast(context, 'Caso resuelto. Queda en la conversación y en la bitácora.');
    } catch (e) {
      if (mounted) toast(context, 'No se guardó: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _status() {
    final a = _alert;
    final resolved = a?['resolved_at'] != null;
    final attended = _msgs.any((m) => m['author_role'] != 'guard');
    final (String, Color) s = resolved
        ? ('Resuelta', kOk)
        : attended
            ? ('En atención', kOrange)
            : ('Sin atender', AppColors.danger);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: s.$2.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
      child: Text(s.$1, style: TextStyle(color: s.$2, fontWeight: FontWeight.w800, fontSize: 13)),
    );
  }

  Widget _bubble(Map<String, dynamic> m, bool last) {
    final role = (m['author_role'] as String?) ?? 'staff';
    final info = _roles[role] ?? _roles['staff']!;
    final mine = role == 'guard';
    if (m['kind'] == 'resolved') {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: const Color(0xFFC8E6C9),
          borderRadius: BorderRadius.circular(12),
          border: last ? Border.all(color: kOk, width: 2) : null,
        ),
        child: Row(children: [
          const Icon(Icons.check_circle_rounded, color: kOk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${m['body']}\n${info.label}${m['author_name'] != null ? ' · ${m['author_name']}' : ''} · ${chatTime(m['created_at'] as String?)}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ]),
      );
    }
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          color: info.bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: info.color.withValues(alpha: last ? 1 : 0.25), width: last ? 2 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '${info.label}${m['author_name'] != null ? ' · ${m['author_name']}' : ''}',
            style: TextStyle(color: info.color, fontWeight: FontWeight.w800, fontSize: 12),
          ),
          const SizedBox(height: 2),
          Text(m['body'] as String? ?? '',
              style: TextStyle(fontSize: 15, fontWeight: last ? FontWeight.w700 : FontWeight.w400)),
          const SizedBox(height: 2),
          Text(chatTime(m['created_at'] as String?), style: const TextStyle(color: AppColors.muted, fontSize: 11)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Text('No se pudo cargar la conversación. Revisa tu conexión.', style: TextStyle(color: AppColors.muted));
    }
    if (!_loaded) {
      return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final a = _alert;
    final hasGuard = a?['guard_id'] != null;
    final resolved = a?['resolved_at'] != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.forum_rounded, color: AppColors.navy, size: 20),
          const SizedBox(width: 6),
          const Expanded(child: Text('Conversación', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          _status(),
        ]),
        const SizedBox(height: 8),
        if (_msgs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Todavía nadie ha respondido esta alerta.', style: TextStyle(color: AppColors.muted)),
          ),
        for (var i = 0; i < _msgs.length; i++) _bubble(_msgs[i], i == _msgs.length - 1),
        if (widget.canAct && hasGuard && !resolved) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final e in _quick.entries)
              ActionChip(label: Text(e.value), onPressed: _busy ? null : () => _respond(e.key)),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 3,
                maxLength: 300,
                buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Escribirle al guarda…'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _busy
                  ? null
                  : () {
                      final t = _text.text.trim();
                      if (t.isNotEmpty) _respond('text', note: t);
                    },
              icon: const Icon(Icons.send_rounded),
            ),
          ]),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: kOk, minimumSize: const Size(0, 46)),
            onPressed: _busy ? null : _resolve,
            icon: const Icon(Icons.check_circle_rounded),
            label: const Text('Marcar resuelta'),
          ),
        ],
      ],
    );
  }
}
