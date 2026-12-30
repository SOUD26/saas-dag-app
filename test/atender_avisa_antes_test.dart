import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_answer.dart';
import 'package:saas_dag_app/panic/panic_voy.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;

import 'support/fake_supabase.dart';

/// Atender avisa antes de callar, dentro de la app y en la web (docs/disenos/atender-avisa-antes-de-callar.md). Lo de la
/// pantalla roja del teléfono está en PanicAnswerTest.kt. "Se calló" es la orden que recibe el teléfono (`stopAll`).
void main() {
  const alarm = MethodChannel('saasdag/alarm');
  var hushed = 0; // cuántas veces se le pidió al teléfono callar
  const slow = {'code': '57014', 'message': 'canceling statement due to statement timeout'};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  setUp(() {
    hushed = 0;
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(alarm, (c) async {
      if (c.method == 'stopAll') hushed++;
      return null;
    });
  });

  int calls(String name) => FakeSupabase.asked.where((x) => x == 'rpc/$name').length;

  void server({bool site = true, bool attended = false, String? by, bool falseAlarm = false}) {
    final now = DateTime.now().toUtc().toIso8601String();
    final e = {
      'id': 'p1',
      'site_id': site ? 's' : null,
      'sender_id': 'beto',
      'sender_name': 'Beto',
      'sender_role': 'guard',
      'sender_phone': '5550',
      'happened_at': now,
      'created_at': now,
      'attended_at': attended ? now : null,
      'attended_by': by,
      'attended_name': attended ? 'Carlos' : null,
      'guard_cancel_at': falseAlarm ? now : null,
      'help_arrived_at': null,
      'closed_at': null,
      'escalated_at': now,
      'sites': site ? {'name': 'Casa'} : null,
    };
    FakeSupabase.answers['panic_events'] = (Uri u) {
      final q = u.queryParameters;
      if (q['attended_at'] == 'is.null' && attended) return <Object>[];
      if (q['sender_id'] != null) return <Object>[]; // Ana no tiene un SOS propio abierto
      if (q['attended_by'] != null && q['attended_by'] != 'eq.$by') return <Object>[];
      return [e];
    };
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// La app en un teléfono Android, donde también hay que callar la sirena del teléfono.
  Future<void> open(WidgetTester t, AppRole role) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = const Size(360 * 2, 1600 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final p = Profile(id: FakeSupabase.uid, role: role, fullName: 'Ana', active: true, companyId: 'c');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Text('Inicio')))),
    ));
    await settle(t);
    expect(hushed, 0, reason: 'abrir la app no calla');
  }

  Future<void> finish(WidgetTester t) async {
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  Finder button(String label) => find.widgetWithText(FilledButton, label);

  testWidgets('C27: atender falla y la sirena no se calló nunca', (t) async {
    server();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => throw http.ClientException('SocketException: Failed host lookup');
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    expect(find.textContaining('No se pudo registrar que usted va: este teléfono no tiene internet.'), findsWidgets);
    expect(button('REINTENTAR'), findsOneWidget);
    expect(hushed, 0);
    expect(calls('attend_panic'), 1, reason: 'sin internet no se queda esperando');
    await finish(t);
  });

  testWidgets('C28: la sirena se calla con la respuesta, y mientras tanto no se puede tocar otra vez', (t) async {
    server();
    final go = Completer<bool>();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => go.future;
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    expect(find.text('AVISANDO QUE USTED VA… La sirena se calla cuando quede registrado.'), findsOneWidget);
    expect(t.widget<FilledButton>(button('AVISANDO…')).onPressed, isNull);
    expect(button('VOY EN CAMINO'), findsNothing);
    expect(hushed, 0);
    server(attended: true, by: FakeSupabase.uid);
    go.complete(true);
    await settle(t);
    expect(hushed, greaterThan(0));
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    expect(calls('attend_panic'), 1);
    await finish(t);
  });

  testWidgets('C28: ya lo atiende otra persona: se calla y dice quién', (t) async {
    server();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      server(attended: true, by: 'carlos');
      return false;
    };
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    expect(find.text('Ya lo atiende Carlos. La sirena se calló aquí.'), findsWidgets);
    expect(hushed, greaterThan(0));
    await finish(t);
  });

  testWidgets('C28: ya lo atiende otra persona: calla con la respuesta, sin esperar a saber quién', (t) async {
    server();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      FakeSupabase.answers['panic_events'] = (Uri _) => Completer<Object>().future; // el nombre no llega
      return false;
    };
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    expect(hushed, greaterThan(0));
    expect(button('VOY EN CAMINO'), findsNothing);
    expect(find.text('Este pánico ya lo atiende otra persona o ya se cerró. La sirena se calló aquí.'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
    await finish(t);
  });

  testWidgets('C28: si la pantalla se cerró mientras avisaba, la respuesta calla igual el teléfono', (t) async {
    server();
    final go = Completer<bool>();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => go.future;
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    await t.pumpWidget(const SizedBox());
    await settle(t);
    expect(hushed, 0);
    go.complete(true);
    await settle(t);
    expect(hushed, greaterThan(0));
    await finish(t);
  });

  testWidgets('C32: un error de la base se reintenta solo, con la sirena sonando', (t) async {
    server();
    var n = 0;
    FakeSupabase.failures['rpc/attend_panic'] = (Object? _) => ++n == 1 ? slow : null;
    FakeSupabase.answers['rpc/attend_panic'] = true;
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await settle(t);
    expect(n, 1);
    expect(hushed, 0);
    server(attended: true, by: FakeSupabase.uid);
    await t.pump(const Duration(seconds: 2));
    await settle(t);
    expect(n, 2);
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    expect(hushed, greaterThan(0));
    await finish(t);
  });

  testWidgets('C32: si a los 25 s no entró, lo dice en español, queda REINTENTAR y sigue sonando', (t) async {
    server(site: false);
    FakeSupabase.failures['rpc/attend_panic'] = slow;
    await open(t, AppRole.monitoreo);
    await t.tap(button('ATENDIENDO'));
    for (var i = 0; i < 25; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.textContaining('No se pudo registrar que usted lo atiende: el sistema no responde. Toque REINTENTAR o llame a la persona.'), findsWidgets);
    expect(find.textContaining('canceling'), findsNothing);
    expect(button('REINTENTAR'), findsOneWidget);
    expect(hushed, 0);
    await finish(t);
  });

  testWidgets('C32: el rechazo se dice con nuestra frase y no se insiste', (t) async {
    server();
    FakeSupabase.failures['rpc/attend_panic'] = {'code': '42501', 'message': 'permission denied for table alerts'};
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(find.textContaining('Usted no puede atender este pánico'), findsWidgets);
    expect(find.textContaining('permission denied'), findsNothing);
    expect(button('REINTENTAR'), findsNothing);
    expect(hushed, 0);
    await finish(t);
  });

  testWidgets('C38: ver el caso y falsa alarma callan, no atienden, y la pantalla lo dice', (t) async {
    server(falseAlarm: true);
    await open(t, AppRole.supervisor);
    expect(find.text(PanicAnswer.hushes()), findsNWidgets(3), reason: 'falsa alarma, solo callar y ver el caso');
    expect(PanicAnswer.hushes(),
        'Calla solo este teléfono; no atiende el pánico. A los demás les sigue sonando y, si nadie atiende, aquí vuelve a sonar.');
    await t.tap(button('VER CASO Y MÁS OPCIONES'));
    await settle(t);
    expect(hushed, 1);
    expect(calls('attend_panic'), 0);
    await finish(t);
  });

  testWidgets('C40: sin respuesta no afirma nada, y REINTENTAR lo confirma', (t) async {
    server();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => Completer<bool>().future;
    await open(t, AppRole.supervisor);
    await t.tap(button('VOY EN CAMINO'));
    for (var i = 0; i < 25; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.textContaining('No hubo respuesta: puede que haya quedado registrado que usted va, o que no.'), findsWidgets);
    expect(calls('attend_panic'), 2, reason: 'dos intentos completos, ninguno encima de otro');
    expect(hushed, 0);
    FakeSupabase.answers['rpc/attend_panic'] = true;
    server(attended: true, by: FakeSupabase.uid);
    await t.ensureVisible(button('REINTENTAR'));
    await t.tap(button('REINTENTAR'));
    await settle(t);
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    expect(hushed, greaterThan(0));
    await finish(t);
  });

  testWidgets('C39: un error 500 no pierde el "Voy": se guarda, se repite, y al quedar calla la sirena', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    FakeSupabase.failures['rpc/panic_coming'] = slow;
    var r = await PanicVoy.say('p1');
    expect(r.queued, isTrue);
    await t.pump(const Duration(seconds: 11));
    expect(calls('panic_coming'), 2);
    expect(hushed, 0, reason: 'mientras no quede, sigue sonando');
    FakeSupabase.failures.clear();
    FakeSupabase.answers['rpc/panic_coming'] = {'ok': true};
    await t.pump(const Duration(seconds: 10));
    expect(calls('panic_coming'), 3);
    expect(hushed, 1);
    await t.pump(const Duration(seconds: 30));
    expect(calls('panic_coming'), 3, reason: 'ya quedó: no se repite');

    // Con internet: queda a la primera y calla.
    r = await PanicVoy.say('p2');
    expect(r.ok, isTrue);
    expect(hushed, 2);

    // Rechazado: no se guarda ni se repite, y no calla.
    FakeSupabase.failures['rpc/panic_coming'] = {'code': '42501', 'message': 'no autorizado'};
    r = await PanicVoy.say('p3');
    expect(r.ok || r.queued, isFalse);
    await t.pump(const Duration(seconds: 30));
    expect(calls('panic_coming'), 5);
    expect(hushed, 2);
    debugDefaultTargetPlatformOverride = null;
  });

  test('C30: las frases y la lectura de cada respuesta son las del acuerdo', () async {
    final steps = {for (final s in PanicStep.values) s.key: s};
    var texts = 0, replies = 0;
    for (final row in File('test/fixtures/panico_respuesta_frases.txt').readAsLinesSync()) {
      final p = row.split('|');
      if (p.first == 'texto') {
        final s = steps[p[1].replaceFirst('ahora_', '').replaceFirst('_sin_hora', '')];
        if (s == null) continue; // "sin llave" y la prueba de sonidos solo existen en la pantalla roja del teléfono
        // Que quedó lo dice la pantalla "AYUDA EN CAMINO"; el "Voy" del compañero tiene la suya.
        if (s == PanicStep.done || p[2] == 'companero') continue;
        if (p[1] == 'ahora_otro' && p[2] == 'atiende') continue; // aquí ya está dentro de la app: panico_pantalla_roja_test.dart, C32
        expect(PanicAnswer.text(s, remote: p[2] == 'atiende', site: p[3] == 'sitio', name: 'Carlos', at: p[1] == 'cerrado' ? '12:19' : '', was: p[1] == 'ahora_otro'), p[4], reason: row);
        texts++;
      } else if (p.first == 'respuesta' && !p[2].contains('"result"')) {
        // Por la misma librería que usa la app: es ella la que arma el error.
        final db = PostgrestClient('http://prueba.local',
            httpClient: MockClient((r) async => http.Response(p[2], int.parse(p[1]), request: r)));
        Object? err;
        try {
          await db.rpc<dynamic>('attend_panic');
        } catch (e) {
          err = e;
        }
        expect(PanicAnswer.read(err!).key, p[3], reason: row);
        replies++;
      }
    }
    expect((texts, replies), (18, 9));
    for (final s in PanicStep.values) {
      expect(PanicAnswer.text(s, remote: false, site: false), isNot(contains('llame al sitio')));
    }
  });
}
