import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_access.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show settle;
import 'support/shift_rows.dart';

/// Pantallas del administrador con un turno que viene de anoche (docs/disenos/turnos-que-siguen-tras-medianoche.md).
/// Las horas salen del día de hoy: la prueba dice lo mismo a cualquier hora que corra.
final DateTime t0 = todayStartUtc();
DateTime at(int h) => t0.add(Duration(hours: h));
final Map<String, Object?> night = shiftRow('noche', at(-6), at(6), arrived: at(-6));
final Map<String, Object?> later = shiftRow('mañana', at(30), at(42), guard: 'g2');

AdminData panel({List<Map<String, Object?>>? shifts, bool more = false, bool shiftsFailed = false}) => AdminData(
      companyId: 'c1', clients: const [], assign: const {}, verifs: const [], moreShifts: more,
      guards: const [AGuard('g1', 'Beto Hernández López', true), AGuard('g2', 'Pedro Martínez', true)],
      staff: const [
        AStaff(id: 'g1', name: 'Beto Hernández López', role: 'guard', active: true),
        AStaff(id: 'g2', name: 'Pedro Martínez', role: 'guard', active: true),
      ],
      sites: const [ASite(id: 's1', name: 'Bodega Zona 12', radius: 50, active: true, status: 'approved')],
      shifts: [for (final r in shifts ?? [night, later]) shiftOf(r)],
      stale: shiftsFailed ? const {AdminPart.shifts: null} : const {},
    );

/// La página trae su propia lista: necesita un alto fijo dentro de la prueba de diseño.
Widget tall(Widget w) => Theme(data: buildTheme(), child: SizedBox(height: 780, child: w));

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(FakeSupabase.answers.clear);

  testWidgets('C12 Turnos: el de anoche va primero, bajo "Empezaron antes de hoy" y con sus dos días', (tester) async {
    String two(int n) => n.toString().padLeft(2, '0');
    const week = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];
    String day(DateTime t) => '${week[gtLocal(t).weekday - 1]} ${two(gtLocal(t).day)}/${two(gtLocal(t).month)}';
    await checkLayout(tester, () => tall(ShiftsView(d: panel(), reload: () async {}, refreshAll: () async {})), label: 'Turnos', afterPump: (t) async {
      expect(find.text('Empezaron antes de hoy'), findsOneWidget);
      final line = find.textContaining('${day(at(-6))} ${fmtTime(at(-6))} → ${day(at(6))} ${fmtTime(at(6))}');
      expect(line, findsOneWidget);
      expect(t.getTopLeft(find.text('Empezaron antes de hoy')).dy, lessThan(t.getTopLeft(find.text(day(at(30)))).dy));
      expect(find.textContaining('Hay más turnos cargados'), findsNothing); // C19: por debajo del tope no sale
    });
  });

  testWidgets('C1 C8 Historial: el turno que sigue no está; el cancelado sí, y cada uno una sola vez', (tester) async {
    final off = shiftRow('x', at(10), at(18), guard: 'g2', cancelled: true);
    final old = shiftRow('viejo', at(-30), at(-20), guard: 'g2', status: 'ausente');
    FakeSupabase.answers['shift_log'] = (Uri u) => answerShifts(u, [night, later, off, old]);
    // El panel se cargó antes de la medianoche: todavía trae el turno que ya terminó ayer.
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ShiftsView(d: panel(shifts: [night, later, off, old]), reload: () async {}, refreshAll: () async {}))));
    expect(find.text('Beto Hernández López'), findsOneWidget);
    await tester.tap(find.text('Historial'));
    await settle(tester);
    expect(find.text('Beto Hernández López'), findsNothing);
    expect(find.text('Pedro Martínez'), findsNWidgets(2)); // el cancelado y el de ayer, sin repetir
    await FakeSupabase.closeScreen(tester);
  });

  testWidgets('C19 si la carga llegó al tope, la lista lo dice al final', (tester) async {
    await checkLayout(tester, () => tall(ShiftsView(d: panel(more: true), reload: () async {}, refreshAll: () async {})), label: 'Turnos con tope', afterPump: (t) async {
      final note = find.text('Hay más turnos cargados. Aquí ve los más próximos; los más lejanos aparecen al acercarse su fecha.');
      expect(note, findsOneWidget);
      expect(t.getTopLeft(note).dy, greaterThan(t.getTopLeft(find.text('Pedro Martínez')).dy));
    });
  });

  testWidgets('C18 Personal: Beto llegó anoche y dice verificado; Pedro no llegó', (tester) async {
    await checkLayout(tester, () => tall(PersonnelView(d: panel(), reload: () async {}, refreshAll: () async {})), label: 'Personal', afterPump: (t) async {
      expect(find.text('Verificado en turno de hoy'), findsOneWidget);
      expect(find.text('Sin verificar en turno de hoy'), findsOneWidget);
    });
  });

  testWidgets('C18 Personal: si los turnos no cargaron no se acusa a nadie de no verificar', (tester) async {
    await checkLayout(tester, () => tall(PersonnelView(d: panel(shifts: const [], shiftsFailed: true), reload: () async {}, refreshAll: () async {})), label: 'Personal sin turnos', afterPump: (t) async {
      expect(find.text('Sin verificar en turno de hoy'), findsNothing);
      expect(find.text('Verificación: —'), findsNWidgets(2));
    });
  });
}
