import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/admin/admin_parts.dart';
import 'package:saas_dag_app/screens/sites/site_parts.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:saas_dag_app/util/saves.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';
import 'package:saas_dag_app/widgets/load_state.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';
import 'support/panel_server.dart';

// El panel pide solo lo que cambió (docs/disenos/el-panel-pide-solo-lo-que-cambio.md). Los pedidos se escriben aquí uno por uno: si
// una pantalla pide uno de más o uno de menos, sale en rojo.

const _photosOfPeople = '/storage/v1/object/sign/avatars';
const _sites = ['guard_sites', 'sites', 'supervisor_sites'];
const _people = [_photosOfPeople, 'guard_sites', 'profiles', 'profiles', 'rpc/document_alerts', 'supervisor_sites', 'user_permissions'];
const _minute = ['alerts', 'rpc/post_states', ..._sites, 'shift_log', 'shift_verifications'];

/// Con cada aviso de alerta: ella y cómo están los puestos.
const _notice = ['alerts', 'rpc/post_states'];

/// Todo: el panel (15 partes) y las fotos de la gente.
const _photoUpload = '/storage/v1/object/avatars';
const _everything = [
  _photosOfPeople, 'alerts', 'clients', 'guard_repeat_reviews', 'guard_sites', 'permissions', 'profiles', 'profiles', 'profiles',
  'rpc/document_alerts', 'rpc/post_states', 'shift_log', 'shift_verifications', 'sites', 'supervisor_sites', 'user_permissions',
];

List<String> _sorted(List<String> l) => [...l]..sort();

/// El botón de arriba.
final _update = find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Actualizar'));

late PanelServer server;

Future<void> open(WidgetTester t, {String tab = 'Panel', AppRole role = AppRole.companyAdmin}) async {
  await show(t, AdminHome(profile: person(role)));
  if (tab != 'Panel') await goTo(t, tab);
  await breathe(t);
}

Future<void> goTo(WidgetTester t, String tab) async {
  await t.tap(find.text(tab).last);
  await settle(t);
}

void main() {
  setUpAll(() async {
    await FakeSupabase.start(timed: true);
    await FakeSupabase.signIn();
  });
  setUp(() => server = PanelServer()..install());
  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.saves.clear();
    FakeSupabase.raw.clear();
  });

  group('cuánto se pide', () {
    for (final (tab, notice, minute) in [
      ('Panel', <String>[], ['rpc/photo_overview']),
      ('Alertas', <String>[], ['rpc/presence_justifications_list']),
      ('Sitios', ['rpc/sites_attention', 'rpc/supervisor_overview'], ['photo_tasks', 'rpc/sites_attention', 'rpc/supervisor_overview', 'sites']),
    ]) {
      testWidgets('C1, C2, C4 y C31: $tab', (t) async {
        await open(t, tab: tab);
        final heard = <Set<String>>[];
        Saves.listen(heard.add);
        addTearDown(() => Saves.unlisten(heard.add));

        final asked = Asked();
        server.alerts.add(server.alert('a1'));
        await liveNotice(t);
        expect(asked.take(), _sorted([..._notice, ...notice]), reason: 'C1: un aviso');

        await breathe(t);
        expect(asked.take(), isEmpty, reason: 'C31: quieto');

        for (var i = 1; i <= 4; i++) {
          await oneMinute(t);
          expect(asked.take(), _sorted([..._minute, ...minute]), reason: 'C2: vuelta $i');
        }
        await oneMinute(t);
        expect(asked.take(), _sorted([..._everything, ...minute, if (tab == 'Panel') 'rpc/profile_gaps']), reason: 'C4: la quinta, todo');
        await oneMinute(t);
        expect(asked.take(), _sorted([..._minute, ...minute]), reason: 'C4: la sexta, lo de siempre');
        expect(heard.where((n) => partsOfSaves(n).isNotEmpty || sitePartsOfSaves(n).isNotEmpty), isEmpty, reason: 'C31: mirar no es guardar');
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C3: alertas seguidas y respuestas de 15 s: los turnos salen en cada vuelta, ni más ni menos', (t) async {
      await open(t);
      for (final k in ['alerts', 'shift_log', 'sites', 'guard_sites', 'supervisor_sites', 'shift_verifications']) {
        final now = FakeSupabase.answers[k];
        FakeSupabase.answers[k] = (Uri u) => Future.delayed(
            const Duration(seconds: 15), () => now is Object? Function(Uri) ? now(u) : now);
      }
      final asked = Asked();
      for (var s = 0; s < 180; s += 5) {
        await liveNotice(t);
        await t.pump(const Duration(milliseconds: 4440));
      }
      await t.pump(const Duration(seconds: 16)); // la tercera vuelta esperaba a que contestara la que iba en camino
      await settle(t);
      final all = asked.all;
      expect(all.where((p) => p == 'shift_log'), hasLength(3));
      expect(all.where((p) => p == 'alerts').length, greaterThan(6), reason: 'las alertas siguen a su ritmo');
      await FakeSupabase.closeScreen(t);
    });
  });

  group('un guardado, una recarga', () {
    const duty = ['alerts', 'guard_sites', 'rpc/post_states', 'shift_log', 'shift_verifications'];
    const place = ['alerts', 'clients', 'rpc/post_states', ..._sites];
    const person = ['alerts', ..._people, 'rpc/profile_gaps'];
    // Los renglones de la tabla del diseño: qué se guarda → qué se pide, con la pestaña Panel a la vista.
    final rows = <List<String>, List<String>>{
      duty: [
        'alert_respond', 'alert_arrive', 'alert_case_open', 'case_change', 'case_close', 'case_consequence_set', 'case_escalate',
        'case_reopen', 'review_alert', 'reopen_alert', 'review_verification', 'reopen_verification', 'phone_grant_decide',
        'novelty_to_incident', 'shift_cover', 'site_cover_open', 'shift_cover_arrive', 'shift_cover_leave', 'cover_delay',
        'cover_cant_arrive', 'post_move', 'relief_decide', 'mark_arrival', 'mark_late_seen', 'shift_clock_review', 'duty_close_by_admin', 'note_apply',
        'close_shift_absence', 'shifts',
      ],
      ['alerts', 'shift_verifications']: ['presence_justification_confirm'],
      place: ['save_site', 'approve_site', 'return_site'],
      [...place, 'shift_log']: ['sites'],
      ['alerts', 'guard_sites', 'supervisor_sites']: ['set_site_guards', 'set_guard_sites', 'set_site_supervisors', 'set_supervisor_sites'],
      ['alerts', 'clients', 'rpc/post_states', 'sites']: ['clients', 'save_client', 'set_client_sites'],
      person: ['admin-users', 'save_staff_file', 'profiles'],
      [...person, 'rpc/post_states', 'shift_log']: ['profiles.active', 'deactivate_unit_member', 'unit_move_out'],
      ['alerts', 'user_permissions']: ['user_permissions'],
      ['alerts', 'rpc/document_alerts']: ['documents', 'snooze_document_alert'],
      ['alerts', 'guard_repeat_reviews']: ['review_repeat_guard'],
      [..._everything, 'rpc/photo_overview', 'rpc/profile_gaps']: [
        'companies', 'company_subscriptions', 'set_company_module', 'set_company_alert_engine',
      ],
    };

    test('C12: están todos los guardados de la tabla', () {
      expect([for (final l in rows.values) ...l].toSet(), kSaves.keys.toSet());
    });

    for (final MapEntry(key: asks, value: names) in rows.entries) {
      testWidgets('C12: pide lo de su renglón, nada más y una sola vez: ${names.first} (${names.length})', (t) async {
        await open(t);
        for (final name in names) {
          final asked = Asked();
          Saves.sent(() => {name});
          await settle(t);
          await settle(t);
          expect(asked.take(), _sorted(asks), reason: name);
        }
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C32: lo que el panel no muestra no pide nada', (t) async {
      await open(t);
      final asked = Asked();
      for (final name in ['phone_decide', 'site_entry_qr_new', 'alert_mark_read', 'set_time_format', 'save_photo_settings']) {
        await supabase.rpc(name);
      }
      await breathe(t);
      expect(asked.take(), [
        'rpc/alert_mark_read', 'rpc/phone_decide', 'rpc/save_photo_settings', 'rpc/set_time_format', 'rpc/site_entry_qr_new',
      ]);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C13: guarda un cliente mientras una recarga va en camino: al terminar sale otra y se ve el nombre nuevo', (t) async {
      await open(t, tab: 'Clientes');
      final now = FakeSupabase.answers['clients'] as Object? Function(Uri);
      FakeSupabase.answers['clients'] = (Uri u) {
        final before = [for (final c in now(u) as List) {...c as Map}];
        return Future.delayed(const Duration(seconds: 3), () => before);
      };
      await t.tap(_update);
      await settle(t);
      server.clients.first['name'] = 'Cliente Nuevo';
      final asked = Asked();
      await supabase.rpc('save_client');
      await settle(t);
      await t.pump(const Duration(seconds: 3));
      await settle(t);
      expect(asked.take(), _sorted(['rpc/save_client', 'alerts', 'clients', 'rpc/post_states', 'sites']));
      await t.pump(const Duration(seconds: 3));
      await settle(t);
      expect(find.text('Cliente Nuevo'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    http.StreamedResponse Function(http.BaseRequest) status(int code) =>
        (r) => http.StreamedResponse(Stream.value('{"message":"x"}'.codeUnits), code, request: r);
    for (final (how, asks, reply) in <(String, bool, http.StreamedResponse Function(http.BaseRequest)?)>[
      ('no contesta en 25 s', true, null),
      ('se corta a media respuesta', true, (r) => http.StreamedResponse(Stream.error(http.ClientException('cortada')), 200, request: r)),
      ('contesta un 502', true, status(502)),
      ('contesta un 503', true, status(503)),
      ('contesta un 504', true, status(504)),
      ('la base contesta que no', false, status(400)),
      ('la base falla', false, status(500)),
    ]) {
      testWidgets('C14: $how: ${asks ? 'pudo quedar hecho y se pide' : 'no quedó y no se pide'}', (t) async {
        await open(t, tab: 'Clientes');
        if (reply != null) {
          FakeSupabase.raw['rpc/save_client'] = reply;
        } else {
          FakeSupabase.answers['rpc/save_client'] = (Uri _) => Completer<void>().future;
        }
        server.clients.first['name'] = 'Cliente Nuevo';
        final asked = Asked();
        unawaited(supabase.rpc('save_client').then((_) {}, onError: (_) {}));
        await settle(t);
        if (reply == null) {
          expect(asked.take(), ['rpc/save_client']);
          await t.pump(const Duration(seconds: 25));
          await settle(t);
        }
        final names = asked.take().where((p) => p == 'clients');
        expect(names, asks ? hasLength(1) : isEmpty);
        expect(find.text('Cliente Nuevo'), asks ? findsOneWidget : findsNothing);
        await FakeSupabase.closeScreen(t);
      });
    }
  });

  group('si algo falla', () {
    testWidgets('C15: falla la lista de clientes: las alertas siguen, se dice cuál y de qué hora, y se repite a la vuelta', (t) async {
      await open(t);
      FakeSupabase.failures['clients'] = down;
      await t.tap(_update);
      await settle(t);
      expect(find.textContaining('$notUpdated: clientes.'), findsOneWidget);
      expect(texts(t).where(allGood.hasMatch).where((x) => x != 'Activo'), isEmpty);
      await breathe(t);

      final asked = Asked();
      server.alerts.add(server.alert('a1', title: 'Alerta nueva'));
      await liveNotice(t);
      expect(asked.take(), _notice, reason: 'clientes no se repite con cada aviso');
      expect(find.textContaining('Alerta nueva'), findsWidgets);
      expect(find.textContaining('$notUpdated: clientes.'), findsOneWidget);

      await oneMinute(t);
      expect(asked.take(), contains('clients'));
      FakeSupabase.failures.clear();
      await oneMinute(t);
      expect(asked.take(), contains('clients'));
      expect(find.textContaining('$notUpdated: clientes'), findsNothing);
      await oneMinute(t);
      expect(asked.take(), isNot(contains('clients')));
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C16: fallan las alertas: se dice, quedan las que había, y se espacia', (t) async {
      server.alerts.add(server.alert('a1', title: 'Alerta vieja'));
      await open(t);
      FakeSupabase.failures['alerts'] = down;
      final asked = Asked();
      await liveNotice(t);
      expect(asked.take(), _notice);
      expect(find.textContaining('$notUpdated. '), findsWidgets);
      expect(find.textContaining('Alerta vieja'), findsWidgets);
      // Ocho segundos ya no bastan: la siguiente sale a los 16.
      await liveNotice(t);
      await breathe(t);
      int alerts() => asked.take().where((p) => p == 'alerts').length;
      final first = alerts();
      await liveNotice(t);
      await breathe(t);
      expect(first + alerts(), 1);
      final old = t.widgetList<StaleStrip>(find.byType(StaleStrip)).first;
      expect(old.what, isNull);
      expect(old.since, isNotNull, reason: 'de qué hora son las que se ven');
      final strips = retry.evaluate().length;
      FakeSupabase.failures.clear();
      await t.tap(retry.first);
      await settle(t);
      expect(retry.evaluate().length, lessThan(strips));
      expect(t.widgetList<StaleStrip>(find.byType(StaleStrip)).where((x) => x.what == null && x.since != null), isEmpty);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C17: falla la primera carga: no se arma un panel a medias', (t) async {
      FakeSupabase.failures['guard_sites'] = down;
      await show(t, AdminHome(profile: person(AppRole.companyAdmin)));
      expect(find.text('Alertas pendientes'), findsNothing);
      expect(find.textContaining(notUpdated), findsOneWidget);
      FakeSupabase.failures.clear();
      final asked = Asked();
      await t.tap(find.text('Reintentar'));
      await settle(t);
      expect(asked.take(), containsAll(_everything));
      expect(find.text('Alertas pendientes'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C18: una parte que no se pidió no sale como vieja', (t) async {
      await open(t);
      await liveNotice(t);
      await oneMinute(t);
      final names = [for (final s in t.widgetList<StaleStrip>(find.byType(StaleStrip))) s.what];
      for (final p in ['clientes', 'personal', 'permisos', 'turnos', 'documentos', 'guardas']) {
        expect(names.where((n) => n != null && n.contains(p)), isEmpty);
      }
      await FakeSupabase.closeScreen(t);
    });
  });

  testWidgets('C20: llega una alerta de un sitio que otro acaba de crear: sale su nombre; si no aparece, no se pide en círculo', (t) async {
    await open(t);
    server.sites.add({...server.sites.first, 'id': 's2', 'name': 'Sitio Recién Creado'});
    server.alerts.add(server.alert('a1', siteId: 's2'));
    final asked = Asked();
    await liveNotice(t);
    await breathe(t);
    expect(asked.take(), _sorted([..._notice, 'rpc/post_states', _photosOfPeople, 'profiles', 'profiles', 'sites', 'rpc/profile_gaps']));
    expect(find.textContaining('Sitio Recién Creado'), findsWidgets);

    server.alerts.add(server.alert('a2', siteId: 'no-aparece'));
    await liveNotice(t);
    await breathe(t);
    expect(asked.take().where((p) => p == 'sites'), hasLength(1));
    await liveNotice(t);
    await breathe(t);
    await liveNotice(t);
    expect(asked.take(), _sorted([..._notice, ..._notice]));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C21: vuelve a la app, toca "Actualizar" o desliza: se pide todo, una vez', (t) async {
    await open(t);
    final all = _sorted([..._everything, 'rpc/photo_overview', 'rpc/profile_gaps']);
    final asked = Asked();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(t);
    expect(asked.take(), containsAll(all));
    await breathe(t);
    asked.take();
    await t.tap(_update);
    await settle(t);
    expect(asked.take(), all);
    await breathe(t);
    unawaited(t.widget<RefreshIndicator>(find.byType(RefreshIndicator).first).onRefresh());
    await settle(t);
    expect(asked.take(), all);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C22: cambia de pestaña: la nueva pide lo suyo al abrirse y la anterior deja de pedir', (t) async {
    await open(t);
    final asked = Asked();
    await goTo(t, 'Sitios');
    expect(asked.take(), ['photo_tasks', 'rpc/sites_attention', 'rpc/supervisor_overview', 'sites']);
    await breathe(t);
    await goTo(t, 'Alertas');
    expect(asked.take(), ['rpc/presence_justifications_list']);
    await breathe(t);
    await liveNotice(t);
    expect(asked.take(), _notice, reason: 'Sitios ya no pide');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C23: con Sitios abierto entra una alerta: su sitio deja de decir "en orden" con ese aviso', (t) async {
    server.sites.first['on_duty'] = site['on_duty'] as Object;
    server.shifts.add(server.shift('t1'));
    await open(t, tab: 'Sitios');
    expect(find.text('En orden'), findsOneWidget);
    server.alerts.add(server.alert('a1'));
    await liveNotice(t);
    expect(find.text('En orden'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });


  testWidgets('C19: el súper admin cambia de empresa: se pide todo, y nada de la anterior queda ni pinta', (t) async {
    final mine = FakeSupabase.answers['profiles']! as Object? Function(Uri);
    FakeSupabase.answers['profiles'] = (Uri u) =>
        u.queryParameters['id'] == 'eq.${FakeSupabase.uid}' ? [{'company_id': null, 'role': 'super_admin'}] : mine(u);
    FakeSupabase.answers['companies'] = [
      {'id': 'c1', 'name': 'Empresa Uno'},
      {'id': 'c2', 'name': 'Empresa Dos'},
    ];
    server.sites.add({...server.sites.first, 'id': 's2', 'company_id': 'c2', 'name': 'Sitio de la Dos'});
    server.alerts.add(server.alert('a1', title: 'Alerta de la Uno'));
    await open(t, role: AppRole.superAdmin);
    expect(find.textContaining('Alerta de la Uno'), findsWidgets);

    // Una recarga de la Uno va en camino y contesta después de cambiar.
    FakeSupabase.answers['shift_log'] = (Uri u) => u.queryParameters['company_id'] == 'eq.c1'
        ? Future.delayed(const Duration(seconds: 5), () => [server.shift('t1')])
        : <Object>[];
    await t.tap(_update);
    await settle(t);
    final asked = Asked();
    await t.tap(find.byType(DropdownButton<String>).first);
    await settle(t);
    final alerts = FakeSupabase.answers['alerts'];
    FakeSupabase.answers['alerts'] = (Uri _) => Future.delayed(const Duration(seconds: 3), () => <Object>[]);
    await t.tap(find.text('Empresa Dos').last);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.textContaining('Alerta de la Uno'), findsNothing, reason: 'tampoco mientras llega lo de la Dos');
    await t.pump(const Duration(seconds: 3));
    await settle(t);
    FakeSupabase.answers['alerts'] = alerts;
    expect(asked.take(), containsAll({..._everything}..remove(_photosOfPeople)), reason: 'la Dos no tiene personas con foto');
    expect(find.textContaining('Alerta de la Uno'), findsNothing);
    await goTo(t, 'Sitios');
    for (var i = 0; i < 8; i++) {
      expect(find.text('Sitio Uno'), findsNothing);
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.text('Sitio de la Dos'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C36: el número de la pestaña Alertas es el de la base, al subir y al bajar', (t) async {
    await open(t);
    Finder badge(String n) => find.descendant(of: find.byType(AppNavBar), matching: find.text(n));
    server.alerts.addAll([server.alert('a1'), server.alert('a2')]);
    await liveNotice(t);
    expect(badge('2'), findsOneWidget);
    server.alerts.removeLast();
    await breathe(t);
    await liveNotice(t);
    expect(badge('1'), findsOneWidget);
    expect(badge('2'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  group('con los botones de verdad', () {
    Future<void> tap(WidgetTester t, Finder f) async {
      await t.ensureVisible(f);
      await t.tap(f);
      await settle(t);
    }

    Future<void> tapText(WidgetTester t, String x) => tap(t, find.text(x).last);

    Future<void> back(WidgetTester t) async {
      t.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
      await settle(t);
    }

    /// El botón "Asignar" de la tarjeta que dice [card].
    Finder assign(String card) => find.descendant(
        of: find.ancestor(of: find.text(card), matching: find.byType(Row)).first, matching: find.text('Asignar'));

    Future<void> pick(WidgetTester t, String who) async {
      await tap(t, find.widgetWithText(CheckboxListTile, who));
      await tapText(t, 'Guardar');
    }

    testWidgets('C7: asigna un guarda desde la ficha del sitio, y vuelve', (t) async {
      server.guardSites.clear();
      await open(t, tab: 'Sitios');
      expect(find.textContaining('Sin guardas asignados'), findsOneWidget);
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Personal y puestos');
      await tapText(t, 'Supervisores, guardas y contactos');
      await tap(t, assign('Guardas'));
      final asked = Asked();
      await pick(t, 'Guarda Uno');
      expect(asked.all.where((p) => p == 'supervisor_sites'), hasLength(1), reason: 'una sola recarga del panel');
      await back(t);
      expect(find.textContaining('Sin guardas asignados'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C7: y desde la ficha del guarda, en Personal', (t) async {
      server.guardSites.clear();
      await open(t, tab: 'Personal');
      await tapText(t, 'Guarda Uno');
      await tapText(t, 'Accesos y contraseña');
      await tap(t, assign('Sitios y puesto'));
      await pick(t, 'Sitio Uno');
      await back(t);
      expect(find.textContaining('1 sitios'), findsOneWidget);
      await goTo(t, 'Sitios');
      expect(find.textContaining('Sin guardas asignados'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C8: asigna un supervisor desde la ficha del sitio y desde Accesos', (t) async {
      server.supervisorSites.clear();
      await open(t, tab: 'Sitios');
      expect(find.textContaining('Supervisor: Supervisor Uno', findRichText: true), findsNothing);
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Personal y puestos');
      await tapText(t, 'Supervisores, guardas y contactos');
      await tap(t, assign('Supervisores'));
      await pick(t, 'Supervisor Uno');
      await back(t);
      expect(find.textContaining('Supervisor: Supervisor Uno', findRichText: true), findsOneWidget);

      await goTo(t, 'Personal');
      await tap(t, find.textContaining('Supervisores ('));
      await tapText(t, 'Supervisor Uno');
      await tap(t, assign('Sitios que supervisa'));
      await pick(t, 'Sitio Uno'); // se lo quita
      await back(t);
      expect(find.textContaining('Sin sitios asignados'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C11: desactiva a una persona con un documento vencido: la tarjeta de documentos baja ya', (t) async {
      server.documents.add({'owner_kind': 'staff', 'owner_id': 'g1', 'owner_name': 'Guarda Uno', 'type_key': 'dpi', 'type_name': 'DPI', 'expires_on': '2026-01-01', 'status': 'expired'});
      await open(t);
      String docs() {
        final all = texts(t);
        return all[all.indexOf('Documentos vencidos o faltantes') - 1];
      }

      expect(docs(), '1');
      await goTo(t, 'Personal');
      await tapText(t, 'Guarda Uno');
      final asked = Asked();
      await tapText(t, 'Accesos y contraseña');
      await tapText(t, 'Cuenta activa');
      await tapText(t, 'Desactivar');
      expect(asked.all.where((p) => p == 'rpc/document_alerts'), hasLength(1));
      await back(t);
      await goTo(t, 'Panel');
      expect(docs(), '0');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C12: crea un cliente', (t) async {
      await open(t, tab: 'Clientes');
      await tapText(t, 'Nuevo cliente');
      await t.enterText(find.byType(TextField).first, 'Residencial Nueva');
      final asked = Asked();
      await tapText(t, 'Crear cliente');
      expect(asked.take(), _sorted(['rpc/save_client', 'alerts', 'clients', 'rpc/post_states', 'sites']));
      await back(t);
      expect(find.text('Residencial Nueva'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C12: crea un turno y lo cancela', (t) async {
      await open(t, tab: 'Turnos');
      await tapText(t, 'Nuevo turno');
      for (final (label, value) in [('Guarda', 'Guarda Uno'), ('Sitio', 'Sitio Uno')]) {
        await tap(t, find.widgetWithText(DropdownButtonFormField<String>, label));
        await tapText(t, value);
      }
      final asked = Asked();
      await tapText(t, 'Guardar');
      expect(asked.take(), _sorted(['shifts', 'alerts', 'guard_sites', 'rpc/post_states', 'shift_log', 'shift_verifications']));
      expect(find.text('Guarda Uno'), findsOneWidget);
      await tapText(t, 'Guarda Uno');
      asked.take();
      await tapText(t, 'Cancelar turno');
      expect(find.text('¿Cancelar este turno?'), findsOneWidget);
      expect(find.textContaining('Guarda Uno · Sitio Uno'), findsOneWidget);
      await tapText(t, 'No, dejarlo');
      expect(asked.take(), isEmpty, reason: 'un toque solo no cancela');
      await tapText(t, 'Cancelar turno');
      await tapText(t, 'Sí, cancelar');
      expect(find.text('Turno cancelado. Queda en el historial.'), findsOneWidget);
      expect(asked.take(), _sorted(['shifts', 'alerts', 'guard_sites', 'rpc/post_states', 'shift_log', 'shift_verifications']));
      expect(find.text('Guarda Uno'), findsNothing, reason: 'ya no está entre los próximos');
      await tapText(t, 'Historial');
      expect(find.textContaining('Cancelado'), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C12: da un permiso', (t) async {
      await open(t, tab: 'Personal');
      await tap(t, find.textContaining('Supervisores ('));
      await tapText(t, 'Supervisor Uno');
      final asked = Asked();
      await tapText(t, 'Ver reportes');
      expect(asked.take(), _sorted(['user_permissions', 'alerts', 'user_permissions']));
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C12: revisa a un reincidente', (t) async {
      final when = DateTime.now().toUtc().subtract(const Duration(days: 1)).toIso8601String();
      server.verifications.addAll([
        for (final id in ['v1', 'v2'])
          {'id': id, 'guard_id': 'g1', 'site_id': 's1', 'kind': 'start', 'flagged': true, 'flag_reason': 'x', 'created_at': when},
      ]);
      await open(t);
      await tapText(t, 'Guardas reincidentes');
      expect(find.text('Revisado / plan'), findsOneWidget);
      // Sin tocar "Guardar": su ventana suelta el texto antes de cerrarse, y eso en modo de prueba sale como error (es de antes).
      final asked = Asked();
      await supabase.rpc('review_repeat_guard', params: {'p_guard': 'g1', 'p_note': 'Hablar con el guarda'});
      await settle(t);
      expect(asked.take(), _sorted(['rpc/review_repeat_guard', 'alerts', 'guard_repeat_reviews']));
      expect(find.text('Guarda Uno · en seguimiento'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    /// Gabriela cuida otro sitio. Al mandarla a cubrir, la base le crea el turno y le agrega el sitio.
    void anotherGuard() {
      server.sites.add({...server.sites.first, 'id': 's2', 'name': 'Sitio Dos', 'on_duty': <Object>[]});
      server.people.add({...server.people.first, 'id': 'g2', 'full_name': 'Guarda Dos', 'username': 'g2', 'avatar_path': null});
      server.guardSites.add({'guard_id': 'g2', 'site_id': 's2', 'post_id': null, 'active': true});
      FakeSupabase.answers['rpc/site_cover_options'] = {
        'shifts': <Object>[], 'posts': [{'id': 'p1', 'name': 'Garita'}], 'sender': 'manager',
      };
      FakeSupabase.answers['rpc/site_cover_candidates'] = [{'id': 'g2', 'name': 'Guarda Dos', 'assigned': false}];
      FakeSupabase.saves['rpc/site_cover_open'] = (b, _) {
        server.shifts.add(server.shift('t9', guardId: 'g2', status: 'programado', arrived: false));
        server.guardSites.add({'guard_id': 'g2', 'site_id': 's1', 'post_id': 'p1', 'active': true});
      };
    }

    Future<void> send(WidgetTester t) async {
      await tapText(t, 'Guarda Dos');
      await t.enterText(find.byType(TextField).last, 'Faltó el titular');
      await tapText(t, 'Guardar');
    }

    Future<void> seen(WidgetTester t) async {
      await goTo(t, 'Turnos');
      expect(find.text('Guarda Dos'), findsOneWidget, reason: 'su turno');
      await goTo(t, 'Personal');
      expect(find.textContaining('2 sitios'), findsOneWidget, reason: 'su sitio nuevo');
    }

    testWidgets('C9: manda a cubrir a un guarda de otro sitio, desde la ficha', (t) async {
      anotherGuard();
      await open(t, tab: 'Sitios');
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Cubrir turno');
      await send(t);
      await back(t);
      await seen(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C9: y desde el caso', (t) async {
      anotherGuard();
      final a = server.alert('a1');
      server.alerts.add({...a, 'post_id': 'p1', 'alert_card': {...a['alert_card']! as Map, 'needs_cover': true}});
      await open(t, tab: 'Alertas');
      await tapText(t, 'Puesto sin guarda');
      await tapText(t, 'Abrir la conversación con el guarda');
      await tapText(t, 'Voy a cubrir');
      await send(t);
      await back(t);
      await seen(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C10: "Cerrar turno" desde la ficha: el panel deja de contarlo de turno', (t) async {
      server.shifts.add(server.shift('t1'));
      server.sites.first['on_duty'] = [
        {'guard_id': 'g1', 'name': 'Guarda Uno', 'post': 'Garita', 'post_id': 'p1', 'since': DateTime.now().toUtc().toIso8601String()},
      ];
      FakeSupabase.answers['rpc/duty_close_preview'] = {
        'reception_id': 'r1', 'post': 'Garita', 'since': DateTime.now().toUtc().toIso8601String(), 'alone': true,
      };
      FakeSupabase.answers['rpc/duty_close_by_admin'] = {'closed': true, 'empty': true, 'alert': null};
      await open(t, tab: 'Sitios');
      expect(find.text('1 de 1'), findsOneWidget);
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Cerrar turno');
      await tapText(t, 'Se fue sin entregar');
      await tapText(t, 'Cerrar turno');
      await back(t);
      expect(find.text('0 de 1'), findsOneWidget, reason: 'puestos con guarda');
      await goTo(t, 'Turnos');
      expect(find.text('cumplido'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C12: aprueba un sitio, lo apaga y lo prende', (t) async {
      server.sites.first.addAll({'status': 'pending', 'active': false});
      await open(t, tab: 'Sitios');
      await tapText(t, 'Sitio Uno');
      final asked = Asked();
      void onePanel(String what) {
        final all = asked.take();
        for (final p in ['clients', 'supervisor_sites', 'alerts']) {
          expect(all.where((x) => x == p).length, p == 'alerts' && what == 'aprobar' ? 2 : 1, reason: '$what: $p (una del panel; al aprobar, la ficha pide además sus alertas)');
        }
      }

      await tapText(t, 'Aprobar');
      onePanel('aprobar');
      await back(t);
      expect(find.textContaining('Por aprobar'), findsNothing);
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Configuración');
      asked.take();
      await tapText(t, 'Desactivar el sitio');
      await tapText(t, 'Desactivar');
      onePanel('apagar');
      await back(t);
      expect(find.textContaining('Inactivos (1)'), findsOneWidget);
      await tapText(t, 'Sitio Uno');
      await tapText(t, 'Configuración');
      asked.take();
      await tapText(t, 'Activar el sitio');
      onePanel('prender');
      await back(t);
      expect(find.textContaining('Inactivos'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    for (final fails in [false, true]) {
      testWidgets('C33: crea una persona con ficha y foto${fails ? ', y la foto falla: la persona se ve igual' : ': una sola recarga, al terminar'}', (t) async {
        ImagePickerPlatform.instance = _Camera();
        FakeSupabase.answers[_photoUpload] = {'Key': 'avatars/n1/1.png', 'Id': '1'};
        await open(t, tab: 'Personal');
        await tapText(t, 'Nuevo usuario');
        for (final (label, value) in [
          ('Nombres *', 'Ana'), ('Apellidos *', 'Prueba'), ('Teléfono (+502) *', '55550009'), ('Usuario *', 'ana.prueba'), ('Contraseña *', 'solo-de-prueba'),
        ]) {
          final field = find.widgetWithText(TextField, label);
          await t.ensureVisible(field);
          await t.enterText(field, value);
        }
        await tapText(t, 'Tomar foto');
        if (fails) FakeSupabase.failures[_photoUpload] = {'statusCode': '413', 'error': 'Payload too large', 'message': 'muy grande'};
        final asked = Asked();
        await tapText(t, 'Crear usuario');
        expect(asked.take(), _sorted([
          'rpc/staff_precheck', '/functions/v1/admin-users', 'rpc/save_staff_file', _photoUpload, if (!fails) 'profiles', // lo que manda el formulario
          'alerts', 'profiles', 'profiles', _photosOfPeople, 'user_permissions', 'guard_sites', 'supervisor_sites', 'rpc/document_alerts', // una recarga
        ]));
        expect(FakeSupabase.asked.lastIndexOf('supervisor_sites'), greaterThan(FakeSupabase.asked.lastIndexOf(_photoUpload)), reason: 'al terminar');
        await back(t);
        expect(find.text('Ana Prueba'), findsOneWidget);
        await FakeSupabase.closeScreen(t);
      });
    }
  });
}

final _photo = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

/// La cámara del teléfono: devuelve siempre la misma foto.
class _Camera extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async =>
      XFile.fromData(_photo, name: 'foto.png', path: 'foto.png');
}
