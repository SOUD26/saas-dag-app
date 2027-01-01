import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../entry_qr/entry_qr.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show toast;
import 'cover_beat.dart';
import 'cover_arrive.dart' show CoverPendingCard, coverArrive, coverButtonHere, coverChanged;
import 'cover_notes.dart';
import 'cover_off_card.dart';

/// Franjas fijas del supervisor o administrador que cubre (contrato de turnos R17): "Va a cubrir…" mientras va en camino y
/// "Está cubriendo…" desde que llega, cuando cuenta como el guarda del puesto hasta que llegue el relevo o toque "Me voy".
/// Todo ese tiempo su teléfono reporta ([CoverBeat]): primero marca la llegada solo y después dice que sigue ahí.
class CoverActiveBanner extends StatefulWidget {
  const CoverActiveBanner({super.key});

  @override
  State<CoverActiveBanner> createState() => _CoverActiveBannerState();
}

class _CoverActiveBannerState extends State<CoverActiveBanner> {
  final _beat = CoverBeat();
  final LoadState _state = LoadState();
  List<Map<String, dynamic>> _items = const [];
  List<Map<String, dynamic>> _onWay = const [];
  Timer? _t;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    coverChanged.addListener(_load);
    _load();
    _t = Timer.periodic(const Duration(seconds: 45), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    coverChanged.removeListener(_load);
    // Cerró sesión: su teléfono deja de reportar. Si solo cambió de pantalla, el servicio sigue.
    if (supabase.auth.currentUser == null) unawaited(_beat.tick(null));
    super.dispose();
  }

  Future<void> _load() async {
    await _read();
    if (!mounted) return;
    if (_onWay.isNotEmpty) await EntryQr.load();
    if (!mounted) return;
    final way = _onWay.firstOrNull;
    await CoverNotes.tellAll(context, onArrive: way == null || !coverButtonHere ? null : () => _arrive(way));
    if (!mounted) return;
    final going = _items.isEmpty && _onWay.isNotEmpty;
    final arrived = await _beat.tick(
        _items.isNotEmpty ? '${_items.first['site_name']}' : (going ? '${_onWay.first['site_name']} (en camino)' : null),
        onWay: _onWay.isNotEmpty);
    if (arrived && mounted) {
      await _read();
      if (mounted) toast(context, 'Llegó al sitio: su llegada quedó marcada sola.');
    }
  }

  Future<void> _read() async {
    try {
      final r = await Future.wait([supabase.rpc('my_cover_active'), supabase.rpc('my_cover_pending')]);
      final l = [
        for (final x in r) [for (final y in (x as List)) Map<String, dynamic>.from(y as Map)]
      ];
      if (!mounted) return;
      setState(() {
        _items = l[0];
        _onWay = l[1];
        _state.ok();
      });
    } catch (e) {
      // Sin señal: se queda lo que había y el teléfono sigue reportando.
      debugPrint('Cubrir: no se pudo actualizar ($e)');
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _arrive(Map<String, dynamic> it) async {
    setState(() => _busy = true);
    await coverArrive(context, '${it['shift_id']}', siteId: it['site_id'] as String?); // si llegó, coverChanged vuelve a cargar esta franja
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _leave(Map<String, dynamic> it) async {
    final noPost = it['post_missing'] == true;
    final alone = !noPost && it['alone'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Deja el puesto?'),
        content: Text(alone
            ? 'El relevo no ha llegado: el puesto queda sin nadie. Si en 5 minutos nadie lo recibe, suena "Puesto sin guarda".'
            : noPost
                ? 'Este turno no dice qué puesto es. Usted queda libre; si va a seguir, cubra el puesto con "Cubrir turno".'
                : 'Ya hay un guarda en el puesto. Usted queda libre.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Me quedo')),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: alone ? AppColors.danger : null),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Me voy')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('shift_cover_leave', params: {'p_shift': it['shift_id']});
      if (mounted) toast(context, 'Listo. Ya no cubre ${it['post_name'] ?? it['site_name']}.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar: sigue contando como que usted está en el puesto. Revise su conexión e intente de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        if (_state.failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: StaleStrip.card(since: _state.at, what: 'puestos que usted cubre', onRetry: _load),
          ),
        const CoverOffCard(),
        for (final it in _onWay) CoverPendingCard(item: it, onArrive: _busy ? null : () => _arrive(it)),
        for (final it in _items) CoverActiveCard(item: it, onLeave: _busy ? null : () => _leave(it)),
      ]);
}

/// Una cobertura activa (una fila de `my_cover_active`).
class CoverActiveCard extends StatelessWidget {
  const CoverActiveCard({super.key, required this.item, required this.onLeave});
  final Map<String, dynamic> item;
  final VoidCallback? onLeave;

  static String _hm(Object? iso) => timeOf(DateTime.parse('$iso').toLocal());

  @override
  Widget build(BuildContext context) {
    final out = item['left_at'] != null;
    final color = out ? AppColors.danger : const Color(0xFF1B7F4B);
    final where = item['post_name'] == null ? '${item['site_name']}' : '${item['post_name']}, ${item['site_name']}';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: out ? const Color(0xFFFDECEA) : const Color(0xFFEAF6EF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(out ? Icons.wrong_location_rounded : Icons.verified_user_rounded, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              out
                  ? 'Usted cubre $where, pero no aparece en el sitio desde las ${_hm(item['left_at'])}. Vuelva o toque "Me voy".'
                  : item['post_missing'] == true
                      ? 'Está cubriendo $where, pero el turno no dice qué puesto: no cuenta en ninguno. Toque "Me voy" y elija el puesto en "Cubrir turno".'
                      : 'Está cubriendo $where desde las ${_hm(item['since'])}. Cuenta como el guarda del puesto hasta que llegue el relevo.',
              maxLines: 5,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: onLeave, child: const Text('Me voy')),
      ]),
    );
  }
}
