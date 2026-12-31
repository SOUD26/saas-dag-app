// C7 de docs/disenos/la-puerta-del-cuaderno.md: qué hace HOY el teléfono con cada código de la base. La lista de ejemplos es una sola,
// supabase/tests/dos_conexiones/comun/respuestas.sql, y puerta_respuestas.sql le pasa la misma a private.note_verdict.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/entry_qr/entry_outbox.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

void main() {
  final casos = [
    for (final m in RegExp(r"\('(\w+)', '(\w{5})', '(\w+)'\)")
        .allMatches(File('supabase/tests/dos_conexiones/comun/respuestas.sql').readAsStringSync()))
      (grupo: m[1]!, codigo: m[2]!, pasa: m[3]!),
  ];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  test('C7 la lista se leyó, con los dos grupos', () {
    expect(casos.where((c) => c.grupo == 'guarda').length, greaterThan(15));
    expect(casos.where((c) => c.grupo == 'cubrir').length, greaterThan(10));
  });

  for (final c in casos.where((c) => c.grupo == 'guarda')) {
    test('C7 cola del guarda, ${c.codigo}: ${c.pasa}', () async {
      final store = await GuardStore.open('guarda-${c.codigo}');
      FakeSupabase.failures['rpc/add_log_entry'] = {'code': c.codigo, 'message': 'prueba'};
      await store.enqueue(GuardOp(id: 'op-${c.codigo}', kind: 'log', params: {'p_id': 'op-${c.codigo}', 'p_site_id': 's'}, at: DateTime.now(), label: 'Novedad'));
      final r = await store.sync();
      final sigue = store.outbox.where((o) => o.id == 'op-${c.codigo}').firstOrNull;
      final hizo = sigue == null
          ? 'no_aplicada'
          : r.online == false
              ? 'falla'
              : sigue.failingSince != null
                  ? 'otra_vez'
                  : 'espera';
      expect(hizo, c.pasa);
      if (hizo == 'no_aplicada') expect(store.rejected.map((o) => o.id), contains('op-${c.codigo}'));
    });
  }

  for (final c in casos.where((c) => c.grupo == 'cubrir')) {
    test('C7 "Llegué" y "No puedo llegar", ${c.codigo}: ${c.pasa}', () {
      expect(EntryOutbox.isFinal(PostgrestException(message: 'prueba', code: c.codigo)), c.pasa == 'no_aplicada');
    });
  }
}
