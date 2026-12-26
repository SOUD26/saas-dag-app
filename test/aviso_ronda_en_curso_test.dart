import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/aviso_ronda_en_curso.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

// C19 de docs/disenos/ronda-completa.md: quien agrega, quita o pasa de puesto un punto con una ronda en curso ve quién la hace y cuánto
// lleva antes de guardar. "Volver" no guarda; sin señal tampoco, y lo dice.

Map<String, dynamic> _punto(String id, String nombre, String? puesto, {bool activo = true}) =>
    {'id': id, 'name': nombre, 'instructions': null, 'code': 'CODIGO$id', 'active': activo, 'post_id': puesto};

Map<String, dynamic> _ronda({String? post = 'g', String? nombre = 'Garita', String? guarda = 'Beto', int leidos = 2, int total = 3, bool vencida = false}) =>
    {'id': 'r$post', 'zoned': post != null, 'post_id': post, 'post': nombre, 'guarda': guarda, 'leidos': leidos, 'total': total, 'vencida': vencida};

const _antes = {'a': 'g', 'b': 'g', 'c': 'g', 'p': 'pa'};
const _sinC = {'a': 'g', 'b': 'g', 'p': 'pa'};

void main() {
  group('C19 qué rondas toca el cambio y qué se dice', () {
    test('quitar, agregar o pasar de puesto un punto: dice quién y cuánto lleva', () {
      for (final despues in [
        _sinC,
        {..._antes, 'nuevo': 'g'},
        {..._antes, 'c': 'pa'},
      ]) {
        final a = avisoRondaEnCurso([_ronda()], _antes, despues)!;
        expect(a.titulo, 'Beto está haciendo una ronda');
        expect(a.renglones.single,
            'Lleva 2 de 3 puntos y la termina con los que tenía. Si le falta alguno, se avisará. Su cambio vale desde la ronda siguiente.');
      }
    });

    test('sin ronda, con la de otro puesto o si solo cambia un nombre: no sale', () {
      expect(avisoRondaEnCurso([], _antes, _sinC), isNull);
      expect(avisoRondaEnCurso([_ronda(post: 'pa', nombre: 'Patio')], _antes, _sinC), isNull);
      expect(avisoRondaEnCurso([_ronda()], _antes, Map.of(_antes)), isNull);
    });

    test('con una sola ronda por sitio, pasar un punto de puesto no la toca y quitarlo sí', () {
      final sitio = [_ronda(post: null, nombre: null)];
      expect(avisoRondaEnCurso(sitio, _antes, {..._antes, 'c': 'pa'}), isNull);
      expect(avisoRondaEnCurso(sitio, _antes, _sinC)!.titulo, 'Beto está haciendo una ronda');
    });

    test('puesto sin guarda en ese momento: lo dice sin nombre', () {
      final a = avisoRondaEnCurso([_ronda(guarda: null)], _antes, _sinC)!;
      expect(a.titulo, 'Hay una ronda en curso en Garita, sin guarda en este momento');
      expect(a.renglones.single,
          'Lleva 2 de 3 puntos. Quien reciba el puesto la termina con los que tenía. Su cambio vale desde la ronda siguiente.');
    });

    test('la que ya venció y aún no se cierra', () {
      expect(avisoRondaEnCurso([_ronda(vencida: true)], _antes, _sinC)!.titulo, 'La ronda de Beto aún no se cierra');
      expect(avisoRondaEnCurso([_ronda(vencida: true, guarda: null)], _antes, _sinC)!.titulo, 'Hay una ronda en Garita que aún no se cierra');
    });

    test('varias: un renglón por cada ronda que el cambio toca', () {
      final a = avisoRondaEnCurso([
        _ronda(),
        _ronda(post: 'pa', nombre: 'Patio', guarda: 'Juan', leidos: 0, total: 1),
        _ronda(post: 'x', nombre: 'Azotea', guarda: 'Ana'),
      ], _antes, {..._antes, 'c': 'pa'})!;
      expect(a.titulo, 'Hay 2 rondas en curso');
      expect(a.renglones.take(2), ['Garita: Beto, 2 de 3 puntos', 'Patio: Juan, 0 de 1 punto']);
      expect(a.renglones, hasLength(3));
    });
  });

  group('C19 en la pantalla de Rondas', () {
    setUpAll(FakeSupabase.start);
    setUp(() {
      FakeSupabase.failures.clear();
      FakeSupabase.sent.clear();
      FakeSupabase.answers
        ..clear()
        ..['patrol_points'] = [_punto('a', 'Portón', 'g'), _punto('b', 'Piscina', 'g'), _punto('c', 'Bodega', 'g')]
        ..['site_posts'] = [{'id': 'g', 'name': 'Garita'}, {'id': 'pa', 'name': 'Patio'}]
        ..['patrol_settings'] = [{'enabled': true, 'by_zone': true, 'method': 'qr', 'every_minutes': 120, 'window_minutes': 30}]
        ..['rpc/patrol_status'] = {'en_curso': [_ronda()]};
    });

    Future<void> abrir(WidgetTester t) async {
      t.view.physicalSize = const Size(900, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(theme: buildTheme(), home: const PatrolPage(siteId: 's', siteName: 'Casa')));
      await t.pumpAndSettle();
    }

    Future<void> menu(WidgetTester t, String punto, String opcion) async {
      final fila = find.ancestor(of: find.text(punto), matching: find.byType(ListTile)).first;
      await t.tap(find.descendant(of: fila, matching: find.byType(PopupMenuButton<String>)));
      await t.pumpAndSettle();
      await t.tap(find.text(opcion).last);
      await t.pumpAndSettle();
    }

    final botonGuardar = find.descendant(of: find.byType(AlertDialog), matching: find.text('Guardar'));

    testWidgets('"Volver" no guarda y "Guardar" sí', (t) async {
      await abrir(t);
      await menu(t, 'Bodega', 'Desactivar');
      expect(find.text('Beto está haciendo una ronda'), findsOneWidget);
      await t.tap(find.text('Volver'));
      await t.pumpAndSettle();
      expect(FakeSupabase.sent.containsKey('rpc/save_patrol_points'), isFalse);
      expect(find.text('Punto desactivado'), findsNothing);

      await menu(t, 'Bodega', 'Desactivar');
      await t.tap(botonGuardar);
      await t.pumpAndSettle();
      final enviado = (FakeSupabase.sent['rpc/save_patrol_points'] as Map)['p_points'] as List;
      expect([for (final p in enviado) if (p['active'] == false) p['id']], ['c']);
      expect(find.text('Punto desactivado'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si no se pudo preguntar, no guarda y lo dice', (t) async {
      FakeSupabase.failures['rpc/patrol_status'] = (Object? _) => throw Exception('sin señal');
      await abrir(t);
      await menu(t, 'Bodega', 'Desactivar');
      expect(find.text('No se pudo guardar. Revise la señal e intente otra vez.'), findsOneWidget);
      expect(FakeSupabase.sent.containsKey('rpc/save_patrol_points'), isFalse);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('el QR de un punto quitado dice que aún sirve para terminar la ronda que lo tenía', (t) async {
      FakeSupabase.answers['patrol_points'] = [_punto('a', 'Portón', 'g'), _punto('c', 'Bodega', 'g', activo: false)];
      await abrir(t);
      await menu(t, 'Bodega', 'Ver QR');
      expect(find.text('Punto desactivado: ya no sale en rondas nuevas. Su QR solo sirve para terminar una ronda que ya lo tenía.'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('sin ronda en curso guarda sin preguntar nada', (t) async {
      FakeSupabase.answers['rpc/patrol_status'] = {'en_curso': []};
      await abrir(t);
      await menu(t, 'Bodega', 'Desactivar');
      expect(find.byType(AlertDialog), findsNothing);
      expect(FakeSupabase.sent.containsKey('rpc/save_patrol_points'), isTrue);
      expect(find.text('Punto desactivado'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  testWidgets('el aviso cabe en teléfono y en computadora', (t) async {
    final aviso = avisoRondaEnCurso([
      _ronda(nombre: 'Fase 3 con un nombre de puesto bastante largo', guarda: 'Guillermo Alejandro Pérez de la Cruz'),
      _ronda(post: 'pa', nombre: 'Patio', guarda: null),
    ], _antes, {..._antes, 'c': 'pa'})!;
    await checkLayout(
      t,
      () => Theme(
        data: buildTheme(),
        child: Builder(
          builder: (ctx) => TextButton(onPressed: () => confirmarRondaEnCurso(ctx, aviso), child: const Text('abrir')),
        ),
      ),
      label: 'Aviso de ronda en curso',
    );
    await t.tap(find.text('abrir'));
    await t.pumpAndSettle();
    expect(find.text('Hay 2 rondas en curso'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
