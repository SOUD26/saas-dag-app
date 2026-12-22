import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/entry_qr/entry_outbox.dart';
import 'package:saas_dag_app/entry_qr/entry_qr.dart';
import 'package:saas_dag_app/entry_qr/entry_scan.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/screens/admin/shift_entry_scans.dart';
import 'package:saas_dag_app/screens/guard/patrol_code.dart';
import 'package:saas_dag_app/screens/sites/site_entry_qr_card.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart';
import 'package:saas_dag_app/widgets/qr_scan_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show settle;

/// Contrato de turnos v1.9, R18: en un sitio sin GPS la llegada se marca con el QR de la entrada.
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
      expect(await EntryOutbox.flush(), ['Usted no está cubriendo este turno.']);
      expect(await saved(), isEmpty);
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
    FakeSupabase.answers['rpc/shift_entry_scans'] = [];
    await t.pumpWidget(const MaterialApp(home: ShiftEntryScans(shiftId: 't2')));
    await settle(t);
    expect(find.byType(Text), findsNothing);
    await FakeSupabase.closeScreen(t);
  });
}
