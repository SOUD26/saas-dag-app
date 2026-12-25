import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';

/// La pantalla roja del supervisor con un SOS de un guarda que no está de turno (docs/alertas-y-panico.md, N5; revisión
/// del PR 225): si le toca lo dice el servidor (`public.panic_off_duty_mine`), no el rol de la cuenta. Y si esa
/// pregunta falla, se muestra de más y nunca de menos.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  final now = DateTime.now().toUtc().toIso8601String();
  final sinSitio = <String, dynamic>{
    'id': 'sos-ana',
    'site_id': null,
    'sites': null,
    'sender_id': 'ana',
    'sender_role': 'guard',
    'sender_name': 'Ana Pérez',
    'happened_at': now,
    'created_at': now,
    'attended_at': null,
    'closed_at': null,
    'supervisors_at': null,
    'escalated_at': null,
  };

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(360 * 2, 1400 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    FakeSupabase.answers['panic_events'] = (Uri u) {
      final q = u.queryParameters;
      // Solo la lista de pánicos sin atender; las demás consultas de la pantalla (los que atiende él) van vacías.
      return q['attended_at'] == 'is.null' && q['attended_by'] == null ? [sinSitio] : <Object>[];
    };
    final p = Profile(id: FakeSupabase.uid, role: AppRole.supervisor, fullName: 'Sahir', active: true, companyId: 'c');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Text('Inicio')))),
    ));
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    await FakeSupabase.closeScreen(t);
  }

  testWidgets('al supervisor que cubre monitoreo le sale la pantalla roja aunque no haya subido a los supervisores', (t) async {
    FakeSupabase.answers['rpc/panic_off_duty_mine'] = ['sos-ana'];
    await open(t);
    expect(find.text('PIDIÓ AYUDA'), findsOneWidget);
    expect(find.text('VOY EN CAMINO'), findsOneWidget);
    await finish(t);
  });

  testWidgets('al supervisor a quien todavía no le toca no le sale la pantalla roja', (t) async {
    FakeSupabase.answers['rpc/panic_off_duty_mine'] = <Object>[];
    await open(t);
    expect(find.text('PIDIÓ AYUDA'), findsNothing);
    expect(find.text('VOY EN CAMINO'), findsNothing);
    await finish(t);
  });

  testWidgets('si la pregunta al servidor falla, se le muestra: de más, nunca de menos', (t) async {
    FakeSupabase.failures['rpc/panic_off_duty_mine'] = {'code': 'XX000', 'message': 'sin respuesta', 'hint': ''};
    await open(t);
    expect(find.text('PIDIÓ AYUDA'), findsOneWidget);
    await finish(t);
  });
}
