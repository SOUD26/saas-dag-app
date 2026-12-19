import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import 'admin_ui.dart' show Panel;
import '../../util/clock.dart';

/// Fallos de la app de los últimos 30 días, agrupados por mensaje (solo lectura).
/// El administrador ve los de su empresa; el súper admin, los de todas. Se borran solos a los 30 días.
class AppErrorsCard extends StatefulWidget {
  const AppErrorsCard({super.key});

  @override
  State<AppErrorsCard> createState() => _AppErrorsCardState();
}

class _AppErrorsCardState extends State<AppErrorsCard> {
  List<Map<String, dynamic>>? _rows;
  bool _failed = false;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('app_errors_overview', params: {'p_days': 30});
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in (r as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  String _when(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${timeOf(d)}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final total = rows?.fold<int>(0, (a, r) => a + ((r['n'] as num?)?.toInt() ?? 0)) ?? 0;
    // Una tarea automática caída en las últimas 24 horas se ve sin abrir la tarjeta (solo llega al súper admin).
    final cronDown = rows?.any((r) =>
            r['area'] == 'cron' &&
            DateTime.now().difference(DateTime.tryParse(r['last_at'] as String? ?? '') ?? DateTime(2000)).inHours < 24) ??
        false;
    return Panel(
      onTap: () => setState(() => _open = !_open),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(cronDown ? Icons.error_rounded : Icons.bug_report_outlined, color: cronDown ? AppColors.danger : null),
            const SizedBox(width: 10),
            Expanded(
              child: Text(cronDown ? 'Está fallando una tarea automática' : 'Fallos de la app',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: cronDown ? AppColors.danger : null)),
            ),
            Text(_failed ? 'no se pudo leer' : rows == null ? '…' : (rows.isEmpty ? 'ninguno' : '$total en 30 días'),
                style: TextStyle(color: Colors.grey.shade700, fontWeight: FontWeight.w600)),
            Icon(_open ? Icons.expand_less : Icons.expand_more),
          ]),
          if (_open && rows != null && rows.isEmpty)
            const Padding(padding: EdgeInsets.only(top: 10), child: Text('Sin fallos registrados. Se borran solos a los 30 días.')),
          if (_open && rows != null)
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${r['n']}× ${r['message']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Text(
                    '${r['area'] ?? ''} · versión ${((r['builds'] as List?) ?? const []).join(', ')} · '
                    '${r['users']} persona(s) · último ${_when(r['last_at'] as String?)}',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                ]),
              ),
        ],
      ),
    );
  }
}
