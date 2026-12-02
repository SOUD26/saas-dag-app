import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';

/// Conversación de una alerta: lo que escribió el supervisor, el administrador o la central,
/// y lo que contestó el guarda. La ven el supervisor y el administrador.
class AlertThread extends StatefulWidget {
  const AlertThread({super.key, required this.alertId});
  final String alertId;

  @override
  State<AlertThread> createState() => _AlertThreadState();
}

class _AlertThreadState extends State<AlertThread> {
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await supabase
          .from('alert_messages')
          .select('author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at');
      if (mounted) setState(() => _rows = [for (final r in rows) Map<String, dynamic>.from(r)]);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  static String _hm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return const Text('No se pudo cargar la conversación. Revisa tu conexión.',
          style: TextStyle(color: AppColors.muted));
    }
    final rows = _rows;
    if (rows == null) return const SizedBox.shrink();
    if (rows.isEmpty) {
      return const Text('Todavía nadie ha respondido esta alerta.', style: TextStyle(color: AppColors.muted));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Conversación', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        for (final r in rows)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: r['author_role'] == 'guard'
                  ? const Color(0xFFFFF3E0)
                  : (r['kind'] == 'resolved' ? const Color(0xFFC8E6C9) : const Color(0xFFE8F5E9)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                '${r['author_role'] == 'guard' ? 'Guarda' : 'Supervisión'}'
                '${r['author_name'] != null ? ' · ${r['author_name']}' : ''} · ${_hm(r['created_at'] as String?)}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 2),
              Text(r['body'] as String? ?? '', style: const TextStyle(fontSize: 15)),
            ]),
          ),
      ],
    );
  }
}
