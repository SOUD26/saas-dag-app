import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/alert_cover.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';
import 'package:saas_dag_app/models/profile.dart' show AppRole;
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/sos_nav_item.dart';
import 'package:saas_dag_app/screens/admin/admin_ui.dart' show toast;
import 'package:saas_dag_app/screens/supervisor/shift_cover.dart' show CoverSaveError;
import 'package:saas_dag_app/widgets/app_nav.dart';
import 'package:saas_dag_app/widgets/line_icons.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// "Voy a cubrir" sale según la alerta, tenga o no guarda (contrato de turnos R15 y R17: se cubre desde la alerta del puesto).
/// Fallas que lo originaron (22 dic, puntos 5 a 7): la roja que nace cuando quien cubría toca "Me voy" no tiene guarda y se
/// abría una hoja sin el botón; y cuando guardar fallaba, el motivo quedaba escondido detrás de la ventana.
/// Primera revisión (23 dic): el motivo se muestra DENTRO de la ventana de cubrir y los avisos cortos del resto de la app no
/// cambian de lugar, porque un aviso dibujado encima de todo tapaba el SOS de la barra de abajo.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  // La roja de "Me voy": del puesto, sin guarda a quien culpar.
  Map<String, dynamic> roja([Map<String, dynamic> mas = const {}]) => {
        'id': 'a1',
        'alert_view_role': 'supervisor',
        'site_id': 's1',
        'post_id': 'p1',
        'guard_id': null,
        'source': 'relief',
        'severity': 'red',
        'title': 'Puesto sin guarda',
        'detail': 'Garita: Sahir lo cubría y ya no está desde las 6:05 PM. No ha llegado el relevo.',
        'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 6)).toIso8601String(),
        'case_state': 'open',
        'response_kind': null,
        'resolved_at': null,
        'cover_state': null,
        'sites': {'name': 'Casa'},
        // Lo que contesta la base: a este hecho le falta un guarda.
        'alert_card': const {'needs_cover': true},
        ...mas,
      };

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> tarjeta(WidgetTester t, {Size size = const Size(360, 900), Map<String, dynamic>? fila}) async {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'company_id': 'c1'},
      ],
      'rpc/site_cover_options': {
        'sender': 'manager',
        'posts': [
          {'id': 'p1', 'name': 'Garita'},
        ],
        'shifts': <Object>[],
      },
      'rpc/site_cover_candidates': <Object>[],
      'rpc/cover_arrival_minutes': 45,
    });
    addTearDown(FakeSupabase.answers.clear);
    addTearDown(FakeSupabase.failures.clear);
    addTearDown(FakeSupabase.sent.clear);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(testRows: [fila ?? roja()]))),
    ));
    await t.pump(const Duration(milliseconds: 50));
  }

  test('cuándo se ofrece "Voy a cubrir"', () {
    expect(alertOffersCover(roja(), 'supervisor'), isTrue, reason: 'una roja de puesto sin guarda, aunque no tenga guarda');
    expect(alertOffersCover(roja(), 'admin'), isTrue);
    expect(alertOffersCover(roja({'guard_id': 'g1'}), 'supervisor'), isTrue);
    expect(alertOffersCover(roja({'source': 'late_start', 'title': 'El guarda no ha iniciado su turno'}), 'supervisor'), isTrue);
    expect(alertOffersCover(roja({'cover_state': 'tarde'}), 'supervisor'), isTrue, reason: 'dijo que iba y no llegó: se manda a otro');
    expect(alertOffersCover(roja(), 'monitor'), isTrue, reason: 'monitoreo no va, pero manda a un guarda (Isaac, 23 dic)');
    expect(alertCoverLabel('monitor'), 'Mandar a alguien');
    expect(alertCoverLabel('supervisor'), 'Voy a cubrir');
    expect(alertOffersCover(roja({'cover_state': 'en_camino'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'cover_state': 'cubierto'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'case_state': 'closed'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'resolved_at': '2026-12-22T10:00:00Z'}), 'supervisor'), isFalse);
    expect(alertOffersCover(roja({'source': 'other', 'title': 'Sitio sin números de emergencia', 'alert_card': const {'needs_cover': false}}), 'supervisor'), isFalse);
    expect(alertOffersCover(null, 'supervisor'), isFalse);
  });

  for (final size in const [Size(360, 900), Size(1280, 900)]) {
    testWidgets('la roja de "Me voy" (sin guarda) trae "Voy a cubrir" y guarda el puesto, a ${size.width.toInt()} px', (t) async {
      await tarjeta(t, size: size);
      await t.tap(find.text('Puesto sin guarda'));
      await t.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Voy a cubrir'), findsOneWidget, reason: 'la hoja de una alerta sin guarda no trae el botón');
      expect(find.textContaining('El puesto está sin guarda'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);

      await t.tap(find.text('Voy a cubrir'));
      await settle(t);
      // Con el turno terminado el servidor ofrece el puesto: se abre directo, sin elegir un turno que ya no se puede cubrir.
      expect(find.text('Cubrir Garita'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      expect(t.takeException(), isNull);
      await t.enterText(find.byType(TextField), 'No llegó el relevo');
      await t.tap(find.text('Guardar'));
      await settle(t);
      final sent = FakeSupabase.sent['rpc/site_cover_open'] as Map?;
      expect(sent?['p_site'], 's1');
      expect(sent?['p_post'], 'p1', reason: 'se cubre el puesto de la alerta');
      expect(find.text('Cubrir Garita'), findsNothing, reason: 'guardó: la ventana se cierra');
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('sin motivo no guarda, y lo dice dentro de la ventana', (t) async {
    await tarjeta(t);
    await t.tap(find.text('Puesto sin guarda'));
    await t.pumpAndSettle();
    await t.tap(find.text('Voy a cubrir'));
    await settle(t);
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(FakeSupabase.sent['rpc/site_cover_open'], isNull);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Escriba el motivo (mínimo 3 letras).')).hitTestable(), findsOneWidget,
        reason: 'el aviso salió en la pantalla de fondo, detrás de la ventana');
    // Al corregirlo y guardar, el motivo del rechazo anterior no se queda pegado.
    await t.enterText(find.byType(TextField), 'No llegó el relevo');
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(find.byType(CoverSaveError), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('si no se puede guardar, el motivo se lee dentro de la ventana', (t) async {
    await tarjeta(t);
    const motivo = 'Esa persona ya tiene un turno a esa hora. Elija otra persona o termine su turno actual.';
    FakeSupabase.failures['rpc/site_cover_open'] = {'code': '22023', 'message': motivo};
    await t.tap(find.text('Puesto sin guarda'));
    await t.pumpAndSettle();
    await t.tap(find.text('Voy a cubrir'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'No llegó el relevo');
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(find.text('Cubrir Garita'), findsOneWidget, reason: 'no guardó: la ventana sigue abierta');
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text(motivo)).hitTestable(), findsOneWidget,
        reason: 'el motivo quedó tapado por la ventana');
    // Queda fijo encima de los botones: no hay que desplazar el contenido para leerlo.
    expect(t.getRect(find.byType(CoverSaveError)).bottom, lessThanOrEqualTo(t.getRect(find.text('Guardar')).top));
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  // Quien cubre cuenta como el guarda desde que llega (R17): la hoja no dice "sin guarda" con alguien ahí.
  for (final c in const [
    (null, 'El puesto está sin guarda', true),
    ('en_camino', 'Josselyn ya va en camino', false),
    ('cubierto', 'El puesto ya tiene quien lo cubre', false),
    ('tarde', 'Quien iba a cubrir no llegó o avisó que no puede llegar', true),
  ]) {
    testWidgets('la hoja de la roja sin guarda dice cómo va el puesto: ${c.$1 ?? 'nadie va'}', (t) async {
      await tarjeta(t, fila: roja({'cover_state': c.$1, if (c.$1 != null) 'cover_name': 'Josselyn', if (c.$1 != null) 'severity': 'yellow'}));
      await t.tap(find.textContaining('Puesto sin guarda').first);
      await t.pumpAndSettle();
      expect(find.textContaining(c.$2), findsOneWidget);
      if (c.$1 == 'en_camino' || c.$1 == 'cubierto') expect(find.textContaining('El puesto está sin guarda'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Voy a cubrir'), c.$3 ? findsOneWidget : findsNothing);
      expect(narrowTexts(t), isEmpty);
      await FakeSupabase.closeScreen(t);
    });
  }

  // El pánico nunca se bloquea (R4): un aviso corto, por largo que sea, no tapa el SOS ni se queda con su toque.
  // Desde el PR 212 el administrador también tiene SOS: vale lo mismo para él.
  for (final (rol, quien, pad) in const [
    (AppRole.supervisor, 'supervisor', 0.0),
    (AppRole.supervisor, 'supervisor', 48.0),
    (AppRole.companyAdmin, 'administrador', 0.0),
    (AppRole.companyAdmin, 'administrador', 48.0),
  ]) {
    testWidgets('con un aviso largo en pantalla, mantener el SOS del $quien responde (barra de gestos $pad)', (t) async {
      const largo = 'No se pudo guardar: sigue contando como que usted está en el puesto. Revise su conexión e intente de nuevo.';
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      t.view.padding = FakeViewPadding(bottom: pad);
      t.view.viewPadding = FakeViewPadding(bottom: pad);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildTheme(),
        builder: (_, c) => TopLayer(child: c!),
        home: Scaffold(
          extendBody: true,
          body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => toast(c, largo), child: const Text('avisar')))),
          bottomNavigationBar: AppNavBar(
            selected: 0,
            onSelect: (_) {},
            leading: SosNavItem(role: rol),
            items: const [
              AppNavItem(id: 0, icon: LineIcons.home, label: 'Inicio'),
              AppNavItem(id: 1, icon: LineIcons.bell, label: 'Alertas'),
              AppNavItem(id: 2, icon: LineIcons.more, label: 'Más'),
            ],
          ),
        ),
      ));
      await t.tap(find.text('avisar'));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text(largo), findsOneWidget);
      final sos = t.getRect(find.byType(PanicButton));
      final aviso = t.getRect(find.ancestor(of: find.text(largo), matching: find.byType(Material)).first);
      expect(aviso.overlaps(sos), isFalse, reason: 'el aviso tapa el SOS');
      final g = await t.startGesture(t.getCenter(find.text('SOS')));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(PanicCurtain.state.value, isNotNull, reason: 'mantener el SOS no hizo nada con el aviso en pantalla');
      await g.cancel();
      PanicCurtain.state.value = null;
      await t.pump(const Duration(seconds: 12));
      await t.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('la conversación de una alerta sin guarda también trae "Voy a cubrir"', (t) async {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'company_admin'},
      ],
      'alerts': [roja({'alert_view_role': 'admin'})],
    });
    addTearDown(FakeSupabase.answers.clear);
    t.view.physicalSize = const Size(360, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: const AlertChatPage(alertId: 'a1'),
    ));
    await settle(t);
    expect(find.widgetWithText(FilledButton, 'Voy a cubrir'), findsOneWidget);
    // No hay guarda a quien escribirle: no se ofrece el cuadro de texto.
    expect(find.byType(TextField), findsNothing);
    expect(t.takeException(), isNull);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('contactos de la alerta: "Cubrir turno" sale solo si el servidor dice que ese turno se puede cubrir', (t) async {
    Map<String, Object?> debia(String id, String name, bool? canCover) => {
          'id': id, 'name': name, 'phone': '55550000', 'shift_id': 't$id',
          // Los dos turnos ya empezaron: la hora del teléfono no decide nada.
          'starts_at': DateTime.now().toUtc().subtract(const Duration(hours: 1)).toIso8601String(), 'state': 'sin_llegada',
          if (canCover != null) 'can_cover': canCover,
        };
    FakeSupabase.answers['rpc/alert_contacts'] = {
      'cover': null,
      'guard': null,
      'due': [debia('1', 'Guarda Uno', true), debia('2', 'Guarda Dos', false)],
      'supervisors': <Object>[],
    };
    addTearDown(FakeSupabase.answers.clear);
    t.view.physicalSize = const Size(360, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: const Scaffold(body: SingleChildScrollView(child: ReliefContacts(alertId: 'a1', title: 'Puesto sin guarda', site: 'Casa'))),
    ));
    await settle(t);
    expect(find.text('Guarda Uno'), findsOneWidget);
    expect(find.text('Guarda Dos'), findsOneWidget);
    expect(find.text('Cubrir turno'), findsOneWidget, reason: 'solo junto al turno que el servidor acepta');
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });
}
