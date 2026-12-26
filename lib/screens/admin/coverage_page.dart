import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';
import 'admin_ui.dart';
import '../../util/clock.dart';

/// Relevos cubiertos: quién cubrió un puesto porque el relevo no llegó, cuánto tiempo y a quién le tocaba.
/// Base para el futuro módulo de planilla. A propósito no dice "horas extra": la empresa decide si
/// las paga o si el guarda que faltó las repone.
Future<void> openCoveragePage(BuildContext context, AdminData d) {
  return Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => CoveragePage(d: d)));
}

class CoveragePage extends StatefulWidget {
  const CoveragePage({super.key, required this.d});
  final AdminData d;

  @override
  State<CoveragePage> createState() => _CoveragePageState();
}

class _CoveragePageState extends State<CoveragePage> {
  int _days = 30;
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final days = _days;
    try {
      final since = DateTime.now().toUtc().subtract(Duration(days: _days)).toIso8601String();
      var q = supabase
          .from('shift_coverages')
          .select('id, site_id, post_id, kind, started_at, ended_at, covering_id, missing_guard_id, note, '
              'covering:profiles!shift_coverages_covering_id_fkey(full_name), '
              'missing:profiles!shift_coverages_missing_guard_id_fkey(full_name), '
              'site_posts(name)')
          .gte('started_at', since);
      final cid = widget.d.companyId;
      if (cid != null) q = q.eq('company_id', cid);
      final rows = await q.primeroLoMasNuevo('started_at').limit(500);
      if (!mounted || days != _days) return; // ya se eligió otro período
      setState(() {
        _rows = [for (final r in rows) Map<String, dynamic>.from(r)];
        _state.ok();
      });
    } catch (_) {
      if (mounted && days == _days) setState(_state.fail);
    }
  }

  static int _minutes(Map<String, dynamic> r) {
    final a = DateTime.parse(r['started_at'] as String);
    final b = r['ended_at'] == null ? DateTime.now().toUtc() : DateTime.parse(r['ended_at'] as String);
    final m = b.difference(a).inMinutes;
    return m < 0 ? 0 : m;
  }

  static String _dur(int m) {
    final h = m ~/ 60;
    final r = m % 60;
    if (h == 0) return '$r min';
    return r == 0 ? '$h h' : '$h h $r min';
  }

  static String _name(Map<String, dynamic> r, String key) =>
      r[key] is Map ? ((r[key] as Map)['full_name'] as String? ?? '—') : '—';

  static String _two(int n) => n.toString().padLeft(2, '0');
  static String _when(String iso) {
    final d = DateTime.parse(iso).toLocal();
    return '${_two(d.day)}/${_two(d.month)} ${timeOf(d)}';
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    final covered = <String, int>{};
    final owed = <String, int>{};
    final names = <String, String>{};
    for (final r in rows) {
      final m = _minutes(r);
      final c = r['covering_id'] as String;
      covered[c] = (covered[c] ?? 0) + m;
      names[c] = _name(r, 'covering');
      final miss = r['missing_guard_id'] as String?;
      if (miss != null) {
        owed[miss] = (owed[miss] ?? 0) + m;
        names[miss] = _name(r, 'missing');
      }
    }
    final people = {...covered.keys, ...owed.keys}.toList()..sort((a, b) => names[a]!.compareTo(names[b]!));

    return Scaffold(
      appBar: AppBar(title: const Text('Relevos cubiertos')),
      body: RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Wrap(spacing: 8, children: [
                    for (final n in const [7, 30, 90])
                      ChoiceChip(
                        label: Text('$n días'),
                        selected: _days == n,
                        onSelected: (_) {
                          setState(() {
                            _days = n;
                            _rows = null;
                            _state.reset();
                          });
                          _load();
                        },
                      ),
                  ]),
                  const SizedBox(height: 8),
                  const Text(
                    'Tiempo que cada persona cubrió un puesto porque el relevo no llegó, y tiempo que le cubrieron a quien faltó. '
                    'Sirve para la planilla: la empresa decide si se paga o se repone.',
                    style: TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  LoadGate.card(load: _state, onRetry: _load, builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (rows.isEmpty)
                    const Panel(child: EmptyState(Icons.verified_rounded, 'Ningún relevo cubierto en este período.'))
                  else ...[
                    const SectionHead('Por persona'),
                    Panel(
                      child: Column(children: [
                        for (final p in people)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(children: [
                              Expanded(child: Text(names[p]!, style: const TextStyle(fontWeight: FontWeight.w700))),
                              if ((covered[p] ?? 0) > 0) Pill('Cubrió ${_dur(covered[p]!)}', kOk),
                              if ((covered[p] ?? 0) > 0 && (owed[p] ?? 0) > 0) const SizedBox(width: 6),
                              if ((owed[p] ?? 0) > 0) Pill('Le cubrieron ${_dur(owed[p]!)}', kWarn),
                            ]),
                          ),
                      ]),
                    ),
                    const SizedBox(height: 16),
                    const SectionHead('Detalle'),
                    for (final r in rows)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Panel(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${_name(r, 'covering')} cubrió ${_dur(_minutes(r))}'
                                '${r['ended_at'] == null ? ' (sigue cubriendo)' : ''}',
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                              Text(
                                '${widget.d.siteName(r['site_id'] as String?)} · '
                                '${r['site_posts'] is Map ? (r['site_posts'] as Map)['name'] : 'Puesto'} · '
                                'desde ${_when(r['started_at'] as String)}'
                                '${r['ended_at'] == null ? '' : ' hasta ${_when(r['ended_at'] as String)}'}',
                                style: const TextStyle(color: AppColors.muted, fontSize: 13),
                              ),
                              Text(
                                '${r['kind'] == 'supervisor' ? 'Cubrió el supervisor' : 'Siguió el mismo guarda'}'
                                ' · le tocaba a ${r['missing_guard_id'] == null ? 'nadie programado' : _name(r, 'missing')}',
                                style: const TextStyle(color: AppColors.muted, fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  ])),
                ],
              ),
            ),
    );
  }
}
