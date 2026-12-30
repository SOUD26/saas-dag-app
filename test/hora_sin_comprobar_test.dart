import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/novelties.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/screens/sites/photo_reports.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/sites/visit_history.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/util/hora_sin_comprobar.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';

// C17 de docs/disenos/la-hora-del-toque.md: las pantallas dicen las dos horas cuando la base tiene duda de la hora, y solo entonces.
// En cada lista hay dos registros "sin señal" iguales: uno con duda ("mal") y otro sin ella ("bien").
// Solo se pregunta por los que dicen "sin señal", y una sola vez por lista.

const wide = Size(1280, 5000);

final hoy = DateTime.now();
String iso(int h, int m) => DateTime(hoy.year, hoy.month, hoy.day, h, m).toUtc().toIso8601String();
final dijo = iso(8, 5), llego = iso(18, 10);
const dosHoras = '8:05 AM según su teléfono. Llegó al sistema a las 6:10 PM. No se pudo comprobar la hora';

Map<String, Object?> duda(String ref, String kind) => {'ref_id': ref, 'kind': kind, 'said_at': dijo, 'arrived_at': llego};
int veces() => FakeSupabase.asked.where((x) => x == 'rpc/note_doubts').length;

Future<void> toca(WidgetTester t, String text) async {
  final f = find.text(text).last;
  await t.ensureVisible(f);
  await t.tap(f);
  await settle(t);
}

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    Clock.use24h = false;
    FakeSupabase.failures.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
    FakeSupabase.asked.clear();
  });
  tearDown(() {
    FakeSupabase.failures.clear();
    FakeSupabase.answers.clear();
  });

  test('C17 el texto: con el día si alguna de las dos no es de hoy', () {
    final ahora = DateTime(2026, 12, 30, 19);
    String dice(DateTime a, DateTime b) => hourDoubtText(a, b, now: ahora);
    expect(dice(DateTime(2026, 12, 30, 8, 5), DateTime(2026, 12, 30, 18, 10)), dosHoras);
    expect(dice(DateTime(2026, 12, 29, 8, 5), DateTime(2026, 12, 30, 18, 10)),
        '29/12 8:05 AM según su teléfono. Llegó al sistema a las 6:10 PM. No se pudo comprobar la hora');
    expect(dice(DateTime(2026, 12, 28, 8, 5), DateTime(2026, 12, 29, 18, 10)),
        '28/12 8:05 AM según su teléfono. Llegó al sistema el 29/12 6:10 PM. No se pudo comprobar la hora');
  });

  testWidgets('C17 una lista vacía, o sin nada "sin señal", no pregunta nada', (t) async {
    FakeSupabase.answers['rpc/site_novelties'] = [];
    await show(t, const NoveltiesCard(siteId: 's1'), size: wide);
    FakeSupabase.answers['rpc/search_visits'] = [
      {'id': 'bien', 'kind': 'person', 'person_name': 'Visita', 'site_name': 'Sitio Uno', 'entered_at': dijo, 'exited_at': null, 'entry_offline': false},
    ];
    await show(t, const VisitHistoryPage(companyId: 'c1'), size: wide);
    expect(find.text('Visita'), findsWidgets);
    expect(veces(), 0);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 novedades: una sola consulta, y solo la dudosa dice las dos horas', (t) async {
    FakeSupabase.answers['rpc/site_novelties'] = [
      for (final id in ['mal', 'bien']) {'id': id, 'happened_at': dijo, 'body': 'Nota $id', 'author_name': 'Beto'},
    ];
    FakeSupabase.answers['rpc/note_doubts'] = [duda('mal', 'log')];
    await show(t, const NoveltiesCard(siteId: 's1'), size: wide);
    expect(find.text('Nota bien'), findsOneWidget);
    expect(find.text(dosHoras), findsOneWidget);
    expect(veces(), 1);
    expect((FakeSupabase.sent['rpc/note_doubts'] as Map)['p_refs'], ['mal', 'bien']);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 si la duda no carga, la lista lo dice: no pasa por comprobada', (t) async {
    FakeSupabase.answers['rpc/site_novelties'] = [
      {'id': 'mal', 'happened_at': dijo, 'body': 'Nota mal', 'author_name': 'Beto'},
    ];
    FakeSupabase.failures['rpc/note_doubts'] = down;
    await show(t, const NoveltiesCard(siteId: 's1'), size: wide);
    expect(find.text('Nota mal'), findsNothing);
    expect(find.textContaining(notUpdated), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 bitácora y visitas de la ficha, y C19 la bitácora se pide por llegada', (t) async {
    Uri? pedida;
    FakeSupabase.answers['site_log'] = (Uri u) {
      pedida = u;
      return [
        for (final id in ['mal', 'bien'])
          {'id': id, 'category': 'novedad', 'body': 'Nota $id', 'happened_at': id == 'mal' ? dijo : iso(9, 30), 'offline': true, 'author_name': 'Beto'},
      ];
    };
    FakeSupabase.answers['access_entries'] = [
      for (final id in ['v-mal', 'v-bien'])
        {'id': id, 'kind': 'person', 'person_name': 'Visita $id', 'entered_at': dijo, 'exited_at': llego, 'entry_offline': true},
    ];
    FakeSupabase.answers['rpc/note_doubts'] = [duda('mal', 'log'), duda('v-mal', 'entry'), duda('v-mal', 'exit')];
    await show(t, const Scaffold(body: SiteDetailPage(siteId: 's1', asAdmin: true)), size: wide);
    await toca(t, 'Registros');
    expect(find.textContaining('última 9:30 AM'), findsOneWidget); // arriba va lo que llegó de último; "última" es la que pasó de último
    await toca(t, 'Bitácora');
    expect(find.text('Nota bien'), findsOneWidget);
    expect(find.text(dosHoras), findsOneWidget);
    expect(pedida!.queryParameters['order'], startsWith('created_at.desc'));
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(t);
    await toca(t, 'Visitas');
    expect(find.text('Entrada: $dosHoras\nSalida: $dosHoras'), findsOneWidget);
    expect(find.textContaining(dosHoras), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 historial de visitas', (t) async {
    FakeSupabase.answers['rpc/search_visits'] = [
      for (final id in ['mal', 'bien'])
        {'id': id, 'kind': 'person', 'person_name': 'Visita $id', 'site_name': 'Sitio Uno', 'entered_at': dijo, 'exited_at': null, 'entry_offline': true},
    ];
    (FakeSupabase.answers['rpc/search_visits'] as List).add(
        {'id': 'con-señal', 'kind': 'person', 'person_name': 'Visita con señal', 'site_name': 'Sitio Uno', 'entered_at': dijo, 'exited_at': null, 'entry_offline': false});
    FakeSupabase.answers['rpc/note_doubts'] = [duda('mal', 'entry')];
    await show(t, const VisitHistoryPage(companyId: 'c1'), size: wide);
    expect(find.text('Visita bien'), findsWidgets);
    expect(find.text('Entrada: $dosHoras'), findsOneWidget);
    expect((FakeSupabase.sent['rpc/note_doubts'] as Map)['p_refs'], ['mal', 'bien']);
    expect(veces(), 1);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 los puntos de una ronda', (t) async {
    FakeSupabase.answers['patrol_settings'] = [
      {'enabled': true, 'every_minutes': 120, 'window_minutes': 30, 'method': 'qr'},
    ];
    FakeSupabase.answers['patrol_rounds'] = [
      {'id': 'r1', 'due_at': dijo, 'expires_at': llego, 'status': 'missed', 'points_total': 2},
    ];
    // La lista de rondas cuenta los puntos que sí valieron (ninguno); el detalle trae también los que no.
    FakeSupabase.answers['patrol_scans'] = (Uri u) => [
      if (u.queryParameters.containsKey('or')) for (final id in ['mal', 'bien']) {'id': id, 'point_id': id, 'scanned_at': dijo, 'method': 'qr', 'round_id': null, 'offline': true},
    ];
    FakeSupabase.answers['rpc/note_doubts'] = [duda('mal', 'scan')];
    await show(t, const PatrolPage(siteId: 's1', siteName: 'S', asAdmin: true), size: wide);
    await t.tap(find.textContaining(' de 2').last);
    await settle(t);
    expect(find.textContaining('enviado sin señal'), findsNWidgets(2));
    expect(find.text(dosHoras), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17 fotos: la duda va con su anotación, y la de "no puedo dejar el puesto" con la solicitud', (t) async {
    FakeSupabase.answers['photo_tasks'] = [
      for (final (id, log) in [('f1', 'mal'), ('f2', 'bien'), ('f3', null)])
        {'id': id, 'log_id': log, 'point_id': 'p', 'kind': 'scheduled', 'status': log == null ? 'cannot_leave' : 'done', 'notify_at': dijo, 'expires_at': llego, 'done_at': dijo, 'offline': true},
    ];
    FakeSupabase.answers['rpc/note_doubts'] = [duda('mal', 'photo'), duda('f3', 'photo_cannot')];
    await show(t, const PhotoReportsPage(siteId: 's1', contacts: [], asAdmin: true), size: wide);
    expect(find.textContaining('enviada sin señal'), findsNWidgets(3));
    expect(find.text(dosHoras), findsNWidgets(2));
    expect(veces(), 1);
    await FakeSupabase.closeScreen(t);
  });
}
