import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';

AShift _s(DateTime at, {bool cancelled = false}) => AShift(
    id: 'x', siteId: 's', guardId: 'g', startsAt: at, endsAt: at.add(const Duration(hours: 8)),
    grace: 15, cancelled: cancelled, status: cancelled ? 'cancelado' : 'programado');

void main() {
  final hoy = DateTime.utc(2026, 12, 5, 6);
  test('un turno de hoy que sigue en pie va en "Hoy y próximos"', () {
    expect(shiftIsUpcoming(_s(hoy.add(const Duration(hours: 5))), hoy), isTrue);
  });
  test('un turno cancelado de hoy o del futuro va a "Historial"', () {
    expect(shiftIsUpcoming(_s(hoy.add(const Duration(hours: 5)), cancelled: true), hoy), isFalse);
    expect(shiftIsUpcoming(_s(hoy.add(const Duration(days: 3)), cancelled: true), hoy), isFalse);
  });
  test('un turno de ayer va a "Historial"', () {
    expect(shiftIsUpcoming(_s(hoy.subtract(const Duration(hours: 1))), hoy), isFalse);
  });
}
