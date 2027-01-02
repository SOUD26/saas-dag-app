import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/patrol_code.dart';

void main() {
  test('el md5 del teléfono coincide con el que calcula el servidor', () {
    // Valor tomado de patrol_guard_state en la base (md5 del código en mayúsculas).
    expect(patrolHash('AE63C7BB7FB044C484D8'), '95660a4d702d954c117ec582914c3677');
    expect(patrolHash('ae63c7bb7fb044c484d8'), '95660a4d702d954c117ec582914c3677');
  });

  test('lee solo QR de DAG con código largo', () {
    expect(patrolCodeFrom('DAG1:AE63C7BB7FB044C484D8'), 'AE63C7BB7FB044C484D8');
    expect(patrolCodeFrom(' dag1:ae63c7bb7fb044c484d8 '), 'AE63C7BB7FB044C484D8');
    expect(patrolCodeFrom('https://ejemplo.com'), isNull);
    expect(patrolCodeFrom('DAG1:CORTO'), isNull);
    expect(patrolCodeFrom(null), isNull);
    expect(patrolPayload('ABC'), 'DAG1:ABC');
  });
}
