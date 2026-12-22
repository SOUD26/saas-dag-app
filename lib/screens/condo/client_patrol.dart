// Pestaña "Rondas" de la cuenta del cliente (contrato de rondas v1.2, P2). Lo que se muestra lo decide la base de
// datos (client_patrol_day) según lo que eligió el administrador de la empresa de seguridad para este sitio:
//   * Resumen (por defecto): "Rondas de hoy: 5 de 6 hechas".
//   * Detalle: además la hora, los puntos y la foto de cada ronda. Nunca el nombre del guarda.
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel, Pill;
import 'condo_data.dart';

/// Página propia (desde el inicio del cliente), con la misma pestaña.
Future<void> openClientPatrol(BuildContext context, {required String siteId, required String siteName}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => Scaffold(appBar: AppBar(title: Text('Rondas · $siteName')), body: ClientPatrolTab(siteId: siteId))));

class ClientPatrolTab extends StatefulWidget {
  const ClientPatrolTab({super.key, required this.siteId, this.testData});
  final String siteId;

  /// Solo para pruebas de pantalla: respuesta fija en lugar de llamar al servidor.
  @visibleForTesting
  final Map<String, dynamic>? testData;

  @override
  State<ClientPatrolTab> createState() => _ClientPatrolTabState();
}

class _ClientPatrolTabState extends State<ClientPatrolTab> {
  Map<String, dynamic>? _data;
  final LoadState _state = LoadState();
  int _back = 0; // días hacia atrás desde hoy (0 = hoy)
  final _urls = <String, String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  DateTime get _day {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day).subtract(Duration(days: _back));
  }

  String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    if (widget.testData != null) {
      setState(() {
        _data = widget.testData;
        _state.ok();
      });
      return;
    }
    try {
      final r = await supabase.rpc('client_patrol_day', params: {'p_site': widget.siteId, 'p_day': _iso(_day)});
      final m = Map<String, dynamic>.from(r as Map);
      // Fotos: enlaces firmados de 10 minutos (el bucket es privado; el servidor decide si este cliente las ve).
      for (final round in (m['rounds'] as List? ?? const [])) {
        for (final p in ((round as Map)['points'] as List? ?? const [])) {
          final path = (p as Map)['photo'] as String?;
          if (path == null || _urls.containsKey(path)) continue;
          try {
            _urls[path] = await supabase.storage.from('patrol_photos').createSignedUrl(path, 600);
          } catch (_) {
            // La foto se dice abajo que no cargó; la ronda se muestra igual.
          }
        }
      }
      if (!mounted) return;
      setState(() {
        _data = m;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  void _move(int delta) {
    final next = (_back + delta).clamp(0, 90);
    if (next == _back) return;
    setState(() {
      _back = next;
      _data = null;
      _state.reset();
    });
    _load();
  }

  String get _dayLabel => switch (_back) {
        0 => 'Hoy',
        1 => 'Ayer',
        _ => '${_day.day.toString().padLeft(2, '0')}/${_day.month.toString().padLeft(2, '0')}/${_day.year}',
      };

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return LayoutBuilder(builder: (context, box) {
      final side = ((box.maxWidth - 760) / 2).clamp(12.0, double.infinity);
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.fromLTRB(side, 12, side, 32), children: [
          Row(children: [
            IconButton(
                tooltip: 'Día anterior',
                onPressed: _back >= 90 ? null : () => _move(1),
                icon: const Icon(Icons.chevron_left_rounded)),
            Expanded(
                child: Text(_dayLabel,
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: 'Día siguiente',
                onPressed: _back == 0 ? null : () => _move(-1),
                icon: const Icon(Icons.chevron_right_rounded)),
          ]),
          const SizedBox(height: 6),
          LoadGate.card(
            load: _state,
            onRetry: _load,
            builder: (_) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _body(d ?? const {})),
          ),
        ]),
      );
    });
  }

  List<Widget> _body(Map<String, dynamic> d) {
    final done = (d['done'] as num?)?.toInt() ?? 0;
    final missed = (d['missed'] as num?)?.toInt() ?? 0;
    final pending = (d['pending'] as num?)?.toInt() ?? 0;
    final total = done + missed + pending;
    if (d['enabled'] != true && total == 0) {
      return const [EmptyState(Icons.directions_walk_rounded, 'Este sitio no tiene rondas. Pídalas a su empresa de seguridad.')];
    }
    final rounds = [for (final r in (d['rounds'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return [
      Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Rondas ${_back == 0 ? 'de hoy' : 'del día'}', style: const TextStyle(color: AppColors.muted)),
          Text(total == 0 ? (_state.good ? 'Todavía no hay rondas' : kNoData) : '$done de $total hechas',
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
          if (missed > 0) Text(missed == 1 ? '1 no se completó' : '$missed no se completaron', style: const TextStyle(color: AppColors.danger)),
          if (pending > 0) Text('$pending en curso', style: const TextStyle(color: AppColors.muted)),
        ]),
      ),
      const SizedBox(height: 10),
      if (d['view'] != 'detail')
        const Text('Su empresa de seguridad comparte el resumen de las rondas.',
            style: TextStyle(color: AppColors.muted, fontSize: 13))
      else
        for (final r in rounds) _round(r),
    ];
  }

  Widget _round(Map<String, dynamic> r) {
    final at = DateTime.tryParse('${r['due_at']}')?.toLocal();
    final points = [for (final p in (r['points'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
    final (label, color) = switch (r['status']) {
      'done' => ('Hecha', kOk),
      'missed' => ('No completada', AppColors.danger),
      _ => ('En curso', AppColors.muted),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text([if (at != null) timeOf(at), if (r['zone'] is String) r['zone']].join(' · '),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ),
            Text('${points.length} de ${r['total'] ?? points.length}  ', style: const TextStyle(color: AppColors.muted)),
            Pill(label, color),
          ]),
          for (final p in points) ...[
            const SizedBox(height: 6),
            Text(
              [
                '${p['name']}',
                if (DateTime.tryParse('${p['at']}') != null) timeOf(DateTime.parse('${p['at']}').toLocal()),
              ].join(' · '),
            ),
            if (p['photo'] != null && _urls[p['photo']] == null) const Text('Foto: $kNoData', style: TextStyle(color: AppColors.muted)),
            if (_urls[p['photo']] != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: GestureDetector(
                  onTap: () => showDialog<void>(
                    context: context,
                    builder: (ctx) => Dialog(child: InteractiveViewer(child: Image.network(_urls[p['photo']]!))),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.network(_urls[p['photo']]!, height: 140, width: double.infinity, fit: BoxFit.cover),
                  ),
                ),
              ),
          ],
        ]),
      ),
    );
  }
}
