import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/auth/auth_gate.dart';
import 'package:saas_dag_app/auth/profile_cache.dart';
import 'package:saas_dag_app/auth/session_end.dart';
import 'package:saas_dag_app/auth/session_guard.dart';
import 'package:saas_dag_app/auth/session_renewal.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/modules.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_answer.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/panic/panic_outbox.dart';
import 'package:saas_dag_app/panic/panic_voy.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/login_screen.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/supervisor/supervisor_home.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:saas_dag_app/util/ritmo.dart';
import 'package:saas_dag_app/util/timed_http.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, person, settle, show, texts;
import 'support/notebook.dart' show openApp;

/// Una falla del servidor no borra la sesión (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md).
/// Los primeros casos usan la librería de sesiones real con un servidor de mentira y el reloj de verdad: es ella la que borra.
void main() {
  final json = FakeSupabase.json;
  const old = Duration(seconds: -60);

  http.Response busy(int code) => json(code, {'code': code, 'message': 'the server is busy'});

  /// La librería real con el cliente de la app. [server] contesta la renovación número n (desde 1).
  Future<GoTrueClient> signedIn(FutureOr<http.Response> Function(int n) server,
      {Duration limit = kReadWait, Duration life = old, List<DateTime>? hits}) async {
    var n = 0;
    final c = GoTrueClient(
      url: 'http://x/auth/v1',
      autoRefreshToken: false,
      flowType: AuthFlowType.implicit,
      httpClient: TimedClient(
        limit: limit,
        inner: MockClient((r) async {
          if (!FakeSupabase.renews(r)) return json(200, FakeSupabase.session(life: life));
          hits?.add(DateTime.now());
          return await server(++n);
        }),
      ),
    );
    addTearDown(c.dispose);
    c.onAuthStateChange.listen((_) {}, onError: (_) {});
    await c.signInWithPassword(email: 'a@b.c', password: 'x');
    return c;
  }

  Future<Object?> renew(GoTrueClient c) async {
    try {
      await c.refreshSession();
      return null;
    } catch (e) {
      return e;
    }
  }

  group('Con la librería real', () {
    test('C1: 408, 409, 425 o 429 al renovar: la sesión sigue y se renueva sola al volver el servidor', () async {
      await Future.wait([
        for (final code in const [408, 409, 425, 429])
          () async {
            final c = await signedIn((n) => n < 2 ? busy(code) : json(200, FakeSupabase.session()));
            expect(await renew(c), isNull, reason: '$code');
            expect(c.currentSession!.isExpired, isFalse, reason: '$code: quedó renovada');
          }(),
      ]);
    });

    test('C2: lo que no se entiende tampoco prueba que la sesión terminó', () async {
      final strange = {
        'portal de Wi-Fi': http.Response('<html>Bienvenido</html>', 200, headers: {'content-type': 'text/html'}),
        'cuerpo vacío': http.Response('', 200),
        '{}': json(200, {}),
        'lista': json(200, []),
        'sesión sin usuario': json(200, {...FakeSupabase.session()}..remove('user')),
        'redirección': http.Response('', 302),
        '401 sin código': json(401, {'message': 'Invalid API key'}),
        '400 sin código': http.Response('Bad Request', 400),
        'código desconocido': json(400, {'code': 'algo_nuevo', 'message': 'x'}),
        '500 con un código de la lista': json(500, {'code': 'session_not_found'}),
      };
      await Future.wait([
        for (final s in strange.entries)
          () async {
            final c = await signedIn((n) => n < 2 ? s.value : json(200, FakeSupabase.session()));
            expect(await renew(c), isNull, reason: s.key);
            expect(c.currentSession, isNotNull, reason: s.key);
          }(),
      ]);
    });

    test('C3: cada código de la lista cierra la sesión; uno desconocido no', () async {
      const proves = [
        'refresh_token_not_found', 'refresh_token_already_used', 'session_not_found', 'session_expired', 'user_not_found', 'user_banned',
        'validation_failed',
      ];
      for (final code in proves) {
        for (final field in ['code', 'error_code']) {
          final c = await signedIn((_) => json(400, {field: code, 'msg': 'x'}));
          expect(await renew(c), isA<AuthException>(), reason: code);
          expect(c.currentSession, isNull, reason: '$code en $field');
        }
      }
      // Fuera de la renovación, `validation_failed` no dice nada de la sesión.
      expect(sessionEnded('validation_failed'), isFalse);
      for (final code in [null, '', 'bad_jwt', 'over_request_rate_limit', 'conflict', 'request_timeout', 'unexpected_failure']) {
        expect(sessionEnded(code, renewing: true), isFalse, reason: '$code');
      }
    });

    test('C4: renovar se cuelga: deja de esperar, la sesión sigue y la siguiente vuelta sale', () async {
      expect(TimedClient().limit, const Duration(seconds: 25));
      final hits = <DateTime>[];
      final c = await signedIn((n) => n < 2 ? Completer<http.Response>().future : json(200, FakeSupabase.session()),
          limit: const Duration(milliseconds: 300), hits: hits);
      expect(await renew(c), isNull);
      expect(c.currentSession!.isExpired, isFalse);
      // La espera entre pedidos (5 s) es más larga que el límite de esta prueba y no se cuenta dentro de él.
      expect(hits, hasLength(2));
      expect(hits[1].difference(hits[0]), greaterThan(SessionRenewal.shortest));
    });

    test('C8: la clave mala llega tal cual, sin convertirse en 503', () async {
      final c = GoTrueClient(
        url: 'http://x/auth/v1',
        autoRefreshToken: false,
        flowType: AuthFlowType.implicit,
        httpClient: TimedClient(inner: MockClient((_) async => json(400, {'error_code': 'invalid_credentials', 'msg': 'Invalid login credentials'}))),
      );
      addTearDown(c.dispose);
      await expectLater(c.signInWithPassword(email: 'a@b.c', password: 'mala'),
          throwsA(isA<AuthException>().having((e) => e.message, 'mensaje', 'Invalid login credentials').having((e) => e.code, 'código', 'invalid_credentials')));
    });

    test('C23: con 409 o 503, al instante o a los 5 s, nunca salen dos pedidos en menos de 5 s', () async {
      Future<void> one(int code, Duration slow) async {
        final hits = <DateTime>[];
        final c = await signedIn((_) async {
          await Future<void>.delayed(slow);
          return busy(code);
        }, hits: hits);
        // La app sigue pidiendo cosas: cada una pide el permiso, y con él la renovación.
        var on = true;
        final end = Timer(const Duration(seconds: 32), () => on = false);
        await Future.wait([
          for (var i = 0; i < 3; i++)
            () async {
              while (on) {
                await renew(c);
                await Future<void>.delayed(const Duration(milliseconds: 100));
              }
            }(),
        ]);
        end.cancel();
        final why = '$code, tarda ${slow.inSeconds} s';
        expect(hits.length, inInclusiveRange(4, 10), reason: why);
        for (var i = 1; i < hits.length; i++) {
          expect(hits[i].difference(hits[i - 1]), greaterThanOrEqualTo(SessionRenewal.shortest + slow - const Duration(milliseconds: 50)), reason: why);
        }
        expect(c.currentSession, isNotNull, reason: why);
      }

      await Future.wait([
        for (final code in [409, 503])
          for (final slow in [Duration.zero, const Duration(seconds: 5)]) one(code, slow),
      ]);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('C24: sin señal no hay espera, y quien entra después no hereda la del anterior', () async {
      final hits = <DateTime>[];
      final c = await signedIn((n) => n < 2 ? throw const SocketException('Failed host lookup') : json(200, FakeSupabase.session()), hits: hits);
      expect(await renew(c), isNull);
      expect(hits[1].difference(hits[0]), lessThan(const Duration(seconds: 2)), reason: 'volvió la señal: renueva ya');

      final keys = <String>[];
      final client = TimedClient(inner: MockClient((r) async {
        keys.add(r.body);
        return r.body.contains('"b"') ? json(200, FakeSupabase.session()) : busy(409);
      }));
      Future<int> ask(String key) async =>
          (await client.post(Uri.parse('http://x/auth/v1/token?grant_type=refresh_token'), body: '{"refresh_token":"$key"}')).statusCode;
      expect(await ask('a'), 503);
      final t0 = DateTime.now();
      expect(await ask('b'), 200);
      expect(DateTime.now().difference(t0), lessThan(const Duration(seconds: 1)));
    });

    test('C25: salió bien en el servidor y la respuesta se perdió: con la misma llave sigue la sesión', () async {
      final c = await signedIn((n) => n < 2 ? throw http.ClientException('Connection closed before full header was received') : json(200, FakeSupabase.session(key: 'nueva')));
      expect(await renew(c), isNull);
      expect(c.currentSession!.refreshToken, 'nueva');
    });
  });

  testWidgets('C23: en 10 minutos, pidiendo sin parar, no pasan de 12 pedidos por minuto', (t) async {
    for (final slow in [Duration.zero, const Duration(seconds: 5)]) {
      for (final code in [409, 503]) {
        var n = 0, on = true;
        final client = TimedClient(inner: MockClient((_) async {
          n++;
          await Future<void>.delayed(slow);
          return busy(code);
        }));
        unawaited(() async {
          while (on) {
            await client.post(Uri.parse('http://x/auth/v1/token?grant_type=refresh_token'), body: 'a');
          }
        }());
        await t.pump(const Duration(minutes: 10));
        on = false;
        await t.pump(const Duration(minutes: 1));
        expect(n, inInclusiveRange(50, 121), reason: '$code, tarda ${slow.inSeconds} s');
      }
    }
  });

  // ───── Dentro de la app ─────

  const alarm = MethodChannel('saasdag/alarm');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  void quietPhone() {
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
  }

  Map<String, dynamic> guardContext() {
    String at(int min) => DateTime.now().toUtc().add(Duration(minutes: min)).toIso8601String();
    return {
      'server_time': at(0),
      'company': {'id': 'c1', 'name': 'Empresa'},
      'guard': {'name': 'Beto', 'phone': '5550'},
      'sites': [
        {
          'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
          'posts': [{'id': 'p1', 'name': 'Garita'}],
        },
      ],
      'shifts': [{'shift_id': 't1', 'id': 't1', 'site_id': 's1', 'post_id': 'p1', 'starts_at': at(-120), 'ends_at': at(400)}],
      'duty': {'post_id': 'p1', 'site_id': 's1', 'since': at(-120), 'stale': false},
    };
  }

  Map<String, Object?> profileRow(AppRole role) => {
        'id': FakeSupabase.uid, 'role': role == AppRole.companyAdmin ? 'company_admin' : role.name, 'full_name': 'Persona Prueba', 'active': true, 'company_id': 'c1',
        'companies': {'name': 'Empresa', 'code': 'ABC'}, 'clients': null,
      };

  group('En la app', () {
    setUpAll(() => FakeSupabase.start(timed: true));
    setUp(() async {
      await openApp();
      NoteSender.instance.stop();
      quietPhone();
      SharedPreferences.setMockInitialValues({});
      SessionGuard.ended.value = null;
      FakeSupabase.auth = null;
      FakeSupabase.failures.clear();
      FakeSupabase.asked.clear();
      FakeSupabase.sent.clear();
      FakeSupabase.answers
        ..clear()
        ..addAll(healthy())
        ..['monitor_shifts'] = [{'id': 'm1', 'started_at': '2026-12-26T12:00:00Z'}]
        ..['rpc/my_modules'] = {'monitoreo': true};
    });
    tearDown(() => FakeSupabase.auth = null);

    var entries = 0;
    Future<void> signIn(WidgetTester t, Duration life) async {
      final key = 'llave ${++entries}'; // cada entrada tiene la suya, como en el servidor
      FakeSupabase.auth = (r) => FakeSupabase.renews(r) ? null : json(200, FakeSupabase.session(life: life, key: key));
      await t.runAsync(FakeSupabase.signIn);
    }

    Future<void> remember(AppRole role) async {
      await ProfileCache.save(FakeSupabase.uid, Map<String, dynamic>.from(profileRow(role)));
      await (await SharedPreferences.getInstance()).setString('terms_ok:${FakeSupabase.uid}', '1'); // ya los había aceptado
      if (role != AppRole.guard) return;
      final store = await GuardStore.open(FakeSupabase.uid);
      await store.setContext(guardContext());
      await store.markContextFresh(DateTime.now());
      await store.setDuty('p1', since: DateTime.now().subtract(const Duration(hours: 2)));
    }

    final homes = {AppRole.guard: GuardHome, AppRole.supervisor: SupervisorHome, AppRole.monitoreo: MonitorHome};

    /// Todo lo de la sesión y de la base contesta con [say].
    void everything(FutureOr<http.Response> Function() say) => FakeSupabase.auth = (_) => say();

    for (final role in homes.keys) {
      final n = role == AppRole.guard ? 'C5' : 'C6';
      testWidgets('$n: ${role.name}: app quieta más que el permiso, sin señal y luego 409: sigue en su pantalla', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux; // sin la preparación del teléfono
        await signIn(t, old);
        await remember(role);
        AppModules.clear();
        everything(() => throw const SocketException('Failed host lookup'));
        await show(t, const AuthGate(), size: const Size(420, 3000));
        await t.pump(const Duration(minutes: 1));
        expect(find.byType(homes[role]!), findsOneWidget, reason: 'sin señal');
        everything(() => busy(409));
        await t.pump(const Duration(minutes: 6)); // pasa también la revisión de cada 5 minutos
        await settle(t);
        expect(find.byType(homes[role]!), findsOneWidget, reason: 'con 409');
        expect(find.byType(LoginScreen), findsNothing);
        expect(supabase.auth.currentSession, isNotNull);
        expect(SessionGuard.ended.value, isNull);
        if (role != AppRole.monitoreo) expect(find.byType(PanicButton), findsWidgets, reason: 'su SOS');
        if (role == AppRole.guard) {
          expect((await GuardStore.open(FakeSupabase.uid)).dutyPostId, 'p1');
          expect(texts(t).join(' | '), contains('Garita'));
        }
        FakeSupabase.auth = null;
        await FakeSupabase.closeScreen(t);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('C7: se abre con el permiso vencido y el servidor en 409: abre con lo guardado, no en la pantalla de entrar', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await signIn(t, old);
      await remember(AppRole.guard);
      everything(() => busy(409));
      await show(t, const AuthGate(), size: const Size(420, 3000));
      expect(find.byType(GuardHome), findsOneWidget);
      await t.pump(const Duration(minutes: 2));
      expect(find.byType(GuardHome), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      FakeSupabase.auth = null;
      await FakeSupabase.closeScreen(t);
      debugDefaultTargetPlatformOverride = null;
    });

    // ───── Pánico con el permiso vencido y el servidor recién sano ─────

    /// El permiso venció y el servidor lleva un rato contestando 409. Se sana justo después de rechazar: lo más que se puede esperar.
    Future<void> justHealed(WidgetTester t) async {
      await signIn(t, old);
      var refused = 0;
      FakeSupabase.auth = (r) {
        if (!FakeSupabase.renews(r)) return null;
        refused++;
        return busy(409);
      };
      unawaited(supabase.from('sites').select().then((_) {}, onError: (_) {}));
      for (var i = 0; i < 200 && refused < 2; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(refused, 2);
      FakeSupabase.auth = null;
      FakeSupabase.asked.clear();
    }

    /// Cuánto tarda [done], en pasos de 100 ms.
    Future<Duration> until(WidgetTester t, bool Function() done) async {
      var ms = 0;
      while (!done() && ms < 40000) {
        await t.pump(const Duration(milliseconds: 100));
        ms += 100;
      }
      return Duration(milliseconds: ms);
    }

    const soon = Duration(milliseconds: 6500); // 6 s de espera y la lectura del GPS de mentira
    int times(String rpc) => FakeSupabase.asked.where((x) => x == 'rpc/$rpc').length;

    Future<void> hold(WidgetTester t) async {
      final g = await t.startGesture(t.getCenter(find.byType(PanicButton).first));
      for (var i = 0; i < 24; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      await g.up();
    }

    for (final role in [AppRole.supervisor, AppRole.companyAdmin]) {
      testWidgets('C36: el SOS en ruta de ${role.name} sale en 6 s o menos, en su primer intento', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        await show(t, Scaffold(body: Center(child: PanicButton(role: role, size: 84))), size: const Size(420, 900));
        await justHealed(t);
        FakeSupabase.answers['rpc/panic_route'] = 'ok';
        final tries = <DateTime>[];
        final real = PanicOutbox.trigger;
        PanicOutbox.trigger = (e) {
          tries.add(DateTime.now());
          return real(e);
        };
        addTearDown(() => PanicOutbox.trigger = real);
        await hold(t);
        final took = await until(t, () => times('panic_route') > 0);
        expect(took, lessThanOrEqualTo(soon));
        await settle(t);
        expect(tries, hasLength(1), reason: 'no hubo un primer intento perdido');
        expect(times('panic_route'), 1);
        expect(find.textContaining('PÁNICO RECIBIDO'), findsWidgets);
        await FakeSupabase.closeScreen(t);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('C36: el SOS del guarda sin llave en el teléfono sale en 6 s o menos, en su primer intento', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await signIn(t, const Duration(hours: 1));
      await remember(AppRole.guard);
      FakeSupabase.answers['rpc/guard_context'] = guardContext();
      await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(420, 3000));
      await justHealed(t);
      final progress = ValueNotifier(PanicProgress.start(DateTime.now()));
      unawaited(PanicContext.guardSend!('sos', const Place(), progress));
      expect(await until(t, () => progress.value.received), lessThanOrEqualTo(soon));
      expect(times('trigger_panic'), 1);
      expect((await GuardStore.open(FakeSupabase.uid)).panics, isEmpty, reason: 'no pasó por la cola');
      await FakeSupabase.closeScreen(t);
      debugDefaultTargetPlatformOverride = null;
    });

    void openPanic() {
      final now = DateTime.now().toUtc().toIso8601String();
      FakeSupabase.answers['panic_events'] = (Uri u) => u.queryParameters['attended_by'] != null || u.queryParameters['sender_id'] != null
          ? <Object>[]
          : [
              {
                'id': 'p1', 'site_id': 's1', 'sender_id': 'beto', 'sender_name': 'Beto', 'sender_role': 'guard', 'sender_phone': '5550',
                'happened_at': now, 'created_at': now, 'attended_at': null, 'attended_by': null, 'attended_name': null, 'guard_cancel_at': null,
                'help_arrived_at': null, 'closed_at': null, 'escalated_at': now, 'sites': {'name': 'Casa'},
              },
            ];
    }

    for (final (role, label) in [
      (AppRole.supervisor, 'VOY EN CAMINO'),
      (AppRole.companyAdmin, 'VOY EN CAMINO'),
      (AppRole.monitoreo, 'ATENDIENDO'),
    ]) {
      testWidgets('C37: ${role.name} atiende un pánico: queda en el primer intento, sin decir que el sistema no responde', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        await signIn(t, const Duration(hours: 1));
        openPanic();
        FakeSupabase.answers['rpc/attend_panic'] = true;
        await show(t, TopLayer(child: PanicHost(profile: person(role), child: const Scaffold(body: Text('Inicio')))), size: const Size(420, 1800));
        await justHealed(t);
        await t.tap(find.widgetWithText(FilledButton, label));
        final said = <String>{};
        final took = await until(t, () {
          said.addAll(texts(t));
          return times('attend_panic') > 0;
        });
        expect(took, lessThanOrEqualTo(soon));
        await settle(t);
        said.addAll(texts(t));
        expect(times('attend_panic'), 1);
        expect(said.where((x) => x.contains('no responde') || x.contains('No hubo respuesta')), isEmpty);
        await FakeSupabase.closeScreen(t);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('C37: el "Voy en camino" del compañero queda en el primer intento', (t) async {
      await justHealed(t);
      FakeSupabase.answers['rpc/panic_coming'] = {'ok': true};
      ({bool ok, bool queued, String? message, Map<String, dynamic>? data})? r;
      unawaited(PanicVoy.say('p1').then((x) => r = x));
      expect(await until(t, () => r != null), lessThanOrEqualTo(soon));
      expect(r!.ok, isTrue);
      expect(r!.queued, isFalse);
      expect(times('panic_coming'), 1);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C38: la web de quien recibe pánicos: la lista de abiertos y lo que hace sonar la página contestan en 6 s o menos', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      await justHealed(t);
      FakeSupabase.answers['rpc/web_listen'] = {'rings': [{'id': 'r1', 'kind': 'panic'}]};
      openPanic();
      // Como lo pide `web_alarm_web.dart` (ese archivo solo compila para el navegador): la misma función, con el mismo ritmo.
      final src = File('lib/alerts/web_alarm_web.dart').readAsStringSync();
      expect(src, contains("supabase.rpc('web_listen'"));
      expect(src, contains('Ritmo.urgent('));
      Object? rings;
      final listen = Ritmo<Object?>.urgent(() => supabase.rpc('web_listen', params: {'p_sound': 'ok', 'p_notif': true}),
          every: Every.alarms, got: (r) {
        rings = r;
        return true;
      });
      unawaited(listen.start());
      await t.pumpWidget(MaterialApp(home: TopLayer(child: PanicHost(profile: person(AppRole.monitoreo), child: const Scaffold(body: Text('Inicio'))))));
      var heard = Duration.zero;
      final took = await until(t, () {
        if (rings == null) heard += const Duration(milliseconds: 100);
        return rings != null && find.widgetWithText(FilledButton, 'ATENDIENDO').evaluate().isNotEmpty;
      });
      expect(heard, lessThanOrEqualTo(soon));
      expect(took, lessThanOrEqualTo(soon));
      listen.dispose();
      await FakeSupabase.closeScreen(t);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  test('C39: la espera más larga cabe en un solo intento de cualquier llamada de pánico', () {
    // Lo que aguanta de verdad cada llamada, leído del código: `.rpc('nombre'…).timeout(…)`.
    final limits = <String, int>{};
    final open = <String>{};
    for (final f in [
      ...Directory('lib/panic').listSync(recursive: true).whereType<File>(),
      File('lib/screens/guard/guard_home.dart'),
    ]) {
      final src = f.readAsStringSync();
      for (final m in RegExp(r"\.rpc\('(\w+)'").allMatches(src)) {
        // La pantalla del guarda también consulta cosas que no son del pánico (quién ocupa cada puesto).
        if (f.path.endsWith('guard_home.dart') && !m.group(1)!.contains('panic')) continue;
        final rest = src.substring(m.end, src.indexOf(';', m.end));
        final t = RegExp(r'\.timeout\(const Duration\(seconds: (\d+)\)\)').firstMatch(rest);
        final s = t == null ? null : int.parse(t.group(1)!);
        if (s == null) {
          open.add(m.group(1)!); // sin límite propio: el del cliente, 25 s
        } else {
          limits[m.group(1)!] = [s, limits[m.group(1)!] ?? s].reduce((a, b) => a < b ? a : b);
        }
      }
    }
    // Las que se miraron al decidir el ritmo. Una nueva que salga de aquí hay que mirarla.
    expect(limits.keys, containsAll(['trigger_panic', 'panic_route', 'panic_coming', 'panic_arrive', 'panic_position', 'panic_guard_cancel', 'panic_ticket_issue', 'panic_lane_info']));
    expect(open, contains('attend_panic'), reason: 'su límite lo pone PanicAnswer.each');
    // No manda nada: renueva los números del SMS. Si no alcanza, el SMS sale ya con los guardados y se vuelve a pedir en la próxima
    // vuelta (tabla del diseño). Alargar su límite atrasaría ese SMS.
    expect(limits.remove('panic_sms_contacts'), 4);
    for (final e in limits.entries) {
      expect(SessionRenewal.longest, lessThan(Duration(seconds: e.value)), reason: e.key);
    }
    expect(SessionRenewal.longest, lessThan(PanicAnswer.each));
    expect(SessionRenewal.shortest, lessThanOrEqualTo(SessionRenewal.longest));
  });
}
