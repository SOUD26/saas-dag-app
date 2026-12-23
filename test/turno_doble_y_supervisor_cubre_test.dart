//
import 'package:flutter/material.dart';
//
import 'package:flutter_test/flutter_test.dart';
//
import 'package:saas_dag_app/screens/guard/stay_on_post.dart';
import 'package:saas_dag_app/screens/supervisor/cover_active.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart';
import 'package:saas_dag_app/screens/supervisor/shift_cover.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Contrato de turnos v1.7: R16 "Sigo en el puesto" (turno doble) y R17 "Me voy" (quien cubre cuenta como el guarda).
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  final start = DateTime(2026, 12, 22, 18);
  final stay = [
    {
      'shift_id': 't2', 'site_id': 's1', 'post_id': 'p1',
      'starts_at': start.toUtc().toIso8601String(), 'ends_at': start.add(const Duration(hours: 12)).toUtc().toIso8601String(),
    },
  ];
  StayShift? at(DateTime now, {String site = 's1', String post = 'p1', List<DateTime> sent = const []}) =>
      stayShiftOf(stay, siteId: site, postId: post, now: now, confirmedAt: sent);

  group('Qué turno hay que confirmar', () {
    test('antes de empezar solo avisa; desde que empieza pide el toque', () {
      expect(at(start.subtract(const Duration(minutes: 10)))!.due(start.subtract(const Duration(minutes: 10))), isFalse);
      expect(at(start)!.due(start), isTrue);
    });
    test('en otro puesto o en otro sitio no se ofrece', () {
      expect(at(start, post: 'p2'), isNull);
      expect(at(start, site: 's2'), isNull);
    });
    test('confirmado sin señal: no se pide dos veces; el inicio del turno anterior no cuenta', () {
      final now = start.add(const Duration(minutes: 5));
      expect(at(now, sent: [start.add(const Duration(minutes: 1))]), isNull);
      expect(at(now, sent: [start.subtract(const Duration(hours: 12))]), isNotNull);
    });
    test('terminado el turno, o un servidor que no lo manda: nada', () {
      expect(at(start.add(const Duration(hours: 12))), isNull);
      expect(stayShiftOf(null, siteId: 's1', postId: 'p1', now: start), isNull);
    });
  });

  testWidgets('"Sigo en el puesto" cabe a 360 y 1280 px y se puede tocar', (t) async {
    var taps = 0;
    final s = at(start)!;
    await checkLayout(t, () => StayOnPostCard(shift: s, now: start, onConfirm: () => taps++), label: 'Sigo en el puesto', afterPump: (t) async {
      await t.tap(find.text('Sigo en el puesto'));
    });
    expect(taps, 2);
    await checkLayout(t, () => StayOnPostCard(shift: s, now: start.subtract(const Duration(minutes: 20)), onConfirm: () {}), label: 'Aviso previo',
        afterPump: (t) async {
      expect(find.textContaining('Sigue con otro turno en este puesto'), findsOneWidget);
    });
  });

  Map<String, dynamic> cover({bool alone = true, String? left}) => {
        'shift_id': 't9', 'site_id': 's1', 'site_name': 'Residencial Las Flores del Valle', 'post_id': 'p1', 'post_name': 'Garita principal',
        'since': start.toUtc().toIso8601String(), 'left_at': left, 'alone': alone,
      };

  testWidgets('Franja de quien cubre: cabe a 360 y 1280 px, dentro y fuera del sitio', (t) async {
    for (final left in [null, start.toUtc().toIso8601String()]) {
      await checkLayout(t, () => CoverActiveCard(item: cover(left: left), onLeave: () {}), label: 'Cubriendo', afterPump: (t) async {
        expect(find.textContaining(left == null ? 'Cuenta como el guarda del puesto' : 'no aparece en el sitio'), findsOneWidget);
      });
    }
  });

  testWidgets('Franja con un turno que no dice el puesto: no promete que cuenta', (t) async {
    final item = {...cover(), 'post_id': null, 'post_name': null, 'post_missing': true};
    await checkLayout(t, () => CoverActiveCard(item: item, onLeave: () {}), label: 'Sin puesto', afterPump: (t) async {
      expect(find.textContaining('no cuenta en ninguno'), findsOneWidget);
      expect(find.textContaining('Cuenta como el guarda'), findsNothing);
    });
  });

  Map<String, dynamic> onWay() => {
        'shift_id': 't9', 'site_id': 's1', 'site_name': 'Residencial Las Flores del Valle', 'for_name': 'Guarda de Prueba Con Nombre Largo',
        'deadline': DateTime.now().add(const Duration(minutes: 45)).toUtc().toIso8601String(),
      };

  testWidgets('En camino: en la app hay botón "Llegué al sitio"; en la web no, y dice por qué', (t) async {
    for (final app in [true, false]) {
      await checkLayout(t, () => CoverPendingCard(item: onWay(), onArrive: () {}, button: app), label: 'Va a cubrir', afterPump: (t) async {
        expect(find.text('Llegué al sitio'), app ? findsOneWidget : findsNothing);
        expect(find.textContaining('se marca sola al entrar al sitio'), findsOneWidget);
        expect(find.textContaining('desde la app del teléfono'), app ? findsNothing : findsOneWidget);
      });
    }
  });

  testWidgets('Llegada no aceptada: dice por qué y qué hacer, y cabe en pantalla', (t) async {
    const msg = 'La llegada no se marcó: su teléfono no logra ubicarlo y este sitio exige GPS. Encienda la ubicación, salga a cielo '
        'abierto y toque otra vez. Si ya está en el puesto y sigue fallando, llame a la administración.';
    await checkLayout(t, () => Builder(builder: (c) => TextButton(onPressed: () => coverNotArrived(c, msg), child: const Text('Probar'))),
        label: 'Probar', afterPump: (t) async {
      await t.tap(find.text('Probar'));
      await t.pumpAndSettle();
      expect(find.textContaining('llame a la administración'), findsOneWidget);
      await t.tap(find.text('Entendido'));
      await t.pumpAndSettle();
      expect(find.text('La llegada no quedó marcada'), findsNothing);
    });
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, bool alone) async {
    FakeSupabase.answers['rpc/my_cover_active'] = [cover(alone: alone)];
    FakeSupabase.answers['rpc/my_cover_pending'] = [];
    addTearDown(FakeSupabase.answers.clear);
    addTearDown(FakeSupabase.failures.clear);
    // Los avisos se dibujan en la capa de encima, igual que en la app (`main.dart`).
    await t.pumpWidget(MaterialApp(builder: (c, child) => TopLayer(child: child!), home: const Scaffold(body: CoverActiveBanner())));
    await settle(t);
    await t.tap(find.text('Me voy'));
    await settle(t);
  }

  testWidgets('"Me voy" sin relevo: avisa que el puesto queda solo, y al confirmar la franja se va', (t) async {
    await open(t, true);
    expect(find.textContaining('el puesto queda sin nadie'), findsOneWidget);
    FakeSupabase.answers['rpc/my_cover_active'] = [];
    await t.tap(find.text('Me voy').last);
    await settle(t);
    expect(find.textContaining('Está cubriendo'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Dice que cubre y luego llega: "Va a cubrir" cambia a "Está cubriendo" sin tocar nada', (t) async {
    FakeSupabase.answers['rpc/my_cover_active'] = [];
    FakeSupabase.answers['rpc/my_cover_pending'] = [onWay()];
    addTearDown(FakeSupabase.answers.clear);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: CoverActiveBanner())));
    await settle(t);
    expect(find.textContaining('Va a cubrir'), findsOneWidget);
    FakeSupabase.answers['rpc/my_cover_active'] = [cover()];
    FakeSupabase.answers['rpc/my_cover_pending'] = [];
    coverChanged.value++;
    await settle(t);
    expect(find.textContaining('Va a cubrir'), findsNothing);
    expect(find.textContaining('Está cubriendo'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Ficha del sitio: "Cubrir turno" solo aparece si hay un puesto sin guarda', (t) async {
    addTearDown(FakeSupabase.answers.clear);
    for (final alone in [false, true]) {
      FakeSupabase.answers['rpc/site_cover_options'] = {
        'shifts': [],
        'posts': alone ? [{'id': 'p1', 'name': 'Garita'}] : [],
      };
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SiteCoverButton(siteId: 's1', tick: alone, onCovered: () async {}))));
      await settle(t);
      expect(find.text('Cubrir turno'), alone ? findsOneWidget : findsNothing);
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('"Me voy" con el relevo ahí: queda libre. "Me quedo" no cambia nada', (t) async {
    await open(t, false);
    expect(find.textContaining('Usted queda libre'), findsOneWidget);
    await t.tap(find.text('Me quedo'));
    await settle(t);
    expect(find.textContaining('Está cubriendo'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('El servidor rechaza "Me voy": lo dice y la franja sigue', (t) async {
    await open(t, true);
    FakeSupabase.failures['rpc/shift_cover_leave'] = {'code': '42501', 'message': 'Usted no está cubriendo este turno.'};
    await t.tap(find.text('Me voy').last);
    await settle(t);
    expect(find.text('Usted no está cubriendo este turno.'), findsOneWidget);
    expect(find.textContaining('Está cubriendo'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });
}
