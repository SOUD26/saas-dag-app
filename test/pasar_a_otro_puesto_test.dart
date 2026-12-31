import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/shift_form.dart';
import 'package:saas_dag_app/screens/sites/post_move.dart';
import 'package:saas_dag_app/screens/sites/post_state.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show settle, show, texts;

/// Quien manda pasa a un guarda a otro puesto (docs/disenos/el-puesto-lo-cambia-quien-manda.md, regla base 3): lo que lee y lo que se
/// envía. Quién puede y qué pasa lo prueba `supabase/tests/el_puesto_lo_cambia_quien_manda.sql`.
void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    Clock.setFromDb(null);
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.asked.clear();
  });

  final now = DateTime.now();
  final since = now.subtract(const Duration(hours: 2)).toUtc().toIso8601String();
  Map<String, dynamic> who(String name) => {'guard_id': name, 'name': name, 'since': since, 'cover': false};
  Map<String, dynamic> leo({bool can = true, String shiftPost = 'p1', bool shift = true}) => {
        'guard_id': 'g1', 'name': 'Leo', 'post_id': 'p1', 'post': 'Garita', 'since': since, 'counts': true,
        'duty': {
          'shift': shift
              ? {'id': 't1', 'post_id': shiftPost, 'can_move': can, 'starts_at': since, 'ends_at': now.add(const Duration(hours: 5)).toUtc().toIso8601String(), 'started_at': since, 'diff_min': 0, 'grace': 10, 'block_days': 1}
              : null
        },
      };
  Map<String, dynamic> post(String id, String name, {String? guard}) =>
      {...Respuesta.estado(name, guard == null ? 'empty' : 'occupied', guard == null ? 'orange' : 'ok', gente: [if (guard != null) who(guard)]), 'post_id': id};
  List<PostState> posts(List<Map<String, dynamic>> p) => [for (final x in p) PostState(x)];
  final two = posts([post('p1', 'Garita', guard: 'Leo'), post('p2', 'Portón')]);
  final three = posts([post('p1', 'Garita', guard: 'Leo'), post('p2', 'Portón', guard: 'Juan'), post('p3', 'Bodega')]);
  const swapText = 'Portón es de Juan a esa hora. ¿Los intercambia?';

  bool? changed;
  Future<void> open(WidgetTester t, Map<String, dynamic> g, List<PostState> p) async {
    changed = null;
    await show(t, Builder(builder: (c) => TextButton(onPressed: () async => changed = await moveGuard(c, g, p), child: const Text('abrir'))), size: const Size(360, 800), page: false);
    await t.tap(find.text('abrir'));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text).last);
    await settle(t);
    expect(t.takeException(), isNull);
  }

  test('solo se ofrece con turno y permiso, y nunca el puesto de su turno', () {
    expect(movableShift(leo()), 't1');
    expect(movableShift(leo(can: false)), isNull);
    expect(movableShift(leo(shift: false)), isNull);
    expect([for (final p in postsToMove(leo(), three)) p.name], ['Portón', 'Bodega']);
    // Ya lo pasaron a Portón y sigue en Garita: se le puede devolver, y se dice a dónde tiene que ir.
    expect([for (final p in postsToMove(leo(shiftPost: 'p2'), three)) p.name], ['Garita', 'Bodega']);
    expect(movingTo(leo(shiftPost: 'p2'), three), 'Portón');
    expect(movingTo(leo(), three), isNull);
  });

  testWidgets('puesto vacío: dice qué pasa, y solo cambia al confirmar', (t) async {
    final rings = now.add(const Duration(minutes: 5));
    FakeSupabase.answers['rpc/post_move'] = {'how': 'moved', 'rings_at': rings.toUtc().toIso8601String()};
    await open(t, leo(), two);
    expect(
        find.text('Leo pasa de Garita a Portón. Al cambiarlo verá hasta qué hora tiene para recibirlo: si no, Portón va a sonar. '
            'Garita queda sin guarda cuando salga y también suena si nadie lo recibe.'),
        findsOneWidget);
    await tap(t, 'No cambiar');
    expect(FakeSupabase.asked, isNot(contains('rpc/post_move')));
    expect(changed, isFalse);
    await tap(t, 'abrir');
    await tap(t, 'Cambiar');
    expect(FakeSupabase.sent['rpc/post_move'], {'p_shift': 't1', 'p_post': 'p2', 'p_swap': false});
    expect(find.text('Listo. A Leo le llegó el aviso. Si a las ${timeOf(rings)} no ha recibido Portón, va a sonar.'), findsOneWidget);
    expect(changed, isTrue);
  });

  testWidgets('el puesto es de otro: pregunta, "Escoger otro" vuelve a la lista e "Intercambiar" los cambia', (t) async {
    FakeSupabase.failures['rpc/post_move'] =
        (Object? body) => (body as Map)['p_swap'] == true ? null : {'code': 'PM001', 'message': swapText};
    FakeSupabase.answers['rpc/post_move'] = {'how': 'swapped', 'rings_at': null};
    await open(t, leo(), three);
    expect(find.text('¿A qué puesto pasa Leo?'), findsOneWidget);
    await tap(t, 'Portón');
    expect(find.textContaining('Portón lo tiene Juan.'), findsOneWidget);
    await tap(t, 'Cambiar');
    expect(find.text(swapText), findsOneWidget);
    await tap(t, 'Escoger otro');
    expect(find.text('¿A qué puesto pasa Leo?'), findsOneWidget);
    await tap(t, 'Portón');
    await tap(t, 'Cambiar');
    await tap(t, 'Intercambiar');
    expect(FakeSupabase.sent['rpc/post_move'], {'p_shift': 't1', 'p_post': 'p2', 'p_swap': true});
    expect(find.text('Listo. A los dos les llegó el aviso.'), findsOneWidget);
    expect(changed, isTrue);
  });

  testWidgets('el servidor dice que no: se lee por qué y qué hacer', (t) async {
    const why = 'A Leo lo está cubriendo Eva en Garita. Se puede cambiar cuando Leo reciba el puesto.';
    FakeSupabase.failures['rpc/post_move'] = {'code': '22023', 'message': why};
    await open(t, leo(), two);
    await tap(t, 'Cambiar');
    expect(find.text(why), findsOneWidget);
    expect(find.text('No se cambió'), findsOneWidget);
  });

  testWidgets('en la ficha del guarda de turno: el botón con permiso; sin permiso, no', (t) async {
    for (final can in [true, false]) {
      final site = {
        'id': 's1', 'name': 'Casa', 'posts': 2, 'pending_alerts': 0, 'pending_red': 0,
        'post_states': [post('p1', 'Garita', guard: 'Leo'), post('p2', 'Portón')], 'on_duty': [leo(can: can, shiftPost: can ? 'p1' : 'p2')],
      };
      await show(t, SiteDetailsPanel(key: ValueKey(can), site: site, onOpen: (_) {}), size: const Size(360, 1600), page: false);
      await t.tap(find.textContaining('Leo · Garita'));
      await settle(t);
      expect(t.takeException(), isNull);
      expect(find.text('Cambiar de puesto'), can ? findsOneWidget : findsNothing);
      expect(find.text('Portón. Todavía no lo recibe.'), can ? findsNothing : findsOneWidget);
      Navigator.of(t.element(find.text('En el puesto desde'))).pop();
      await settle(t);
    }
  });

  testWidgets('administración: de un turno que cambió de puesto solo se toca la hora de salida, y dice por qué', (t) async {
    final panel = AdminData(
      companyId: 'c1', clients: const [], assign: const {}, verifs: const [], shifts: const [], staff: const [],
      guards: const [AGuard('g1', 'Leo', true)], sites: const [ASite(id: 's1', name: 'Casa', radius: 50, active: true)],
    );
    FakeSupabase.answers['site_posts'] = [{'id': 'p1', 'name': 'Garita'}, {'id': 'p2', 'name': 'Portón'}];
    dynamic body;
    FakeSupabase.saves['shifts'] = (b, _) => body = b;
    final x = AShift.fromRow({
      'shift_id': 't2', 'site_id': 's1', 'guard_id': 'g1', 'post_id': 'p2', 'moved': true,
      'starts_at': '2026-12-30T12:00:00Z', 'ends_at': '2026-12-31T00:00:00Z',
    });
    await show(t, Builder(builder: (c) => TextButton(onPressed: () => showShiftDialog(c, panel, 'c1', () async {}, existing: x), child: const Text('abrir'))), size: const Size(360, 800), page: false);
    await tap(t, 'abrir');
    expect(texts(t), contains('Este turno ya cambió de puesto a media jornada: aquí solo se cambia la hora de salida, o se cancela lo que falta.'));
    expect(t.widgetList<DropdownButtonFormField<String>>(find.byType(DropdownButtonFormField<String>)).every((f) => f.onChanged == null), isTrue);
    expect([for (final b in t.widgetList<OutlinedButton>(find.byType(OutlinedButton))) b.onPressed != null], [false, false, true, true]);
    await tap(t, 'Guardar');
    expect((body as Map).keys.toSet(), {'ends_at', 'updated_at'});
  });
}
