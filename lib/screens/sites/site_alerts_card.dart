import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/breathing.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import 'alert_thread.dart';
import 'site_data.dart' show kOrange;

// Alertas rojas y naranjas de un sitio (o de todos los sitios del usuario).
// - "Por atender": sin respuesta y sin revisar (7 días). Arriba, compactas; al tocar se abren
//   las acciones.
// - "Atendidas": respondidas o cerradas en las últimas 48 h, plegadas.
// Responder NO borra ni cierra la alerta para el administrador: sigue en su bandeja hasta que él
// la revisa. Las alertas de condición (p. ej. "Sitio sin números de emergencia") se cierran solas
// cuando se corrige el problema.

String _hm(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  final t =
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == now.year && d.month == now.month && d.day == now.day)
    return 'hoy $t';
  final y = now.subtract(const Duration(days: 1));
  if (d.year == y.year && d.month == y.month && d.day == y.day)
    return 'ayer $t';
  return '${d.day}/${d.month} $t';
}

const _respLabel = {
  'ack': 'Entendido',
  'calling': 'Lo llamo ahora',
  'help': 'Envío apoyo / aviso a la PNC',
  'on_way': 'Voy en camino',
  'text': 'Mensaje',
};

class SiteAlertsCard extends StatefulWidget {
  /// [siteId] null = todos los sitios que ve el usuario (pantalla del supervisor o monitoreo).
  /// [onOpenSite] abre la ficha del sitio (para alertas que se resuelven ahí, como los números
  /// de emergencia). [onChanged] avisa a la pantalla de arriba que algo se respondió.
  const SiteAlertsCard({
    super.key,
    this.siteId,
    this.title = 'Alertas recientes',
    this.onOpenSite,
    this.onChanged,
  });
  final String? siteId;
  final String title;
  final void Function(String siteId)? onOpenSite;
  final VoidCallback? onChanged;

  @override
  State<SiteAlertsCard> createState() => SiteAlertsCardState();
}

class SiteAlertsCardState extends State<SiteAlertsCard> {
  List<Map<String, dynamic>> _rows = [];
  bool _loaded = false;
  bool _showDone = false;
  bool _showAll =
      false; // por defecto se ven pocas por atender (todas las rojas primero)
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    reload();
  }

  /// Por atender: sin respuesta, solo con un mensaje escrito (preguntar no es resolver),
  /// o con una contestación del guarda más nueva que la última respuesta.
  static bool _pending(Map<String, dynamic> a) {
    if (a['reviewed_at'] != null) return false;
    // Alerta de un guarda: solo "Marcar resuelta" la cierra; las respuestas rápidas la dejan en atención.
    if (a['guard_id'] != null) return a['resolved_at'] == null;
    final kind = a['response_kind'];
    if (kind == null || kind == 'text') return true;
    final reply = DateTime.tryParse(a['guard_reply_at'] as String? ?? '');
    final at = DateTime.tryParse(a['response_at'] as String? ?? '');
    return reply != null && (at == null || reply.isAfter(at));
  }

  /// Alerta sobre una persona (el guarda): se le responde. Sin guarda = condición del sitio.
  static bool _aboutGuard(Map<String, dynamic> a) => a['guard_id'] != null;

  int get pendingCount => _rows.where(_pending).length;

  Future<void> reload() async {
    try {
      var q = supabase
          .from('alerts')
          .select(
              'id, site_id, guard_id, source, severity, title, detail, created_at, response_kind, response_name, '
              'response_note, response_at, guard_reply_at, resolved_at, resolved_name, resolved_note, reviewed_at, review_note, sites(name)')
          .inFilter('severity', ['red', 'orange']).gte(
              'created_at',
              DateTime.now()
                  .toUtc()
                  .subtract(const Duration(days: 7))
                  .toIso8601String());
      if (widget.siteId != null) q = q.eq('site_id', widget.siteId!);
      final rows = await q.order('created_at', ascending: false).limit(80);
      final cut = DateTime.now().subtract(const Duration(hours: 48));
      final list = <Map<String, dynamic>>[
        for (final r in rows)
          if (_pending(r) ||
              (DateTime.tryParse(r['created_at'] as String? ?? '')
                      ?.isAfter(cut) ??
                  false))
            Map<String, dynamic>.from(r),
      ];
      // Rojas primero, luego naranjas; dentro, la más nueva arriba.
      list.sort((a, b) {
        final s = (a['severity'] == 'red' ? 0 : 1)
            .compareTo(b['severity'] == 'red' ? 0 : 1);
        return s != 0
            ? s
            : (b['created_at'] as String).compareTo(a['created_at'] as String);
      });
      if (!mounted) return;
      setState(() {
        _rows = list;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  /// Nota opcional al cerrar el caso. Devuelve null si cancela.
  Future<String?> _askResolveNote() async {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar como resuelta'),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLines: 3,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration:
                const InputDecoration(hintText: 'Cómo se resolvió (opcional)'),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Resuelta')),
        ],
      ),
    );
  }

  Future<void> _resolve(Map<String, dynamic> a, String note) async {
    final id = a['id'] as String;
    setState(() => _busy.add(id));
    try {
      await supabase.rpc('alert_resolve',
          params: {'p_alert_id': id, 'p_note': note.isEmpty ? null : note});
      if (mounted)
        toast(context,
            'Caso resuelto. Queda en la conversación y en la bitácora.');
      await reload();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted)
        toast(context,
            'No se guardó: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<String?> _askText() async {
    final c = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Respuesta para el guarda'),
        content: SizedBox(
          width: 400,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLines: 3,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
                hintText: 'Ej. No salga de la garita, la PNC va en camino'),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Enviar')),
        ],
      ),
    );
  }

  Future<void> _respond(Map<String, dynamic> a, String kind,
      {String? note}) async {
    final id = a['id'] as String;
    setState(() => _busy.add(id));
    try {
      await supabase.rpc('alert_respond',
          params: {'p_alert_id': id, 'p_kind': kind, 'p_note': note});
      if (mounted)
        toast(context,
            _aboutGuard(a) ? 'Se avisó al guarda' : 'Marcada como atendida');
      await reload();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted)
        toast(context,
            'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// Detalle y acciones en una hoja que sube desde abajo: la lista queda corta.
  Future<void> _open(Map<String, dynamic> a) async {
    final red = a['severity'] == 'red';
    final color = red ? AppColors.danger : kOrange;
    final site = (a['sites'] as Map?)?['name'] as String?;
    final siteId = a['site_id'] as String?;
    final resp = a['response_kind'] as String?;
    final guard = _aboutGuard(a);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Icon(red ? Icons.error_rounded : Icons.warning_rounded,
                    color: color),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(a['title'] as String? ?? '',
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 4),
              Text(
                  [if (site != null) site, _hm(a['created_at'] as String?)]
                      .join(' · '),
                  style: const TextStyle(color: AppColors.muted)),
              if ((a['detail'] as String?)?.isNotEmpty == true) ...[
                const SizedBox(height: 10),
                Text(a['detail'] as String,
                    style: const TextStyle(fontSize: 15)),
              ],
              if (guard) ...[
                const SizedBox(height: 10),
                AlertThread(alertId: a['id'] as String),
              ] else if (resp != null) ...[
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: _respPill(a)),
              ],
              if (a['reviewed_at'] != null) ...[
                const SizedBox(height: 6),
                Text(
                    'Cerrada${a['review_note'] != null ? ': ${a['review_note']}' : ''}',
                    style: const TextStyle(
                        color: kOk, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 16),
              if (guard) ...[
                if (a['resolved_at'] != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      'Resuelta por ${a['resolved_name'] ?? 'supervisión'} · ${_hm(a['resolved_at'] as String?)}'
                      '${a['resolved_note'] != null ? ': ${a['resolved_note']}' : ''}',
                      style: const TextStyle(
                          color: kOk, fontWeight: FontWeight.w700),
                    ),
                  ),
                const Text(
                    'Responderle al guarda (le llega al celular; la alerta sigue abierta):',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (final k in const ['ack', 'calling', 'help', 'on_way'])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, k),
                      child: Text(_respLabel[k]!),
                    ),
                  ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(ctx, 'text'),
                  icon: const Icon(Icons.edit_rounded),
                  label: const Text('Escribir respuesta'),
                ),
                if (a['resolved_at'] == null) ...[
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: kOk),
                    onPressed: () => Navigator.pop(ctx, 'resolve'),
                    icon: const Icon(Icons.check_circle_rounded),
                    label: const Text('Marcar resuelta'),
                  ),
                ],
              ] else ...[
                const Text(
                    'Esta alerta es del sitio, no de un guarda: se cierra sola cuando se corrige.',
                    style: TextStyle(color: AppColors.muted)),
                const SizedBox(height: 10),
                if (siteId != null &&
                    widget.onOpenSite != null &&
                    widget.siteId == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'open_site'),
                      icon: const Icon(Icons.build_circle_rounded),
                      label: const Text('Ir al sitio a corregirlo'),
                    ),
                  ),
                if (resp == null)
                  OutlinedButton(
                    onPressed: () => Navigator.pop(ctx, 'ack'),
                    child: const Text('Entendido, ya lo veo'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'open_site') {
      if (siteId != null) widget.onOpenSite?.call(siteId);
      return;
    }
    if (action == 'resolve') {
      final t = await _askResolveNote();
      if (t == null || !mounted) return;
      await _resolve(a, t);
      return;
    }
    if (action == 'text') {
      final t = await _askText();
      if (t == null || t.isEmpty || !mounted) return;
      await _respond(a, 'text', note: t);
      return;
    }
    await _respond(a, action);
  }

  Widget _respPill(Map<String, dynamic> a) {
    final resp = a['response_kind'] as String;
    return Pill(
      '${_respLabel[resp] ?? resp}${a['response_note'] != null ? ': ${a['response_note']}' : ''}'
      ' · ${a['response_name'] ?? ''} ${_hm(a['response_at'] as String?)}',
      kOk,
    );
  }

  Widget _tile(Map<String, dynamic> a, {required bool done}) {
    final red = a['severity'] == 'red';
    final color = done ? AppColors.muted : (red ? AppColors.danger : kOrange);
    final id = a['id'] as String;
    final site = (a['sites'] as Map?)?['name'] as String?;
    final sub = [
      if (widget.siteId == null && site != null) site,
      _hm(a['created_at'] as String?),
    ].join(' · ');
    final resp = a['response_kind'] as String?;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Alerta roja pendiente: respira por dentro de su tarjeta.
      child: BreathingSurface(
        active: red && !done,
        radius: 12,
        child: Material(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _busy.contains(id) ? null : () => _open(a),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: color, width: 4)),
              ),
              child: Row(children: [
                Icon(
                    done
                        ? Icons.check_circle_rounded
                        : (red ? Icons.error_rounded : Icons.warning_rounded),
                    color: done ? kOk : color,
                    size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(a['title'] as String? ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w800)),
                        Text(
                          done && a['resolved_at'] != null
                              ? '$sub · Resuelta (${a['resolved_name'] ?? ''})'
                              : done && resp != null
                                  ? '$sub · ${_respLabel[resp] ?? resp} (${a['response_name'] ?? ''})'
                                  : done
                                      ? '$sub · Cerrada'
                                      : (a['guard_id'] != null && resp != null
                                          ? '$sub · En atención'
                                          : sub),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.muted, fontSize: 13),
                        ),
                      ]),
                ),
                if (_busy.contains(id))
                  const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                else
                  const Icon(Icons.chevron_right_rounded,
                      color: AppColors.muted),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Las rojas se ven siempre todas; hasta completar 3 se suman las siguientes (ya vienen por gravedad).
  List<Map<String, dynamic>> _visible(List<Map<String, dynamic>> pending) {
    if (_showAll) return pending;
    final reds = pending.where((a) => a['severity'] == 'red').length;
    final n = reds > 3 ? reds : 3;
    return pending.take(n).toList();
  }

  Widget _moreButton(List<Map<String, dynamic>> pending) {
    final hidden = pending.skip(_visible(pending).length).toList();
    final r = hidden.where((a) => a['severity'] == 'red').length;
    final o = hidden.length - r;
    final what = [
      if (r > 0) '$r roja${r == 1 ? '' : 's'}',
      if (o > 0) '$o naranja${o == 1 ? '' : 's'}',
    ].join(' y ');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        onPressed: () => setState(() => _showAll = !_showAll),
        icon: Icon(
            _showAll ? Icons.expand_less_rounded : Icons.expand_more_rounded),
        label: Text(_showAll
            ? 'Ver menos'
            : 'Ver las ${hidden.length} restantes ($what)'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _rows.where(_pending).toList();
    final done = _rows.where((r) => !_pending(r)).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800))),
              if (pending.isNotEmpty)
                Pill('${pending.length} por atender', AppColors.danger),
              IconButton(
                  tooltip: 'Actualizar',
                  onPressed: reload,
                  icon: const Icon(Icons.refresh_rounded)),
            ]),
            const SizedBox(height: 4),
            if (!_loaded)
              const LinearProgressIndicator()
            else if (pending.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Icon(Icons.verified_rounded, color: kOk),
                  SizedBox(width: 8),
                  Expanded(
                      child: Text('Todo atendido.',
                          style: TextStyle(fontWeight: FontWeight.w600))),
                ]),
              )
            else ...[
              for (final a in _visible(pending)) _tile(a, done: false),
              if (pending.length > _visible(pending).length || _showAll)
                _moreButton(pending),
            ],
            if (done.isNotEmpty)
              TextButton.icon(
                style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
                onPressed: () => setState(() => _showDone = !_showDone),
                icon: Icon(_showDone
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded),
                label: Text('Atendidas en 48 h (${done.length})'),
              ),
            if (_showDone)
              for (final a in done) _tile(a, done: true),
          ],
        ),
      ),
    );
  }
}
