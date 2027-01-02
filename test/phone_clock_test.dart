import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/phone_clock.dart';
import 'package:saas_dag_app/util/timed_http.dart';

import 'support/phone_up.dart';

/// La hora del servidor al enviar (docs/disenos/la-hora-de-un-envio-demorado.md).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late PhoneUp phone;
  late int asked;
  final server = DateTime.utc(2027, 1, 2, 4, 7, 9);

  setUp(() {
    phone = PhoneUp();
    asked = 0;
    PhoneClock.client = MockClient((r) async {
      asked++;
      expect(r.url.path, '/auth/v1/health');
      return http.Response('', 401, headers: {'date': httpDate(server.add(Duration(milliseconds: phone.ms)))});
    });
  });

  DateTime at(Map<String, dynamic> clock) => DateTime.parse(clock['server'] as String);

  test('La fecha que pone el servidor se entiende, y lo que no viene así no', () {
    expect(PhoneClock.serverDate('Sat, 02 Jan 2027 04:17:10 GMT'), DateTime.utc(2027, 1, 2, 4, 17, 10));
    for (final bad in [null, '', '2027-01-02T04:17:10Z', 'Sat, 02 Foo 2027 04:17:10 GMT']) {
      expect(PhoneClock.serverDate(bad), isNull, reason: '$bad');
    }
  });

  test('C97 sin ninguna respuesta se pregunta una sola vez, y después la cuenta el contador y no la hora del teléfono', () async {
    final first = await PhoneClock.toSend(await PhoneClock.stamp());
    expect(asked, 1);
    expect(at(first), server);
    phone.ms += 600000; // diez minutos del contador; la hora del teléfono casi no se movió
    final later = await PhoneClock.toSend(await PhoneClock.stamp());
    expect(asked, 1);
    expect(at(later), server.add(const Duration(minutes: 10)));
  });

  test('C97 una respuesta reciente de la app evita la pregunta', () async {
    await _call(server);
    expect(at(await PhoneClock.toSend(null)), server);
    expect(asked, 0);
  });

  test('C101 el pánico no espera a quien anota la hora, y un fallo al anotarla no toca su respuesta', () async {
    final stuck = Completer<Map<String, int>>();
    phone.answer = () => stuck.future; // Android no contesta qué marca el contador
    final r = await _call(server, path: '/rest/v1/rpc/trigger_panic').timeout(const Duration(seconds: 2));
    expect(r.statusCode, 200);
    stuck.complete({});
    await _settle();
    phone.answer = null;
    expect((await _call(null, path: '/rest/v1/rpc/trigger_panic')).statusCode, 200);
    expect(asked, 0);
  });

  test('C102 semanas sin cerrar la app: cada respuesta renueva la anotación, como mucho una vez por minuto', () async {
    await _call(server);
    phone.ms = 30000;
    await _call(server.add(const Duration(hours: 5)));
    expect(at(await PhoneClock.toSend(null)), server.add(const Duration(seconds: 30)), reason: 'no había pasado un minuto');
    phone.ms = const Duration(days: 21).inMilliseconds; // el contador se corrió 90 segundos
    final real = server.add(const Duration(days: 21, seconds: 90));
    await _call(real);
    expect(at(await PhoneClock.toSend(null)), real);
    expect(asked, 0);
  });

  test('C102 una respuesta que tardó 20 segundos o más no la renueva; con menos, vale la mitad del viaje', () async {
    await _call(server, meanwhile: () => phone.ms += 20000);
    expect(asked, 0);
    await PhoneClock.toSend(null);
    expect(asked, 1, reason: 'no quedó ninguna anotación');
    PhoneClock.forget();
    phone.ms = 0;
    await _call(server, meanwhile: () => phone.ms += 12000);
    expect(at(await PhoneClock.toSend(null)), server.add(const Duration(seconds: 6)));
  });

  test('C103 age_s, sent y server cuadran aunque la pregunta haya tardado 12 segundos', () async {
    final touch = await PhoneClock.stamp();
    PhoneClock.client = MockClient((_) async {
      phone.ms += 12000;
      return http.Response('', 200, headers: {'date': httpDate(server)});
    });
    final before = DateTime.now().toUtc(), c = await PhoneClock.toSend(touch);
    expect(c['age_s'], 12);
    expect(at(c), server.add(const Duration(seconds: 6)));
    expect(DateTime.parse(c['sent'] as String).isBefore(before), isFalse);
  });

  test('C104 sin contador ni se guarda ni se pregunta, y se manda como antes', () async {
    phone.answer = () => null;
    await _call(server);
    final c = await PhoneClock.toSend(await PhoneClock.stamp(goodAt: server));
    expect(c.keys, unorderedEquals(['sent', 'good_at']));
    expect(asked, 0);
  });
}

/// Una consulta cualquiera de la app, con su cliente de red de verdad.
Future<http.Response> _call(DateTime? server, {String path = '/rest/v1/sites', void Function()? meanwhile}) async {
  final client = TimedClient(inner: MockClient((_) async {
    await _settle(); // el contador se leyó al salir
    meanwhile?.call();
    return http.Response('[]', 200, headers: {if (server != null) 'date': httpDate(server)});
  }));
  final r = await client.get(Uri.parse('http://prueba.local$path'));
  await _settle();
  return r;
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));
