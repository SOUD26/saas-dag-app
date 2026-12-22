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

Map<String, dynamic> ended(String reason, {Duration ago = const Duration(hours: 1)}) => {
      'reason': reason,
      'post': 'Garita principal del centro comercial',
      'by': reason == 'displaced' ? 'Ciolyh Alejandra Pichardo Hernández' : null,
      'at': DateTime.now().subtract(ago).toIso8601String(),
    };

void main() {
  test('"Cerrar turno" en el detalle solo sale si el servidor dice que el puesto es de ese turno', () {
    DutyClosePreview de(Object? v) => DutyClosePreview.fromJson(
        {'reception_id': 'r1', 'post': 'Garita', 'since': '2026-12-22T10:00:00Z', 'alone': true, 'of_shift': v});
    expect(de(true).ofShift, isTrue);
    expect(de(false).ofShift, isFalse);
    expect(de(null).ofShift, isFalse);
  });
  group('Qué hace el teléfono con el puesto que cree tener', () {
    const closed = {'reason': 'admin_closed', 'post_id': 'p1', 'post': 'Garita', 'site_id': 's1', 'at': '2026-12-22T10:00:00Z'};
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
      expect(run({'duty': null, 'duty_ended': closed}), LocalDuty.ended);
      expect(run({'duty': null, 'duty_ended': closed}, now: '2026-12-23T08:00:00Z'), LocalDuty.ended);
    });
    test('otro guarda recibió su puesto, o lo liberó el sistema: tampoco dice que el inicio no quedó registrado', () {
      for (final reason in ['displaced', 'abandoned']) {
        final ctx = {'duty': null, 'duty_ended': {...closed, 'reason': reason, 'by': 'Ana'}};
        expect(run(ctx), LocalDuty.ended);
        expect(run(ctx, now: '2026-12-23T08:00:00Z'), LocalDuty.ended);
      }
    });
    test('no se pudo preguntar por el cierre: no decide nada todavía', () {
      expect(run({'duty': null, 'duty_ended': null, 'duty_ended_unknown': true}), LocalDuty.keep);
      expect(run({'duty': null, 'duty_ended': const {}, 'duty_ended_unknown': true}), LocalDuty.keep);
      // La consulta siguiente sí contesta.
      expect(run({'duty': null, 'duty_ended': closed, 'duty_ended_unknown': false}), LocalDuty.ended);
      expect(run({'duty': null, 'duty_ended': const {}, 'duty_ended_unknown': false}), LocalDuty.startLost);
    });
    test('un inicio perdido de verdad se sigue avisando', () {
      expect(run({'duty': null, 'duty_ended': const {}}), LocalDuty.startLost);
      expect(run({'duty': null, 'duty_ended': closed}, post: 'p2'), LocalDuty.startLost);
      // Volvió a recibir después del cierre y ese inicio nuevo se perdió: el cierre viejo no lo explica.
      expect(run({'duty': null, 'duty_ended': closed}, since: DateTime.parse('2026-12-22T11:00:00Z'), now: '2026-12-22T11:10:00Z'),
          LocalDuty.startLost);
    });
    test('con un relevo o un inicio por enviar, o turno vigente: no se toca', () {
      expect(run({'duty': null, 'duty_ended': closed}, pending: true), LocalDuty.keep);
      expect(run({'duty': null, 'duty_ended': const {}}, verification: true), LocalDuty.keep);
      expect(run({'duty': {'post_id': 'p1', 'since': '2026-12-22T04:00:00Z'}, 'duty_ended': closed}), LocalDuty.keep);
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
    for (final reason in ['admin_closed', 'displaced', 'abandoned']) {
      await checkLayout(tester, () => DutyEndedBanner(ended: ended(reason)), label: 'Aviso: $reason');
    }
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

  testWidgets('Cada razón tiene su texto: al reemplazado se le dice quién recibió el puesto', (tester) async {
    Future<void> show(Map<String, dynamic> e) =>
        tester.pumpWidget(MaterialApp(home: Scaffold(body: DutyEndedBanner(ended: e))));
    await show(ended('displaced'));
    expect(find.textContaining('Ciolyh Alejandra Pichardo Hernández lo recibió'), findsOneWidget);
    expect(find.textContaining('Reciba otro puesto'), findsOneWidget);
    expect(find.textContaining('administración'), findsNothing);
    // Lo abre en su siguiente turno: ya no se le pide recibir otro puesto, inicia turno normal.
    await show(ended('displaced', ago: const Duration(hours: 20)));
    expect(find.textContaining('Su turno anterior terminó ahí'), findsOneWidget);
    expect(DutyEndedBanner.canTakeAnother(ended('displaced', ago: const Duration(hours: 20))), isFalse);
    expect(DutyEndedBanner.canTakeAnother(ended('admin_closed')), isFalse);
    await show(ended('admin_closed'));
    expect(find.text('La administración cerró su turno'), findsOneWidget);
    await show(ended('abandoned'));
    expect(find.text('Su turno anterior se cerró solo'), findsOneWidget);
  });
}
