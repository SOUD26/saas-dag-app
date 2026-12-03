import 'package:flutter/material.dart';

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../sites/alert_chat.dart' show openAlertChat;
import 'admin_ui.dart' show Panel, Pill, SectionHead, kOk;

/// Ficha del supervisor (la ve el administrador y monitoreo): sus avisos, a cuántos respondió y cuánto
/// tardó, cuáles subieron por no responder y su última actividad (`supervisor_file`).
Future<void> openSupervisorFile(BuildContext context, String supervisorId, {String? name}) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupervisorFilePage(supervisorId: supervisorId, name: name)));

class SupervisorFilePage extends StatefulWidget {
  const SupervisorFilePage({super.key, required this.supervisorId, this.name});
  final String supervisorId;
  final String? name;

  @override
  State<SupervisorFilePage> createState() => _SupervisorFilePageState();
}

class _SupervisorFilePageState extends State<SupervisorFilePage> {
  Map<String, dynamic>? _f;
  bool _failed = false;
  int _days = 30;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('supervisor_file', params: {'p_supervisor': widget.supervisorId, 'p_days': _days});
      if (mounted) {
        setState(() {
          _f = Map<String, dynamic>.from(r as Map);
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  static String _ago(num? min) {
    if (min == null) return 'todavía no ha usado la app';
    final m = min.toInt();
    if (m < 1) return 'hace un momento';
    if (m < 60) return 'hace $m min';
    if (m < 1440) return 'hace ${m ~/ 60} h ${m % 60} min';
    return 'hace ${m ~/ 1440} días';
  }

  static String _min(num? v) => v == null ? '—' : '${v.toStringAsFixed(v == v.roundToDouble() ? 0 : 1)} min';

  Widget _kpi(String label, String value, {Color? color, String? sub}) => Container(
        width: 150,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.bg, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: color ?? AppColors.ink)),
          Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          if (sub != null) Text(sub, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final f = _f;
    return Scaffold(
      appBar: AppBar(title: Text(widget.name ?? 'Supervisor')),
      body: f == null
          ? Center(
              child: _failed
                  ? const Padding(
                      padding: EdgeInsets.all(24), child: Text('No se pudo cargar. Revisa tu conexión.'))
                  : const CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.all(16), children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _body(f)),
                  ),
                ),
              ]),
            ),
    );
  }

  List<Widget> _body(Map<String, dynamic> f) {
    final total = (f['total'] as num?)?.toInt() ?? 0;
    final unanswered = (f['unanswered_now'] as num?)?.toInt() ?? 0;
    final escalated = (f['escalated'] as num?)?.toInt() ?? 0;
    final mine = (f['answered_by_him'] as num?)?.toInt() ?? 0;
    final others = (f['answered_by_others'] as num?)?.toInt() ?? 0;
    final limit = (f['idle_limit'] as num?)?.toInt() ?? 30;
    final last = DateTime.tryParse('${f['last_activity_at']}');
    final lastMin = last == null ? null : DateTime.now().difference(last).inMinutes;
    final onDuty = (f['on_duty_sites'] as num?)?.toInt() ?? 0;
    final idle = onDuty > 0 && (lastMin == null || lastMin > limit);
    final sites = [for (final s in (f['sites'] as List? ?? const [])) '$s'];
    final pending = [for (final x in (f['pending'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    final esc = [for (final x in (f['escalated_list'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    final phone = (f['phone'] as String?)?.trim() ?? '';
    return [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${f['name']}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
            if (idle)
              const Pill('Sin actividad', AppColors.danger)
            else
              Pill(onDuty > 0 ? 'Activo' : 'Sin guardas de turno', kOk),
          ]),
          const SizedBox(height: 4),
          Text('Última actividad: ${_ago(lastMin)}',
              style: TextStyle(color: idle ? AppColors.danger : AppColors.muted, fontWeight: FontWeight.w600)),
          Text(sites.isEmpty ? 'Sin sitios asignados' : 'Sitios: ${sites.join(', ')}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => callNumber(phone),
              icon: const Icon(Icons.call_rounded, size: 18),
              label: const Text('Llamar'),
            ),
          ],
        ]),
      ),
      const SizedBox(height: 14),
      Row(children: [
        const Expanded(child: Text('Avisos de sus sitios (rojos y naranjas)', style: TextStyle(fontWeight: FontWeight.w800))),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [ButtonSegment(value: 7, label: Text('7 d')), ButtonSegment(value: 30, label: Text('30 d')), ButtonSegment(value: 90, label: Text('90 d'))],
          selected: {_days},
          onSelectionChanged: (v) {
            setState(() => _days = v.first);
            _load();
          },
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 10, runSpacing: 10, children: [
        _kpi('Avisos', '$total', sub: 'últimos $_days días'),
        _kpi('Los atendió él', '$mine', sub: others > 0 ? 'otros atendieron $others' : null),
        _kpi('Tiempo promedio', _min(f['avg_response_min'] as num?), sub: 'máximo ${_min(f['max_response_min'] as num?)}'),
        _kpi('Sin atender ahora', '$unanswered', color: unanswered > 0 ? AppColors.danger : null),
        _kpi('Subieron por no responder', '$escalated', color: escalated > 0 ? AppColors.danger : null),
        _kpi('Casos que cerró', '${f['closed_by_him'] ?? 0}'),
      ]),
      const SectionHead('Sin atender ahora'),
      if (pending.isEmpty)
        const Panel(child: Text('Nada pendiente de este supervisor.', style: TextStyle(color: AppColors.muted)))
      else
        for (final p in pending) _alertRow(p, '${p['minutes']} min esperando${p['escalated'] == true ? ' · ya subió al administrador' : ''}'),
      const SectionHead('Subieron por no responder'),
      if (esc.isEmpty)
        const Panel(child: Text('Ninguno en este período.', style: TextStyle(color: AppColors.muted)))
      else
        for (final p in esc) _alertRow(p, 'Subió tras ${p['waited_min']} min sin respuesta'),
    ];
  }

  Widget _alertRow(Map<String, dynamic> p, String sub) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Panel(
          onTap: () => openAlertChat(context, p['id'] as String,
              title: '${p['title']}', site: p['site'] as String?, onChanged: _load),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                Text('${p['site'] ?? ''} · $sub', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
          ]),
        ),
      );
}
