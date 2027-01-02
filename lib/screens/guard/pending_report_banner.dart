import 'package:flutter/material.dart';

import '../../util/clock.dart';
import 'guard_ui.dart';

/// Informes del guarda que faltan después de un pánico: todos juntos, cada uno con su hora, para que ninguno parezca
/// que se repite. Al tocar uno se llena ese.
class PendingReportBanner extends StatelessWidget {
  const PendingReportBanner({super.key, required this.reports, required this.onTap});
  final List<Map<String, dynamic>> reports; // {panic_id, at}, el más nuevo primero
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    if (reports.isEmpty) return const SizedBox.shrink();
    if (reports.length == 1) {
      return GuardAlertBanner(
        level: GuardAlertLevel.red,
        icon: Icons.assignment_late_rounded,
        title: 'Llenar el informe del guarda',
        sub: 'Cuando ya esté a salvo: qué pasó después del pánico${_when(reports.first, ' de las ')}',
        onTap: () => onTap('${reports.first['panic_id']}'),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
        child: Text('Tiene ${reports.length} informes pendientes. Si fue una prueba, ábralo y toque "Fue una prueba".',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ),
      for (final r in reports)
        GuardAlertBanner(
          key: ValueKey(r['panic_id']),
          level: GuardAlertLevel.red,
          icon: Icons.assignment_late_rounded,
          title: 'Informe del pánico${_when(r, ' de las ')}',
          onTap: () => onTap('${r['panic_id']}'),
        ),
    ]);
  }

  static String _when(Map<String, dynamic> r, String before) {
    final at = DateTime.tryParse('${r['at']}')?.toLocal();
    return at == null ? '' : '$before${fmtWhen(at)}';
  }
}
