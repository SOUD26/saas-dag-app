import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart' show CurtainState, PanicCurtain;
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/guard/track_notice.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show person, settle, show;
import 'support/notebook.dart';

/// C540: antes de guardar por dónde camina, el guarda ve el aviso y toca "Entendido". Que sin eso no se guarde nada lo cuidan
/// `TrackLaneServiceTest.kt` (el teléfono) y `ubicacion_real.sql` (la base, y lo que lee su supervisor).
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final uid = person(AppRole.guard).id;

  /// Lo que la app le pidió al servicio del teléfono, y la versión del aviso que la base pide.
  final asked = <MethodCall>[];
  var notice = 0;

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
  void limpio() {
    SharedPreferences.setMockInitialValues({'panic_ticket_v1': '{"uid":"$uid","token":"llave"}', 'beat_notice:$uid': true});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    asked.clear();
    notice = 0;
    PanicCurtain.state.value = null;
    messenger.setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (c) async {
      asked.add(c);
      if (c.method == 'trackAccept') notice = 0;
      return switch (c.method) {
        'beatConfig' || 'beatNow' || 'trackAccept' || 'trackNow' => true,
        'beatStatus' => {'configured': true, 'running': true, 'authBad': false, 'lastOkAt': 1, 'lastResult': null, 'trackNotice': notice},
        _ => null,
      };
    });
  }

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

  const titulo = 'Su teléfono guarda por dónde camina.';
  Iterable<MethodCall> de(String m) => asked.where((c) => c.method == m);

  /// Pasa una vuelta del reloj de la pantalla (45 s): ahí lee lo que dice el servicio.
  Future<void> vuelta(WidgetTester t) async {
    await t.pump(const Duration(seconds: 46));
    await settle(t);
  }

  Future<void> abre(WidgetTester t) async {
    FakeSupabase.answers['rpc/guard_context'] = context('p1');
    FakeSupabase.answers['rpc/post_checklist'] = [];
    final store = await GuardStore.open(uid);
    await store.setContext(context('p1'));
    await store.markContextFresh(DateTime.now());
    await store.setDuty('p1', since: DateTime.now().subtract(const Duration(hours: 2)));
    await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(392, 850));
    // Abrir la app lee del servidor de prueba, por red de verdad: se espera a que el servicio reciba su llave.
    for (var i = 0; i < 20 && de('beatConfig').isEmpty; i++) {
      await vuelta(t);
    }
    expect(de('beatConfig'), isNotEmpty);
  }

  final casos = <Future<void> Function(WidgetTester)>[];

  // lo pide la base: se ve entero en su teléfono y "Entendido" lo guarda con su nombre
  casos.add((t) async {
    notice = 1;
    await abre(t);
    await vuelta(t);
    expect(de('beatConfig').last.arguments, containsPair('guard', uid));
    expect(find.text(titulo), findsOneWidget);
    expect(find.text(kTrackNoticeText), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.tap(find.text('Entendido'));
    await settle(t);
    expect(de('trackAccept').single.arguments, {'guard': uid, 'version': 1});
    await vuelta(t);
    expect(find.text(titulo), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  // aunque aceptó el del latido, ve este; y mientras no toque "Entendido" vuelve a salir y el latido sigue
  casos.add((t) async {
    notice = 1;
    await abre(t);
    await vuelta(t);
    expect(find.text(titulo), findsOneWidget);
    await vuelta(t);
    expect(find.text(titulo), findsOneWidget, reason: 'uno solo, no uno por vuelta');
    // Se cerró sin tocarlo (volvió a abrir la app): sale otra vez.
    Navigator.of(t.element(find.text(titulo))).pop();
    await settle(t);
    expect(de('trackAccept'), isEmpty);
    await vuelta(t);
    expect(find.text(titulo), findsOneWidget);
    expect(de('beatStatus').length, greaterThan(2), reason: 'el latido sigue');
    await FakeSupabase.closeScreen(t);
  });

  // nunca encima de un pánico, ni donde la empresa no lo tiene encendido
  casos.add((t) async {
    await abre(t);
    await vuelta(t);
    expect(find.text(titulo), findsNothing);
    notice = 1;
    PanicCurtain.state.value = const CurtainState(Offset.zero, 1);
    await vuelta(t);
    expect(find.text(titulo), findsNothing);
    PanicCurtain.state.value = null;
    await vuelta(t);
    expect(find.text(titulo), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  // si la base pide un texto más nuevo que el de esta app, no acepta el viejo
  casos.add((t) async {
    notice = kTrackNotice + 1;
    await abre(t);
    await vuelta(t);
    expect(find.text(titulo), findsNothing);
    expect(de('trackAccept'), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  // Van en una sola prueba porque la cola del teléfono atiende de una en una, y espera a la de la prueba anterior, que
  // ya no avanza.
  testWidgets('C540 el aviso de ubicación sale cuando lo pide la base, y solo "Entendido" lo guarda', (t) async {
    for (final caso in casos) {
      limpio();
      await caso(t);
    }
  });

  // Lo que se le prometió al guarda y lo que pide la base cambian juntos: con otro texto o con otra versión, unos aceptarían una cosa y
  // la base creería otra. El texto está copiado del diseño (docs/disenos/ubicacion-real-del-guarda.md): el CI borra los documentos antes
  // de probar.
  test('C540 el texto es el del diseño aprobado, y su versión la que pide la base', () {
    const texto = 'Desde que recibe el puesto hasta que lo entrega se guarda su ubicación cada 3 minutos. '
    'En las rondas, o si sale del sitio, cada 20 segundos. También se guarda si tenía internet o lo apagó, cuánta señal había y su '
    'compañía telefónica. Lo ven su supervisor, monitoreo y la administración. A los 90 días se borra, o cuando cierre el caso si hay '
    'uno abierto. Queda un resumen de las zonas, sin su nombre. Si su horario ya terminó, fuera del sitio no se guarda nada, aunque no '
    'haya entregado. Fuera del turno, tampoco.';
    expect(kTrackNoticeText, texto);
    final limites = [
      for (final f in Directory('supabase/migrations').listSync().whereType<File>())
        if (RegExp(r'function private\.track_limits\(\s*out notice_version integer,.*?\$\$\s*select (\d+),', dotAll: true)
            .firstMatch(f.readAsStringSync())
            case final m?)
          (f.path, m[1]),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    expect(limites.last.$2, '$kTrackNotice');
  });
}
