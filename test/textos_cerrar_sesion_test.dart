import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/screens/supervisor/supervisor_home.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';

void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
  });

  Future<void> openSignOut(WidgetTester t, {required bool required}) async {
    FakeSupabase.answers['rpc/monitor_status'] = {'required': required, 'presence_minutes': 20, 'operators': 1, 'on_duty': []};
    FakeSupabase.answers['monitor_shifts'] = [
      {'id': 'm1', 'started_at': DateTime.now().toUtc().toIso8601String()}
    ];
    await show(t, MonitorHome(profile: person(AppRole.monitoreo)));
    await t.tap(find.byTooltip('Cerrar sesión'));
    await settle(t);
  }

  testWidgets('monitoreo: el aviso a la administración solo se promete si la empresa exige monitoreo', (t) async {
    await openSignOut(t, required: false);
    expect(find.textContaining('Terminar turno y salir'), findsWidgets);
    expect(find.textContaining('recibirá un aviso'), findsNothing);
    await t.tap(find.text('Seguir de turno'));
    await settle(t);
    expect(Supabase.instance.client.auth.currentSession, isNotNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('monitoreo: si no se pudo terminar el turno, la sesión sigue abierta y lo dice', (t) async {
    FakeSupabase.failures['rpc/monitor_end'] = down;
    await openSignOut(t, required: true);
    expect(find.textContaining('De las dos formas'), findsOneWidget);
    await t.tap(find.text('Terminar turno y salir'));
    await settle(t);
    expect(find.textContaining('su sesión sigue abierta'), findsOneWidget);
    expect(Supabase.instance.client.auth.currentSession, isNotNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('cancelar no cierra la sesión', (t) async {
    await show(t, SupervisorHome(profile: person(AppRole.supervisor)));
    await t.tap(find.text('Más'));
    await settle(t);
    await t.tap(find.text('Cerrar sesión'));
    await settle(t);
    expect(find.text('¿Cerrar sesión?'), findsOneWidget);
    await t.tap(find.text('Cancelar'));
    await settle(t);
    expect(Supabase.instance.client.auth.currentSession, isNotNull);
    await FakeSupabase.closeScreen(t);
  });

  test('sitio sin nadie en turno: siempre dice qué pasa y qué hacer según el caso', () {
    String line(String? status) => SiteLevels.emptyPost({'pending_red': 1, 'punctuality': {'status': status}});
    expect(line(null), contains('sin guarda'));
    expect(line('missing'), contains('llame a quien debía estar'));
    expect(line('covered_way'), allOf(contains('sin guarda'), contains('ya va en camino')));
    expect(line('covered'), contains('cubierto'));
    expect(SiteLevels.emptyPost({'sin_confirmar': true}), contains('No se pudo confirmar'));
  });

  test('"desde" lleva "las" hoy y el día si no es de hoy', () {
    final now = DateTime(2026, 12, 26, 9);
    expect(fmtSince(DateTime(2026, 12, 26, 1, 2), now: now), startsWith('desde las '));
    expect(fmtSince(DateTime(2026, 12, 24, 5, 4), now: now), startsWith('desde el 24/12 a las '));
  });
}
