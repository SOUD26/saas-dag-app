import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';
import 'package:saas_dag_app/screens/sites/close_duty.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

DutyClosePreview _p({DateTime? beat, bool? inside, bool alone = true}) => DutyClosePreview(
      receptionId: 'r1',
      post: 'Garita principal del centro comercial, acceso norte',
      since: DateTime.now().subtract(const Duration(hours: 5)),
      alone: alone,
      lastBeatAt: beat,
      inside: inside,
    );

void main() {
  group('Qué hace el teléfono con el puesto que cree tener', () {
    const closed = {'post_id': 'p1', 'post': 'Garita', 'site_id': 's1', 'at': '2026-12-22T10:00:00Z'};
    final before = DateTime.parse('2026-12-22T04:00:00Z');
    LocalDuty run(Map<String, dynamic>? ctx,
            {String post = 'p1', bool pending = false, bool verification = false, DateTime? since, String now = '2026-12-22T10:05:00Z'}) =>
        localDutyVerdict(ctx,
            localPost: post,
            localSince: since ?? before,
            handoverPending: pending,
            verificationPending: verification,
            now: DateTime.parse(now));

    test('cerrado por la administración: se suelta y NO dice que el inicio no quedó registrado', () {
      expect(run({'duty': null, 'duty_closed': closed}), LocalDuty.closedByAdmin);
      expect(run({'duty': null, 'duty_closed': closed}, now: '2026-12-23T08:00:00Z'), LocalDuty.closedByAdmin);
    });
    test('no se pudo preguntar por el cierre: no decide nada todavía', () {
      expect(run({'duty': null, 'duty_closed': null, 'duty_closed_unknown': true}), LocalDuty.keep);
      expect(run({'duty': null, 'duty_closed': const {}, 'duty_closed_unknown': true}), LocalDuty.keep);
      // La consulta siguiente sí contesta.
      expect(run({'duty': null, 'duty_closed': closed, 'duty_closed_unknown': false}), LocalDuty.closedByAdmin);
      expect(run({'duty': null, 'duty_closed': const {}, 'duty_closed_unknown': false}), LocalDuty.startLost);
    });
    test('un inicio perdido de verdad se sigue avisando', () {
      expect(run({'duty': null, 'duty_closed': const {}}), LocalDuty.startLost);
      expect(run({'duty': null, 'duty_closed': closed}, post: 'p2'), LocalDuty.startLost);
      // Volvió a recibir después del cierre y ese inicio nuevo se perdió: el cierre viejo no lo explica.
      expect(run({'duty': null, 'duty_closed': closed}, since: DateTime.parse('2026-12-22T11:00:00Z'), now: '2026-12-22T11:10:00Z'),
          LocalDuty.startLost);
    });
    test('con un relevo o un inicio por enviar, o turno vigente: no se toca', () {
      expect(run({'duty': null, 'duty_closed': closed}, pending: true), LocalDuty.keep);
      expect(run({'duty': null, 'duty_closed': const {}}, verification: true), LocalDuty.keep);
      expect(run({'duty': {'post_id': 'p1', 'since': '2026-12-22T04:00:00Z'}, 'duty_closed': closed}), LocalDuty.keep);
    });
  });

  test('La web dice lo que de verdad pasó con el caso', () {
    String say(Map<String, dynamic> r) => closeDutyResult(r, guardName: 'Ana', post: 'Garita');
    expect(say({'closed': false}), contains('No se cerró'));
    expect(say({'closed': true, 'empty': true, 'alert': 'red'}), contains('alerta roja abierta'));
    expect(say({'closed': true, 'empty': true, 'alert': 'open'}), isNot(contains('roja')));
    expect(say({'closed': true, 'empty': false, 'alert': 'open'}), contains('decidir si fue falta'));
    expect(say({'closed': true, 'empty': false, 'alert': 'closed'}), contains('ya se había cerrado'));
  });

  test('"Sigue ahí" solo si reportó hace menos de 10 min y dentro del sitio', () {
    final now = DateTime.now();
    expect(_p(beat: now.subtract(const Duration(minutes: 3)), inside: true).stillThere(now), isTrue);
    expect(_p(beat: now.subtract(const Duration(minutes: 12)), inside: true).stillThere(now), isFalse);
    expect(_p(beat: now.subtract(const Duration(minutes: 3)), inside: false).stillThere(now), isFalse);
    expect(_p().stillThere(now), isFalse);
  });

  testWidgets('La ventana y el aviso del guarda caben en 360 y 1280', (tester) async {
    for (final p in [_p(), _p(beat: DateTime.now(), inside: true), _p(beat: DateTime.now(), inside: false, alone: false)]) {
      await checkLayout(
        tester,
        () => Theme(
          data: buildTheme(),
          child: SizedBox(
              height: 780, child: CloseDutyDialog(guardName: 'Ciolyh Alejandra Pichardo Hernández', preview: p)),
        ),
        label: 'Cerrar turno',
      );
    }
    await checkLayout(
      tester,
      () => DutyClosedBanner(
          closed: {'post': 'Garita principal del centro comercial', 'at': DateTime.now().toIso8601String()}),
      label: 'Turno cerrado por la administración',
    );
  });

  testWidgets('No deja cerrar sin motivo y devuelve el que se escribió', (tester) async {
    String? got;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async => got = await showDialog<String>(
                context: context, builder: (_) => CloseDutyDialog(guardName: 'Ana', preview: _p())),
            child: const Text('abrir'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('alerta roja «Puesto sin guarda»'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    await tester.tap(find.text('Se fue sin entregar'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cerrar turno'));
    await tester.pumpAndSettle();
    expect(got, 'Se fue sin entregar');
  });
}
