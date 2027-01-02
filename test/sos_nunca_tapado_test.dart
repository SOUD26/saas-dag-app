import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/push/phone_setup.dart';
import 'package:saas_dag_app/push/push.dart';
import 'package:saas_dag_app/push/push_status.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, person, settle;
import 'support/notebook.dart';

/// "Preparar este teléfono" va encima de la app y nunca la quita (docs/disenos/el-sos-nunca-queda-tapado.md).
class _Alive extends StatefulWidget {
  const _Alive();
  static int born = 0, gone = 0;
  @override
  State<_Alive> createState() => _AliveState();
}

class _AliveState extends State<_Alive> {
  @override
  void initState() {
    super.initState();
    _Alive.born++;
  }

  @override
  void dispose() {
    _Alive.gone++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Center(child: Text('LA APP')));
}

void main() {
  const uid = FakeSupabase.uid;
  const alarm = MethodChannel('saasdag/alarm');
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  /// El teléfono: qué permisos tiene, y qué le pidió la app.
  const codes = {17: SetupItem.notifications, 16: SetupItem.battery, 27: SetupItem.dnd, 13: SetupItem.sms, 4: SetupItem.alwaysLocation};
  final lost = <SetupItem>{};
  final requested = <Object?>[];
  final native = <String>[];
  final dialed = <String>[];
  var registered = 0;
  void counts() {
    if (PushStatus.registering.value) registered++;
  }

  Completer<void>? reading; // la lectura de la ubicación que todavía no contesta

  setUpAll(() async {
    await FakeSupabase.start(timed: true);
    await freshNotebook();
    await FakeSupabase.signIn();
    PushStatus.registering.addListener(counts);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({'terms_ok:$uid': '1', 'beat_notice:$uid': true});
    lost.clear();
    requested.clear();
    native.clear();
    dialed.clear();
    reading = null;
    registered = 0;
    _Alive.born = _Alive.gone = 0;
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
    messenger.setMockMethodCallHandler(alarm, (c) async {
      native.add(c.method);
      return switch (c.method) {
        'manufacturer' => 'huawei',
        'canFullScreen' => !lost.contains(SetupItem.fullScreen),
        'canOverlay' => !lost.contains(SetupItem.overlay),
        'phoneReady' => {
            'autostart': !lost.contains(SetupItem.autostart), 'autostart_auto': true, 'bg_location': !lost.contains(SetupItem.alwaysLocation), //
          },
        _ => null,
      };
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'), (c) async {
      if (c.method == 'checkPermissionStatus') return lost.contains(codes[c.arguments]) ? 0 : 1;
      if (c.method == 'requestPermissions') {
        requested.addAll(c.arguments as List);
        return {for (final p in c.arguments as List) p: lost.contains(codes[p]) ? 0 : 1};
      }
      return true;
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (c) async {
      if (c.method == 'requestPermission') requested.add('gps');
      if (c.method == 'getCurrentPosition') await reading?.future;
      return switch (c.method) {
        'checkPermission' || 'requestPermission' => lost.contains(SetupItem.location) ? 0 : 2,
        'isLocationServiceEnabled' => true,
        'getLastKnownPosition' => null,
        _ => throw PlatformException(code: 'sin GPS'),
      };
    });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/url_launcher'), (c) async {
      if (c.method == 'launch') dialed.add((c.arguments as Map)['url'] as String);
      return true;
    });
  });

  Future<void> prepared([String who = uid]) async => PreparedMark.set(await SharedPreferences.getInstance(), who);

  Future<void> open(WidgetTester t, AppRole role,
      {Widget child = const _Alive(), bool host = false, Size size = const Size(360, 800), double text = 1, String? id}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final p = id == null ? person(role) : Profile(id: id, role: role, fullName: 'Otra', active: true, companyId: 'c1');
    final gate = PushGate(key: ValueKey(p.id), profile: p, child: child);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: TopLayer(child: w!)),
      home: host ? PanicHost(profile: p, showButton: role != AppRole.monitoreo, child: gate) : gate,
    ));
    await settle(t);
  }

  /// Sale a los ajustes del teléfono y vuelve.
  Future<void> back(WidgetTester t) async {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  final page = find.text('Preparar este teléfono');
  final sos = find.byType(PanicButton);
  final call = find.text('Llamar a mi supervisor');
  final go = find.text('Continuar de todos modos');
  final goBack = find.text('Volver');
  Finder strip(SetupItem i) => find.widgetWithText(SetupStrip, i.lost);

  /// "Continuar de todos modos" vale hasta cerrar la app, y en estas pruebas la app es la misma: las que lo tocan (también "Volver") van al final.
  const optional = [SetupItem.dnd, SetupItem.sms, SetupItem.alwaysLocation];

  group('La regla', () {
    test('C31: todas las combinaciones dan una sola respuesta, y la que toca', () {
      const items = SetupItem.values;
      for (final role in [AppRole.guard, AppRole.supervisor, AppRole.companyAdmin, AppRole.monitoreo]) {
        final asks = PhoneSetup.asks(role);
        for (var bits = 0; bits < 1 << items.length; bits++) {
          final missing = {for (final i in items) if (bits >> i.index & 1 == 1) i};
          if (!asks.containsAll(missing)) continue;
          for (final flags in [for (var f = 0; f < 8; f++) f]) {
            final (prepared, skipped, asked) = (flags & 1 > 0, flags & 2 > 0, flags & 4 > 0);
            final s = PhoneSetup(role: role, missing: missing, prepared: prepared, skipped: skipped, asked: asked);
            final must = missing.intersection(PhoneSetup.requires(role)).isNotEmpty;
            final guardOn = role == AppRole.guard && prepared;
            final want = asked
                ? SetupView.prepare
                : guardOn && must
                    ? SetupView.notice
                    : must || missing.isNotEmpty && !skipped
                        ? SetupView.prepare
                        : role == AppRole.guard && missing.contains(SetupItem.xiaomi)
                            ? SetupView.notice
                            : SetupView.ready;
            final why = '$role $missing preparado:$prepared saltado:$skipped pedido:$asked';
            expect(s.view, want, reason: why);
            expect(s.registers, !must || guardOn && !missing.contains(SetupItem.notifications), reason: why);
            // Nadie queda encerrado con todo lo obligatorio dado, y nadie pasa sin ello salvo el guarda ya preparado.
            if (s.view == SetupView.prepare && !must) expect(s.canContinue || s.canGoBack, isTrue, reason: why);
            if (must && !guardOn) expect(s.canContinue || s.canGoBack, isFalse, reason: why);
          }
        }
      }
    });
  });

  group('El guarda ya preparado pierde un permiso', () {
    testWidgets('C1, C2, C9 y C28: sigue en su pantalla con la franja; al arreglarlo se quita sola', (t) async {
      await open(t, AppRole.guard);
      expect(page, findsNothing);
      lost.add(SetupItem.battery);
      registered = 0;
      await back(t);
      expect(find.text('LA APP'), findsOneWidget);
      expect(page, findsNothing);
      expect(strip(SetupItem.battery), findsOneWidget);
      expect(registered, 1, reason: 'con la batería restringida todavía puede sonar');
      await back(t);
      expect(registered, 2, reason: 'en cada regreso');
      await t.tap(find.text('ARREGLAR'));
      await settle(t);
      expect(requested, contains(16));
      lost.clear();
      await back(t);
      expect(find.byType(SetupStrip), findsNothing);
      expect((_Alive.born, _Alive.gone), (1, 0), reason: 'la app nunca se desarmó');
      await finish(t);
    });

    testWidgets('C3, C4 y C28: cualquiera de los demás, también al abrir la app de nuevo', (t) async {
      for (final i in [SetupItem.notifications, SetupItem.fullScreen, SetupItem.overlay, SetupItem.autostart]) {
        await prepared();
        lost
          ..clear()
          ..add(i);
        registered = 0;
        await open(t, AppRole.guard);
        expect(find.text('LA APP'), findsOneWidget, reason: '$i');
        expect(page, findsNothing, reason: '$i');
        expect(strip(i), findsOneWidget, reason: '$i');
        expect(registered, i == SetupItem.notifications ? 0 : 1, reason: '$i');
        await t.pumpWidget(const SizedBox());
      }
      await finish(t);
    });

    testWidgets('C10: faltan dos: primero el más grave y, al arreglarlo, el otro', (t) async {
      await prepared();
      lost.addAll([SetupItem.overlay, SetupItem.notifications]);
      await open(t, AppRole.guard);
      expect(strip(SetupItem.notifications), findsOneWidget);
      expect(find.byType(SetupStrip), findsOneWidget);
      lost.remove(SetupItem.notifications);
      await back(t);
      expect(strip(SetupItem.overlay), findsOneWidget);
      await finish(t);
    });

    testWidgets('La ubicación la avisa su pantalla, no la franja', (t) async {
      await prepared();
      lost.add(SetupItem.location);
      await open(t, AppRole.guard);
      expect(page, findsNothing);
      expect(find.byType(SetupStrip), findsNothing);
      await finish(t);
    });
  });

  group('El teléfono que nunca se preparó', () {
    testWidgets('C5 y C6: con SOS y "Llamar a mi supervisor", sin "Continuar"; sin su teléfono, los números del país', (t) async {
      lost.add(SetupItem.battery);
      await open(t, AppRole.guard);
      expect(page, findsOneWidget);
      expect(sos, findsOneWidget);
      expect(go, findsNothing);
      expect(goBack, findsNothing);
      expect(registered, 0);
      await t.tap(call);
      await settle(t);
      expect(find.text('Falta el teléfono de su supervisor'), findsOneWidget);
      expect(find.textContaining('110'), findsOneWidget);
      expect(find.textContaining('122'), findsOneWidget);
      await finish(t);
    });

    testWidgets('C8: otra persona en el mismo teléfono: se mira para ella', (t) async {
      await prepared();
      lost.add(SetupItem.battery);
      await open(t, AppRole.guard, id: '00000000-0000-0000-0000-000000000002');
      expect(page, findsOneWidget);
      await finish(t);
    });

    testWidgets('C29: actualiza con un permiso ya perdido: preparación una vez; después, franja', (t) async {
      lost.add(SetupItem.battery);
      await open(t, AppRole.guard);
      expect(page, findsOneWidget);
      expect(sos, findsOneWidget);
      lost.clear();
      await back(t);
      expect(page, findsNothing);
      lost.add(SetupItem.battery);
      await back(t);
      expect(page, findsNothing);
      expect(strip(SetupItem.battery), findsOneWidget);
      expect((_Alive.born, _Alive.gone), (1, 0));
      await finish(t);
    });
  });

  group('Supervisor, administrador y monitoreo', () {
    testWidgets('C25, C26 y C13: ya preparados pierden las notificaciones: la página encima, y su app viva debajo', (t) async {
      for (final role in [AppRole.supervisor, AppRole.companyAdmin, AppRole.monitoreo]) {
        lost.clear();
        _Alive.born = _Alive.gone = 0;
        await open(t, role);
        expect(page, findsNothing);
        lost.add(SetupItem.notifications);
        await back(t);
        expect(page, findsOneWidget, reason: '$role');
        expect(go, findsNothing);
        expect(find.byType(SetupStrip), findsNothing);
        expect(sos, role == AppRole.monitoreo ? findsNothing : findsOneWidget, reason: '$role');
        expect(call, findsNothing);
        expect((_Alive.born, _Alive.gone), (1, 0), reason: '$role');
        await t.pumpWidget(const SizedBox());
      }
      await finish(t);
    });

    testWidgets('C27: a Ana la ubicación se la pide la página', (t) async {
      await prepared();
      lost.add(SetupItem.location);
      await open(t, AppRole.supervisor);
      expect(page, findsOneWidget);
      expect(go, findsNothing);
      await finish(t);
    });

    testWidgets('C11: entra un pánico mientras Ana prepara su teléfono: la pantalla roja sale encima', (t) async {
      final now = DateTime.now().toUtc().toIso8601String();
      FakeSupabase.answers['panic_events'] = (Uri u) => u.queryParameters['sender_id'] != null || u.queryParameters['attended_by'] != null
          ? <Object>[]
          : [
              {
                'id': 'p1', 'site_id': 's', 'sender_id': 'beto', 'sender_name': 'Beto', 'sender_role': 'guard', 'happened_at': now, 'created_at': now,
                'attended_at': null, 'help_arrived_at': null, 'closed_at': null, 'escalated_at': now, 'sites': {'name': 'Casa'}, //
              },
            ];
      lost.add(SetupItem.battery);
      await open(t, AppRole.supervisor, host: true, size: const Size(360, 1600));
      expect(page, findsOneWidget, reason: 'sigue debajo');
      expect(find.widgetWithText(FilledButton, 'VOY EN CAMINO').hitTestable(), findsOneWidget);
      await finish(t);
    });
  });

  group('La pantalla del guarda de verdad', () {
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
            'supervisors': [{'name': 'Ana', 'phone': '55507770'}],
          },
        ],
        'shifts': [{'shift_id': 't1', 'id': 't1', 'site_id': 's1', 'post_id': 'p1', 'starts_at': at(-120), 'ends_at': at(400)}],
        'duty': {'post_id': 'p1', 'site_id': 's1', 'since': at(-120), 'stale': false},
      };
    }

    Future<void> beto(WidgetTester t, {double text = 0.55}) async {
      final store = await GuardStore.open(uid);
      await store.setContext(context());
      await store.markContextFresh(DateTime.now());
      await store.setDuty('p1', since: DateTime.now().subtract(const Duration(hours: 2)));
      FakeSupabase.answers['rpc/guard_context'] = (Uri _) => context();
      await open(t, AppRole.guard, child: GuardHome(profile: person(AppRole.guard)), size: const Size(420, 1000), text: text);
      await settle(t);
    }

    State home(WidgetTester t) => t.state(find.byType(GuardHome, skipOffstage: false));

    testWidgets('C2: pierde un permiso de turno: la misma pantalla, y el servicio de turno no se detiene', (t) async {
      await beto(t);
      final before = home(t);
      native.clear();
      lost.add(SetupItem.battery);
      await back(t);
      expect(home(t), same(before));
      expect(native, isNot(contains('dutyStop')));
      expect(strip(SetupItem.battery), findsOneWidget);
      expect(sos.hitTestable(), findsOneWidget, reason: 'C1: con su SOS a la mano');
      await t.tap(find.text('LLAMAR A MI SUPERVISOR'));
      await settle(t);
      expect(find.text('Falta el teléfono de su supervisor'), findsNothing);
      await finish(t);
    });

    testWidgets('C7: desde la preparación el SOS sale de verdad, aunque la página se quite a media presión', (t) async {
      lost.add(SetupItem.battery);
      await beto(t);
      expect(page, findsOneWidget);
      final before = home(t);
      reading = Completer();
      final g = await t.startGesture(t.getCenter(find.descendant(of: find.byType(AppBar), matching: sos).last));
      for (var i = 0; i < 21; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      FakeSupabase.answers['panic_events'] = [{'id': 'p1', 'attended_at': DateTime.now().toUtc().toIso8601String()}]; // alguien va: el SMS no hace falta
      lost.clear(); // el gesto ya se completó y se está leyendo la ubicación
      await back(t);
      expect(page, findsNothing, reason: 'el botón que se presionó ya no está en la pantalla');
      reading!.complete();
      await g.up();
      await t.pump(const Duration(seconds: 2));
      await settle(t);
      expect(page, findsNothing);
      expect(home(t), same(before));
      final left = [for (final o in (await GuardStore.open(uid)).panics) o.kind];
      expect(FakeSupabase.asked.contains('rpc/trigger_panic') || left.contains('panic'), isTrue, reason: 'pedido: ${FakeSupabase.asked.toSet()} cola: $left');
      await finish(t);
    });

    testWidgets('C30: en un teléfono nuevo la app de abajo no pide permisos ni abre avisos por su cuenta', (t) async {
      SharedPreferences.setMockInitialValues({'terms_ok:$uid': '1'}); // sin "Entendido" del aviso del turno
      lost.addAll([SetupItem.battery, SetupItem.sms, SetupItem.location]);
      await beto(t);
      expect(page, findsOneWidget);
      expect(requested, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
      lost.clear();
      await back(t);
      expect(find.text('Su teléfono avisa durante el turno'), findsOneWidget, reason: 'espera a que se quite la página');
      await finish(t);
    });
  });

  testWidgets('C24: la preparación y la franja caben a 360 px con letra grande', (t) async {
    lost.add(SetupItem.battery);
    await open(t, AppRole.guard, text: 1.3);
    expect(page, findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await prepared();
    for (final i in [SetupItem.notifications, SetupItem.battery, SetupItem.fullScreen, SetupItem.overlay, SetupItem.autostart]) {
      lost
        ..clear()
        ..add(i);
      await open(t, AppRole.guard, text: 1.3);
      expect(strip(i), findsOneWidget);
      expect(t.takeException(), isNull, reason: '$i');
      await t.pumpWidget(const SizedBox());
    }
    await finish(t);
  });

  testWidgets('C15 y C12: solo falta lo que se puede saltar: "Continuar", y no vuelve a salir; Julia entra sin ubicación con su aviso', (t) async {
    await prepared();
    lost.addAll(optional);
    await open(t, AppRole.guard);
    expect(page, findsOneWidget);
    await t.scrollUntilVisible(go, 300, scrollable: find.byType(Scrollable).last);
    await t.tap(go);
    await settle(t);
    expect(page, findsNothing);
    await back(t);
    expect(page, findsNothing, reason: 'vale hasta cerrar la app');
    await t.pumpWidget(const SizedBox());
    lost
      ..clear()
      ..add(SetupItem.location);
    await open(t, AppRole.companyAdmin);
    expect(page, findsNothing);
    expect(find.text(NoLocationNotice.text), findsOneWidget);
    expect(find.text('LA APP'), findsOneWidget);
    await finish(t);
  });

  testWidgets('C14: la preparación que él pidió tiene "Volver", y volver no lo saca del turno', (t) async {
    await prepared();
    lost.add(SetupItem.battery);
    await open(t, AppRole.guard);
    reopenPhoneSetup();
    await settle(t);
    expect(page, findsOneWidget);
    expect(sos, findsOneWidget);
    await t.tap(goBack);
    await settle(t);
    expect(page, findsNothing);
    expect(strip(SetupItem.battery), findsOneWidget);
    expect((_Alive.born, _Alive.gone), (1, 0));
    await finish(t);
  });
}
