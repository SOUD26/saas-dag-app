import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/alerts/web_alarm.dart';
import 'package:saas_dag_app/alerts/web_alarm_banner.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_checklist.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/guard/pending_report_banner.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/notebook.dart';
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
    SharedPreferences.setMockInitialValues({});
    await openApp();
    final store = await GuardStore.open(FakeSupabase.uid);
    await store.setContext(Map<String, dynamic>.from(ctx));
    s = GuardSession(store, const Profile(id: FakeSupabase.uid, fullName: 'Guarda', role: AppRole.guard, active: true));
  }

  Future<Note> receive(String id) =>
      s.handover(label: 'Recepción', data: {'p_client_id': id, 'p_kind': 'reception', 'p_post_id': 'p1'}, postId: 'p1', reception: true);

  group('Recibir el puesto', () {
    test('el servidor confirma el turno y no sale "Su turno se recuperó del servidor"', () async {
      await open(context());
      FakeSupabase.answers
        ..clear()
        ..addAll({
          'rpc/post_checklist': [],
          'rpc/guard_context': context(duty: {'post_id': 'p1', 'since': DateTime.now().toUtc().toIso8601String()}),
        });
      serverDoor();
      await receive('r1');
      expect(s.pending, 0, reason: 'tiene que haberse enviado');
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
      serverDoor((_) => {'answer': 'por_revisar', 'reason': 'Este teléfono no registrado', 'told': true});
      await receive('r2');
      expect(s.store.book.answeredOf(FakeSupabase.uid).single.id, 'r2');
      expect(s.store.dutyPostId, isNull);
    });
  });

  // La regla de qué hora vale es del servidor (private.entry_at): el teléfono manda siempre con qué comprobarla.
  group('Recibir, entregar y cambiar de puesto sin señal', () {
    void phoneUp(int ms, {int boot = 7}) => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('saasdag/alarm'), (c) async => c.method == 'upClock' ? {'up_ms': ms, 'boot': boot} : null);
    for (final kind in ['handover', 'rotate']) {
      test('$kind manda cuánto pasó desde el toque, y no lo inventa si el teléfono se reinició', () async {
        for (final (boot, age) in [(7, 10800), (8, null)]) {
          await open(context());
          serverDoor((_) => const {'answer': 'otra_vez'});
          phoneUp(5000);
          final good = DateTime.utc(2026, 12, 22, 10);
          await s.store.setClockOffset(0, good);
          await s.note(id: 'h$boot', kind: kind, label: 'x', data: {'p_client_id': 'h$boot'});
          await NoteSender.instance.tryNow();
          final got = serverDoor();
          phoneUp(10800000 + 5000, boot: boot);
          await NoteSender.instance.tryNow();
          final sent = got.single;
          expect((sent['p_clock'] as Map)['age_s'], age);
          expect((sent['p_clock'] as Map)['good_at'], '2026-12-22T10:00:00.000Z');
        }
      });
    }
    testWidgets('"Entregar el puesto" anota el contador del teléfono al tocar', (t) async {
      await t.runAsync(() => open(context()));
      final got = serverDoor();
      phoneUp(5000);
      await t.pumpWidget(MaterialApp(home: GuardChecklistPage(session: s, post: const {'id': 'p1', 'name': 'Garita'}, kind: 'delivery')));
      await t.tap(find.text('Entregar el puesto'));
      for (var i = 0; i < 20; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect([for (final n in got) n['p_kind']], ['handover', 'evidence']);
      final sent = got.first;
      expect((sent['p_kind'], (sent['p_data'] as Map)['p_kind']), ('handover', 'delivery'));
      expect((sent['p_clock'] as Map)['age_s'], 0);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('Informes de pánico', () {
    test('salen todos los pendientes, menos el que ya está en la cola', () async {
      await open(context(reports: [
        for (final id in ['a', 'b', 'c']) {'panic_id': id, 'site_id': 's1', 'at': '2026-12-22T03:45:00Z'},
      ]));
      expect(s.pendingReports.map((r) => r['panic_id']), ['a', 'b', 'c']);
      serverDoor((_) => const {'answer': 'otra_vez'});
      await s.note(kind: 'incident', label: 'Informe', data: {'p_panic_id': 'b'});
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
