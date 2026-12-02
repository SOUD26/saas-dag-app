import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../alerts/alert_live.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast, kOk;
import 'site_data.dart' show kOrange;

/// Conversación de una alerta de un guarda, como un chat. La misma pantalla la usan el supervisor,
/// la administración y monitoreo (y es el mismo modelo que ve el guarda): burbujas grandes por
/// persona con su rol, los mensajes nuevos marcados, escribir abajo con respuestas rápidas y
/// "Marcar resuelta".

class _Role {
  const _Role(this.label, this.color, this.bg);
  final String label;
  final Color color;
  final Color bg;
}

const _roles = {
  'supervisor': _Role('Supervisor', Color(0xFF1555A8), Color(0xFFE3F2FD)),
  'staff': _Role('Supervisión', Color(0xFF1555A8), Color(0xFFE3F2FD)),
  'admin': _Role('Administración', Color(0xFF6A1B9A), Color(0xFFF3E5F5)),
  'monitor': _Role('Monitoreo', Color(0xFF00695C), Color(0xFFE0F2F1)),
  'guard': _Role('Guarda', Color(0xFF8A5A00), Color(0xFFFFF3E0)),
  'system': _Role('Sistema', Color(0xFF455A64), Color(0xFFECEFF1)),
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

/// Una burbuja del chat. [isNew] = mensaje que la persona aún no había leído; [mine] = lo escribió ella.
Widget alertChatBubble(BuildContext context, Map<String, dynamic> m,
    {required bool last, required bool isNew, required bool mine}) {
  final role = (m['author_role'] as String?) ?? 'staff';
  final info = _roles[role] ?? _roles['staff']!;
  final label = mine ? 'Yo · ${info.label}' : '${info.label}${m['author_name'] != null ? ' · ${m['author_name']}' : ''}';
  if (m['kind'] == 'resolved') {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFC8E6C9),
        borderRadius: BorderRadius.circular(16),
        border: last ? Border.all(color: kOk, width: 3) : null,
      ),
      child: Row(children: [
        const Icon(Icons.check_circle_rounded, color: kOk, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${m['body']}\n$label · ${chatTime(m['created_at'] as String?)}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
      ]),
    );
  }
  return Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.85),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: info.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: info.color, width: (last || isNew) ? 3 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(label, style: TextStyle(color: info.color, fontWeight: FontWeight.w800, fontSize: 14)),
          ),
          if (isNew) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
              child: const Text('NUEVO',
                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900)),
            ),
          ],
        ]),
        const SizedBox(height: 4),
        Text(m['body'] as String? ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(chatTime(m['created_at'] as String?), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      ]),
    ),
  );
}

Widget alertStatusPill(Map<String, dynamic>? alert, List<Map<String, dynamic>> msgs) {
  final resolved = alert?['resolved_at'] != null;
  final attended = msgs.any((m) => m['author_role'] != 'guard');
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

/// Abre la conversación completa de una alerta (pantalla propia, con el teclado abajo).
Future<void> openAlertChat(BuildContext context, String alertId, {String? title, String? site, VoidCallback? onChanged}) {
  return Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => AlertChatPage(alertId: alertId, title: title, site: site, onChanged: onChanged),
  ));
}

/// Vista corta (solo lectura) de la conversación, para el historial y la hoja del administrador.
/// Con [canAct] muestra el botón que abre la conversación completa para responder.
class AlertChat extends StatefulWidget {
  const AlertChat({super.key, required this.alertId, this.canAct = false, this.onChanged, this.title, this.site});
  final String alertId;
  final bool canAct;
  final VoidCallback? onChanged;
  final String? title;
  final String? site;

  @override
  State<AlertChat> createState() => _AlertChatState();
}

class _AlertChatState extends State<AlertChat> {
  Map<String, dynamic>? _alert;
  List<Map<String, dynamic>> _msgs = [];
  bool _loaded = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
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
          .select('author_id, author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at', ascending: true);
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

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Text('No se pudo cargar la conversación. Revisa tu conexión.', style: TextStyle(color: AppColors.muted));
    }
    if (!_loaded) {
      return const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final me = supabase.auth.currentUser?.id;
    final resolved = _alert?['resolved_at'] != null;
    final unread = AlertLive.instance.unreadOf(widget.alertId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.forum_rounded, color: AppColors.navy, size: 20),
          const SizedBox(width: 6),
          const Expanded(child: Text('Conversación', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          alertStatusPill(_alert, _msgs),
        ]),
        const SizedBox(height: 8),
        if (_msgs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Todavía nadie ha respondido esta alerta.', style: TextStyle(color: AppColors.muted)),
          ),
        for (var i = 0; i < _msgs.length; i++)
          alertChatBubble(context, _msgs[i],
              last: i == _msgs.length - 1, isNew: false, mine: me != null && _msgs[i]['author_id'] == me),
        if (widget.canAct && _alert?['guard_id'] != null) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                minimumSize: const Size(0, 50), backgroundColor: unread > 0 ? AppColors.danger : null),
            onPressed: () async {
              await openAlertChat(context, widget.alertId, title: widget.title, site: widget.site, onChanged: widget.onChanged);
              if (mounted) _load();
            },
            icon: Icon(resolved ? Icons.forum_rounded : Icons.reply_rounded),
            label: Text(unread > 0
                ? 'Abrir y responder ($unread nuevo${unread == 1 ? '' : 's'})'
                : (resolved ? 'Abrir conversación' : 'Responder')),
          ),
        ],
      ],
    );
  }
}

/// Pantalla completa de la conversación: se actualiza sola cuando llega un mensaje.
class AlertChatPage extends StatefulWidget {
  const AlertChatPage({super.key, required this.alertId, this.title, this.site, this.onChanged});
  final String alertId;
  final String? title;
  final String? site;
  final VoidCallback? onChanged;

  @override
  State<AlertChatPage> createState() => _AlertChatPageState();
}

class _AlertChatPageState extends State<AlertChatPage> {
  Map<String, dynamic>? _alert;
  List<Map<String, dynamic>> _msgs = [];
  bool _loaded = false;
  bool _failed = false;
  bool _busy = false;
  DateTime? _cut; // lo leído antes de abrir: lo posterior de otros se marca NUEVO
  bool _cutSet = false;
  RealtimeChannel? _channel;
  Timer? _poll;
  final _text = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _load());
    try {
      _channel = supabase
          .channel('alert-chat-${widget.alertId}-${DateTime.now().microsecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'alert_messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'alert_id', value: widget.alertId),
            callback: (_) => _load(),
          )
          .subscribe();
    } catch (_) {
      // El sondeo cada 10 segundos lo cubre.
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final me = supabase.auth.currentUser?.id;
      if (!_cutSet && me != null) {
        final r = await supabase
            .from('alert_staff_reads')
            .select('read_at')
            .eq('alert_id', widget.alertId)
            .eq('user_id', me)
            .maybeSingle();
        _cut = DateTime.tryParse((r?['read_at'] as String?) ?? '');
        _cutSet = true;
      }
      final a = await supabase
          .from('alerts')
          .select('id, title, guard_id, resolved_at, resolved_name, resolved_note, sites(name)')
          .eq('id', widget.alertId)
          .maybeSingle();
      final rows = await supabase
          .from('alert_messages')
          .select('author_id, author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at', ascending: true);
      if (!mounted) return;
      final grew = rows.length != _msgs.length;
      setState(() {
        _alert = a == null ? null : Map<String, dynamic>.from(a);
        _msgs = [for (final r in rows) Map<String, dynamic>.from(r)];
        _loaded = true;
        _failed = false;
      });
      if (grew) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        });
      }
      // La conversación está abierta: queda leída para esta persona.
      try {
        await supabase.rpc('alert_mark_seen', params: {'p_alert_id': widget.alertId});
        AlertLive.instance.refresh();
      } catch (_) {}
    } catch (_) {
      if (mounted && !_loaded) setState(() => _failed = true);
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
    c.dispose();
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

  bool _isNew(Map<String, dynamic> m, String? me) {
    if (m['author_id'] == me) return false;
    final at = DateTime.tryParse((m['created_at'] as String?) ?? '');
    if (at == null) return false;
    return _cut == null || at.isAfter(_cut!);
  }

  @override
  Widget build(BuildContext context) {
    final a = _alert;
    final site = widget.site ?? (a?['sites'] as Map?)?['name'] as String?;
    final title = widget.title ?? (a?['title'] as String?) ?? 'Alerta';
    final resolved = a?['resolved_at'] != null;
    final me = supabase.auth.currentUser?.id;
    Widget body;
    if (_failed) {
      body = const Center(child: Text('No se pudo cargar la conversación. Revisa tu conexión.'));
    } else if (!_loaded) {
      body = const Center(child: CircularProgressIndicator());
    } else {
      final firstNew = _msgs.indexWhere((m) => _isNew(m, me));
      body = ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        children: [
          Row(children: [
            Expanded(
              child: Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
            ),
            alertStatusPill(a, _msgs),
          ]),
          if (site != null) Text(site, style: const TextStyle(fontSize: 15, color: AppColors.muted)),
          const SizedBox(height: 8),
          if (_msgs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('Todavía nadie ha respondido esta alerta.', style: TextStyle(color: AppColors.muted)),
            ),
          for (var i = 0; i < _msgs.length; i++) ...[
            if (i == firstNew)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(child: Divider(color: AppColors.danger)),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('Mensajes nuevos',
                        style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w800, fontSize: 13)),
                  ),
                  Expanded(child: Divider(color: AppColors.danger)),
                ]),
              ),
            alertChatBubble(context, _msgs[i],
                last: i == _msgs.length - 1, isNew: _isNew(_msgs[i], me), mine: me != null && _msgs[i]['author_id'] == me),
          ],
          if (resolved)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Este caso está resuelto. Si el guarda escribe de nuevo, se reabre.',
                  style: TextStyle(color: AppColors.muted)),
            ),
        ],
      );
    }
    final canWrite = _loaded && a?['guard_id'] != null && !resolved;
    return Scaffold(
      appBar: AppBar(title: Text(site ?? 'Conversación')),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: body),
          if (canWrite)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2DED3))),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final e in _quick.entries)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          label: Text(e.value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          onPressed: _busy ? null : () => _respond(e.key),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 300,
                      buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                      style: const TextStyle(fontSize: 17),
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Escribirle al guarda…'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                    onPressed: _busy
                        ? null
                        : () {
                            final t = _text.text.trim();
                            if (t.isNotEmpty) _respond('text', note: t);
                          },
                    icon: const Icon(Icons.send_rounded),
                  ),
                ]),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 46), foregroundColor: kOk, side: const BorderSide(color: kOk)),
                  onPressed: _busy ? null : _resolve,
                  icon: const Icon(Icons.check_circle_rounded),
                  label: const Text('Marcar resuelta'),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}
