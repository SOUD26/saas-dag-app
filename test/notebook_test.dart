import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/notebook/note_ui.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/notebook/notebook_files.dart';
import 'package:saas_dag_app/notebook/notebook_files_io.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';

import 'support/notebook.dart';

/// El cuaderno (docs/disenos/la-app-sube-por-la-puerta.md, C2 a C6): lo que la pantalla da por guardado está guardado.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    quietPhone();
    SharedPreferences.setMockInitialValues({});
  });

  Future<Note> add(Notebook b, String kind, {String? id, Map<String, dynamic> data = const {}, String? photo, Attached? attached, DateTime? at}) =>
      b.add(person: beto, kind: kind, id: id, label: kind, data: data, photo: photo, attached: attached, at: at);

  test('C2 la app muere después de cada toque: al abrirla está todo lo que se dio por guardado, igual y en su orden', () async {
    final files = MemoryFiles();
    var book = await Notebook.openForTest(files);
    final steps = <Future<Note> Function()>[
      () => add(book, 'verification', id: 'i', data: {'p_site_id': 's1', 'p_kind': 'shift_start'}, attached: (kind: 'verif_photo', label: 'foto', data: {'p_verification_id': 'i'}, photo: 'selfie')),
      () => add(book, 'handover', id: 'r', data: {'p_kind': 'reception', 'p_post_id': 'garita'}),
      () => add(book, 'log', id: 'n', data: {'p_body': 'La puerta ~ no cierra'}),
      () => add(book, 'report', id: 'f', photo: 'foto'),
      () => add(book, 'handover', id: 'e', data: {'p_kind': 'delivery', 'p_post_id': 'garita'}),
    ];
    final said = <Map<String, dynamic>>[];
    for (final step in steps) {
      final n = await step();
      said.add({...n.toJson(), 'id': n.id, 'at': n.at.millisecondsSinceEpoch, 'site': n.site});
      book = await Notebook.openForTest(MemoryFiles(files.notes, files.photos)); // murió aquí
      final back = [for (final n in book.pendingOf(beto)) if (n.kind != 'verif_photo') {...n.toJson(), 'id': n.id, 'at': n.at.millisecondsSinceEpoch, 'site': n.site}];
      expect(jsonEncode(back), jsonEncode(said));
      book = await Notebook.openForTest(files);
    }
    expect(files.photos.values, ['selfie', 'foto']);
    // Detrás de cuál va cada una se sigue sabiendo después de abrir otra vez.
    expect({for (final n in book.pendingOf(beto)) n.id: n.after}..removeWhere((k, _) => k.length > 1), {'i': null, 'r': 'i', 'n': null, 'f': null, 'e': 'r'});
  });

  test('C2 la respuesta quedó escrita y la app murió antes de borrar lo pendiente: vale la respuesta y no se manda otra vez', () async {
    final files = MemoryFiles(), book = await Notebook.openForTest(files);
    final n = await add(book, 'log');
    final pending = Map.of(files.notes);
    await book.finish(n, (answer: NoteAnswer.refused, reason: 'no', told: true, result: null));
    final again = await Notebook.openForTest(MemoryFiles({...pending, ...files.notes}));
    expect(again.pendingOf(beto), isEmpty);
    expect(again.answeredOf(beto).single.end!.told, isTrue);
  });

  test('C3 la app muere escribiendo un archivo: ese no aparece a medias y los demás siguen', () async {
    final dir = await Directory.systemTemp.createTemp('cuaderno');
    addTearDown(() => dir.delete(recursive: true));
    final book = await Notebook.openForTest(FolderFiles(dir));
    final n = await add(book, 'log', id: 'uno', data: {'p_body': 'entera'});
    await File('${dir.path}/${n.name.replaceFirst('uno', 'dos')}.tmp').writeAsString('{"label":"a med');
    final again = await Notebook.openForTest(FolderFiles(dir));
    expect([for (final n in again.pendingOf(beto)) (n.id, n.damaged)], [('uno', false)]);
    expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
  });

  test('C4 un archivo dañado se aparta sin borrarlo, dice qué era y no detiene a los demás', () async {
    final files = MemoryFiles();
    var book = await Notebook.openForTest(files);
    final bad = await add(book, 'log', id: 'malo', data: {'p_site_id': 's1'}), good = await add(book, 'log', id: 'bueno');
    files.notes[bad.name] = '{"label":"No';
    book = await Notebook.openForTest(files);
    final [x, y] = book.pendingOf(beto);
    expect((x.id, x.damaged, x.kind, x.site, x.at.millisecondsSinceEpoch, x.label), ('malo', true, 'log', 's1', bad.at.millisecondsSinceEpoch, 'Novedad'));
    expect(x.toSend, {'_label': 'Novedad', '_site': 's1', '_damaged': true});
    expect((y.id, y.damaged), (good.id, false));
    await book.finish(x, (answer: NoteAnswer.refused, reason: 'se dañó', told: true, result: null));
    expect(files.notes.values, contains('{"label":"No'));
    book = await Notebook.openForTest(files); // y no vuelve a mandarse
    expect([for (final n in book.pendingOf(beto)) n.id], ['bueno']);
  });

  for (final room in [0, 1, 2]) {
    test('C5 teléfono lleno (caben $room de 3): no finge que guardó, y no queda el registro sin su foto', () async {
      final files = MemoryFiles()..room = room;
      final book = await Notebook.openForTest(files);
      await expectLater(add(book, 'verification', attached: (kind: 'verif_photo', label: 'foto', data: const {}, photo: 'selfie')), throwsA(isA<NotSaved>()));
      expect([files.notes, files.photos, book.pendingOf(beto)], [isEmpty, isEmpty, isEmpty]);
    });
  }

  testWidgets('C5 lo dice, y lo escrito sigue en la pantalla', (t) async {
    final book = await Notebook.openForTest(MemoryFiles()..room = 0);
    Object? got = 'nada';
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      const TextField(),
      Builder(builder: (c) => TextButton(onPressed: () async => got = await saving(c, () => add(book, 'log')), child: const Text('Guardar'))),
    ]))));
    await t.enterText(find.byType(TextField), 'La puerta no cierra');
    await t.tap(find.text('Guardar'));
    await t.pumpAndSettle();
    expect(find.text('No se guardó'), findsOneWidget);
    expect(find.text('El teléfono está lleno. Borre fotos o videos y toque otra vez.'), findsOneWidget);
    await t.tap(find.text('Entendido'));
    await t.pumpAndSettle();
    expect(got, isNull);
    expect(find.text('La puerta no cierra'), findsOneWidget);
  });

  test('C6 el reloj del teléfono se atrasa entre dos toques: salen en el orden de los toques', () async {
    final files = MemoryFiles(), now = DateTime(2027, 1, 1, 10);
    var book = await Notebook.openForTest(files);
    await add(book, 'log', id: 'a', at: now);
    await add(book, 'log', id: 'b', at: now.subtract(const Duration(hours: 3)));
    book = await Notebook.openForTest(files);
    await add(book, 'log', id: 'c', at: now.subtract(const Duration(hours: 5)));
    expect([for (final n in book.pendingOf(beto)) n.id], ['a', 'b', 'c']);
  });

  test('Lo que acompaña, lo que ordena y lo que no va detrás de nada', () async {
    final book = await Notebook.openForTest(MemoryFiles());
    Future<String?> after(String kind, Map<String, dynamic> data, {String? id}) async => (await add(book, kind, id: id, data: data)).after;
    expect(await after('verification', {'p_kind': 'shift_start'}, id: 'inicio'), isNull);
    expect(await after('handover', {'p_kind': 'reception', 'p_post_id': 'garita'}, id: 'recibe'), 'inicio');
    expect(await after('rotate', {'p_to_post': 'porton'}, id: 'cambio'), 'recibe');
    expect(await after('patrol_scan', {'_post': 'porton'}), 'cambio');
    expect(await after('patrol_scan', {'_post': 'garita'}), isNull);
    expect(await after('patrol_scan', {'_post': null}), isNull);
    expect(await after('exit', {'p_id': 'visita'}), 'visita');
    expect(await after('evidence', {'p_ref_id': 'visita'}), 'visita');
    expect(await after('log', {}), isNull);
    expect(await after('handover', {'p_kind': 'delivery', 'p_post_id': 'porton'}), 'cambio');
  });
}
