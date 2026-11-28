import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../supabase.dart';
import 'guard_ui.dart';

/// Aviso al guarda cuando su relevo no ha llegado a la hora de fin de su turno.
/// No habla de "horas extra": solo pide no dejar el puesto y dice qué decidió el supervisor.
class ReliefBanner extends StatefulWidget {
  const ReliefBanner({super.key, required this.siteId});
  final String siteId;

  @override
  State<ReliefBanner> createState() => _ReliefBannerState();
}

class _ReliefBannerState extends State<ReliefBanner> with WidgetsBindingObserver {
  Map<String, dynamic>? _st;
  String? _lastState;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 60), (_) => _load());
  }

  @override
  void didUpdateWidget(ReliefBanner old) {
    super.didUpdateWidget(old);
    if (old.siteId != widget.siteId) _load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Al abrir la app desde la notificación, la tarjeta aparece de una vez.
    if (state == AppLifecycleState.resumed) _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await supabase
          .rpc('guard_relief_status', params: {'p_site': widget.siteId})
          .timeout(const Duration(seconds: 12));
      final m = Map<String, dynamic>.from(r as Map);
      if (!mounted) return;
      final state = m['late'] == true ? m['state'] as String? : null;
      if (state != null && state != _lastState && (ModalRoute.of(context)?.isCurrent ?? true)) {
        SystemSound.play(SystemSoundType.alert);
        HapticFeedback.heavyImpact();
      }
      setState(() {
        _st = m;
        _lastState = state;
      });
    } catch (_) {
      // Sin señal: se queda con lo último.
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _st;
    if (st == null || st['late'] != true) return const SizedBox.shrink();
    final expected = DateTime.tryParse(st['expected_at'] as String? ?? '')?.toLocal();
    final who = st['missing_name'] as String?;
    final state = st['state'] as String? ?? 'waiting';
    final String title;
    final String sub;
    final Color color;
    switch (state) {
      case 'supervisor':
        title = 'Su supervisor viene a cubrir';
        sub = 'Espere a que llegue y entréguele el puesto con "Entregar puesto".';
        color = gBlue;
      case 'stay':
        title = 'Siga en el puesto';
        sub = 'Su supervisor le pide quedarse hasta que llegue el relevo. Queda registrado el tiempo que cubre.';
        color = gAmber;
      default:
        title = 'Su relevo no ha llegado';
        sub = st['acked'] == true
            ? 'No deje el puesto. Su supervisor ya vio el aviso y está resolviendo.'
            : 'No deje el puesto. Su supervisor ya fue avisado.';
        color = gRed;
    }
    return GuardCard(
      color: state == 'waiting' ? const Color(0xFFFDECEA) : const Color(0xFFFFF4E5),
      border: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.people_alt_rounded, color: color, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: color)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (expected != null)
            Text('${who ?? 'El relevo'} debía llegar a las ${hhmm(expected)}.',
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          Text(sub, style: const TextStyle(fontSize: 18, color: gSoft, height: 1.3)),
        ],
      ),
    );
  }
}
