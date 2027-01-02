import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/util/run_once.dart';

/// Imita una consulta de Supabase: no sale hasta que la esperan y sale otra vez en cada espera.
class LazyQuery implements Future<int> {
  int sent = 0;

  Future<int> _send() async => ++sent;

  @override
  Future<R> then<R>(FutureOr<R> Function(int value) onValue, {Function? onError}) => _send().then(onValue, onError: onError);
  @override
  Future<int> catchError(Function onError, {bool Function(Object error)? test}) => _send().catchError(onError, test: test);
  @override
  Future<int> whenComplete(FutureOr<void> Function() action) => _send().whenComplete(action);
  @override
  Stream<int> asStream() => _send().asStream();
  @override
  Future<int> timeout(Duration timeLimit, {FutureOr<int> Function()? onTimeout}) => _send().timeout(timeLimit, onTimeout: onTimeout);
}

void main() {
  test('una consulta guardada y esperada dos veces se envía dos veces (por eso existe runOnce)', () async {
    final q = LazyQuery();
    await Future.wait<Object?>([q]);
    await q;
    expect(q.sent, 2);
  });

  test('runOnce la envía ya, y una sola vez aunque se lea varias veces', () async {
    final q = LazyQuery();
    final f = runOnce(q);
    expect(q.sent, 1, reason: 'sale sin que nadie la espere');
    await Future.wait<Object?>([f]);
    expect(await f, 1);
    expect(await f, 1);
    expect(q.sent, 1);
  });
}
