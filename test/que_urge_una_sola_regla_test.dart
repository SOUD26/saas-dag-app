import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/widgets/breathing.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Lo que urge y de qué puesto es lo dice el servidor (`alert_card`) y se ve igual en administrador, supervisor y monitoreo.
/// Fallas del 2026-12-22: un puesto ya cubierto seguía en "Urgente · actuar ya", y dos puestos solos eran dos filas iguales.
final _at = DateTime.now().subtract(const Duration(minutes: 5));

const _garita = {'group': 'actuar_ya', 'color': 'rojo', 'post': 'Garita principal'};
const _porton = {'group': 'actuar_ya', 'color': 'rojo', 'post': 'Portón'};
const _decidir = {'group': 'por_decidir', 'color': 'naranja', 'post': 'Portón'};

Map<String, dynamic> _row(String id, String motor, Map<String, dynamic> card, [Map<String, dynamic> more = const {}]) => {
      'id': id, 'site_id': 's1', 'guard_id': 'g1', 'source': 'relief', 'severity': 'red', 'title': 'Puesto sin guarda',
      'created_at': _at.toUtc().toIso8601String(), 'case_state': 'open', 'sites': {'name': 'Casa'},
      'alert_motor_estado': motor, 'alert_card': card, ...more,
    };

const _resuelto = {'review_pending': true, 'resolved_at': '2026-12-22T14:00:00Z', 'suggested_fault': 'off_site'};

AAlert _a(String id, String motor, Map<String, dynamic> card, {String state = 'open', String sev = 'red', bool review = false, String? cover}) =>
    AAlert(
      id: id, source: 'relief', severity: sev, title: 'Puesto sin guarda', createdAt: _at, siteId: 's1', caseState: state,
      motor: motor, card: AlertCard.parse(card), reviewPending: review, coverState: cover,
    );

void main() {
  setUpAll(FakeSupabase.start);

  Widget admin(List<AAlert> alerts, {String filter = 'pending'}) => AlertsView(
        d: AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: alerts),
        filter: filter,
        onFilter: (_) {},
        reload: () async {},
      );

  Future<void> pump(WidgetTester t, Widget w, {double width = 360}) async {
    t.view.physicalSize = Size(width, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SizedBox(height: 2000, child: w)))));
    await t.pump(const Duration(milliseconds: 100));
  }

  int breathing(WidgetTester t) => t.widgetList<BreathingSurface>(find.byType(BreathingSurface)).where((b) => b.active).length;

  testWidgets('Supervisor y monitoreo: dos puestos solos, cada fila dice cuál', (t) async {
    await checkLayout(t, () => SiteAlertsCard(testRows: [_row('a1', 'nueva', _garita), _row('a2', 'nueva', _porton)]), label: 'Dos puestos');
    expect(find.text('Puesto sin guarda · Garita principal'), findsOneWidget);
    expect(find.text('Puesto sin guarda · Portón'), findsOneWidget);
  });

  testWidgets('Supervisor y monitoreo: ya cubierto y por decidir no late en rojo', (t) async {
    await pump(t, SiteAlertsCard(testRows: [_row('a1', 'por_decidir', _decidir, _resuelto)]));
    expect(find.text('Por decidir falta (1)'), findsOneWidget);
    expect(find.byIcon(Icons.error_rounded), findsNothing);
    expect(breathing(t), 0);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Supervisor y monitoreo: sola y sin tomar sí late en rojo', (t) async {
    await pump(t, SiteAlertsCard(testRows: [_row('a1', 'nueva', _garita)]));
    expect(find.byIcon(Icons.error_rounded), findsOneWidget);
    expect(breathing(t), 1);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Administrador: por decidir no va en Urgente, ni abierta ni pasada a él', (t) async {
    await pump(t, admin([
      _a('a1', 'por_decidir', _decidir, review: true),
      _a('a2', 'en_sitio', const {'group': 'por_decidir', 'color': 'amarillo', 'post': 'Garita principal'},
          state: 'escalated', sev: 'yellow', review: true, cover: 'cubierto'),
    ]));
    expect(find.textContaining('Urgente · actuar ya'), findsNothing);
    expect(find.text('Por decidir falta (2)'), findsOneWidget);
    expect(find.text('Por revisar'), findsNWidgets(2));
    expect(find.text('Rojas (0)'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Administrador: dos puestos solos van en Urgente y cada fila dice cuál', (t) async {
    for (final width in [360.0, 1280.0]) {
      await pump(t, admin([_a('a1', 'nueva', _garita), _a('a2', 'nueva', _porton)]), width: width);
      expect(find.text('Urgente · actuar ya (2)'), findsOneWidget);
      expect(find.text('Puesto sin guarda · Garita principal'), findsOneWidget);
      expect(find.text('Puesto sin guarda · Portón'), findsOneWidget);
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Administrador: alguien va en camino = En curso, no "sin prisa"', (t) async {
    await pump(t, admin([_a('a1', 'tomada', const {'group': 'en_curso', 'color': 'amarillo'}, sev: 'yellow', cover: 'en_camino')]));
    expect(find.text('En curso (1)'), findsOneWidget);
    expect(find.textContaining('Cuando puedas'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  test('El servidor manda: cada grupo y color que puede contestar se entiende', () {
    for (final g in ['actuar_ya', 'hoy', 'por_decidir', 'en_curso', 'volvio_sola', 'cuando_se_pueda']) {
      expect(AlertCard.parse({'group': g}).serverGroup, isNotNull, reason: g);
    }
    for (final c in ['rojo', 'naranja', 'amarillo', 'gris', 'verde']) {
      expect(AlertCard.parse({'color': c}).serverLevel, isNotNull, reason: c);
    }
  });

  test('Motor apagado: la regla de siempre', () {
    const c = AlertCard();
    expect(c.level('red'), 'red');
    expect(c.group(severity: 'red', escalated: false), AlertGroup.actNow);
    expect(c.group(severity: 'yellow', escalated: true), AlertGroup.actNow);
    expect(c.group(severity: 'orange', escalated: false), AlertGroup.today);
    expect(c.group(severity: 'yellow', escalated: false), AlertGroup.whenPossible);
  });

  test('Las listas de alertas no vuelven a decidir la urgencia con el nivel guardado', () {
    for (final f in ['lib/screens/admin/alert_views.dart', 'lib/screens/sites/site_alerts_card.dart']) {
      final hits = RegExp(r"(a\.severity\b|\['severity'\]\s*==)").allMatches(File(f).readAsStringSync()).length;
      // Queda una sola en la tarjeta del supervisor: la regla de siempre con el motor apagado (`_whenPossible`).
      expect(hits, f.contains('site_alerts_card') ? 1 : 0, reason: '$f: use alert_card (shownSeverity, group)');
    }
  });
}
