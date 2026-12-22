import 'dart:async';

import 'package:flutter/material.dart';

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../sites/site_data.dart' show kYellow;
import 'admin_ui.dart' show kOk;
import '../../util/clock.dart';

String coverHm(DateTime? d) =>
    d == null ? '' : timeOf(d);

/// Texto corto de urgencia que debe coincidir con el estado de cubrir (null = alerta sin cubrir).
({String label, Color color, String hint})? coverHeadline(String? state, DateTime? eta) {
  switch (state) {
    case 'en_camino':
      return (
        label: 'En camino',
        color: kYellow,
        hint: eta == null ? 'En camino · esperando su llegada' : 'En camino · llega a las ${coverHm(eta)}'
      );
    case 'tarde':
      return (label: 'No llegó', color: AppColors.danger, hint: 'No llegó a la hora · actuar ya');
    case 'cubierto':
      return (label: 'Cubierto', color: kOk, hint: 'Cubierto · falta decidir el resultado del caso');
  }
  return null;
}

/// Lo primero que ve el administrador (o monitoreo) cuando alguien dijo que va a cubrir:
/// quién, desde qué hora, a qué hora llega, cuánto falta y botón Llamar.
class CoverNowBlock extends StatefulWidget {
  const CoverNowBlock({
    super.key,
    required this.alertId,
    required this.state,
    required this.name,
    this.since,
    this.eta,
  });
  final String alertId;
  final String state;
  final String? name;
  final DateTime? since;
  final DateTime? eta;

  @override
  State<CoverNowBlock> createState() => _CoverNowBlockState();
}

class _CoverNowBlockState extends State<CoverNowBlock> {
  final LoadState _state = LoadState();
  String _phone = '';
  DateTime? _arrived;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _loadPhone();
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _loadPhone() async {
    try {
      final r = await supabase.rpc('alert_contacts', params: {'p_alert_id': widget.alertId});
      final c = (r as Map)['cover'];
      final ph = c is Map ? (c['phone'] as String?)?.trim() ?? '' : '';
      final ar = c is Map ? DateTime.tryParse('${c['arrived_at']}')?.toLocal() : null;
      if (mounted) setState(() {
        if (ph.isNotEmpty) _phone = ph;
        _arrived = ar;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final who = (widget.name?.trim().isNotEmpty ?? false) ? widget.name!.trim() : 'Alguien';
    final eta = widget.eta;
    final left = eta?.difference(DateTime.now());
    final (IconData, Color, String, String) v = switch (widget.state) {
      'cubierto' => (
          Icons.verified_rounded,
          kOk,
          'En el sitio: $who${_arrived == null ? '' : ' desde ${coverHm(_arrived)}'}',
          '${widget.since == null ? '' : 'Salió ${coverHm(widget.since)} · '}ya llegó y el puesto está cubierto. Falta que usted decida el resultado del caso.'
        ),
      'tarde' => (
          Icons.warning_amber_rounded,
          AppColors.danger,
          'No llegó a la hora: $who',
          'Dijo que iba a cubrir${eta == null ? '' : ' y debía llegar a las ${coverHm(eta)}'}. El puesto puede seguir sin guarda. Llame ahora.'
        ),
      _ => (
          Icons.directions_walk_rounded,
          kYellow,
          'En camino: $who',
          [
            if (widget.since != null) 'salió ${coverHm(widget.since)}',
            if (eta != null) 'llega ${coverHm(eta)}',
            if (left != null) (left.isNegative ? 'se pasó de la hora' : 'faltan ${left.inMinutes < 1 ? 'menos de 1' : left.inMinutes} min'),
          ].join(' · ')
        ),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: v.$2.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: v.$2, width: 1.5),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(v.$1, color: v.$2),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.$3, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(v.$4, style: const TextStyle(fontWeight: FontWeight.w600)),
            ]),
          ),
        ]),
        if (_state.failed) ...[
          const SizedBox(height: 8),
          StaleStrip.card(since: _state.at, what: 'su teléfono', onRetry: _loadPhone),
        ],
        if (_phone.isNotEmpty && widget.state != 'cubierto') ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => callNumber(_phone),
            icon: const Icon(Icons.call_rounded, size: 18),
            label: Text('Llamar a $who'),
          ),
        ],
      ]),
    );
  }
}
