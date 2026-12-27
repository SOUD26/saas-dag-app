import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/panic_alarm_rows.dart';

/// Falla vista en pantalla el 22 dic: el supervisor aprieta SOS y su propio teléfono le muestra
/// "PÁNICO · (su nombre) · VOY EN CAMINO" encima de "Póngase a salvo". Quien pide auxilio nunca ve su pánico como
/// alarma para atender; el servidor además rechaza el intento (`panico_propio_no_se_atiende.sql`).
void main() {
  const me = 'sup-1';
  Map<String, dynamic> panic(String id, {String? sender, bool closed = false, bool escalated = false}) => {
        'id': id,
        'sender_id': sender,
        'closed_at': closed ? '2026-12-22T20:00:00Z' : null,
        'escalated_at': escalated ? '2026-12-22T20:00:00Z' : null,
      };
  List<String> ids(List<Map<String, dynamic>> rows) => [for (final e in rows) e['id'] as String];

  test('el pánico que envió uno mismo no es alarma; el de otra persona sí', () {
    final rows = [panic('mio', sender: me), panic('de-otro', sender: 'guarda-9')];
    expect(ids(panicAlarmRows(rows, me: me, adminWave: false)), ['de-otro']);
  });

  test('con dos pánicos abiertos del mismo sitio, solo queda fuera el propio', () {
    final rows = [panic('a', sender: 'sup-2'), panic('b', sender: me), panic('c', sender: 'guarda-9')];
    expect(ids(panicAlarmRows(rows, me: me, adminWave: false)), ['a', 'c']);
  });

  test('al otro supervisor del sitio sí le aparece el pánico del primero', () {
    expect(ids(panicAlarmRows([panic('mio', sender: me)], me: 'sup-2', adminWave: false)), ['mio']);
  });

  test('lo de siempre no cambia: cerrado no se muestra y la administración espera a que suba', () {
    final rows = [
      panic('cerrado', sender: 'g', closed: true),
      panic('sin-subir', sender: 'g'),
      panic('subido', sender: 'g', escalated: true),
    ];
    expect(ids(panicAlarmRows(rows, me: me, adminWave: false)), ['sin-subir', 'subido']);
    expect(ids(panicAlarmRows(rows, me: 'admin-1', adminWave: true)), ['subido']);
  });

  test('un pánico propio ya subido tampoco es alarma para el administrador que lo envió', () {
    expect(panicAlarmRows([panic('mio', sender: 'admin-1', escalated: true)], me: 'admin-1', adminWave: true), isEmpty);
  });

  test('sin sesión conocida no se esconde nada (un pánico sin autor tampoco se pierde)', () {
    final rows = [panic('x', sender: null), panic('y', sender: 'g')];
    expect(ids(panicAlarmRows(rows, me: null, adminWave: false)), ['x', 'y']);
    expect(ids(panicAlarmRows(rows, me: me, adminWave: false)), ['x', 'y']);
  });

  // Armado: la pantalla de alarma necesita la base y no se monta aquí.
  test('la pantalla de alarma arma su lista solo con esa regla', () {
    final src = File('lib/panic/panic.dart').readAsStringSync();
    expect('panicAlarmRows('.allMatches(src).length, 1);
    // La lista se arma en un solo lugar (`_decide`), y siempre a partir de esa regla.
    expect(RegExp(r'_open\s*=\s*\[').allMatches(src.replaceAll('_open = [];', '')).length, 1);
    expect(src, matches(RegExp(r'_open = \[\s*for \(final e in _alarms\(sure: false\)\)')));
  });

  // Falla 2 del mismo día: la bitácora de la ficha del sitio pedía "la persona" de cada anotación y hay tres.
  test('la bitácora del sitio dice cuál persona pide (quien escribió la anotación)', () {
    final src = File('lib/screens/sites/site_detail.dart').readAsStringSync();
    expect(src, contains('author:profiles!site_log_author_id_fkey(full_name)'));
    expect(RegExp(r"author_label, profiles\(full_name\)").hasMatch(src), isFalse);
  });

  // Quien envió el pánico no cierra su caso (Isaac, 2026-12-22). La regla la dice la base; la pantalla solo la lee.
  test('el expediente no ofrece cerrar el caso a quien envió el pánico, y dice por qué', () {
    final src = File('lib/screens/sites/case_panel.dart').readAsStringSync();
    expect(src, contains('alert_admin_only, alert_own_panic,'));
    expect(src, contains("final ownPanic = a['alert_own_panic'] == true;"));
    expect(RegExp(r'final canClose = [^;]*&& !ownPanic;').hasMatch(src), isTrue);
    expect(src, contains('Este pánico lo envió usted: el caso lo cierra otra persona.'));
  });
}
