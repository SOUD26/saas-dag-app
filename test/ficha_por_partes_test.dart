import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/sites/site_detail.dart';
import 'package:saas_dag_app/screens/sites/site_parts.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:saas_dag_app/util/saves.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';
import 'support/panel_server.dart';

// La ficha de un sitio pide solo lo que cambió (docs/disenos/el-panel-pide-solo-lo-que-cambio.md). Los pedidos se escriben aquí uno por
// uno: si la ficha pide uno de más o uno de menos, sale en rojo.

/// Los datos del sitio.
const _data = ['guard_sites', 'site_contacts', 'site_implements', 'site_posts', 'sites', 'sites'];

/// Su estado en el tablero, y el botón "Cubrir turno", que se vuelve a preguntar cuando ese estado llega.
const _board = ['rpc/site_cover_options', 'rpc/sites_attention', 'rpc/supervisor_overview'];
const _visits = ['access_entries', 'rpc/site_inside'];
const _whole = [..._data, ..._board, 'implement_types', 'rpc/site_alerts_off', 'site_log'];

List<String> _sorted(List<String> l) => [...l]..sort();

late PanelServer server;

/// La ficha sola, sin el panel detrás.
Future<void> openAlone(WidgetTester t, {bool asAdmin = true, Future<void> Function()? reload}) async {
  await show(t, Scaffold(body: SiteDetailPage(siteId: 's1', asAdmin: asAdmin, reload: reload)));
  await breathe(t);
}

Future<void> tap(WidgetTester t, String text) async {
  final f = find.text(text).last;
  await t.ensureVisible(f);
  await t.tap(f);
  await settle(t);
}

/// La ficha abierta desde el panel, con el formulario del sitio a la vista.
Future<void> openForm(WidgetTester t, {required String from}) async {
  await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
  await tap(t, 'Sitios');
  if (from != 'Sitios') await tap(t, from);
  await breathe(t);
  if (from == 'Sitios') {
    await tap(t, 'Sitio Uno');
  } else {
    unawaited(openSiteDetail(t.element(find.byType(Scaffold).first), siteId: 's1', asAdmin: true));
    await settle(t);
  }
  await tap(t, 'Configuración');
  await tap(t, 'Datos del sitio y asignar guardas');
}

Future<void> back(WidgetTester t) async {
  t.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
  await settle(t);
}

void main() {
  setUpAll(() async {
    await FakeSupabase.start(timed: true);
    await FakeSupabase.signIn();
  });
  setUp(() {
    server = PanelServer()..install();
    FakeSupabase.answers['rpc/save_site'] = 's1';
    FakeSupabase.saves['rpc/save_site'] = (b, _) {
      if (b == null) return; // la prueba manda el envío sin datos
      final data = b['p_payload'] as Map<String, dynamic>;
      server.sites.first.addAll({'name': data['name'], 'visitor_control': data['visitor_control']});
    };
  });
  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.saves.clear();
    FakeSupabase.raw.clear();
  });

  group('guardar la ficha', () {
    // Los pedidos del panel, sin los de la ficha: los mismos con cualquier pestaña, y con Sitios también el estado y el orden de su lista.
    for (final (tab, more) in [
      ('Panel', const <String>[]),
      ('Alertas', const <String>[]),
      ('Sitios', const ['rpc/sites_attention', 'rpc/supervisor_overview', 'sites']),
    ]) {
      testWidgets('C24 y C34, desde $tab: se ve el nombre nuevo, y salen los pedidos de la tabla: una recarga del panel y una de la ficha', (t) async {
        await openForm(t, from: tab);
        await t.enterText(find.byType(TextField).first, 'Sitio Renombrado');
        final asked = Asked();
        await tap(t, 'Guardar cambios');
        expect(asked.take(), _sorted([
          'rpc/save_site', ..._data, 'rpc/sites_attention', 'rpc/supervisor_overview',
          'rpc/post_states', 'alerts', 'clients', 'sites', 'guard_sites', 'supervisor_sites', ...more,
        ]));
        expect(find.text('Sitio Renombrado'), findsWidgets, reason: 'en la ficha');
        await back(t);
        if (tab != 'Sitios') await tap(t, 'Sitios');
        expect(find.text('Sitio Renombrado'), findsOneWidget, reason: 'en la lista');
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C25: enciende el control de visitas: aparecen quién está adentro y los ingresos', (t) async {
      FakeSupabase.answers['rpc/site_inside'] = [
        {'id': 'e1', 'kind': 'visitor', 'person_name': 'Visita Prueba', 'entered_at': DateTime.now().toUtc().toIso8601String()},
      ];
      await openForm(t, from: 'Panel');
      await tap(t, 'Control de visitas');
      final asked = Asked();
      await tap(t, 'Guardar cambios');
      expect(asked.take(), containsAll(_visits));
      await tap(t, 'Registros');
      expect(find.text('1 dentro'), findsOneWidget);
      await tap(t, 'Visitas');
      expect(find.textContaining('Visita Prueba'), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C28: falla el tablero: se ve lo guardado y dice que no se pudo actualizar', (t) async {
      await openForm(t, from: 'Panel');
      await t.enterText(find.byType(TextField).first, 'Sitio Renombrado');
      FakeSupabase.failures['rpc/supervisor_overview'] = {'message': 'se cayó', 'code': 'XX000'};
      await tap(t, 'Guardar cambios');
      expect(find.text('Sitio Renombrado'), findsWidgets);
      expect(find.textContaining('No se pudo actualizar. Lo que ve es de'), findsOneWidget);
      FakeSupabase.failures.clear();
      await t.tap(find.text('Reintentar').first);
      await settle(t);
      expect(find.textContaining('No se pudo actualizar.'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });

  // Los renglones de la tabla del diseño: qué se guarda → qué pide la ficha.
  final rows = {
    ['save_site', 'set_site_guards', 'set_guard_sites', 'set_site_supervisors', 'set_supervisor_sites']: [..._data, ..._board],
    ['mark_arrival', 'mark_late_seen', 'shift_clock_review', 'shift_cover', 'site_cover_open', 'shift_cover_arrive', 'alert_arrive', 'relief_decide',
      'duty_close_by_admin', 'note_apply']: [..._board, 'site_log'],
    ['approve_site', 'return_site', 'sites.active', 'save_site_survey', 'set_site_alert_timing', 'clear_entry_photos']: _whole,
  };

  test('los renglones de aquí son todos los de la ficha', () {
    expect([for (final l in rows.keys) ...l].toSet(), kSiteSaves.keys.toSet());
  });

  for (final MapEntry(key: names, value: asks) in rows.entries) {
    for (final name in names) {
      testWidgets('C26 y C27: $name: la ficha pide lo de su renglón, una vez, y cambian el estado y la bitácora', (t) async {
        List<Object> duty(String who) => [
              {'guard_id': 'g1', 'name': who, 'post': 'Garita', 'post_id': 'p1', 'since': '2026-01-01T12:00:00Z'},
            ];
        server.sites.first['on_duty'] = duty('Guarda Viejo');
        await openAlone(t);
        final asked = Asked();
        server.sites.first['on_duty'] = duty('Guarda Nuevo');
        FakeSupabase.answers['site_log'] = [
          {'id': 'b1', 'category': 'novedad', 'body': 'Recién anotado', 'happened_at': DateTime.now().toUtc().toIso8601String(), 'author_name': 'Persona'},
        ];
        final sent = name == 'sites.active' ? 'sites' : 'rpc/$name';
        FakeSupabase.saves.remove(sent); // el envío va sin datos
        FakeSupabase.answers.putIfAbsent(sent, () => <String, Object?>{});
        if (name == 'sites.active') {
          await supabase.from('sites').update({'active': true}).eq('id', 's1');
        } else {
          await supabase.rpc(name);
        }
        await settle(t);
        expect(asked.take(), _sorted([sent, ...asks]));
        expect(find.textContaining('Guarda Nuevo'), findsWidgets, reason: 'su estado');
        if (asks.contains('site_log')) {
          await tap(t, 'Registros');
          await tap(t, 'Bitácora');
          expect(find.textContaining('Recién anotado'), findsOneWidget);
        }
        await FakeSupabase.closeScreen(t);
      });
    }
  }

  testWidgets('C29: el supervisor o monitoreo guardan desde la ficha: su lista de atrás se recarga, una vez', (t) async {
    server.sites.first.addAll({'status': 'pending', 'active': false, 'proposed_by': FakeSupabase.uid});
    var list = 0;
    await openAlone(t, asAdmin: false, reload: () async => list++);
    await tap(t, 'Editar propuesta');
    await tap(t, 'Guardar cambios');
    expect(list, 1);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C31: la ficha quieta, con todas sus tarjetas cargadas: ningún aviso de guardado y ningún pedido', (t) async {
    final heard = <Set<String>>[];
    void hear(Set<String> n) => heard.add(n);
    Saves.listen(hear);
    addTearDown(() => Saves.unlisten(hear));
    await openAlone(t);
    for (final tab in ['Personal y puestos', 'Registros', 'Configuración', 'Hoy']) {
      await tap(t, tab);
      await breathe(t);
    }
    expect(heard.where((n) => sitePartsOfSaves(n).isNotEmpty), isEmpty);
    final asked = Asked();
    await t.pump(const Duration(seconds: 15));
    await settle(t);
    expect(asked.take(), isEmpty);
    await FakeSupabase.closeScreen(t);
  });
}
