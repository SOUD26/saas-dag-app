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
    expect(find.textContaining('Sin señal de 4:38 PM a 4:57 PM'), findsOneWidget);
    expect(find.text('Falta la respuesta del guarda'), findsOneWidget);
    expect(find.text('Todavía no responde'), findsOneWidget);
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
    expect(find.text('No coincide'), findsOneWidget);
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
    expect(find.text('Sin dato del teléfono'), findsOneWidget);
    expect(find.text('Sin comprobar'), findsOneWidget);
    expect(find.textContaining('Lo decide una persona'), findsOneWidget);
  });

  test('El veredicto en una línea, por cada resultado que da el servidor', () {
    const guard = {'reason': 'sin_cobertura', 'label': 'no había señal o internet', 'note': null};
    const cut = {'reason': 'modo_avion', 'label': 'modo avión activado a mano', 'from': null};
    String line(Map<String, dynamic> m) => info({'hold': false, 'guard': guard, 'phone': cut, ...m}).verdict.line;
    expect(line({'state': 'revisar'}),
        'No coincide: el guarda dijo "no había señal o internet"; el teléfono registró modo avión activado a mano');
    expect(line({'state': 'revisar', 'partial': true}), startsWith('No explica todo el corte'));
    expect(line({'state': 'revisar', 'guard': {'reason': 'otro', 'label': 'otro motivo', 'note': 'Se me cayó'}}),
        startsWith('Dio otro motivo: el guarda dijo "Se me cayó"'));
    expect(line({'state': 'a_mano'}), endsWith('El administrador decide si es falta'));
    expect(line({'state': 'coincide'}), startsWith('Coincide'));
    expect(line({'state': 'repetido', 'repeat_n': 4}), startsWith('Se repite: 4 veces en 7 días'));
    expect(line({'state': 'sin_respuesta', 'guard': null, 'phone': null}), 'El guarda no responde: no dijo qué pasó; el teléfono no guardó el dato');
    // Se supo después de cerrarla: al guarda no se le preguntó y no se inventa lo que dijo.
    final late = line({'state': 'a_mano', 'guard': null, 'by_hand': true});
    expect(late, startsWith('Cortado a mano: se supo cuando ya la habían cerrado; el teléfono registró modo avión activado a mano'));
    expect(late, isNot(contains('el guarda dijo')));
    // Cortado a mano y sin respuesta: subió por eso, no porque nadie la atendiera.
    expect(line({'state': 'sin_respuesta', 'guard': null, 'by_hand': true}), startsWith('Cortado a mano, el guarda no responde'));
    expect(info({'state': 'sin_respuesta', 'by_hand': true}).needsPerson, isTrue);
    expect(info({'state': 'sin_respuesta', 'by_hand': false}).needsPerson, isFalse);
    // Fuera del puesto o sin GPS: no hay pregunta, así que no se inventa que falta una respuesta.
    expect(line({'state': 'esperando', 'hold': true, 'guard': null, 'phone': null}), 'Volvió sola');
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
