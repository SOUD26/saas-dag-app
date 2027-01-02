import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Quien llegó a cubrir y no ha recibido sigue reportando hasta que el servidor diga que terminó, aunque ya haya pasado la hora del turno
/// (docs/disenos/ningun-reloj-saca-del-puesto.md, C27; reglas base 27 y 28). Si callara, el puesto se vería solo con él adentro.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  String hora(int horas) => DateTime.now().add(Duration(hours: horas)).toUtc().toIso8601String();

  Future<GuardSession> cubre({required bool? here, required bool arrived, required int endsIn}) async {
    final store = await GuardStore.open('u${DateTime.now().microsecondsSinceEpoch}');
    await store.setContext({
      'sites': [
        {'site_id': 's1', 'name': 'Casa', 'posts': [{'id': 'p1', 'name': 'Garita'}]},
      ],
      'covering': {
        'shift_id': 't1', 'site_id': 's1', 'site_name': 'Casa', 'for_name': 'Leo', 'since': hora(-14), 'ends_at': hora(endsIn),
        'needs_arrival': true, 'arrived_at': arrived ? hora(-13) : null, if (here != null) 'here': here,
      },
    });
    return GuardSession(store, const Profile(id: 'u1', fullName: 'Eva', role: AppRole.guard, active: true));
  }

  test('C27: en camino reporta, y la notificación lo dice', () async {
    final s = await cubre(here: false, arrived: false, endsIn: 1);
    expect(s.reports, isTrue);
    expect(s.reportsAt, 'Casa (en camino)');
  });

  test('C27: llegó y no ha recibido: sigue reportando y se le muestra que cubre, también 12 horas después del turno', () async {
    for (final fin in [1, -12]) {
      final s = await cubre(here: true, arrived: true, endsIn: fin);
      expect(s.reports, isTrue, reason: 'termina en $fin h');
      expect(s.reportsAt, 'Casa');
      expect(s.covering, isNotNull, reason: 'termina en $fin h');
      expect(s.coverOnWay, isNull);
    }
  });

  test('C27: ya la relevaron, o se fue: el teléfono deja de reportar aunque el turno no haya terminado', () async {
    final s = await cubre(here: false, arrived: true, endsIn: 1);
    expect(s.reports, isFalse);
  });
}
