import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/notebook/old_notebooks.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/notebook.dart';

/// Al actualizar la app, lo que esperaba en los cuatro cuadernos viejos pasa al nuevo sin perder nada
/// (docs/disenos/la-app-sube-por-la-puerta.md, "Al actualizar la app").
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
  });
  setUp(() {
    quietPhone();
    FakeSupabase.asked.clear();
  });

  final ten = DateTime(2027, 1, 1, 10);
  Map<String, dynamic> op(String id, String kind, int min, {Map<String, dynamic> params = const {}, bool reported = false, String? error}) => {
        'id': id, 'kind': kind, 'label': 'Registro $id', 'at': ten.add(Duration(minutes: min)).toIso8601String(), 'error': error, 'reported': reported, 'failing_since': null,
        'params': {'_site': 's1', 'p_happened_at': 'viejo', '_clock': {'up_ms': 5, 'boot': 1}, ...params},
      };
  Map<String, dynamic> arrival(String id, int min, {bool arrived = false, String? path, String? photo = 'web:x'}) => {
        'id': id, 'shift_id': 't1', 'lat': 1.5, 'lng': 2.5, 'acc': 8, 'mocked': false, 'photo': photo, 'arrived': arrived, 'path': path, 'clock': {'up_ms': 9, 'boot': 1},
        'entry': {'qr': 'h', 'at': ten.add(Duration(minutes: min)).toUtc().toIso8601String()},
      };
  Map<String, dynamic> notice(String kind, int min, [Map<String, dynamic> more = const {}]) =>
      {'kind': kind, 'shift_id': 't1', 'at': ten.add(Duration(minutes: min)).toUtc().toIso8601String(), ...more};

  Map<String, Object> phone() => {
        'guard1:$beto:outbox': jsonEncode([op('inicio', 'verification', 0, params: {'p_site_id': 's1', 'p_kind': 'shift_start'}), op('sos', 'panic', 1), op('novedad', 'log', 2, reported: true)]),
        'guard1:$beto:rejected': jsonEncode([op('visto', 'log', 3, reported: true, error: 'no'), op('sinver', 'entry', 4, error: 'no')]),
        'entry_outbox_$beto': jsonEncode([arrival('llegue', 5)]),
        'cant_arrive_outbox_$beto': jsonEncode([notice('delay', 6, {'id': 'tarde', 'eta': 'x', 'note': ''}), notice('cant', 7, {'reason': 'otro', 'note': null})]),
        'guard1:gate:$ana:outbox': jsonEncode([op('ingreso', 'gate_entry', 0), op('foto', 'photo', 0, params: {'entry_id': 'ingreso', 'rpc': 'gate_set_entry_photo', 'local_path': 'no-esta'}), op('salida', 'gate_exit', 9, params: {'p_id': 'ingreso'})]),
        'otra_cosa': 'queda',
      };

  final notices = <Map<String, dynamic>>[];
  Future<int> bring(Notebook b, [String me = beto]) => OldNotebooks.bring(b, me, savedNotice: (p) async => notices.add(p));
  Future<Map<String, Object?>> left() async {
    final p = await SharedPreferences.getInstance();
    return {for (final k in p.getKeys()) k: p.get(k)};
  }

  test('C27 los cuatro cuadernos llenos, de dos personas: pasa todo, con dueño, hora y orden', () async {
    SharedPreferences.setMockInitialValues(phone());
    final book = await Notebook.openForTest(MemoryFiles());
    expect(await bring(book), 0);
    expect([for (final n in book.pendingOf(beto)) n.kind], ['verification', 'log', 'entry', 'cover_arrive', 'cover_photo', 'cover_delay', 'cover_cant']);
    expect([for (final n in book.pendingOf(ana)) (n.id, n.kind, n.after)], [('ingreso', 'gate_entry', null), ('foto', 'gate_photo', 'ingreso'), ('salida', 'gate_exit', 'ingreso')]);
    final first = book.pendingOf(beto).first;
    expect((first.id, first.at, first.site, first.label), ('inicio', ten, 's1', 'Registro inicio'));
    expect(first.data, {'p_site_id': 's1', 'p_kind': 'shift_start'});
    expect(first.clock, {'up_ms': 5, 'boot': 1});
    // Lo nuevo va después, aunque el reloj esté atrasado.
    await book.add(person: beto, kind: 'log', label: 'nueva', data: const {}, at: DateTime(2020));
    expect(book.pendingOf(beto).last.label, 'nueva');
    // Lo rechazado que ya se había avisado es solo un renglón.
    expect([for (final n in book.answeredOf(beto)) (n.id, n.end!.told)], [('visto', true)]);
    expect((await left()).keys, unorderedEquals(['otra_cosa', 'guard1:$beto:outbox']));
  });

  test('C28 la app muere en cada punto del paso: nada falta ni se repite', () async {
    SharedPreferences.setMockInitialValues(phone());
    final whole = await Notebook.openForTest(MemoryFiles());
    await bring(whole);
    List<String> all(Notebook b) => [for (final who in [beto, ana]) ...[for (final n in [...b.pendingOf(who), ...b.answeredOf(who)]) '${n.person} ${n.kind} ${n.id} ${n.at}']];
    final want = all(whole);
    // Muere después de escribir `cut` archivos: lo viejo sigue completo y se empieza otra vez.
    for (var cut = 0; cut < 24; cut++) {
      SharedPreferences.setMockInitialValues(phone());
      final files = MemoryFiles()..room = cut;
      await bring(await Notebook.openForTest(files));
      final again = await Notebook.openForTest(MemoryFiles(files.notes, files.photos));
      expect(await bring(again), 0);
      expect(all(again), unorderedEquals(want), reason: 'murió después de $cut escrituras');
      expect([for (final n in again.pendingOf(beto)) n.id], [for (final n in whole.pendingOf(beto)) n.id], reason: 'el orden, $cut');
    }
  });

  test('C29 un pánico en la cola vieja no pasa: sale por su carril', () async {
    SharedPreferences.setMockInitialValues({'guard1:${FakeSupabase.uid}:outbox': jsonEncode([op('sos', 'panic', 0, params: {'p_client_id': 'sos'}), op('n', 'log', 1), op('err', 'panic_cancel', 2, params: {'p_id': 'sos'})])});
    await FakeSupabase.signIn();
    final book = await Notebook.openForTest(MemoryFiles());
    expect(await bring(book), 0);
    expect([for (final n in book.pendingOf(FakeSupabase.uid)) n.id], ['n']);
    final store = await GuardStore.open(FakeSupabase.uid);
    expect([for (final o in store.panics) o.id], ['sos', 'err']);
    await store.syncPanics();
    expect(FakeSupabase.asked, contains('rpc/trigger_panic'));
  });

  testWidgets('C44 teléfono lleno: lo viejo sigue ahí, no sale nada nuevo antes, y al liberar espacio pasa y sube', (t) async {
    final files = MemoryFiles()..room = 0;
    final p = await Phone.on(t, files: files, old: phone());
    // Pasar lo viejo toca archivos de verdad: no avanza con el reloj de la prueba.
    await t.runAsync(() => p.sender.start(beto));
    await t.runAsync(p.sender.tryNow);
    expect(p.sender.stuckOld, greaterThan(0));
    expect(p.door.sent, isEmpty);
    expect((await left()).keys, containsAll(phone().keys));
    files.room = null;
    await t.runAsync(p.sender.tryNow);
    expect(p.sender.stuckOld, 0);
    expect(p.door.ids.take(3), ['inicio', 'novedad', 'sinver']);
    expect(p.book.pendingOf(beto), isEmpty);
    await p.off();
  });

  test('C45 una de cada clase: cada una va a donde dice la tabla', () async {
    const same = ['verification', 'handover', 'rotate', 'entry', 'exit', 'log', 'incident', 'report', 'report_cannot', 'patrol_scan', 'patrol_photo', 'alert_reply', 'fault_reply', 'return_answer',
      'consequence_answer', 'clock_jump', 'verif_photo', 'photo', 'log_photo', 'evidence', 'no_entry'];
    notices.clear();
    SharedPreferences.setMockInitialValues({
      'guard1:$beto:outbox': jsonEncode([for (final (i, k) in same.indexed) op(k, k, i), op('guardado', 'op_saved', 40, params: {'p_id': 'z'}), op('avisada', 'log', 41, reported: true)]),
      'entry_outbox_$beto': jsonEncode([arrival('entro', 50, arrived: true, path: 'c/s/entro.jpg'), arrival('sinfoto', 51, photo: null)]),
      'cant_arrive_outbox_$beto': jsonEncode([notice('off', 60, {'event_id': 'e1'})]),
    });
    final book = await Notebook.openForTest(MemoryFiles());
    expect(await bring(book), 0);
    final l = book.pendingOf(beto);
    expect([for (final n in l) n.kind], [...same, 'log', 'cover_photo', 'cover_arrive', 'cover_off_close']);
    expect(notices.single['p_id'], 'z');
    expect([for (final n in l) if (n.told) n.id], ['avisada']);
    expect(l.firstWhere((n) => n.kind == 'cover_photo').data, {'_arrival': 'entro', 'path': 'c/s/entro.jpg'});
    expect(l.firstWhere((n) => n.kind == 'cover_arrive').data, {'p_shift': 't1', 'p_lat': 1.5, 'p_lng': 2.5, 'p_accuracy_m': 8, 'p_is_mocked': false, 'p_entry': {'qr': 'h', 'at': ten.add(const Duration(minutes: 51)).toUtc().toIso8601String()}});
    expect(l.last.data, {'p_event': 'e1'});
    expect(await left(), isEmpty);
  });

  test('Un cuaderno viejo que no se entiende se aparta sin borrarlo', () async {
    SharedPreferences.setMockInitialValues({'guard1:$beto:outbox': '[{"id":"a me'});
    expect(await bring(await Notebook.openForTest(MemoryFiles())), 0);
    expect(await left(), {'apartado:guard1:$beto:outbox': jsonEncode(['[{"id":"a me'])});
  });

  test('C70 un renglón que no se entiende, entre otros: se aparta sin borrarlo y los demás pasan', () async {
    final bad = {'id': 'mal', 'kind': 'log', 'at': ten.toIso8601String()}, sos = op('sos', 'panic', 1);
    final key = 'guard1:$beto:outbox', saved = op('aviso', 'op_saved', 3);
    SharedPreferences.setMockInitialValues({key: jsonEncode([op('uno', 'log', 0), bad, 7, sos, saved, op('dos', 'log', 2)]), 'apartado:$key': jsonEncode(['de antes'])});
    final book = await Notebook.openForTest(MemoryFiles());
    notices.clear();
    expect(await bring(book), 0);
    expect([for (final n in book.pendingOf(beto)) n.id], ['uno', 'dos']);
    expect(notices.length, 1);
    final after = {key: jsonEncode([sos]), 'apartado:$key': jsonEncode(['de antes', bad, 7])};
    expect(await left(), after, reason: 'el pánico sigue donde lo busca su cuaderno, y lo que no se entiende no se pierde');
    await bring(book);
    expect(await left(), after);
    expect(book.pendingOf(beto).length, 2);
  });

  test('C71 el "Se guardó" de otra persona espera a que ella entre', () async {
    final key = 'guard1:$beto:outbox', saved = op('aviso', 'op_saved', 3, params: {'p_id': 'z'});
    SharedPreferences.setMockInitialValues({key: jsonEncode([op('uno', 'log', 0), saved])});
    final book = await Notebook.openForTest(MemoryFiles());
    notices.clear();
    expect(await bring(book, ana), 0);
    expect(notices, isEmpty);
    expect(await left(), {key: jsonEncode([saved])});
    expect([for (final n in book.pendingOf(beto)) n.id], ['uno'], reason: 'lo demás pasa, a su nombre');
    await bring(book);
    expect(notices.single['p_id'], 'z');
    expect(await left(), isEmpty);
  });

  test('C79 entra otra persona mientras se pasa un cuaderno: cada anotación queda una sola vez', () async {
    final old = phone();
    SharedPreferences.setMockInitialValues(old);
    final book = await Notebook.openForTest(MemoryFiles());
    await Future.wait([bring(book), bring(book, ana)]);
    final ids = [for (final who in [beto, ana]) for (final n in [...book.pendingOf(who), ...book.answeredOf(who)]) n.id];
    expect(ids, containsAll(['inicio', 'novedad', 'sinver', 'llegue', 'tarde', 'ingreso', 'foto', 'salida']));
    expect(ids.length, ids.toSet().length, reason: '$ids');
  });
}
