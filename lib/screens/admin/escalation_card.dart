import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import 'admin_ui.dart' show Panel, toast;

/// Los dos tiempos de la escalera de alertas: cuánto espera el supervisor antes de que pase a monitoreo, y cuánto
/// espera monitoreo antes de que le suene al administrador. Guarda con `set_alert_steps` (administrador de la empresa).
class EscalationCard extends StatefulWidget {
  const EscalationCard({super.key, required this.companyId, this.testCompany});
  final String? companyId;

  /// Solo para pruebas: la fila de la empresa ya leída (sin red).
  @visibleForTesting
  final Map<String, dynamic>? testCompany;

  @override
  State<EscalationCard> createState() => _EscalationCardState();
}

class _EscalationCardState extends State<EscalationCard> {
  int? _sup;
  int? _mon;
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
      final c = widget.testCompany ??
          await supabase
              .from('companies')
              .select('alert_step_sup_minutes, alert_step_mon_minutes, supervisor_idle_minutes, cover_arrival_minutes')
              .eq('id', cid)
              .single();
      if (mounted) {
        setState(() {
          _sup = (c['alert_step_sup_minutes'] as num?)?.toInt() ?? 8;
          _mon = (c['alert_step_mon_minutes'] as num?)?.toInt() ?? 10;
          _idle = (c['supervisor_idle_minutes'] as num?)?.toInt() ?? 30;
          _cover = (c['cover_arrival_minutes'] as num?)?.toInt() ?? 45;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _editSup() => _edit(
      rpc: 'set_alert_steps',
      title: 'Minutos del supervisor',
      label: 'Minutos antes de pasar a monitoreo (5 a 60)',
      current: _sup ?? 8,
      min: 5,
      max: 60,
      params: (v) => {'p_sup': v, 'p_mon': _mon ?? 10},
      done: (v) => 'Guardado: si nadie responde, a usted le suena a los ${v + (_mon ?? 10)} minutos.');

  Future<void> _editMon() => _edit(
      rpc: 'set_alert_steps',
      title: 'Minutos de monitoreo',
      label: 'Minutos antes de pasar al administrador (5 a 60)',
      current: _mon ?? 10,
      min: 5,
      max: 60,
      params: (v) => {'p_sup': _sup ?? 8, 'p_mon': v},
      done: (v) => 'Guardado: si nadie responde, a usted le suena a los ${(_sup ?? 8) + v} minutos.');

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
      done: (v) => 'Guardado: si quien cubre no llega en $v minutos, se abre una alerta roja.');

  Future<void> _edit({
    required String rpc,
    required String title,
    required String label,
    required int current,
    required int min,
    required int max,
    required String Function(int) done,
    Map<String, dynamic> Function(int)? params,
  }) async {
    final v = await showDialog<int>(
      context: context,
      builder: (_) => _MinutesDialog(title: title, label: label, current: current, min: min, max: max),
    );
    if (v == null || !mounted) return;
    try {
      await supabase.rpc(rpc, params: params != null ? params(v) : {'p_minutes': v});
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
          child: StaleStrip.card(since: _state.at, what: 'tiempos de escalado', onRetry: _load),
        ),
      if (_state.at != null) LoadScope(good: _state.good, child: EditLock(child: _cards())),
    ]);
  }

  Widget _cards() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.timer_outlined, color: AppColors.navy),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Tiempos de alerta', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text(
                      'Una alerta roja suena primero al supervisor del sitio. Si nadie se compromete con hora a atenderla, a los $_sup minutos pasa a monitoreo, y $_mon minutos después le suena a usted. Las naranjas esperan el doble. El pánico no usa estos tiempos.',
                      style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                  const SizedBox(height: 6),
                  Text('Si nadie responde, a usted le suena a los ${(_sup ?? 8) + (_mon ?? 10)} minutos.',
                      key: const Key('alert-steps-result'),
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                ]),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                  key: const Key('alert-step-sup'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _editSup,
                  child: Text('Supervisor: $_sup min')),
              OutlinedButton(
                  key: const Key('alert-step-mon'),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _editMon,
                  child: Text('Monitoreo: $_mon min')),
            ]),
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
                    'La llegada se marca sola al entrar al sitio con el GPS encendido. En un sitio sin GPS se marca en la app, con el QR de la entrada o con el botón "Llegué al sitio". Si no llega en ${_cover ?? 45} minutos, se abre una alerta roja que suena a los supervisores del sitio y a monitoreo; si nadie la toma, sube al administrador.',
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

/// Pide un número de minutos entre [min] y [max]. El campo es suyo: se libera cuando la ventana termina de cerrarse.
class _MinutesDialog extends StatefulWidget {
  const _MinutesDialog({required this.title, required this.label, required this.current, required this.min, required this.max});
  final String title;
  final String label;
  final int current;
  final int min;
  final int max;

  @override
  State<_MinutesDialog> createState() => _MinutesDialogState();
}

class _MinutesDialogState extends State<_MinutesDialog> {
  late final TextEditingController _c = TextEditingController(text: '${widget.current}');
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _save() {
    final n = int.tryParse(_c.text.trim());
    if (n == null || n < widget.min || n > widget.max) {
      setState(() => _error = 'Escriba un número de ${widget.min} a ${widget.max}.');
      return;
    }
    Navigator.pop(context, n);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _c,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: widget.label, errorText: _error),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }
}
