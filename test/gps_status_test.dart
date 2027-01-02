import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/gps_status.dart';

void main() {
  test('cada caso de ubicación dice qué hacer y tiene su propio botón', () {
    expect(GpsState.ok.isOk, isTrue);
    final bad = [GpsState.serviceOff, GpsState.needsPermission, GpsState.blockedPermission];
    for (final s in bad) {
      expect(s.isOk, isFalse);
      expect(s.title, isNotEmpty);
      expect(s.how, isNotEmpty);
      expect(s.action, isNotEmpty);
    }
    expect({for (final s in bad) s.action}.length, 3, reason: 'tres acciones distintas');
    expect(GpsState.serviceOff.title, contains('GPS'));
    expect(GpsState.blockedPermission.how, contains('Permisos'));
  });
}
