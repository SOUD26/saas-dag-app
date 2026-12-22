import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/panic/panic_open_banner.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

/// Franja roja fija de pánico abierto (Isaac, 2026-12-21: en Alertas del administrador el pánico se perdía
/// entre el texto y había que buscarlo).
void main() {
  Map<String, dynamic> panic(String id, {String? attended, String? role = 'supervisor', String? arrived, bool closed = false, String at = '2026-12-21T21:45:00Z'}) => {
        'id': id,
        'sender_name': 'Isaac Guarda',
        'created_at': at,
        'happened_at': at,
        'attended_at': attended == null ? null : at,
        'attended_name': attended,
        'attended_role': attended == null ? null : role,
        'help_arrived_at': arrived == null ? null : at,
        'help_arrived_name': arrived,
        'closed_at': closed ? at : null,
        'sites': {'name': 'Casa'},
      };

  test('el estado sale de la misma lectura que ve el guarda', () {
    expect(PanicHelpStatus.fromRow(panic('a')).forStaff, 'SIN ATENDER');
    expect(PanicHelpStatus.fromRow(panic('a', attended: 'Sahir Lopez')).forStaff, 'ATENDIDO (Sahir Lopez va en camino)');
    expect(PanicHelpStatus.fromRow(panic('a', attended: 'Sahir Lopez', arrived: 'Sahir Lopez')).forStaff, 'AYUDA EN EL SITIO (Sahir Lopez)');
  });

  test('monitoreo atiende a distancia: ni la franja ni quien envió leen "va en camino"', () {
    final st = PanicHelpStatus.fromRow(panic('a', attended: 'Marta Central', role: 'monitoreo'));
    expect(st.forStaff, 'ATENDIDO A DISTANCIA (Marta Central)');
    final (head, detail) = st.text(queued: false);
    expect('$head $detail'.toLowerCase(), isNot(contains('camino')));
    expect(detail, isNot(contains('va hacia usted')));
    expect(detail, contains('Marta Central'));
    // sin saber el rol (base vieja) tampoco se afirma
    expect(PanicHelpStatus.fromRow(panic('a', attended: 'X', role: null)).forStaff, 'ATENDIDO (X)');
  });

  test('primero el que nadie atiende; el cerrado no sale', () {
    final l = PanicOpenBanner.sortForBanner([
      panic('llegó', attended: 'S', arrived: 'S', at: '2026-12-21T21:50:00Z'),
      panic('cerrado', closed: true, at: '2026-12-21T21:55:00Z'),
      panic('camino', attended: 'S', at: '2026-12-21T21:52:00Z'),
      panic('viejo', at: '2026-12-21T21:40:00Z'),
      panic('nuevo', at: '2026-12-21T21:45:00Z'),
    ]);
    expect([for (final e in l) e['id']], ['nuevo', 'viejo', 'camino', 'llegó']);
  });

  Future<void> pump(WidgetTester t, List<Map<String, dynamic>> rows, {void Function(Map<String, dynamic>)? onOpen, double width = 360}) async {
    t.view.physicalSize = Size(width, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Scaffold(body: Align(alignment: Alignment.topCenter, child: PanicOpenBanner(rows: rows, onOpen: onOpen ?? (_) {}))),
    ));
  }

  testWidgets('dice guarda, sitio, hora y estado, con un solo botón que abre el caso (360 px sin desbordes)', (t) async {
    Map<String, dynamic>? opened;
    await pump(t, PanicOpenBanner.sortForBanner([panic('a'), panic('b', attended: 'Sahir Lopez')]), onOpen: (e) => opened = e);
    expect(t.takeException(), isNull);
    expect(find.textContaining('PÁNICO · SIN ATENDER · y 1 más'), findsOneWidget);
    expect(find.textContaining('Isaac Guarda · Casa · '), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
    await t.tap(find.text('Abrir'));
    expect(opened?['id'], 'a');
  });

  testWidgets('sin pánicos abiertos no hay franja', (t) async {
    await pump(t, PanicOpenBanner.sortForBanner([panic('a', closed: true)]));
    expect(find.textContaining('PÁNICO'), findsNothing);
    expect(find.text('Abrir'), findsNothing);
  });

  testWidgets('con la franja arriba, la pantalla se baja y sus botones siguen respondiendo', (t) async {
    addTearDown(() => TopLayer.topInset.value = 0);
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => TopLayer(child: child!),
      home: Scaffold(appBar: AppBar(actions: [IconButton(onPressed: () => taps++, icon: const Icon(Icons.logout))])),
    ));
    final before = t.getTopLeft(find.byType(Scaffold)).dy;
    TopLayer.topInset.value = PanicOpenBanner.height;
    await t.pump();
    expect(t.getTopLeft(find.byType(Scaffold)).dy, before + PanicOpenBanner.height);
    await t.tap(find.byIcon(Icons.logout));
    expect(taps, 1);
  });
}
