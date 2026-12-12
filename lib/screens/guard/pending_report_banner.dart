import 'package:flutter/material.dart';

import '../../supabase.dart';
import 'guard_ui.dart';

/// Tarjeta roja "Llenar el parte del incidente". Si faltan varios (pánicos de prueba o seguidos), dice cuántos:
/// se pide uno a la vez y, sin el número, parece que el mismo parte se repite. Sin señal, queda el texto simple.
class PendingReportBanner extends StatefulWidget {
  const PendingReportBanner({super.key, required this.panicId, required this.onTap});
  final String? panicId;
  final VoidCallback onTap;

  @override
  State<PendingReportBanner> createState() => _PendingReportBannerState();
}

class _PendingReportBannerState extends State<PendingReportBanner> {
  int _n = 1;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant PendingReportBanner old) {
    super.didUpdateWidget(old);
    if (old.panicId != widget.panicId) _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('guard_pending_report_count');
      if (mounted) setState(() => _n = (r as num?)?.toInt() ?? 1);
    } catch (_) {
      // sin señal o sin la función: queda el texto de siempre
    }
  }

  @override
  Widget build(BuildContext context) {
    return GuardAlertBanner(
      level: GuardAlertLevel.red,
      icon: Icons.assignment_late_rounded,
      title: _n > 1 ? 'Tiene $_n partes del incidente pendientes' : 'Llenar el parte del incidente',
      sub: _n > 1
          ? 'Se piden de uno en uno. Si fueron pruebas, toque "Falsa alarma" en cada uno.'
          : 'Cuando ya esté a salvo: qué pasó después del pánico',
      onTap: widget.onTap,
    );
  }
}
