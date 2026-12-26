import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/auth/auth_gate.dart' show sosGate;
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_lane.dart' show PanicProgress;
import 'package:saas_dag_app/panic/panic_open_banner.dart';
import 'package:saas_dag_app/panic/panic_outbox.dart';
import 'package:saas_dag_app/panic/panic_route_view.dart';
import 'package:saas_dag_app/panic/panic_sms.dart';
import 'package:saas_dag_app/panic/panic_track.dart';
import 'package:saas_dag_app/panic/sos_nav_item.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/push/push.dart' show NoLocationNotice;
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';
import 'package:saas_dag_app/widgets/line_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/layout_check.dart';

/// SOS en ruta (contrato en docs/alertas-y-panico.md, reglas S1 a S8): el pánico del supervisor y del administrador va
/// por la persona, no por un sitio. Aquí, lo que hace la app; lo que hace la base está en supabase/tests/sos_en_ruta.sql.
Map<String, dynamic> _ruta({String role = 'supervisor', bool pos = true, String name = 'Sahir Alejandro Monterroso'}) => {
      'id': 'r1',
      'site_id': null,
      'sites': null,
      'sender_id': 'otro',
      'sender_role': role,
      'sender_name': name,
      'sender_phone': '55512345',
      'happened_at': '2026-12-23T14:00:00Z',
      'created_at': '2026-12-23T14:00:01Z',
      'escalated_at': '2026-12-23T14:00:01Z',
      'lat': pos ? 14.60 : null,
      'lng': pos ? -90.50 : null,
      'pos_lat': pos ? 14.61 : null,
      'pos_lng': pos ? -90.51 : null,
      'pos_accuracy_m': pos ? 12.4 : null,
      'pos_at': pos ? '2026-12-23T14:07:00Z' : null,
      'offline': false,
      'guard_cancel_at': null,
    };

Map<String, dynamic> _sitio() => {
      'id': 'g1',
      'site_id': 's',
      'sender_role': 'guard',
      'sender_name': 'Carlos Pichardo',
      'happened_at': '2026-12-23T14:00:00Z',
      'lat': 14.6,
      'lng': -90.5,
      'sites': {'name': 'Casa', 'lat': 14.7, 'lng': -90.6},
    };

const _sup = Profile(id: 'u', role: AppRole.supervisor, fullName: 'Supervisor Prueba', active: true, companyId: 'c');

Widget _host(List<Map<String, dynamic>> open) => Theme(
      data: buildTheme(),
      // Llave propia: cada llamada es una pantalla nueva (PanicHost toma sus pánicos de prueba solo al nacer).
      child: SizedBox(height: 900, child: PanicHost(key: UniqueKey(), profile: _sup, testOpen: open, child: const SizedBox.expand())),
    );

void main() {
  group('S1/S3 · la pantalla dice quién es y dónde está AHORA, no un sitio', () {
    test('en ruta: título por rol, "En ruta", la posición más reciente con su hora y precisión', () {
      final v = PanicRouteView(_ruta());
      expect(v.route, isTrue);
      expect(v.heading, 'SOS DEL SUPERVISOR');
      expect(PanicRouteView(_ruta(role: 'company_admin')).heading, 'SOS DEL ADMINISTRADOR');
      expect(v.place, 'En ruta');
      expect(v.target, (lat: 14.61, lng: -90.51), reason: 'la más reciente (pos_*), no donde apretó (lat/lng)');
      expect(v.targetLabel, startsWith('Ubicación de Sahir · '));
      expect(v.targetLabel, endsWith(' · precisión 12 m'));
      expect(v.arriveButton, 'LLEGUÉ');
      expect(v.arriveHelp, contains('junto a Sahir'));
    });

    test('en ruta y sin ninguna posición: lo dice y manda a llamar, sin botón de mapa', () {
      final v = PanicRouteView(_ruta(pos: false));
      expect(v.target, isNull);
      expect(v.targetLabel, 'Sin ubicación de Sahir todavía: llámelo.');
    });

    test('el pánico del guarda no cambia: sigue por su sitio', () {
      final v = PanicRouteView(_sitio());
      expect(v.route, isFalse);
      expect(v.heading, 'PÁNICO');
      expect(v.place, 'Casa');
      expect(v.target, (lat: 14.6, lng: -90.5));
      expect(v.targetLabel, 'Ubicación del guarda');
      expect(v.arriveButton, 'LLEGUÉ AL SITIO');
    });

    testWidgets('la alarma en ruta se ve completa y sin desbordes (360 y 1280 px)', (tester) async {
      await checkLayout(tester, () => _host([_ruta()]), label: 'Alarma del SOS en ruta', afterPump: (t) async {
        expect(find.text('SOS DEL SUPERVISOR'), findsOneWidget);
        expect(find.text('En ruta'), findsOneWidget);
        expect(find.textContaining('precisión 12 m'), findsOneWidget);
        expect(find.text('Ubicación'), findsOneWidget);
      });
      await checkLayout(tester, () => _host([_ruta(role: 'company_admin', pos: false)]), label: 'Alarma del SOS del administrador sin posición',
          afterPump: (t) async {
        expect(find.text('SOS DEL ADMINISTRADOR'), findsOneWidget);
        expect(find.text('Ubicación'), findsNothing);
        expect(find.textContaining('llámelo'), findsOneWidget);
      });
    });

    testWidgets('la franja roja dice "En ruta" en vez de un sitio', (tester) async {
      await checkLayout(tester, () => PanicOpenBanner(rows: [_ruta(name: 'Sahir')], onOpen: (_) {}), label: 'Franja del SOS en ruta',
          afterPump: (t) async => expect(find.textContaining('· En ruta ·'), findsOneWidget));
    });
  });

  group('S1/S2 · el botón: sin elegir sitio, también para el administrador', () {
    test('el SOS del supervisor y del administrador ya no pregunta "¿En qué sitio?"', () {
      final src = _src('lib/panic/panic.dart');
      expect(src, isNot(contains('¿En qué sitio?')));
      expect(src, isNot(contains('no sabe cuáles son sus sitios')));
    });

    test('el administrador tiene el mismo SOS que el supervisor, en el teléfono y en la web ancha', () {
      final admin = _src('lib/screens/admin/admin_home.dart');
      expect(admin, contains('SosNavItem(role: AppRole.companyAdmin)'));
      expect(admin, contains('PanicButton(role: AppRole.companyAdmin'));
      expect(admin, contains('widget.preview ? null'), reason: 'el súper admin en vista previa no envía pánicos');
    });

    testWidgets('la barra del administrador (6 opciones + SOS) cabe en 360 px', (tester) async {
      await checkLayout(
        tester,
        () => Theme(
          data: buildTheme(),
          child: AppNavBar(
            selected: 0,
            onSelect: (_) {},
            leading: const SosNavItem(role: AppRole.companyAdmin),
            items: [
              for (final (i, l) in ['Panel', 'Alertas', 'Sitios', 'Personal', 'Turnos', 'Clientes'].indexed)
                AppNavItem(id: i, icon: LineIcons.home, label: l, badge: i == 1 ? 12 : 0),
            ],
          ),
        ),
        label: 'Barra del administrador con SOS',
        sizes: const [Size(360, 800)],
      );
    });

    test('el SMS de respaldo dice "en ruta" y cabe en un mensaje', () {
      final now = DateTime(2026, 12, 23, 14, 5);
      final t = panicSmsText(
          name: 'Sahir Alejandro Monterroso Castellanos de León',
          start: now,
          queued: true,
          pos: Place(lat: 14.61234, lng: -90.51234, at: now),
          now: now,
          phone: '55512345');
      expect(t, startsWith('PANICO: Sahir'));
      expect(t, contains(' en ruta, 14:05.'));
      expect(t, contains('maps.google.com/?q=14.61234,-90.51234'));
      expect(t.length, lessThanOrEqualTo(160));
    });
  });

  group('S1/S4 · lo que la app manda', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final (trigger, track, sms, contacts) = (PanicOutbox.trigger, PanicOutbox.track, PanicOutbox.smsStart, PanicOutbox.readContacts);
    tearDown(() {
      PanicOutbox.trigger = trigger;
      PanicOutbox.track = track;
      PanicOutbox.smsStart = sms;
      PanicOutbox.readContacts = contacts;
    });

    test('el pánico sale sin sitio, con la precisión y la hora de la posición, y arranca el seguimiento con su llave', () async {
      SharedPreferences.setMockInitialValues({});
      Map<String, dynamic>? sent;
      final tracked = <(String, String)>[];
      PanicOutbox.trigger = (e) async => sent = e;
      PanicOutbox.track = (id, key) async => tracked.add((id, key));
      PanicOutbox.readContacts = () async => const [];
      final at = DateTime.utc(2026, 12, 23, 14);
      await PanicOutbox.send(
          id: 'p1',
          senderName: 'Sahir',
          senderPhone: null,
          pos: Place(lat: 14.6, lng: -90.5, accuracyM: 9, at: at),
          progress: ValueNotifier(PanicProgress.start(DateTime.now(), onlyWhileOpen: true)));
      expect(sent, isNotNull);
      expect(sent!.containsKey('site_id'), isFalse);
      expect(sent!['acc'], 9);
      expect(sent!['pos_at'], at.toIso8601String());
      expect((sent!['key'] as String).length, 64, reason: '32 bytes al azar');
      // Dos veces: al apretar (la notificación dice "Enviando") y otra vez cuando el servidor confirmó. Si el SOS sale
      // tarde, la segunda es la que garantiza que el seguimiento quede encendido.
      expect(tracked, [('p1', sent!['key']), ('p1', sent!['key'])]);
      expect(jsonDecode((await SharedPreferences.getInstance()).getString('panic_out_v1') ?? '[]'), isEmpty);
    });

    testWidgets('quien entró sin ubicación ve un aviso fijo que dice qué pierde, y cabe en 360 px', (tester) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var taps = 0;
      await tester.pumpWidget(MaterialApp(home: NoLocationNotice(onTap: () => taps++, child: const Scaffold(body: Text('panel')))));
      expect(find.text(NoLocationNotice.text), findsOneWidget);
      expect(find.text('panel'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(NoLocationNotice.text));
      expect(taps, 1);
    });

    test('cada pánico lleva una llave distinta', () => expect(PanicTrack.newKey(), isNot(PanicTrack.newKey())));

    test('si el servidor no lo recibe, el seguimiento no se confirma una segunda vez', () async {
      SharedPreferences.setMockInitialValues({});
      final tracked = <String>[];
      PanicOutbox.trigger = (e) async => throw const SocketException('sin señal');
      PanicOutbox.track = (id, key) async => tracked.add(id);
      PanicOutbox.readContacts = () async => const [];
      await PanicOutbox.send(
          id: 'p2',
          senderName: 'Sahir',
          senderPhone: null,
          pos: const Place(lat: 14.6, lng: -90.5),
          progress: ValueNotifier(PanicProgress.start(DateTime.now(), onlyWhileOpen: true)));
      expect(tracked, ['p2']);
    });

    test('el administrador pasa por la misma puerta de permisos que el supervisor: ubicación, SMS y "todo el tiempo"', () {
      final gate = sosGate(const SizedBox());
      final src0 = File('lib/auth/auth_gate.dart').readAsStringSync();
      expect(gate.needsLocation, isTrue, reason: 'sin esto su SOS sale sin ubicación y sin SMS de respaldo');
      expect(gate.sos, isTrue);
      expect(gate.locationOptional, isFalse, reason: 'al supervisor la ubicación le sigue siendo obligatoria');
      expect(sosGate(const SizedBox(), locationOptional: true).needsLocation, isTrue, reason: 'al administrador también se le pide');
      expect(RegExp(r'AdminHome\(profile: profile\)\)\), locationOptional: true\)').hasMatch(src0), isTrue,
          reason: 'el administrador entra aunque la niegue: si no entra, no oye el pánico de sus guardas');
      final src = File('lib/auth/auth_gate.dart').readAsStringSync();
      expect(RegExp(r'AppRole\.companyAdmin\) return sosGate\(').hasMatch(src), isTrue);
      expect(RegExp(r'AppRole\.supervisor\) return sosGate\(').hasMatch(src), isTrue);
    });
  });

  group('S4 · la posición se sigue mandando hasta que la ayuda llega o el caso se cierra', () {
    final (pos, post, start, resume, open) =
        (PanicTrack.readPos, PanicTrack.post, PanicTrack.nativeStart, PanicTrack.nativeResume, PanicTrack.readOpen);
    late List<String> posted;
    var stillOpen = true;
    setUp(() {
      posted = [];
      stillOpen = true;
      PanicTrack.readPos = () async => const Place(lat: 14.6, lng: -90.5, accuracyM: 8);
      PanicTrack.post = (id, p) async {
        posted.add(id);
        return stillOpen;
      };
    });
    tearDown(() async {
      PanicTrack.post = (id, p) async => false;
      await PanicTrack.tick(); // apaga el reloj si quedó prendido
      PanicTrack.readPos = pos;
      PanicTrack.post = post;
      PanicTrack.nativeStart = start;
      PanicTrack.nativeResume = resume;
      PanicTrack.readOpen = open;
    });

    test('en el teléfono lo lleva el servicio de fondo: la página no manda nada por su cuenta', () async {
      PanicTrack.nativeStart = (id, key) async => true;
      await PanicTrack.start('p1', 'k');
      expect(PanicTrack.following, isNull);
      expect(posted, isEmpty);
    });

    test('en la web (sin servicio) la manda la página, y se apaga cuando el servidor dice que ya no hace falta', () async {
      PanicTrack.nativeStart = (id, key) async => false;
      await PanicTrack.start('p1', 'k');
      await Future<void>.delayed(Duration.zero);
      expect(PanicTrack.following, 'p1');
      expect(posted, ['p1'], reason: 'la primera sale ya, sin esperar 20 s');
      await PanicTrack.tick();
      expect(posted, hasLength(2));
      stillOpen = false; // alguien marcó "Llegué" o el caso se cerró
      await PanicTrack.tick();
      expect(PanicTrack.following, isNull);
      await PanicTrack.tick();
      expect(posted, hasLength(3), reason: 'después no se manda ni una más');
    });

    test('sin señal o con el pánico aún sin llegar al servidor, se sigue intentando', () async {
      PanicTrack.nativeStart = (id, key) async => false;
      PanicTrack.post = (id, p) async => throw Exception('sin señal');
      await PanicTrack.start('p2', 'k');
      await PanicTrack.tick();
      expect(PanicTrack.following, 'p2');
    });

    test('al recargar la página se retoma el SOS en ruta que sigue abierto', () async {
      PanicTrack.nativeResume = () async => false;
      PanicTrack.readOpen = (uid) async => uid == 'yo' ? 'p3' : null;
      await PanicTrack.resume('otro');
      expect(PanicTrack.following, isNull);
      await PanicTrack.resume('yo');
      expect(PanicTrack.following, 'p3');
    });

    test('el servicio del teléfono existe, es de ubicación y la app se lo encarga por su canal', () {
      final manifest = _src('android/app/src/main/AndroidManifest.xml');
      expect(manifest, contains('android:name=".PanicTrackService"'));
      final main = _src('android/app/src/main/kotlin/com/saasdag/saas_dag_app/MainActivity.kt');
      for (final m in ['panicTrackStart', 'panicTrackResume', 'panicTrackStop']) {
        expect(main, contains('"$m"'));
      }
    });
  });
}

/// Lectura de archivos del repositorio para las pruebas de armado.
String _src(String path) => File(path).readAsStringSync();
