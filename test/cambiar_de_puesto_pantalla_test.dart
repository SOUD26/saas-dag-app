import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show person, settle, show;

/// Lo que lee el guarda en Inicio mientras su "Cambiar de puesto" no está confirmado. Regla (contrato de turnos, R2): nada en la
/// pantalla dice "En su puesto" ni "En turno" si el servidor no lo confirma, y el puesto que "le tiene su empresa" lo dice él.
void main() {
  const bug = {'code': '55000', 'message': 'x'};
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (c) async => switch (c.method) {
              'checkPermission' || 'requestPermission' => 2,
              'isLocationServiceEnabled' => true,
              'getLastKnownPosition' => null,
              _ => throw PlatformException(code: 'sin GPS'),
            });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: 1} : 1);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
  });

  Map<String, dynamic> context(String? post) {
    String at(int min) => DateTime.now().toUtc().add(Duration(minutes: min)).toIso8601String();
    return {
      'server_time': at(0),
      'company': {'id': 'c1', 'name': 'Empresa'},
      'sites': [
        {
          'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
          'posts': [{'id': 'p1', 'name': 'Garita'}, {'id': 'p2', 'name': 'Portón'}],
        },
      ],
      'shifts': [{'shift_id': 't1', 'id': 't1', 'site_id': 's1', 'post_id': 'p1', 'starts_at': at(-120), 'ends_at': at(400)}],
      'duty': post == null ? null : {'post_id': post, 'site_id': 's1', 'since': at(-120), 'stale': false},
    };
  }

  /// Abre Inicio con un cambio Garita → Portón en la cola que el servidor contesta con [fail]; él le tiene [has].
  Future<String> home(WidgetTester tester, {Object? fail, String? has}) async {
    FakeSupabase.answers['rpc/guard_context'] = context(has);
    FakeSupabase.answers['rpc/post_checklist'] = [];
    if (has == null) {
      FakeSupabase.answers['rpc/guard_duty_ended'] = {
        'post_id': 'p1', 'post': 'Garita', 'site_id': 's1', 'at': DateTime.now().toUtc().toIso8601String(), 'reason': 'displaced', 'by': 'Beto',
      };
    }
    if (fail != null) FakeSupabase.failures['rpc/rotate_post'] = fail;
    final store = await GuardStore.open(person(AppRole.guard).id);
    await store.setContext(context('p1'));
    await store.markContextFresh(DateTime.now());
    await store.setDuty('p2', since: DateTime.now().subtract(const Duration(hours: 2)));
    if (fail != null) {
      await store.enqueue(GuardOp(
          id: 'm', kind: 'rotate', label: 'Cambio de puesto', at: DateTime.now(),
          params: {'p_client_id': 'm', 'p_from_post': 'p1', 'p_to_post': 'p2'}));
    }
    await show(tester, GuardHome(profile: person(AppRole.guard)), size: const Size(400, 3000));
    if (find.text('Entendido').evaluate().isNotEmpty) {
      await tester.tap(find.text('Entendido').last);
      await settle(tester);
    }
    return tester.widgetList<Text>(find.byType(Text)).map((x) => x.data).whereType<String>().join(' | ');
  }

  testWidgets('confirmado: sí dice que está en su puesto', (tester) async {
    final text = await home(tester, has: 'p2');
    expect(text, contains('En su puesto · su turno termina'));
  });

  testWidgets('el cambio falla y sigue en Garita: lo dice, sin tarjeta verde, y que no es la señal', (tester) async {
    final text = await home(tester, fail: bug, has: 'p1');
    expect(text, contains('Cambio de puesto sin confirmar · para su empresa sigue en Garita'));
    expect(text, contains('Su turno termina a las'));
    expect(text, contains('No es la señal'));
    expect(text, isNot(contains('En su puesto')));
    expect(find.byIcon(Icons.verified_user_rounded), findsNothing);
  });

  testWidgets('el cambio falla y Garita ya la recibió otro: no dice que sigue en Garita', (tester) async {
    final text = await home(tester, fail: bug);
    expect(text, contains('Ya no tiene Garita y el cambio a Portón no ha entrado: avise a su supervisor'));
    expect(text, isNot(contains('sigue en Garita')));
    expect(text, isNot(contains('En su puesto')));
  });

  testWidgets('el cambio queda retenido y Garita ya la recibió otro: queda sin puesto', (tester) async {
    final text = await home(tester, fail: const {'code': '42501', 'message': 'no'});
    expect(text, isNot(contains('Casa · Garita')));
    expect(text, isNot(contains('En su puesto')));
    expect(text, contains('Sin iniciar'));
    expect(text, contains('1 registro retenido'));
  });
}
