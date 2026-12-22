import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
        if (c.method == 'panicLaneStatus') return {'sms_ok': 0, 'sms_sent': 2, 'sms_pending': open};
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
