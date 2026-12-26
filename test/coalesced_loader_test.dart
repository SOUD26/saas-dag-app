import 'dart:async';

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

  // ── Con tope (docs/disenos/el-caso-abierto-no-se-pide-solo.md, C14 a C16) ──

  testWidgets('C14: una carga que no termina nunca se dice a los 90 s y suelta el turno', (t) async {
    var runs = 0, stuck = 0;
    final l = CoalescedLoader.capped((_) {
      runs++;
      return runs == 1 ? Completer<void>().future : Future.value();
    }, cap: const Duration(seconds: 90), onCap: () => stuck++);
    var done = false;
    unawaited(l.load().then((_) => done = true));
    await t.pump(const Duration(seconds: 89));
    expect((stuck, l.running, done), (0, true, false));
    await t.pump(const Duration(seconds: 1));
    expect((stuck, l.running, done), (1, false, true));
    l.request();
    await t.pump();
    expect((runs, stuck, l.running), (2, 1, false));
    l.dispose();
  });

  testWidgets('C14: si pidieron otra mientras estaba trabada, sale al soltarse el turno', (t) async {
    var runs = 0;
    final l = CoalescedLoader.capped((_) {
      runs++;
      return runs == 1 ? Completer<void>().future : Future.value();
    }, cap: const Duration(seconds: 90), onCap: () {});
    l.request();
    l.request();
    await t.pump(const Duration(seconds: 90));
    expect(runs, 2);
    l.dispose();
  });

  testWidgets('C15: la carga vieja que contesta después del tope, de la nueva o de cerrar la pantalla no pinta', (t) async {
    final gates = [Completer<void>(), Completer<void>(), Completer<void>()];
    final painted = <int>[];
    var runs = 0;
    final l = CoalescedLoader.capped((current) async {
      final n = runs++;
      await gates[n].future;
      if (current()) painted.add(n);
    }, cap: const Duration(seconds: 90), onCap: () {});
    l.request();
    await t.pump(const Duration(seconds: 90));
    l.request();
    await t.pump();
    gates[1].complete();
    await t.pump();
    gates[0].complete(); // la primera, ya sin turno, contesta al final
    await t.pump();
    expect(painted, [1]);
    l.request();
    await t.pump();
    l.dispose();
    gates[2].complete();
    await t.pump();
    expect((runs, painted.length), (3, 1));
  });

  testWidgets('C15: desde el tope esa carga ya no es la de turno, aunque nadie haya pedido otra', (t) async {
    final gate = Completer<void>();
    var painted = false;
    final l = CoalescedLoader.capped((current) async {
      await gate.future;
      painted = current();
    }, cap: const Duration(seconds: 90), onCap: () {});
    l.request();
    await t.pump(const Duration(seconds: 90));
    gate.complete();
    await t.pump();
    expect(painted, isFalse);
    l.dispose();
  });

  testWidgets('C16: diez avisos durante una carga hacen una sola más, y quien la espera la ve terminar', (t) async {
    var runs = 0, running = 0, most = 0;
    final l = CoalescedLoader.capped((_) async {
      runs++;
      if (++running > most) most = running;
      await Future<void>.delayed(const Duration(seconds: 2));
      running--;
    }, cap: const Duration(seconds: 90), onCap: () {});
    l.request();
    await t.pump(const Duration(seconds: 1));
    var seen = 0;
    for (var i = 0; i < 10; i++) {
      unawaited(l.load().then((_) => seen = runs));
    }
    await t.pump(const Duration(seconds: 1));
    expect((runs, seen), (2, 0), reason: 'terminó la vieja: quien pidió después sigue esperando la suya');
    await t.pump(const Duration(seconds: 5));
    expect((runs, most, seen), (2, 1, 2));
    l.dispose();
  });
}
