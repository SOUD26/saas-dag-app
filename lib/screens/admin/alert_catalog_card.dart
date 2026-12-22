import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import 'admin_ui.dart' show Panel, Pill;

/// Panel "Alertas y tiempos" del motor nuevo de alertas (contrato v2 §2), SOLO LECTURA en el paso 2.
///
/// Muestra cada tipo de alerta: nivel con que nace, si se puede apagar (candado en los que protegen al guarda),
/// el tiempo de hoy con su mínimo y máximo, y a quién pasa la alarma. No tiene botones para cambiar nada a propósito:
/// ningún reloj lee todavía estos tiempos (eso llega con el reloj único, paso 4), y un tiempo editable que no cambia
/// nada sería un control falso (regla del proyecto). Datos: RPC `alert_catalog` (administrador y súper admin).
class AlertCatalogCard extends StatefulWidget {
  const AlertCatalogCard({super.key, this.testRows});

  /// Solo para pruebas de diseño: tipos ya cargados, sin servidor.
  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;

  @override
  State<AlertCatalogCard> createState() => _AlertCatalogCardState();
}

class _AlertCatalogCardState extends State<AlertCatalogCard> {
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    if (widget.testRows != null) {
      _rows = widget.testRows;
      _state.ok();
      _open = true;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('alert_catalog');
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in r as List) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  static String _min(num? v) {
    if (v == null) return '';
    if (v < 1) return '${(v * 60).round()} s';
    return v == v.roundToDouble() ? '${v.toInt()} min' : '$v min';
  }

  static (String, Color) _level(String? l) => switch (l) {
        'red' => ('Roja', AppColors.danger),
        'orange' => ('Naranja', AppColors.orange),
        _ => ('Cuando se pueda', AppColors.yellow),
      };

  static String _who(String a) => switch (a) {
        'supervisor' => 'supervisor',
        'monitoreo' => 'monitoreo',
        _ => 'administrador',
      };

  /// "Supervisor y monitoreo → administrador a los 5 min"
  static String _ladder(List steps) {
    final groups = <List<Map>>[];
    for (final s in steps.cast<Map>()) {
      if (s['parallel'] == true && groups.isNotEmpty) {
        groups.last.add(s);
      } else {
        groups.add([s]);
      }
    }
    final parts = <String>[];
    num acc = 0;
    for (final g in groups) {
      final names = g.map((s) => _who(s['audience'] as String)).join(' y ');
      parts.add(acc == 0 ? 'al instante: $names' : 'a los ${_min(acc)}: $names');
      final mins = g.map((s) => s['minutes'] as num?).whereType<num>();
      if (mins.isEmpty) break;
      acc += mins.reduce((a, b) => a > b ? a : b);
    }
    return 'Alarma ${parts.join(' → ')}';
  }

  Widget _type(Map<String, dynamic> r) {
    final (lvl, color) = _level(r['level'] as String?);
    final locked = r['can_disable'] == false;
    final today = r['today_min'] as num?;
    final floor = r['floor_min'] as num?;
    final max = r['max_min'] as num?;
    final steps = (r['steps'] as List?) ?? const [];
    final times = [
      if (today != null) 'Hoy: ${_min(today)}',
      if (floor != null) 'mínimo ${_min(floor)}',
      if (max != null) 'máximo ${_min(max)}',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Text((r['label'] as String?) ?? '', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          const SizedBox(width: 8),
          Pill(lvl, color),
        ]),
        if (locked)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Row(children: [
              Icon(Icons.lock_rounded, size: 14, color: AppColors.muted),
              SizedBox(width: 4),
              Expanded(
                child: Text('Protege al guarda, no se puede apagar',
                    style: TextStyle(color: AppColors.muted, fontSize: 12)),
              ),
            ]),
          ),
        if (times.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${r['timer_label'] ?? 'Tiempo'}. $times',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
        if (r['alarm'] == true && steps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(_ladder(steps), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          )
        else if (r['alarm'] != true)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text('Se ve en la bandeja, no suena', style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (_state.failed) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: StaleStrip.card(since: _state.at, what: 'alertas y tiempos', onRetry: _load),
      );
    }
    if (rows == null || rows.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Row(children: [
              const Icon(Icons.tune_rounded, color: AppColors.navy),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Alertas y tiempos', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  Text('${rows.length} tipos de alerta. Solo para consultar por ahora.',
                      style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                ]),
              ),
              Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.muted),
            ]),
          ),
          if (_open) ...[
            const SizedBox(height: 8),
            const Text(
                'Estos tiempos los usará el motor nuevo de alertas. Mientras tanto, los que mandan son los de "Escalado de alertas" y los tiempos de cada sitio. Cambiarlos desde aquí llega con el motor nuevo.',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
            const Divider(height: 20),
            for (final r in rows) _type(r),
          ],
        ]),
      ),
    );
  }
}
