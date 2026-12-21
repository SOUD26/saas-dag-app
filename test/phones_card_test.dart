import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/push/notice_router.dart';
import 'package:saas_dag_app/screens/admin/phones_card.dart';
import 'package:saas_dag_app/screens/guard/phone_gate.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _p(String status, String label, {String who = 'Guarda de Prueba', String? seen = '2026-12-13T15:05:00Z'}) => {
      'id': 'id-$label',
      'label': label,
      'status': status,
      'requested_by_name': who,
      'requested_at': '2026-12-13T14:00:00Z',
      'last_seen_at': seen,
      'required': true,
    };

void main() {
  test('el estado del teléfono decide si se puede iniciar turno', () {
    expect(const PhoneState(required: false, status: null).canStart, isTrue);
    expect(const PhoneState(required: true, status: 'approved').canStart, isTrue);
    expect(const PhoneState(required: true, status: null).canStart, isFalse);
    expect(const PhoneState(required: true, status: 'pending').canStart, isFalse);
    expect(const PhoneState(required: true, status: 'revoked').canStart, isFalse);
    expect(PhoneState.fromJson({'required': true, 'status': 'approved'}).canStart, isTrue);
    expect(PhoneState.fromJson({}).canStart, isTrue); // respuesta rara: no se bloquea
  });

  final cases = <String, ({bool required, List<Map<String, dynamic>> rows})>{
    'vacío y apagado': (required: false, rows: const []),
    'vacío y encendido (aviso rojo)': (required: true, rows: const []),
    'un pedido y un aprobado': (
      required: true,
      rows: [_p('pending', 'Teléfono de Guarda con un Nombre Muy Largo de Prueba'), _p('approved', 'Teléfono Garita 1')]
    ),
    'preparados, sin preparar y de app anterior': (
      required: true,
      rows: [
        {..._p('pending', 'Teléfono Sin Preparar'), 'ready_known': true, 'ready_missing': ['inicio automático', 'ubicación todo el tiempo', 'batería sin límite']},
        {..._p('pending', 'Teléfono Preparado'), 'ready_known': true, 'ready_missing': <String>[]},
        _p('approved', 'Teléfono de App Anterior'),
      ]
    ),
    'lista larga con dados de baja': (
      required: true,
      rows: [for (var i = 0; i < 8; i++) _p(i < 2 ? 'pending' : i < 6 ? 'approved' : 'revoked', 'Teléfono $i', seen: null)]
    ),
  };
  for (final e in cases.entries) {
    testWidgets('Teléfonos de la empresa (${e.key}): sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
      await checkLayout(
        tester,
        () => PhonesCard(companyId: 'x', initialRows: e.value.rows, initialRequired: e.value.required),
        label: 'Teléfonos ${e.key}',
      );
    });
  }

  testWidgets('Un teléfono sin preparar dice qué le falta y no deja aprobarlo; el preparado sí', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: PhonesCard(companyId: 'x', initialRequired: true, initialRows: [
            {..._p('pending', 'Sin Preparar'), 'ready_known': true, 'ready_missing': ['inicio automático']},
            {..._p('pending', 'Preparado'), 'ready_known': true, 'ready_missing': <String>[]},
            _p('pending', 'App Anterior'),
          ]),
        ),
      ),
    ));
    await tester.pump();
    expect(find.textContaining('Falta preparar: inicio automático.'), findsOneWidget);
    expect(find.text('Teléfono preparado: permisos completos.'), findsOneWidget);
    expect(find.textContaining('sin datos'), findsOneWidget);
    final approve = tester.widgetList<FilledButton>(find.widgetWithText(FilledButton, 'Aprobar')).toList();
    expect(approve.map((b) => b.onPressed != null), [false, true, true]);
  });

  for (final w in [360.0, 1280.0]) {
    testWidgets('Pantalla a la que lleva el aviso del pedido (${w.toInt()} px): se dibuja sin errores', (tester) async {
      tester.view.physicalSize = Size(w, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: PhonesPage(companyId: 'x', initialRows: [_p('pending', 'Teléfono de Guarda Aviso')], initialRequired: true),
      ));
      await tester.pump();
      expect(find.text('Teléfonos de la empresa'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  for (final n in [0, 1, 3]) {
    testWidgets('Aviso de pedidos arriba del Panel ($n): sin desbordes ni textos partidos (360 y 1280 px)', (tester) async {
      await checkLayout(tester, () => PhonesRequestBanner(companyId: 'x', initialPending: n), label: 'Aviso de pedidos $n');
      if (n == 0) expect(find.byType(InkWell), findsNothing);
      if (n == 1) expect(find.text('Un guarda pide registrar su teléfono'), findsOneWidget);
      if (n == 3) expect(find.text('3 guardas piden registrar su teléfono'), findsOneWidget);
    });
  }

  test('el aviso de pedido de teléfono se reconoce solo por su tipo', () {
    expect(NoticeRouter.isPhoneRequest({'kind': 'phone_request'}), isTrue);
    expect(NoticeRouter.isPhoneRequest({'kind': 'alert', 'site_id': 's'}), isFalse);
    expect(NoticeRouter.isRelief({'kind': 'phone_request'}), isFalse);
    expect(NoticeRouter.isCase({'kind': 'phone_request'}), isFalse);
  });
}
