import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:saas_dag_app/screens/supervisor/cover_arrive.dart' show CoverPendingCard;
import 'package:saas_dag_app/screens/supervisor/cover_cant_arrive.dart';
import 'package:saas_dag_app/screens/supervisor/cover_delay.dart';
import 'package:saas_dag_app/screens/supervisor/cover_off_card.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';

/// Quien va a cubrir dice que se atrasa, y a quien ya no va le queda la tarjeta "Ya no vaya"
/// (docs/disenos/una-alerta-no-se-calla-gratis.md, casos C80 y C84).
/// Cómo estaba: quien iba no tenía cómo decir que se atrasaba, y "Ya no vaya" era solo una notificación que al borrarla se perdía.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  /// Lo que llegó al servidor, en el orden en que llegó.
  final llego = <String>[];

  setUp(() {
    CoverOutbox.resetForTest();
    SharedPreferences.setMockInitialValues({});
    llego.clear();
    FakeSupabase.answers.addAll({
      'rpc/cover_delay': {'ok': true, 'answer': 'callada', 'message': 'Listo: ahora lo esperan a las 2:40.'},
      'rpc/cover_cant_arrive': {'ok': true},
    });
    for (final f in ['cover_delay', 'cover_cant_arrive', 'my_cover_off_close']) {
      FakeSupabase.failures['rpc/$f'] = (Object? _) {
        llego.add(f);
        return null;
      };
    }
  });
  tearDown(() {
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.allDown = null;
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> hasta(WidgetTester t, Finder f) async {
    for (var i = 0; i < 60 && f.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(f, findsOneWidget);
  }

  Future<void> pantalla(WidgetTester t, Widget child, {double width = 360}) async {
    t.view.physicalSize = Size(width, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: const TextScaler.linear(0.55)), child: w!),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ));
    await settle(t);
  }

  Future<void> toca(WidgetTester t, String texto) async {
    await t.tap(find.text(texto));
    await settle(t);
  }

  final limite = DateTime.now().add(const Duration(minutes: 10));
  Map<String, dynamic> voy({bool corrida = false}) => {
        'shift_id': 't9', 'site_id': 's1', 'site_name': 'Casa', 'for_name': null,
        'deadline': limite.toUtc().toIso8601String(), 'moved': corrida, 'next': 'monitoreo', 'max_minutes': 45,
      };

  /// Abre "Me atraso", elige la primera hora, escribe el motivo y avisa.
  Future<void> avisa(WidgetTester t) async {
    await toca(t, coverDelayLabel);
    await t.tap(find.byType(ChoiceChip).first);
    await t.enterText(find.byType(TextField), 'Hay tráfico');
    await settle(t);
    await t.tap(find.text('Avisar'));
  }

  test('las horas que se ofrecen van después de la que ya tiene y no pasan del máximo', () {
    final ahora = DateTime(2026, 12, 25, 14);
    final o = coverDelayOptions(now: ahora, until: ahora.add(const Duration(minutes: 20)), maxMinutes: 45);
    expect(o.first, ahora.add(const Duration(minutes: 25)));
    expect(o.last, ahora.add(const Duration(minutes: 40)));
    expect(coverDelayOptions(now: ahora, until: ahora.add(const Duration(minutes: 45)), maxMinutes: 45), isEmpty);
    // Su hora ya pasó: se cuenta desde ahora.
    expect(coverDelayOptions(now: ahora, until: ahora.subtract(const Duration(minutes: 9)), maxMinutes: 45).first,
        ahora.add(const Duration(minutes: 5)));
  });

  group('C80, "Me atraso"', () {
    for (final ancho in [360.0, 1280.0]) {
      testWidgets('pide hora y motivo, y dice lo que contestó el servidor (${ancho.toInt()} px)', (t) async {
        await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: true), width: ancho);
        expect(find.text(cantArriveLabel), findsOneWidget);
        await toca(t, coverDelayLabel);
        expect(find.textContaining('Puede cambiar su hora una sola vez.'), findsOneWidget);
        expect(narrowTexts(t), isEmpty);
        await toca(t, 'Avisar');
        expect(find.text('Elija a qué hora llega.'), findsOneWidget);
        await t.tap(find.byType(ChoiceChip).first);
        await toca(t, 'Avisar');
        expect(find.text('Diga por qué se atrasa (mínimo 3 letras).'), findsOneWidget);
        expect(llego, isEmpty);
        await t.enterText(find.byType(TextField), 'Hay tráfico');
        await t.tap(find.text('Avisar'));
        await hasta(t, find.text('Listo: ahora lo esperan a las 2:40.'));
        final s = FakeSupabase.sent['rpc/cover_delay'] as Map;
        expect(s['p_shift'], 't9');
        expect(s['p_note'], 'Hay tráfico');
        expect(DateTime.parse('${s['p_eta']}').isAfter(limite), isTrue);
        expect(s['p_id'], isNotNull, reason: 'el id nace en el teléfono: repetido, vale una vez');
        expect(s['p_happened_at'], isNotNull);
        await toca(t, 'Entendido');
        expect(CoverOutbox.waiting.value, isEmpty);
      });
    }

    testWidgets('con la hora ya corrida dice que decide otro, y solo a un guarda le habla de su supervisor', (t) async {
      await pantalla(t, CoverDelayButton(item: voy(corrida: true), guard: true));
      await toca(t, coverDelayLabel);
      expect(find.textContaining('avise ahora: monitoreo decide si lo esperan o mandan a otra persona. También puede llamar a su supervisor.'),
          findsOneWidget);
      await toca(t, 'Llego a mi hora');
      await pantalla(t, CoverDelayButton(item: voy(corrida: true)));
      await toca(t, coverDelayLabel);
      expect(find.textContaining('monitoreo decide si lo esperan'), findsOneWidget);
      expect(find.textContaining('su supervisor'), findsNothing);
    });

    testWidgets('sin señal dice que NO ha salido; luego toca "No puedo llegar" y al volver salen en ese orden', (t) async {
      FakeSupabase.allDown = {'code': '', 'message': 'sin red'};
      await pantalla(t, CoverPendingCard(item: voy(), onArrive: () {}, button: true));
      await avisa(t);
      await hasta(t, find.text('Guardado, sin señal'));
      await toca(t, 'Entendido');
      expect(find.textContaining('Su aviso NO ha salido: no hay señal. Lo siguen esperando a las'), findsOneWidget);
      expect(find.text(coverDelayLabel), findsNothing);
      expect(narrowTexts(t), isEmpty);

      await toca(t, cantArriveLabel);
      await t.tap(find.text('Avisar que no llego'));
      await hasta(t, find.text('Guardado, sin señal'));
      await toca(t, 'Entendido');
      expect(CoverOutbox.waiting.value, {'delay:t9', 'cant:t9'});
      expect(find.textContaining('Lo siguen esperando'), findsNothing, reason: 'vale lo último que dijo');

      FakeSupabase.allDown = null;
      final dicho = await t.runAsync(CoverOutbox.flush);
      expect(llego, ['cover_delay', 'cover_cant_arrive']);
      expect(dicho!.single.message, 'Listo: ahora lo esperan a las 2:40.', reason: 'lo que contestó el servidor se le dice');
      expect(CoverOutbox.waiting.value, isEmpty);
    });

    testWidgets('si el primero no sale, el segundo no se le adelanta', (t) async {
      FakeSupabase.allDown = {'code': '', 'message': 'sin red'};
      await t.runAsync(() async {
        await CoverOutbox.delay(shiftId: 't9', eta: limite.add(const Duration(minutes: 9)), note: 'Hay tráfico');
        FakeSupabase.allDown = null;
        FakeSupabase.failures['rpc/cover_delay'] = {'code': '', 'message': 'sin red'};
        final r = await CoverOutbox.cantArrive(shiftId: 't9', reason: 'averia');
        expect(r.state, CoverNoticeState.waiting);
        await CoverOutbox.flush();
      });
      expect(llego, isEmpty);
      expect(CoverOutbox.waiting.value, {'delay:t9', 'cant:t9'});
    });

    testWidgets('un "No puedo llegar" que guardó la versión anterior, sin decir qué es, sale igual', (t) async {
      SharedPreferences.setMockInitialValues({
        'cant_arrive_outbox_${FakeSupabase.uid}': jsonEncode([
          {'shift_id': 't9', 'reason': 'emergencia', 'note': null, 'at': DateTime.now().toUtc().toIso8601String(), 'clock': null},
        ]),
      });
      await t.runAsync(CoverOutbox.flush);
      expect(llego, ['cover_cant_arrive']);
      expect((FakeSupabase.sent['rpc/cover_cant_arrive'] as Map)['p_reason'], 'emergencia');
    });
  });

  group('C84, "Ya no vaya"', () {
    const texto = 'Ya no vaya a Garita: va otra persona. Llame a su supervisor para nuevas instrucciones.';
    void servidor(String? call, String body) =>
        FakeSupabase.answers['rpc/my_cover_off'] = {'event_id': 'e1', 'title': 'Ya no vaya', 'body': body, 'call': call, 'at': '2026-12-25T20:00:00Z'};

    testWidgets('con supervisor, el botón marca su número; también al abrir la app sin internet', (t) async {
      final marcados = <String>[];
      servidor('su supervisor', texto);
      await pantalla(t, CoverOffCard(supervisorPhone: '555', onCall: marcados.add));
      expect(find.text(texto), findsOneWidget);
      expect(narrowTexts(t), isEmpty);
      await toca(t, 'Llamar a mi supervisor');
      await FakeSupabase.closeScreen(t);
      FakeSupabase.allDown = {'code': '', 'message': 'sin red'};
      await pantalla(t, CoverOffCard(supervisorPhone: '555', onCall: marcados.add));
      expect(find.text(texto), findsOneWidget);
      await toca(t, 'Llamar a mi supervisor');
      expect(marcados, ['555', '555']);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('sin supervisor dice la administración y no hay botón; a un administrador no le dice que llame', (t) async {
      servidor('la administración', 'Ya no vaya a Garita: va otra persona. Llame a la administración para nuevas instrucciones.');
      await pantalla(t, CoverOffCard(supervisorPhone: '555', onCall: (_) {}));
      expect(find.textContaining('Llame a la administración'), findsOneWidget);
      expect(find.text('Llamar a mi supervisor'), findsNothing);
      await FakeSupabase.closeScreen(t);
      servidor(null, 'Ya no vaya a Garita: va otra persona. Lo cambió Persona C.');
      await pantalla(t, const CoverOffCard());
      expect(find.textContaining('Llame'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('la cierra sin señal: se va de una vez, no vuelve, y el dato sale después', (t) async {
      servidor('su supervisor', texto);
      await pantalla(t, const CoverOffCard());
      FakeSupabase.allDown = {'code': '', 'message': 'sin red'};
      await toca(t, 'Entendido, cerrar');
      expect(find.text(texto), findsNothing);
      await FakeSupabase.closeScreen(t);
      await pantalla(t, const CoverOffCard());
      expect(find.text(texto), findsNothing);
      FakeSupabase.allDown = null;
      await t.runAsync(CoverOutbox.flush);
      expect(llego, ['my_cover_off_close']);
      expect((FakeSupabase.sent['rpc/my_cover_off_close'] as Map)['p_event'], 'e1');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('lo mandan a otro puesto o recibe uno: el servidor ya no la da y desaparece', (t) async {
      servidor('su supervisor', texto);
      await pantalla(t, const CoverOffCard(tick: 1));
      expect(find.text(texto), findsOneWidget);
      FakeSupabase.answers['rpc/my_cover_off'] = null;
      await pantalla(t, const CoverOffCard(tick: 2));
      expect(find.text(texto), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  });
}
