import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/coalesced_loader.dart';

void main() {
  test('muchos avisos seguidos hacen una carga ahora y una sola al final', () async {
    var runs = 0;
    final l = CoalescedLoader(() async {
      runs++;
    }, minGap: const Duration(milliseconds: 100));
    for (var i = 0; i < 20; i++) {
      l.request();
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(runs, 1); // la primera corre de inmediato
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(runs, 2); // y los otros 19 avisos se juntaron en una sola carga
    l.dispose();
  });

  test('un aviso que llega mientras carga no se pierde y nunca hay dos cargas a la vez', () async {
    var running = 0, maxRunning = 0, runs = 0;
    late CoalescedLoader l;
    l = CoalescedLoader(() async {
      running++;
      runs++;
      if (running > maxRunning) maxRunning = running;
      if (runs == 1) l.request(); // cambio que llega en plena carga
      await Future<void>.delayed(const Duration(milliseconds: 30));
      running--;
    }, minGap: const Duration(milliseconds: 10));
    l.request();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(runs, 2);
    expect(maxRunning, 1);
    l.dispose();
  });
}
