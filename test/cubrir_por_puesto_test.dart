//
import 'package:flutter/material.dart';
//
import 'package:flutter_test/flutter_test.dart';
//
import 'package:saas_dag_app/screens/supervisor/shift_cover.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';

/// "Voy a cubrir" va por puesto (contrato de turnos R15): desde la alerta de la Garita nunca se ofrece ni se abre el turno
/// del Portón, y desde la ficha del sitio con dos puestos siempre se dice a cuál va.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  final start = DateTime.now().subtract(const Duration(hours: 1)).toUtc();
  Map<String, Object> shift(String id, String guard, String post, String name) => {
        'shift_id': id, 'guard': guard, 'post_id': post, 'post': name, 'state': 'sin_llegada',
        'starts_at': start.toIso8601String(), 'ends_at': start.add(const Duration(hours: 8)).toIso8601String(),
      };
  const garita = {'id': 'p1', 'name': 'Garita'};
  const porton = {'id': 'p2', 'name': 'Portón'};

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, {String? postId, required List<Map<String, Object?>> posts, required List<Map<String, Object>> shifts}) async {
    FakeSupabase.answers.addAll({
      'profiles': [
        {'role': 'supervisor'},
      ],
      'rpc/site_cover_options': {'posts': posts, 'shifts': shifts},
      'rpc/site_cover_candidates': [],
      'rpc/shift_cover_candidates': [],
      'rpc/cover_arrival_minutes': 45,
    });
    t.view.physicalSize = const Size(360, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(FakeSupabase.answers.clear);
    await t.pumpWidget(MaterialApp(
      // Los avisos se dibujan en la capa de encima, igual que en la app (`main.dart`).
      builder: (c, child) => TopLayer(child: child!),
      home: Scaffold(
        body: Builder(
          builder: (c) => TextButton(onPressed: () => showSiteCoverPicker(c, 's1', postId: postId), child: const Text('abrir')),
        ),
      ),
    ));
    await t.tap(find.text('abrir'));
    await settle(t);
  }

  testWidgets('alerta de la Garita, con el único turno en el Portón: cubre la Garita, no ese turno', (t) async {
    await open(t, postId: 'p1', posts: [garita, porton], shifts: [shift('t2', 'Guarda B', 'p2', 'Portón')]);
    expect(find.text('Cubrir Garita'), findsOneWidget);
    expect(find.textContaining('Guarda B'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('alerta del Portón: abre directo el turno del Portón', (t) async {
    await open(t, postId: 'p2', posts: [garita, porton], shifts: [
      shift('t1', 'Guarda A', 'p1', 'Garita'),
      shift('t2', 'Guarda B', 'p2', 'Portón'),
    ]);
    expect(find.text('Cubrir Portón'), findsOneWidget);
    expect(find.textContaining('Turno de Guarda B'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('ficha del sitio con dos puestos: se elige, aunque haya un solo turno', (t) async {
    await open(t, posts: [garita, porton], shifts: [shift('t2', 'Guarda B', 'p2', 'Portón')]);
    expect(find.textContaining('Portón · '), findsOneWidget);
    await t.tap(find.text('Garita está sin guarda'));
    await settle(t);
    expect(find.text('Cubrir Garita'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('sitio con un puesto o ninguno: igual que antes, sin pasos de más', (t) async {
    await open(t, posts: [garita], shifts: [shift('t1', 'Guarda A', 'p1', 'Garita')]);
    expect(find.textContaining('Turno de Guarda A'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
    await open(t, posts: [{'id': null, 'name': null}], shifts: []);
    expect(find.text('Cubrir el sitio sin guarda'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('sin ninguna alerta de puesto solo: no hay nada que cubrir, y lo dice (R17)', (t) async {
    await open(t, posts: [], shifts: []);
    expect(find.textContaining('no hay nada que cubrir'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await FakeSupabase.closeScreen(t);
  });
}
