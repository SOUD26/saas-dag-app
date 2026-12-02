import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show kOk;
import 'alert_chat.dart';
import 'site_data.dart' show kOrange;

/// Bitácora de casos: cada alerta de un guarda con su estado y, al abrirla, la conversación
/// completa (quién dijo qué, quién la resolvió y cómo). Últimos 30 días.
class AlertHistoryPage extends StatefulWidget {
  const AlertHistoryPage({super.key, this.siteId, this.title = 'Historial de casos'});
  final String? siteId;
  final String title;

  @override
  State<AlertHistoryPage> createState() => _AlertHistoryPageState();
}

class _AlertHistoryPageState extends State<AlertHistoryPage> {
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      var q = supabase
          .from('alerts')
          .select('id, title, detail, severity, created_at, response_kind, resolved_at, resolved_name, resolved_note, sites(name)')
          .not('guard_id', 'is', null)
          .gte('created_at', DateTime.now().toUtc().subtract(const Duration(days: 30)).toIso8601String());
      if (widget.siteId != null) q = q.eq('site_id', widget.siteId!);
      final rows = await q.order('created_at', ascending: false).limit(100);
      if (mounted) setState(() => _rows = [for (final r in rows) Map<String, dynamic>.from(r)]);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: _failed
          ? const Center(child: Text('No se pudo cargar. Revisa tu conexión.'))
          : rows == null
              ? const Center(child: CircularProgressIndicator())
              : rows.isEmpty
                  ? const Center(child: Text('Sin casos en los últimos 30 días.'))
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [for (final r in rows) _tile(r)],
                    ),
    );
  }

  Widget _tile(Map<String, dynamic> a) {
    final resolved = a['resolved_at'] != null;
    final attended = a['response_kind'] != null;
    final (String, Color) st = resolved
        ? ('Resuelta', kOk)
        : attended
            ? ('En atención', kOrange)
            : ('Sin atender', AppColors.danger);
    final site = (a['sites'] as Map?)?['name'] as String?;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        shape: const Border(),
        title: Text(a['title'] as String? ?? '', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text(
          [
            if (widget.siteId == null && site != null) site,
            chatTime(a['created_at'] as String?),
            st.$1,
            if (resolved && a['resolved_name'] != null) 'por ${a['resolved_name']}',
          ].join(' · '),
          style: TextStyle(color: st.$2, fontWeight: FontWeight.w600),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
        children: [
          if ((a['detail'] as String?)?.isNotEmpty == true)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(a['detail'] as String, style: const TextStyle(color: AppColors.muted)),
            ),
          AlertChat(alertId: a['id'] as String, canAct: !resolved, onChanged: _load),
        ],
      ),
    );
  }
}
