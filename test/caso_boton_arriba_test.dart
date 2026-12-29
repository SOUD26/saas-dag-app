import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/screens/sites/close_duty.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Lo que se vio en las pruebas 6 y 7: el botón del caso quedaba al final, la nota salía con dos puntos, y la alerta no decía desde
/// cuándo ni por qué no sonaba.
const _quiet = 'No suena: a esta hora el puesto no pide guarda.';

/// La amarilla nació a las 6:39 y se volvió esta roja a las 10:06.
final _born = _today(6, 39), _since = _today(10, 6);
DateTime _today(int h, int m) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day, h, m);
}

String _iso(DateTime d) => d.toUtc().toIso8601String();

Map<String, dynamic> _card({bool off = true}) =>
    {'group': 'actuar_ya', 'color': 'rojo', 'kind': 'puesto_sin_guarda', 'since': _iso(_since), 'off_hours': off};

Map<String, dynamic> _row([Map<String, dynamic> more = const {}]) => {
      'id': 'a1', 'site_id': 's1', 'source': 'relief', 'severity': 'red', 'title': 'Puesto sin guarda',
      'detail': 'Garita se quedó sin guarda a las 10:06.', 'created_at': _iso(_born), 'case_state': 'open', 'case_no': 12, 'reopen_count': 0,
      'sites': {'name': 'Casa'}, 'alert_motor_estado': 'nueva', 'alert_view_role': 'admin', 'alert_card': _card(), ...more,
    };

void main() {
  final phone = <String>[];

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    phone.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (c) async {
      phone.add('${c.method} ${c.arguments}');
      return true;
    });
  });

  Future<void> open(WidgetTester t, Widget screen, Map<String, dynamic> row, {List<Map<String, dynamic>> rings = const []}) async {
    FakeSupabase.answers
      ..clear()
      ..addAll({
        'alerts': [row],
        'rpc/alert_rings': rings,
        'alert_case_events': [
          {'kind': 'auto_escalated', 'actor_role': 'system', 'created_at': _iso(_since)},
        ],
      });
    t.view.physicalSize = const Size(360, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: screen));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> close(WidgetTester t) async {
    FakeSupabase.answers.clear();
    await FakeSupabase.closeScreen(t);
  }

  Widget panel() => Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1')));
  double top(WidgetTester t, String text) => t.getTopLeft(find.textContaining(text)).dy;

  testWidgets('C16 y C17: el botón va antes que "A quién se avisó", que sale cerrada y dice en rojo a cuántos no les llegó', (t) async {
    await open(t, panel(), _row({'guard_id': 'g1', 'review_pending': true, 'suggested_fault': 'off_site'}), rings: [
      {'at': _iso(_since), 'ring': 0, 'name': 'Josselyn', 'role': 'company_admin', 'state': 'nowhere', 'phone': false, 'web': false},
    ]);
    expect(top(t, 'Confirmar falta o justificar'), lessThan(top(t, 'A quién se avisó')));
    expect(top(t, 'A quién se avisó'), lessThan(top(t, 'Registro del caso')));
    expect(find.textContaining('Primer aviso'), findsNothing);
    final title = t.widget<Text>(find.textContaining('A quién se avisó · sonó 1 vez · 1 sin recibir'));
    expect(title.style?.color, AppColors.danger);

    FakeSupabase.answers['rpc/case_fault_person'] = {'guard_id': 'g1', 'name': 'Beto', 'fault': 'off_site', 'why': 'Posible falta de Beto: fuera del sitio. Usted decide.'};
    await t.tap(find.text('Confirmar falta o justificar'));
    await t.pumpAndSettle();
    expect(find.text('Posible falta de Beto: fuera del sitio. Usted decide.'), findsWidgets);
    await t.tap(find.text('Cancelar'));
    await t.pumpAndSettle();
    await close(t);
  });

  for (final (note, shown) in [
    ('No es falta.', 'Este caso está cerrado por Josselyn: No es falta. Un caso cerrado'),
    ('No es falta', 'Este caso está cerrado por Josselyn: No es falta. Un caso cerrado'),
    ('¿Quién lo cerró?', 'Este caso está cerrado por Josselyn: ¿Quién lo cerró? Un caso cerrado'),
    ('', 'Este caso está cerrado por Josselyn. Un caso cerrado'),
  ]) {
    testWidgets('C19: la nota "$note" se lee con un solo punto', (t) async {
      await open(t, const AlertChatPage(alertId: 'a1'),
          _row({'case_state': 'closed', 'resolved_at': _iso(_since), 'resolved_name': 'Josselyn', 'case_note': note}));
      expect(find.textContaining(shown), findsOneWidget);
      await close(t);
    });
  }

  testWidgets('C25: la fila dice desde cuándo y por qué no suena; si suena, no lo dice', (t) async {
    await checkLayout(t, () => SiteAlertsCard(key: const ValueKey('no suena'), testRows: [_row()]), label: 'Lista del supervisor');
    expect(find.textContaining('Alerta desde hoy ${_time(_since)}'), findsOneWidget);
    expect(find.text(_quiet), findsOneWidget);
    await checkLayout(t, () => SiteAlertsCard(key: const ValueKey('suena'), testRows: [_row({'alert_card': _card(off: false)})]), label: 'Lista, suena');
    expect(find.text(_quiet), findsNothing);
  });

  testWidgets('C25: el caso dice desde cuándo y por qué no suena, y abrirlo calla su aviso en este teléfono', (t) async {
    await open(t, const AlertChatPage(alertId: 'a1'), _row());
    expect(find.text('Alerta desde hoy ${_time(_since)}'), findsOneWidget);
    expect(find.text(_quiet), findsOneWidget);
    expect(phone, contains('alertSeen {id: a1}'));
    await close(t);
  });

  testWidgets('C25: la lista y la tarjeta del administrador dicen lo mismo', (t) async {
    final a = AAlert(
        id: 'a1', source: 'relief', severity: 'red', title: 'Puesto sin guarda', createdAt: _born.toUtc(), siteId: 's1', motor: 'nueva',
        card: AlertCard.parse(_card()));
    final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
    await checkLayout(t, () => AlertTile(d: d, a: a, reload: () async {}), label: 'Fila del panel');
    expect(find.textContaining('Alerta desde hoy ${_time(_since)}'), findsOneWidget);
    expect(find.text(_quiet), findsOneWidget);
    expect(a.since, _since);

    await open(t, Scaffold(body: SizedBox(height: 1900, child: AlertsView(d: d, filter: 'pending', onFilter: (_) {}, reload: () async {}, refreshAll: () async {}))), _row());
    expect(find.text(_quiet), findsOneWidget);
    await close(t);
  });

  test('C25: sin la hora del servidor se muestra cuándo nació', () {
    expect(const AlertCard().sinceText(_born.toUtc()), 'Alerta desde hoy ${_time(_born)}');
    expect(const AlertCard().quiet, isNull);
  });

  testWidgets('C27: cerrar turno dice que sale la roja y qué pasa si a esa hora no se pide guarda', (t) async {
    final p = DutyClosePreview(receptionId: 'r1', post: 'Garita', since: _born, alone: true);
    await checkLayout(t, () => SizedBox(height: 780, child: CloseDutyDialog(guardName: 'Ana', preview: p)), label: 'Cerrar turno');
    expect(find.textContaining('sale la alerta roja «Puesto sin guarda» en el acto. Si a esta hora el puesto no pide guarda, queda a la vista sin sonar.'),
        findsOneWidget);
  });
}

String _time(DateTime d) => '${d.hour}:${d.minute.toString().padLeft(2, '0')} AM';
