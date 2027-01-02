import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/photo_request.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

const _points = [
  (id: 'p1', name: 'Entrada principal'),
  (id: 'p2', name: 'Radio de la garita'),
  (id: 'p3', name: 'Parqueo de visitas'),
  (id: 'p4', name: 'Bodega'),
];

PhotoAskForm _form({bool staff = true, int left = 2, bool anyone = true}) => PhotoAskForm(
      site: 'Condominio Vista Verde con un nombre bastante largo',
      staff: staff,
      minutes: 15,
      siteMinutes: 12,
      clientLeft: left,
      guards: [
        if (anyone) const PhotoAskGuard(id: 'g1', name: 'Carlos Méndez Hernández', post: 'Garita principal'),
        if (anyone) const PhotoAskGuard(id: 'g2', name: 'Marvin Soto', post: 'Parqueo'),
        const PhotoAskGuard(id: 'g3', name: 'Ana Ramírez', ready: false),
      ],
      points: _points,
    );

Widget _dialog(PhotoAskForm f, {Future<void> Function(Map<String, dynamic>)? send}) => Theme(
      data: buildTheme(),
      child: PhotoAskDialog(siteId: 's', form: f, send: send),
    );

void main() {
  group('Qué se manda al servidor', () {
    test('si el texto es un punto del sitio, va el punto', () {
      final p = photoAskParams(siteId: 's', text: ' radio de la garita ', points: _points, guardId: 'g1', minutes: 5);
      expect(p['p_point'], 'p2');
      expect(p['p_place'], isNull);
      expect(p['p_guard'], 'g1');
      expect(p['p_minutes'], 5);
    });
    test('texto libre corto: lugar suelto', () {
      final p = photoAskParams(siteId: 's', text: 'Portón trasero', points: _points);
      expect(p['p_point'], isNull);
      expect(p['p_place'], 'Portón trasero');
      expect(p['p_note'], isNull);
      expect(p['p_guard'], isNull);
    });
    test('texto libre largo: lugar recortado a 80 y el texto completo como nota', () {
      final t = 'El radio de la garita, que se vea encendido y con la batería llena, junto al libro de novedades';
      final p = photoAskParams(siteId: 's', text: t, points: _points);
      expect((p['p_place'] as String).length, lessThanOrEqualTo(80));
      expect(p['p_note'], t);
    });
  });

  testWidgets('Pedir foto (personal): sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
    await checkLayout(tester, () => _dialog(_form()), label: 'Pedir foto personal');
  });

  testWidgets('Pedir foto (cliente): tiempo del sitio y solicitudes que le quedan', (tester) async {
    await checkLayout(tester, () => _dialog(_form(staff: false)), label: 'Pedir foto cliente');
    expect(find.text('Tiempo para responder'), findsNothing);
    expect(find.textContaining('hoy 12 minutos'), findsOneWidget);
  });

  testWidgets('Pedir foto (cliente sin solicitudes hoy): botón apagado y dice por qué', (tester) async {
    await checkLayout(tester, () => _dialog(_form(staff: false, left: 0)), label: 'Pedir foto cliente sin cupo');
    expect(find.textContaining('Ya usó las solicitudes de hoy'), findsOneWidget);
    final b = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Enviar solicitud'));
    expect(b.onPressed, isNull);
  });

  testWidgets('Pedir foto sin nadie de turno: botón apagado y dice por qué', (tester) async {
    await checkLayout(tester, () => _dialog(_form(anyone: false)), label: 'Pedir foto sin turno');
    expect(find.textContaining('no tendría a quién llegar'), findsOneWidget);
  });

  testWidgets('Elegir guarda, tocar una sugerencia y subir el tiempo manda eso al servidor', (tester) async {
    Map<String, dynamic>? sent;
    await checkLayout(
      tester,
      () => _dialog(_form(), send: (p) async => sent = p),
      label: 'Pedir foto con datos',
      sizes: const [Size(360, 900)],
      afterPump: (t) async {
        await t.tap(find.text('Cualquiera del turno'));
        await t.pumpAndSettle();
        await t.tap(find.text('Carlos Méndez Hernández · Garita principal').last);
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(ActionChip, 'Bodega'));
        await t.tap(find.byTooltip('Más tiempo'));
        await t.tap(find.byTooltip('Más tiempo'));
        await t.pump();
        expect(find.text('17 min'), findsOneWidget);
        await t.tap(find.widgetWithText(FilledButton, 'Enviar solicitud'));
        await t.pumpAndSettle();
      },
    );
    expect(sent?['p_guard'], 'g1');
    expect(sent?['p_point'], 'p4');
    expect(sent?['p_minutes'], 17);
  });

  testWidgets('Mis solicitudes: lista con estados, sin desbordes (360 y 1280 px)', (tester) async {
    final rows = [
      {
        'id': '1', 'point': 'Radio de la garita', 'note': 'que se vea encendido y con la batería llena',
        'status': 'pending', 'guard': 'Carlos Méndez Hernández', 'notify_at': '2026-12-12T20:10:00Z',
      },
      {
        'id': '2', 'point': 'Entrada principal', 'status': 'done', 'guard': 'Marvin Soto',
        'notify_at': '2026-12-12T18:00:00Z', 'response_note': 'Todo en orden, portón cerrado con candado',
      },
      {'id': '3', 'point': 'Bodega', 'status': 'cannot_leave', 'guard': 'Marvin Soto', 'notify_at': '2026-12-11T18:00:00Z'},
      {'id': '4', 'point': 'Parqueo', 'status': 'expired', 'guard': null, 'notify_at': '2026-12-10T18:00:00Z'},
    ];
    await checkLayout(
      tester,
      () => SizedBox(
        height: 800,
        child: Theme(
          data: buildTheme(),
          child: MyPhotoRequestsPage(siteId: 's', siteName: 'Vista Verde', testRows: rows),
        ),
      ),
      label: 'Mis solicitudes de foto',
    );
    expect(find.text('Esperando al guarda'), findsOneWidget);
    expect(find.text('Foto recibida'), findsOneWidget);
    expect(find.text('Sin respuesta'), findsOneWidget);
  });
}
