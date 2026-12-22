// Pestaña "Visitas" de la administración del residencial (rol client): historial de visitas de SU sitio.
// Solo lectura. El documento llega recortado a los últimos 4 caracteres y no hay fotos del DPI ni de la
// licencia: eso lo decide la base de datos (función client_visits), no esta pantalla.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill;
import '../guard/readers.dart' show fmtPlate;
import 'condo_data.dart';
import '../../util/clock.dart';

class ClientVisitsTab extends StatefulWidget {
  const ClientVisitsTab({super.key, required this.siteId});
  final String siteId;

  @override
  State<ClientVisitsTab> createState() => _ClientVisitsTabState();
}

const _periods = ['Todo', 'Hoy', '7 días', '30 días'];
const _limit = 200;

class _ClientVisitsTabState extends State<ClientVisitsTab> {
  final _q = TextEditingController();
  int _period = 2;
  List<Map<String, dynamic>>? _rows;
  final LoadState _state = LoadState();
  Timer? _debounce;
  int _req = 0;
  String? _asked;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  DateTime? _from() {
    final now = DateTime.now();
    switch (_period) {
      case 1:
        return DateTime(now.year, now.month, now.day);
      case 2:
        return now.subtract(const Duration(days: 7));
      case 3:
        return now.subtract(const Duration(days: 30));
    }
    return null;
  }

  Future<void> _search() async {
    final req = ++_req;
    // Otro filtro es otra pregunta: lo que se veía ya no la contesta.
    final asked = '$_period|${_q.text.trim()}';
    if (asked != _asked) setState(_state.reset);
    _asked = asked;
    try {
      final rows = await supabase.rpc('client_visits', params: {
        'p_site': widget.siteId,
        'p_q': _q.text.trim().isEmpty ? null : _q.text.trim(),
        'p_from': _from()?.toUtc().toIso8601String(),
        'p_limit': _limit,
      });
      if (!mounted || req != _req) return;
      setState(() {
        _rows = asList(rows);
        _state.ok();
      });
    } catch (_) {
      if (!mounted || req != _req) return;
      setState(_state.fail);
    }
  }

  void _typed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _search);
    setState(() {});
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  String _when(String iso) {
    final d = DateTime.parse(iso).toLocal();
    final now = DateTime.now();
    final today = d.year == now.year && d.month == now.month && d.day == now.day;
    return '${today ? 'hoy' : '${_two(d.day)}/${_two(d.month)}/${d.year}'} ${timeOf(d)}';
  }

  String _hm(String iso) {
    final d = DateTime.parse(iso).toLocal();
    return timeOf(d);
  }

  String _doc(Map<String, dynamic> r) {
    final last4 = r['doc_last4'] as String?;
    if (last4 == null || last4.isEmpty) return '';
    final kind = switch (r['doc_kind']) {
      'dpi' => 'DPI',
      'license' => 'Licencia',
      'passport' => 'Pasaporte',
      _ => 'Documento',
    };
    return '$kind terminado en $last4';
  }

  Widget _visit(Map<String, dynamic> r) {
    final plate = r['plate'] as String?;
    final name = r['person_name'] as String?;
    final company = r['company_name'] as String?;
    final dest = r['destination'] as String?;
    final kind = r['kind'] as String?;
    final inside = r['status'] == 'inside';
    final entered = r['entered_at'] as String;
    final exited = r['exited_at'] as String?;
    final title = plate != null && plate.isNotEmpty ? fmtPlate(plate) : (name ?? 'Persona');
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Panel(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(
                kind == 'pedestrian'
                    ? Icons.directions_walk_rounded
                    : (kind == 'motorcycle' ? Icons.two_wheeler_rounded : Icons.directions_car_rounded),
                color: AppColors.navy,
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
              if (inside) const Pill('Dentro', AppColors.navy),
            ]),
            if (plate != null && plate.isNotEmpty && name != null && name.isNotEmpty) Text(name),
            if (_doc(r).isNotEmpty) Text(_doc(r), style: const TextStyle(color: AppColors.muted)),
            if ((company ?? '').isNotEmpty || (dest ?? '').isNotEmpty)
              Text([if ((company ?? '').isNotEmpty) company!, if ((dest ?? '').isNotEmpty) '→ $dest'].join(' ')),
            const SizedBox(height: 2),
            Text(
              'Entró ${_when(entered)}${exited != null ? ' · Salió ${_hm(exited)}' : ''}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Map<String, dynamic>>[];
    return LayoutBuilder(builder: (context, box) {
      final side = ((box.maxWidth - 760) / 2).clamp(12.0, double.infinity);
      return RefreshIndicator(
        onRefresh: _search,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(side, 12, side, 32),
          children: [
            TextField(
              controller: _q,
              textInputAction: TextInputAction.search,
              onChanged: _typed,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'Buscar por placa, nombre, empresa o destino',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _q.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Borrar búsqueda',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _q.clear();
                          _search();
                          setState(() {});
                        },
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              for (var i = 0; i < _periods.length; i++)
                ChoiceChip(
                  label: Text(_periods[i]),
                  selected: _period == i,
                  onSelected: (_) {
                    setState(() => _period = i);
                    _search();
                  },
                ),
            ]),
            const SizedBox(height: 10),
            LoadGate.card(
              load: _state,
              onRetry: _search,
              builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (rows.isEmpty)
                  const Padding(padding: EdgeInsets.all(24), child: NoneText('No hay visitas con ese filtro.')),
                if (rows.length >= _limit)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('Se muestran las $_limit más recientes. Afine la búsqueda o el período.',
                        style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                  ),
                for (final r in rows) _visit(r),
              ]),
            ),
          ],
        ),
      );
    });
  }
}
