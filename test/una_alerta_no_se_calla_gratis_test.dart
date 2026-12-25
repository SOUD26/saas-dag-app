import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart' show showAlertSheet;
import 'package:saas_dag_app/screens/admin/escalation_card.dart';
import 'package:saas_dag_app/screens/admin/supervisor_file_page.dart';
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/screens/sites/call_confirm.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Una alerta no se calla gratis (24 dic): los dos tiempos del administrador y la llamada que confirma.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  Widget card() => Theme(
        data: buildTheme(),
        child: const Padding(
          padding: EdgeInsets.all(16),
          child: SingleChildScrollView(
            child: EscalationCard(companyId: 'c1', testCompany: {
              'alert_step_sup_minutes': 20,
              'alert_step_mon_minutes': 25,
              'supervisor_idle_minutes': 30,
              'cover_arrival_minutes': 45,
            }),
          ),
        ),
      );

  testWidgets('[C229] Tiempos de alerta: la pantalla dice el resultado y no se desborda (360 y 1280 px)', (tester) async {
    await checkLayout(tester, card, label: 'Tiempos de alerta', afterPump: (tester) async {
      await tester.pumpAndSettle();
      expect(find.text('Si nadie responde, a usted le suena a los 45 minutos.'), findsOneWidget);
      expect(find.text('Supervisor: 20 min'), findsOneWidget);
      expect(find.text('Monitoreo: 25 min'), findsOneWidget);
    });
  });

  testWidgets('Tiempos de alerta: cada botón abre su campo y un valor fuera de 5 a 60 no se guarda', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(body: card())));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('alert-step-mon')));
    await tester.pumpAndSettle();
    expect(find.text('Minutos de monitoreo'), findsOneWidget);
    expect(find.text('Minutos antes de pasar al administrador (5 a 60)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '61');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    // Sigue abierto y dice por qué: no se mandó nada.
    expect(find.text('Minutos de monitoreo'), findsOneWidget);
    expect(find.text('Escriba un número de 5 a 60.'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.text('Minutos de monitoreo'), findsNothing);
  });

  group('La llamada que confirma', () {
    final sinSenales = <String, dynamic>{
      'source': 'presence',
      'guard_id': 'g1',
      'site_id': 's1',
      'attend_state': null,
      'cover_state': null,
      'call_confirmed_at': null,
      'resolved_at': null,
      'case_state': 'open',
    };

    test('se ofrece en "Sin señales" de un guarda, sin nadie comprometido y una sola vez', () {
      expect(alertCanCallConfirm(sinSenales), isTrue);
      expect(alertCanCallConfirm({...sinSenales, 'call_confirmed_at': '2026-12-24T08:10:00Z', 'attend_state': 'tarde'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'attend_state': 'en_camino'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'cover_state': 'en_camino'}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'source': 'relief'}), isFalse, reason: 'un puesto vacío no se confirma por llamada');
      expect(alertCanCallConfirm({...sinSenales, 'guard_id': null}), isFalse);
      expect(alertCanCallConfirm({...sinSenales, 'case_state': 'closed'}), isFalse);
    });

    test('la fila dice quién llamó y que falta el teléfono; un "voy" normal no se confunde con la llamada', () {
      final llamada = {
        ...sinSenales,
        'attend_state': 'tomada',
        'attend_name': 'Sahir',
        'attend_eta': '2026-12-24T08:25:00Z',
        'attend_since': '2026-12-24T08:10:00Z',
        'call_confirmed_at': '2026-12-24T08:10:00Z',
      };
      expect(alertCallHold(llamada), isTrue);
      expect(attendSummary(llamada), startsWith('Confirmado por llamada: Sahir · falta el teléfono antes de '));
      final voy = {...llamada, 'attend_since': '2026-12-24T08:40:00Z'};
      expect(alertCallHold(voy), isFalse);
      expect(attendSummary(voy), startsWith('Tomada por Sahir'));
    });

    final sinInternet = {
      ...sinSenales,
      'title': 'Sin señales del guarda',
      'attend_state': 'tomada',
      'attend_name': 'Sahir',
      'attend_eta': '2026-12-24T09:10:00Z',
      'attend_since': '2026-12-24T08:10:00Z',
      'call_confirmed_at': '2026-12-24T08:10:00Z',
      'call_reason': 'sin_internet',
    };

    test('sin internet: la fila dice por qué se espera y hasta qué hora; vencida, que el teléfono no reportó', () {
      expect(attendSummary(sinInternet), startsWith('Sin internet, confirmado por llamada: Sahir · espera hasta las '));
      final vencida = {...sinInternet, 'attend_state': 'tarde'};
      expect(attendSummary(vencida), 'Volvió a rojo: Sahir lo confirmó por llamada y el teléfono sigue sin reportar');
      expect(alertCanCallConfirm(vencida), isFalse, reason: 'no se renueva');
      // Si después alguien dijo "voy" y no llegó, el que falló es él, no la llamada.
      expect(attendSummary({...vencida, 'attend_name': 'Ana', 'attend_since': '2026-12-24T09:20:00Z'}), 'Volvió a rojo: Ana no cumplió a tiempo');
    });

    test('el motivo solo se pregunta en "Sin señales"', () {
      expect(alertAsksCallReason(sinInternet), isTrue);
      expect(alertAsksCallReason({...sinInternet, 'title': 'Guarda fuera del puesto'}), isFalse);
      expect(alertAsksCallReason({...sinInternet, 'source': 'panic'}), isFalse);
    });

    testWidgets('[C267] el teléfono ya volvió: la tarjeta deja de decir que se espera; un "voy en camino" sigue a la vista', (tester) async {
      const volvio = {'alert_card': {'group': 'volvio_sola', 'color': 'gris'}};
      await tester.pumpWidget(MaterialApp(home: attendCard({...sinInternet, ...volvio})));
      expect(find.byType(Text), findsNothing);
      await tester.pumpWidget(MaterialApp(home: attendCard({...sinInternet, ...volvio, 'attend_state': 'en_camino', 'attend_since': '2026-12-24T09:20:00Z'})));
      expect(find.textContaining('Sahir va en camino'), findsOneWidget);
    });

    testWidgets('[C266] la hoja del administrador dice quién llamó, por qué se espera y hasta qué hora', (tester) async {
      tester.view.physicalSize = const Size(360, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final a = AAlert(id: 'a1', source: 'presence', severity: 'yellow', title: 'Sin señales del guarda', createdAt: DateTime.now(), attend: sinInternet);
      final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showAlertSheet(c, d, a, () async {}), child: const Text('abrir'))))));
      await tester.tap(find.text('abrir'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Sin internet, confirmado por llamada. Sahir habló con el guarda'), findsOneWidget);
      await FakeSupabase.closeScreen(tester);
    });

    testWidgets('las tarjetas de espera y de vencida se leen a 360 y 1280 px', (tester) async {
      await checkLayout(tester, () => Column(children: [attendCard(sinInternet), attendCard({...sinInternet, 'attend_state': 'tarde'})]),
          label: 'Sin internet', afterPump: (tester) async {
        expect(find.textContaining('Se espera a su teléfono hasta las '), findsOneWidget);
        expect(find.textContaining('está en el puesto sin internet, pero su teléfono sigue sin reportar'), findsOneWidget);
      });
    });

    Future<void> abrir(WidgetTester tester, void Function(CallAnswer?) onAnswer) async {
      await tester.pumpWidget(MaterialApp(
          theme: buildTheme(),
          home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () async => onAnswer(await askCallReason(c)), child: const Text('abrir'))))));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }

    testWidgets('[C268] la hoja: sin motivo no se confirma; sin internet exige comentario y manda el tiempo elegido', (tester) async {
      CallAnswer? r;
      await abrir(tester, (v) => r = v);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
      expect(find.text('Elija el motivo'), findsOneWidget);
      await tester.tap(find.byKey(const Key('call-no-data')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('60 min'));
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(find.text('Escriba qué le dijo y qué acordaron.'), findsOneWidget);
      expect(r, isNull);
      await tester.enterText(find.byKey(const Key('call-note')), 'Le recargo saldo');
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(r?.kind, 'call_no_data');
      expect(r?.note, 'Le recargo saldo');
      expect(r!.eta!.difference(DateTime.now()).inMinutes, inInclusiveRange(58, 60));
    });

    testWidgets('la hoja: otro motivo es la llamada de 15 minutos', (tester) async {
      CallAnswer? r;
      await abrir(tester, (v) => r = v);
      await tester.tap(find.byKey(const Key('call-other')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Se espera 15 minutos'), findsOneWidget);
      await tester.tap(find.text('Confirmar'));
      await tester.pumpAndSettle();
      expect(r, (kind: 'call_ok', note: null, eta: null));
    });

    testWidgets('la hoja con el motivo elegido se lee a 360 y 1280 px', (tester) async {
      await checkLayout(tester, () => Theme(data: buildTheme(), child: const CallReasonDialog()), label: 'Motivo de la llamada',
          afterPump: (tester) async {
        await tester.tap(find.byKey(const Key('call-no-data')));
        await tester.pump();
      });
    });
  });

  group('Los tableros no dan por atendido lo que solo se vio', () {
    Map<String, dynamic> fila(String kind, bool held) => {
          'id': 'a1', 'site_id': 's1', 'guard_id': null, 'source': 'other', 'severity': 'orange', 'title': 'Puerta forzada',
          'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 9)).toIso8601String(),
          'case_state': 'open', 'response_kind': kind, 'response_name': 'Supervisor Uno', 'alert_card': {'held': held},
        };

    testWidgets('[C291] con el interruptor apagado, la fila va donde dice el servidor y no según el último botón tocado', (tester) async {
      await checkLayout(tester, () => SiteAlertsCard(testRole: 'supervisor', testRows: [fila('ack', false)]), label: 'Vista sin tomar');
      expect(find.textContaining('Atendidas en 48 h'), findsNothing);
      // Alguien se comprometió y otro tocó "Entendido" después: sigue comprometida.
      await checkLayout(tester, () => SiteAlertsCard(key: const Key('con-compromiso'), testRole: 'supervisor', testRows: [fila('ack', true)]), label: 'Comprometida');
      expect(find.textContaining('Atendidas en 48 h'), findsOneWidget);
    });

    testWidgets('[C292] ficha del supervisor: separa quién respondió primero de lo que sigue sin atender (360 y 1280 px)', (tester) async {
      FakeSupabase.answers['rpc/supervisor_file'] = {
        'id': 'u2', 'name': 'Supervisor Uno', 'days': 30, 'sites': ['Sitio T'], 'on_duty_sites': 1, 'idle_limit': 30, 'total': 3,
        'last_activity_at': DateTime.now().toUtc().toIso8601String(), 'answered_by_him': 2, 'answered_by_others': 1, 'unanswered_now': 1,
        'escalated': 0, 'closed_by_him': 0, 'avg_response_min': 4, 'max_response_min': 7, 'escalated_list': [],
        'pending': [{'id': 'a1', 'title': 'Puerta forzada', 'site': 'Sitio T', 'minutes': 9, 'escalated': false}],
      };
      for (final size in const [Size(360, 1600), Size(1280, 1600)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: buildTheme(),
          builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
          home: SupervisorFilePage(key: ValueKey(size), supervisorId: 'u2'),
        ));
        for (var i = 0; i < 12; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(tester.takeException(), isNull);
        expect(find.text('Respondió primero'), findsOneWidget);
        expect(find.text('Los atendió él'), findsNothing);
        expect(find.textContaining('Un "Entendido" o un mensaje no bastan'), findsOneWidget);
        expect(find.text('Puerta forzada'), findsOneWidget);
        expect(narrowTexts(tester), isEmpty);
      }
      await FakeSupabase.closeScreen(tester);
    });
  });
}
