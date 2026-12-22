import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import '../../widgets/load_state.dart';

/// Cómo se marcó la llegada en un sitio sin GPS (contrato de turnos R18): "Llegó con QR 6:02 · última ubicación a 340 m, hace
/// 4 min". También la que entró cuando ya no contaba, con el porqué. En los demás turnos no aparece nada.
class ShiftEntryScans extends StatefulWidget {
  const ShiftEntryScans({super.key, required String this.shiftId}) : siteId = null;

  /// Las últimas llegadas de un sitio, para la tarjeta del QR (solo administrador).
  const ShiftEntryScans.ofSite({super.key, required String this.siteId}) : shiftId = null;
  final String? shiftId;
  final String? siteId;

  @override
  State<ShiftEntryScans> createState() => _ShiftEntryScansState();
}

class _ShiftEntryScansState extends State<ShiftEntryScans> {
  List<Map<String, dynamic>> _rows = const [];
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = widget.shiftId != null
          ? await supabase.rpc('shift_entry_scans', params: {'p_shift': widget.shiftId})
          : await supabase.rpc('site_entry_scans', params: {'p_site': widget.siteId});
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in (r as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (e) {
      debugPrint('Llegada con QR: no se pudo cargar ($e)');
      if (mounted) setState(_state.fail);
    }
  }

  String _lineOf(Map<String, dynamic> x) {
    final at = DateTime.parse('${x['at']}').toLocal();
    final got = DateTime.tryParse('${x['received_at']}')?.toLocal();
    final late = x['late'] as String?;
    final badClock = x['clock_bad'] == true;
    // Se hizo sin internet: también se dice cuándo se supo.
    final delayed = got != null && (late != null || got.difference(at) >= const Duration(minutes: 5));
    final when = widget.siteId == null ? timeOf : fmtDayTime;
    final how = switch (x['mode']) {
      'qr' => 'con QR',
      'no_qr' => 'sin leer el QR',
      _ => 'sin QR (su app no estaba actualizada)',
    };
    return '${x['name'] ?? 'Sin nombre'} llegó $how ${when(at)}${x['what'] == 'cover' ? ' a cubrir' : ''} · ${x['place']}'
        '${delayed ? ' · el aviso entró ${when(got)}' : ''}${late == null ? '' : ', cuando $late: no contó'}'
        '${badClock ? ' · hora del aviso: el reloj del teléfono no era de fiar' : ''}'
        '${widget.siteId != null && x['no_shift'] == true ? ' · sin turno programado' : ''}';
  }

  Future<void> _photo(String path) async {
    String? url;
    try {
      url = await supabase.storage.from('incident_photos').createSignedUrl(path, 3600);
    } catch (e) {
      debugPrint('Foto de la entrada: no se pudo abrir ($e)');
    }
    if (!mounted) return;
    final u = url;
    await showDialog<void>(
      context: context,
      builder: (ctx) => u == null
          ? AlertDialog(
              content: const Text('La foto todavía no ha llegado del teléfono, o no hay conexión. Intente más tarde.'),
              actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido'))],
            )
          : Dialog(
              insetPadding: const EdgeInsets.all(12), child: InteractiveViewer(child: Image.network(u, fit: BoxFit.contain))),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty && !_state.failed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.siteId == null ? 'Llegada en la entrada' : 'Últimas llegadas', style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
        for (final x in _rows) ...[
          Text(_lineOf(x), style: const TextStyle(fontWeight: FontWeight.w600)),
          if (x['photo_path'] != null)
            TextButton.icon(
                onPressed: () => _photo('${x['photo_path']}'),
                icon: const Icon(Icons.photo_outlined),
                label: const Text('Ver la foto de la entrada')),
        ],
      ]),
    );
  }
}
