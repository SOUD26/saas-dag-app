import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';

// Los números de emergencia salen del país de la empresa (countries.emergency_numbers), no del código.
void main() {
  test('Costa Rica: un solo número, 911', () {
    final cr = EmergencyRules.parse([
      {'kind': 'police', 'label': 'Emergencias (911)', 'phone': '911'},
    ]);
    expect(cr, isNotNull);
    expect(cr!.single.phone, '911');
  });

  test('lista vacía o dañada no cambia nada', () {
    expect(EmergencyRules.parse(null), isNull);
    expect(EmergencyRules.parse([]), isNull);
    expect(EmergencyRules.parse([{'kind': 'police', 'label': 'x', 'phone': ' '}]), isNull);
  });

  test('sin país conocido quedan los de Guatemala', () {
    expect(nationalEmergency.map((n) => n.phone), ['110', '122', '123', '125']);
    expect(emergencyButtons().main.first.phone, '110');
  });
}
