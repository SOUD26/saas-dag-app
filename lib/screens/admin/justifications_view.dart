import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart';
import '../sites/case_panel.dart' show changeCaseFlow, roleLabel;
import 'admin_ui.dart';
import '../../util/clock.dart';

/// Una justificación de una alerta de presencia (fuera del puesto, GPS apagado, sin señales) hecha por una persona.
/// Vale 30 minutos; si la condición sigue, sale una alerta nueva. Aquí el administrador las ve con calma, una a una.
class Justification {
  Justification(this.m);
  final Map<String, dynamic> m;

  String get id => m['id'] as String;
  String get alertId => m['alert_id'] as String;
  String get kind => (m['kind'] as String?) ?? 'Alerta';
  String? get siteId => m['site_id'] as String?;
  String get siteName => (m['site_name'] as String?) ?? 'Sitio';
  String get guardName => (m['guard_name'] as String?) ?? 'Guarda';
  String? get byId => m['justified_by'] as String?;
  String get byName => (m['justified_name'] as String?) ?? 'Alguien';
  String get byRole => roleLabel(m['justified_role'] as String?);
  String get note => (m['note'] as String?) ?? '';
  DateTime get at => DateTime.parse(m['justified_at'] as String).toLocal();
  DateTime get expires => DateTime.parse(m['expires_at'] as String).toLocal();
  int get minutes => (m['duration_min'] as num?)?.toInt() ?? 0;
  String get state => (m['state'] as String?) ?? 'vencida';
  int? get caseNo => (m['case_no'] as num?)?.toInt();
  bool get reappeared => m['reappeared_alert_id'] != null;
  String? get reviewedName => m['reviewed_name'] as String?;

  /// Falta que el administrador la mire.
  bool get toReview => state != 'confirmada' && state != 'rectificada';
}

Future<List<Justification>> loadJustifications({int days = 30}) async {
  final from = DateTime.now().subtract(Duration(days: days)).toUtc().toIso8601String();
  final res = await supabase.rpc('presence_justifications_list', params: {'p_from': from, 'p_limit': 500});
  return [for (final r in (res as List)) Justification(Map<String, dynamic>.from(r as Map))];
}

/// Pestaña "Justificaciones": todo en gris y tranquilo (no son alertas). Arriba un resumen; abajo la lista,
/// con Confirmar o Rectificar en cada una.
class JustificationsView extends StatefulWidget {
  const JustificationsView({super.key, required this.items, required this.load, required this.onRetry, required this.onChanged});
  final List<Justification>? items;
  final LoadState load;
  final Future<void> Function() onRetry, onChanged;

  @override
  State<JustificationsView> createState() => _JustificationsViewState();
}

class _JustificationsViewState extends State<JustificationsView> {
  String _state = 'review'; // review | all | confirmed | rectified
  String? _site;
  String? _by;
  String? _busy;

  Future<void> _confirm(Justification j) async {
    setState(() => _busy = j.id);
    try {
      await supabase.rpc('presence_justification_confirm', params: {'p_id': j.id});
      if (mounted) toast(context, 'Confirmada. Queda su nombre y la hora.');
      await widget.onChanged();
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Intente de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _rectify(Justification j) async {
    final ok = await changeCaseFlow(context, j.alertId, hasGuard: true, outcome: 'justified');
    if (ok) await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final all = widget.items;
    if (all == null) {
      return Padding(
        padding: const EdgeInsets.all(28),
        child: FirstLoad(load: widget.load, onRetry: widget.onRetry),
      );
    }
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayCount = all.where((j) => j.at.isAfter(today)).length;
    final pending = all.where((j) => j.toReview).length;
    final byCount = <String, int>{};
    for (final j in all) {
      byCount['${j.byName} (${j.byRole})'] = (byCount['${j.byName} (${j.byRole})'] ?? 0) + 1;
    }
    final top = byCount.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final sites = {for (final j in all) if (j.siteId != null) j.siteId!: j.siteName};
    final people = {for (final j in all) if (j.byId != null) j.byId!: j.byName};

    bool matches(Justification j) {
      if (_site != null && j.siteId != _site) return false;
      if (_by != null && j.byId != _by) return false;
      switch (_state) {
        case 'review':
          return j.toReview;
        case 'confirmed':
          return j.state == 'confirmada';
        case 'rectified':
          return j.state == 'rectificada';
      }
      return true;
    }

    final list = all.where(matches).toList();
    final good = widget.load.good;
    return LoadScope(good: good, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.load.failed) ...[
        StaleStrip.card(since: widget.load.at, onRetry: widget.onRetry),
        const SizedBox(height: 10),
      ],
      Panel(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Lo que el supervisor justificó', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          const SizedBox(height: 4),
          const Text(
            'Una justificación vale 30 minutos. Si el guarda sigue igual, la alerta vuelve a salir sola. '
            'Aquí las revisa con calma: confírmela si está de acuerdo o rectifíquela si no.',
            style: TextStyle(color: AppColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 18, runSpacing: 6, children: [
            _Stat(countText(todayCount, good: good), 'hoy'),
            _Stat(countText(pending, good: good), 'por revisar'),
            _Stat(countText(all.length, good: good), 'en 30 días'),
          ]),
          if (top.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text('Quién más justifica (30 días)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            for (final e in top.take(3))
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text('${e.key} · ${e.value} ${e.value == 1 ? 'vez' : 'veces'}', style: const TextStyle(fontSize: 13)),
              ),
          ],
        ]),
      ),
      const SizedBox(height: 10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final e in const {'review': 'Por revisar', 'all': 'Todas', 'confirmed': 'Confirmadas', 'rectified': 'Rectificadas'}.entries)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(e.value),
                selected: _state == e.key,
                onSelected: (_) => setState(() => _state = e.key),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 6),
      Row(children: [
        Expanded(child: _Pick(label: 'Sitio', value: _site, options: sites, onChanged: (v) => setState(() => _site = v))),
        const SizedBox(width: 8),
        Expanded(child: _Pick(label: 'Quién justificó', value: _by, options: people, onChanged: (v) => setState(() => _by = v))),
      ]),
      const SizedBox(height: 10),
      if (list.isEmpty)
        EmptyState(
          Icons.fact_check_outlined,
          _state == 'review' ? 'Nada por revisar. Todas las justificaciones están revisadas.' : 'No hay justificaciones con este filtro.',
        )
      else
        for (final j in list) _JustCard(j: j, busy: _busy == j.id, onConfirm: () => _confirm(j), onRectify: () => _rectify(j)),
    ]));
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.value, this.label);
  final String value;
  final String label;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Text(value, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 22)),
        const SizedBox(width: 5),
        Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      ]);
}

class _Pick extends StatelessWidget {
  const _Pick({required this.label, required this.value, required this.options, required this.onChanged});
  final String label;
  final String? value;
  final Map<String, String> options;
  final ValueChanged<String?> onChanged;
  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String?>(
      isExpanded: true,
      initialValue: options.containsKey(value) ? value : null,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: [
        const DropdownMenuItem<String?>(value: null, child: Text('Todos')),
        for (final e in options.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
      ],
      onChanged: onChanged,
    );
  }
}

class _JustCard extends StatelessWidget {
  const _JustCard({required this.j, required this.busy, required this.onConfirm, required this.onRectify});
  final Justification j;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onRectify;

  String get _status {
    switch (j.state) {
      case 'confirmada':
        return 'Confirmada${j.reviewedName == null ? '' : ' por ${j.reviewedName}'}';
      case 'rectificada':
        return 'Rectificada';
      case 'reaparecio':
        return 'Venció y la alerta volvió a salir';
      case 'vigente':
        return 'Vigente hasta las ${timeOf(j.expires)}';
      default:
        return 'Venció; la condición ya había terminado';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${j.caseNo != null ? '#${j.caseNo} · ' : ''}${j.kind}', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text('${j.guardName} · ${j.siteName}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 6),
          Text('Justificó ${j.byName} (${j.byRole}) · ${agoFrom(j.at)} · duró ${j.minutes} min', style: const TextStyle(fontSize: 13)),
          if (j.note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text('Motivo: ${j.note}', style: const TextStyle(fontSize: 13)),
            ),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: Pill(_status, AppColors.muted)),
          if (j.toReview) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: FilledButton(style: smallBtn(), onPressed: busy ? null : onConfirm, child: const Text('Confirmar'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(style: smallOutline(), onPressed: busy ? null : onRectify, child: const Text('Rectificar'))),
            ]),
          ],
        ]),
      ),
    );
  }
}
