import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';
import 'package:saas_dag_app/screens/admin/shift_day.dart';
import 'package:saas_dag_app/screens/admin/shift_form.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/clock.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show settle;
import 'support/shift_rows.dart';

/// Cargar un turno que dice su puesto y dura varios días (docs/disenos/el-turno-dice-su-puesto.md, C11, C12, C17, C18 y C29).
final AdminData panel = AdminData(
  companyId: 'c1', clients: const [], assign: const {}, verifs: const [], shifts: const [], staff: const [],
  guards: const [AGuard('g1', 'Beto Hernández López', true), AGuard('g2', 'Ana Martínez', true)],
  sites: const [
    ASite(id: 's1', name: 'Casa', radius: 50, active: true),
    ASite(id: 's2', name: 'Bodega Zona 12', radius: 50, active: true),
  ],
);

Future<void> openForm(WidgetTester t, {AShift? existing, Size size = const Size(360, 800), double scale = 0.55}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildTheme(),
    builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    home: Scaffold(body: Builder(builder: (c) => TextButton(
        onPressed: () => showShiftDialog(c, panel, 'c1', () async {}, existing: existing), child: const Text('abrir')))),
  ));
  await t.tap(find.text('abrir'));
  await settle(t);
}

Future<void> choose(WidgetTester t, String field, String option) async {
  final f = find.ancestor(of: find.text(field), matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField)).first;
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
  await t.tap(find.text(option).last);
  await t.pumpAndSettle();
  await settle(t);
}

Future<void> save(WidgetTester t) async {
  await t.tap(find.text('Guardar'));
  await settle(t);
}

DateTime gt(int y, int m, int d, int h) => DateTime.utc(y, m, d, h);

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.saves.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers['site_posts'] = (Uri u) => u.queryParameters['site_id'] == 'eq.s1'
        ? [{'id': 'p1', 'name': 'Garita'}, {'id': 'p2', 'name': 'Portón'}]
        : [{'id': 'p3', 'name': 'Bodega'}];
    FakeSupabase.answers['guard_sites'] = (Uri u) => u.queryParameters['site_id'] == 'eq.s1'
        ? [{'guard_id': 'g1', 'post_id': 'p2'}, {'guard_id': 'g2', 'post_id': null}]
        : <Object>[];
  });

  final week = ShiftPlan(gt(2027, 1, 6, 12), gt(2027, 1, 13, 12));

  test('C17 el total y lo que propone al repetir', () {
    expect(ShiftPlan(gt(2027, 1, 6, 6), gt(2027, 1, 6, 18)).total, 'Trabaja 12 horas');
    expect(week.total, 'Trabaja 7 días seguidos (168 horas)');
    expect(ShiftPlan(gt(2027, 1, 6, 6), gt(2027, 1, 7, 6)).total, 'Trabaja 1 día seguido (24 horas)');
    expect(ShiftPlan(gt(2027, 1, 6, 6), gt(2027, 1, 7, 18)).total, 'Trabaja 1 día y 12 horas seguidos (36 horas)');
    expect(ShiftPlan(gt(2027, 1, 6, 6), DateTime.utc(2027, 1, 6, 6, 45)).total, 'Trabaja 45 minutos');
    expect(ShiftPlan(gt(2027, 1, 6, 6), gt(2027, 1, 6, 5)).total, 'La salida tiene que ser después de la entrada');
    expect(ShiftPlan.proposedEvery(const Duration(hours: 12)), 1);
    expect(ShiftPlan.proposedEvery(const Duration(hours: 24)), 1);
    expect(ShiftPlan.proposedEvery(week.lasts), 14); // 7 días trabaja, 7 libra
  });

  test('C17 el resumen dice el primero y cuándo termina el último; pisarse consigo mismo se sabe', () {
    final four = ShiftPlan(week.from, week.to, every: 14, times: 4);
    expect(four.summary, '4 turnos. El primero: mié 06/01 12:00 PM → mié 13/01 12:00 PM. El último termina mié 24/02 12:00 PM');
    expect(four.overlapsItself, isFalse);
    expect(ShiftPlan(week.from, week.to, every: 7, times: 4).overlapsItself, isFalse); // sale y entra a la misma hora
    expect(ShiftPlan(week.from, week.to, every: 3, times: 2).overlapsItself, isTrue);
    expect(ShiftPlan(week.from, week.to, every: 3).overlapsItself, isFalse); // una sola vez no se pisa
  });

  test('una hora a otra: el día se dice cuando no es el mismo', () {
    expect(fmtSpan(gt(2027, 1, 7, 6), gt(2027, 1, 7, 18)), '6:00 AM a 6:00 PM');
    expect(fmtSpan(gt(2027, 1, 7, 6), gt(2027, 1, 7, 18), day: true), 'jue 07/01 6:00 AM a 6:00 PM');
    expect(fmtSpan(week.from, week.to), 'mié 06/01 12:00 PM a mié 13/01 12:00 PM');
    expect(fmtAt(gt(2027, 1, 6, 12), now: gt(2027, 1, 6, 8)), 'a las 12:00 PM');
    expect(fmtAt(gt(2027, 1, 13, 12), now: gt(2027, 1, 9, 8)), 'el mié 13/01 a las 12:00 PM');
  });

  testWidgets('C17 propone el puesto: el fijo del guarda, el único del sitio, o ninguno', (t) async {
    await openForm(t);
    await choose(t, 'Sitio', 'Casa');
    expect(find.text('Portón'), findsNothing); // dos puestos y sin guarda: se pregunta
    await choose(t, 'Guarda', 'Beto Hernández López');
    expect(find.text('Portón'), findsOneWidget); // el suyo
    await choose(t, 'Puesto', 'Garita');
    expect(find.text('Garita'), findsOneWidget); // y se puede cambiar
    await choose(t, 'Sitio', 'Bodega Zona 12');
    expect(find.text('Bodega'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 si los puestos no cargan, lo dice y deja reintentar', (t) async {
    FakeSupabase.failures['site_posts'] = {'code': '500', 'message': 'x'};
    await openForm(t);
    await choose(t, 'Sitio', 'Bodega Zona 12');
    expect(find.textContaining('No se pudo'), findsOneWidget);
    FakeSupabase.failures.clear();
    await t.tap(find.text('Reintentar'));
    await settle(t);
    expect(find.text('Bodega'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  for (final size in const [Size(360, 800), Size(1280, 800)]) {
    testWidgets('C17 guardar manda el puesto y los turnos repetidos; se lee completo a ${size.width.toInt()}', (t) async {
      Object? sent;
      FakeSupabase.saves['shifts'] = (b, _) => sent = b;
      await openForm(t, size: size);
      await choose(t, 'Guarda', 'Beto Hernández López');
      await choose(t, 'Sitio', 'Casa');
      await choose(t, 'Cuántas veces', '3 veces');
      expect(find.text('Cada día'), findsOneWidget);
      expect(find.text('Trabaja 12 horas'), findsOneWidget);
      expect(find.textContaining('3 turnos. El primero:'), findsOneWidget);
      expect(t.takeException(), isNull);
      expect(narrowTexts(t), isEmpty);
      await save(t);
      final rows = (sent! as List).cast<Map<String, dynamic>>();
      expect(rows.length, 3);
      expect({for (final r in rows) (r['company_id'], r['site_id'], r['post_id'], r['guard_id'])}, {('c1', 's1', 'p2', 'g1')});
      final starts = [for (final r in rows) DateTime.parse(r['starts_at'] as String)];
      expect(starts[1].difference(starts[0]), const Duration(days: 1));
      expect(DateTime.parse(rows[0]['ends_at'] as String).difference(starts[0]), const Duration(hours: 12));
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('C17 un turno de 7 días se abre con sus días y su aviso, y al guardar conserva horas y puesto', (t) async {
    Map<String, dynamic>? sent;
    FakeSupabase.saves['shifts'] = (b, _) => sent = b as Map<String, dynamic>;
    final x = shiftOf({...shiftRow('t', DateTime.utc(2027, 1, 6, 18), DateTime.utc(2027, 1, 13, 18)), 'post_id': 'p1', 'post_name': 'Garita'});
    await openForm(t, existing: x);
    expect(find.text('Trabaja 7 días seguidos (168 horas)'), findsOneWidget);
    expect(find.text('Sale: mié 13/01'), findsOneWidget);
    expect(find.text('Garita'), findsOneWidget); // el del turno, no el fijo del guarda (Portón)
    await save(t);
    expect((sent!['post_id'], sent!['starts_at'], sent!['ends_at']), ('p1', '2027-01-06T18:00:00.000Z', '2027-01-13T18:00:00.000Z'));
    expect(sent!.containsKey('company_id'), isFalse); // la base no deja cambiarla
    await FakeSupabase.closeScreen(t);
  });

  test('la salida es la primera vez que llega esa hora, salvo que se haya escogido el día', () {
    final in7 = gt(2027, 1, 6, 19), out7 = gt(2027, 1, 7, 7);
    DateTime exit(int h, {bool keep = false}) => ShiftPlan.exitAt(in7, out7, h, 0, keepDay: keep);
    expect(exit(23), gt(2027, 1, 6, 23)); // de 7 PM a 11 PM: 4 horas, no 28
    expect(exit(6), gt(2027, 1, 7, 6));
    expect(exit(19), gt(2027, 1, 7, 19)); // la misma hora: el día siguiente
    expect(exit(23, keep: true), gt(2027, 1, 7, 23));
    expect(ShiftPlan.exitAt(in7, gt(2027, 1, 6, 23), 5, 0, keepDay: true), gt(2027, 1, 7, 5));
  });

  /// Escribe la hora en el reloj de Android, como quien la teclea.
  Future<void> time(WidgetTester t, String moment, String hour, String half) async {
    final button = find.descendant(
        of: find.ancestor(of: find.textContaining(moment), matching: find.byType(Row)).first, matching: find.byType(OutlinedButton)).last;
    await t.ensureVisible(button);
    await t.tap(button);
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.keyboard_outlined));
    await t.pumpAndSettle();
    await t.enterText(find.descendant(of: find.byType(TimePickerDialog), matching: find.byType(TextField)).first, hour);
    await t.tap(find.text(half));
    await t.tap(find.text('OK'));
    await t.pumpAndSettle();
  }

  testWidgets('entra 7 PM y sale 11 PM: guarda 4 horas del mismo día, y cambiar algo quita el rechazo anterior', (t) async {
    FakeSupabase.failures['shifts'] = {'code': '22023', 'message': 'Rechazo de prueba.'};
    Object? sent;
    FakeSupabase.saves['shifts'] = (b, _) => sent = b;
    await openForm(t, scale: 1, size: const Size(1000, 1200));
    await choose(t, 'Guarda', 'Ana Martínez');
    await choose(t, 'Sitio', 'Bodega Zona 12');
    await save(t);
    expect(find.text('Rechazo de prueba.'), findsOneWidget);
    await time(t, 'Entra:', '7', 'PM');
    expect(find.text('Rechazo de prueba.'), findsNothing);
    expect(find.text('Trabaja 12 horas'), findsOneWidget);
    await time(t, 'Sale:', '11', 'PM');
    expect(find.text('Trabaja 4 horas'), findsOneWidget);
    FakeSupabase.failures.clear();
    await save(t);
    final row = (sent! as List).first as Map<String, dynamic>;
    expect(DateTime.parse(row['ends_at'] as String).difference(DateTime.parse(row['starts_at'] as String)), const Duration(hours: 4));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('un turno de 7 días conserva su día al corregir la hora de salida', (t) async {
    await openForm(t, scale: 1, size: const Size(1000, 1200), existing: shiftOf({...shiftRow('t', DateTime.utc(2027, 1, 6, 18), DateTime.utc(2027, 1, 13, 18)), 'post_id': 'p1', 'post_name': 'Garita'}));
    await time(t, 'Sale:', '1', 'PM');
    expect(find.text('Sale: mié 13/01'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('el rechazo de la base se lee completo', (t) async {
    FakeSupabase.failures['shifts'] = {'code': '22023', 'message': 'Escoja el puesto: Casa tiene 2 y el turno tiene que decir cuál.'};
    await openForm(t);
    await choose(t, 'Guarda', 'Ana Martínez');
    await choose(t, 'Sitio', 'Casa');
    await save(t);
    expect(find.text('Escoja el puesto: Casa tiene 2 y el turno tiene que decir cuál.'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C11 C12 si choca, dice con cuál turno; si no lo puede ver, también lo dice', (t) async {
    FakeSupabase.failures['shifts'] = {'code': '23P01', 'message': 'conflicting key value violates exclusion constraint'};
    var asked = 0;
    Map<String, Object?> clash = {
      'same_post': true, 'guard_name': 'Beto', 'post_name': 'Garita',
      'starts_at': '2027-01-06T18:00:00+00:00', 'ends_at': '2027-01-13T18:00:00+00:00',
    };
    FakeSupabase.answers['rpc/shift_clash'] = (Uri _) => ++asked < 2 ? <Object>[] : [clash]; // choca el segundo de los tres
    await openForm(t);
    await choose(t, 'Guarda', 'Beto Hernández López');
    await choose(t, 'Sitio', 'Casa');
    await choose(t, 'Cuántas veces', '3 veces');
    await save(t);
    expect(find.text('Garita ya tiene a Beto de mié 06/01 12:00 PM a mié 13/01 12:00 PM. Cambie las horas o cancele ese turno primero. No se guardó ninguno.'), findsOneWidget);
    expect(asked, 2);
    await choose(t, 'Cuántas veces', 'Una sola vez');
    clash = {'same_post': false, 'guard_name': 'Ana', 'post_name': 'Bodega', 'starts_at': '2027-01-07T12:00:00+00:00', 'ends_at': '2027-01-08T00:00:00+00:00'};
    await save(t);
    expect(find.text('Ana ya tiene turno en Bodega de jue 07/01 6:00 AM a 6:00 PM. Cambie las horas o escoja a otro guarda.'), findsOneWidget);
    FakeSupabase.answers['rpc/shift_clash'] = <Object>[];
    await save(t);
    expect(find.text('Ese guarda ya tiene otro turno a esa hora en un sitio que usted no ve. Pregunte a la administración.'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C29 reactivar un turno que ya no cabe pregunta con sus datos y dice con cuál choca', (t) async {
    FakeSupabase.failures['shifts'] = {'code': '23P01', 'message': 'conflicting key value violates exclusion constraint'};
    FakeSupabase.answers['rpc/shift_clash'] = [{
      'same_post': true, 'guard_name': 'Ana', 'post_name': 'Garita', 'starts_at': '2027-01-06T18:00:00+00:00', 'ends_at': '2027-01-07T00:00:00+00:00',
    }];
    final x = shiftOf({...shiftRow('w', DateTime.utc(2027, 1, 6, 12), DateTime.utc(2027, 1, 7), cancelled: true), 'post_id': 'p1', 'post_name': 'Garita'});
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: Builder(builder: (c) => TextButton(
        onPressed: () => showShiftSheet(c, panel, x, () async {}), child: const Text('abrir'))))));
    await t.tap(find.text('abrir'));
    await settle(t);
    await t.tap(find.text('Reactivar turno'));
    await settle(t);
    expect(FakeSupabase.sent['rpc/shift_clash'], {
      'p_guard': 'g1', 'p_post': 'p1', 'p_from': '2027-01-06T12:00:00.000Z', 'p_to': '2027-01-07T00:00:00.000Z', 'p_not': 'w',
    });
    expect(find.text('Garita ya tiene a Ana de mié 06/01 12:00 PM a 6:00 PM. Cambie las horas o cancele ese turno primero.'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C18 el quinto día sigue en "Hoy y próximos" con sus dos días y su puesto', (t) async {
    final t0 = todayStartUtc();
    final row = {...shiftRow('w', t0.subtract(const Duration(days: 4, hours: 12)), t0.add(const Duration(days: 2, hours: 12)), arrived: t0), 'post_name': 'Garita'};
    var u = Uri();
    FakeSupabase.answers['shift_log'] = (Uri q) => answerShifts(u = q, [row]);
    final found = await ShiftDay.today().onlyFromToday(supabase.from('shift_log').select(kShiftLogCols));
    expect(found, hasLength(1), reason: '$u');
    final x = shiftOf(row);
    expect(ShiftDay.today().isFromToday(x), isTrue);
    await checkLayout(t, () => Theme(data: buildTheme(), child: SizedBox(height: 780, child: ShiftsView(
        d: AdminData(companyId: 'c1', clients: const [], assign: const {}, verifs: const [], staff: const [], guards: panel.guards, sites: panel.sites, shifts: [x]),
        reload: () async {}, refreshAll: () async {}))), label: 'Turnos', afterPump: (t) async {
      expect(find.textContaining(fmtSpan(gtLocal(x.startsAt), gtLocal(x.endsAt), join: ' → ')), findsOneWidget);
    });
  });

  test('C18 el máximo de la app es el mismo de la base', () {
    final sql = File('supabase/migrations/20261230223300_el_turno_dice_su_puesto_2.sql').readAsStringSync();
    expect(sql, contains("interval '${ShiftDay.maxShift.inDays} days'"));
  });
}
