import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import 'admin_ui.dart' show Panel, toast;

/// A los cuántos minutos una alerta que nadie atendió pasa sola al administrador y a monitoreo.
/// Guarda con `set_alert_escalation` (administrador de la empresa).
class EscalationCard extends StatefulWidget {
  const EscalationCard({super.key, required this.companyId});
  final String? companyId;

  @override
  State<EscalationCard> createState() => _EscalationCardState();
}

class _EscalationCardState extends State<EscalationCard> {
  int? _minutes;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cid = widget.companyId;
    if (cid == null) return;
    try {
      final c = await supabase.from('companies').select('alert_escalation_minutes').eq('id', cid).single();
      if (mounted) setState(() => _minutes = (c['alert_escalation_minutes'] as num?)?.toInt() ?? 15);
    } catch (_) {}
  }

  Future<void> _edit() async {
    final c = TextEditingController(text: '${_minutes ?? 15}');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Minutos antes de escalar'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Minutos sin atender (1 a 240)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(c.text.trim());
              if (n == null || n < 1 || n > 240) return;
              Navigator.pop(ctx, n);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    c.dispose();
    if (v == null || !mounted) return;
    try {
      await supabase.rpc('set_alert_escalation', params: {'p_minutes': v});
      if (mounted) toast(context, 'Guardado: escala a los $v minutos.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revisa tu conexión.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.companyId == null || _minutes == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Row(children: [
          const Icon(Icons.timer_outlined, color: AppColors.navy),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Escalado de alertas', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              Text(
                  'Si el supervisor no atiende una alerta roja o naranja en $_minutes minutos, pasa sola al administrador y a monitoreo, con aviso.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 8),
          OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: _edit,
              child: Text('$_minutes min')),
        ]),
      ),
    );
  }
}
