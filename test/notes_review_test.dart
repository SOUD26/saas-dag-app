import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/screens/sites/notes_review.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show settle, show, texts;

/// "Registros por revisar" en pantalla (docs/disenos/aplicar-lo-que-no-entro.md, C31, C32 y C36). Quién ve, aplica o descarta lo decide el
/// servidor (`supabase/tests/aplicar_quien_puede.sql`); aquí, que todo se lea y que nada se dé por hecho si se corta a la mitad.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    for (final m in [FakeSupabase.answers, FakeSupabase.failures, FakeSupabase.sent, FakeSupabase.saves, FakeSupabase.raw]) {
      m.clear();
    }
    FakeSupabase.asked.clear();
  });

  final now = DateTime.now(), six = DateTime(now.year, now.month, now.day, 6);
  Map<String, dynamic> note(String id, String kind, {int min = 0, Map data = const {}, String? why = 'No tiene turnos asignados en Casa.',
          String? fix = 'Cárguele el turno de esa hora y toque Aplicar.', bool load = true, bool leave = true, Map more = const {}}) =>
      {
        'id': id, 'company_id': 'c1', 'person_id': 'g1', 'person': 'Beto Ramírez Castellanos', 'site_id': 's1', 'site': 'Casa', 'kind': kind, 'data': data,
        'said_at': six.add(Duration(minutes: min)).toUtc().toIso8601String(), 'at': six.add(Duration(minutes: min)).toUtc().toIso8601String(), 'sure': true,
        'arrived_at': DateTime(now.year, now.month, now.day, 17, 10).toUtc().toIso8601String(), 'has_photo': false, 'delivered_by': null, 'why': why, 'fix': fix,
        'can_load_shift': load, 'can_apply': true, 'can_leave': leave, 'unassigned': true, 'resolved_by': null, 'resolved_same': null, 'resolved_at': null, 'resolved_why': null,
        'applied': false, 'case_id': null, ...more,
      };
  final four = [
    note('n1', 'verification', data: {'kind': 'shift_start'}),
    note('n2', 'handover', min: 5, data: {'kind': 'reception', 'post': 'Garita'}),
    note('n3', 'log', min: 120, data: {'text': 'La puerta del parqueo quedó abierta y no cierra'}, load: false),
    note('n4', 'handover', min: 340, data: {'kind': 'delivery', 'post': 'Garita'}, load: false),
  ];
  final three = [...four.take(3), note('n4', 'log', min: 340, load: false)]; // sin la entrega: nadie queda en un puesto que ya dejó
  /// El servidor: contesta lo que diga [says] por id, y la lista ya no trae lo que entró.
  final entered = <String>[];
  List<Map<String, dynamic>> server(List<Map<String, dynamic>> all) {
    entered.clear();
    FakeSupabase.answers['rpc/notes_to_review'] = (Uri _) => [for (final n in all) if (!entered.contains(n['id'])) n];
    return all;
  }

  Object? Function(Uri) applies(Map<String, Object?> Function(String id, int time) says) {
    final times = <String, int>{};
    return (_) {
      final id = (FakeSupabase.sent['rpc/note_apply'] as Map)['p_id'] as String;
      final r = says(id, times.update(id, (n) => n + 1, ifAbsent: () => 1));
      if (r['answer'] == 'aplicada') entered.add(id);
      return r;
    };
  }

  Future<void> open(WidgetTester t, {Size size = const Size(360, 2600)}) => show(t, NotesReviewPage(key: UniqueKey()), size: size);
  Future<void> apply(WidgetTester t, String button) async {
    await t.tap(find.text(button));
    await settle(t);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Aplicar')).last);
    await settle(t);
  }

  for (final w in [360.0, 1280.0]) {
    testWidgets('C31 a ${w.toInt()} px se leen completos el motivo, qué hacer y los botones', (t) async {
      server([
        ...four,
        note('n5', 'cover_arrive', min: 400, why: null, fix: 'Esta llegada ya no se puede aplicar: necesitaba la comprobación de ese teléfono en el momento. Llame a Beto y déjela sin aplicar con lo que le diga.',
            load: false, more: {'can_apply': false, 'sure': false, 'delivered_by': 'Juan'}),
      ]);
      await open(t, size: Size(w, 2600));
      expect(t.takeException(), isNull);
      expect(
          texts(t),
          containsAll([
            'Corrija la causa y toque Aplicar. Entran con la hora en que se hicieron.',
            'Beto en Casa. 5 registros, de 6:00 AM a 12:40 PM',
            'Inicio de turno, 6:00 AM', 'Recepción de Garita, 6:05 AM', 'Entrega de Garita, 11:40 AM', '"La puerta del parqueo quedó abierta y no cierra"',
            'No entró. No tiene turnos asignados en Casa.', 'Cárguele el turno de esa hora y toque Aplicar.',
            'Su teléfono marcaba las 12:40 PM, sin comprobar. Llegó al sistema a las 5:10 PM.', 'Lo entregó Juan desde el mismo teléfono.',
            'Cargar su turno', 'Dejarlo sin aplicar', 'Aplicar los 4',
          ]));
      for (final e in find.byType(RichText).evaluate()) {
        final p = e.renderObject! as dynamic;
        expect(p.didExceedMaxLines as bool, isFalse, reason: (e.widget as RichText).text.toPlainText());
      }
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('C31 la fila del inicio dice cuántos hay; sin ninguno no sale, y si no cargó lo dice', (t) async {
    Future<List<String>> row(Object? n) async {
      FakeSupabase.answers['rpc/notes_review_count'] = n;
      await show(t, Scaffold(body: NotesReviewRow(key: UniqueKey(), companyId: 'c1')), size: const Size(360, 700));
      return texts(t);
    }

    expect(await row(4), containsAll(['Registros por revisar: 4', 'Se anotaron sin internet y el sistema no los aceptó']));
    expect(await row(0), isEmpty);
    FakeSupabase.failures['rpc/notes_review_count'] = {'code': '57014', 'message': 'x'};
    expect((await row(0)).join(), contains('No se pudo actualizar: registros por revisar.'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C31 vacía lo dice; si no cargó, nunca parece vacía', (t) async {
    server([]);
    await open(t);
    expect(texts(t), contains('No hay registros por revisar.'));
    FakeSupabase.failures['rpc/notes_to_review'] = {'code': '57014', 'message': 'x'};
    await show(t, NotesReviewPage(key: UniqueKey()), size: const Size(360, 900));
    expect(texts(t), contains('No se pudo actualizar. Todavía no hay datos: no quiere decir que todo esté bien.'));
    expect(texts(t), isNot(contains('No hay registros por revisar.')));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Entran los cuatro, en el orden en que se hicieron, después de decir a nombre de quién', (t) async {
    server(four);
    FakeSupabase.answers['rpc/note_apply'] = applies((_, __) => {'answer': 'aplicada'});
    await open(t);
    await t.tap(find.text('Aplicar los 4'));
    await settle(t);
    expect(texts(t), contains('Van a entrar 4 registros a nombre de Beto, con su hora. Va a quedar anotado que los aplicó usted.'));
    expect(entered, isEmpty);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Aplicar')).last);
    await settle(t);
    expect(entered, ['n1', 'n2', 'n3', 'n4']);
    expect(texts(t), containsAll(['Listo. Los 4 registros de Beto ya están guardados.', 'No hay registros por revisar.']));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Uno que no entra no frena a los demás; sin corregir la causa, lo dice', (t) async {
    server(four);
    FakeSupabase.answers['rpc/note_apply'] = applies((id, _) => id == 'n3' ? {'answer': 'por_revisar', 'message': 'x'} : {'answer': 'aplicada'});
    await open(t);
    await apply(t, 'Aplicar los 4');
    expect(texts(t), containsAll(['Entraron 3 de 4. El que falta sigue en la lista con su motivo.', 'Aplicar']));
    server(four);
    FakeSupabase.answers['rpc/note_apply'] = applies((_, __) => {'answer': 'por_revisar', 'message': 'No tiene turnos asignados en Casa. Cárguele el turno de esa hora y toque Aplicar.'});
    await show(t, NotesReviewPage(key: UniqueKey()), size: const Size(360, 2600));
    await apply(t, 'Aplicar los 4');
    expect(texts(t), contains('Todavía no pueden entrar. No tiene turnos asignados en Casa. Cárguele el turno de esa hora y toque Aplicar.'));
    server([four.first]);
    FakeSupabase.answers['rpc/note_apply'] = applies((_, __) => {'answer': 'ya', 'message': 'Sahir ya lo aplicó a las 6:40 PM.'});
    await show(t, NotesReviewPage(key: UniqueKey()), size: const Size(360, 2600));
    await apply(t, 'Aplicar');
    expect(texts(t), contains('Sahir ya lo aplicó a las 6:40 PM.'));
    await FakeSupabase.closeScreen(t);
  });

  /// Sin conexión repite sola, de 5 en 5 segundos y hasta 3 veces.
  Future<void> threeMore(WidgetTester t) async {
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 5));
      await settle(t);
    }
  }

  testWidgets('C51 (la-app-sube-por-la-puerta.md) se corta con el cambio adentro y sin su entrega: repite, y si no puede dice en qué puesto sale todavía', (t) async {
    final moved = [
      note('m1', 'rotate', min: 480, data: {'post': 'Portón'}),
      note('m2', 'patrol_scan', min: 500),
      note('m3', 'handover', min: 720, data: {'kind': 'delivery', 'post': 'Portón'}),
    ];
    for (final back in [true, false]) {
      server(moved);
      var bad = back ? 1 : 99;
      FakeSupabase.answers['rpc/note_apply'] =
          applies((id, _) => id == 'm3' && bad-- > 0 ? throw http.ClientException('sin internet') : {'answer': 'aplicada'});
      await show(t, NotesReviewPage(key: UniqueKey()), size: const Size(360, 2600));
      await apply(t, 'Aplicar los 3');
      await threeMore(t);
      expect(entered, ['m1', 'm2', if (back) 'm3']);
      expect(
          texts(t),
          contains(back
              ? 'Listo. Los 3 registros de Beto ya están guardados.'
              : 'Se cortó la conexión. Falta aplicar su entrega de Portón. Hasta entonces Beto sale en ese puesto, aunque ya se fue. Toque Aplicar otra vez.'));
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C32 se corta la conexión a la mitad: dice cuántos entraron y los demás siguen', (t) async {
    server(three);
    FakeSupabase.answers['rpc/note_apply'] = applies((id, _) => id == 'n3' ? throw http.ClientException('sin internet') : {'answer': 'aplicada'});
    await open(t);
    await apply(t, 'Aplicar los 4');
    await threeMore(t);
    expect(entered, ['n1', 'n2']);
    expect(texts(t), containsAll(['Se cortó la conexión. Entraron 2; los demás siguen en la lista. Toque Aplicar otra vez.', 'Aplicar los 2']));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C36 sin lugar repite sola hasta 3 veces, y después lo dice', (t) async {
    server(three);
    var asked = 0;
    FakeSupabase.answers['rpc/note_apply'] = applies((id, _) {
      if (id != 'n3') return {'answer': 'aplicada'};
      asked++;
      return {'answer': 'otra_vez', 'wait_s': 7};
    });
    await open(t);
    await apply(t, 'Aplicar los 4');
    expect(asked, 1);
    expect(texts(t), contains('Aplicando 3 de 4…'));
    for (var i = 2; i <= 4; i++) {
      await t.pump(const Duration(seconds: 7));
      await settle(t);
      expect(asked, i);
    }
    await t.pump(const Duration(seconds: 30));
    await settle(t);
    expect(asked, 4);
    expect(texts(t), containsAll(['El sistema está ocupado. Entraron 2; los demás siguen en la lista. Toque Aplicar en un minuto.', 'Aplicar los 2']));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C36 si la base corta la llamada repite a los 5 segundos, y al contestar entra', (t) async {
    server([four.first]);
    var bad = 1;
    FakeSupabase.failures['rpc/note_apply'] = (Object? _) => bad-- > 0 ? {'code': '55P03', 'message': 'ocupado'} : null;
    FakeSupabase.answers['rpc/note_apply'] = applies((_, __) => {'answer': 'aplicada'});
    await open(t);
    await apply(t, 'Aplicar');
    expect(entered, isEmpty);
    await t.pump(const Duration(seconds: 5));
    await settle(t);
    expect(entered, ['n1']);
    expect(texts(t), contains('Listo. El registro de Beto ya está guardado.'));
    server([four.first]);
    bad = 99;
    await show(t, NotesReviewPage(key: UniqueKey()), size: const Size(360, 2600));
    await apply(t, 'Aplicar');
    for (var i = 0; i < 3; i++) {
      await t.pump(const Duration(seconds: 5));
      await settle(t);
    }
    expect(texts(t), contains('El sistema no contestó. No se perdió nada: el registro sigue en la lista. Toque Aplicar otra vez.'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Dejarlo sin aplicar: dice qué va a pasar, y con un motivo corto lo que contesta la base', (t) async {
    server([four.first]);
    await open(t);
    await t.tap(find.text('Dejarlo sin aplicar'));
    await settle(t);
    expect(texts(t), contains('No va a contar como hecho. Queda guardado con su motivo y lo puede aplicar después.'));
    FakeSupabase.failures['rpc/note_leave'] = {'code': '22023', 'message': 'Escriba por qué no se aplica (5 letras o más).'};
    await t.tap(find.text('Dejar sin aplicar'));
    await settle(t);
    expect(texts(t), contains('Escriba por qué no se aplica (5 letras o más).'));
    FakeSupabase.failures.clear();
    FakeSupabase.answers['rpc/note_leave'] = {'answer': 'sin_aplicar'};
    await t.enterText(find.byType(TextField), 'Lo anotó en otro sitio');
    await t.tap(find.text('Dejar sin aplicar'));
    await settle(t);
    expect(FakeSupabase.sent['rpc/note_leave'], {'p_id': 'n1', 'p_why': 'Lo anotó en otro sitio'});
    expect(texts(t), contains('Quedó sin aplicar. Está en Resueltos, con su motivo.'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Cargar su turno abre el turno nuevo con el guarda, el sitio y la hora ya puestos', (t) async {
    server([four.first]);
    FakeSupabase.answers.addAll({'site_posts': [{'id': 'p1', 'name': 'Garita'}], 'guard_sites': []});
    await open(t);
    await t.tap(find.text('Cargar su turno'));
    await settle(t);
    expect(texts(t), containsAll(['Nuevo turno', 'Beto Ramírez Castellanos', 'Casa', 'Garita']));
    dynamic saved;
    FakeSupabase.saves['shifts'] = (b, _) => saved = b;
    await t.tap(find.text('Guardar'));
    await settle(t);
    final row = (saved as List).single as Map;
    expect([row['company_id'], row['guard_id'], row['site_id'], row['post_id']], ['c1', 'g1', 's1', 'p1']);
    expect(DateTime.parse(row['starts_at'] as String).isAtSameMomentAs(six), isTrue);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Resueltos: quién y cuándo, la marca, el caso, y lo que se dejó sin aplicar se puede aplicar después', (t) async {
    final at = DateTime(now.year, now.month, now.day, 18, 40).toUtc().toIso8601String();
    FakeSupabase.answers['rpc/notes_to_review'] = [
      note('n1', 'verification', data: {'kind': 'shift_start'}, why: null, fix: null, load: false, leave: false,
          more: {'can_apply': false, 'applied': true, 'resolved_at': at, 'resolved_by': 'Sahir', 'resolved_same': true, 'case_id': 'a1'}),
      note('n2', 'log', load: false, leave: false, more: {'unassigned': false, 'resolved_at': at, 'resolved_by': 'Josselyn', 'resolved_why': 'Lo anotó en otro sitio'}),
      note('n3', 'log', why: null, fix: null, load: false, leave: false, more: {
        'can_apply': false, 'applied': true, 'unassigned': false, 'resolved_at': at, 'resolved_by': 'Aldo', 'resolved_same': false,
        'resolved_why': 'Josselyn lo había dejado sin aplicar a las 5:10 PM. Motivo: Lo anotó en otro sitio',
      }),
    ];
    await open(t);
    await t.tap(find.text('Resueltos'));
    await settle(t);
    expect((FakeSupabase.sent['rpc/notes_to_review'] as Map)['p_done'], isTrue);
    expect(
        texts(t),
        containsAll([
          'Inicio sin asignación.', 'Lo aplicó Sahir, la misma persona que lo anotó, a las 6:40 PM.', 'Ver el caso',
          'Josselyn lo dejó sin aplicar a las 6:40 PM. Motivo: Lo anotó en otro sitio', 'Aplicar',
          'Lo aplicó Aldo a las 6:40 PM. Josselyn lo había dejado sin aplicar a las 5:10 PM. Motivo: Lo anotó en otro sitio',
        ]));
    expect(texts(t), isNot(contains('Dejarlo sin aplicar')));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('En el aviso "No se guardó" el botón sale solo si hay algo de esa persona', (t) async {
    server([four.first]);
    Future<List<String>> alert(String guard) async {
      final a = {'kind': 'registro_no_guardado', 'site_id': 's1', 'guard_id': guard};
      await show(t, Scaffold(body: NotesReviewButton(key: UniqueKey(), alert: a, onDone: () async {})), size: const Size(360, 700));
      return texts(t);
    }

    expect(await alert('g1'), ['Ver y aplicar']);
    expect(await alert('g2'), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('El detalle del turno dice que se inició sin asignación y quién lo aplicó, solo si el servidor trae la marca', (t) async {
    final at = DateTime(now.year, now.month, now.day, 18, 40).toUtc().toIso8601String();
    Future<List<String>> mark(bool on) async {
      FakeSupabase.answers['rpc/notes_to_review'] = [
        note('n1', 'verification', more: {'unassigned': on, 'applied': true, 'resolved_at': at, 'resolved_by': 'Sahir', 'resolved_same': false}),
      ];
      await show(t, Scaffold(body: ShiftUnassignedMark(key: UniqueKey(), shiftId: 't1')), size: const Size(360, 700));
      return texts(t);
    }

    expect(await mark(true), ['Inicio sin asignación. Lo aplicó Sahir a las 6:40 PM.']);
    expect(await mark(false), isEmpty);
    await FakeSupabase.closeScreen(t);
  });
}
