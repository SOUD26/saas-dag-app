import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import 'site_data.dart' show kOrange;

// Alertas rojas y naranjas recientes de un sitio (o de todos los sitios del supervisor) con la
// respuesta al guarda: "Entendido" o "Voy en camino". La respuesta queda en la bitácora y le
// llega al guarda al celular (alert_respond).

String _hm(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  final t = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'hoy $t';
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
  /// [siteId] null = todos los sitios que ve el usuario (pantalla del supervisor).
  const SiteAlertsCard({super.key, this.siteId, this.title = 'Alertas recientes'});
  final String? siteId;
  final String title;

  @override
  State<SiteAlertsCard> createState() => SiteAlertsCardState();
}

class SiteAlertsCardState extends State<SiteAlertsCard> {
  List<Map<String, dynamic>> _rows = [];
  bool _loaded = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    try {
      var q = supabase
          .from('alerts')
          .select('id, site_id, severity, title, detail, created_at, response_kind, response_name, response_note, response_at, '
              'reviewed_at, sites(name)')
          .inFilter('severity', ['red', 'orange'])
          .gte('created_at', DateTime.now().toUtc().subtract(const Duration(hours: 48)).toIso8601String());
      if (widget.siteId != null) q = q.eq('site_id', widget.siteId!);
      final rows = await q.order('created_at', ascending: false).limit(30);
      if (!mounted) return;
      setState(() {
        _rows = [for (final r in rows) Map<String, dynamic>.from(r)];
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _write(Map<String, dynamic> a) async {
    final c = TextEditingController();
    final text = await showDialog<String>(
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
            decoration: const InputDecoration(hintText: 'Ej. No salga de la garita, la PNC va en camino'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Enviar')),
        ],
      ),
    );
    if (text == null || text.isEmpty || !mounted) return;
    await _respond(a, 'text', note: text);
  }

  Future<void> _respond(Map<String, dynamic> a, String kind, {String? note}) async {
    final id = a['id'] as String;
    setState(() => _busy.add(id));
    try {
      await supabase.rpc('alert_respond', params: {'p_alert_id': id, 'p_kind': kind, 'p_note': note});
      if (mounted) toast(context, 'Se avisó al guarda');
      await reload();
    } catch (e) {
      if (mounted) toast(context, 'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Widget _tile(Map<String, dynamic> a) {
    final red = a['severity'] == 'red';
    final color = red ? AppColors.danger : kOrange;
    final resp = a['response_kind'] as String?;
    final id = a['id'] as String;
    final busy = _busy.contains(id);
    final site = (a['sites'] as Map?)?['name'] as String?;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        color: color.withValues(alpha: 0.05),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Icon(red ? Icons.error_rounded : Icons.warning_rounded, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(a['title'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w800))),
            Text(_hm(a['created_at'] as String?), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ]),
          if (widget.siteId == null && site != null)
            Text(site, style: const TextStyle(fontWeight: FontWeight.w600)),
          if ((a['detail'] as String?)?.isNotEmpty == true)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(a['detail'] as String)),
          const SizedBox(height: 8),
          if (resp != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Pill(
                '${_respLabel[resp] ?? resp}${a['response_note'] != null ? ': ${a['response_note']}' : ''}'
                ' · ${a['response_name'] ?? ''} ${_hm(a['response_at'] as String?)}',
                kOk,
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final k in const ['ack', 'calling', 'help', 'on_way'])
                if (resp != k)
                  OutlinedButton(onPressed: busy ? null : () => _respond(a, k), child: Text(_respLabel[k]!)),
              FilledButton.icon(
                onPressed: busy ? null : () => _write(a),
                icon: const Icon(Icons.edit_rounded),
                label: const Text('Escribir respuesta'),
              ),
            ]),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final open = _rows.where((r) => r['response_kind'] == null).length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(widget.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              if (open > 0) Pill('$open sin responder', AppColors.danger),
              IconButton(tooltip: 'Actualizar', onPressed: reload, icon: const Icon(Icons.refresh_rounded)),
            ]),
            const Text('Rojas y naranjas de las últimas 48 h. Su respuesta le llega al guarda.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 10),
            if (!_loaded)
              const LinearProgressIndicator()
            else if (_rows.isEmpty)
              const Text('Sin alertas recientes.', style: TextStyle(color: AppColors.muted))
            else
              for (final a in _rows) _tile(a),
          ],
        ),
      ),
    );
  }
}
