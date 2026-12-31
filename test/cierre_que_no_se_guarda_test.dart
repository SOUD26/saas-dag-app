import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_fault.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show settle;

/// Lo que se escribe en un caso no se pierde si el sistema no lo guardó (regla base 33): la ventana sigue abierta, lo dice y deja
/// repetir. El 30 dic se cerraba primero y guardaba después: con la base lenta, la nota se perdía y nadie se enteraba.
void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.asked.clear();
  });

  const admin = AlertFault(decides: true, clears: true);
  bool? saved;

  Future<void> open(WidgetTester t, Future<bool> Function(BuildContext) flow, {Size size = const Size(360, 800)}) async {
    saved = null;
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: child!),
      home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () async => saved = await flow(c), child: const Text('abrir')))),
    ));
    await t.tap(find.text('abrir'));
    await settle(t);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text).last);
    await t.tap(find.text(text).last);
    await settle(t);
  }

  Future<void> write(WidgetTester t, String text) => t.enterText(find.byType(TextField).last, text);

  const slow = {'code': '57014', 'message': 'canceling statement due to statement timeout'};

  final flows = <(String, String, Future<bool> Function(BuildContext), List<String>)>[
    ('cerrar', 'case_close', (c) => closeCaseFlow(c, 'a1', hasGuard: true, rule: admin), ['Justificada']),
    ('pasar al administrador', 'case_escalate', (c) => escalateCaseFlow(c, 'a1'), []),
    ('reabrir', 'case_reopen', (c) => reopenCaseFlow(c, 'a1'), []),
    ('cambiar el resultado', 'case_change', (c) => changeCaseFlow(c, 'a1', hasGuard: true, outcome: 'justified'), []),
    ('decidir la consecuencia', 'case_consequence_set', (c) => consequenceFlow(c, 'a1', initialKind: 'verbal'), []),
  ];

  for (final (name, fn, flow, taps) in flows) {
    testWidgets('$name: si no se guardó, lo dice, conserva lo escrito y se puede repetir', (t) async {
      FakeSupabase.answers['alerts'] = [
        {'id': 'a1', 'alert_card': {'fault': {'decides': true, 'clears': true}}},
      ];
      FakeSupabase.failures['rpc/$fn'] = slow;
      await open(t, flow);
      for (final x in taps) {
        await tap(t, x);
      }
      await write(t, 'Llegó tarde por el bus');
      await tap(t, 'Guardar');
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('No se guardó. El sistema no respondió. Lo que escribió sigue aquí: toque el botón otra vez.'), findsOneWidget);
      expect(find.textContaining('canceling'), findsNothing);
      expect(find.text('Llegó tarde por el bus'), findsOneWidget);
      expect(saved, isNull);

      await t.tapAt(const Offset(5, 5)); // un toque fuera no tira lo escrito
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      FakeSupabase.failures.clear();
      await tap(t, 'Guardar');
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(saved, isTrue);
      expect('${FakeSupabase.sent['rpc/$fn']}', contains('Llegó tarde por el bus'));
      await FakeSupabase.closeScreen(t);
    });
  }

  testWidgets('lo que rechaza una regla se lee con las palabras de la base, y se puede cancelar', (t) async {
    FakeSupabase.failures['rpc/case_close'] = {'code': '22023', 'message': 'el caso ya está cerrado'};
    await open(t, (c) => closeCaseFlow(c, 'a1', hasGuard: true, rule: admin));
    await tap(t, 'Justificada');
    await write(t, 'Todo bien');
    await tap(t, 'Guardar');
    expect(find.text('No se guardó. El caso ya está cerrado.'), findsOneWidget);
    await tap(t, 'Cancelar');
    await t.pumpAndSettle();
    expect(saved, isFalse);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('mientras guarda no se cierra ni se manda dos veces', (t) async {
    final answer = Completer<Object?>();
    FakeSupabase.answers['rpc/case_escalate'] = answer.future;
    await open(t, (c) => escalateCaseFlow(c, 'a1'));
    await write(t, 'No contesta');
    await tap(t, 'Guardar');
    await t.tap(find.text('Guardando…'));
    await t.tap(find.text('Cancelar'));
    await t.binding.handlePopRoute(); // el botón Atrás del teléfono
    await settle(t);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(FakeSupabase.asked.where((x) => x == 'rpc/case_escalate'), hasLength(1));
    answer.complete(null);
    await settle(t);
    await t.pumpAndSettle();
    expect(saved, isTrue);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('sin respuesta a tiempo no dice que no se guardó: no se sabe', (t) async {
    FakeSupabase.answers['rpc/case_escalate'] = Future<Object?>.error(TimeoutException('x'))..ignore();
    await open(t, (c) => escalateCaseFlow(c, 'a1'));
    await write(t, 'No contesta');
    await tap(t, 'Guardar');
    expect(find.textContaining('no se sabe si se guardó'), findsOneWidget);
    expect(find.text('No contesta'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  for (final size in const [Size(360, 800), Size(1280, 800)]) {
    testWidgets('el aviso se lee completo a ${size.width.toInt()}', (t) async {
      FakeSupabase.failures['rpc/case_escalate'] = slow;
      await open(t, (c) => escalateCaseFlow(c, 'a1'), size: size);
      await write(t, 'No contesta');
      await tap(t, 'Guardar');
      expect(t.takeException(), isNull);
      expect(narrowTexts(t), isEmpty);
      await FakeSupabase.closeScreen(t);
    });
  }
}
