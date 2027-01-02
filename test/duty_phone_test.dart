import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/duty_phone.dart';

// El puesto manda: la pantalla solo refleja lo que dice el servidor (claim o latido).
void main() {
  setUp(() => DutyPhone.otherSince.value = null);

  test('latido rechazado por otro teléfono: muestra desde cuándo', () {
    DutyPhone.apply({'ok': true, 'stored': false, 'other_phone': true, 'since': '2026-12-18T06:16:00Z'});
    expect(DutyPhone.otherSince.value, DateTime.utc(2026, 12, 18, 6, 16).toLocal());
  });

  test('latido guardado o turno tomado aquí: vuelve a trabajar', () {
    DutyPhone.otherSince.value = DateTime(2026);
    DutyPhone.apply({'ok': true, 'stored': true, 'taken_over': true});
    expect(DutyPhone.otherSince.value, isNull);
  });

  test('al abrir: otro teléfono / sin turno', () {
    DutyPhone.apply({'state': 'other_phone', 'since': '2026-12-18T06:16:00Z'});
    expect(DutyPhone.otherSince.value, isNotNull);
    DutyPhone.apply({'state': 'ok'});
    expect(DutyPhone.otherSince.value, isNull);
  });

  test('latido repetido no cambia nada', () {
    DutyPhone.otherSince.value = DateTime(2026);
    DutyPhone.apply({'ok': true, 'stored': false, 'already': true});
    expect(DutyPhone.otherSince.value, DateTime(2026));
  });
}
