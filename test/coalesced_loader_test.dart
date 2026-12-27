import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/coalesced_loader.dart';

void main() {
  // ── Con tope (docs/disenos/el-caso-abierto-no-se-pide-solo.md, C14 a C16) ──

  testWidgets('C14: una carga que no termina nunca se dice a los 90 s y suelta el turno', (t) async {
    var runs = 0, stuck = 0;
    final l = CoalescedLoader((_) {
      runs++;
      return runs == 1 ? Completer<bool>().future : Future.value(true);
    }, ended: (_, {required ok, required capped}) => stuck += capped ? 1 : 0);
    var done = false;
    unawaited(l.load().then((_) => done = true));
    await t.pump(const Duration(seconds: 89));
    expect((stuck, l.running, done), (0, true, false));
    await t.pump(const Duration(seconds: 1));
    expect((stuck, l.running, done), (1, false, true));
    unawaited(l.load());
    await t.pump();
    expect((runs, stuck, l.running), (2, 1, false));
    l.dispose();
  });

  testWidgets('C14: si pidieron otra mientras estaba trabada, sale al soltarse el turno', (t) async {
    var runs = 0;
    final l = CoalescedLoader((_) {
      runs++;
      return runs == 1 ? Completer<bool>().future : Future.value(true);
    });
    unawaited(l.load());
    unawaited(l.load());
    await t.pump(const Duration(seconds: 90));
    expect(runs, 2);
    l.dispose();
  });

  testWidgets('C15: la carga vieja que contesta después del tope, de la nueva o de cerrar la pantalla no pinta', (t) async {
    final gates = [Completer<void>(), Completer<void>(), Completer<void>()];
    final painted = <int>[];
    var runs = 0;
    final l = CoalescedLoader((turn) async {
      final n = runs++;
      await gates[n].future;
      if (turn.current) painted.add(n);
      return true;
    });
    unawaited(l.load());
    await t.pump(const Duration(seconds: 90));
    unawaited(l.load());
    await t.pump();
    gates[1].complete();
    await t.pump();
    gates[0].complete(); // la primera, ya sin turno, contesta al final
    await t.pump();
    expect(painted, [1]);
    unawaited(l.load());
    await t.pump();
    l.dispose();
    gates[2].complete();
    await t.pump();
    expect((runs, painted.length), (3, 1));
  });

  testWidgets('C15: desde el tope esa carga ya no es la de turno, aunque nadie haya pedido otra', (t) async {
    final gate = Completer<void>();
    var painted = false;
    final l = CoalescedLoader((turn) async {
      await gate.future;
      painted = turn.current;
      return true;
    });
    unawaited(l.load());
    await t.pump(const Duration(seconds: 90));
    gate.complete();
    await t.pump();
    expect(painted, isFalse);
    l.dispose();
  });

  testWidgets('C16: diez avisos durante una carga hacen una sola más, y quien la espera la ve terminar', (t) async {
    var runs = 0, running = 0, most = 0;
    final l = CoalescedLoader((_) async {
      runs++;
      if (++running > most) most = running;
      await Future<void>.delayed(const Duration(seconds: 2));
      running--;
      return true;
    });
    unawaited(l.load());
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
