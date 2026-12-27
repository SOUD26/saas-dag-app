import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/shift_hours.dart';
import 'package:saas_dag_app/screens/sites/site_data.dart';
import 'package:saas_dag_app/screens/sites/site_form.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/widgets/time_field.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart' show narrowTexts;
import 'support/load_fail.dart';

/// Casos C312 a C319, C324 y C325 de docs/disenos/un-puesto-un-guarda-en-la-ficha.md: la ficha del sitio pide un guarda por puesto,
/// y dice si las horas por turno no cuadran con el horario.
const ayuda = '¿Necesita dos guardas al mismo tiempo? Agregue dos puestos, por ejemplo Garita 1 y Garita 2.';
const cola = 'Puede guardarlo así, pero el aviso de que falta el relevo podría salir a una hora equivocada.';
const unoALaVez = 'Está uno a la vez. Cuente también al descansero.';
const conCero = 'Con 0, este puesto no pide guarda por su horario: si queda vacío y no hay un turno cargado, '
    'no suena «Puesto sin guarda». Si necesita un guarda, ponga 1 o más.';

/// Todo aviso de las horas empieza así.
final aviso = find.textContaining('El puesto cubre ');
final horas = find.widgetWithText(TextField, 'Horas/turno');
final campoHora = find.byType(TimeField);

/// La ficha de un sitio guardado con un puesto.
Future<void> abre(WidgetTester t, {String desde = '07:00', String hasta = '07:00', int turno = 24, int plantilla = 1, Size size = wide}) async {
  FakeSupabase.answers['site_posts'] = [
    {
      'id': 'p1', 'site_id': 's1', 'name': 'Garita', 'sort_order': 0, 'active': true, 'days': [1, 2, 3, 4, 5, 6, 7],
      'cover_from': '$desde:00', 'cover_to': '$hasta:00', 'shift_hours': turno, 'guards_required': plantilla,
    },
  ];
  await show(t, const SiteFormPage(asAdmin: true, siteId: 's1', companyId: 'c1'), size: size);
}

const wide = Size(1280, 6000);

Future<void> elige(WidgetTester t, String horario) async {
  await t.tap(find.byType(DropdownButtonFormField<int>).first);
  await settle(t);
  await t.tap(find.text(horario).last);
  await settle(t);
}

Future<void> guarda(WidgetTester t) async {
  await t.tap(find.textContaining('Guardar').last);
  await settle(t);
}

Map<String, dynamic>? enviado() {
  final s = FakeSupabase.sent['rpc/save_site'] as Map?;
  return s == null ? null : ((s['p_payload'] as Map)['posts'] as List).first as Map<String, dynamic>;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    Clock.use24h = false;
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll({...healthy(), 'rpc/save_site': 's1', 'implement_types': [], 'rpc/client_options': [], 'site_implements': [], 'site_contacts': []});
  });

  testWidgets('en teléfono Desde, Hasta y Horas van cada uno en su fila: la hora no se parte', (t) async {
    await abre(t, desde: '19:00', hasta: '23:00', turno: 4, size: const Size(360, 6000));
    expect(campoHora, findsNWidgets(2));
    expect(t.getTopLeft(campoHora.last).dy, greaterThan(t.getBottomLeft(campoHora.first).dy));
    expect(t.getTopLeft(horas).dy, greaterThan(t.getBottomLeft(campoHora.last).dy));
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C312 no hay "Guardas a la vez"; están la ayuda y "Guardas que se turnan este puesto" (360 y 1280 px)', (t) async {
    for (final w in [360.0, 1280.0]) {
      await abre(t, desde: '19:00', hasta: '23:00', turno: 8, size: Size(w, 6000));
      expect(texts(t).where((x) => x.contains('a la vez')), [unoALaVez]);
      expect(find.textContaining('Plantilla'), findsNothing);
      expect(find.text('Guardas que se turnan este puesto'), findsOneWidget);
      expect(find.text(ayuda), findsOneWidget);
      final abajo = t.getTopLeft(find.text(ayuda)).dy - t.getBottomLeft(find.text('Agregar puesto')).dy;
      expect(abajo, inInclusiveRange(0, 40), reason: 'la ayuda va junto al botón');
      final partidos = narrowTexts(t).where((x) => ['al mismo tiempo', 'uno a la vez', 'se turnan', 'El puesto cubre'].any(x.contains));
      expect(partidos, isEmpty);
      await FakeSupabase.closeScreen(t);
    }
  });

  testWidgets('C313 y C314 de 7 PM a 11 PM con turnos de 8 avisa y sugiere 4; se guarda igual y sin guards_on_duty', (t) async {
    await abre(t, desde: '19:00', hasta: '23:00', turno: 8);
    expect(find.text('El puesto cubre 4 horas (7:00 PM a 11:00 PM) y cada turno dura 8. Ponga 4 en «Horas/turno» o alargue el horario. $cola'),
        findsOneWidget);
    await guarda(t);
    final p = enviado()!;
    expect((p['cover_from'], p['cover_to'], p['shift_hours'], p['guards_required']), ('19:00', '23:00', 8, 1));
    expect(p.containsKey('guards_on_duty'), isFalse);
    await FakeSupabase.closeScreen(t);
  });

  test('C315 lo que cuadra no avisa: 24 horas con 24, 12, 8 y 6, de noche con 12 y los horarios de la lista', () {
    for (final h in [24, 12, 8, 6]) {
      expect(shiftHoursWarning('06:00', '06:00', h), isNull, reason: '24 horas con $h');
    }
    expect(shiftHoursWarning('18:00', '06:00', 12), isNull);
    expect(schedulePresets, hasLength(5));
    for (final s in schedulePresets) {
      expect(shiftHoursWarning(s.from, s.to, s.hours), isNull, reason: s.name);
    }
  });

  test('C316 qué número sugiere: la tabla del diseño, y todos los horarios con todas las horas', () {
    for (final (cubre, escrito, sugiere) in [(4, 8, [4]), (10, 4, [10]), (11, 8, [11]), (13, 12, [13]), (16, 12, [8, 16]), (24, 10, [8, 12])]) {
      expect(suggestShiftHours(cubre, escrito), sugiere, reason: 'cubre $cubre, escrito $escrito');
    }
    String hhmm(int m) => '${(m ~/ 60 % 24).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
    var avisos = 0;
    // Cada media hora de "Desde", cada cuarto de hora de "Hasta" y las 24 horas por turno.
    for (var desde = 0; desde < 24 * 60; desde += 30) {
      for (var cubre = 15; cubre <= 24 * 60; cubre += 15) {
        for (var h = 1; h <= 24; h++) {
          final texto = shiftHoursWarning(hhmm(desde), hhmm(desde + cubre), h);
          final caso = '${hhmm(desde)} a ${hhmm(desde + cubre)} con $h';
          final cuadra = cubre % (h * 60) == 0;
          if (cuadra != (texto == null)) fail('$caso: ${texto ?? 'no avisa'}');
          if (texto == null) continue;
          avisos++;
          final pone = RegExp(r'Ponga (\d+)(?: o (\d+))? en').firstMatch(texto);
          if (cubre % 60 != 0) {
            if (pone != null || !texto.contains('Cambie «Desde» o «Hasta»')) fail('$caso: $texto');
            continue;
          }
          final sugeridas = [for (final g in [pone!.group(1), pone.group(2)]) if (g != null) int.parse(g)];
          for (final s in sugeridas) {
            if (s != cubre ~/ 60 && s < 6) fail('$caso propone un turno partido de $s');
            if (shiftHoursWarning(hhmm(desde), hhmm(desde + cubre), s) != null) fail('$caso sugiere $s y tampoco cuadra');
          }
        }
      }
    }
    expect(avisos, greaterThan(100000));
  });

  test('C317 un horario que no son horas completas pide cambiar "Desde" o "Hasta", en el formato de la empresa', () {
    expect(shiftHoursWarning('07:00', '18:30', 12),
        'El puesto cubre 11 horas y 30 minutos (7:00 AM a 6:30 PM) y los turnos se cuentan en horas completas. Cambie «Desde» o «Hasta». $cola');
    expect(shiftHoursWarning('07:00', '07:30', 1), startsWith('El puesto cubre 30 minutos (7:00 AM a 7:30 AM)'));
    Clock.use24h = true;
    expect(shiftHoursWarning('07:00', '17:00', 4),
        'El puesto cubre 10 horas (07:00 a 17:00) y con turnos de 4 quedan 2 horas sin turno. Ponga 10 en «Horas/turno», o cambie el horario. $cola');
    expect(shiftHoursWarning('06:00', '19:00', 12), contains('con turnos de 12 queda 1 hora sin turno. Ponga 13 en'));
  });

  testWidgets('C318 con las horas vacías, 0 o 30, o una hora mal escrita, no avisa; al guardar sale el mensaje de siempre', (t) async {
    expect(shiftHoursWarning('7:00', '18:00', 8), isNull);
    expect(shiftHoursWarning('07:00', '', 8), isNull);
    await abre(t, desde: '19:00', hasta: '23:00', turno: 8);
    for (final v in ['', '0', '30']) {
      await t.enterText(horas, v);
      await settle(t);
      expect(aviso, findsNothing, reason: 'escrito "$v"');
      await guarda(t);
      expect(find.textContaining('El turno de "Garita" debe durar de 1 a 24 horas.'), findsWidgets);
      expect(enviado(), isNull);
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C319 el aviso cambia al escribir, sin guardar, y se quita al corregir', (t) async {
    await abre(t, desde: '07:00', hasta: '17:00', turno: 4);
    expect(find.textContaining('con turnos de 4 quedan 2 horas sin turno'), findsOneWidget);
    await t.enterText(horas, '7');
    await t.pump();
    expect(find.textContaining('con turnos de 7 quedan 3 horas sin turno'), findsOneWidget);
    await t.enterText(horas, '10');
    await t.pump();
    expect(aviso, findsNothing);
    expect(FakeSupabase.sent['rpc/save_site'], isNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C324 un sitio guardado con un horario de la lista abre con ese; "Personalizado" deja las mismas horas y no se cierra', (t) async {
    for (final s in schedulePresets) {
      await abre(t, desde: s.from, hasta: s.to, turno: s.hours);
      expect(find.text(s.label), findsOneWidget, reason: 'abre con ${s.label}');
      expect(find.text('Personalizado'), findsNothing);
      expect(campoHora, findsNothing);
      await elige(t, 'Personalizado');
      expect([for (final c in t.widgetList<TimeField>(campoHora)) c.controller.text], [s.from, s.to]);
      expect(t.widget<TextField>(horas).controller!.text, '${s.hours}');
      expect(aviso, findsNothing);
      await FakeSupabase.closeScreen(t);
    }
    // De 6 a 6 con turnos de 8; al escribir 12 coincide con uno de la lista y los campos siguen abiertos.
    await abre(t, desde: '06:00', hasta: '06:00', turno: 8);
    await t.enterText(horas, '12');
    await settle(t);
    expect(campoHora, findsNWidgets(2));
    expect(find.text('Personalizado'), findsOneWidget);
    // Volver a uno de la lista cierra los campos y pone sus horas.
    await elige(t, schedulePresets[2].label);
    expect(campoHora, findsNothing);
    await guarda(t);
    final p = enviado()!;
    expect((p['cover_from'], p['cover_to'], p['shift_hours']), ('06:00', '18:00', 12));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C325 con 0 guardas que se turnan sale el texto del cero, y al subir a 1 vuelve el de siempre', (t) async {
    await abre(t, plantilla: 0);
    expect((find.text(conCero).evaluate().length, find.text(unoALaVez).evaluate().length), (1, 0));
    await t.tap(find.byIcon(Icons.add_circle_outline_rounded).first);
    await settle(t);
    expect((find.text(conCero).evaluate().length, find.text(unoALaVez).evaluate().length), (0, 1));
    await FakeSupabase.closeScreen(t);
  });
}
