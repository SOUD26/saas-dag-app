import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'fake_supabase.dart';

/// "Fallo = todo bien" (auditoría C8, H-41 a H-44): sin internet o con la base caída, ninguna tarjeta y ningún número
/// dice que todo está atendido. Cada pantalla se abre con el servidor fallando, con datos buenos que luego fallan, y se
/// recupera con Reintentar.
const down = {'code': '57014', 'message': 'canceling statement due to statement timeout'};
const notUpdated = 'No se pudo actualizar';

/// Lo que nunca puede leerse mientras la carga falla.
final allGood = RegExp(
    r'Todo atendido|[Tt]odo en orden|Todo revisado|Todo cerrado|Todo al día|^En orden$|Nada pendiente|Nada por atender|^Activo$');

const site = {
  'id': 's1', 'company_id': 'c1', 'name': 'Sitio Uno', 'status': 'approved', 'active': true, 'posts': 1,
  'mine': true, 'lat': 14.8, 'lng': -91.5, 'radius_m': 50, 'client_id': null, 'visitor_control': true, 'pending_alerts': 0, 'pending_red': 0,
  'on_duty': [
    {'post': 'Garita', 'guard_id': 'g1', 'name': 'Guarda Uno', 'phone': null, 'since': '2026-12-22T12:00:00Z'},
  ],
  'post_states': [
    {
      'post_id': 'p1', 'post': 'Garita', 'state': 'occupied', 'level': 'ok', 'since': null, 'red_at': null, 'no_shift': false, 'coming': null,
      'people': [
        {'guard_id': 'g1', 'name': 'Guarda Uno', 'since': '2026-12-22T12:00:00Z', 'cover': false, 'away': null},
      ],
    },
  ],
};

/// Un servidor sano y sin nada pendiente: aquí sí se dice "todo en orden".
Map<String, Object?> healthy() => {
      'alerts': [],
      'rpc/alert_engine_on': true,
      'rpc/supervisor_overview': [site],
      'rpc/post_states': [
        for (final p in site['post_states']! as List) {...p as Map, 'site_id': 's1', 'site': 'Sitio Uno'},
      ],
      'rpc/monitor_relief_state': {'state': 'ninguno', 'until': null},
      'rpc/sites_attention': [],
      'rpc/site_alerts_off': [],
      'rpc/site_inside': [],
      'rpc/relief_status': [],
      'rpc/document_alerts': [],
      'rpc/my_cover_active': [],
      'rpc/my_cover_pending': [],
      'rpc/novelty_counts': [],
      'rpc/monitor_status': {'on_duty': [], 'required': false, 'presence_minutes': 20},
      'rpc/supervisors_status': {
        'limit_minutes': 30,
        'supervisors': [
          {'id': 'u2', 'name': 'Supervisor Uno', 'sites': ['Sitio Uno'], 'on_duty_sites': 1, 'idle_minutes': 2, 'idle': false, 'unanswered': 0},
        ],
      },
      'sites': [site],
      'site_posts': [
        {'id': 'p1', 'name': 'Garita', 'guards_required': 1, 'days': [1, 2, 3, 4, 5, 6, 7]},
      ],
      'supervisor_sites': [
        {'supervisor_id': 'u2', 'site_id': 's1'},
      ],
      'profiles': (Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}'
          ? [{'company_id': 'c1', 'role': 'company_admin'}]
          : u.queryParameters['role'] == 'eq.guard'
              ? [{'id': 'g1', 'full_name': 'Guarda Uno', 'active': true, 'company_id': 'c1'}]
              : [{'id': 'u2', 'full_name': 'Supervisor Uno', 'role': 'supervisor', 'active': true, 'company_id': 'c1'}],
      'guard_sites': [
        {'guard_id': 'g1', 'site_id': 's1', 'post_id': 'p1', 'active': true},
      ],
    };

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 14; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    await t.pump(const Duration(milliseconds: 40));
  }
}

Future<void> show(WidgetTester t, Widget w, {Size size = const Size(360, 5000), bool page = true}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    builder: (c, child) =>
        MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
    home: page ? w : Scaffold(body: SingleChildScrollView(child: w)),
  ));
  await settle(t);
}

/// Se cae todo lo que la prueba sabe contestar.
void serverDown() => FakeSupabase.failures.addAll({for (final k in FakeSupabase.answers.keys) k: down});

/// El botón de la franja (el aviso de "notificaciones" tiene el suyo).
final retry = find.descendant(of: find.byType(StaleStrip), matching: find.text('Reintentar'));

List<String> texts(WidgetTester t) => [
      for (final w in t.widgetList<Text>(find.byType(Text))) w.data ?? w.textSpan?.toPlainText() ?? '',
    ];

void expectNoAllGood(WidgetTester t, String where) {
  expect(texts(t).where(allGood.hasMatch), isEmpty, reason: '$where: dice que todo está bien con la carga fallando');
  expect(find.textContaining(notUpdated), findsWidgets, reason: '$where: no dice que no se pudo actualizar');
  expect(retry, findsWidgets, reason: '$where: no deja reintentar');
}

Profile person(AppRole role) =>
    Profile(id: FakeSupabase.uid, role: role, fullName: 'Persona Prueba', active: true, companyId: 'c1', companyName: 'Empresa', companyCode: 'ABC');
