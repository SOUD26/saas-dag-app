import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/notebook/note.dart';

/// Una sola cola y un solo cartero (docs/disenos/la-app-sube-por-la-puerta.md, C32): lo que tiene clase en `private.note_kinds` sale
/// por la puerta, y nadie más lo guarda ni decide cuándo insistir.
void main() {
  final code = {for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) if (f.path.endsWith('.dart')) f.path: f.readAsStringSync()};
  final outside = {for (final e in code.entries) if (!e.key.startsWith('lib/notebook/')) e.key: e.value};

  /// El texto vigente: la última migración que la escribe.
  String current(String fn) {
    final files = Directory('supabase/migrations').listSync().whereType<File>().toList()..sort((a, b) => b.path.compareTo(a.path));
    final head = RegExp('create (or replace )?function ${RegExp.escape(fn)}\\(');
    for (final f in files) {
      final s = f.readAsStringSync(), m = head.allMatches(s).lastOrNull;
      if (m != null) return s.substring(m.start, s.indexOf(RegExp(r'\$\$;'), m.start));
    }
    throw StateError('no está $fn');
  }

  final kinds = {for (final m in RegExp(r"^\s+\('(\w+)',\s+'(?:guarda|cubrir)'", multiLine: true).allMatches(current('private.note_kinds'))) m[1]!};
  // Lo que cada clase llama en la base.
  final calls = <String, String>{
    for (final m in RegExp(r"when ((?:'\w+'(?:, )?)+) then(.*?)(?=\n +(?:when |else\n|end case))", dotAll: true).allMatches(current('private.note_do')))
      if (RegExp(r'public\.(\w+)\(').firstMatch(m[2]!) case final f?) f[1]!: m[1]!,
  };

  test('C32 cada clase de la base tiene quien la mande en la app, y al revés', () {
    expect(kinds.length, greaterThan(25));
    final said = <String>{
      for (final s in outside.values) ...[
        for (final m in RegExp(r"kind: (?:\w+ \? )?'(\w+)'(?: : '(\w+)')?").allMatches(s)) ...[m[1]!, if (m[2] case final b?) b],
        for (final m in RegExp(r"^\s+\w+\('(cover_\w+)'", multiLine: true).allMatches(s)) m[1]!,
      ],
    };
    expect(kinds.difference(said), isEmpty, reason: 'nadie las manda');
    final book = {for (final e in outside.entries) if (RegExp(r'\.note\(|\.add\(\s*person').hasMatch(e.value)) ...[for (final m in RegExp(r"(?:note\(\s*(?:id: \w+,\s*)?|attached: [^(]*\(\s*)kind: '(\w+)'").allMatches(e.value)) m[1]!]};
    expect(book.difference(kinds), isEmpty, reason: 'la base no las conoce');
    expect({for (final k in kinds) if (noteKindName(k) == 'Registro') k}, isEmpty, reason: 'sin nombre en pantalla');
  });

  test('C32 nadie fuera del cuaderno llama directo a lo que tiene clase', () {
    expect(calls.length, greaterThan(18));
    const allowed = {
      // La ubicación de un pánico, de un "atiendo" y de un "llegué" la mandan también quienes no son guardas, en el momento y sin
      // guardarla para después: si no sale, no queda esperando en ninguna cola.
      ('lib/place.dart', 'record_location_evidence'),
      // El SOS del supervisor y su ubicación van por el carril del pánico, no por la puerta.
      ('lib/panic/panic_outbox.dart', 'record_location_evidence'),
      // La ronda de quien cubre no es la del guarda: la base no la recibe por la puerta (`note_kinds.roles`) y no queda ninguna guardada.
      ('lib/screens/sites/cover_patrol.dart', 'patrol_scan'),
      ('lib/screens/sites/cover_patrol.dart', 'patrol_photo'),
    };
    final found = {
      for (final e in outside.entries)
        for (final f in calls.keys)
          if (RegExp("rpc\\(\\s*'$f'").hasMatch(e.value)) (e.key, f),
    };
    expect(found.difference(allowed), isEmpty);
    expect(allowed.difference(found), isEmpty, reason: 'sobra en la lista');
  });

  test('C32 no hay otra cola: solo las del pánico', () {
    final queues = {for (final e in code.entries) if (RegExp(r'outbox', caseSensitive: false).hasMatch(e.value)) e.key};
    expect(queues, {'lib/panic/panic.dart', 'lib/panic/panic_outbox.dart', 'lib/notebook/old_notebooks.dart', 'lib/screens/guard/guard_store.dart'});
    expect(File('lib/entry_qr/entry_outbox.dart').existsSync(), isFalse);
    final senders = {for (final e in code.entries) if (RegExp("rpc\\('note_send'|invoke\\('note-photo'").hasMatch(e.value)) e.key};
    expect(senders, {'lib/notebook/note_door.dart'});
  });
}
