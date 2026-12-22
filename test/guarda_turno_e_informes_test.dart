import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/web_alarm.dart';
import 'package:saas_dag_app/alerts/web_alarm_banner.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/guard/pending_report_banner.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

void main() {
  late GuardSession s;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Map<String, Object?> context({Object? duty, List<Object?> reports = const []}) => {
        'sites': [
          {
            'site_id': 's1', 'name': 'Casa', 'posts': [
              {'id': 'p1', 'name': 'Garita'},
            ],
          },
        ],
        'duty': duty,
        'pending_reports': reports,
      };

  Future<void> open(Map<String, Object?> ctx) async {
    final store = await GuardStore.open('u${DateTime.now().microsecondsSinceEpoch}');
    await store.setContext(Map<String, dynamic>.from(ctx));
    s = GuardSession(store, const Profile(id: FakeSupabase.uid, fullName: 'Guarda', role: AppRole.guard, active: true));
  }

  GuardOp op(String id) => GuardOp(id: id, kind: 'handover', label: 'Recepción', at: DateTime.now(), params: {'p_kind': 'reception', 'p_post_id': 'p1'});

  group('Recibir el puesto', () {
    test('el servidor confirma el turno y no sale "Su turno se recuperó del servidor"', () async {
      await open(context());
      FakeSupabase.answers
        ..clear()
        ..addAll({
          'rpc/post_checklist': [],
          'rpc/guard_context': context(duty: {'post_id': 'p1', 'since': DateTime.now().toUtc().toIso8601String()}),
          'rpc/record_handover': [
            {'r_severity': null},
          ],
        });
      await s.handover(op('r1'), postId: 'p1', reception: true);
      expect(s.store.outbox, isEmpty, reason: 'tiene que haberse enviado');
      expect(s.store.dutyPostId, 'p1');
      expect(s.store.recoveredAt, isNull);
    });

    test('datos borrados de verdad: el turno que solo tiene el servidor sí se recupera y se avisa', () async {
      await open(context());
      FakeSupabase.answers
        ..clear()
        ..addAll({'rpc/post_checklist': [], 'rpc/guard_context': context(duty: {'post_id': 'p1', 'since': DateTime.now().toUtc().toIso8601String()})});
      await s.refresh();
      expect(s.store.dutyPostId, 'p1');
      expect(s.store.recoveredAt, isNotNull);
    });

    test('si el servidor no lo acepta, el teléfono no queda "en turno"', () async {
      await open(context());
      FakeSupabase.answers.clear();
      FakeSupabase.failures['rpc/record_handover'] = {'code': 'P0001', 'message': 'Este teléfono no registrado'};
      addTearDown(FakeSupabase.failures.clear);
      await s.handover(op('r2'), postId: 'p1', reception: true);
      expect([...s.store.held, ...s.store.rejected].map((o) => o.id), contains('r2'));
      expect(s.store.dutyPostId, isNull);
    });
  });

  group('Informes de pánico', () {
    test('salen todos los pendientes, menos el que ya está en la cola', () async {
      await open(context(reports: [
        for (final id in ['a', 'b', 'c']) {'panic_id': id, 'site_id': 's1', 'at': '2026-12-22T03:45:00Z'},
      ]));
      expect(s.pendingReports.map((r) => r['panic_id']), ['a', 'b', 'c']);
      await s.store.enqueue(GuardOp(id: 'i', kind: 'incident', label: 'Informe', at: DateTime.now(), params: {'p_panic_id': 'b'}));
      expect(s.pendingReports.map((r) => r['panic_id']), ['a', 'c']);
    });

    testWidgets('se ven juntos, cada uno con su hora, y abre el que se toca', (t) async {
      String? got;
      final reports = [
        {'panic_id': 'a', 'at': DateTime(2026, 12, 21, 21, 45).toUtc().toIso8601String()},
        {'panic_id': 'b', 'at': DateTime(2026, 12, 21, 20, 5).toUtc().toIso8601String()},
      ];
      await checkLayout(t, () => PendingReportBanner(reports: reports, onTap: (id) => got = id), label: 'Informes');
      expect(find.textContaining('Tiene 2 informes pendientes'), findsOneWidget);
      expect(find.textContaining('9:45 PM'), findsOneWidget);
      await t.tap(find.textContaining('8:05 PM'));
      expect(got, 'b');
    });
  });

  testWidgets('SIGO AQUÍ siempre se ve, también en una ventana baja', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    for (final size in const [Size(1280, 220), Size(360, 300), Size(1280, 800), Size(360, 800)]) {
      t.view.physicalSize = size;
      var ok = false;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: PresencePrompt(secondsLeft: 30, onConfirm: () => ok = true))));
      expect(t.takeException(), isNull, reason: '$size');
      final r = t.getRect(find.byType(FilledButton));
      expect(r.top >= 0 && r.bottom <= size.height && r.left >= 0 && r.right <= size.width, isTrue, reason: '$size: $r');
      await t.tap(find.text('SIGO AQUÍ'));
      expect(ok, isTrue, reason: '$size');
    }
  });

  testWidgets('Sin sonido: franja llena con el botón a la vista', (t) async {
    await checkLayout(t, () => const WebAlarmBanner(phones: [], testState: WebAlarmState(sound: false, notif: 'granted')), label: 'Sonido');
    expect(find.widgetWithText(FilledButton, 'Activar sonido'), findsOneWidget);
  });
}
