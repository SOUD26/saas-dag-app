import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';

// Lo que contesta el servidor para cada estado (private.alert_group; se prueba en que_urge_una_sola_regla.sql).
const _groups = {
  'nueva': 'actuar_ya', 'tomada_vencida': 'actuar_ya', 'por_decidir': 'por_decidir', 'tomada': 'en_curso',
  'en_sitio': 'en_curso', 'cuando_se_pueda': 'cuando_se_pueda',
};

AAlert _a(String? motor, {String sev = 'red', String? color, DateTime? reviewed, String caseState = 'open'}) => AAlert(
      id: 'x',
      source: 'other',
      severity: sev,
      title: 't',
      createdAt: DateTime(2026, 12, 17),
      reviewedAt: reviewed,
      caseState: caseState,
      motor: motor,
      card: AlertCard.parse({'group': _groups[motor], 'color': color}),
    );

void main() {
  test('Motor apagado: la regla de siempre (sin marca de revisada = pendiente y cuenta)', () {
    expect(_a(null).pending, isTrue);
    expect(_a(null).counts, isTrue);
    expect(_a(null, reviewed: DateTime(2026)).counts, isFalse);
    // Caso cerrado sin "revisada" (#1922): hoy sigue contando; con el motor nuevo no.
    expect(_a(null, caseState: 'closed').counts, isTrue);
    expect(_a('cerrada', caseState: 'closed').counts, isFalse);
  });

  test('Motor encendido: el número del admin = sin tomar + pasadas a él + por decidir', () {
    expect(_a('nueva').counts, isTrue);
    expect(_a('tomada_vencida').counts, isTrue);
    expect(_a('por_decidir', sev: 'orange').counts, isTrue);
    expect(_a('nueva', caseState: 'escalated').counts, isTrue);
    for (final m in ['tomada', 'en_sitio', 'cuando_se_pueda', 'resuelta', 'cerrada']) {
      expect(_a(m).counts, isFalse, reason: m);
    }
    // Tomadas y "cuando se pueda" se siguen viendo en la bandeja; resueltas y cerradas no.
    expect(_a('tomada').pending, isTrue);
    expect(_a('cuando_se_pueda', sev: 'yellow').pending, isTrue);
    expect(_a('resuelta').pending, isFalse);
  });

  test('"Entendido" = Recibido: el color lo dice el servidor, no el nivel guardado', () {
    final a = _a('nueva', sev: 'yellow', color: 'rojo');
    expect(a.shownSeverity, 'red');
    expect(a.rank, 3);
    expect(_a(null, sev: 'yellow').shownSeverity, 'yellow');
  });
}
