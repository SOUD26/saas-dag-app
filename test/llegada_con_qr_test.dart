import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/entry_qr/entry_outbox.dart';
import 'package:saas_dag_app/entry_qr/entry_qr.dart';
import 'package:saas_dag_app/entry_qr/entry_scan.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/screens/admin/shift_entry_scans.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/patrol_code.dart';
import 'package:saas_dag_app/screens/sites/site_entry_qr_card.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart';
import 'package:saas_dag_app/screens/supervisor/shift_cover.dart' show showClockReviewDialog;
import 'package:saas_dag_app/widgets/qr_scan_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show person, settle, show;

/// Contrato de turnos v1.9, R18: en un sitio sin GPS la llegada se marca con el QR de la entrada.
/// Lo que contesta Android por su contador "desde que encendió".
void phoneUpClock(Map<String, int> v) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('saasdag/alarm'), (c) async => c.method == 'upClock' ? v : null);

void main() {
  const code = 'AE63C7BB7FB044C484D8';
  final hash = patrolHash(code);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
    // El lector de mentira: sin permiso de cámara (2). Lo leído lo pone cada prueba.
    const scanner = 'dev.steenbakker.mobile_scanner/scanner';
    final m = TestWidgetsFlutterBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('$scanner/method'), (c) async => c.method == 'state' ? 2 : (c.method == 'request' ? false : null));
    for (final e in ['event', 'deviceOrientation']) {
      m.setMockMethodCallHandler(MethodChannel('$scanner/$e'), (_) async => null);
    }
    // Un teléfono en un túnel: con permiso y GPS encendido, pero sin ubicación.
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator'), (c) async => switch (c.method) {
          'checkPermission' || 'requestPermission' => 2,
          'isLocationServiceEnabled' => true,
          'getLastKnownPosition' => null,
          _ => throw PlatformException(code: 'LOCATION_UPDATE_FAILURE'),
        });
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    m.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: 1} : 1);
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers['rpc/my_entry_qr'] = {'s1': hash};
    await EntryQr.load();
    EntryOutbox.waiting.value = const {};
  });

  group('El QR', () {
    test('el de una ronda no sirve en la entrada, ni al revés', () {
      expect(entryCodeFrom(entryPayload(code)), code);
      expect(entryCodeFrom(' dage1:${code.toLowerCase()} '), code);
      expect(entryCodeFrom(patrolPayload(code)), isNull);
      expect(patrolCodeFrom(entryPayload(code)), isNull);
      expect(entryCodeFrom('https://ejemplo.com'), isNull);
    });
    test('sin señal se queda el último que se supo; si el servidor dice que ya no hay, se olvida', () async {
      FakeSupabase.failures['rpc/my_entry_qr'] = {'code': '57014', 'message': 'caído'};
      await EntryQr.load();
      expect(EntryQr.hashFor('s1'), hash);
      expect(EntryQr.hashFor('s2'), isNull);
      FakeSupabase.failures.clear();
      FakeSupabase.answers['rpc/my_entry_qr'] = {};
      await EntryQr.load();
      expect(EntryQr.hashFor('s1'), isNull);
    });
  });

  group('¿Hace falta escanear?', () {
    bool inside(Place p) => insideByGps(p, lat: 14.6, lng: -90.5, radiusM: 50);
    test('adentro con buena precisión no; en el borde, lejos, impreciso, falso o sin GPS, sí', () {
      expect(inside(const Place(lat: 14.6, lng: -90.5, accuracyM: 10)), isTrue);
      expect(inside(const Place(lat: 14.60043, lng: -90.5, accuracyM: 10)), isFalse);
      expect(inside(const Place(lat: 14.61, lng: -90.5, accuracyM: 10)), isFalse);
      expect(inside(const Place(lat: 14.6, lng: -90.5, accuracyM: 400)), isFalse);
      expect(inside(const Place(lat: 14.6, lng: -90.5, accuracyM: 10, mocked: true)), isFalse);
      expect(inside(Place.none), isFalse);
    });
    test('se manda la hora del escaneo y la última ubicación con su hora', () {
      final at = DateTime.utc(2026, 12, 22, 12, 2);
      final last = Place(lat: 14.7, lng: -90.5, at: at.subtract(const Duration(minutes: 4)));
      final j = EntryProof(code: code, at: at).toJson('e1', now: Place.none, last: last);
      expect(j, {
        'id': 'e1', 'at': '2026-12-22T12:02:00.000Z', 'code': code,
        'last': {'lat': 14.7, 'lng': -90.5, 'acc': null, 'at': '2026-12-22T11:58:00.000Z'},
      });
      expect(EntryProof(photo: 'x.jpg').toJson('e2', now: Place.none, last: Place.none).keys, ['id', 'at', 'photo']);
      expect(EntryProof(code: code).toJson('e3', now: const Place(lat: 1, lng: 1, mocked: true), last: Place.none)['mocked'], isTrue);
    });
  });

  group('Llegada guardada en el teléfono', () {
    Future<EntryResult> add() => EntryOutbox.add(id: 'e1', shiftId: 't1', place: Place.none, entry: {'id': 'e1', 'code': code});
    Future<List> saved() async => jsonDecode((await SharedPreferences.getInstance()).getString('entry_outbox_${FakeSupabase.uid}') ?? '[]') as List;

    test('con señal sale y no queda nada', () async {
      FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': true};
      expect((await add()).state, EntryState.sent);
      expect(await saved(), isEmpty);
      expect((FakeSupabase.sent['rpc/shift_cover_arrive']! as Map)['p_entry'], {'id': 'e1', 'code': code});
    });
    test('sin señal espera, lo dice, y sale sola después con los mismos datos', () async {
      FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': 'PGRST000', 'message': 'sin conexión'};
      expect((await add()).state, EntryState.waiting);
      expect(EntryOutbox.waiting.value, {'t1'});
      expect(await EntryOutbox.flush(), isEmpty);
      expect(await saved(), hasLength(1));
      FakeSupabase.failures.clear();
      FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': true, 'already': true};
      expect(await EntryOutbox.flush(), isEmpty);
      expect(EntryOutbox.waiting.value, isEmpty);
      expect(await saved(), isEmpty);
      expect((FakeSupabase.sent['rpc/shift_cover_arrive']! as Map)['p_entry'], {'id': 'e1', 'code': code});
    });
    test('sin llave del teléfono todavía: espera, no se pierde', () async {
      FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': false, 'need_key': true, 'message': 'x'};
      expect((await add()).state, EntryState.waiting);
      expect(await saved(), hasLength(1));
    });
    test('si el servidor dice que no, se le dice a la persona y no se repite para siempre', () async {
      FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': 'PGRST000', 'message': 'sin conexión'};
      await add();
      FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': '42501', 'message': 'Usted no está cubriendo este turno.'};
      final r = (await EntryOutbox.flush()).single;
      expect((r.state, r.message), (EntryState.refused, 'Usted no está cubriendo este turno.'));
      expect(await saved(), isEmpty);
    });
    test('si al llegar el aviso ya cubría otro, se registra y se le dice', () async {
      FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': 'PGRST000', 'message': 'sin conexión'};
      await add();
      FakeSupabase.failures.clear();
      FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': true, 'late': true, 'message': 'Su llegada quedó registrada, pero ya cubría Otro.'};
      final r = (await EntryOutbox.flush()).single;
      expect((r.state, r.message), (EntryState.late, 'Su llegada quedó registrada, pero ya cubría Otro.'));
      expect(await saved(), isEmpty);
    });
    test('manda cuánto pasó desde el toque aunque hayan movido el reloj, y no lo inventa si el teléfono se reinició', () async {
      for (final (boot, age) in [(7, 1800), (8, null)]) {
        FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': 'PGRST000', 'message': 'sin conexión'};
        phoneUpClock({'up_ms': 1000000, 'boot': 7});
        await add();
        FakeSupabase.failures.clear();
        FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': true};
        phoneUpClock({'up_ms': 2800000, 'boot': boot});
        await EntryOutbox.flush();
        final clock = (FakeSupabase.sent['rpc/shift_cover_arrive']! as Map)['p_clock'] as Map;
        expect(clock['age_s'], age);
        expect(DateTime.now().difference(DateTime.parse('${clock['sent']}')).inSeconds.abs(), lessThan(30));
      }
    });
  });

  group('Escanear', () {
    /// Abre askEntry y contesta la cámara con [raw].
    Future<(List<EntryProof?>, Future<void> Function(String?))> open(WidgetTester t) async {
      final got = <EntryProof?>[];
      late BuildContext ctx;
      await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const Scaffold(body: Text('inicio'));
      })));
      askEntry(ctx, siteId: 's1', id: 'e1').then(got.add);
      await settle(t);
      expect(find.byType(QrScanPage), findsOneWidget);
      return (got, (String? raw) async {
        Navigator.of(t.element(find.byType(QrScanPage))).pop(raw);
        await settle(t);
      });
    }

    testWidgets('el QR bueno se acepta a la primera', (t) async {
      final (got, scan) = await open(t);
      await scan(entryPayload(code));
      expect(got.single!.code, code);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('uno de ronda se rechaza, lo dice y vuelve a la cámara; volver atrás no marca nada', (t) async {
      final (got, scan) = await open(t);
      await scan(patrolPayload(code));
      expect(find.text('Este QR no es el de la entrada de este sitio'), findsOneWidget);
      expect(got, isEmpty);
      await t.tap(find.text('Aceptar'));
      await settle(t);
      await scan(null);
      expect(got, [null]);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('lo acaban de cambiar: pregunta el nuevo antes de rechazarlo', (t) async {
      const fresh = '0123456789ABCDEF0123';
      final (got, scan) = await open(t);
      FakeSupabase.answers['rpc/my_entry_qr'] = {'s1': patrolHash(fresh)};
      await scan(entryPayload(fresh));
      expect(got.single!.code, fresh);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('"No puedo leer el QR" y la cámara de fotos tampoco abre: sigue sin foto y lo dice', (t) async {
      final (got, scan) = await open(t);
      expect(find.text('No puedo leer el QR'), findsOneWidget);
      await scan(QrScanPage.cantRead);
      await t.tap(find.text('Tomar la foto'));
      await settle(t);
      expect(find.text('No se pudo tomar la foto'), findsOneWidget);
      await t.tap(find.text('Aceptar'));
      await settle(t);
      expect(got.single!.code, isNull);
      expect(got.single!.photo, isNull);
      await FakeSupabase.closeScreen(t);
    });
  });

  Map<String, dynamic> onWay(String site) => {
        'shift_id': 't1', 'site_id': site, 'site_name': 'Residencial Las Flores del Valle', 'for_name': 'Guarda Uno',
        'deadline': DateTime.now().add(const Duration(minutes: 20)).toUtc().toIso8601String(),
      };

  testWidgets('Quien va a cubrir: el botón y el aviso dicen lo que toca en cada sitio', (t) async {
    await checkLayout(t, () => CoverPendingCard(item: onWay('s1'), onArrive: () {}, button: true), label: 'Con QR', afterPump: (t) async {
      expect(find.text('Escanear QR de la entrada'), findsOneWidget);
      expect(find.textContaining('al llegar, escanee el QR'), findsOneWidget);
    });
    await checkLayout(t, () => CoverPendingCard(item: onWay('s2'), onArrive: () {}, button: true), label: 'Sin QR', afterPump: (t) async {
      expect(find.text('Llegué al sitio'), findsOneWidget);
    });
    await checkLayout(t, () => CoverPendingCard(item: onWay('s1'), onArrive: () {}, button: false), label: 'Web', afterPump: (t) async {
      expect(find.textContaining('desde la app del teléfono'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });
    EntryOutbox.waiting.value = {'t1'};
    await checkLayout(t, () => CoverPendingCard(item: onWay('s1'), onArrive: () {}, button: true), label: 'Esperando señal', afterPump: (t) async {
      expect(find.textContaining('se envía sola'), findsOneWidget);
      expect(find.byType(FilledButton), findsNothing);
    });
  });

  testWidgets('Guarda: el aviso sale antes de "Iniciar turno" solo donde hay QR', (t) async {
    await checkLayout(t, () => const EntryQrNotice(siteId: 's1'), label: 'Aviso', afterPump: (t) async {
      expect(find.textContaining('para iniciar turno se escanea el QR'), findsOneWidget);
    });
    await t.pumpWidget(const MaterialApp(home: EntryQrNotice(siteId: 's2')));
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('La cámara cabe a 360 y 1280 px con su salida', (t) async {
    for (final size in const [Size(360, 800), Size(1280, 800)]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: w!),
          home: const QrScanPage(title: entryScanLabel, hint: 'Apunte la cámara al QR de la entrada', cantReadLabel: 'No puedo leer el QR')));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.text('No puedo leer el QR'), findsOneWidget);
    }
    await FakeSupabase.closeScreen(t);
  });

  group('Administrador: tarjeta "QR de la entrada"', () {
    Future<void> card(WidgetTester t, Map<String, dynamic> d, void Function() look) async {
      FakeSupabase.answers['rpc/site_entry_qr'] = d;
      await checkLayout(t, () => SiteEntryQrCard(key: UniqueKey(), siteId: 's1', siteName: 'Túnel Norte'), label: '$d', afterPump: (t) async {
        await settle(t);
        look();
      });
      await FakeSupabase.closeScreen(t);
    }

    testWidgets('sitio con GPS: no aparece', (t) async {
      await card(t, {'without_gps': false, 'outside_on': true}, () => expect(find.byType(Text), findsNothing));
    });
    testWidgets('sin QR: ofrece crearlo', (t) async {
      await card(t, {'without_gps': true, 'outside_on': false}, () {
        expect(find.text('Crear QR'), findsOneWidget);
        expect(find.textContaining('sigue encendida'), findsNothing);
      });
    });
    testWidgets('con QR: se ve, se cambia y avisa si falta apagar la otra alerta', (t) async {
      await card(t, {'without_gps': true, 'outside_on': true, 'code': code, 'created_at': '2026-12-22T20:00:00Z', 'by': 'Josselyn'}, () {
        expect(find.textContaining('por Josselyn'), findsOneWidget);
        expect(find.text('Cambiar QR'), findsOneWidget);
        expect(find.textContaining('«Guarda fuera del puesto» sigue encendida'), findsOneWidget);
      });
    });
    testWidgets('con QR: las últimas llegadas, también la de quien no tenía turno, con su foto', (t) async {
      FakeSupabase.answers['rpc/site_entry_scans'] = [
        {'name': 'Guarda Tres', 'what': 'start', 'mode': 'no_qr', 'at': '2026-12-22T18:02:00Z', 'received_at': '2026-12-22T18:02:01Z', 'no_shift': true, 'place': 'sin ubicación', 'photo_path': 'c/s/e.jpg'},
        {'name': 'Guarda Dos', 'what': 'start', 'mode': 'qr', 'at': '2026-12-22T18:02:00Z', 'received_at': '2026-12-22T18:02:00Z', 'clock_bad': true, 'place': 'sin ubicación'},
      ];
      await card(t, {'without_gps': true, 'outside_on': false, 'code': code, 'created_at': '2026-12-22T20:00:00Z', 'by': 'Josselyn'}, () {
        expect(find.textContaining('hora del aviso: el reloj del teléfono no era de fiar'), findsOneWidget);
        expect(find.text('Últimas llegadas'), findsOneWidget);
        expect(find.textContaining(RegExp(r'Guarda Tres llegó sin leer el QR .*sin turno programado$')), findsOneWidget);
        expect(find.text('Ver la foto de la entrada'), findsOneWidget);
      });
    });
  });

  testWidgets('"Hora por revisar": si la del teléfono no se pudo comprobar, no ofrece dos horas iguales', (t) async {
    final now = DateTime.now();
    for (final (phone, two) in [(now, false), (now.subtract(const Duration(hours: 1)), true)]) {
      await show(t, Builder(builder: (c) => TextButton(
          onPressed: () => showClockReviewDialog(c, shiftId: 't1', guardName: 'Guarda Uno', phoneAt: phone, serverAt: now), child: const Text('abrir'))));
      await t.tap(find.text('abrir'));
      await settle(t);
      expect(find.text('Aceptar la del teléfono'), two ? findsOneWidget : findsNothing);
      expect(find.text('Dejar esa hora'), two ? findsNothing : findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await settle(t);
    }
  });

  /// La pantalla de verdad: del botón que toca la persona a lo que recibe el servidor.
  group('Recorrido completo', () {
    Map<String, dynamic> guardContext({bool stay = false}) {
      final now = DateTime.now().toUtc();
      String at(int min) => now.add(Duration(minutes: min)).toIso8601String();
      return {
        'server_time': now.toIso8601String(),
        'company': {'id': 'c1', 'name': 'Empresa'},
        'sites': [
          {
            'site_id': 's1', 'name': 'Túnel Norte', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
            'posts': [{'id': 'p1', 'name': 'Garita'}],
          },
        ],
        if (stay) 'duty': {'post_id': 'p1', 'site_id': 's1', 'since': at(-480), 'stale': false},
        if (stay) 'stay': [{'shift_id': 't2', 'site_id': 's1', 'post_id': 'p1', 'starts_at': at(-5), 'ends_at': at(400)}],
      };
    }

    Future<void> tapText(WidgetTester t, String text) async {
      await t.ensureVisible(find.text(text).last);
      await t.tap(find.text(text).last);
      await settle(t);
    }

    Future<void> openHome(WidgetTester t, {bool stay = false}) async {
      FakeSupabase.answers['rpc/guard_context'] = guardContext(stay: stay);
      FakeSupabase.answers['rpc/post_checklist'] = [];
      await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(400, 3000));
      if (find.text('Entendido').evaluate().isNotEmpty) await tapText(t, 'Entendido'); // el aviso de la primera vez
    }

    testWidgets('"Iniciar turno" abre la cámara, y lo escaneado llega al servidor con su hora', (t) async {
      await openHome(t);
      expect(find.textContaining('para iniciar turno se escanea el QR'), findsOneWidget);
      FakeSupabase.answers['rpc/record_verification'] = [{'r_id': 'v1', 'r_within': true, 'r_flagged': false, 'r_reason': null}];
      await tapText(t, 'Iniciar turno');
      expect(find.byType(QrScanPage), findsOneWidget);
      expect(FakeSupabase.sent['rpc/record_verification'], isNull);
      phoneUpClock({'up_ms': 5000, 'boot': 3});
      Navigator.of(t.element(find.byType(QrScanPage))).pop(entryPayload(code));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/record_verification']! as Map;
      expect((sent['p_entry'] as Map)['code'], code);
      expect(sent['p_photo_path'], isNull);
      final clock = sent['p_clock'] as Map;
      expect(clock['age_s'], 0);
      expect(DateTime.parse('${clock['good_at']}').difference(DateTime.now()).inSeconds.abs(), lessThan(60)); // la hora del servidor al abrir
      expect(sent.keys.where((k) => '$k'.startsWith('_')), isEmpty);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('sin señal: el inicio escaneado queda en la cola del teléfono con la hora del escaneo', (t) async {
      await openHome(t);
      FakeSupabase.failures['rpc/record_verification'] = {'code': 'PGRST000', 'message': 'sin conexión'};
      await tapText(t, 'Iniciar turno');
      Navigator.of(t.element(find.byType(QrScanPage))).pop(entryPayload(code));
      await settle(t);
      final prefs = await SharedPreferences.getInstance();
      final queue = prefs.getKeys().where((k) => k.contains('outbox')).map((k) => '${prefs.get(k)}').join();
      expect(queue, contains(code));
      expect(FakeSupabase.sent['rpc/record_verification'], isNull);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('"Sigo en el puesto" sin ubicación y con la cámara dañada: no manda nada y dice qué hacer', (t) async {
      await openHome(t, stay: true);
      await tapText(t, 'Sigo en el puesto');
      expect(find.text('No se pudo abrir la cámara'), findsOneWidget);
      expect(FakeSupabase.sent['rpc/record_verification'], isNull);
      expect(find.byType(QrScanPage), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
    testWidgets('Quien cubre: "Escanear", sin señal, y sale sola al volver', (t) async {
      late BuildContext ctx;
      await show(t, Scaffold(body: Builder(builder: (c) {
        ctx = c;
        return CoverArriveAction(
            shiftId: 't1', siteId: 's1', builder: (label, _) => FilledButton(onPressed: () => coverArrive(c, 't1', siteId: 's1'), child: Text(label)));
      })), size: const Size(400, 900));
      FakeSupabase.failures['rpc/shift_cover_arrive'] = {'code': 'PGRST000', 'message': 'sin conexión'};
      await tapText(t, entryScanLabel);
      expect(find.byType(QrScanPage), findsOneWidget);
      Navigator.of(t.element(find.byType(QrScanPage))).pop(entryPayload(code));
      await settle(t);
      expect(find.text(coverWaitingHint), findsWidgets);
      FakeSupabase.failures.clear();
      FakeSupabase.answers['rpc/shift_cover_arrive'] = {'ok': true, 'late': true, 'message': 'Quedó registrada, pero ya cubría Otro.'};
      final done = flushCoverArrivals(ctx);
      await settle(t);
      expect((FakeSupabase.sent['rpc/shift_cover_arrive']! as Map)['p_entry']['code'], code);
      expect(find.text('Su llegada no cuenta como cobertura'), findsOneWidget);
      await t.tap(find.text('Entendido'));
      await settle(t);
      await done;
      expect(find.text(entryScanLabel), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  testWidgets('Detalle del turno: cómo llegó, y nada en los demás turnos', (t) async {
    FakeSupabase.answers['rpc/shift_entry_scans'] = [
      {'name': 'Sahir', 'what': 'cover', 'mode': 'qr', 'at': '2026-12-22T12:02:00Z', 'place': 'última ubicación a 340 m, hace 4 min', 'photo_path': null},
      {'name': 'Guarda Uno', 'what': 'start', 'mode': 'no_qr', 'at': '2026-12-22T18:02:00Z', 'place': 'sin ubicación', 'photo_path': 'c/s/e.jpg'},
    ];
    await checkLayout(t, () => ShiftEntryScans(key: UniqueKey(), shiftId: 't1'), label: 'Llegadas', afterPump: (t) async {
      await settle(t);
      expect(find.textContaining(RegExp(r'Sahir llegó con QR .* a cubrir · última ubicación a 340 m, hace 4 min')), findsOneWidget);
      expect(find.textContaining('Guarda Uno llegó sin leer el QR'), findsOneWidget);
      expect(find.text('Ver la foto de la entrada'), findsOneWidget);
    });
    FakeSupabase.answers['rpc/shift_entry_scans'] = [
      {'name': 'Sahir', 'what': 'cover', 'mode': 'qr', 'at': '2026-12-22T12:02:00Z', 'received_at': '2026-12-22T12:45:00Z', 'late': 'ya cubría Otro', 'place': 'sin ubicación', 'photo_path': null},
      {'name': 'Guarda Uno', 'what': 'start', 'mode': 'qr', 'at': '2026-12-22T12:02:00Z', 'received_at': '2026-12-22T12:02:03Z', 'late': null, 'place': 'sin ubicación', 'photo_path': null},
    ];
    await checkLayout(t, () => ShiftEntryScans(key: UniqueKey(), shiftId: 't1'), label: 'Entró tarde', afterPump: (t) async {
      await settle(t);
      expect(find.textContaining(RegExp(r'Sahir llegó con QR .* el aviso entró .*, cuando ya cubría Otro: no contó$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'Guarda Uno llegó con QR .* sin ubicación$')), findsOneWidget);
    });
    FakeSupabase.answers['rpc/shift_entry_scans'] = [];
    await t.pumpWidget(const MaterialApp(home: ShiftEntryScans(shiftId: 't2')));
    await settle(t);
    expect(find.byType(Text), findsNothing);
    await FakeSupabase.closeScreen(t);
  });
}
