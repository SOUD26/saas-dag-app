import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show person, settle, show, texts;
import 'support/notebook.dart';

/// Quien se fue sin entregar lee que su turno sigue abierto y qué hacer (docs/disenos/ningun-reloj-saca-del-puesto.md, C20; regla base 27).
/// Cuándo suelta el turno el teléfono lo dice la base; la app solo le hace caso.
void main() {
  const dice = 'Usted salió de Garita sin entregar el puesto y su turno sigue abierto. Si va a seguir ahí, vuelva al sitio y toque Recibir Garita. '
      'Si ya terminó, avise a su supervisor.';
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  setUpAll(() async {
    await FakeSupabase.start();
    await freshNotebook();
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

  // Recibió Garita hace 40 horas y no tiene turno cargado. [suelta]: la base dice que ya se fue del sitio.
  Future<List<String>> inicio(WidgetTester tester, {required bool suelta}) async {
    final desde = DateTime.now().subtract(const Duration(hours: 40));
    final contexto = {
      'server_time': DateTime.now().toUtc().toIso8601String(),
      'company': {'id': 'c1', 'name': 'Empresa'},
      'sites': [
        {
          'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
          'posts': [{'id': 'p1', 'name': 'Garita'}],
          'entries': [{'post_id': 'p1', 'from_at': desde.toUtc().toIso8601String(), 'until_at': 'infinity', 'ok': true, 'code': 'yours', 'say': null}],
        },
      ],
      'shifts': <Object>[],
      'duty': {'post_id': 'p1', 'site_id': 's1', 'since': desde.toUtc().toIso8601String(), 'stale': suelta},
    };
    FakeSupabase.answers['rpc/guard_context'] = contexto;
    FakeSupabase.answers['rpc/post_checklist'] = [];
    final store = await GuardStore.open(person(AppRole.guard).id);
    await store.setContext(contexto);
    await store.markContextFresh(DateTime.now());
    await store.setDuty('p1', since: desde);
    await show(tester, GuardHome(profile: person(AppRole.guard)), size: const Size(360, 3000));
    if (find.text('Entendido').evaluate().isNotEmpty) {
      await tester.tap(find.text('Entendido').last);
      await settle(tester);
    }
    return texts(tester);
  }

  testWidgets('C20 se fue sin entregar: lee que su turno sigue abierto, de qué puesto y qué hacer', (tester) async {
    final lee = await inicio(tester, suelta: true);
    expect(lee, contains('Su turno sigue abierto'));
    expect(lee, contains(dice));
    expect(lee, contains('Recibir Garita'));
    expect(lee.where((x) => x.contains('En su puesto')), isEmpty);
  });

  testWidgets('C1 lleva 40 horas y sigue ahí: su teléfono no le suelta el turno', (tester) async {
    final lee = await inicio(tester, suelta: false);
    expect(lee, isNot(contains('Su turno sigue abierto')));
    expect(lee, isNot(contains('Recibir Garita')));
    expect(lee.where((x) => x.startsWith('En turno desde')), isNotEmpty);
  });

  testWidgets('C20 el texto se lee completo, también con un puesto de nombre largo', (tester) async {
    for (final puesto in ['Garita', 'Portón de proveedores y residentes, bodega norte']) {
      await checkLayout(tester, () => OpenTurnBanner(post: puesto), label: 'Su turno sigue abierto, $puesto', afterPump: (t) async {
        expect(t.widget<Text>(find.textContaining('avise a su supervisor')).maxLines, isNull, reason: 'no se corta con puntos suspensivos');
      });
    }
  });
}
