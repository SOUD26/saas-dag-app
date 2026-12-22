import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_return.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/guard/que_paso.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';

import 'support/layout_check.dart';

/// "Volvió sola": la tarjeta con duración y las dos versiones, la pregunta del guarda, y lo que ya no miente en pantalla.
void main() {
  AlertReturn info(Map<String, dynamic> more) => AlertReturn.parse({
        'kind': 'silent',
        'from': '2026-12-21T22:38:00Z',
        'to': '2026-12-21T22:57:00Z',
        'minutes': 19,
        'span': 'sin señal de 4:38 PM a 4:57 PM (19 min)',
        'hold': true,
        'repeat_days': 7,
        ...more,
      })!;
  const phone = {
    'reason': 'sin_bateria', 'label': 'Se quedó sin batería', 'battery': 3,
    'model': 'Xiaomi Redmi Note De Nombre Largo', 'android': '16', 'build': 900,
  };

  test('Lo que cerró el sistema no dice "Justificada"', () {
    expect(closedLabel('justified', 'system'), 'Se cerró sola');
    expect(closedLabel('justified', 'supervisor'), 'Justificada');
    expect(closedLabel('fault', 'system'), 'Falta del guarda');
  });

  test('Sin regreso no hay bloque', () => expect(AlertReturn.parse(null), isNull));

  testWidgets('Esperando la respuesta', (t) async {
    await checkLayout(t, () => AlertReturnCard(info: info({'state': 'preguntando', 'phone': phone})), label: 'Esperando');
    expect(find.text('Sin señal de 4:38 PM a 4:57 PM (19 min) · volvió sola'), findsOneWidget);
    expect(find.textContaining('Esperando su respuesta'), findsOneWidget);
    expect(find.textContaining('batería 3%'), findsOneWidget);
  });

  testWidgets('No coincide: se ven las dos versiones y dice Revisar', (t) async {
    await checkLayout(
        t,
        () => AlertReturnCard(
            info: info({
              'state': 'revisar', 'mismatch': true, 'phone': phone,
              'guard': {'reason': 'sin_cobertura', 'label': 'No había señal', 'note': null},
            })),
        label: 'Revisar');
    expect(find.text('No había señal'), findsOneWidget);
    expect(find.textContaining('Se quedó sin batería'), findsOneWidget);
    expect(find.textContaining('Revisar: lo que dijo'), findsOneWidget);
  });

  testWidgets('Sin dato del teléfono: lo dice y queda para revisar', (t) async {
    await checkLayout(
        t,
        () => AlertReturnCard(
            info: info({
              'state': 'sin_comprobar', 'phone': {'reason': null},
              'guard': {'reason': 'apagado', 'label': 'se apagó el teléfono', 'note': null},
            })),
        label: 'Sin comprobar');
    expect(find.text('Sin dato del teléfono.'), findsOneWidget);
    expect(find.textContaining('Queda para revisar'), findsOneWidget);
  });

  testWidgets('Guarda fuera del puesto que volvió: solo la duración, sin pregunta', (t) async {
    await checkLayout(t, () => AlertReturnCard(info: info({'kind': 'outside', 'state': 'sin_pregunta'})), label: 'Fuera');
    expect(find.text('El guarda dijo'), findsNothing);
  });

  testWidgets('La etiqueta dice "Volvió sola" en vez de "Sin atender"', (t) async {
    await t.pumpWidget(MaterialApp(home: alertStatusPill({'case_state': 'open'}, const [], back: info({}))));
    expect(find.text('Volvió sola'), findsOneWidget);
  });

  testWidgets('El guarda contesta con un toque; "Otro" exige escribir', (t) async {
    ReturnAnswer? got;
    t.view.physicalSize = const Size(360, 1100);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () async => got = await Navigator.of(c).push<ReturnAnswer>(
                    MaterialPageRoute(builder: (_) => const ReturnQuestionPage(span: 'sin señal de 4:38 PM a 4:57 PM (19 min)'))),
                child: const Text('abrir')))));
    Future<void> open() async {
      await t.tap(find.text('abrir'));
      await t.pumpAndSettle();
    }

    await open();
    await t.tap(find.text('Se apagó'));
    await t.pumpAndSettle();
    expect(got?.reason, 'apagado');

    await open();
    await t.ensureVisible(find.text('Otro motivo'));
    await t.tap(find.text('Otro motivo'));
    await t.pumpAndSettle();
    expect(find.text('Escriba el motivo para poder enviar.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'Se me cayó');
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('Enviar'));
    await t.tap(find.text('Enviar'));
    await t.pumpAndSettle();
    expect(got?.reason, 'otro');
    expect(got?.note, 'Se me cayó');
  });

  test('Reincidente: lo ya justificado no cuenta como falta', () {
    AVerif v(String? o) => AVerif(id: 'x', kind: 'check_in', flagged: true, createdAt: DateTime(2026, 12, 21), outcome: o);
    expect(v(null).countsAsFault, isTrue);
    expect(v(Outcome.action).countsAsFault, isTrue);
    expect(v(Outcome.justified).countsAsFault, isFalse);
    expect(v(Outcome.falseAlarm).countsAsFault, isFalse);
  });
}
