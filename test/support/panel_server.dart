import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_live.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;

import 'fake_supabase.dart';
import 'load_fail.dart';

/// Un servidor de mentira para el panel del administrador que **guarda** lo que se le envía y contesta con lo guardado
/// (docs/disenos/el-panel-pide-solo-lo-que-cambio.md): una empresa con un sitio, un guarda, un supervisor y un cliente.
class PanelServer {
  final DateTime _now = DateTime.now().toUtc();

  late final clients = <Map<String, Object?>>[
    {'id': 'cl1', 'company_id': 'c1', 'name': 'Cliente Uno', 'active': true},
  ];
  late final sites = <Map<String, Object?>>[
    {...site, 'client_id': 'cl1', 'region': 'Quetzaltenango', 'visitor_control': false, 'on_duty': <Object>[]},
  ];
  late final people = <Map<String, Object?>>[
    {'id': 'g1', 'company_id': 'c1', 'full_name': 'Guarda Uno', 'role': 'guard', 'active': true, 'username': 'g1', 'phone': '55550001', 'avatar_path': 'c1/g1.jpg'},
    {'id': 'u2', 'company_id': 'c1', 'full_name': 'Supervisor Uno', 'role': 'supervisor', 'active': true, 'email': 's@prueba.local'},
  ];
  final guardSites = <Map<String, Object?>>[
    {'guard_id': 'g1', 'site_id': 's1', 'post_id': 'p1', 'active': true},
  ];
  final supervisorSites = <Map<String, Object?>>[
    {'supervisor_id': 'u2', 'site_id': 's1'},
  ];
  final alerts = <Map<String, Object?>>[];
  final shifts = <Map<String, Object?>>[];
  final verifications = <Map<String, Object?>>[];
  final documents = <Map<String, Object?>>[];
  final repeats = <Map<String, Object?>>[];
  final grants = <Map<String, Object?>>[];

  Map<String, Object?> alert(String id, {String siteId = 's1', String title = 'Puesto sin guarda', String company = 'c1'}) => {
        'id': id, 'company_id': company, 'site_id': siteId, 'guard_id': 'g1', 'source': 'other', 'severity': 'red', 'title': title,
        'created_at': _now.toIso8601String(), 'reviewed_at': null, 'case_state': 'open', 'alert_motor_estado': 'nueva',
        'alert_card': {'group': 'actuar_ya', 'color': 'red', 'since': _now.toIso8601String()},
      };

  Map<String, Object?> shift(String id, {String guardId = 'g1', String siteId = 's1', String status = 'en_turno', bool arrived = true}) => {
        'shift_id': id, 'company_id': 'c1', 'site_id': siteId, 'guard_id': guardId, 'grace_minutes': 10, 'cancelled': false, 'flags': 0,
        'starts_at': _now.subtract(const Duration(hours: 1)).toIso8601String(), 'ends_at': _now.add(const Duration(hours: 7)).toIso8601String(),
        'arrived_at': arrived ? _now.subtract(const Duration(hours: 1)).toIso8601String() : null, 'status': status,
      };

  /// Lo que contestaría la base de sus puestos: con guarda donde alguien recibió, y ninguno si el sitio no está activo.
  static List<Map<String, dynamic>> _posts(Map<String, Object?> s) => s['active'] != true
      ? const []
      : Respuesta.estados(s['posts'] as int, [for (final g in s['on_duty']! as List) Map<String, dynamic>.from(g as Map)]);

  void install() {
    FakeSupabase.answers
      ..addAll(healthy())
      ..addAll({
        'clients': (Uri _) => clients,
        'sites': (Uri u) => [for (final s in sites) if ((u.queryParameters['id'] ?? 'eq.${s['id']}') == 'eq.${s['id']}') s],
        'profiles': _profiles,
        'guard_sites': (Uri _) => guardSites,
        'supervisor_sites': (Uri _) => supervisorSites,
        'alerts': (Uri _) => alerts,
        'shift_log': (Uri _) => shifts,
        'shift_verifications': (Uri _) => verifications,
        'user_permissions': (Uri _) => grants,
        'guard_repeat_reviews': (Uri _) => repeats,
        'permissions': [
          {'key': 'ver.reportes', 'label': 'Ver reportes', 'module': 'reportes', 'description': 'Los reportes', 'grantable_to': ['supervisor']},
        ],
        'rpc/document_alerts': (Uri _) => documents,
        'rpc/supervisor_overview': (Uri _) => [
              for (final s in sites) {...s, 'post_states': _posts(s), 'pending_alerts': alerts.where((a) => a['site_id'] == s['id']).length, 'pending_red': alerts.where((a) => a['site_id'] == s['id']).length},
            ],
        'rpc/post_states': (Uri _) => [
              for (final s in sites)
                for (final p in _posts(s)) {...p, 'site_id': s['id'], 'site': s['name']},
            ],
        'rpc/profile_gaps': <Object>[],
        'rpc/presence_justifications_list': <Object>[],
        'rpc/photo_overview': <Object>[],
        'rpc/site_supervisors': (Uri _) => [
              for (final x in supervisorSites)
                if (x['site_id'] == 's1') {'id': x['supervisor_id'], 'name': _name(x['supervisor_id'])},
            ],
        'rpc/client_options': (Uri _) => clients,
        'rpc/implement_types_list': <Object>[],
        'rpc/cover_arrival_minutes': 45,
        'rpc/guard_duty_for_admin': <Object>[],
      });
    FakeSupabase.saves.addAll({
      'rpc/set_site_guards': (b, _) {
        guardSites
          ..removeWhere((x) => x['site_id'] == b['p_site'])
          ..addAll([for (final i in b['p_items'] as List) {...i as Map<String, dynamic>, 'site_id': b['p_site'], 'active': true}]);
      },
      'rpc/set_guard_sites': (b, _) {
        guardSites
          ..removeWhere((x) => x['guard_id'] == b['p_guard'])
          ..addAll([for (final i in b['p_items'] as List) {...i as Map<String, dynamic>, 'guard_id': b['p_guard'], 'active': true}]);
      },
      'rpc/set_site_supervisors': (b, _) {
        supervisorSites
          ..removeWhere((x) => x['site_id'] == b['p_site'])
          ..addAll([for (final id in b['p_supervisor_ids'] as List) {'supervisor_id': id, 'site_id': b['p_site']}]);
      },
      'rpc/set_supervisor_sites': (b, _) {
        supervisorSites
          ..removeWhere((x) => x['supervisor_id'] == b['p_supervisor'])
          ..addAll([for (final id in b['p_site_ids'] as List) {'supervisor_id': b['p_supervisor'], 'site_id': id}]);
      },
      'profiles': (b, u) {
        final who = people.firstWhere((p) => u.queryParameters['id'] == 'eq.${p['id']}');
        who.addAll({...b as Map<String, dynamic>});
        // La base deja de contar los documentos de quien ya no trabaja.
        if (who['active'] == false) documents.removeWhere((x) => x['owner_id'] == who['id']);
      },
      'sites': (b, u) => sites.firstWhere((s) => u.queryParameters['id'] == 'eq.${s['id']}').addAll({...b as Map<String, dynamic>}),
      'rpc/approve_site': (b, _) => sites.firstWhere((s) => s['id'] == b['p_site']).addAll({'status': 'approved', 'active': true}),
      'shifts': (b, u) {
        final id = u.queryParameters['id'];
        if (id != null) {
          shifts.firstWhere((s) => id == 'eq.${s['shift_id']}').addAll({...b as Map<String, dynamic>, if (b['cancelled'] == true) 'status': 'cancelado'});
          return;
        }
        for (final r in b is List ? b : [b]) {
          shifts.add({...shift('t${shifts.length + 1}', arrived: false, status: 'programado'), ...r as Map<String, dynamic>});
        }
      },
      'user_permissions': (b, u) => b == null
          ? grants.clear()
          : grants.add({...b as Map<String, dynamic>}),
      'rpc/review_repeat_guard': (b, _) => repeats.add({
            'guard_id': b['p_guard'], 'note': b['p_note'], 'reviewed_at': DateTime.now().toUtc().toIso8601String(), 'reviewer': {'full_name': 'Persona Prueba'},
          }),
      'rpc/duty_close_by_admin': (_, __) {
        shifts.first.addAll({'status': 'cumplido'});
        sites.first['on_duty'] = <Object>[];
      },
    });
    FakeSupabase.answers['rpc/save_client'] = (Uri _) => 'cl${clients.length}';
    FakeSupabase.saves['rpc/save_client'] = (b, _) {
      if (b == null) return; // la prueba manda el envío sin datos
      final data = b['p_data'] as Map<String, dynamic>;
      clients.add({'id': 'cl${clients.length + 1}', 'company_id': 'c1', 'name': data['name'], 'active': true});
    };
    FakeSupabase.saves['/functions/v1/admin-users'] = (b, _) => people.add({
          'id': 'n1', 'company_id': 'c1', 'full_name': b['full_name'], 'role': b['role'], 'active': true, 'username': b['username'],
        });
    FakeSupabase.answers['/functions/v1/admin-users'] = {'user_id': 'n1', 'id': 'n1'};
    FakeSupabase.answers['rpc/save_staff_file'] = null;
  }

  String? _name(Object? id) => people.where((p) => p['id'] == id).firstOrNull?['full_name'] as String?;

  Object _profiles(Uri u) {
    final q = u.queryParameters;
    if (q['id'] == 'eq.${FakeSupabase.uid}') return [{'company_id': 'c1', 'role': 'company_admin'}];
    if (q['id'] case final id?) return people.where((p) => id == 'eq.${p['id']}').toList();
    if (q['role'] == 'eq.guard') return people.where((p) => p['role'] == 'guard').toList();
    return people;
  }
}

/// Lo que se pidió desde que empezó a contar: todo, menos lo que piden con su propio reloj otras piezas de la pantalla, que este
/// cambio no toca.
class Asked {
  Asked() : _from = FakeSupabase.asked.length;
  int _from;

  static const _own = {
    'rpc/alert_unread', // la cuenta de mensajes sin leer
    'rpc/my_cover_active', 'rpc/my_cover_off', 'rpc/my_cover_pending', // la franja de "está cubriendo"
    'rpc/supervisors_status', // la tarjeta de supervisores
    'rpc/phones_list', 'companies', // la de teléfonos
  };

  List<String> get all => FakeSupabase.asked.sublist(_from).where((p) => !_own.contains(p)).toList()..sort();

  /// Lo contado, y empieza de nuevo.
  List<String> take() {
    final l = all;
    _from = FakeSupabase.asked.length;
    return l;
  }
}

/// Llega un aviso en vivo.
Future<void> liveNotice(WidgetTester t) async {
  AlertLive.instance.tick.value++;
  await settle(t);
}

/// Pasa el respiro entre un aviso y otro.
Future<void> breathe(WidgetTester t) async {
  await t.pump(const Duration(seconds: 9));
  await settle(t);
}

/// Pasa un minuto entero: una vuelta.
Future<void> oneMinute(WidgetTester t) async {
  for (var i = 0; i < 3; i++) {
    await t.pump(const Duration(seconds: 20));
    await settle(t);
  }
}
