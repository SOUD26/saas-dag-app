import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saas_dag_app/panic/panic_arrive_gps.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';

/// PR 4 del plan de arreglos: el pánico del guarda sale por su carril y la pantalla no dice lo que no pasó.
void main() {
  final t0 = DateTime(2026, 12, 21, 14, 0, 0);

  group('La pantalla del pánico solo dice lo que de verdad pasó', () {
    test('recién presionado: ni "recibido" ni "enviado"', () {
      final p = PanicProgress(pressedAt: t0);
      expect(p.title, 'ENVIANDO PÁNICO…');
      expect('${p.title} ${p.detail}'.toLowerCase(), isNot(contains('recibi')));
      expect('${p.title} ${p.detail}'.toLowerCase(), isNot(contains('enviado')));
    });

    test('el mensaje saliendo no es mensaje enviado', () {
      final p = PanicProgress(pressedAt: t0, smsSending: true);
      expect(p.title, 'ENVIANDO POR MENSAJE…');
      expect(p.title, isNot(contains('ENVIADO')));
    });

    test('solo con la confirmación de Android dice "mensaje enviado", y a cuántos', () {
      final p = PanicProgress(pressedAt: t0, smsAt: t0.add(const Duration(seconds: 13)), smsCount: 3);
      expect(p.title, 'MENSAJE ENVIADO');
      expect(p.detail, contains('3 personas'));
      expect(p.detail, contains('todavía no llega'));
    });

    test('solo con la respuesta del servidor dice "recibido"', () {
      final p = PanicProgress(pressedAt: t0).copyWith(receivedAt: t0.add(const Duration(seconds: 2)));
      expect(p.title, 'PÁNICO RECIBIDO');
    });

    test('sin internet ni línea (modo avión): dice que NO ha salido', () {
      final p = PanicProgress(pressedAt: t0, smsFail: 'linea', online: false);
      expect(p.title, 'SIN SEÑAL: NO HA SALIDO');
      expect(p.detail, contains('modo avión'));
    });

    test('sin permiso de mensajes o sin números: manda a llamar', () {
      for (final f in ['permiso', 'numeros', 'otro']) {
        final p = PanicProgress(pressedAt: t0, smsFail: f);
        expect(p.title, 'ENVIANDO PÁNICO…', reason: f);
        expect(p.detail, contains('Llame ahora'), reason: f);
      }
    });

    test('rechazado por el servidor: muestra su motivo y manda a llamar', () {
      final p = PanicProgress(pressedAt: t0, refused: true, serverMessage: 'Su cuenta fue desactivada.');
      expect(p.title, 'NO SE PUDO ENVIAR');
      expect(p.detail, contains('Su cuenta fue desactivada.'));
      expect(p.detail, contains('Llame ahora'));
    });

    test('lee el estado que manda el servicio de Android', () {
      final p = PanicProgress.fromNative({
        'pressed_at': t0.millisecondsSinceEpoch,
        'sent_at': 0,
        'sms_at': t0.millisecondsSinceEpoch + 12000,
        'sms_count': 1,
        'online': false,
      }, fallbackPressed: t0);
      expect(p.received, isFalse);
      expect(p.title, 'MENSAJE ENVIADO');
      expect(p.detail, contains('1 persona.'));
    });
  });

  group('Llave rechazada con la app cerrada: al abrir la app el pánico tiene quien lo mande', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const ch = MethodChannel('saasdag/alarm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(ch, null));

    test('pide los pendientes de ESTE guarda y los manda con la sesión, con su mismo id y su hora', () async {
      final asked = <Object?>[];
      messenger.setMockMethodCallHandler(ch, (c) async {
        if (c.method != 'panicLaneNeedingApp') return null;
        asked.add((c.arguments as Map)['uid']);
        return [
          for (final id in ['huerfano', 'ya-en-cola'])
            {'id': id, 'pressed_at': t0.millisecondsSinceEpoch, 'site_id': 's', 'post_id': null, 'lat': 14.6, 'lng': -90.5},
        ];
      });
      final sent = <Map<String, dynamic>>[];
      await PanicLane.recover('guarda-a', handled: (id) => id == 'ya-en-cola', send: (p, at) async {
        expect(at, t0);
        sent.add(p);
      });
      expect(asked, ['guarda-a']);
      expect(sent, [
        {
          'p_id': 'huerfano',
          'p_site_id': 's',
          'p_post_id': null,
          'p_lat': 14.6,
          'p_lng': -90.5,
          'p_happened_at': t0.toUtc().toIso8601String(),
        },
      ]);
    });
  });

  test('llave rechazada: la app le dice al carril que ya lo atienden, para que no salga "Sin atender"', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const ch = MethodChannel('saasdag/alarm');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(ch, (c) async {
      calls.add('${c.method} ${(c.arguments as Map)['id']}');
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ch, null));
    var asked = 0;
    await PanicLane.watchAttended('p', DateTime.now(), () async {
      asked++;
      if (asked == 1) throw StateError('sin señal');
      return asked == 3;
    }, every: Duration.zero);
    expect(asked, 3);
    expect(calls, ['panicLaneMarkAttended p']);
  });

  test('un solo "no" definitivo: el 22023; lo demás se sigue intentando', () {
    expect(panicRefusedForever('22023'), isTrue);
    for (final c in [null, '', '402', '404', 'PGRST202', 'PGRST002', '42501', '57014', '40001']) {
      expect(panicRefusedForever(c), isFalse, reason: '$c');
    }
  });

  group('Cola del guarda (respaldo cuando el teléfono no tiene carril)', () {
    GuardOp op(String id, String kind) => GuardOp(id: id, kind: kind, params: const {}, label: kind, at: t0);

    test('el pánico sale primero aunque haya registros delante', () {
      final next = GuardStore.nextToSend([op('a', 'entry'), op('b', 'photo'), op('c', 'panic'), op('d', 'log')]);
      expect(next.id, 'c');
    });

    test('sin pánico, sale en orden', () {
      expect(GuardStore.nextToSend([op('a', 'entry'), op('b', 'log')]).id, 'a');
    });
  });

  group('"Llegué al sitio" dice por qué no hay ubicación', () {
    String? why(LocationPermission p, {bool on = true, bool fix = true}) =>
        arrivalGpsProblem(permission: p, serviceOn: on, hasFix: fix);

    test('con lectura no hay problema', () => expect(why(LocationPermission.whileInUse), isNull));
    test('permiso negado para siempre: manda a Ajustes', () {
      expect(why(LocationPermission.deniedForever, on: false, fix: false), contains('Ajustes'));
    });
    test('permiso sin dar: pide permitir', () {
      expect(why(LocationPermission.denied, on: false, fix: false), contains('Permitir'));
    });
    test('GPS apagado', () => expect(why(LocationPermission.always, on: false, fix: false), contains('GPS está apagado')));
    test('sin lectura', () => expect(why(LocationPermission.always, fix: false), contains('lugar abierto')));
  });
}
