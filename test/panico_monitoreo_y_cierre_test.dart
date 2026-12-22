import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';

/// Pánico #332 de Seguridad Guatemala (2026-12-22): monitoreo lo atendió, el administrador cerró el caso y la franja
/// "AYUDA EN CAMINO · MARCAR LLEGADA" siguió en la pantalla de monitoreo, que además nunca va al sitio.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Map<String, dynamic> panic({bool attended = false, bool arrived = false, bool closed = false}) {
    final now = DateTime.now().toUtc().toIso8601String();
    return {
      'id': 'p1',
      'site_id': 's',
      'sender_name': 'Guarda Uno',
      'happened_at': now,
      'created_at': now,
      'attended_at': attended ? now : null,
      'attended_by': attended ? FakeSupabase.uid : null,
      'help_arrived_at': arrived ? now : null,
      'closed_at': closed ? now : null,
      'escalated_at': now,
      'sites': {'name': 'Casa'},
    };
  }

  /// Lo que hay en la base; responde como ella: la consulta "sin atender" no trae los atendidos, ni la de abiertos los cerrados.
  void server(Map<String, dynamic> e) {
    FakeSupabase.answers['panic_events'] = (Uri u) {
      final q = u.queryParameters;
      for (final c in const ['attended_at', 'help_arrived_at', 'closed_at']) {
        if (q[c] == 'is.null' && e[c] != null) return <Object>[];
      }
      if (q['attended_by'] != null && q['attended_by'] != 'eq.${e['attended_by']}') return <Object>[];
      return [e];
    };
  }

  /// Deja contestar las consultas, que van una detrás de otra.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, AppRole role) async {
    t.view.physicalSize = const Size(360 * 2, 1400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final p = Profile(id: FakeSupabase.uid, role: role, fullName: 'Persona', active: true, companyId: 'c');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Text('Inicio')))),
    ));
    await settle(t);
  }

  /// La siguiente lectura del servidor (sondeo de 20 s).
  Future<void> nextRead(WidgetTester t) async {
    await t.pump(const Duration(seconds: 21));
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    FakeSupabase.answers.clear();
    unawaited(FakeSupabase.quiet()); // con el canal en vivo abierto termina con el reloj de la prueba
    await t.pump(const Duration(minutes: 2));
  }

  final arrivalWords = find.textContaining(RegExp('MARCAR LLEGADA|EN CAMINO|^LLEGUÉ AL SITIO'));

  testWidgets('monitoreo atiende a distancia (sin camino ni llegada) y al cerrarse el caso se quita todo', (t) async {
    server(panic());
    FakeSupabase.answers['rpc/attend_panic'] = true;
    await open(t, AppRole.monitoreo);
    server(panic(attended: true));
    await t.tap(find.text('ATENDIENDO'));
    await nextRead(t);
    expect(find.text('LO ATIENDE USTED'), findsOneWidget);
    expect(arrivalWords, findsNothing);
    await t.ensureVisible(find.text('OCULTAR'));
    await t.tap(find.text('OCULTAR'));
    await t.pump();
    expect(find.textContaining('LO ATIENDE USTED · VER'), findsOneWidget);
    expect(arrivalWords, findsNothing);

    server(panic(attended: true, closed: true)); // el administrador cerró el caso
    await nextRead(t);
    expect(find.textContaining('LO ATIENDE USTED'), findsNothing);
    expect(find.text('Inicio'), findsOneWidget);
    await finish(t);
  });

  testWidgets('monitoreo recarga la página: el pánico que atiende vuelve como pastilla, sin tapar la pantalla', (t) async {
    server(panic(attended: true));
    await open(t, AppRole.monitoreo);
    expect(find.textContaining('LO ATIENDE USTED · VER'), findsOneWidget);
    expect(find.text('LO ATIENDE USTED'), findsNothing);
    expect(arrivalWords, findsNothing);
    await finish(t);
  });

  testWidgets('el supervisor sí ve "marcar llegada", y también se le quita al cerrarse el caso', (t) async {
    server(panic());
    FakeSupabase.answers['rpc/attend_panic'] = true;
    await open(t, AppRole.supervisor);
    server(panic(attended: true));
    await t.tap(find.text('VOY EN CAMINO'));
    await nextRead(t);
    expect(find.text('LLEGUÉ AL SITIO'), findsOneWidget);
    await t.ensureVisible(find.text('OCULTAR'));
    await t.tap(find.text('OCULTAR'));
    await t.pump();
    expect(find.text('AYUDA EN CAMINO · MARCAR LLEGADA'), findsOneWidget);
    server(panic(attended: true, closed: true));
    await nextRead(t);
    expect(find.textContaining('MARCAR LLEGADA'), findsNothing);
    await finish(t);
  });
}
