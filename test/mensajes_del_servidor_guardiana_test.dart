import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lo que dice la base cuando rechaza algo se convierte en texto en un solo lugar: lib/util/server_error.dart.
/// Aquí se busca TODO `.message` de un `PostgrestException` en `lib/`, venga de un `catch`, de un parámetro o de un
/// `is PostgrestException`. Preguntar qué dice (`contains`, `startsWith`, `isEmpty`) se permite; mostrarlo, no.
/// Cada excepción va por nombre y con su motivo. Condominios (`lib/screens/condo/`, `lib/condominio/`) va en su PR.
const _exceptions = <String, String>{
  'lib/vista/vista_datos.dart': 'solo el código 22023, que las funciones escriben para la persona',
  'lib/panic/panic_arrive_gps.dart': 'pánico: va en su propio PR',
  'lib/panic/panic_outbox.dart': 'pánico: va en su propio PR',
  'lib/screens/guard/guard_home.dart': 'pánico: va en su propio PR',
  'lib/screens/guard/guard_store.dart': 'guarda el motivo tal cual en la cola y en el registro de fallos; la pantalla lo pasa por readableReason',
  'lib/screens/admin/alert_views.dart': 'alertas',
  'lib/screens/admin/escalation_card.dart': 'alertas',
  'lib/screens/sites/alert_attend.dart': 'alertas',
  'lib/screens/sites/alert_chat.dart': 'alertas',
  'lib/screens/sites/case_panel.dart': 'alertas',
  'lib/screens/sites/site_alerts_card.dart': 'alertas',
  'lib/screens/sites/phone_grant_box.dart': 'alertas (permiso desde el expediente)',
  'lib/screens/sites/relief_card.dart': 'cubrir',
  'lib/screens/sites/cover_patrol.dart': 'cubrir',
  'lib/screens/admin/relief_contacts.dart': 'cubrir',
  'lib/screens/supervisor/shift_cover.dart': 'cubrir',
  'lib/screens/supervisor/cover_active.dart': 'cubrir',
  'lib/screens/supervisor/cover_arrive.dart': 'cubrir',
};

/// Las líneas de [src] que sacan el mensaje crudo de un PostgrestException.
List<int> rawMessageLines(String src) {
  final code = src.split('\n').map((l) => l.trimLeft().startsWith('//') ? '' : l).join('\n');
  final bad = <int>{};
  int line(int i) => '\n'.allMatches(code.substring(0, i)).length + 1;

  /// Dónde termina lo que empieza en [from]: la llave que cierra el bloque, o el `;` de una función de flecha.
  int end(int from) {
    final open = RegExp(r'\{|=>').firstMatch(code.substring(from));
    if (open == null) return code.length;
    var i = from + open.end;
    if (open[0] == '=>') {
      final semi = code.indexOf(';', i);
      return semi < 0 ? code.length : semi;
    }
    for (var depth = 1; i < code.length; i++) {
      if (code[i] == '{') depth++;
      if (code[i] == '}' && --depth == 0) return i;
    }
    return code.length;
  }

  void scan(String name, int from, int to) {
    final use = RegExp('\\b$name\\.message\\b(?!\\s*(\\.(contains|startsWith|isEmpty|isNotEmpty|toLowerCase\\(\\)\\.contains)\\b|==))');
    for (final m in use.allMatches(code.substring(from, to))) {
      bad.add(line(from + m.start));
    }
  }

  // on PostgrestException catch (x) { … }
  for (final m in RegExp(r'on PostgrestException catch \((\w+)').allMatches(code)) {
    scan(m[1]!, m.end, end(m.end));
  }
  // f(PostgrestException x) { … }  y  f(PostgrestException x) => …;
  for (final m in RegExp(r'PostgrestException (\w+)\)').allMatches(code)) {
    scan(m[1]!, m.end, end(m.end));
  }
  // x is PostgrestException …  (hasta el fin de la sentencia o del bloque que abre)
  for (final m in RegExp(r'\b(\w+) is PostgrestException\b').allMatches(code)) {
    final semi = code.indexOf(';', m.end);
    scan(m[1]!, m.end, semi < 0 ? code.length : semi);
  }
  return bad.toList()..sort();
}

void main() {
  test('nadie fuera de server_error.dart muestra el mensaje crudo de la base', () {
    final bad = <String>[];
    final unused = _exceptions.keys.toSet();
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll('\\', '/');
      if (path == 'lib/util/server_error.dart' || path.startsWith('lib/screens/condo/') || path.startsWith('lib/condominio/')) continue;
      final lines = rawMessageLines(f.readAsStringSync());
      if (lines.isEmpty) continue;
      if (_exceptions.containsKey(path)) {
        unused.remove(path);
      } else {
        bad.addAll(lines.map((n) => '$path:$n'));
      }
    }
    expect(bad, isEmpty, reason: 'use serverText(e, "qué no se pudo hacer y qué le toca")');
    expect(unused, isEmpty, reason: 'ya no muestran nada crudo: quítelos de las excepciones');
  });

  test('la guardiana ve las tres formas en que se puede colar', () {
    expect(rawMessageLines('try {} on PostgrestException catch (e) {\n  if (a) {\n  }\n  toast(e.message);\n}'), [4]);
    expect(rawMessageLines('String f(PostgrestException e) {\n  final m = e.message;\n  return m;\n}'), [2]);
    expect(rawMessageLines("toast(x is PostgrestException ? x.message : 'no');"), [1]);
    expect(rawMessageLines("String f(PostgrestException e) => e.message.contains('dpi') ? 'a' : 'b';"), isEmpty);
  });
}
