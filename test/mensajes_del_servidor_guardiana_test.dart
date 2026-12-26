import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Lo que dice la base cuando rechaza algo pasa por `serverText` (lib/util/server_error.dart): una pantalla no muestra
/// `e.message` suelto. Estas quedan pendientes porque otros cambios abiertos las están tocando.
const _pending = {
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
  'lib/screens/supervisor/cover_cant_arrive.dart': 'cubrir',
};

void main() {
  test('ninguna pantalla muestra el mensaje crudo de la base', () {
    final bad = <String>[];
    final files = Directory('lib/screens').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
    for (final f in files) {
      final path = f.path.replaceAll('\\', '/');
      // La app del guarda tiene su cola sin señal; Condominios va en su propio PR.
      if (path.startsWith('lib/screens/guard/') || path.startsWith('lib/screens/condo/') || _pending.containsKey(path)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final m = RegExp(r'on PostgrestException catch \((\w+)').firstMatch(lines[i]);
        if (m == null) continue;
        final raw = RegExp('\\b${m[1]}\\.message\\b');
        for (var j = i + 1; j < lines.length && !RegExp(r'^\s*\}').hasMatch(lines[j]); j++) {
          if (raw.hasMatch(lines[j])) bad.add('$path:${j + 1}');
        }
      }
    }
    expect(bad, isEmpty, reason: 'use serverText(e, "qué no se pudo hacer y qué le toca")');
  });
}
