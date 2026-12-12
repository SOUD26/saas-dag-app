import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast;
import 'site_data.dart' show siteDbError;

// "Tiempos de alertas" del sitio: cuánto debe pasar para que las alertas de presencia del guarda
// (GPS apagado, fuera del puesto, sin señales) pasen a naranja y a roja. Solo administrador y súper admin
// (RPC site_alert_timings / set_site_alert_timing / site_alert_timing_history). El servidor pone los límites
// y guarda quién cambió qué y cuándo. No toca el pánico ni la escalera de alarmas.

const _explain = {
  'gps': 'El guarda apagó el GPS del teléfono o quitó el permiso de ubicación.',
  'outside': 'El guarda salió del perímetro del sitio estando de turno.',
  'silent': 'El teléfono del guarda dejó de reportar (app cerrada, sin batería o sin señal).',
};

/// Tiempos que se ofrecen (en segundos); solo los que caben en los límites del servidor.
const _steps = [30, 60, 120, 180, 300, 420, 600, 900, 1200, 1800, 2400, 3600, 5400, 7200];

String fmtSeconds(int s) {
  if (s < 60) return '$s segundos';
  final m = s / 60;
  final txt = m == m.roundToDouble() ? m.round().toString() : m.toStringAsFixed(1);
  return m == 1 ? '1 minuto' : '$txt minutos';
}

class SiteAlertTimingsCard extends StatefulWidget {
  const SiteAlertTimingsCard({super.key, required this.siteId});
  final String siteId;

  @override
  State<SiteAlertTimingsCard> createState() => _SiteAlertTimingsCardState();
}

class _SiteAlertTimingsCardState extends State<SiteAlertTimingsCard> {
  List<Map<String, dynamic>>? _rows;
  List<Map<String, dynamic>> _history = const [];
  final Map<String, (int, int)> _draft = {};
  String? _busy;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('site_alert_timings', params: {'p_site': widget.siteId});
      final h = await supabase.rpc('site_alert_timing_history', params: {'p_site': widget.siteId});
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in (r as List<dynamic>)) Map<String, dynamic>.from(x as Map)];
        _history = [for (final x in (h as List<dynamic>)) Map<String, dynamic>.from(x as Map)];
        _draft.clear();
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _save(String kind, int? orange, int? red) async {
    setState(() => _busy = kind);
    try {
      await supabase.rpc('set_site_alert_timing',
          params: {'p_site': widget.siteId, 'p_kind': kind, 'p_orange_s': orange, 'p_red_s': red});
      if (mounted) {
        toast(context, orange == null ? 'Vuelve al tiempo normal.' : 'Tiempos guardados. Queda anotado quién los cambió.');
      }
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, siteDbError(e));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  List<int> _options(int min, int max, int current) {
    final l = [for (final s in _steps) if (s >= min && s <= max) s];
    if (!l.contains(current)) l..add(current)..sort();
    return l;
  }

  String _when(String iso) {
    final d = DateTime.parse(iso).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)} ${two(d.hour)}:${two(d.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Panel(
        child: Row(children: [
          const Expanded(child: Text('No se pudieron cargar los tiempos.')),
          TextButton(onPressed: _load, child: const Text('Reintentar')),
        ]),
      );
    }
    final rows = _rows;
    if (rows == null) {
      return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Padding(
        padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(
          'Cuánto tiempo debe pasar para que la alerta se ponga naranja (revisar) y después roja (actuar ya). '
          'Solo cambia este sitio. El pánico no se toca.',
          style: TextStyle(color: AppColors.muted),
        ),
      ),
      for (final r in rows) _kindCard(r),
      if (_history.isNotEmpty) ...[
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 6, 4, 8),
          child: Text('QUIÉN CAMBIÓ QUÉ',
              style: TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.8)),
        ),
        Panel(
          child: Column(children: [
            for (final h in _history)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: Text(
                      '${h['title']}: ${fmtSeconds((h['old_orange_s'] as num).toInt())} / ${fmtSeconds((h['old_red_s'] as num).toInt())}'
                      ' → ${fmtSeconds((h['new_orange_s'] as num).toInt())} / ${fmtSeconds((h['new_red_s'] as num).toInt())}',
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${h['actor_name'] ?? '—'} · ${_when(h['at'] as String)}',
                      style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                ]),
              ),
          ]),
        ),
      ],
    ]);
  }

  Widget _kindCard(Map<String, dynamic> r) {
    final kind = r['kind'] as String;
    final saved = ((r['orange_s'] as num).toInt(), (r['red_s'] as num).toInt());
    final cur = _draft[kind] ?? saved;
    final dirty = cur != saved;
    final custom = r['custom'] == true;
    final defO = (r['def_orange'] as num).toInt();
    final defR = (r['def_red'] as num).toInt();
    final oOpts = _options((r['min_orange'] as num).toInt(), (r['max_orange'] as num).toInt(), cur.$1);
    final rOpts = _options((r['min_red'] as num).toInt(), (r['max_red'] as num).toInt(), cur.$2)
        .where((s) => s >= cur.$1 + 300 || s == cur.$2)
        .toList();
    final invalid = cur.$2 < cur.$1 + 300;
    final busy = _busy == kind;

    Widget picker(String label, Color color, List<int> opts, int value, ValueChanged<int> on) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 10, height: 10, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
            ]),
            const SizedBox(height: 4),
            DropdownButton<int>(
              isExpanded: true,
              value: value,
              items: [for (final s in opts) DropdownMenuItem(value: s, child: Text(fmtSeconds(s)))],
              onChanged: busy ? null : (v) => v == null ? null : on(v),
            ),
          ]),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(r['title'] as String, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            Pill(custom ? 'Cambiado' : 'Normal', custom ? AppColors.orange : AppColors.muted),
          ]),
          const SizedBox(height: 4),
          Text(_explain[kind] ?? '', style: const TextStyle(color: AppColors.muted, fontSize: 13.5)),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            picker('Naranja a los', AppColors.orange, oOpts, cur.$1, (v) {
              var red = cur.$2;
              if (red < v + 300) {
                final next = _steps.where((s) => s >= v + 300 && s <= (r['max_red'] as num).toInt());
                if (next.isNotEmpty) red = next.first;
              }
              setState(() => _draft[kind] = (v, red));
            }),
            const SizedBox(width: 16),
            picker('Roja a los', AppColors.danger, rOpts, cur.$2, (v) => setState(() => _draft[kind] = (cur.$1, v))),
          ]),
          if (invalid)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('El rojo debe llegar al menos 5 minutos después del naranja.',
                  style: TextStyle(color: AppColors.danger, fontSize: 13)),
            ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(
                'Normal: ${fmtSeconds(defO)} / ${fmtSeconds(defR)}'
                '${custom && r['updated_by_name'] != null ? '\nÚltimo cambio: ${r['updated_by_name']}' : ''}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12.5),
              ),
            ),
            if (custom && !dirty)
              TextButton(onPressed: busy ? null : () => _save(kind, null, null), child: const Text('Volver al normal')),
            if (dirty) ...[
              TextButton(onPressed: busy ? null : () => setState(() => _draft.remove(kind)), child: const Text('Cancelar')),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: busy || invalid ? null : () => _save(kind, cur.$1, cur.$2),
                child: Text(busy ? 'Guardando…' : 'Guardar'),
              ),
            ],
          ]),
        ]),
      ),
    );
  }
}
