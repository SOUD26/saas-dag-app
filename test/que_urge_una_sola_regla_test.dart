import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/breathing.dart';

import 'support/fake_supabase.dart';
import 'support/quien_va.dart';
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

AAlert _a(String id, String motor, Map<String, dynamic> card, {String state = 'open', String sev = 'red', bool review = false, bool auto = false, String? cover}) =>
    AAlert(
      id: id, source: 'relief', severity: sev, title: 'Puesto sin guarda', createdAt: _at, siteId: 's1', caseState: state,
      motor: motor, card: AlertCard.parse({...card, if (cover != null) ...tarjetaDeQuienVa(cover)}), reviewPending: review, escalatedAuto: auto,
      attendState: cover == 'cubierto' ? 'cumplido' : null, attendName: cover == null ? null : 'Persona A',
    );

void main() {
  setUpAll(FakeSupabase.start);

  Widget admin(List<AAlert> alerts, {String filter = 'pending'}) => AlertsView(
        d: AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: alerts),
        filter: filter,
        onFilter: (_) {},
        reload: () async {}, refreshAll: () async {},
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
      _a('a2', 'en_sitio', const {'group': 'por_decidir', 'color': 'naranja', 'post': 'Garita principal'},
          state: 'escalated', sev: 'yellow', review: true, cover: 'cubierto'),
    ]));
    expect(find.textContaining('Urgente · actuar ya'), findsNothing);
    expect(find.text('Por decidir falta (2)'), findsOneWidget);
    expect(find.text('Por decidir'), findsNWidgets(2));
    expect(find.text('2'), findsOneWidget); // las dos suman a su número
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
    await pump(t, admin([_a('a1', 'tomada', const {'group': 'en_curso', 'color': 'amarillo'}, sev: 'yellow', cover: 'va')]));
    expect(find.text('En curso (1)'), findsOneWidget);
    expect(find.textContaining('Cuando puedas'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  // F1 y F4 de la revisión: fila y ficha dicen lo mismo que el grupo, y las dos dicen el puesto.
  const grupos = {
    'actuar_ya': ('Urgente · actuar ya (1)', 'rojo', true),
    'por_decidir': ('Por decidir falta (1)', 'naranja', false),
    'en_curso': ('En curso (1)', 'amarillo', false),
    'volvio_sola': ('Volvió sola · falta la respuesta del guarda (1)', 'gris', false),
  };
  for (final e in grupos.entries) {
    testWidgets('Administrador, pasada a él y grupo ${e.key}: fila y ficha no se contradicen', (t) async {
      final (head, color, urge) = e.value;
      final card = {'group': e.key, 'color': color, 'post': 'Portón'};
      FakeSupabase.answers['alerts'] = [_row('a1', 'x', card, {'case_state': 'escalated', 'escalated_auto': true, 'reopen_count': 0})];
      await pump(t, admin([_a('a1', 'x', card, state: 'escalated', sev: urge ? 'red' : 'yellow', auto: true)]));
      expect(find.text(head), findsOneWidget);
      expect(find.text('Sin responder'), urge ? findsOneWidget : findsNothing);
      await t.tap(find.text('Puesto sin guarda · Portón'));
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Urgente'), urge ? findsOneWidget : findsNothing);
      expect(find.text('Te la pasaron: actuar ya.'), urge ? findsOneWidget : findsNothing);
      expect(find.text('Puesto sin guarda · Portón'), findsNWidgets(2)); // la fila y el título de la ficha
      FakeSupabase.answers.clear();
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('Ficha abierta: si el supervisor sale en camino, deja de decir Urgente sin cerrarla', (t) async {
    const antes = {'group': 'actuar_ya', 'color': 'rojo', 'post': 'Portón'};
    const ahora = {'group': 'en_curso', 'color': 'amarillo', 'post': 'Portón'};
    FakeSupabase.answers['alerts'] = [_row('a1', 'tomada', ahora, {'case_state': 'escalated', 'reopen_count': 0})];
    await pump(t, admin([_a('a1', 'nueva', antes, state: 'escalated')]));
    await t.tap(find.text('Puesto sin guarda · Portón'));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Urgente'), findsNothing);
    expect(find.text('En curso'), findsOneWidget);
    FakeSupabase.answers.clear();
    await FakeSupabase.closeScreen(t);
  });

  // F2 de la revisión: una amarilla que le pasan al administrador.
  const pasada = {'group': 'actuar_ya', 'color': 'rojo'};
  Map<String, dynamic> amarilla() => _row('a1', 'cuando_se_pueda', pasada, {'severity': 'yellow', 'case_state': 'escalated', 'source': 'other'});

  testWidgets('Amarilla pasada al administrador: urgente en Alertas, por atender en la ficha del sitio, y suma', (t) async {
    final a = _a('a1', 'cuando_se_pueda', pasada, state: 'escalated', sev: 'yellow');
    expect(a.counts, isTrue);
    await pump(t, admin([a]));
    expect(find.text('Urgente · actuar ya (1)'), findsOneWidget);
    await pump(t, SiteAlertsCard(key: UniqueKey(), testRows: [amarilla()], includeEscalated: true));
    expect(find.text('1 por atender'), findsOneWidget);
    expect(find.textContaining('Todo atendido'), findsNothing);
    expect(find.textContaining('Para revisar cuando pueda'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Amarilla pasada al administrador: al supervisor le sale una sola vez', (t) async {
    await pump(t, SiteAlertsCard(testRows: [amarilla()]));
    expect(find.text('En manos del administrador (1)'), findsOneWidget);
    expect(find.textContaining('Para revisar cuando pueda'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  // F5 y F6: lo que ya subió al administrador se ve en rojo para supervisor y monitoreo solo si la alarma les sigue sonando
  // (`rings`, que el servidor contesta con la misma función que la hace sonar). Nunca suma a "por atender".
  const subidas = {
    'roja sin atender': ('red', {'group': 'actuar_ya', 'color': 'rojo', 'rings': true}, true),
    'roja que ya no suena': ('red', {'group': 'actuar_ya', 'color': 'rojo', 'rings': false}, false),
    'roja con alguien en camino': ('red', {'group': 'en_curso', 'color': 'amarillo', 'rings': false}, false),
    'roja por decidir': ('red', {'group': 'por_decidir', 'color': 'naranja', 'rings': false}, false),
    'naranja': ('orange', {'group': 'actuar_ya', 'color': 'rojo', 'rings': false}, false),
    'amarilla': ('yellow', {'group': 'actuar_ya', 'color': 'rojo', 'rings': false}, false),
  };
  for (final e in subidas.entries) {
    testWidgets('Pasada al administrador, ${e.key}: supervisor y monitoreo la ven ${e.value.$3 ? 'roja' : 'gris'}', (t) async {
      final (sev, card, suena) = e.value;
      for (final source in ['relief', 'other']) {
        final row = _row('a1', 'x', card, {'severity': sev, 'case_state': 'escalated', 'source': source});
        for (final siteId in [null, 's1']) { // la lista de todos los sitios y la ficha de uno
          await pump(t, SiteAlertsCard(key: UniqueKey(), siteId: siteId, testRows: [row]));
          expect(find.text('En manos del administrador (1)'), suena ? findsNothing : findsOneWidget);
          expect(find.text('Sin atender, también la tiene el administrador (1)'), suena ? findsOneWidget : findsNothing);
          expect(find.byIcon(Icons.error_rounded), suena ? findsOneWidget : findsNothing);
          expect(breathing(t), suena ? 1 : 0);
          final rojos = t.widgetList<Icon>(find.byType(Icon)).where((i) => i.color == AppColors.danger);
          expect(rojos, suena ? isNotEmpty : isEmpty);
          expect(find.textContaining(RegExp(r'^\d+ por atender')), findsNothing); // no suma
          expect(find.textContaining('Todo atendido'), findsNothing);
        }
        if (card['group'] == 'actuar_ya') {
          await pump(t, SiteAlertsCard(key: UniqueKey(), siteId: 's1', testRows: [row], includeEscalated: true));
          expect(find.text('1 por atender'), findsOneWidget);
          expect(find.byIcon(Icons.error_rounded), findsOneWidget);
          expect(breathing(t), 1);
        }
      }
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('La roja que sigue sonando se lee completa a 360 y 1280 px', (t) async {
    await checkLayout(t, () => SiteAlertsCard(testRows: [_row('a1', 'nueva', {..._porton, 'rings': true}, {'case_state': 'escalated'})]), label: 'Sigue sonando');
    expect(find.text('Puesto sin guarda · Portón'), findsOneWidget);
  });

  testWidgets('Pasada al administrador, motor apagado: el color de siempre', (t) async {
    await pump(t, SiteAlertsCard(testRows: [_row('a1', 'x', const {'post': 'Portón'}, {'case_state': 'escalated', 'alert_motor_estado': null})]));
    expect(find.byIcon(Icons.error_rounded), findsOneWidget);
    expect(breathing(t), 1);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Conversación abierta desde un aviso: el título dice el puesto', (t) async {
    FakeSupabase.answers['alerts'] = [_row('a1', 'nueva', _porton)];
    await t.pumpWidget(const MaterialApp(home: AlertChatPage(alertId: 'a1')));
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Puesto sin guarda · Portón'), findsOneWidget);
    FakeSupabase.answers.clear();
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

  test('Las pantallas de alertas no vuelven a decidir la urgencia: ni con el nivel guardado ni con el estado del motor', () {
    int hits(String f, String re) => RegExp(re).allMatches(File(f).readAsStringSync()).length;
    const lista = 'lib/screens/admin/alert_views.dart', tarjeta = 'lib/screens/sites/site_alerts_card.dart';
    // 'tomada' y 'en_sitio' también son valores de attend_state (qué botones se ofrecen): no se vigilan.
    const estados = r"'(nueva|tomada_vencida|por_decidir|volvio_sola|cuando_se_pueda)'";
    // Solo para dárselo a AlertCard, que lo usa con el motor apagado.
    expect(hits(lista, r'a\.severity\b'), hits(lista, r'(level\(|severity: )a\.severity\b'), reason: lista);
    // Una sola en la tarjeta: la regla de siempre con el motor apagado (`_partOff`).
    expect(hits(tarjeta, r"\['severity'\]\s*=="), 1, reason: tarjeta);
    for (final f in [lista, tarjeta, 'lib/screens/admin/admin_data.dart']) {
      expect(hits(f, estados), 0, reason: '$f: use el grupo (AlertCard)');
    }
  });
}
