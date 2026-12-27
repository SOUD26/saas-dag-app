import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart' show AdminPart;
import 'package:saas_dag_app/screens/admin/admin_parts.dart';
import 'package:saas_dag_app/screens/sites/site_parts.dart';

// Que no falte ninguno en las tablas de guardados (docs/disenos/el-panel-pide-solo-lo-que-cambio.md, casos C5, C6 y C35): se lee el
// código de la app y el de las migraciones, no lo que alguien recuerde.

/// Lo que se guarda y el panel no muestra, con su motivo. Todo lo que envía `lib/` está en [kSaves], aquí, o es de solo lectura.
const _notShown = <String, Set<String>>{};

void main() {
  test('volcado', () {
    final db = Base.read();
    final app = App.read(db);
    for (final n in app.sent.keys.toList()..sort()) {
      if (db.readsOnly(n)) continue;
      // ignore: avoid_print
      print('$n ${kSaves.containsKey(n) ? 'T' : '-'} ${db.slowTables(n)} ${app.sent[n]}');
    }
    for (final u in app.units) {
      if (u.sends.length > 1) print('UNIT ${u.where} ${u.sends}');
    }
  });
}

/// Hasta dónde llega lo que abre en [open]: `(` o `{`, sin contar lo que va dentro de textos y comentarios.
int _close(String s, int open) {
  var depth = 0;
  for (var i = open; i < s.length; i++) {
    final c = s[i];
    if (c == '/' && s.startsWith('//', i)) {
      i = s.indexOf('\n', i);
      if (i < 0) return s.length;
    } else if (c == "'" || c == '"') {
      final triple = s.startsWith(c * 3, i) ? c * 3 : null;
      if (triple != null) {
        i = s.indexOf(triple, i + 3) + 2;
      } else {
        for (i++; i < s.length && s[i] != c; i++) {
          if (s[i] == r'\') i++;
          if (s.startsWith(r'${', i)) i = _close(s, i + 1);
        }
      }
    } else if (c == '(' || c == '{' || c == '[') {
      depth++;
    } else if (c == ')' || c == '}' || c == ']') {
      if (--depth == 0) return i;
    }
  }
  return s.length;
}

/// Las funciones y los disparadores, como quedan después de la última migración.
class Base {
  final Map<String, ({bool readsOnly, String body})> functions = {};

  /// tabla → disparador → (con qué, función).
  final Map<String, Map<String, ({String on, String call})>> triggers = {};

  static Base read() {
    final db = Base();
    final files = Directory('supabase/migrations').listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
    final each = RegExp(
      r'create\s+(?:or\s+replace\s+)?(?:function|procedure)\s+(?:\w+\.)?(\w+)\s*\(([^$]*?)(\$\w*\$)(.*?)\3([^;]*);'
      r'|alter\s+function\s+(?:\w+\.)?(\w+)\s*\([^)]*\)\s+(stable|volatile|immutable)'
      r'|create\s+(?:or\s+replace\s+)?(?:constraint\s+)?trigger\s+(\w+)\s+(?:before|after)\s+([^;]*?)\s+on\s+(?:\w+\.)?(\w+)\s[^;]*?execute\s+(?:function|procedure)\s+(?:\w+\.)?(\w+)'
      r'|drop\s+trigger\s+(?:if\s+exists\s+)?(\w+)\s+on\s+(?:\w+\.)?(\w+)',
      dotAll: true,
    );
    final still = RegExp(r'\b(stable|immutable)\b');
    for (final f in files) {
      final sql = f.readAsStringSync().toLowerCase().replaceAll(RegExp('--[^\n]*'), '');
      for (final m in each.allMatches(sql)) {
        if (m[1] != null) {
          db.functions[m[1]!] = (readsOnly: still.hasMatch(m[2]!) || still.hasMatch(m[5]!), body: m[4]!);
        } else if (m[6] != null) {
          final f = db.functions[m[6]!];
          if (f != null) db.functions[m[6]!] = (readsOnly: m[7] != 'volatile', body: f.body);
        } else if (m[8] != null) {
          (db.triggers[m[10]!] ??= {})[m[8]!] = (on: m[9]!, call: m[11]!);
        } else {
          db.triggers[m[13]!]?.remove(m[12]!);
        }
      }
    }
    return db;
  }

  bool readsOnly(String name) => functions[name]?.readsOnly ?? false;

  static final _writes = RegExp(r'\b(insert\s+into|update|delete\s+from)\s+(?:only\s+)?(?:public\.|private\.)?(\w+)');
  static final _calls = RegExp(r'\b(?:public|private)\.(\w+)\s*\(');

  /// Todas las tablas que cambia [name], también por dentro: las funciones que llama y los disparadores que se encienden.
  Set<String> tables(String name) {
    final done = <String>{}, out = <String>{}, pending = <String>[];
    void wrote(String op, String table) {
      if (!done.add('$op $table')) return;
      out.add(table);
      for (final t in (triggers[table] ?? const {}).values) {
        if (t.on.contains(op) && done.add('f ${t.call}')) pending.add(functions[t.call]?.body ?? '');
      }
    }

    if (functions[name] case final f?) {
      pending.add(f.body);
    } else {
      for (final op in const ['insert', 'update', 'delete']) {
        wrote(op, name);
      }
    }
    while (pending.isNotEmpty) {
      final body = pending.removeLast();
      for (final m in _writes.allMatches(body)) {
        wrote(m[1]!.split(RegExp(r'\s')).first, m[2]!);
      }
      for (final m in _calls.allMatches(body)) {
        if (functions.containsKey(m[1]) && done.add('f ${m[1]}')) pending.add(functions[m[1]]!.body);
      }
    }
    return out;
  }

  Set<String> slowTables(String name) => tables(name).intersection(_slow.keys.toSet());
}

/// Las tablas de las que salen las partes de cada cinco minutos.
const _slow = <String, Set<AdminPart>>{
  'companies': {AdminPart.who},
  'clients': {AdminPart.clients},
  'profiles': {AdminPart.guards, AdminPart.staff},
  'permissions': {AdminPart.perms},
  'user_permissions': {AdminPart.userPerms},
  'guard_repeat_reviews': {AdminPart.repeats},
  'documents': {AdminPart.docs},
  'document_types': {AdminPart.docs},
  'staff_records': {AdminPart.docs},
};

/// Un trozo de código que corre de corrido: el cuerpo de una función, o el de un botón. [sends] son sus envíos sin agrupar.
typedef Unit = ({String where, List<String> sends});

/// Lo que `lib/` le envía a la base.
class App {
  /// nombre → archivos que lo envían.
  final Map<String, Set<String>> sent = {};
  final List<Unit> units = [];

  /// Un `rpc(` cuyo nombre no se lee ahí mismo.
  final Set<String> byName = {};

  static final _literal = RegExp(r"\brpc\(\s*'(\w+)'");
  static final _table = RegExp(r"\bfrom\('(\w+)'\)\s*\.(insert|update|upsert|delete)\((?:\s*\{\s*'(\w+)':[^,{}]*\})?");
  static final _server = RegExp(r"\bfunctions\s*\.invoke\(\s*'([\w-]+)'");
  static final _unknown = RegExp(r"\brpc\(\s*(?!')");
  static final _word = RegExp(r"'(\w+)'");

  static App read(Base db) {
    final app = App();
    final files = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart')) (f.path, f.readAsStringSync()),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    void add(String name, String path) => (app.sent[name] ??= {}).add(path.substring(4));
    for (final (path, code) in files) {
      for (final m in _literal.allMatches(code)) {
        add(m[1]!, path);
      }
      for (final m in _table.allMatches(code)) {
        add(m[1]!, path);
        if (m[2] == 'update' && m[3] != null) add('${m[1]}.${m[3]}', path);
      }
      for (final m in _server.allMatches(code)) {
        add(m[1]!, path);
      }
      if (_unknown.hasMatch(code)) {
        // El nombre viaja en una variable: cuenta todo texto de ese archivo que sea una función de la base.
        app.byName.add(path.substring(4));
        for (final m in _word.allMatches(code)) {
          if (db.functions.containsKey(m[1])) add(m[1]!, path);
        }
      }
    }
    app._readUnits(files);
    return app;
  }

  void _readUnits(List<(String, String)> files) {
    final head = RegExp(r'^( {0,2})(?:static )?(?:Future|void|bool|VoidCallback)\S* (\w+)\(', multiLine: true);
    // Primero, qué envía cada función de arriba (se llama por su nombre desde cualquier archivo).
    final helpers = <String, List<String>>{};
    final bodies = <({String path, String name, String body, bool top})>[];
    for (final (path, code) in files) {
      for (final m in head.allMatches(code)) {
        final params = _close(code, m.end - 1);
        final brace = code.indexOf(RegExp(r'[{;]|=>'), params);
        if (brace < 0) continue;
        final end = code[brace] == '{' ? _close(code, brace) : code.indexOf(RegExp(r';\n'), brace);
        if (end < 0) continue;
        bodies.add((path: path, name: m[2]!, body: code.substring(brace, end), top: m[1]!.isEmpty));
      }
    }
    for (var again = true; again;) {
      again = false;
      for (final b in bodies) {
        if (!b.top || helpers.containsKey(b.name)) continue;
        final s = _direct(b.body, helpers);
        if (s.isEmpty) continue;
        helpers[b.name] = [b.name];
        again = true;
      }
    }
    final closure = RegExp(r'\(\w*\) async \{');
    for (final b in bodies) {
      final parts = <String>[];
      void split(String body) {
        var rest = '', from = 0;
        while (true) {
          final m = closure.allMatches(body, from).firstOrNull;
          if (m == null) break;
          final end = _close(body, m.end - 1);
          final grouped = body.substring(0, m.start).trimRight().endsWith('Saves.group(');
          rest += body.substring(from, m.start);
          if (!grouped) split(body.substring(m.end, end));
          from = end;
        }
        parts.add(rest + body.substring(from));
      }

      split(b.body);
      for (final p in parts) {
        units.add((where: '${b.path.substring(4)} ${b.name}', sends: _direct(p, helpers)));
      }
    }
  }

  static List<String> _direct(String body, Map<String, List<String>> helpers) => [
        for (final m in _literal.allMatches(body))
          if (kSaves.containsKey(m[1])) m[1]!,
        for (final m in _table.allMatches(body))
          if (kSaves.containsKey(m[1])) m[1]!,
        for (final m in _server.allMatches(body))
          if (kSaves.containsKey(m[1])) m[1]!,
        for (final e in helpers.entries)
          for (final _ in RegExp('(?<![\\w.])${e.key}\\(').allMatches(body)) ...e.value,
      ];
}
