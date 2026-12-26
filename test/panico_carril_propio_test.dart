import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/panic/panic_arrive_gps.dart';
import 'package:saas_dag_app/panic/fresh_contacts.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/screens/sites/case_rings.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      final p = PanicProgress(pressedAt: t0, smsSending: 3);
      expect(p.title, 'ENVIANDO POR MENSAJE…');
      expect(p.title, isNot(contains('ENVIADO')));
    });

    test('solo con la confirmación de Android dice "mensaje enviado", y a cuántos', () {
      final p = PanicProgress(pressedAt: t0, smsAt: t0.add(const Duration(seconds: 13)), smsOk: 3, smsSent: 3);
      expect(p.title, 'MENSAJE ENVIADO');
      expect(p.detail, contains('enviado a 3, confirmado a 3.'));
      expect(p.detail, contains('todavía no llega'));
    });

    test('3 mandados y 1 confirmado: lo dice así, no "a 1 persona" (Redmi, 2026-12-22)', () {
      final p = PanicProgress(pressedAt: t0, smsAt: t0, smsOk: 1, smsSent: 3);
      expect(p.title, 'MENSAJE ENVIADO');
      expect(p.detail, contains('enviado a 3, confirmado a 1'));
      expect(p.detail, contains('La red no siempre avisa'));
      final r = p.copyWith(receivedAt: t0);
      expect(r.title, 'PÁNICO RECIBIDO');
      expect(r.detail, contains('enviado a 3, confirmado a 1'));
    });

    group('los que faltan no se callan (nota M1 del PR 191)', () {
      PanicProgress p({int ok = 1, int sent = 1, int noLine = 0, int dropped = 0, int sending = 0, int unknown = 0, bool retrying = false, String fail = ''}) =>
          PanicProgress(
              pressedAt: t0, smsOk: ok, smsSent: sent, smsMissing: noLine + dropped, smsNoLine: noLine,
              smsSending: sending, smsUnknown: unknown, smsRetrying: retrying, smsFail: fail);

      test('1 confirmado y 2 sin línea: dice cuántos faltan y por qué, llegue o no por internet', () {
        final a = p(noLine: 2, retrying: true);
        for (final x in [a, a.copyWith(receivedAt: t0)]) {
          expect(x.detail, contains('enviado a 1, confirmado a 1, faltan 2 (no hay línea, se sigue intentando).'));
        }
      });

      test('cuando ya no se intenta, no dice que se sigue intentando', () {
        final d = p(noLine: 1).copyWith(receivedAt: t0).detail;
        expect(d, contains('falta 1 (no hubo línea)'));
        expect(d, isNot(contains('intentando')));
      });

      test('cada grupo con su nombre: saliendo no es faltar, y lo que no se sabe se dice', () {
        expect(p(sending: 2).detail, contains('enviado a 1, confirmado a 1, 2 saliendo.'));
        expect(p(sending: 2).detail, isNot(contains('falta')));
        expect(p(dropped: 1, unknown: 1).detail, contains('falta 1, 1 sin saber si salió.'));
      });

      test('recibido por internet y el mensaje no le salió a nadie: también se dice', () {
        final d = p(ok: 0, sent: 0, noLine: 3, retrying: true, fail: 'linea').copyWith(receivedAt: t0).detail;
        expect(d, contains('Mensaje de texto: no ha salido, faltan 3'));
      });
    });

    test('recién entregados y sin respuesta: no cuenta como enviado (puede no haber línea)', () {
      final p = PanicProgress(pressedAt: t0, smsSending: 3);
      expect(p.title, 'ENVIANDO POR MENSAJE…');
      expect(p.detail, isNot(contains('enviado a')));
    });

    test('la red no confirmó ninguno: no dice enviado ni que falló', () {
      final p = PanicProgress(pressedAt: t0, smsSent: 3, smsFail: 'otro');
      expect(p.title, 'MENSAJE SIN CONFIRMAR');
      expect(p.detail, contains('enviado a 3, confirmado a 0'));
      expect(p.detail, contains('Llame ahora'));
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
        'sms_ok': 1,
        'sms_sent': 1,
        'online': false,
      }, fallbackPressed: t0);
      expect(p.received, isFalse);
      expect(p.title, 'MENSAJE ENVIADO');
      expect(p.detail, contains('enviado a 1, confirmado a 1.'));
    });
  });

  group('Cerrado manda sobre quién atendió y quién llegó', () {
    PanicHelpStatus row({bool closed = true, bool arrived = false, String role = 'supervisor'}) => PanicHelpStatus.fromRow({
          'attended_at': t0.toIso8601String(),
          'attended_name': 'Sahir',
          'attended_role': role,
          'help_eta': t0.toIso8601String(),
          'help_arrived_at': arrived ? t0.toIso8601String() : null,
          'help_arrived_name': arrived ? 'Sahir' : null,
          'closed_at': closed ? t0.toIso8601String() : null,
        });

    test('con el caso cerrado nunca dice que la ayuda viene, llegó o lo atienden', () {
      for (final st in [row(), row(arrived: true), row(role: 'monitoreo')]) {
        expect(st.text(queued: false).$1, 'PÁNICO CERRADO');
      }
      expect(row(closed: false).text(queued: false).$1, 'AYUDA EN CAMINO');
      expect(row(closed: false, arrived: true).text(queued: false).$1, 'LA AYUDA LLEGÓ');
    });

    test('si el que supo del cierre fue el carril del teléfono (sin sesión), también', () {
      final p = PanicProgress.fromNative({'sent_at': 1, 'attended_name': 'Sahir', 'closed': true}, fallbackPressed: t0);
      expect(const PanicHelpStatus().text(queued: false, progress: p).$1, 'PÁNICO CERRADO');
    });
  });

  test('la lista de números tiene su propio reloj: vieja a los 5 min, o si cambia el guarda o el sitio', () {
    bool old(DateTime? at, String? who, int min) =>
        FreshContacts.old(freshAt: at, freshFor: who, now: 'g/casa', at: t0.add(Duration(minutes: min)));
    expect(old(null, null, 0), isTrue);
    expect(old(t0, 'g/casa', 4), isFalse);
    expect(old(t0, 'g/casa', 5), isTrue);
    expect(old(t0, 'g/bodega', 1), isTrue);
    // El refresco general de la pantalla ya no la gobierna (la reiniciaba y la lista no se renovaba).
    final home = File('lib/screens/guard/guard_home.dart').readAsStringSync();
    expect(home, isNot(contains('PanicLane.warm(')));
    expect(RegExp(r'_freshContacts\(force: true\)').allMatches(home), hasLength(3)); // abrir, volver a la app, iniciar turno
  });

  test('la lista de números: si falla se reintenta en la vuelta siguiente, y un sitio nuevo no espera', () async {
    SharedPreferences.setMockInitialValues({});
    final real = PanicLane.readInfo;
    addTearDown(() => PanicLane.readInfo = real);
    final asked = <String?>[];
    Object? error = TimeoutException('sin señal');
    Completer<void>? slow;
    PanicLane.readInfo = (site) async {
      asked.add(site);
      if (error != null) throw error;
      await slow?.future;
      return {'contacts': const []};
    };
    await PanicLane.keepFresh('g', siteId: 'casa', force: true);
    error = null;
    await PanicLane.keepFresh('g', siteId: 'casa'); // falló: sigue vieja
    await PanicLane.keepFresh('g', siteId: 'casa'); // ya está al día
    expect(asked, ['casa', 'casa']);
    slow = Completer();
    final first = PanicLane.keepFresh('g', siteId: 'casa', force: true);
    await PanicLane.keepFresh('g', siteId: 'bodega'); // cambió de sitio mientras cargaba el anterior
    slow.complete();
    slow = null;
    await first;
    await PanicLane.keepFresh('g', siteId: 'bodega');
    expect(asked, ['casa', 'casa', 'casa', 'bodega']);
  });

  testWidgets('el caso dice a cuántos se mandó el SMS y a cuántos se confirmó, y calla si no hubo', (tester) async {
    Future<void> show(Map<String, dynamic>? p) => tester.pumpWidget(MaterialApp(home: Scaffold(body: CasePanicSms(panic: p))));
    await show({'sms_total': 3, 'sms_confirmed': 1, 'sms_at': null});
    expect(find.textContaining('enviado a 3, confirmado a 1'), findsOneWidget);
    expect(find.textContaining('falta'), findsNothing); // APK anterior: no dice los que faltan
    await show({'sms_total': 1, 'sms_confirmed': 1, 'sms_missing': 2, 'sms_told_at': '2020-03-05T14:05:00'});
    expect(find.textContaining('enviado a 1, confirmado a 1, faltan 2. A quien falta no le había salido: llame'), findsOneWidget);
    // La frase entera, como se lee: con fecha si es de otro día y "hoy" si es de hoy.
    String line(String when) => 'Mensaje de texto del teléfono (cuenta: $when): enviado a 1, confirmado a 1, faltan 2. '
        'A quien falta no le había salido: llame para asegurarse';
    expect(find.text(line('05/03 ${timeOf(DateTime(2020, 3, 5, 14, 5))}')), findsOneWidget);
    final now = DateTime.now();
    await show({'sms_total': 1, 'sms_confirmed': 1, 'sms_missing': 2, 'sms_told_at': now.toIso8601String()});
    expect(find.text(line('hoy ${timeOf(now)}')), findsOneWidget);
    // Revisión del PR 201 (F2): 2 saliendo. El 2026-12-22 llegaron los 3 y la red solo confirmó 1.
    await show({'sms_total': 1, 'sms_confirmed': 1, 'sms_sending': 2, 'sms_missing': 0, 'sms_told_at': '2026-12-22T14:05:00'});
    final going = tester.widget<Text>(find.textContaining('enviado a 1, confirmado a 1, 2 saliendo'));
    expect(going.data, isNot(matches('salido|falta|llame')));
    expect(going.style!.color, AppColors.ink);
    await show({'sms_total': 2, 'sms_confirmed': 2, 'sms_unknown': 1});
    expect(find.textContaining('1 sin saber si salió. Puede que sí'), findsOneWidget);
    await show({'sms_total': 0, 'sms_confirmed': 0, 'sms_missing': 3, 'sms_at': null});
    expect(find.textContaining('no ha salido, faltan 3'), findsOneWidget);
    expect(find.textContaining('Puede que sí'), findsNothing);
    await show({'sms_total': null, 'sms_confirmed': null});
    expect(find.byType(Text), findsNothing);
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

  test('la fila del pánico dice quién va y quién atiende a distancia', () {
    final base = {'source': 'panic', 'attend_name': 'Mon', 'attend_eta': null};
    expect(attendSummary({...base, 'attend_state': 'a_distancia'}), 'Lo atiende a distancia: Mon');
    expect(attendSummary({...base, 'attend_state': 'en_camino'}), 'En camino: Mon');
    expect(attendSummary({...base, 'attend_state': 'tarde'}), isNot(contains('Mon')));
  });
}
