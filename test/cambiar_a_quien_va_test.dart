import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:saas_dag_app/screens/sites/alert_cover.dart';
import 'package:saas_dag_app/screens/sites/relief_card.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart' show CoverPendingCard;
import 'package:saas_dag_app/screens/supervisor/cover_cant_arrive.dart';
import 'package:saas_dag_app/screens/supervisor/shift_cover.dart' show CoverSaveError, SiteCoverButton;
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Con alguien EN CAMINO a un puesto no se ofrece cubrirlo: sale "Cambiar a quien va", que pide confirmar con el nombre
/// (contrato de turnos R17, reglas del 23 dic). Y quien va en camino tiene "No puedo llegar".
/// Cómo estaba: con Pedro en camino el botón no salía, pero desde la ficha del sitio o la tarjeta de relevo se mandaba a
/// otro encima sin avisar a nadie; y quien no podía llegar no tenía cómo decirlo.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Map<String, dynamic> roja([Map<String, dynamic> mas = const {}]) => {
        'id': 'a1',
        'site_id': 's1',
        'post_id': 'p1',
        'guard_id': null,
        'source': 'relief',
        'severity': 'red',
        'title': 'Puesto sin guarda',
        'detail': 'Garita: nadie recibió el puesto.',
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
  Map<String, dynamic> enCamino() => roja({'cover_state': 'en_camino', 'cover_name': 'Pedro', 'severity': 'yellow'});
  const pedro = {'user_id': 'u-pedro', 'name': 'Pedro', 'sent_name': 'Sahir', 'mine': false, 'can_replace': true};

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Espera (con reloj de verdad) a que aparezca algo que depende de guardar en el teléfono y de la respuesta del servidor.
  Future<void> hasta(WidgetTester t, Finder f) async {
    for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  void servidor({Object? onWay}) {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'supervisor'},
      ],
      'rpc/site_cover_options': {
        'sender': 'manager',
        'posts': [
          {'id': 'p1', 'name': 'Garita', 'on_way': onWay},
        ],
        'shifts': <Object>[],
      },
      'rpc/site_cover_candidates': [
        {'id': 'u-juan', 'name': 'Juan', 'assigned': true},
      ],
      'rpc/cover_arrival_minutes': 45,
    });
    addTearDown(FakeSupabase.answers.clear);
    addTearDown(FakeSupabase.failures.clear);
    addTearDown(FakeSupabase.sent.clear);
    addTearDown(() => FakeSupabase.allDown = null);
  }

  Future<void> pantalla(WidgetTester t, Widget child, {Size size = const Size(360, 900)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: w!),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ));
    await settle(t);
  }

  test('cuándo se ofrece "Cambiar a quien va"', () {
    expect(alertOffersReplace(enCamino(), 'supervisor'), isTrue);
    expect(alertOffersReplace(enCamino(), 'admin'), isTrue);
    expect(alertOffersReplace(enCamino(), 'monitor'), isTrue, reason: 'el servidor le dice si puede; si no, le explica por qué');
    expect(alertOffersReplace(roja(), 'supervisor'), isFalse, reason: 'nadie va: se ofrece cubrir, no cambiar');
    expect(alertOffersReplace(roja({'cover_state': 'tarde'}), 'supervisor'), isFalse, reason: 'no llegó: se ofrece cubrir otra vez');
    expect(alertOffersReplace(roja({'cover_state': 'cubierto'}), 'supervisor'), isFalse);
    expect(alertOffersReplace(roja({'cover_state': 'en_camino', 'case_state': 'closed'}), 'supervisor'), isFalse);
    // Nunca las dos a la vez.
    for (final st in [null, 'en_camino', 'tarde', 'cubierto']) {
      final a = roja({'cover_state': st});
      expect(alertOffersCover(a, 'supervisor') && alertOffersReplace(a, 'supervisor'), isFalse);
    }
  });

  for (final size in const [Size(360, 900), Size(1280, 900)]) {
    testWidgets('con Pedro en camino la alerta no ofrece cubrir: "Cambiar a quien va" pide confirmar con su nombre, a ${size.width.toInt()} px',
        (t) async {
      servidor(onWay: pedro);
      await pantalla(t, SiteAlertsCard(testRows: [enCamino()]), size: size);
      await t.tap(find.textContaining('Puesto sin guarda').first);
      await t.pumpAndSettle();
      expect(find.textContaining('Pedro ya va en camino'), findsOneWidget);
      expect(find.text('Voy a cubrir'), findsNothing);
      expect(find.text('Mandar a alguien'), findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Cambiar a quien va'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);

      // Dice que no: no se abre nada ni se manda nada.
      await t.tap(find.text('Cambiar a quien va'));
      await settle(t);
      expect(find.textContaining('Pedro ya va en camino. ¿Quiere reemplazarlo?'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      await t.tap(find.text('No, que siga'));
      await settle(t);
      expect(find.byType(TextField), findsNothing, reason: 'sin confirmar no se abre la ventana de cubrir');
      expect(FakeSupabase.sent['rpc/site_cover_open'], isNull);
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('confirmado el reemplazo, se guarda diciéndole al servidor que es un reemplazo', (t) async {
    servidor(onWay: pedro);
    await pantalla(t, SiteAlertsCard(testRows: [enCamino()]));
    await t.tap(find.textContaining('Puesto sin guarda').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Cambiar a quien va'));
    await settle(t);
    await t.tap(find.text('Sí, reemplazarlo'));
    await settle(t);
    expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cambiar a quien va')), findsOneWidget);
    await t.enterText(find.byType(TextField), 'A Pedro se le ponchó la llanta');
    await t.tap(find.text('Guardar'));
    await settle(t);
    final sent = FakeSupabase.sent['rpc/site_cover_open'] as Map?;
    expect(sent?['p_replace'], isTrue);
    expect(sent?['p_post'], 'p1');
    expect(find.text('Guardar'), findsNothing, reason: 'guardó: la ventana se cierra');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('si quien iba cubría el turno de un guarda, la ventana dice hasta qué hora cubre y no deja elegir otra', (t) async {
    servidor(onWay: pedro);
    final fin = DateTime.now().add(const Duration(hours: 3));
    ((FakeSupabase.answers['rpc/site_cover_options'] as Map)['posts'] as List).first['covers_until'] = fin.toUtc().toIso8601String();
    await pantalla(t, SiteAlertsCard(testRows: [enCamino()]));
    await t.tap(find.textContaining('Puesto sin guarda').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Cambiar a quien va'));
    await settle(t);
    await t.tap(find.text('Sí, reemplazarlo'));
    await settle(t);
    expect(find.textContaining('cuando termina el turno que se estaba cubriendo'), findsOneWidget);
    expect(find.text('Cambiar hora'), findsNothing, reason: 'la hora la pone el turno que se cubre: no se ofrece otra');
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('quien no puede cambiarlo no llega a la ventana de cubrir: se le dice quién va y quién lo mandó', (t) async {
    servidor(onWay: {...pedro, 'can_replace': false});
    await pantalla(t, SiteAlertsCard(testRows: [enCamino()]));
    await t.tap(find.textContaining('Puesto sin guarda').first);
    await t.pumpAndSettle();
    await t.tap(find.text('Cambiar a quien va'));
    await settle(t);
    expect(find.text('Pedro ya va en camino'), findsOneWidget);
    expect(find.textContaining('Lo mandó Sahir. Solo el supervisor del sitio o la administración pueden cambiarlo.'), findsOneWidget);
    expect(find.text('Sí, reemplazarlo'), findsNothing);
    expect(narrowTexts(t), isEmpty);
    await t.tap(find.text('Entendido'));
    await settle(t);
    expect(find.byType(TextField), findsNothing);
    expect(FakeSupabase.sent['rpc/site_cover_open'], isNull);
    await FakeSupabase.closeScreen(t);
  });

  // Dos tocan casi a la vez: al abrir no iba nadie, pero al guardar el servidor dice que ya va Pedro.
  for (final acepta in [true, false]) {
    testWidgets('dos a la vez: al segundo se le dice quién va al guardar y ${acepta ? 'confirma' : 'no confirma'}', (t) async {
      servidor();
      var intentos = 0;
      FakeSupabase.failures['rpc/site_cover_open'] = (Object? body) {
        intentos++;
        return (body as Map)['p_replace'] == true
            ? null
            : {'code': 'CV001', 'message': 'Pedro ya va en camino a cubrir este puesto.', 'hint': 'replace'};
      };
      await pantalla(t, SiteAlertsCard(testRows: [roja()]));
      await t.tap(find.text('Puesto sin guarda'));
      await t.pumpAndSettle();
      await t.tap(find.text('Voy a cubrir'));
      await settle(t);
      await t.enterText(find.byType(TextField), 'No llegó el relevo');
      await t.tap(find.text('Guardar'));
      await settle(t);
      expect(find.textContaining('Pedro ya va en camino a cubrir este puesto. ¿Quiere reemplazarlo?'), findsOneWidget);
      await t.tap(find.text(acepta ? 'Sí, reemplazarlo' : 'No, que siga'));
      await settle(t);
      if (acepta) {
        expect(intentos, 2);
        expect((FakeSupabase.sent['rpc/site_cover_open'] as Map?)?['p_replace'], isTrue);
        expect(find.text('Guardar'), findsNothing, reason: 'guardó: la ventana se cierra');
      } else {
        expect(intentos, 1, reason: 'sin confirmar no se vuelve a mandar');
        expect(find.descendant(of: find.byType(CoverSaveError), matching: find.textContaining('Pedro ya va en camino')), findsOneWidget,
            reason: 'queda dicho dentro de la ventana quién va');
      }
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('si el servidor dice que no puede cambiarlo, no se pregunta: el motivo queda dentro de la ventana', (t) async {
    servidor();
    const msg = 'Pedro ya va en camino a cubrir este puesto (lo mandó Sahir). Solo el supervisor del sitio o la administración pueden cambiarlo.';
    FakeSupabase.failures['rpc/site_cover_open'] = {'code': 'CV001', 'message': msg, 'hint': 'no'};
    await pantalla(t, SiteAlertsCard(testRows: [roja()]));
    await t.tap(find.text('Puesto sin guarda'));
    await t.pumpAndSettle();
    await t.tap(find.text('Voy a cubrir'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'No llegó el relevo');
    await t.tap(find.text('Guardar'));
    await settle(t);
    expect(find.text('Sí, reemplazarlo'), findsNothing);
    expect(find.descendant(of: find.byType(CoverSaveError), matching: find.text(msg)), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('ficha del sitio: con alguien en camino el botón es "Cambiar a quien va", y solo para quien puede', (t) async {
    servidor(onWay: pedro);
    await pantalla(t, SiteCoverButton(siteId: 's1', tick: 1, onCovered: () async {}));
    expect(find.text('Cubrir turno'), findsNothing);
    expect(find.text('Cambiar a quien va'), findsOneWidget);
    await t.tap(find.text('Cambiar a quien va'));
    await settle(t);
    expect(find.textContaining('Pedro ya va en camino. ¿Quiere reemplazarlo?'), findsOneWidget);
    await t.tap(find.text('No, que siga'));
    await settle(t);

    servidor(onWay: {...pedro, 'can_replace': false});
    await pantalla(t, SiteCoverButton(siteId: 's1', tick: 2, onCovered: () async {}));
    expect(find.text('Cubrir turno'), findsNothing);
    expect(find.text('Cambiar a quien va'), findsNothing, reason: 'un botón que no puede usar no se muestra');

    servidor();
    await pantalla(t, SiteCoverButton(siteId: 's1', tick: 3, onCovered: () async {}));
    expect(find.text('Cubrir turno'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('tarjeta de relevo: con Pedro en camino no ofrece "Voy a cubrir yo"; cambiarlo pide confirmar', (t) async {
    servidor();
    FakeSupabase.answers['rpc/relief_status'] = [
      {
        'post_id': 'p1', 'post_name': 'Garita', 'can_cover': true, 'on_way': pedro, 'guard_name': 'Guarda A',
        'expected_at': DateTime.now().toUtc().toIso8601String(), 'missing_name': 'Guarda B',
        'coverage': {'kind': 'stayed', 'started_at': DateTime.now().toUtc().toIso8601String(), 'decided': false, 'acked_name': null},
      },
    ];
    await pantalla(t, const ReliefSiteCard(siteId: 's1'));
    expect(find.text('Pedro ya va en camino a cubrir.'), findsOneWidget);
    expect(find.text('Voy a cubrir yo'), findsNothing);
    expect(narrowTexts(t), isEmpty);
    await t.tap(find.text('Cambiar a quien va'));
    await settle(t);
    expect(find.textContaining('Pedro ya va en camino. ¿Quiere reemplazarlo?'), findsOneWidget);
    await t.tap(find.text('Sí, reemplazarlo'));
    await settle(t);
    final sent = FakeSupabase.sent['rpc/relief_decide'] as Map?;
    expect(sent?['p_mode'], 'supervisor');
    expect(sent?['p_replace'], isTrue);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('tarjeta de relevo: en un puesto de dos con dos yendo salen los DOS nombres; con uno, ese; y quien no llegó a su hora va en su propia frase', (t) async {
    servidor();
    Map<String, dynamic> fila(List<Map<String, dynamic>> going, {Map<String, dynamic>? onWay, String kind = 'stayed', String? covering}) => {
          'post_id': 'p1', 'post_name': 'Garita', 'can_cover': true, 'on_way': onWay, 'going': going, 'guard_name': 'Guarda A',
          'expected_at': DateTime.now().toUtc().toIso8601String(), 'missing_name': 'Guarda B',
          'coverage': {'kind': kind, 'started_at': DateTime.now().toUtc().toIso8601String(), 'covering_name': covering, 'decided': false, 'acked_name': null},
        };
    // Dos yendo, cupo lleno: a quien habría que cambiar es Juan, pero se ven los dos.
    FakeSupabase.answers['rpc/relief_status'] = [
      fila([{'name': 'Sahir', 'late': false}, {'name': 'Juan', 'late': false}], onWay: {...pedro, 'name': 'Juan'}),
    ];
    await pantalla(t, const ReliefSiteCard(siteId: 's1'));
    expect(find.text('Sahir y Juan ya van en camino a cubrir.'), findsOneWidget);
    expect(find.text('Voy a cubrir yo'), findsNothing);
    expect(narrowTexts(t), isEmpty);
    await FakeSupabase.closeScreen(t);
    // Puesto de dos con uno yendo: queda lugar (on_way null), pero igual se ve quién va y se ofrece cubrir.
    FakeSupabase.answers['rpc/relief_status'] = [fila([{'name': 'Sahir', 'late': false}])];
    await pantalla(t, const ReliefSiteCard(siteId: 's1'));
    expect(find.text('Sahir ya va en camino a cubrir.'), findsOneWidget);
    expect(find.text('Voy a cubrir yo'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
    // El supervisor de la tarjeta y otro más: la línea de arriba dice Sahir y la de abajo, los dos.
    FakeSupabase.answers['rpc/relief_status'] = [
      fila([{'name': 'Sahir', 'late': true}, {'name': 'Juan', 'late': false}], kind: 'supervisor', covering: 'Sahir'),
    ];
    await pantalla(t, const ReliefSiteCard(siteId: 's1'));
    expect(find.text('Juan ya va en camino a cubrir. Sahir dijo que iba y no llegó a su hora.'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
    // Solo va el supervisor de la tarjeta: no se repite su nombre en otra línea.
    FakeSupabase.answers['rpc/relief_status'] = [fila([{'name': 'Sahir', 'late': false}], kind: 'supervisor', covering: 'Sahir')];
    await pantalla(t, const ReliefSiteCard(siteId: 's1'));
    expect(find.text('Sahir ya va en camino a cubrir.'), findsNothing);
    expect(find.textContaining('Sahir dijo que cubre'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  group('"No puedo llegar"', () {
    setUp(() async {
      CantArriveOutbox.resetForTest();
      SharedPreferences.setMockInitialValues({});
    });

    Map<String, dynamic> voy() => {
          'shift_id': 't9', 'site_id': 's1', 'site_name': 'Casa', 'for_name': null,
          'deadline': DateTime.now().add(const Duration(minutes: 30)).toUtc().toIso8601String(),
        };

    for (final app in [true, false]) {
      testWidgets('quien va en camino lo tiene, ${app ? 'en la app' : 'en la web'}, y avisa con el motivo en un toque', (t) async {
        servidor();
        FakeSupabase.answers['rpc/cover_cant_arrive'] = {'ok': true};
        await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: app));
        expect(find.text('No puedo llegar'), findsOneWidget);
        expect(narrowTexts(t), isEmpty);
        await t.tap(find.text('No puedo llegar'));
        await settle(t);
        for (final m in cantArriveReasons.values) {
          expect(find.text(m), findsOneWidget);
        }
        expect(narrowTexts(t), isEmpty);
        await t.tap(find.text('Avisar que no llego'));
        await hasta(t, find.text('Avisado'));
        final sent = FakeSupabase.sent['rpc/cover_cant_arrive'] as Map?;
        expect(sent?['p_shift'], 't9');
        expect(sent?['p_reason'], 'averia');
        expect(sent?['p_happened_at'], isNotNull, reason: 'lleva la hora del teléfono');
        expect((sent?['p_clock'] as Map?)?['sent'], isNotNull, reason: 'y con qué comprobarla si el reloj del teléfono está mal');
        expect(find.text('Avisado'), findsOneWidget);
        await t.tap(find.text('Entendido'));
        await settle(t);
        expect(CantArriveOutbox.waiting.value, isEmpty);
      });
    }

    testWidgets('"Otro motivo" exige escribir qué pasó; si se arrepiente no se manda nada', (t) async {
      servidor();
      await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: true));
      await t.tap(find.text('No puedo llegar'));
      await settle(t);
      await t.tap(find.text('Otro motivo'));
      await settle(t);
      await t.tap(find.text('Avisar que no llego'));
      await settle(t);
      expect(find.byKey(const Key('cant-arrive-error')), findsOneWidget);
      expect(FakeSupabase.sent['rpc/cover_cant_arrive'], isNull);
      await t.tap(find.text('Sí voy a llegar'));
      await settle(t);
      expect(FakeSupabase.sent['rpc/cover_cant_arrive'], isNull);
      expect(find.text('No puedo llegar'), findsOneWidget);
    });

    testWidgets('sin señal queda guardado, la pantalla lo dice y sale solo al volver', (t) async {
      servidor();
      FakeSupabase.allDown = {'code': '', 'message': 'sin red'};
      await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: true));
      await t.tap(find.text('No puedo llegar'));
      await settle(t);
      await t.tap(find.text('Emergencia'));
      await settle(t);
      await t.tap(find.text('Avisar que no llego'));
      await hasta(t, find.text('Guardado, sin señal'));
      expect(find.text('Guardado, sin señal'), findsOneWidget);
      await t.tap(find.text('Entendido'));
      await settle(t);
      expect(CantArriveOutbox.waiting.value, {'t9'});
      expect(find.text('No puedo llegar'), findsNothing, reason: 'no se le pide otra vez: su aviso está guardado');
      expect(find.textContaining('sale solo al volver la señal'), findsOneWidget);
      expect(narrowTexts(t), isEmpty);

      // Vuelve la señal.
      FakeSupabase.allDown = null;
      FakeSupabase.answers['rpc/cover_cant_arrive'] = {'ok': true};
      final refused = await t.runAsync(CantArriveOutbox.flush);
      await settle(t);
      expect(refused, isEmpty);
      expect((FakeSupabase.sent['rpc/cover_cant_arrive'] as Map?)?['p_reason'], 'emergencia');
      expect(CantArriveOutbox.waiting.value, isEmpty);
    });

    testWidgets('si el servidor no lo acepta, se le dice por qué y no queda esperando', (t) async {
      servidor();
      FakeSupabase.failures['rpc/cover_cant_arrive'] = {'code': '22023', 'message': 'Usted ya marcó su llegada. Para dejar el puesto use "Me voy".'};
      await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: true));
      await t.tap(find.text('No puedo llegar'));
      await settle(t);
      await t.tap(find.text('Avisar que no llego'));
      await hasta(t, find.text('El aviso no se registró'));
      expect(find.text('El aviso no se registró'), findsOneWidget);
      expect(find.textContaining('Usted ya marcó su llegada'), findsOneWidget);
      await t.tap(find.text('Entendido'));
      await settle(t);
      expect(CantArriveOutbox.waiting.value, isEmpty);
    });
  });
}
