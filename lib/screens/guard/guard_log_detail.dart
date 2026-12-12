import 'package:flutter/material.dart';

import '../../supabase.dart';
import 'guard_ui.dart';

/// Detalle de una anotación de la bitácora: todo lo que se sabe de ella en letra grande.
/// Una anotación que aún espera señal se muestra con lo que el teléfono guarda (sin foto ni caso).
class GuardLogDetailPage extends StatefulWidget {
  const GuardLogDetailPage({
    super.key,
    required this.id,
    required this.label,
    required this.icon,
    required this.color,
    required this.at,
    this.body,
    this.unsent = false,
  });
  final String? id;
  final String label;
  final IconData icon;
  final Color color;
  final DateTime at;
  final String? body;
  final bool unsent;

  @override
  State<GuardLogDetailPage> createState() => _GuardLogDetailPageState();
}

class _GuardLogDetailPageState extends State<GuardLogDetailPage> {
  Map<String, dynamic>? _d;
  String? _photoUrl;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.id;
    if (widget.unsent || id == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final r = await supabase.rpc('guard_log_detail', params: {'p_id': id});
      final d = r == null ? null : Map<String, dynamic>.from(r as Map);
      String? url;
      final path = d?['photo_path'] as String?;
      if (path != null) {
        try {
          url = await supabase.storage.from('incident_photos').createSignedUrl(path, 3600);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _d = d;
        _photoUrl = url;
        _loading = false;
        _failed = d == null;
      });
    } catch (_) {
      if (mounted) setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: gSoft)),
          Text(v, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: gInk)),
        ]),
      );

  String _caseText(Map<String, dynamic> d) {
    final no = d['case_no'] != null ? 'Caso #${d['case_no']} · ' : '';
    switch (d['case_state']) {
      case 'closed':
        return '${no}Cerrado${d['case_closed_at'] != null ? ' el ${dayHhmm(DateTime.parse(d['case_closed_at'] as String))}' : ''}';
      case 'escalated':
        return '${no}Pasó a la administración';
      default:
        return '${no}Abierto, su supervisor lo está atendiendo';
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final body = (d?['body'] as String?) ?? widget.body;
    final at = d?['happened_at'] != null ? DateTime.parse(d!['happened_at'] as String) : widget.at;
    final who = [
      if (d?['author_label'] != null) d!['author_label'],
      if (d?['author_name'] != null) d!['author_name'],
    ].join(' · ');
    return GuardPage(
      title: widget.label,
      showPanic: true,
      children: [
        Row(children: [
          CircleAvatar(radius: 26, backgroundColor: widget.color.withValues(alpha: 0.14), child: Icon(widget.icon, size: 28, color: widget.color)),
          const SizedBox(width: 14),
          Expanded(child: Text(widget.label, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: gInk))),
        ]),
        const SizedBox(height: 18),
        _row('Fecha y hora', dayHhmm(at)),
        if (who.isNotEmpty) _row('Quién', who),
        if (d?['site'] != null) _row('Sitio', d!['site'] as String),
        if (d?['post'] != null) _row('Puesto', d!['post'] as String),
        _row('Notas', (body == null || body.isEmpty) ? 'Sin notas. Quedó anotado solo con la hora.' : body),
        if (widget.unsent)
          const Padding(
            padding: EdgeInsets.only(bottom: 14),
            child: Text('Sin enviar todavía. Se enviará solo cuando haya señal.',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: gOrange)),
          ),
        if (_photoUrl != null) ...[
          const Text('Foto', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: gSoft)),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.network(_photoUrl!, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Text('No se pudo cargar la foto.', style: TextStyle(fontSize: 17, color: gSoft))),
          ),
          const SizedBox(height: 14),
        ] else if (d?['photo_path'] != null)
          _row('Foto', 'Tiene foto, pero no se pudo abrir ahora.'),
        if (d != null && d['case_state'] != null) _row('Estado del caso', _caseText(d)),
        if (d != null && d['case_outcome'] != null) _row('Resultado', '${d['case_outcome']}'),
        if (_loading) const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator())),
        if (_failed && !widget.unsent)
          const Text('No se pudo traer el detalle completo. Revise su señal.', style: TextStyle(fontSize: 17, color: gSoft)),
      ],
    );
  }
}
