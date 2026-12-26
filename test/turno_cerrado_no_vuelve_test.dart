import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_beat.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';

/// Visto en el Redmi (2026-12-26): cerraron el turno desde la web, "Turno activo en Casa" se fue y volvió a los 35 s, porque
/// la app lo encendía con su copia vieja del turno. Casos de docs/disenos/avisos-de-las-pruebas-6-y-7.md.
void main() {
  const channel = MethodChannel('saasdag/alarm');
  late GuardSession s;
  late GuardBeat beat;

  /// El servicio de turno del teléfono, de mentira: si corre, la marca del servidor y lo que la app le pidió.
  var running = false;
  var endedAt = 0;
  final calls = <String>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    running = false;
    endedAt = 0;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c.method);
      if (!{'startDuty', 'stopDuty', 'beatStatus', 'beatConfig', 'beatNow'}.contains(c.method)) return null;
      switch (c.method) {
        case 'startDuty':
          running = true;
          endedAt = 0;
        case 'stopDuty':
          running = false;
        case 'beatStatus':
          return {'configured': true, 'running': running, 'authBad': false, 'endedAt': endedAt, 'lastOkAt': 0, 'lastResult': null};
      }
      return true;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    FakeSupabase.failures.clear();
    FakeSupabase.answers.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.allDown = null;
  });

  final received = DateTime.now().subtract(const Duration(hours: 2));
  Map<String, dynamic> context({required bool duty}) => {
        'sites': [
          {
            'site_id': 's1', 'name': 'Casa', 'posts': [
              {'id': 'p1', 'name': 'Garita'},
            ],
          },
        ],
        'duty': duty ? {'post_id': 'p1', 'since': received.toUtc().toIso8601String()} : null,
      };

  void serverHas({required bool duty}) => FakeSupabase.answers.addAll({
        'rpc/guard_context': context(duty: duty),
        'rpc/guard_duty_ended': duty
            ? null
            : {'post_id': 'p1', 'site_id': 's1', 'at': DateTime.now().toUtc().toIso8601String(), 'how': 'closed'},
        'rpc/post_checklist': [],
      });

  /// La app cree que sigue de turno desde hace dos horas, como el Redmi.
  Future<void> openApp() async {
    final store = await GuardStore.open('u${DateTime.now().microsecondsSinceEpoch}');
    await store.setContext(context(duty: true));
    await store.markContextFresh(DateTime.now());
    await store.setDuty('p1', since: received);
    await (await SharedPreferences.getInstance())
        .setString('panic_ticket_v1', jsonEncode({'uid': FakeSupabase.uid, 'token': 'llave'}));
    s = GuardSession(store, const Profile(id: FakeSupabase.uid, fullName: 'Guarda', role: AppRole.guard, active: true));
    beat = GuardBeat(s)..enabled = true;
    expect(s.reports, isTrue);
  }

  void serverEndedIt() => endedAt = DateTime.now().subtract(const Duration(seconds: 35)).millisecondsSinceEpoch;
  bool sentPlace() => FakeSupabase.sent.keys.any((k) => k.startsWith('rpc/guard_beat')) || calls.contains('beatNow');

  // C36
  test('C36: cerraron el turno desde la web y no vuelve, ni en la vuelta de 45 s ni al cambiar el GPS', () async {
    await openApp();
    serverHas(duty: false);
    serverEndedIt();
    await beat.tick();
    await beat.locationChanged(ok: true);
    expect(calls, isNot(contains('startDuty')));
    expect(sentPlace(), isFalse);
    expect(s.reports, isFalse);
  });

  // C36
  test('C36: si lo primero que pasa es el cambio del GPS, tampoco', () async {
    await openApp();
    serverHas(duty: false);
    serverEndedIt();
    await beat.sendNow();
    expect(calls, isNot(contains('startDuty')));
    expect(sentPlace(), isFalse);
  });

  // C37
  test('C37: el turno sigue en el servidor y se enciende', () async {
    await openApp();
    serverHas(duty: true);
    serverEndedIt();
    await beat.tick();
    expect(running, isTrue);
    expect(endedAt, 0);
  });

  // C38
  test('C38: sin señal no decide; en la vuelta siguiente pregunta otra vez', () async {
    await openApp();
    serverEndedIt();
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await beat.tick();
    expect(running, isFalse);
    expect(sentPlace(), isFalse);
    FakeSupabase.allDown = null;
    serverHas(duty: true);
    await beat.tick();
    expect(running, isTrue);
  });

  // C39
  test('C39: si lo cerró Android, sin la marca, se enciende sin releer', () async {
    await openApp();
    var asked = 0;
    FakeSupabase.answers['rpc/guard_context'] = (Uri _) {
      asked++;
      return context(duty: true);
    };
    expect(await beat.start(), isTrue);
    expect(running, isTrue);
    expect(asked, 0);
  });

  // C41
  test('C41: abre la app sin señal con la marca puesta: no se enciende y la marca sigue', () async {
    await openApp();
    serverEndedIt();
    final mark = endedAt;
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await s.refresh(); // lo que hace la pantalla al abrir
    expect(await beat.start(), isFalse);
    expect(calls, isNot(contains('startDuty')));
    expect(endedAt, mark);
    FakeSupabase.allDown = null;
    serverHas(duty: false);
    expect(await beat.start(), isFalse);
    expect(calls, isNot(contains('startDuty')));
    expect(s.reports, isFalse);
  });

  // C42
  test('C42: recibe un puesto después de la marca, sin señal: es otro turno y se enciende', () async {
    await openApp();
    serverEndedIt();
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await s.store.setDuty('p1');
    expect(await beat.start(), isTrue);
    expect(running, isTrue);
  });

  // C43
  test('C43: falla la lista del relevo, pero el turno ya quedó comparado', () async {
    await openApp();
    serverHas(duty: false);
    serverEndedIt();
    FakeSupabase.failures['rpc/post_checklist'] = {'code': '500', 'message': 'falló'};
    expect(await s.refresh(), isTrue);
    expect(s.reports, isFalse);
    expect(await beat.start(), isFalse);
    expect(calls, isNot(contains('startDuty')));
  });

  // C43
  test('C43: no se pudo leer por qué terminó: no decide y no se enciende', () async {
    await openApp();
    serverHas(duty: false);
    serverEndedIt();
    FakeSupabase.failures['rpc/guard_duty_ended'] = {'code': '500', 'message': 'falló'};
    expect(await s.refresh(), isFalse);
    expect(s.reports, isTrue);
    expect(await beat.start(), isFalse);
    expect(calls, isNot(contains('startDuty')));
  });

  test('releer avisa a la pantalla y ella vuelve a llamar: hay una sola relectura a la vez', () async {
    await openApp();
    serverEndedIt();
    var asked = 0;
    serverHas(duty: true);
    FakeSupabase.answers['rpc/guard_context'] = (Uri _) {
      asked++;
      return context(duty: true);
    };
    s.addListener(beat.start);
    await Future.wait([beat.start(), beat.start(), beat.tick()]);
    expect(asked, 1);
    expect(calls.where((c) => c == 'startDuty'), hasLength(1));
  });

  // C45
  test('C45: solo GuardBeat (guarda) y la franja de quien cubre encienden el servicio', () {
    final who = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.readAsStringSync().contains('NativeAlarm.dutyStart(')) f.path.replaceAll(r'\', '/'),
    ]..sort();
    expect(who, ['lib/screens/guard/guard_beat.dart', 'lib/screens/supervisor/cover_beat.dart']);
    expect('NativeAlarm.dutyStart('.allMatches(File(who.first).readAsStringSync()), hasLength(1));
  });
}
