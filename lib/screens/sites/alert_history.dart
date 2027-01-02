import 'package:flutter/material.dart';

import '../../alerts/alert_live.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/live_page.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/ritmo.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show kOk;
import 'alert_chat.dart';
import '../../alerts/alert_fault.dart';
import 'case_panel.dart' show roleLabel, consequenceLabel, consequenceStateLabel, consequenceStateColor;
import 'site_data.dart' show kOrange;

/// Tipo de alerta a partir del título: sin la parte variable (nombre, hora).
String alertTypeOfTitle(String title) {
  var t = title;
  for (final sep in [':', ' · ']) {
    final i = t.indexOf(sep);
    // Solo se corta si lo que queda es una frase ("Supervisor sin actividad"), no una palabra suelta.
    if (i > 0 && t.substring(0, i).trim().contains(' ')) t = t.substring(0, i);
  }
  return t.trim();
}

/// Expedientes: todos los casos (alertas) con su estado, resultado y quién los atendió.
/// Lo usan monitoreo, supervisor (solo sus sitios) y administración, con los mismos filtros:
/// sitio, quién atendió, guarda, estado, resultado, tipo de falta y fechas.
/// Nada se borra: el historial no se limpia, las fechas filtran.
class AlertHistoryPage extends StatefulWidget {
  const AlertHistoryPage({super.key, this.siteId, this.title = 'Expedientes'});
  final String? siteId;
  final String title;

  @override
  State<AlertHistoryPage> createState() => _AlertHistoryPageState();
}

class _AlertHistoryPageState extends State<AlertHistoryPage> with LivePage<AlertHistoryPage> {
  int _minutes = 0;

  @override
  Duration get liveGap => Every.history;

  /// La vuelta del minuto es el respaldo sin conexión en vivo: aquí basta una de cada [Every.slowPartsRound].
  @override
  bool liveMark(LiveWhy why) => why != LiveWhy.minute || ++_minutes % Every.slowPartsRound == 0;

  List<Map<String, dynamic>>? _rows;
  final LoadState _loadState = LoadState();

  late DateTimeRange _range;
  String? _site;
  String? _who; // quien atendió o cerró
  String? _guard;
  String? _state; // open | escalated | closed
  String? _outcome; // justified | fault | none
  String? _fault;
  String? _type; // tipo de alerta
  bool _reviewOnly = false;
  bool _consOnly = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _range = DateTimeRange(start: DateTime(now.year, now.month, now.day).subtract(const Duration(days: 30)), end: now);
    liveNow();
  }

  @override
  Future<bool> liveLoad() async {
    final range = _range;
    Future<List<Map<String, dynamic>>> ask() async {
      final res = await supabase.rpc('case_files', params: {
        'p_from': range.start.toUtc().toIso8601String(),
        'p_to': DateTime(range.end.year, range.end.month, range.end.day, 23, 59, 59).toUtc().toIso8601String(),
        'p_limit': 1500,
      });
      return [for (final r in (res as List)) Map<String, dynamic>.from(r as Map)];
    }

    final r = await loadPart(ask());
    if (!mounted || range != _range) return true; // ya se eligieron otras fechas
    setState(() {
      if (r.ok) {
        _rows = r.or(const []);
        _loadState.ok();
      } else {
        _loadState.fail();
      }
    });
    return r.ok;
  }

  Future<void> _pickRange() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2026, 1, 1),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: _range,
      helpText: 'Fechas de los casos',
      saveText: 'Aplicar',
    );
    if (r != null) {
      setState(() {
        _range = r;
        _rows = null;
        _loadState.reset();
      });
      live.renew();
    }
  }

  void _preset(int days, {bool month = false}) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final start = month
        ? DateTime(now.year, now.month, 1)
        : days == 7
            ? today.subtract(Duration(days: today.weekday - 1))
            : today;
    setState(() {
      _range = DateTimeRange(start: start, end: now);
      _rows = null;
      _loadState.reset();
    });
    live.renew();
  }

  List<Map<String, dynamic>> get _filtered {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    return [
      for (final r in rows)
        if ((widget.siteId == null || r['site_id'] == widget.siteId) &&
            (_site == null || r['site_name'] == _site) &&
            (_guard == null || r['guard_name'] == _guard) &&
            (_who == null || r['first_response_name'] == _who || r['closed_name'] == _who) &&
            (_state == null || r['case_state'] == _state) &&
            (_outcome == null ||
                (_outcome == 'none' ? r['case_outcome'] == null : r['case_outcome'] == _outcome)) &&
            (_fault == null || r['fault_type'] == _fault) &&
            (_type == null || alertTypeOfTitle((r['title'] as String?) ?? '') == _type) &&
            (!_reviewOnly || r['undecided'] == true) &&
            (!_consOnly || _needsConsequence(r)))
          r,
    ];
  }

  bool _needsConsequence(Map<String, dynamic> r) =>
      r['case_state'] == 'closed' && r['case_outcome'] == 'fault' && r['guard_id'] != null && r['cons_state'] == null;

  List<String> _opts(String key, {bool Function(Map<String, dynamic>)? where, List<String> alt = const []}) {
    final s = <String>{};
    for (final r in _rows ?? const <Map<String, dynamic>>[]) {
      if (where != null && !where(r)) continue;
      for (final k in [key, ...alt]) {
        final v = r[k];
        if (v is String && v.isNotEmpty) s.add(v);
      }
    }
    return s.toList()..sort();
  }

  Widget _dd(String label, String? value, Map<String, String> options, ValueChanged<String?> on) {
    return SizedBox(
      width: 190,
      child: DropdownButtonFormField<String?>(
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: [
          const DropdownMenuItem<String?>(value: null, child: Text('Todos')),
          for (final e in options.entries) DropdownMenuItem<String?>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => setState(() => on(v)),
      ),
    );
  }

  String _d(DateTime t) => '${t.day.toString().padLeft(2, '0')}/${t.month.toString().padLeft(2, '0')}/${t.year}';

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    final list = _filtered;
    final people = _opts('first_response_name',
        where: (r) => r['first_response_role'] == 'supervisor' || r['first_response_role'] == 'monitor' || r['first_response_role'] == 'admin',
        alt: const []);
    for (final r in rows) {
      final n = r['closed_name'];
      if (n is String && n.isNotEmpty && r['closed_role'] != 'system' && !people.contains(n)) people.add(n);
    }
    people.sort();
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      // Las fechas quedan siempre a mano: si un período grande no carga, se puede elegir uno más corto.
      body: RefreshIndicator(
                  onRefresh: liveNow,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        ActionChip(label: const Text('Hoy'), onPressed: () => _preset(1)),
                        ActionChip(label: const Text('Esta semana'), onPressed: () => _preset(7)),
                        ActionChip(label: const Text('Este mes'), onPressed: () => _preset(30, month: true)),
                      ]),
                      const SizedBox(height: 10),
                      Wrap(spacing: 8, runSpacing: 10, children: [
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(minimumSize: const Size(190, 48)),
                          onPressed: _pickRange,
                          icon: const Icon(Icons.date_range_rounded),
                          label: Text('${_d(_range.start)} – ${_d(_range.end)}'),
                        ),
                        if (widget.siteId == null)
                          _dd('Sitio', _site, {for (final s in _opts('site_name')) s: s}, (v) => _site = v),
                        _dd('Atendió / cerró', _who, {for (final s in people) s: s}, (v) => _who = v),
                        _dd('Guarda', _guard, {for (final s in _opts('guard_name')) s: s}, (v) => _guard = v),
                        _dd('Estado', _state, const {'open': 'Abierto', 'escalated': 'Escalado', 'closed': 'Cerrado'}, (v) => _state = v),
                        _dd('Resultado', _outcome, const {'justified': 'Justificada', 'fault': 'Falta del guarda', 'none': 'Sin resultado'},
                            (v) => _outcome = v),
                        _dd('Tipo de alerta', _type, {for (final t in {for (final r in rows) alertTypeOfTitle((r['title'] as String?) ?? '')}.where((t) => t.isNotEmpty).toList()..sort()) t: t},
                            (v) => _type = v),
                        _dd('Tipo de falta', _fault, faultTypes, (v) => _fault = v),
                        FilterChip(
                          label: const Text('Solo por revisar'),
                          selected: _reviewOnly,
                          onSelected: (v) => setState(() => _reviewOnly = v),
                        ),
                        FilterChip(
                          label: Text('Falta consecuencia (${rows.where(_needsConsequence).length})'),
                          selected: _consOnly,
                          onSelected: (v) => setState(() => _consOnly = v),
                        ),
                      ]),
                      const SizedBox(height: 10),
                      LoadGate.card(load: _loadState, onRetry: liveNow, builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text('${list.length} caso${list.length == 1 ? '' : 's'}${rows.length != list.length ? ' de ${rows.length}' : ''}',
                          style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      if (list.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 30),
                          child: Center(child: NoneText('No hay casos con estos filtros.')),
                        ),
                      for (final r in list) _tile(r),
                      ])),
                    ],
                  ),
                ),
    );
  }

  Widget _tile(Map<String, dynamic> a) {
    final state = a['case_state'] as String? ?? 'open';
    final fault = a['case_outcome'] == 'fault';
    final (String, Color) st = switch (state) {
      'closed' => ('Cerrado · ${closedLabel(a['case_outcome'] as String?, a['closed_role'] as String?, fault: 'Falta: ${faultLabel(a['fault_type'] as String?)}')}', fault ? AppColors.danger : kOk),
      // Si está por decidir lo contesta la base (private.fault_undecided), y va primero: es lo mismo que busca el filtro "Por revisar".
      _ when a['undecided'] == true => ('Por revisar · ${faultLabel(a['suggested_fault'] as String?)}', kOrange),
      'escalated' => (passedLabel(a), kOrange),
      _ => ('Abierto', AppColors.navy),
    };
    final created = DateTime.tryParse(a['created_at'] as String? ?? '');
    final first = DateTime.tryParse(a['first_response_at'] as String? ?? '');
    String resp = 'Sin atender';
    if (first != null && created != null) {
      final m = first.difference(created).inMinutes;
      resp = 'Atendida en ${m < 1 ? 'menos de 1 min' : '$m min'} por ${roleLabel(a['first_response_role'] as String?)} ${a['first_response_name'] ?? ''}';
    }
    final site = a['site_name'] as String?;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        isThreeLine: true,
        title: Text('${a['case_no'] != null ? '#${a['case_no']} · ' : ''}${a['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text([
            if (site != null) site,
            if (a['guard_name'] != null) a['guard_name'],
            chatTime(a['created_at'] as String?),
          ].join(' · ')),
          Text(st.$1, style: TextStyle(color: st.$2, fontWeight: FontWeight.w800)),
          if (fault && a['guard_id'] != null)
            Text(
                a['cons_state'] == null
                    ? 'Consecuencia: por decidir'
                    : 'Consecuencia: ${consequenceLabel(a['cons_kind'] as String?)} · ${consequenceStateLabel(a['cons_state'] as String?)}',
                style: TextStyle(color: consequenceStateColor(a['cons_state'] as String?), fontWeight: FontWeight.w700, fontSize: 13)),
          Text(
              '$resp${(a['reopen_count'] as num? ?? 0) > 0 ? ' · Reabierto ${a['reopen_count']}×' : ''}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () async {
          await openAlertChat(context, a['id'] as String, title: a['title'] as String?, site: site);
          if (mounted) await liveNow();
        },
      ),
    );
  }
}
