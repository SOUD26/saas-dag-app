import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/fresh_contacts.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/panic/panic_outbox.dart';
import 'package:saas_dag_app/place.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// El supervisor también anda en la calle: su barra de abajo lleva el mismo SOS que la del guarda (PR 4).
/// Es una prueba del armado: la pantalla del supervisor necesita la base y no se monta aquí.
void main() {
  test('la barra del supervisor y la del guarda usan el mismo botón SOS', () {
    final sup = File('lib/screens/supervisor/supervisor_home.dart').readAsStringSync();
    final guard = File('lib/screens/guard/guard_nav.dart').readAsStringSync();
    expect(sup, contains('SosNavItem(role: AppRole.supervisor)'));
    expect(guard, contains('SosNavItem(role: AppRole.guard)'));
  });

  final t0 = DateTime(2026, 12, 21, 14);

  // El reloj de los números del supervisor (nota M4 de la revisión del PR 191).
  test('la lista de números del supervisor se renueva a los 5 min, y si falla no espera otros 5', () async {
    SharedPreferences.setMockInitialValues({'panic_sms:b': '[{"phone":"viejo"}]'});
    final (sites, contacts, fresh) = (PanicOutbox.readSites, PanicOutbox.readContacts, PanicOutbox.fresh);
    addTearDown(() {
      PanicOutbox.readSites = sites;
      PanicOutbox.readContacts = contacts;
      PanicOutbox.fresh = fresh;
    });
    var now = t0;
    var sitesFresh = true;
    final failing = <String>{};
    final asked = <(int, String)>[];
    int seconds() => now.difference(t0).inSeconds;
    PanicOutbox.fresh = FreshContacts(now: () => now);
    PanicOutbox.readSites = () async => ([for (final id in ['a', 'b']) {'id': id}], sitesFresh);
    PanicOutbox.readContacts = (id) async {
      asked.add((seconds(), id));
      if (failing.contains(id)) throw TimeoutException('sin señal');
      return [{'phone': 'nuevo ${seconds()}'}];
    };
    // La pantalla llama en cada vuelta, cada 20 s, como en PanicHost.
    Future<void> screen({required int until}) async {
      while (seconds() < until) {
        now = now.add(const Duration(seconds: 20));
        await PanicOutbox.keepFresh('sup');
      }
    }

    await PanicOutbox.keepFresh('sup', force: true); // al abrir
    await screen(until: 280);
    expect(asked, [(0, 'a'), (0, 'b')], reason: 'antes de los 5 min no se pregunta');
    failing.add('b');
    await screen(until: 320);
    expect(asked.skip(2), [(300, 'a'), (300, 'b'), (320, 'a'), (320, 'b')], reason: 'a los 5 min; falló un sitio y se reintenta en la vuelta siguiente');
    expect((await SharedPreferences.getInstance()).getString('panic_sms:b'), contains('nuevo 0'), reason: 'si falla queda la anterior');
    failing.clear();
    sitesFresh = false; // los sitios salieron de lo guardado: puede faltar uno nuevo
    await screen(until: 340);
    sitesFresh = true;
    await screen(until: 380);
    expect(asked.skip(6), [(340, 'a'), (340, 'b'), (360, 'a'), (360, 'b')]);
    expect((await SharedPreferences.getInstance()).getString('panic_sms:b'), contains('nuevo 360'));
    await PanicOutbox.keepFresh('sup', force: true); // al volver a la app no espera
    expect(asked, hasLength(12));
  });

  test('la pantalla del supervisor llama a ese reloj en cada vuelta y al volver a la app', () {
    final host = File('lib/panic/panic.dart').readAsStringSync();
    expect(host, contains('if (_ownContacts) _freshContacts();'));
    expect(host, contains('if (_ownContacts) _freshContacts(force: true);'));
    expect(host, isNot(contains('PanicOutbox.warm(')));
  });
  String all(PanicProgress p) => '${p.title} ${p.detail}';

  group('El SOS del supervisor dice solo lo que pasó', () {
    test('en la web no promete mensaje de texto: manda a llamar y a no cerrar la página', () {
      final p = PanicProgress.start(t0, onlyWhileOpen: true, canSms: false);
      expect(all(p), contains('no hay mensaje de texto'));
      expect(all(p), contains('llame ahora'));
      expect(all(p), contains('No cierre la página'));
    });

    test('recibido: no afirma que ya suena a "los demás supervisores"', () {
      final p = PanicProgress.start(t0, onlyWhileOpen: true).copyWith(receivedAt: t0);
      expect(p.title, 'PÁNICO RECIBIDO');
      expect(all(p), isNot(contains('supervisores')));
      expect(all(p), isNot(contains('suena')));
    });

    test('"fue un error" solo dice que salió si salió', () {
      final p = PanicProgress.start(t0);
      expect(p.cancelledText, isNot(contains('ya había salido')));
      expect(p.copyWith(receivedAt: t0).cancelledText, contains('ya había salido'));
      expect(p.copyWith(refused: true).cancelledText, contains('no salió'));
    });
  });

  group('Los SMS que faltan (sin línea) se cortan en cuanto atienden (revisión del PR 191)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const ch = MethodChannel('saasdag/alarm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final (read, report, look, ask) = (PanicLane.readPanic, PanicLane.reportSms, PanicLane.smsLook, PanicLane.smsAsk);
    late List<String> told; // lo que la app le dijo al teléfono
    late Map<String, dynamic>? row; // el pánico en el servidor

    setUp(() {
      told = [];
      row = {'attended_at': '2026-12-22T03:00:00Z', 'closed_at': null};
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SharedPreferences.setMockInitialValues({});
      PanicLane.smsLook = const Duration(milliseconds: 10);
      PanicLane.smsAsk = const Duration(milliseconds: 30);
      PanicLane.readPanic = (_) async => row;
      PanicLane.reportSms = (id, p) async {};
      messenger.setMockMethodCallHandler(ch, (c) async {
        final open = !told.contains('panicLaneMarkAttended');
        if (c.method == 'panicLaneStatus') return {'sms_ok': 0, 'sms_sent': 1, 'sms_missing': 1, 'sms_no_line': 1, 'sms_telling': true, 'sms_rev': 9, 'sms_pending': open};
        if (c.method == 'panicSmsPending') return [{'id': 'x', 'pressed_at': DateTime.now().millisecondsSinceEpoch}];
        told.add(c.method);
        return true;
      });
    });
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(ch, null);
      PanicLane.readPanic = read;
      PanicLane.reportSms = report;
      PanicLane.smsLook = look;
      PanicLane.smsAsk = ask;
    });

    for (final (name, error) in [
      ('404: la base aún no tiene la función', const PostgrestException(message: '', code: 'PGRST202')),
      ('503', const PostgrestException(message: '', code: '503')),
      ('sin respuesta', TimeoutException('')),
    ]) {
      test('F1: aunque falle anotar la cuenta en el caso ($name)', () async {
        var fail = true;
        PanicLane.reportSms = (id, p) async => fail ? throw error : null;
        final done = PanicLane.followSms('f1', DateTime.now(), onSms: (_) {}, received: () => true);
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(told, containsAllInOrder(['panicLaneMarkSent', 'panicLaneMarkAttended']));
        fail = false; // la cuenta se sigue intentando hasta que se logra, y ahí termina
        await done.timeout(const Duration(seconds: 2));
      });
    }

    test('al caso se le dicen también los que faltan', () async {
      final said = <List<int>>[];
      PanicLane.reportSms = (id, p) async => said.add([p.smsOk, p.smsSent, p.smsMissing, p.smsRev]);
      await PanicLane.followSms('f3', DateTime.now(), received: () => true).timeout(const Duration(seconds: 2));
      expect(said, [[0, 1, 1, 9]]);
    });

    // Revisión del PR 201 (F1). Lo que contesta el teléfono en cada momento lo fija PanicLaneSmsTest
    // (duranteElSegundoIntentoLaAppSabeQueQuedaAlgoPorEsperar).
    Map<String, Object> noLine(int rev, {bool pending = true}) =>
        {'sms_ok': 0, 'sms_sent': 0, 'sms_missing': 3, 'sms_no_line': 3, 'sms_telling': true, 'sms_rev': rev, 'sms_pending': pending, 'sms_retrying': pending};
    void phone(Map<String, Object> Function() now) => messenger.setMockMethodCallHandler(ch, (c) async {
          if (c.method == 'panicLaneStatus') return now();
          told.add(c.method);
          return true;
        });

    test('sin línea, vuelve la línea y sale el segundo intento: el caso termina en 3 de 3', () async {
      row = {'attended_at': null, 'closed_at': null};
      final said = <String>[];
      PanicLane.reportSms = (id, p) async => said.add('${p.smsOk}/${p.smsSent}/${p.smsMissing}');
      var st = noLine(18);
      phone(() => st);
      final done = PanicLane.followSms('f4', DateTime.now(), received: () => true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      st = noLine(24); // segundo intento en marcha
      await Future<void>.delayed(const Duration(milliseconds: 150));
      st = {'sms_ok': 3, 'sms_sent': 3, 'sms_telling': true, 'sms_rev': 33, 'sms_pending': false};
      await done.timeout(const Duration(seconds: 2));
      expect(said, ['0/0/3', '3/3/0']);
    });

    test('el segundo intento tampoco tiene línea y ya lo atienden: se frena', () async {
      row = {'attended_at': null, 'closed_at': null};
      phone(() => noLine(24, pending: !told.contains('panicLaneMarkAttended')));
      final done = PanicLane.followSms('f5', DateTime.now(), received: () => true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      row = {'attended_at': '2026-12-22T03:00:00Z', 'closed_at': null};
      await done.timeout(const Duration(seconds: 2));
      expect(told, contains('panicLaneMarkAttended'));
    });

    // Menor m2 de la revisión del PR 201. Que el teléfono siga diciendo "queda algo por esperar" pasados los 90 s lo fijan
    // PanicLaneRuleTest y PanicLaneSmsTest (unSinLíneaQueLlegaDespuésDe90s…); aquí, lo que la app hace con eso.
    test('un "sin línea" que llega tarde: la app sigue ahí, corrige la cuenta del caso y lo frena', () async {
      row = {'attended_at': null, 'closed_at': null};
      final said = <String>[];
      PanicLane.reportSms = (id, p) async => said.add('${p.smsOk}/${p.smsSent}/${p.smsMissing}');
      // Pasaron los 90 s: 1 confirmado y 2 sin respuesta, que ya cuentan como enviados. La red todavía puede contestar.
      Map<String, Object> st = {'sms_ok': 1, 'sms_sent': 3, 'sms_telling': true, 'sms_rev': 20, 'sms_pending': true};
      phone(() => st);
      var ended = false;
      final done = PanicLane.followSms('m2', DateTime.now(), received: () => true).whenComplete(() => ended = true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(said, ['1/3/0']);
      expect(ended, isFalse, reason: 'con la cuenta ya dicha no se va: falta la respuesta de la red');
      // La red contesta tarde que uno no tenía línea: el teléfono se lo va a repetir.
      st = {'sms_ok': 1, 'sms_sent': 2, 'sms_missing': 1, 'sms_no_line': 1, 'sms_telling': true, 'sms_rev': 22, 'sms_pending': true, 'sms_retrying': true};
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(said, ['1/3/0', '1/2/1'], reason: 'el caso no se queda con un enviado de más');
      expect(told, isNot(contains('panicLaneMarkAttended')));
      row = {'attended_at': '2026-12-22T03:00:00Z', 'closed_at': null};
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(told, contains('panicLaneMarkAttended'), reason: 'ya lo atienden: el teléfono deja de repetirlo');
      st = {...st, 'sms_pending': false, 'sms_retrying': false};
      await done.timeout(const Duration(seconds: 2));
    });

    test('F1: una cuenta colgada tampoco atrasa el freno', () async {
      final hung = Completer<void>();
      row = {'attended_at': null, 'closed_at': null};
      PanicLane.reportSms = (id, p) => hung.future;
      final done = PanicLane.followSms('f1c', DateTime.now(), onSms: (_) {}, received: () => true);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(told, ['panicLaneMarkSent']);
      row = {'attended_at': '2026-12-22T03:00:00Z', 'closed_at': null};
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(told, contains('panicLaneMarkAttended'));
      hung.complete();
      await done.timeout(const Duration(seconds: 2));
    });

    test('F2: el supervisor cerró la app con la cola ya vacía y la reabre: se frena', () async {
      await PanicOutbox.resume();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(told, containsAllInOrder(['panicLaneMarkSent', 'panicLaneMarkAttended']));
    });

    test('F2: si el pánico no está en el sistema, no dice que llegó ni que lo atienden', () async {
      row = null;
      await PanicOutbox.resume();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(told, isEmpty);
      row = {'attended_at': '2026-12-22T03:00:00Z', 'closed_at': null}; // para que termine
    });
  });

  group('La cola del supervisor cuenta el resultado real', () {
    late List<String> smsTo;
    late Map<String, Object?> phone; // lo que contesta el teléfono sobre el SMS
    const ch = MethodChannel('saasdag/alarm');
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(ch, null);
    });

    setUp(() {
      smsTo = [];
      phone = {'sms_ok': 1, 'sms_sent': 2, 'sms_pending': true};
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(ch, (c) async => c.method == 'panicLaneStatus' ? phone : true);
      SharedPreferences.setMockInitialValues({
        'flutter.panic_sms:s': jsonEncode([
          {'phone': '50200000001'},
          {'phone': '50200000002'},
        ]),
      });
      PanicOutbox.smsAfter = const Duration(milliseconds: 150);
      PanicOutbox.smsStart = ({required id, required pressedAt, required numbers, required text, required textReceived}) async {
        smsTo.addAll(numbers);
        return true;
      };
    });

    var n = 0;
    Future<(ValueNotifier<PanicProgress>, String)> fire(Object? error) async {
      final id = 'p${n++}';
      PanicOutbox.trigger = (_) async {
        if (error != null) throw error;
      };
      final progress = ValueNotifier(PanicProgress.start(DateTime.now(), onlyWhileOpen: true));
      await PanicOutbox.send(
          id: id, siteId: 's', siteName: 'Casa', senderName: 'Sahir', senderPhone: null, pos: const Place(lat: 1, lng: 1), progress: progress);
      return (progress, id);
    }

    Future<List> queue() async => jsonDecode((await SharedPreferences.getInstance()).getString('panic_out_v1') ?? '[]') as List;
    Future<void> smsTime() => Future<void>.delayed(const Duration(milliseconds: 350));

    test('rechazado para siempre: lo dice, sale de la cola y no manda SMS', () async {
      final (p, _) = await fire(const PostgrestException(message: 'La cuenta estaba desactivada.', code: '22023'));
      await smsTime();
      expect(p.value.title, 'NO SE PUDO ENVIAR');
      expect(p.value.detail, isNot(contains('intentando')));
      expect(await queue(), isEmpty);
      expect(smsTo, isEmpty);
    });

    test('error pasajero del servidor: sigue en la cola y el SMS sale; dice a cuántos se mandó y a cuántos se confirmó', () async {
      final (p, _) = await fire(const PostgrestException(message: 'cuota', code: '402'));
      expect(p.value.title, 'ENVIANDO PÁNICO…');
      expect(await queue(), hasLength(1));
      await smsTime();
      expect(smsTo, hasLength(2));
      expect(p.value.title, 'MENSAJE ENVIADO');
      expect(p.value.detail, contains('enviado a 2, confirmado a 1'));
      expect(p.value.detail, contains('No cierre la app'));
    });

    test('sin permiso de mensajes: no dice que salió', () async {
      phone = {'sms_fail': 'permiso'};
      final (p, _) = await fire(TimeoutException('sin señal'));
      await smsTime();
      expect(p.value.smsAt, isNull);
      expect(p.value.detail, contains('no tiene permiso para mandar mensajes'));
    });

    test('"fue un error" sin señal: el pánico sigue en la cola pero el SMS no sale', () async {
      final (_, id) = await fire(TimeoutException('sin señal'));
      await PanicOutbox.cancel(id);
      await smsTime();
      expect(smsTo, isEmpty);
      expect((await queue()).single['cancel'], isTrue);
    });
  });
}
