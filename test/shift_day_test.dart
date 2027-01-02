import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/shift_day.dart';
import 'package:saas_dag_app/supabase.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy;
import 'support/shift_rows.dart';
import 'support/panel.dart';

/// docs/disenos/turnos-que-siguen-tras-medianoche.md. "Hoy" es viernes 25 de diciembre; las horas son de Guatemala.
DateTime gt(int day, int h, [int min = 0]) => gtToUtc(2026, 12, day, h, min);
ShiftDay on(int day) => ShiftDay(gt(day, 0));

/// En qué lista sale, preguntando de las dos formas: la consulta (con el servidor de mentira) y la pregunta sobre el
/// turno ya cargado. C11: tienen que decir lo mismo, y nunca sale en las dos consultas ni en ninguna.
Future<bool> upcoming(Map<String, Object?> row, ShiftDay day) async {
  FakeSupabase.answers['shift_log'] = (Uri u) => answerShifts(u, [row]);
  final ahead = await day.onlyFromToday(supabase.from('shift_log').select());
  final past = await day.onlyPast(supabase.from('shift_log').select(), days: kShiftHistoryDays);
  expect(ahead.length + past.length, 1, reason: 'C11 sale en una sola consulta: ${row['shift_id']}');
  final x = shiftOf(row);
  expect(day.isFromToday(x), ahead.isNotEmpty, reason: 'C11 la consulta y la lista dicen lo mismo: ${row['shift_id']}');
  return ahead.isNotEmpty && !x.cancelled;
}

AdminData data({List<Map<String, Object?>> shifts = const [], List<AVerif> verifs = const []}) => AdminData(
      companyId: 'c1', clients: const [], assign: const {},
      guards: const [AGuard('g1', 'Beto', true), AGuard('g2', 'Pedro', true)],
      sites: const [ASite(id: 's1', name: 'Bodega', radius: 50, active: true, status: 'approved')],
      verifs: verifs, shifts: [for (final r in shifts) shiftOf(r)],
    );

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  final night = shiftRow('noche', gt(24, 18), gt(25, 6), arrived: gt(24, 18));

  test('C1 C2 C3 turno de noche: hoy hasta la medianoche siguiente, después Historial', () async {
    expect(await upcoming(night, on(24)), isTrue);
    expect(await upcoming(night, on(25)), isTrue); // el viernes a las 00:01 y a las 15:00: la regla no depende de la hora
    expect(await upcoming(night, on(26)), isFalse);
  });

  test('C4 siete turnos de mediodía a mediodía: el del jueves sigue, el que terminó el jueves no', () async {
    final got = [
      for (var i = 0; i < 7; i++) await upcoming(shiftRow('d$i', gt(23 + i, 12), gt(24 + i, 12)), on(25)),
    ];
    expect(got, [false, true, true, true, true, true, true]);
  });

  test('C5 C6 C7 los bordes: termina ahora, terminó a las 00:00, empieza a las 00:00, hoy y el domingo', () async {
    expect(await upcoming(shiftRow('ahora', gt(25, 6), gt(25, 14)), on(25)), isTrue);
    expect(await upcoming(shiftRow('a las cero', gt(24, 16), gt(25, 0)), on(25)), isFalse);
    expect(await upcoming(shiftRow('24 h que terminó a las cero', gt(24, 0), gt(25, 0)), on(25)), isFalse);
    expect(await upcoming(shiftRow('24 h que termina 00:01', gt(24, 0, 1), gt(25, 0, 1)), on(25)), isTrue);
    expect(await upcoming(shiftRow('desde las cero', gt(25, 0), gt(25, 8)), on(25)), isTrue);
    expect(await upcoming(shiftRow('tarde', gt(25, 14), gt(25, 22)), on(25)), isTrue);
    expect(await upcoming(shiftRow('domingo', gt(27, 6), gt(27, 18)), on(25)), isTrue);
  });

  test('C8 los cancelados van a Historial, sean de anoche, de hoy o del futuro', () async {
    for (final d in [24, 25, 28]) {
      expect(await upcoming(shiftRow('c$d', gt(d, 18), gt(d + 1, 6), cancelled: true), on(25)), isFalse);
    }
  });

  test('C9 C10 el guarda que sigue pasada su hora: en la lista el día en que termina, después en Historial', () async {
    expect(await upcoming(night, on(25)), isTrue); // visto a las 08:00
    expect(await upcoming(shiftRow('tarde', gt(24, 14), gt(24, 22), arrived: gt(24, 14)), on(25)), isFalse);
  });

  test('Historial: 30 días contados desde que el turno terminó', () async {
    final day = on(25);
    Future<int> past(Map<String, Object?> r) async {
      FakeSupabase.answers['shift_log'] = (Uri u) => answerShifts(u, [r]);
      return (await day.onlyPast(supabase.from('shift_log').select(), days: 30)).length;
    }

    final edge = day.dayStart.subtract(const Duration(days: 30));
    expect(await past(shiftRow('entra', edge.subtract(const Duration(hours: 23)), edge.add(const Duration(hours: 1)))), 1);
    expect(await past(shiftRow('no', edge.subtract(const Duration(hours: 24)), edge)), 0);
  });

  AVerif seen(DateTime at) => AVerif(id: 'v', kind: 'shift_start', flagged: false, createdAt: at, guardId: 'g1', siteId: 's1');

  test('C13 C17 quien llegó a su turno de noche cuenta todo el día en que ese turno termina', () {
    final d = data(shifts: [night], verifs: [seen(gt(24, 18))]);
    for (final day in [24, 25]) {
      expect(d.sitesWithoutCheck(on(day)), isEmpty);
      expect(d.verifiedGuards(on(day)), {'g1'});
    }
    expect(d.sitesWithoutCheck(on(26)), hasLength(1), reason: 'el sábado a las 00:01 ya no cuenta');
    expect(d.verifiedGuards(on(26)), isEmpty);
  });

  test('C14 el turno de noche sigue y nadie llegó: el sitio sale', () {
    final d = data(shifts: [shiftRow('n', gt(24, 18), gt(25, 6))]);
    expect(d.sitesWithoutCheck(on(25)), hasLength(1));
    expect(d.verifiedGuards(on(25)), isEmpty);
  });

  test('C15 llegó a un turno que terminó ayer, o a uno cancelado: el sitio sale', () {
    final ended = shiftRow('t', gt(24, 6), gt(24, 18), arrived: gt(24, 6));
    final off = shiftRow('x', gt(24, 18), gt(25, 6), arrived: gt(24, 18), cancelled: true);
    expect(data(shifts: [ended, off], verifs: [seen(gt(24, 6))]).sitesWithoutCheck(on(25)), hasLength(1));
  });

  test('C19 con 1.001 turnos llegan los más cercanos y el de anoche; el panel sabe que hay más', () async {
    final t0 = todayStartUtc();
    final last = shiftRow('anoche', t0.subtract(const Duration(hours: 6)), t0.add(const Duration(hours: 6)), arrived: t0);
    List<Map<String, Object?>> rows(int n) => [
          for (var i = 1; i < n; i++)
            shiftRow('t$i', t0.add(Duration(hours: 7, minutes: i * 20)), t0.add(Duration(hours: 15, minutes: i * 20))),
          last,
        ];
    for (final (n, more) in [(1001, true), (999, false)]) {
      FakeSupabase.answers
        ..addAll(healthy())
        ..['shift_log'] = (Uri u) => answerShifts(u, rows(n));
      final d = await loadAdminData();
      expect(d.shifts.first.id, 'anoche');
      expect(d.shifts, hasLength(n > 1000 ? 1000 : n));
      expect(d.moreShifts, more, reason: '$n turnos');
    }
  });
}
