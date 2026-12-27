import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/auth/auth_gate.dart';
import 'package:saas_dag_app/auth/profile_cache.dart';
import 'package:saas_dag_app/auth/session_guard.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/guard_panic.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_ticket.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/login_screen.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, person, settle, show, texts;

/// Lo que ve y puede hacer quien perdió la sesión sin cerrarla (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md).
void main() {
  const uid = FakeSupabase.uid;
  const alarm = MethodChannel('saasdag/alarm');
  final json = FakeSupabase.json;
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  /// Lo que salió por la llave del teléfono, y lo que contesta el servidor a cada uno.
  final posted = <Map<String, dynamic>>[];
  late FutureOr<http.Response> Function() server;
  final network = PanicTicket.post;

  setUpAll(() => FakeSupabase.start(timed: true));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SessionGuard.entered();
    posted.clear();
    server = () => http.Response('"ok"', 200);
    PanicTicket.post = (_, __, body) async {
      posted.add(jsonDecode(body) as Map<String, dynamic>);
      return await server();
    };
    FakeSupabase.auth = null;
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
    messenger.setMockMethodCallHandler(alarm, (_) async => null);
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
  tearDown(() {
    PanicTicket.post = network;
    FakeSupabase.auth = null;
  });

  Map<String, dynamic> context() {
    String at(int min) => DateTime.now().toUtc().add(Duration(minutes: min)).toIso8601String();
    return {
      'server_time': at(0),
      'company': {'id': 'c1', 'name': 'Empresa'},
      'guard': {'name': 'Beto', 'phone': '5550'},
      'sites': [
        {
          'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
          'posts': [{'id': 'p1', 'name': 'Garita'}],
          'supervisors': [{'name': 'Sahir', 'phone': '7770'}],
        },
      ],
      'shifts': [{'shift_id': 't1', 'id': 't1', 'site_id': 's1', 'post_id': 'p1', 'starts_at': at(-120), 'ends_at': at(400)}],
      'duty': {'post_id': 'p1', 'site_id': 's1', 'since': at(-120), 'stale': false},
    };
  }

  /// Lo que este teléfono tiene guardado del guarda. [key]: la llave de pánico.
  Future<GuardStore> phoneOf({bool duty = true, bool key = true}) async {
    final p = await SharedPreferences.getInstance();
    if (key) await p.setString('panic_ticket_v1', jsonEncode({'uid': uid, 'token': 'llave'}));
    await p.setString('terms_ok:$uid', '1');
    final store = await GuardStore.open(uid);
    await store.setContext(context());
    await store.markContextFresh(DateTime.now());
    if (duty) await store.setDuty('p1', since: DateTime.now().subtract(const Duration(hours: 2)));
    return store;
  }

  void platform(TargetPlatform p) => debugDefaultTargetPlatformOverride = p;
  Future<void> finish(WidgetTester t) async {
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> login(WidgetTester t) => show(t, const LoginScreen(), size: const Size(420, 2600));

  /// El servidor cerró la sesión del guarda y está en la pantalla de entrar.
  Future<GuardStore> closedGuard(WidgetTester t, {bool duty = true, bool key = true}) async {
    final store = await phoneOf(duty: duty, key: key);
    await SessionGuard.closed(uid: uid, role: AppRole.guard);
    await login(t);
    return store;
  }

  final sos = find.byType(PanicButton);

  Future<void> press(WidgetTester t) async {
    final g = await t.startGesture(t.getCenter(sos));
    for (var i = 0; i < 24; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await g.up();
    await t.pump(const Duration(seconds: 2)); // la lectura del GPS
    await settle(t);
  }

  String all(WidgetTester t) => texts(t).join(' | ');

  /// Pasa la ventana de "¿fue un error?" y queda la pantalla de llamadas con el estado.
  Future<void> toCalls(WidgetTester t) async {
    await t.pump(const Duration(seconds: 1));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await settle(t);
  }

  const why = 'Pasa si entró con su usuario en otro teléfono, si le cambiaron la clave o si desactivaron su cuenta.';
  const withDuty = 'Su sesión se cerró en este teléfono, que tenía un turno sin entregar. $why '
      'Entre de nuevo: ahí verá si su turno sigue abierto, y lo pendiente se envía. Si no puede entrar, llame a su supervisor.';
  const withoutDuty = 'Su sesión se cerró en este teléfono. $why Entre de nuevo; si no puede, llame a su supervisor.';

  testWidgets('C10: el servidor cierra la sesión de un guarda en turno: ve por qué y el SOS, también si cierra y abre la app', (t) async {
    platform(TargetPlatform.linux);
    await t.runAsync(FakeSupabase.signIn);
    await phoneOf();
    await ProfileCache.save(uid, {'id': uid, 'role': 'guard', 'full_name': 'Beto', 'active': true, 'company_id': 'c1'});
    FakeSupabase.answers['rpc/guard_context'] = context();
    FakeSupabase.answers['profiles'] = [{'id': uid, 'role': 'guard', 'full_name': 'Beto', 'active': true, 'company_id': 'c1'}];
    await show(t, const AuthGate(), size: const Size(420, 2600));
    expect(find.byType(GuardHome), findsOneWidget);
    FakeSupabase.auth = (r) => r.url.path == '/auth/v1/user' ? json(403, {'error_code': 'session_not_found', 'msg': 'x'}) : null;
    await t.pump(const Duration(minutes: 5));
    await settle(t);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text(withDuty), findsOneWidget);
    expect(find.text('¿Está en peligro? Mantenga presionado 2 segundos. No necesita entrar.'), findsOneWidget);
    expect(sos, findsOneWidget);

    await t.pumpWidget(const SizedBox());
    SessionGuard.ended.value = null; // la app se cerró: solo queda lo guardado
    await show(t, const AuthGate(), size: const Size(420, 2600));
    expect(find.text(withDuty), findsOneWidget);
    expect(sos, findsOneWidget);
    await finish(t);
  });

  testWidgets('C11: ese SOS sale por la llave con su sitio y su puesto, una sola vez, y dice "recibido" solo cuando contestan', (t) async {
    platform(TargetPlatform.linux);
    final answer = Completer<http.Response>();
    server = () => answer.future;
    final store = await closedGuard(t);
    await press(t);
    expect(posted, hasLength(1));
    expect((posted[0]['p_ticket'], posted[0]['p_site_id'], posted[0]['p_post_id']), ('llave', 's1', 'p1'));
    expect(all(t), contains('ENVIANDO PÁNICO…'));
    expect(all(t), isNot(contains('PÁNICO RECIBIDO')));
    answer.complete(http.Response('"ok"', 200));
    await settle(t);
    expect(all(t), contains('PÁNICO RECIBIDO'));
    await t.pump(const Duration(minutes: 1));
    expect(posted, hasLength(1));
    expect(store.outbox.where((o) => o.kind == 'panic'), isEmpty);
    await finish(t);
  });

  testWidgets('C12: sin señal dice que no ha llegado, reintenta solo y sale al volver', (t) async {
    platform(TargetPlatform.linux);
    server = () => throw http.ClientException('Failed host lookup');
    final store = await closedGuard(t);
    await press(t);
    await toCalls(t);
    expect(all(t), contains('Todavía no llega al sistema: se sigue intentando solo.'));
    expect(all(t), contains('si se cierra, deja de intentarse.'));
    expect(store.outbox.where((o) => o.kind == 'panic'), hasLength(1), reason: 'guardado: si se cierra la app no se pierde');
    server = () => http.Response('"ok"', 200);
    await t.pump(PanicWithoutSession.every);
    await settle(t);
    expect(all(t), contains('PÁNICO RECIBIDO'));
    expect({for (final p in posted) p['p_id']}, hasLength(1), reason: 'siempre el mismo pánico');
    await finish(t);
  });

  testWidgets('C13: el servidor no acepta la llave: lo dice con los números para llamar, y no se queda en "ENVIANDO"', (t) async {
    platform(TargetPlatform.linux);
    server = () => json(403, {'code': '42501', 'message': 'No autorizado'});
    final store = await closedGuard(t);
    await press(t);
    expect(all(t), contains('EL PÁNICO NO HA ENTRADO AL SISTEMA'));
    await toCalls(t);
    expect(all(t), contains('EL PÁNICO NO HA ENTRADO AL SISTEMA'));
    expect(
        all(t),
        contains('Por ahora este teléfono no puede mandarlo sin su usuario. Llame ahora: las llamadas sí funcionan. '
            'Si puede, entre con su usuario y sale solo.'));
    expect(all(t), contains('110'));
    expect(all(t), contains('Sahir'), reason: 'su supervisor');
    expect(all(t), isNot(contains('ENVIANDO')));
    expect(store.outbox.where((o) => o.kind == 'panic'), hasLength(1), reason: 'al entrar con su usuario sale');
    await finish(t);
  });

  /// Un teléfono Android con carril. [status] es lo que contesta cuando le preguntan cómo va.
  ({List<MethodCall> calls, Map<String, Object?> status}) lane() {
    final calls = <MethodCall>[];
    final status = <String, Object?>{};
    messenger.setMockMethodCallHandler(alarm, (c) async {
      calls.add(c);
      return switch (c.method) {
        'panicLaneConfig' || 'panicLaneFire' => true,
        'panicLaneStatus' => {'pressed_at': DateTime.now().millisecondsSinceEpoch, ...status},
        _ => null,
      };
    });
    return (calls: calls, status: status);
  }

  testWidgets('C14: con carril, el SOS sale por él diciendo que no hay sesión, y no sale otro por la cola', (t) async {
    platform(TargetPlatform.android);
    final phone = lane();
    final store = await closedGuard(t);
    await press(t);
    final fired = phone.calls.where((c) => c.method == 'panicLaneFire').toList();
    expect(fired, hasLength(1));
    final a = fired.single.arguments as Map;
    expect((a['no_session'], a['site_id'], a['post_id']), (true, 's1', 'p1'));
    phone.status['sent_at'] = DateTime.now().millisecondsSinceEpoch;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    expect(all(t), contains('PÁNICO RECIBIDO'));
    expect(posted, isEmpty);
    expect(store.outbox.where((o) => o.kind == 'panic'), isEmpty);
    await finish(t);
  });

  testWidgets('C15: el guarda que cierra su sesión a mano no ve la explicación ni el SOS', (t) async {
    platform(TargetPlatform.linux);
    await t.runAsync(FakeSupabase.signIn);
    await phoneOf();
    FakeSupabase.answers['rpc/guard_context'] = context();
    FakeSupabase.answers['profiles'] = [{'id': uid, 'role': 'guard', 'full_name': 'Beto', 'active': true, 'company_id': 'c1'}];
    await show(t, const AuthGate(), size: const Size(420, 2600));
    unawaited(supabase.auth.signOut(scope: SignOutScope.local));
    await settle(t);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(SessionGuard.ended.value, isNull);
    expect(sos, findsNothing);
    expect(all(t), isNot(contains('Su sesión se cerró')));
    await finish(t);
  });

  testWidgets('C15: el guarda sin turno al que el servidor le cierra la sesión: el motivo y los números, sin SOS', (t) async {
    platform(TargetPlatform.linux);
    await closedGuard(t, duty: false);
    expect(find.text(withoutDuty), findsOneWidget);
    expect(all(t), contains('110'));
    expect(sos, findsNothing);
    expect(PanicContext.guardSend, isNull);
    await finish(t);
  });

  testWidgets('C16: entra otra persona en ese teléfono: la explicación y el SOS del anterior desaparecen', (t) async {
    platform(TargetPlatform.linux);
    await phoneOf();
    await SessionGuard.closed(uid: uid, role: AppRole.guard);
    await show(t, const AuthGate(), size: const Size(420, 2600));
    expect(sos, findsOneWidget);
    const other = '00000000-0000-0000-0000-000000000002';
    FakeSupabase.auth = (r) => r.url.path == '/auth/v1/token' ? json(200, FakeSupabase.session(uid: other)) : null;
    FakeSupabase.answers['profiles'] = [{'id': other, 'role': 'client', 'full_name': 'Ana', 'active': true, 'company_id': 'c1'}];
    unawaited(FakeSupabase.signIn());
    await settle(t);
    expect(SessionGuard.ended.value, isNull);
    expect(PanicContext.guardSend, isNull);
    expect(sos, findsNothing);
    unawaited(supabase.auth.signOut(scope: SignOutScope.local));
    await settle(t);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(all(t), isNot(contains('Su sesión se cerró')));
    expect((await SharedPreferences.getInstance()).getString('session_ended_v1'), isNull);
    await finish(t);
  });

  group('C17: cada quien lee lo suyo', () {
    const desk = 'Su sesión se cerró. Pasa si le cambiaron la clave, si desactivaron su cuenta o si pasó mucho tiempo sin usarla. '
        'Mientras no entre, aquí no le suena ninguna alerta. Entre de nuevo; si no puede, avise a su';
    const plain = 'Su sesión se cerró. Entre de nuevo; si no puede, avise a su administrador.';
    for (final (name, role, gate, text, numbers) in [
      ('supervisor', AppRole.supervisor, false, '$desk administrador.', true),
      ('monitoreo', AppRole.monitoreo, false, '$desk administrador.', true),
      ('administrador', AppRole.companyAdmin, false, '$desk proveedor.', true),
      ('súper admin', AppRole.superAdmin, false,
          'Su sesión se cerró. Pasa si se cambió la clave o si pasó mucho tiempo sin usarla. Entre de nuevo con su correo y su clave.', false),
      ('cliente', AppRole.client, false, plain, false),
      ('condómino', AppRole.resident, false, plain, false),
      ('rol sin leer', null, false, plain, false),
      ('garita', null, true,
          'Esta computadora ya no está vinculada como garita. Pida al administrador un código nuevo y toque «Es la computadora de la garita: '
              'vincular con código». Si quedaron ingresos sin enviar, no salen con el código nuevo: avise al administrador para anotarlos.', false),
    ]) {
      testWidgets(name, (t) async {
        platform(TargetPlatform.linux);
        await SessionGuard.closed(uid: uid, role: role, gate: gate);
        await login(t);
        expect(find.text(text), findsOneWidget);
        expect(find.text('Si es una emergencia, llame:'), numbers ? findsOneWidget : findsNothing);
        expect(sos, findsNothing);
        await finish(t);
      });
    }
  });

  testWidgets('C28: la pantalla de entrar ya estaba abierta: al llegar el aviso muestra el mensaje y manda lo pendiente', (t) async {
    platform(TargetPlatform.linux);
    final store = await phoneOf();
    await store.enqueue(GuardOp(id: 'viejo', kind: 'panic', label: 'Pánico', at: DateTime.now(), params: {'p_id': 'viejo', 'p_site_id': 's1'}));
    await login(t);
    expect(all(t), isNot(contains('Su sesión se cerró')));
    expect(posted, isEmpty);
    await SessionGuard.closed(uid: uid, role: AppRole.guard);
    await settle(t);
    expect(find.text(withDuty), findsOneWidget);
    expect(sos, findsOneWidget);
    expect(posted.map((p) => p['p_id']), ['viejo']);
    expect(store.outbox, isEmpty);
    await finish(t);
  });

  testWidgets('C29: otra pestaña recibe el cierre sin motivo: lo dice y no borra lo que guardó la primera', (t) async {
    platform(TargetPlatform.linux);
    await SessionGuard.closed(uid: uid, role: AppRole.supervisor);
    final saved = (await SharedPreferences.getInstance()).getString('session_ended_v1');
    SessionGuard.ended.value = null; // la segunda pestaña: el mismo equipo, otra memoria
    await AuthGate.left(AuthState(AuthChangeEvent.signedOut, null, fromBroadcast: true), uid, gate: false);
    await login(t);
    expect(
        find.text('Su sesión se cerró en otra pestaña de este navegador. Si no la cerró usted, ahí se explica por qué. Entre de nuevo.'),
        findsOneWidget);
    expect(sos, findsNothing);
    expect((await SharedPreferences.getInstance()).getString('session_ended_v1'), saved);
    // Si después se sabe el motivo, manda el motivo.
    await SessionGuard.closed(uid: uid, role: AppRole.supervisor);
    await settle(t);
    expect(all(t), contains('aquí no le suena ninguna alerta'));
    await finish(t);
  });

  testWidgets('C30: por el carril, llave no aceptada: lo mismo que por la cola; con SMS confirmado, "MENSAJE ENVIADO"; al entrar sale una vez', (t) async {
    platform(TargetPlatform.android);
    final phone = lane();
    await closedGuard(t);
    await press(t);
    phone.status.addAll({'key_bad': true, 'pressed_at': DateTime.now().millisecondsSinceEpoch});
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(all(t), contains('EL PÁNICO NO HA ENTRADO AL SISTEMA'));
    await toCalls(t);
    expect(all(t), contains('Por ahora este teléfono no puede mandarlo sin su usuario.'));
    phone.status.addAll({'sms_ok': 1, 'sms_sent': 1, 'sms_at': DateTime.now().millisecondsSinceEpoch});
    await t.pump(const Duration(seconds: 1));
    await settle(t);
    expect(all(t), contains('MENSAJE ENVIADO'));
    expect(all(t), isNot(contains('NO HA ENTRADO')));

    // Entra con su usuario: el carril dice qué pánico quedó sin mandar y la app lo manda con la sesión.
    final id = (phone.calls.firstWhere((c) => c.method == 'panicLaneFire').arguments as Map)['id'];
    final marked = <Object?>{};
    messenger.setMockMethodCallHandler(alarm, (c) async {
      if (c.method == 'panicLaneMarkSent') marked.add((c.arguments as Map)['id']);
      if (c.method != 'panicLaneNeedingApp') return null;
      return [
        if (!marked.contains(id)) {'id': id, 'pressed_at': DateTime.now().millisecondsSinceEpoch, 'site_id': 's1', 'post_id': 'p1', 'lat': null, 'lng': null},
      ];
    });
    await t.pumpWidget(const SizedBox());
    await t.runAsync(FakeSupabase.signIn);
    FakeSupabase.answers['rpc/guard_context'] = context();
    await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(420, 2600));
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    expect(FakeSupabase.asked.where((x) => x == 'rpc/trigger_panic'), hasLength(1));
    expect((FakeSupabase.sent['rpc/trigger_panic'] as Map)['p_id'], id);
    expect(marked, {id});
    await finish(t);
  });

  testWidgets('C32: la base ya cerró ese turno: el mensaje sigue siendo cierto y el SOS sale; qué cuenta lo decide ella', (t) async {
    platform(TargetPlatform.linux);
    await closedGuard(t);
    expect(all(t), contains('que tenía un turno sin entregar'));
    expect(all(t), contains('ahí verá si su turno sigue abierto'));
    expect(all(t), isNot(contains('su turno sigue abierto.')));
    server = () => http.Response('"fuera de turno"', 200); // la misma puerta contesta igual: el teléfono no decide
    await press(t);
    expect(posted, hasLength(1));
    expect(all(t), contains('PÁNICO RECIBIDO'));
    await finish(t);
  });

  testWidgets('C33: turno sin entregar pero sin llave en el teléfono: no hay botón que no sirva, sí los números', (t) async {
    platform(TargetPlatform.linux);
    await closedGuard(t, key: false);
    expect(find.text(withDuty), findsOneWidget);
    expect(sos, findsNothing);
    expect(PanicContext.guardSend, isNull);
    expect(all(t), contains('110'));
    await finish(t);
  });

  for (final code in [408, 429, 503]) {
    testWidgets('C34: el servidor contesta $code: se reintenta', (t) async {
      platform(TargetPlatform.linux);
      server = () => json(code, {'code': '57014', 'message': 'x'});
      await closedGuard(t);
      await press(t);
      expect(all(t), contains('ENVIANDO PÁNICO…'));
      server = () => http.Response('"ok"', 200);
      await t.pump(PanicWithoutSession.every);
      await settle(t);
      expect(posted, hasLength(2));
      expect(all(t), contains('PÁNICO RECIBIDO'));
      await finish(t);
    });
  }

  testWidgets('C34: un "no" para siempre dice NO SE PUDO ENVIAR y el motivo', (t) async {
    platform(TargetPlatform.linux);
    server = () => json(400, {'code': '22023', 'message': 'Ese pánico es de otra persona.'});
    await closedGuard(t);
    await press(t);
    await toCalls(t);
    expect(all(t), contains('NO SE PUDO ENVIAR'));
    expect(all(t), contains('Ese pánico es de otra persona. Llame ahora: las llamadas sí funcionan.'));
    await t.pump(const Duration(minutes: 1));
    expect(posted, hasLength(1), reason: 'no insiste');
    await finish(t);
  });
}
