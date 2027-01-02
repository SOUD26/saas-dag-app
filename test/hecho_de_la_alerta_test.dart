import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';

import 'support/fake_supabase.dart';
import 'support/hecho_de_la_alerta.dart';

/// Archivos de la app que leen el título de una alerta y cuántas veces. Todos lo muestran; ninguno decide con él
/// (docs/disenos/que-hecho-es-una-alerta.md). Los que no son de alertas están porque leen otro título con el mismo nombre.
const _leenElTitulo = <String, (int, String)>{
  'lib/alerts/alert_live.dart': (1, 'el aviso de mensaje nuevo'),
  'lib/alerts/web_alarm_web.dart': (1, 'el texto de la alarma de la web'),
  'lib/alerts/unread_banner.dart': (2, 'la franja de mensajes sin leer y la conversación que abre'),
  'lib/screens/admin/admin_data.dart': (1, 'lo guarda para las listas del administrador'),
  'lib/screens/admin/alert_views.dart': (5, 'las listas y la hoja del administrador; una vez para el filtro "Tipo de alerta"'),
  'lib/screens/admin/supervisor_file_page.dart': (2, 'las alertas de la ficha del supervisor'),
  'lib/screens/guard/guard_alert_chat.dart': (2, 'la conversación del guarda'),
  'lib/screens/guard/guard_faults_page.dart': (1, 'las faltas del guarda'),
  'lib/screens/guard/guard_home.dart': (1, 'la tarjeta del inicio del guarda'),
  'lib/screens/sites/alert_chat.dart': (1, 'el encabezado de la conversación'),
  'lib/screens/sites/alert_history.dart': (4, 'los expedientes; dos veces para el filtro "Tipo de alerta"'),
  'lib/screens/sites/photo_reports.dart': (1, 'el encabezado de la conversación que abre'),
  'lib/screens/sites/site_alerts_card.dart': (1, 'la lista del sitio, del supervisor y de monitoreo'),
  'lib/screens/sites/alert_timings_card.dart': (5, 'el nombre de cada tiempo por sitio, no el de una alerta'),
  'lib/screens/condo/resident_home.dart': (1, 'un aviso del condominio'),
  'lib/screens/condo/residents_page.dart': (1, 'un aviso del condominio'),
};

void main() {
  // C33, C34 y C35: qué botones salen con cada hecho, comparado con la app de antes (support/hecho_de_la_alerta.dart). Supervisor y
  // monitoreo van en su propio archivo para que corran a la vez.
  pruebasDelHecho('admin');

  test('C31: ningún archivo nuevo lee el título de una alerta, ni uno conocido lo lee una vez más', () {
    final leen = <String, int>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      // El módulo Condominios no lee alertas de Seguridad (lo cuida el chequeo candado-condominio).
      if (!f.path.endsWith('.dart') || f.path.startsWith('lib/condominio/')) continue;
      final s = f.readAsStringSync();
      final n = RegExp(r'''\[['"]title['"]\]''').allMatches(s).length +
          // La alerta ya convertida en objeto: se busca en los archivos que nombran su clase.
          (RegExp(r'\b(AAlert|UnreadChat)\b').hasMatch(s) && f.path != 'lib/screens/admin/admin_data.dart' && f.path != 'lib/alerts/alert_live.dart'
              ? RegExp(r'\b(a|u|x|related!?|alert|widget\.a)\.title\b').allMatches(s).length
              : 0);
      if (n > 0) leen[f.path] = n;
    }
    final de = {for (final e in _leenElTitulo.entries) e.key: e.value.$1};
    expect(leen, de,
        reason: 'El título es para mostrarlo. Qué pasó lo dice la base en alert_card (kind, needs_cover, phone_grant): decida con eso. '
            'Si solo lo muestra, agréguelo a la lista con su razón.');
  });

  group('C36: la fila llega sin el dato', () {
    Map<String, dynamic> puesto({required bool conDato, String? guarda}) => {
          'id': 'a1', 'site_id': 's1', 'post_id': 'p1', 'guard_id': guarda, 'source': 'relief', 'severity': 'red', 'title': 'Puesto sin guarda',
          'created_at': DateTime.now().toUtc().toIso8601String(), 'case_state': 'open', 'sites': {'name': 'Casa'},
          if (conDato) 'alert_card': {'kind': 'puesto_sin_guarda', 'needs_cover': true, 'phone_grant': false},
        };
    const ninguno = ['Voy a cubrir', 'Voy en camino', 'Llegué al sitio'];

    Future<void> espera(WidgetTester t) async {
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    void pantalla(WidgetTester t) {
      t.view.physicalSize = const Size(360, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      addTearDown(FakeSupabase.answers.clear);
      FakeSupabase.answers['profiles'] = [{'role': 'company_admin'}];
    }

    testWidgets('la hoja no ofrece ir ni cubrir, y no dice que se cierra sola', (t) async {
      pantalla(t);
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [{...puesto(conDato: false), 'alert_view_role': 'supervisor'}])))));
      await t.tap(find.text('Puesto sin guarda'));
      await espera(t);
      expect(find.text('Entendido, ya lo veo'), findsOneWidget, reason: 'la hoja sí se abre');
      for (final b in ninguno) {
        expect(find.text(b), findsNothing, reason: b);
      }
      expect(find.textContaining('se cierra sola'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('la hoja vuelve a pedir la alerta antes de abrirse, y ya con el dato ofrece cubrir', (t) async {
      pantalla(t);
      FakeSupabase.answers['alerts'] = [puesto(conDato: false)];
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard()))));
      await espera(t);
      FakeSupabase.answers['alerts'] = [puesto(conDato: true)];
      await t.tap(find.text('Puesto sin guarda'));
      await espera(t);
      expect(find.text('Voy a cubrir'), findsOneWidget);
      expect(find.text('Voy en camino'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('la conversación no ofrece ir ni cubrir', (t) async {
      pantalla(t);
      FakeSupabase.answers['alerts'] = [puesto(conDato: false, guarda: 'g1')];
      await t.pumpWidget(const MaterialApp(home: AlertChatPage(alertId: 'a1')));
      await espera(t);
      expect(find.text('Entendido'), findsOneWidget, reason: 'sí se puede responder');
      for (final b in ninguno) {
        expect(find.text(b), findsNothing, reason: b);
      }
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('la hoja del administrador no supone nada, y lo muestra cuando el expediente trae el dato', (t) async {
      pantalla(t);
      final a = AAlert(id: 'a1', source: 'relief', severity: 'red', title: 'Puesto sin guarda', createdAt: DateTime.now(), siteId: 's1');
      final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
      for (final conDato in [false, true]) {
        FakeSupabase.answers['alerts'] = [puesto(conDato: conDato)];
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(MaterialApp(
            home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showAlertSheet(c, d, a, () async {}), child: const Text('abrir'))))));
        await t.tap(find.text('abrir'));
        await espera(t);
        expect(find.byType(ReliefContacts), conDato ? findsOneWidget : findsNothing);
      }
      await FakeSupabase.closeScreen(t);
    });
  });
}
