import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart' show AdminPart;
import 'package:saas_dag_app/screens/admin/admin_parts.dart';
import 'package:saas_dag_app/screens/sites/site_parts.dart';

// Que no falte ninguno en las tablas de guardados (docs/disenos/el-panel-pide-solo-lo-que-cambio.md, casos C5, C6 y C35): se lee el
// código de la app y el de las migraciones, no lo que alguien recuerde.

/// Lo que se guarda y el panel no muestra: motivo → nombres. Todo lo que envía `lib/` está en [kSaves], aquí, o es de solo lectura.
const _notShown = <String, Set<String>>{
  'Lo manda el teléfono del guarda por su cola: al panel de otra persona le llega por el aviso en vivo o la vuelta de minuto': {
    'add_log_entry', 'alert_reply', 'case_consequence_answer', 'fault_reply', 'gate_register_entry', 'gate_register_exit', 'guard_beat', 'guard_no_entry',
    'guard_clock_check', 'guard_phone_claim', 'guard_return_answer', 'patrol_guard_state', 'patrol_missed_seen', 'patrol_photo', 'patrol_scan',
    'photo_cannot_leave', 'photo_guard_tasks', 'photo_postpone', 'photo_submit', 'record_handover', 'record_location_evidence',
    'record_verification', 'register_entry', 'register_exit', 'report_clock_jump', 'report_op_saved', 'report_rejected_op', 'rotate_post',
    'set_entry_photo', 'set_log_photo', 'submit_incident_report', 'ocr-reader',
  },
  'Solo sale de la lista de registros por revisar, que se vuelve a pedir ahí mismo': {'note_leave'},
  'El pánico va por su propio camino, y su alerta llega con el aviso en vivo': {
    'attend_panic', 'panic_arrive', 'panic_coming', 'panic_guard_cancel', 'panic_position', 'panic_route', 'panic_sms_report',
    'panic_ticket_issue', 'trigger_panic',
  },
  'Dice que alguien vio, leyó, llamó o sigue ahí: no cambia ninguna lista ni ninguna cuenta': {
    'accept_terms', 'alert_contact_guard', 'alert_mark_read', 'alert_mark_seen', 'mark_notice_read', 'monitor_beat', 'my_cover_off_close',
    'novelty_mark_seen', 'relief_ack', 'supervisor_beat', 'web_heard', 'web_listen',
  },
  'Es del teléfono o de la página de quien lo envía': {
    'phone_check', 'phone_key_link', 'phone_request', 'push_test_self', 'register_device_token', 'report_app_error', 'report_phone_setup',
  },
  'La jornada de monitoreo la muestra su propia tarjeta': {
    'monitor_code_create', 'monitor_code_redeem', 'monitor_cover_end', 'monitor_end', 'monitor_start',
  },
  'Un ajuste que solo muestra la tarjeta donde se cambia': {
    'implement_types', 'patrol_point_locate', 'patrol_regenerate_code', 'phone_decide', 'save_patrol_points', 'save_patrol_post_settings',
    'save_patrol_settings', 'save_photo_points', 'save_photo_settings', 'save_site_emergency', 'save_site_survey', 'set_company_shift_rules',
    'set_cover_arrival_minutes', 'set_monitoring', 'set_phones_required', 'set_profile_grace', 'set_site_alert_steps',
    'set_site_alert_timing', 'set_site_entry_mode', 'set_site_mode', 'set_site_phones_policy', 'set_site_relief_early', 'set_site_photo_retention',
    'set_site_vehicle_doc_rule', 'set_supervisor_idle_minutes', 'set_time_format', 'site_entry_qr_new', 'visitor_companies',
  },
  'La provincia y el orden de los sitios los pide la lista de Sitios, que es donde se cambian': {'set_site_region', 'set_sites_order'},
  'Deja entrar a un guarda antes de su hora: el panel lo muestra cuando él recibe, y eso llega con el aviso en vivo': {'shift_early_ok'},
  'Novedades, fotos y visitas tienen su propia tarjeta': {
    'clear_entry_photos', 'novelty_set_visible', 'photo_request', 'review_photo_misses',
  },
  'De la garita y del condominio: el panel no lo muestra': {
    'cancel_visit_pass', 'cancel_works_permit', 'create_member_invite', 'entry_resident_reply', 'gate-link', 'gate_context',
    'gate_device_revoke', 'gate_end', 'gate_link_create', 'gate_start', 'gatekeeper_save', 'publish_notice', 'remove_site_area',
    'request_works_permit', 'resident-invite', 'retract_notice', 'review_works_permit', 'save_area_units', 'save_site_area',
    'save_site_units', 'save_unit_member', 'save_visit_pass', 'set_unit_settings', 'set_workers_curfew',
  },
};

/// Código con más de un guardado escrito, que en cada toque hace uno solo: dónde → (qué guardados, por qué es uno solo).
const _oneOfThem = <String, (List<String>, String)>{
  'screens/admin/admin_access.dart build': (['grantPermission', 'revokePermission'], 'la casilla se marca o se desmarca'),
  'screens/admin/shift_form.dart _save': (['insertShifts', 'updateShift'], 'crea o cambia, según venga un turno'),
  'screens/sites/relief_card.dart _decide': (['relief_decide', 'relief_decide'], 'el segundo sale solo si la base rechazó el primero'),
  'screens/sites/site_alerts_card.dart _open': (
    ['alert_respond', 'alertArrive', 'showCoverWait', 'coverFromAlert'],
    'uno por cada botón de la hoja',
  ),
  'screens/supervisor/cover_cant_arrive.dart _send': (['cover_cant_arrive', 'cover_delay'], 'según el aviso que toca mandar'),
  'screens/supervisor/shift_cover.dart showCoverDialog': (['site_cover_open', 'shift_cover'], 'con turno cargado o sin él'),
  'screens/supervisor/shift_cover.dart showSiteCoverPicker': (
    ['showCoverDialog', 'showCoverDialog', '_askIfOnWay', '_askIfOnWay'],
    'si va en camino se espera o se cambia, y se manda a uno solo',
  ),
  'screens/supervisor/shift_cover.dart openCover': (['showCoverDialog', '_askIfOnWay'], 'igual que arriba'),
};

void main() {
  final db = Base.read();
  final app = App.read(db);
  final hidden = [for (final names in _notShown.values) ...names];

  test('C5: todo lo que envía la app está clasificado, una sola vez', () {
    expect(app.sent.length, greaterThan(150), reason: 'el lector dejó de encontrar los envíos');
    final writes = {for (final n in app.sent.keys) if (!db.readsOnly(n)) n};
    // Una columna solo se clasifica si toca algo distinto que su tabla.
    final open = writes.where((n) => !kSaves.containsKey(n) && !hidden.contains(n) && !kSaves.containsKey(n.split('.').first));
    expect({for (final n in open) n: app.sent[n]}, isEmpty, reason: 'ponlo en kSaves (admin_parts.dart) o, con su motivo, en _notShown');
    expect(hidden.length, hidden.toSet().length, reason: 'un nombre está en dos motivos');
    expect(hidden.where(kSaves.containsKey), isEmpty, reason: 'está en las dos listas');
    expect(hidden.where((n) => !writes.contains(n)), isEmpty, reason: 'la app ya no lo envía, o solo lee');
  });

  test('C5: en las tablas de guardados no hay nada que solo lea ni un nombre que nadie envíe', () {
    for (final (table, names) in [('kSaves', kSaves.keys), ('kSiteSaves', kSiteSaves.keys)]) {
      expect(names.where(db.readsOnly), isEmpty, reason: '$table: solo lee, y cargar una pantalla provocaría otra carga');
      expect(names.where((n) => !app.sent.containsKey(n)), isEmpty, reason: '$table: nadie envía ese nombre');
    }
  });

  test('C5: los archivos donde el nombre de la función viaja en una variable son los que se conocen', () {
    expect(app.byName, {'screens/admin/escalation_card.dart', 'screens/guard/guard_store.dart', 'screens/sites/case_panel.dart'});
  });

  test('C6: ningún guardado cambia una lista de cada cinco minutos sin nombrar su parte', () {
    // Que el lector sí sigue lo que pasa por dentro: una función que llama a otra, y un disparador.
    expect(db.slowTables('unit_move_out'), contains('profiles'));
    expect(db.slowTables('save_site'), contains('clients'));
    final forgotten = {
      for (final n in app.sent.keys)
        if (!db.readsOnly(n))
          n: {
            for (final t in db.slowTables(n))
              if (!(partsOfSaves({n, n.split('.').first}).containsAll(_slow[t]!.parts))) t,
          },
    }..removeWhere((_, t) => t.isEmpty);
    // Las hace el teléfono de quien se registra, sin ningún panel abierto.
    forgotten.remove('resident-invite');
    expect(forgotten, isEmpty, reason: 'nómbrala en kSaves (admin_parts.dart): si no, tarda cinco minutos en verse');
  });

  test('C35: un formulario que hace más de un envío los agrupa', () {
    final several = {for (final u in app.units) if (u.sends.length > 1) u.where: u.sends};
    expect({...several}..removeWhere((k, _) => _oneOfThem.containsKey(k)), isEmpty, reason: 'envuélvelos en Saves.group');
    expect(several.keys.toSet(), _oneOfThem.keys.toSet(), reason: 'ya no hace falta la excepción');
    for (final e in _oneOfThem.entries) {
      expect(several[e.key], e.value.$1, reason: '${e.key}: cambió lo que envía; mira si sigue siendo uno solo');
    }
    // Y los que sí hacen varios siguen agrupados.
    for (final f in ['admin/staff_form.dart', 'admin/company_license.dart', 'super/super_data.dart']) {
      expect(File('lib/screens/$f').readAsStringSync(), contains('Saves.group('), reason: f);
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
  static final _set = RegExp(r'\s+(?:as\s+)?(?:\w+\s+)?set\b(.*?)(?=\bwhere\b|\breturning\b|;)', dotAll: true);
  static final _calls = RegExp(r'\b(?:public|private)\.(\w+)\s*\(');

  /// Todas las tablas que cambia [name], también por dentro: las funciones que llama y los disparadores que se encienden.
  Set<String> tables(String name) {
    final done = <String>{}, out = <String>{}, pending = <String>[];
    // [set]: lo que dice después de `set`, para saber qué columnas cambia. Nulo si no se sabe: cuentan todas.
    void wrote(String op, String table, [String? set]) {
      if (!done.add('$op $table $set')) return;
      bool changes(Iterable<String> columns) =>
          op != 'update' || set == null || columns.any((c) => RegExp('\\b$c\\s*=').hasMatch(set));
      if (_slow[table]?.shown case final shown? when shown.isNotEmpty && !changes(shown)) {
        // Cambia algo que el panel no lee.
      } else {
        out.add(table);
      }
      for (final t in (triggers[table] ?? const {}).values) {
        if (!t.on.contains(op)) continue;
        final only = RegExp(r'update\s+of\s+([\w\s,]+)').firstMatch(t.on)?[1]?.split(',').map((c) => c.trim().split(' ').first);
        if (only != null && !changes(only)) continue;
        if (done.add('f ${t.call}')) pending.add(functions[t.call]?.body ?? '');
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
        final op = m[1]!.split(RegExp(r'\s')).first;
        wrote(op, m[2]!, op == 'update' ? _set.matchAsPrefix(body, m.end)?.group(1) : null);
      }
      for (final m in _calls.allMatches(body)) {
        if (functions.containsKey(m[1]) && done.add('f ${m[1]}')) pending.add(functions[m[1]]!.body);
      }
    }
    return out;
  }

  Set<String> slowTables(String name) => tables(name).intersection(_slow.keys.toSet());
}

/// Las tablas de las que salen las partes de cada cinco minutos, y qué columnas de ellas se ven en el panel (vacío: cualquiera).
const _slow = <String, ({Set<AdminPart> parts, Set<String> shown})>{
  'companies': (parts: {AdminPart.who}, shown: {'name'}),
  'clients': (parts: {AdminPart.clients}, shown: {'name', 'active'}),
  'profiles': (
    parts: {AdminPart.guards, AdminPart.staff},
    shown: {'full_name', 'role', 'active', 'username', 'email', 'client_id', 'phone', 'avatar_path'},
  ),
  'permissions': (parts: {AdminPart.perms}, shown: {}),
  'user_permissions': (parts: {AdminPart.userPerms}, shown: {}),
  'guard_repeat_reviews': (parts: {AdminPart.repeats}, shown: {}),
  'documents': (parts: {AdminPart.docs}, shown: {}),
  'document_types': (parts: {AdminPart.docs}, shown: {}),
  'document_snoozes': (parts: {AdminPart.docs}, shown: {}),
  'staff_records': (parts: {AdminPart.docs}, shown: {}),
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
        if (f.path.endsWith('.dart')) (f.path, f.readAsStringSync().replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '')),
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
    final head = RegExp(r'^( {0,2})(?:static )?(?:Future|void|bool|VoidCallback|Widget|List)\S* (\w+)\(', multiLine: true);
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
