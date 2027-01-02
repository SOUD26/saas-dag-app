import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/panic_alarm_rows.dart';
import 'package:saas_dag_app/panic/panic_route_view.dart';
import 'package:saas_dag_app/panic/panic_sms.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/util/clock.dart';

/// El SOS de un guarda que no está de turno y no tiene sitio (docs/alertas-y-panico.md, reglas N4 a N8): se acepta, va
/// por la persona y primero es de monitoreo. Aquí, lo que hace la app; lo que hace la base está en
/// supabase/tests/panico_sin_sitio_y_guarda_con_puesto.sql.
Map<String, dynamic> _sos({String role = 'guard', bool supervisors = false, bool escalated = false, bool pos = true}) => {
      'id': 'p1',
      'site_id': null,
      'sites': null,
      'sender_id': 'ana',
      'sender_role': role,
      'sender_name': 'Ana Lucía Pérez',
      'happened_at': '2026-12-24T02:01:00Z',
      'closed_at': null,
      'supervisors_at': supervisors ? '2026-12-24T05:02:00Z' : null,
      'escalated_at': escalated ? '2026-12-24T05:02:00Z' : null,
      'pos_lat': pos ? 14.61 : null,
      'pos_lng': pos ? -90.51 : null,
      'pos_at': pos ? '2026-12-24T02:00:00Z' : null,
    };

void main() {
  group('qué dice la pantalla', () {
    test('no dice PÁNICO de un sitio ni "SOS del supervisor": dice quién pidió ayuda y que no está de turno', () {
      final v = PanicRouteView(_sos());
      expect(v.offDuty, isTrue);
      expect(v.heading, 'PIDIÓ AYUDA');
      expect(v.place, 'No está de turno');
      expect(v.arriveButton, 'LLEGUÉ');
    });

    test('una ubicación de hace 20 días sale con su fecha y dice que no es de ahora', () {
      // Revisión del PR 225, falla 4: salía solo "2:49 AM" y se leía como de hoy.
      final e = _sos()
        ..['happened_at'] = '2026-12-24T05:00:00Z'
        ..['pos_at'] = '2026-12-04T02:49:00Z';
      final v = PanicRouteView(e);
      final at = DateTime.parse('2026-12-04T02:49:00Z').toLocal();
      expect(v.targetIsOld, isTrue);
      expect(v.targetLabelAt(now: DateTime.parse('2026-12-24T05:01:00Z').toLocal()),
          'ÚLTIMA ubicación de Ana, NO es de ahora · ${fmtDayTime(at)}. Llame a Ana para saber dónde está.');
    });

    test('la del momento en que apretó sale como siempre, con su hora', () {
      final e = _sos()
        ..['happened_at'] = '2026-12-24T05:00:00Z'
        ..['pos_at'] = '2026-12-24T04:59:30Z';
      final v = PanicRouteView(e);
      final at = DateTime.parse('2026-12-24T04:59:30Z').toLocal();
      expect(v.targetIsOld, isFalse);
      expect(v.targetLabelAt(now: at), 'Ubicación de Ana · ${timeOf(at)}');
    });

    test('lleva su última ubicación con su hora; sin ninguna, dice que lo llamen', () {
      expect(PanicRouteView(_sos()).target, (lat: 14.61, lng: -90.51));
      expect(PanicRouteView(_sos()).targetLabel, startsWith('Ubicación de Ana · '));
      expect(PanicRouteView(_sos(pos: false)).targetLabel, 'Sin ubicación de Ana todavía: llámelo.');
    });

    test('el SOS en ruta del supervisor y el pánico de un sitio no cambian', () {
      final ruta = PanicRouteView(_sos(role: 'supervisor'));
      // Quién vuelve a escuchar la alarma si nadie marca la llegada: solo cambia en el guarda que no está de turno.
      expect(PanicRouteView(_sos()).arriveHelp,
          'Al llegar junto a Ana toque "LLEGUÉ". Si nadie lo marca en 10 min, el pánico vuelve a sonar a supervisores y monitoreo y, si nadie lo atiende, después al administrador.');
      expect(ruta.arriveHelp, endsWith('el pánico vuelve a sonar a todos.'));
      expect([ruta.offDuty, ruta.heading, ruta.place], [false, 'SOS DEL SUPERVISOR', 'En ruta']);
      final sitio = PanicRouteView({'site_id': 's1', 'sites': {'name': 'Portal'}, 'sender_role': 'guard'});
      expect([sitio.offDuty, sitio.heading, sitio.place], [false, 'PÁNICO', 'Portal']);
    });
  });

  group('a quién le toca como alarma', () {
    List<String> ids(List<Map<String, dynamic>> rows) => [for (final e in rows) e['id'] as String];

    test('a monitoreo, desde el primer segundo', () {
      expect(ids(panicAlarmRows([_sos()], me: 'mon', adminWave: false)), ['p1']);
    });

    test('al supervisor, solo cuando el servidor dice que le toca (la app no lo decide por el rol)', () {
      expect(panicAlarmRows([_sos()], me: 'sup', adminWave: false, offDutyMine: {}), isEmpty);
      expect(ids(panicAlarmRows([_sos()], me: 'sup', adminWave: false, offDutyMine: {'p1'})), ['p1']);
    });

    test('al supervisor que cubre monitoreo le toca desde el primer segundo, aunque no haya subido a los supervisores', () {
      // Revisión del PR 225, falla 3: era el único avisado y la app le escondía la pantalla roja.
      final sos = _sos();
      expect(sos['supervisors_at'], isNull);
      expect(ids(panicAlarmRows([sos], me: 'sup', adminWave: false, offDutyMine: {'p1'})), ['p1']);
    });

    test('a la administración, solo cuando subió a ella (igual que cualquier pánico)', () {
      expect(panicAlarmRows([_sos(supervisors: true)], me: 'adm', adminWave: true), isEmpty);
      expect(ids(panicAlarmRows([_sos(supervisors: true, escalated: true)], me: 'adm', adminWave: true)), ['p1']);
    });

    test('al supervisor le siguen tocando el pánico de un sitio y el SOS en ruta de otro supervisor', () {
      final rows = [
        {'id': 'sitio', 'site_id': 's1', 'sender_id': 'g', 'sender_role': 'guard', 'closed_at': null},
        {..._sos(role: 'supervisor'), 'id': 'ruta'},
      ];
      expect(ids(panicAlarmRows(rows, me: 'sup', adminWave: false, offDutyMine: {})), ['sitio', 'ruta']);
    });

    // Armado: la pantalla de alarma necesita la base y no se monta aquí.
    test('la pantalla de alarma le pregunta al servidor cuando quien mira es supervisor, y no decide por la fila', () {
      final src = File('lib/panic/panic.dart').readAsStringSync();
      expect(src, contains("supabase.rpc('panic_off_duty_mine')"));
      expect(src, contains('offDutyMine: sure && widget.profile.role == AppRole.supervisor ? const {} : null'));
      final regla = File('lib/panic/panic_alarm_rows.dart').readAsStringSync();
      expect(regla.contains("e['supervisors_at']"), isFalse);
    });
  });

  group('el SMS de respaldo del guarda', () {
    final now = DateTime(2026, 12, 24, 23, 5);

    test('sin ningún sitio dice que no está de turno, no "en su sitio"', () {
      final place = panicGuardPlace(info: {'site_id': null, 'site_name': null, 'off_duty': true});
      final t = panicSmsText(name: 'Ana Pérez', site: place, start: now, queued: false, pos: Place.none, now: now);
      expect(t, 'PANICO: Ana Perez en ningun sitio (no esta de turno), 23:05. Sin atender. Ubic: sin GPS');
      expect(t.length, lessThanOrEqualTo(160));
    });

    test('con sitio no cambia: el elegido, o el que el servidor le guardó al teléfono', () {
      expect(panicGuardPlace(chosen: 'Portal', info: {'site_name': 'Bodega', 'off_duty': false}), 'Portal');
      expect(panicGuardPlace(info: {'site_name': 'Bodega', 'off_duty': false}), 'Bodega');
      // Un teléfono que todavía no ha hablado con el servidor nuevo no sabe si tiene sitio: dice lo de siempre.
      expect(panicGuardPlace(info: const {}), 'su sitio');
    });

    test('la pantalla del guarda arma ese texto con la misma regla en sus dos caminos (carril y pantalla)', () {
      // El carril lo arma `fireGuardPanic`, el mismo de la pantalla de entrar; el otro camino es de la pantalla del guarda.
      for (final f in ['lib/panic/guard_panic.dart', 'lib/screens/guard/guard_home.dart']) {
        final src = File(f).readAsStringSync();
        expect('panicGuardPlace('.allMatches(src).length, 1, reason: f);
        expect(src, isNot(contains("?? 'su sitio'")), reason: f);
      }
    });

    test('la pantalla "No tiene sitio asignado" dice que el pánico funciona ahí', () {
      final src = File('lib/screens/guard/guard_home.dart').readAsStringSync();
      expect(src, contains('Si es una emergencia, el pánico funciona aquí.'));
    });
  });
}
