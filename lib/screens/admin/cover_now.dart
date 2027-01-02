import 'package:flutter/material.dart';

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../widgets/load_state.dart';
import '../sites/alert_attend.dart' show AlertTake, TakePhase, takeCard;
import '../supervisor/shift_cover.dart' show CoverWait, showCoverWait;

/// Lo primero que ve el administrador cuando alguien se comprometió con la alerta: quién, hasta qué hora, qué toca hacer, el botón
/// para llamarlo si va a cubrir y "Esperar a…" si le toca decidirlo.
class CoverNowBlock extends StatefulWidget {
  const CoverNowBlock({super.key, required this.alertId, required this.take, this.sender, this.shiftId, this.onChanged});
  final String alertId;
  final AlertTake take;
  final String? sender;
  final String? shiftId;
  final VoidCallback? onChanged;

  @override
  State<CoverNowBlock> createState() => _CoverNowBlockState();
}

class _CoverNowBlockState extends State<CoverNowBlock> {
  final LoadState _state = LoadState();
  String _phone = '';
  bool _busy = false;

  /// Solo se llama a quien va a un puesto: los demás ya están con la alerta.
  bool get _calls => widget.take.covering && widget.take.phase != TakePhase.covered;

  @override
  void initState() {
    super.initState();
    if (_calls) _loadPhone();
  }

  Future<void> _loadPhone() async {
    try {
      final r = await supabase.rpc('alert_contacts', params: {'p_alert_id': widget.alertId});
      final c = (r as Map)['cover'];
      if (!mounted) return;
      setState(() {
        _phone = c is Map ? (c['phone'] as String?)?.trim() ?? '' : '';
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _wait() async {
    final w = widget.take.who!;
    setState(() => _busy = true);
    final r = await showCoverWait(context,
        shiftId: widget.shiftId!, userId: w.id!, name: w.name, until: w.until, asked: w.asked, moved: w.moved, deciding: true,
        other: false);
    if (!mounted) return;
    setState(() => _busy = false);
    if (r == CoverWait.saved) widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.take;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      takeCard(t, sender: widget.sender, busy: _busy, onWait: t.who?.id == null || widget.shiftId == null ? null : _wait, actions: [
        if (_calls && _phone.isNotEmpty)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => callNumber(_phone),
            icon: const Icon(Icons.call_rounded, size: 18),
            label: Text('Llamar a ${t.name}'),
          ),
      ]),
      if (_state.failed) StaleStrip.card(since: _state.at, what: 'su teléfono', onRetry: _loadPhone),
      const SizedBox(height: 4),
    ]);
  }
}
