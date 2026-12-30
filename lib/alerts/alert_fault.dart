/// Lo que la base dice de la falta de una alerta (`alert_card.fault`): quién decide, si está por decidir y qué reportó cada persona.
/// La falta la decide solo la administración (regla base 36); la pantalla lo lee aquí y no lo deduce del rol ni del estado.
const faultTypes = <String, String>{
  'late': 'Llegada tarde',
  'unauthorized_break': 'Descanso no autorizado',
  'photo_missing': 'Foto no tomada',
  'round_missed': 'Ronda no hecha',
  'off_site': 'Fuera del sitio',
  'absent': 'Ausencia (no llegó al puesto)',
  'other': 'Otro',
};

String faultLabel(String? t) => faultTypes[t] ?? (t ?? '');

/// Lo que vio una persona que no decide: qué falta le parece ([fault] vacío = cree que no fue falta) y su nota.
class FaultReport {
  const FaultReport({required this.name, required this.at, this.fault, this.note = ''});

  final String name;

  /// La hora ya escrita como la usa la empresa: "10:40 PM".
  final String at;
  final String? fault;
  final String note;

  static String what(String? fault) => fault == null ? 'cree que no fue falta' : 'posible falta, ${faultLabel(fault).toLowerCase()}';

  /// "Sahir reportó a las 10:40 PM: posible falta, foto no tomada".
  String get line => '$name reportó a las $at: ${what(fault)}';
}

/// Lo que dijo el guarda antes de que se decidiera.
class GuardVersion {
  const GuardVersion({required this.at, required this.body});

  /// La hora ya escrita como la usa la empresa.
  final String at;
  final String body;
}

class AlertFault {
  const AlertFault({this.decides = false, this.clears = false, this.pending = false, this.looks, this.reports = const [], this.guard, this.said});

  static AlertFault? parse(Object? json) => json is! Map
      ? null
      : AlertFault(
          decides: json['decides'] == true,
          clears: json['clears'] == true,
          pending: json['pending'] == true,
          looks: json['looks'] as String?,
          reports: [
            for (final r in (json['reports'] as List?) ?? const [])
              FaultReport(name: '${r['name'] ?? 'Alguien'}', at: '${r['at']}', fault: r['fault'] as String?, note: (r['note'] as String?) ?? ''),
          ],
          guard: json['guard'] as String?,
          said: json['said'] is! List ? null : [for (final v in json['said'] as List) GuardVersion(at: '${v['at']}', body: '${v['body']}')],
        );

  /// Quien mira puede registrar la falta o corregirla.
  final bool decides;

  /// Quien mira la puede cerrar sin falta. Si no, lo que escriba queda como reporte.
  final bool clears;

  /// Ya no suena y falta que la administración decida.
  final bool pending;

  /// La falta que parece.
  final String? looks;
  final List<FaultReport> reports;

  /// El guarda de la alerta y sus versiones. Vacío ([said] nulo) = la base no se las entrega a quien mira, o ya se decidió.
  final String? guard;
  final List<GuardVersion>? said;

  /// Lo que dice el guarda, o que todavía no ha dicho nada.
  List<String> get heard {
    final v = said, name = guard ?? 'El guarda';
    if (v == null) return const [];
    if (v.isEmpty) return ['$name no ha dado su versión. Puede decidir igual o esperar.'];
    return [for (final x in v) '$name dice (${x.at}): "${x.body}"'];
  }

  /// Ese resultado lo decide quien mira; si no, lo reporta.
  bool settles(String outcome) => outcome == 'fault' ? decides : clears;

  /// Encabezado de "Por decidir falta".
  String get hint => decides ? 'Ya no suena. Decida si fue falta o justifíquela.' : 'Ya no suena. La administración decide si fue falta.';

  /// Quién la reportó y a quién le toca. Vacío = no está por decidir.
  List<String> get status => !pending
      ? const []
      : decides
          ? [for (final r in reports) r.note.isEmpty ? r.line : '${r.line}. "${r.note}"', ...heard, 'Falta que usted decida.']
          : [
              if (reports.isNotEmpty) 'Reportada por ${reports.first.name} a las ${reports.first.at}. Falta que la administración decida.'
              else 'Falta que la administración decida.',
            ];

  /// Lo que se le dice a quien acaba de reportarla.
  String get reported => pending && reports.isNotEmpty
      ? 'Ya la había reportado ${reports.first.name} a las ${reports.first.at}. Lo suyo se sumó al caso y la administración decide.'
      : 'Reportado. La alerta ya no suena y la administración decide si fue falta.';
}
