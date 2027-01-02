import 'package:saas_dag_app/screens/admin/admin_data.dart';

/// Una fila de `shift_log`, como la manda la base.
Map<String, Object?> shiftRow(String id, DateTime from, DateTime to,
        {String guard = 'g1', String site = 's1', String company = 'c1', bool cancelled = false, DateTime? arrived, String? status}) =>
    {
      'shift_id': id, 'company_id': company, 'site_id': site, 'guard_id': guard,
      'starts_at': from.toIso8601String(), 'ends_at': to.toIso8601String(),
      'grace_minutes': 10, 'cancelled': cancelled, 'arrived_at': arrived?.toIso8601String(),
      'status': status ?? (cancelled ? 'cancelado' : arrived != null ? 'a_tiempo' : 'programado'),
    };

AShift shiftOf(Map<String, Object?> row) => AShift.fromRow(row);

/// Lo que hace la base con la consulta: aplica sus filtros de empresa, guarda y hora, su orden y su tope (Supabase no entrega más de 1.000).
List<Map<String, Object?>> answerShifts(Uri u, List<Map<String, Object?>> rows) {
  bool passes(Map<String, Object?> r) {
    for (final col in const ['company_id', 'guard_id']) {
      final f = u.queryParameters[col];
      if (f != null && f != 'eq.${r[col]}') return false;
    }
    for (final col in const ['starts_at', 'ends_at']) {
      final v = DateTime.parse(r[col]! as String);
      for (final f in u.queryParametersAll[col] ?? const <String>[]) {
        final dot = f.indexOf('.');
        final t = DateTime.parse(f.substring(dot + 1));
        final ok = switch (f.substring(0, dot)) {
          'gt' => v.isAfter(t),
          'gte' => !v.isBefore(t),
          'lt' => v.isBefore(t),
          'lte' => !v.isAfter(t),
          final op => throw 'filtro sin contestar: $op',
        };
        if (!ok) return false;
      }
    }
    return true;
  }

  final out = rows.where(passes).toList()
    ..sort((a, b) => (a['starts_at']! as String).compareTo(b['starts_at']! as String));
  final asked = int.tryParse(u.queryParameters['limit'] ?? '') ?? 1000;
  final sorted = (u.queryParameters['order'] ?? '').contains('desc') ? out.reversed.toList() : out;
  return sorted.take(asked > 1000 ? 1000 : asked).toList();
}
