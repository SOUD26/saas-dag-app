import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import 'admin_ui.dart' show Panel, toast;

/// Tiempos de la empresa: supervisor sin actividad y lo que tarda en llegar quien va a cubrir. A quién le suena cada alerta y cuándo
/// se cambia por sitio (`site_alert_steps_card.dart`); aquí solo se dice dónde.
class EscalationCard extends StatefulWidget {
  const EscalationCard({super.key, required this.companyId});
  final String? companyId;

  @override
  State<EscalationCard> createState() => _EscalationCardState();
}

class _EscalationCardState extends State<EscalationCard> {
  int? _idle;
  int? _cover;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cid = widget.companyId;
    if (cid == null) return;
    try {
      final c = await supabase
          .from('companies')
          .select('supervisor_idle_minutes, cover_arrival_minutes')
          .eq('id', cid)
          .single();
      if (mounted) {
        setState(() {
          _idle = (c['supervisor_idle_minutes'] as num?)?.toInt() ?? 30;
          _cover = (c['cover_arrival_minutes'] as num?)?.toInt() ?? 45;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _editIdle() => _edit(
      rpc: 'set_supervisor_idle_minutes',
      title: 'Minutos de inactividad del supervisor',
      label: 'Minutos sin usar la app (5 a 480)',
      current: _idle ?? 30,
      min: 5,
      max: 480,
      done: (v) => 'Guardado: se avisa a los $v minutos sin actividad.');

  Future<void> _editCover() => _edit(
      rpc: 'set_cover_arrival_minutes',
      title: 'Minutos para llegar a cubrir',
      label: 'Minutos para llegar al sitio (5 a 480)',
      current: _cover ?? 45,
      min: 5,
      max: 480,
      done: (v) => 'Guardado: si quien cubre no llega en $v minutos, la alerta vuelve a sonar.');

  Future<void> _edit({
    required String rpc,
    required String title,
    required String label,
    required int current,
    required int min,
    required int max,
    required String Function(int) done,
  }) async {
    final c = TextEditingController(text: '$current');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: label),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(c.text.trim());
              if (n == null || n < min || n > max) return;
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
      await supabase.rpc(rpc, params: {'p_minutes': v});
      if (mounted) toast(context, done(v));
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revisa tu conexión.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.companyId == null || _state.waiting) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (_state.failed)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: StaleStrip.card(since: _state.at, what: 'tiempos de la empresa', onRetry: _load),
        ),
      if (_state.at != null) LoadScope(good: _state.good, child: EditLock(child: _cards())),
    ]);
  }

  Widget _cards() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.timer_outlined, color: AppColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('A quién le suena cada alerta', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const Text(
                    'Primero al supervisor, después a monitoreo y por último a usted. Los minutos se cambian en cada sitio: abra el sitio y toque "A quién le suena y cuándo".',
                    style: TextStyle(color: AppColors.muted, fontSize: 13)),
              ]),
            ),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.bedtime_outlined, color: AppColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Supervisor sin actividad', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                Text(
                    'Si un supervisor no usa la app por $_idle minutos mientras hay guardas de turno en sus sitios, se avisa al administrador y a monitoreo.',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ]),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _editIdle,
                child: Text('$_idle min')),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.directions_walk_rounded, color: AppColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Cubrieron y no llegaron', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                Text(
                    'La llegada se marca sola al entrar al sitio con el GPS encendido. En un sitio sin GPS se marca en la app, con el QR de la entrada o con el botón "Llegué al sitio". Si no llega en ${_cover ?? 45} minutos, la alerta vuelve a sonar y sube al siguiente.',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13)),
              ]),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _editCover,
                child: Text('${_cover ?? 45} min')),
          ]),
        ),
      ),
    ]);
  }
}
