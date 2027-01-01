import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show person, settle, show, texts;
import 'support/notebook.dart';

/// Llegó y no puede recibir (docs/disenos/llego-y-no-puede-recibir.md), en pantalla. A quién se avisa y quién autoriza lo decide el
/// servidor (`supabase/tests/llego_y_no_puede_recibir.sql`); aquí, qué manda el teléfono y qué se le ofrece a quien lo atiende.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  var lat = 14.6;
  var got = <Map<String, dynamic>>[];
  void door([Map<String, dynamic>? result]) => got = serverDoor((n) => {'answer': 'aplicada', 'result': n['p_kind'] == 'no_entry' ? result : null});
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
              'getCurrentPosition' => {'latitude': lat, 'longitude': -90.5, 'accuracy': 5.0, 'timestamp': DateTime.now().millisecondsSinceEpoch.toDouble(), 'is_mocked': false},
              _ => null,
            });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: 1} : 1);
  });
  setUp(() async {
    lat = 14.6;
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    await openApp();
    door();
  });

  const none = 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.';
  const told = 'Ya le avisamos a su supervisor que usted está aquí.';

  Future<List<String>> guard(WidgetTester t, {Map<String, dynamic> people = const {'supervisors': [{'id': 'u', 'name': 'Rosa', 'phone': '50000001'}]}}) async {
    final c = {
      'server_time': DateTime.now().toUtc().toIso8601String(), 'company': {'id': 'c1', 'name': 'Empresa'}, 'shifts': const [], 'duty': null,
      'sites': [{
        'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'posts': [{'id': 'p1', 'name': 'Garita'}],
        ...people,
        'entries': [{'post_id': null, 'ok': false, 'code': 'none', 'say': none}],
      }],
    };
    FakeSupabase.answers.addAll({'rpc/guard_context': c, 'rpc/post_checklist': []});
    final store = await GuardStore.open(person(AppRole.guard).id);
    await store.setContext(c);
    await store.markContextFresh(DateTime.now());
    await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(360, 3000));
    if (find.text('Entendido').evaluate().isNotEmpty) await t.tap(find.text('Entendido').last);
    await settle(t);
    expect(t.takeException(), isNull);
    return texts(t);
  }

  Map? mandado() => got.where((n) => n['p_kind'] == 'no_entry').map((n) => n['p_data'] as Map).firstOrNull;

  testWidgets('C10 está en el sitio y no puede recibir: sale el aviso solo, y a 360 px se lee el motivo, que ya se avisó y a quién llamar', (t) async {
    door({'ok': false, 'code': 'none', 'say': none, 'told': told});
    expect(await guard(t), containsAllInOrder([none, told, 'Llamar a mi supervisor']));
    expect([mandado()!['p_site_id'], mandado()!['p_lat']], ['s1', 14.6]);
    expect(t.widget<Text>(find.text(told)).maxLines, isNull);
  });

  testWidgets('C10 desde su casa no manda nada; al llegar, "Revisar otra vez" sí avisa', (t) async {
    door({'ok': false, 'code': 'none', 'say': none, 'told': told});
    lat = 14.7;
    expect(await guard(t), isNot(contains(told)));
    expect(mandado(), isNull);
    lat = 14.6;
    await t.tap(find.text('Revisar otra vez'));
    await settle(t);
    expect([mandado()!['p_site_id'], mandado()!['p_lat']], ['s1', 14.6]);
    expect(texts(t), contains(told));
  });

  testWidgets('C10 si el servidor no avisó a nadie, no se dice que sí', (t) async {
    door({'ok': false, 'code': 'early_relief', 'say': none, 'told': null});
    expect(await guard(t), isNot(contains(told)));
    expect([mandado()!['p_site_id'], mandado()!['p_lat']], ['s1', 14.6]);
  });

  testWidgets('C10 sin señal: dice que la app avisa sola cuando vuelva, y a quién', (t) async {
    FakeSupabase.failures['rpc/note_send'] = const {'code': '57014', 'message': 'x'};
    expect(await guard(t), contains('No hay señal. Cuando la señal vuelva, la app le avisa sola a su supervisor que usted está aquí.'));
    await FakeSupabase.closeScreen(t);
  });

  // El mismo orden que `private.step_people` en el servidor: supervisor, monitoreo, administración, sin importar cómo venga la lista.
  testWidgets('C10 sin señal y sin supervisor en el sitio: a monitoreo', (t) async {
    FakeSupabase.failures['rpc/note_send'] = const {'code': '57014', 'message': 'x'};
    const admin = {'name': 'Eva', 'phone': '50000003', 'wave': 2}, monitor = {'name': 'Mario', 'phone': '50000002', 'wave': 1};
    expect(await guard(t, people: {'sms_contacts': [admin, monitor]}), contains('No hay señal. Cuando la señal vuelva, la app le avisa sola a monitoreo que usted está aquí.'));
    await FakeSupabase.closeScreen(t);
  });
  testWidgets('C10 sin señal, sin supervisor ni monitoreo: a la administración', (t) async {
    FakeSupabase.failures['rpc/note_send'] = const {'code': '57014', 'message': 'x'};
    expect(await guard(t, people: {'sms_contacts': [{'name': 'Eva', 'phone': '50000003', 'wave': 2}]}), contains('No hay señal. Cuando la señal vuelva, la app le avisa sola a la administración que usted está aquí.'));
    await FakeSupabase.closeScreen(t);
  });

  Future<List<String>> notice(WidgetTester t, {String? shift, List posts = const []}) async {
    FakeSupabase.answers.addAll({
      'alerts': [{
        'id': 'a1', 'site_id': 's1', 'guard_id': 'g1', 'shift_id': shift, 'kind': 'llego_sin_turno', 'source': 'other', 'severity': 'yellow', 'title': 'Ana llegó y no puede recibir',
        'detail': 'Ana llegó a Casa a las 12:00 PM.', 'created_at': DateTime.now().toUtc().toIso8601String(), 'case_state': 'open', 'reopen_count': 0,
        'sites': {'name': 'Casa'}, 'alert_motor_estado': 'nueva', 'alert_view_role': 'supervisor',
        'alert_card': {'group': 'atender_pronto', 'color': 'amarillo', 'kind': 'llego_sin_turno', 'fault': {'decides': true, 'clears': true}},
      }],
      'rpc/alert_guard_location': [{'phone': '50000009', 'guard_name': 'Ana'}],
      'rpc/site_cover_options': {'shifts': [], 'posts': posts, 'sender': 'manager'},
      'rpc/site_cover_candidates': [{'id': 'g0', 'name': 'Beto', 'assigned': true}, {'id': 'g1', 'name': 'Ana', 'assigned': true}],
      'rpc/cover_arrival_minutes': 45,
    });
    await show(t, const AlertChatPage(alertId: 'a1'), size: const Size(360, 2000));
    await settle(t);
    expect(t.takeException(), isNull);
    return texts(t);
  }

  testWidgets('C13 un puesto pide guarda: "Asignarle un puesto" abre la ventana de cubrir con él escogido', (t) async {
    final lee = await notice(t, posts: [{'id': 'p1', 'name': 'Garita'}]);
    expect(lee, containsAll(['Asignarle un puesto', 'Cerrar aviso']));
    expect(lee, isNot(contains('Dejarlo entrar ya')));
    await t.tap(find.text('Asignarle un puesto'));
    await settle(t);
    expect(texts(t), contains('Cubrir Garita'));
    // ignore: deprecated_member_use
    expect(t.widget<RadioListTile<String?>>(find.widgetWithText(RadioListTile<String?>, 'Ana')).groupValue, 'g1');
    await t.tap(find.text('Cancelar'));
    await settle(t);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C13 ningún puesto pide guarda: no hay botón de asignar y dice por qué', (t) async {
    final lee = await notice(t);
    expect(lee, contains('Ahora ningún puesto de Casa pide guarda, así que no hay cuál asignarle. Llame a Ana para decirle qué hacer y cierre este aviso.'));
    expect(lee, contains('Cerrar aviso'));
    expect(lee, isNot(contains('Asignarle un puesto')));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C13 si el nombre del guarda no cargó, la frase igual se entiende', (t) async {
    FakeSupabase.failures['rpc/alert_guard_location'] = const {'code': '57014', 'message': 'x'};
    expect(await notice(t), contains('Ahora ningún puesto de Casa pide guarda, así que no hay cuál asignarle. Llame al guarda para decirle qué hacer y cierre este aviso.'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C13 si no se pudo mirar qué puestos piden guarda, lo dice; no dice que ninguno', (t) async {
    FakeSupabase.failures['rpc/site_cover_options'] = const {'code': '57014', 'message': 'x'};
    expect((await notice(t)).where((x) => x.contains('ningún puesto')), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C14 llegó antes de su hora: "Dejarlo entrar ya", no "Asignarle un puesto"', (t) async {
    FakeSupabase.answers['rpc/shift_early_ok'] = 'Ana ya puede recibir Garita. Le avisamos a su teléfono.';
    final lee = await notice(t, shift: 't1');
    expect(lee, isNot(contains('Asignarle un puesto')));
    await t.tap(find.text('Dejarlo entrar ya'));
    await settle(t);
    expect(texts(t), contains('Ana ya puede recibir Garita. Le avisamos a su teléfono.'));
    await FakeSupabase.closeScreen(t);
  });
}
