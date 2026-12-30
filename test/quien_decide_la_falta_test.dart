import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart' show alertStatusPill;
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// C25 de docs/disenos/quien-decide-la-falta.md (regla base 36): la falta la decide solo la administración. Quién decide, si está por
/// decidir y qué reportó cada persona lo dice la base (`alert_card.fault`); aquí, qué ve y qué manda cada rol con eso.
final _at = DateTime.now().toUtc().subtract(const Duration(minutes: 40)).toIso8601String();

const _monitoreo = {'name': 'Monitoreo', 'at': '10:40 PM', 'fault': 'photo_missing', 'note': 'No contestó la foto'};
const _sahir = {'name': 'Sahir', 'at': '10:52 PM', 'fault': null, 'note': 'Estaba conmigo'};

/// Lo que contesta la base a cada rol: administración decide todo; los demás solo cierran lo que no tiene una falta de por medio.
Map<String, dynamic> _fault(String role, {String? looks, List<Map<String, dynamic>>? reports}) => {
      'decides': role == 'admin', 'clears': role == 'admin' || looks == null, 'pending': reports != null, 'looks': looks, 'reports': reports,
    };

Map<String, dynamic> _row(String role, Map<String, dynamic> fault, [Map<String, dynamic> more = const {}]) => {
      'id': 'a1', 'site_id': 's1', 'guard_id': 'g1', 'source': 'other', 'severity': 'orange', 'title': 'Solicitud de foto no atendida', 'created_at': _at,
      'case_state': 'open', 'case_no': 7, 'reopen_count': 0, 'escalated_auto': false, 'alert_admin_only': false, 'sites': {'name': 'Casa'},
      'alert_motor_estado': 'nueva', 'alert_view_role': role,
      'alert_card': {'group': fault['pending'] == true ? 'por_decidir' : 'hoy', 'color': 'naranja', 'fault': fault}, ...more,
    };

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, Map<String, dynamic> row, {Map<String, Object?> more = const {}, double width = 360}) async {
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll({'alerts': [row], 'rpc/case_close': null, ...more});
    t.view.physicalSize = Size(width, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')))));
    await settle(t);
    expect(narrowTexts(t), isEmpty);
    expect(t.takeException(), isNull);
  }

  Future<void> close(WidgetTester t) async {
    FakeSupabase.answers.clear();
    await FakeSupabase.closeScreen(t);
  }

  /// Elige, escribe la nota y guarda. Devuelve lo que se mandó.
  Future<Map> send(WidgetTester t, String choice, String button) async {
    await t.tap(find.text(choice));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Estaba dormido');
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, button));
    await settle(t);
    return FakeSupabase.sent['rpc/case_close'] as Map;
  }

  for (final role in ['supervisor', 'monitor']) {
    for (final width in [360.0, 1280.0]) {
      testWidgets('$role a ${width.toInt()} px, posible falta: se le pide que reporte lo que vio, no que decida', (t) async {
        await open(t, _row(role, _fault(role, looks: 'photo_missing')), width: width);
        expect(find.text('Posible falta: foto no tomada. Escriba lo que vio: la alerta deja de sonar y la administración decide.'), findsOneWidget);
        expect(find.text('Confirmar falta o justificar'), findsNothing);
        await t.tap(find.text('Reportar lo que vi'));
        await t.pumpAndSettle();
        expect(find.text('Usted cree que no fue falta. La administración decide.'), findsOneWidget);
        expect(find.text('La reporta usted y decide la administración.'), findsOneWidget);
        expect(find.textContaining('historial del guarda'), findsNothing);
        // Nada viene marcado: guardar sin elegir no reporta.
        await t.tap(find.widgetWithText(FilledButton, 'Guardar'));
        await t.pumpAndSettle();
        expect(find.text('Elija un resultado.'), findsOneWidget);
        expect(await send(t, 'Posible falta', 'Reportar'), {'p_alert_id': 'a1', 'p_outcome': 'fault', 'p_fault_type': 'photo_missing', 'p_note': 'Estaba dormido'});
        expect(find.text('Reportado. La alerta ya no suena y la administración decide si fue falta.'), findsOneWidget);
        await close(t);
      });
    }

    testWidgets('$role, sin posible falta: la cierra, y si pone falta solo la reporta', (t) async {
      await open(t, _row(role, _fault(role)));
      await t.tap(find.text('Cerrar el caso con resultado'));
      await t.pumpAndSettle();
      expect(find.text('Había una razón válida o fue una falsa alarma. Se cierra.'), findsOneWidget);
      expect(find.text('La reporta usted y decide la administración.'), findsOneWidget);
      expect((await send(t, 'Sin falta', 'Guardar'))['p_outcome'], 'justified');
      expect(find.text('Caso cerrado como justificado.'), findsOneWidget);
      await close(t);
    });

    testWidgets('$role vuelve a abrir una reportada: dice quién la reportó y quién decide, y lo suyo se suma', (t) async {
      await open(t, _row(role, _fault(role, looks: 'photo_missing', reports: [_monitoreo])));
      expect(find.text('Expediente #7 · Por revisar'), findsOneWidget);
      expect(find.text('Reportada por Monitoreo a las 10:40 PM. Falta que la administración decida.'), findsOneWidget);
      expect(find.textContaining('deja de sonar'), findsNothing); // ya no suena
      await t.tap(find.text('Reportar lo que vi'));
      await t.pumpAndSettle();
      expect((await send(t, 'Sin falta', 'Reportar'))['p_outcome'], 'justified');
      expect(find.text('Ya la había reportado Monitoreo a las 10:40 PM. Lo suyo se sumó al caso y la administración decide.'), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('administración, reportada por dos que no coinciden: ve a los dos con su nota y le toca decidir', (t) async {
    await open(t, _row('admin', _fault('admin', looks: 'photo_missing', reports: [_monitoreo, _sahir]), {'case_state': 'escalated', 'escalated_auto': true, 'escalated_at': _at}));
    expect(find.text('Expediente #7 · Por revisar'), findsOneWidget);
    expect(find.text('Monitoreo reportó a las 10:40 PM: posible falta, foto no tomada. "No contestó la foto"'), findsOneWidget);
    expect(find.text('Sahir reportó a las 10:52 PM: cree que no fue falta. "Estaba conmigo"'), findsOneWidget);
    expect(find.text('Falta que usted decida.'), findsOneWidget);
    await t.tap(find.text('Confirmar falta o justificar'));
    await t.pumpAndSettle();
    expect(find.text('Queda en el historial del guarda de turno.'), findsOneWidget);
    expect((await send(t, 'Falta del guarda', 'Guardar'))['p_fault_type'], 'photo_missing');
    expect(find.text('Falta registrada en el historial del guarda.'), findsOneWidget);
    await close(t);
  });

  testWidgets('sin guarda conocido y por decidir: el supervisor no puede ponerla como falta ni cerrarla, solo reportar', (t) async {
    await open(t, _row('supervisor', _fault('supervisor', looks: 'off_site', reports: const []), {'guard_id': null}));
    expect(find.text('Falta que la administración decida.'), findsOneWidget);
    await t.tap(find.text('Reportar lo que vi'));
    await t.pumpAndSettle();
    expect(find.text('No disponible: esta alerta no es de un guarda.'), findsOneWidget);
    await send(t, 'Sin falta', 'Reportar');
    expect(find.text('Caso cerrado como justificado.'), findsNothing);
    await close(t);
  });

  for (final (role, decides) in [('supervisor', false), ('admin', true)]) {
    testWidgets('falta ya decidida, $role: ${decides ? 'pone' : 'solo ve quién pone'} la consecuencia', (t) async {
      await open(t, _row(role, _fault(role), {'case_state': 'closed', 'case_outcome': 'fault', 'fault_type': 'late', 'closed_role': 'admin', 'closed_name': 'Josselyn', 'closed_at': _at}), width: 1280);
      expect(find.text('La consecuencia la decide la administración.'), decides ? findsNothing : findsOneWidget);
      expect(find.text('Registrar la consecuencia'), decides ? findsOneWidget : findsNothing);
      expect(find.text('Cambiar resultado'), decides ? findsOneWidget : findsNothing);
      await close(t);
    });
  }

  testWidgets('el registro del caso dice qué reportó cada quien', (t) async {
    await open(t, _row('admin', _fault('admin', looks: 'photo_missing', reports: [_monitoreo, _sahir])), more: {
      'alert_case_events': [
        {'kind': 'reported', 'actor_name': 'Sahir', 'actor_role': 'supervisor', 'fault_type': null, 'note': 'Estaba conmigo', 'created_at': _at},
        {'kind': 'reported', 'actor_name': 'Ana', 'actor_role': 'monitor', 'fault_type': 'photo_missing', 'note': 'No contestó', 'created_at': _at},
      ],
    });
    await t.tap(find.textContaining('Registro del caso'));
    await t.pumpAndSettle();
    expect(find.textContaining('Supervisor Sahir reportó: cree que no fue falta · "Estaba conmigo"'), findsOneWidget);
    expect(find.textContaining('Monitoreo Ana reportó: posible falta, foto no tomada · "No contestó"'), findsOneWidget);
    await close(t);
  });

  for (final motor in ['nueva', null]) {
    testWidgets('las listas: por decidir dice quién decide, también si ya había subido (motor ${motor ?? 'apagado'})', (t) async {
      final fault = _fault('supervisor', looks: 'photo_missing', reports: [_sahir]);
      final up = {'alert_motor_estado': motor, 'case_state': 'escalated', 'escalated_at': _at, 'escalated_auto': true};
      await checkLayout(t, () => SiteAlertsCard(includeEscalated: true, testRows: [_row('supervisor', fault, up)]), label: 'Lista del supervisor');
      expect(find.text('$kDecideTitle (1)'), findsOneWidget);
      expect(find.text('Ya no suena. La administración decide si fue falta.'), findsOneWidget);
      expect(find.textContaining('Por revisar: Foto no tomada'), findsOneWidget);
    });
  }

  testWidgets('la lista de la administración: "Decida si fue falta", sin decir que el guarda llegó', (t) async {
    final a = AAlert(id: 'a1', source: 'other', severity: 'orange', title: 'Solicitud de foto no atendida', createdAt: DateTime.parse(_at), siteId: 's1', motor: 'nueva',
        card: AlertCard.parse(_row('admin', _fault('admin', looks: 'photo_missing', reports: [_sahir]))['alert_card']));
    final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
    await checkLayout(t, () => SizedBox(height: 780, child: AlertsView(d: d, filter: 'pending', onFilter: (_) {}, reload: () async {}, refreshAll: () async {})), label: 'Panel', sizes: const [Size(1280, 800)]);
    expect(find.text('Ya no suena. Decida si fue falta o justifíquela.'), findsWidgets);
    expect(find.textContaining('El guarda ya llegó'), findsNothing);
  });

  testWidgets('la marca de la conversación: por decidir es "Por revisar"; mientras suena, no', (t) async {
    Future<void> pill(Map<String, dynamic> row) => t.pumpWidget(MaterialApp(home: Scaffold(body: alertStatusPill(row))));
    await pill(_row('supervisor', _fault('supervisor', looks: 'photo_missing', reports: [_sahir]), {'case_state': 'escalated'}));
    expect(find.text('Por revisar'), findsOneWidget);
    await pill(_row('supervisor', _fault('supervisor', looks: 'photo_missing')));
    expect(find.text('Sin atender'), findsOneWidget);
  });

  testWidgets('Expedientes: una reportada que ya había subido sale "Por revisar", no "nadie atendió"', (t) async {
    FakeSupabase.answers['rpc/case_files'] = [
      {'id': 'c1', 'case_no': 1, 'title': 'Solicitud de foto no atendida', 'created_at': _at, 'case_state': 'escalated', 'escalated_auto': true,
        'review_pending': true, 'suggested_fault': 'photo_missing'},
    ];
    await t.pumpWidget(const MaterialApp(home: AlertHistoryPage()));
    await settle(t);
    expect(find.text('Por revisar · Foto no tomada'), findsOneWidget);
    expect(find.textContaining('nadie atendió'), findsNothing);
    await close(t);
  });
}
