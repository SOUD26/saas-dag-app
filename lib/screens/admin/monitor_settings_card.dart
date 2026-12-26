import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/server_error.dart';
import 'admin_ui.dart' show Panel, Pill, kOk, toast;

/// Central de monitoreo, en el panel del administrador: si la empresa exige monitoreo 24/7,
/// cada cuántos minutos se le pregunta al operador "¿Sigue ahí?" y quién está de turno ahora.
/// Guarda con `set_monitoring` (admin de la empresa o súper admin).
class MonitorSettingsCard extends StatefulWidget {
  const MonitorSettingsCard({super.key, required this.companyId});
  final String? companyId;

  @override
  State<MonitorSettingsCard> createState() => _MonitorSettingsCardState();
}

class _MonitorSettingsCardState extends State<MonitorSettingsCard> {
  bool? _required;
  final LoadState _state = LoadState(); // la configuración: sin leerla NO se dibuja como "apagado"
  final LoadState _dutyState = LoadState(); // quién está de turno: va aparte, porque el súper admin no lo ve
  int _minutes = 20;
  int? _operators;
  List<Map<String, dynamic>> _onDuty = const [];
  bool _busy = false;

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
          .select('monitoring_required, monitor_presence_minutes')
          .eq('id', cid)
          .single();
      if (!mounted) return;
      setState(() {
        _required = (c['monitoring_required'] as bool?) ?? false;
        _minutes = (c['monitor_presence_minutes'] as num?)?.toInt() ?? 20;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
    await _loadDuty();
  }

  Future<void> _loadDuty() async {
    try {
      final s = await supabase.rpc('monitor_status') as Map;
      if (!mounted) return;
      setState(() {
        _operators = (s['operators'] as num?)?.toInt();
        _onDuty = [for (final x in (s['on_duty'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        _dutyState.ok();
      });
    } on PostgrestException catch (e) {
      // El turno de la central es solo del admin de la empresa: al súper admin no le falta nada.
      if (mounted && e.code != '42501') setState(_dutyState.fail);
    } catch (_) {
      if (mounted) setState(_dutyState.fail);
    }
  }

  Future<void> _save(bool required, int minutes) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_monitoring', params: {
        'p_company': widget.companyId,
        'p_required': required,
        'p_presence_minutes': minutes,
      });
      if (mounted) toast(context, required ? 'Monitoreo 24/7 exigido' : 'Monitoreo no exigido');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editMinutes() async {
    final c = TextEditingController(text: '$_minutes');
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cada cuánto se pregunta "¿Sigue ahí?"?'),
        content: TextField(
          controller: c,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'Minutos sin tocar nada (5 a 120)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              final n = int.tryParse(c.text.trim());
              if (n == null || n < 5 || n > 120) return;
              Navigator.pop(ctx, n);
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (v != null && mounted) await _save(_required ?? false, v);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.companyId == null) return const SizedBox.shrink();
    final req = _required;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.support_agent_rounded, color: AppColors.navy),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Central de monitoreo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            if (req == true && _dutyState.good)
              Pill(_onDuty.isEmpty ? 'Nadie de turno' : '${_onDuty.length} de turno',
                  _onDuty.isEmpty ? AppColors.danger : kOk),
          ]),
          LoadGate.card(load: _state, onRetry: _load, builder: (_) => EditLock(child: Column(children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Exigir monitoreo 24/7'),
              subtitle: const Text(
                  'Si nadie está de turno en la central, a los 5 min queda la alerta naranja '
                  '"Sin monitoreo" y se avisa una vez a los administradores.'),
              value: req ?? false,
              onChanged: _busy ? null : (v) => _save(v, _minutes),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Comprobar que el operador sigue ahí'),
              subtitle: Text('Cada $_minutes min sin tocar nada le sale "¿Sigue ahí?" con sirena y 60 s para responder.'),
              trailing: TextButton(onPressed: _busy ? null : _editMinutes, child: const Text('Cambiar')),
            ),
          ]))),
          if (_dutyState.failed)
            StaleStrip.card(since: _dutyState.at, what: 'quién está de turno', onRetry: _loadDuty),
          if (_operators != null)
              Text(
                !_dutyState.good && (_operators == 0 || _onDuty.isEmpty)
                    ? kNoData
                    : _operators == 0
                    ? 'No hay operadores de monitoreo. Créelos en Personal → Nuevo usuario → rol Monitoreo.'
                    : _onDuty.isEmpty
                        ? '$_operators operador${_operators == 1 ? '' : 'es'}; ninguno de turno ahora.'
                        : 'De turno: ${_onDuty.map((x) => x['name'] ?? '').join(', ')}',
                style: TextStyle(color: _operators == 0 && _dutyState.good ? AppColors.danger : AppColors.muted, fontSize: 13),
              ),
        ]),
      ),
    );
  }
}
