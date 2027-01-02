import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/phone_clock.dart';

/// El contador interno de un teléfono de mentira ("desde que encendió"). Al terminar la prueba no queda ni él ni la hora anotada.
class PhoneUp {
  PhoneUp() {
    final was = PhoneClock.client;
    PhoneClock.forget();
    _messenger.setMockMethodCallHandler(_channel, (c) async => c.method != 'upClock' ? null : answer != null ? await answer!() : {'up_ms': ms, 'boot': boot});
    addTearDown(() {
      _messenger.setMockMethodCallHandler(_channel, null);
      PhoneClock.client = was;
      PhoneClock.forget();
    });
  }

  static const _channel = MethodChannel('saasdag/alarm');
  static TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  int ms = 0, boot = 7;

  /// Otra respuesta de Android. Vacío: la de [ms] y [boot].
  FutureOr<Map<String, int>?> Function()? answer;
}

/// La hora como la escribe un servidor: `Sat, 02 Jan 2027 04:17:10 GMT`.
String httpDate(DateTime t) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => '$n'.padLeft(2, '0');
  final u = t.toUtc();
  return '${days[u.weekday - 1]}, ${two(u.day)} ${months[u.month - 1]} ${u.year} ${two(u.hour)}:${two(u.minute)}:${two(u.second)} GMT';
}
