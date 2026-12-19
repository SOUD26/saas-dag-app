import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast;

/// Estado de los interruptores de una empresa, tal como los guarda el servidor.
class CompanyRules {
  const CompanyRules({required this.newEngine, required this.strictStart, required this.strictEnd, this.alwaysOn = const []});
  final bool newEngine; // company_alert_engine.new_engine (sin fila = apagado)
  final bool strictStart; // company_shift_rules.strict_start (sin fila = apagado)
  final bool strictEnd; // company_shift_rules.strict_end (sin fila = apagado)
  final List<String> alwaysOn; // alertas del catálogo que nunca se apagan (can_disable = false)
}

/// "Reglas de la empresa" en la ficha del súper admin (Isaac, 2026-12-19: "Para eso está superadmin").
/// Muestra y cambia los interruptores por empresa que todavía existen, para que nunca más haya uno apagado sin que se vea:
/// motor nuevo de alertas (`set_company_alert_engine`), inicio estricto y fin de turno estricto (`set_company_shift_rules`).
/// Debajo lista las alertas que no tienen interruptor (pánico, puesto sin guarda, sin señales...), leídas del catálogo.
class CompanyRulesCard extends StatefulWidget {
  const CompanyRulesCard({super.key, required this.companyId, @visibleForTesting this.testRules});
  final String companyId;
  final CompanyRules? testRules;

  @override
  State<CompanyRulesCard> createState() => _CompanyRulesCardState();
}

class _CompanyRulesCardState extends State<CompanyRulesCard> {
  CompanyRules? _r;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.testRules != null) {
      _r = widget.testRules;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    try {
      final eng = await supabase.from('company_alert_engine').select('new_engine').eq('company_id', widget.companyId).maybeSingle();
      final sh = await supabase
          .from('company_shift_rules')
          .select('strict_start, strict_end')
          .eq('company_id', widget.companyId)
          .maybeSingle();
      final cat = await supabase.rpc('alert_catalog');
      final always = <String>[
        if (cat is List)
          for (final x in cat)
            if ((x as Map)['can_disable'] == false) '${x['label']}',
      ];
      if (!mounted) return;
      setState(() {
        _failed = false;
        _r = CompanyRules(
          newEngine: eng?['new_engine'] == true,
          strictStart: sh?['strict_start'] == true,
          strictEnd: sh?['strict_end'] == true,
          alwaysOn: always,
        );
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _set({bool? engine, bool? start, bool? end}) async {
    final r = _r;
    if (r == null) return;
    setState(() => _busy = true);
    try {
      if (engine != null) {
        await supabase.rpc('set_company_alert_engine', params: {'p_company': widget.companyId, 'p_on': engine});
      } else {
        await supabase.rpc('set_company_shift_rules', params: {
          'p_company': widget.companyId,
          'p_strict_start': start ?? r.strictStart,
          'p_strict_end': end ?? r.strictEnd,
        });
      }
      await _load();
      if (mounted) toast(context, 'Guardado');
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revise la conexión e intente de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _r;
    if (r == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: _failed
            ? Row(children: [
                const Expanded(child: Text('No se pudieron leer las reglas de la empresa.', style: TextStyle(color: AppColors.muted))),
                TextButton(onPressed: _load, child: const Text('Reintentar')),
              ])
            : const LinearProgressIndicator(),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Reglas de la empresa', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
      const SizedBox(height: 4),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Motor nuevo de alertas'),
        subtitle: Text(r.newEngine
            ? 'Encendido: alertas con un solo número de caso por incidente y cierre completo.'
            : 'Apagado: esta empresa usa el sistema viejo de alertas.'),
        value: r.newEngine,
        onChanged: _busy ? null : (v) => _set(engine: v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Inicio de turno estricto'),
        subtitle: Text(r.strictStart
            ? 'Encendido: sin GPS en el puesto, el guarda solo inicia turno con selfie.'
            : 'Apagado: el guarda puede iniciar turno aunque el GPS no lo ubique en el puesto.'),
        value: r.strictStart,
        onChanged: _busy ? null : (v) => _set(start: v),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Fin de turno estricto'),
        subtitle: Text(r.strictEnd
            ? 'Encendido: si el turno termina sin entregar el puesto, sale el aviso amarillo "No entregó el puesto".'
            : 'Apagado: no sale el aviso amarillo. La alerta roja "Puesto sin guarda" sale igual.'),
        value: r.strictEnd,
        onChanged: _busy ? null : (v) => _set(end: v),
      ),
      if (r.alwaysOn.isNotEmpty) ...[
        const SizedBox(height: 4),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.muted),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Siempre encendidas, sin interruptor: ${r.alwaysOn.join(', ')}.',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ),
        ]),
      ],
    ]);
  }
}
