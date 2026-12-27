import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/push/push_status.dart';
import 'package:saas_dag_app/screens/admin/supervisors_status_card.dart';
import 'package:saas_dag_app/screens/monitor/monitor_duty.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/util/ritmo.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, notUpdated, person, settle, show, texts;

/// Monitoreo no pierde las alertas que ya veía, y lo que dice de su turno no se contradice
/// (docs/disenos/una-falla-no-borra-lo-que-ya-habia.md).
void main() {
  setUpAll(() async {
    await FakeSupabase.start(timed: true);
    await FakeSupabase.signIn();
  });

  Map<String, Object?> alert(String id, String text, {String site = 's1', String name = 'Sitio Uno'}) => {
        'id': id, 'site_id': site, 'company_id': 'c1', 'severity': 'red', 'type': 'sin_senales', 'title': text, 'body': text, 'message': text,
        'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 3)).toIso8601String(), 'status': 'open',
        'sites': {'name': name}, 'details': <String, Object?>{},
      };

  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy())
      ..['monitor_shifts'] = [{'id': 'm1', 'started_at': '2026-12-26T12:00:00Z'}]
      ..['rpc/monitor_beat'] = {'on_duty': true}
      ..['rpc/monitor_status'] = {'on_duty': [{'name': 'Ana Ruiz'}, {'name': 'Persona Prueba'}], 'required': true, 'presence_minutes': 20}
      ..['alerts'] = [alert('a1', 'Beto lleva 9 min sin señales')];
  });

  void clock(WidgetTester t) {
    Ritmo.time = MonitorHome.time = t.binding.clock.now;
    addTearDown(() => Ritmo.time = MonitorHome.time = DateTime.now);
  }

  /// El sistema deja de contestar: nada vuelve hasta que cada pedido se rinde.
  void hang() {
    for (final k in FakeSupabase.answers.keys.toList()) {
      FakeSupabase.answers[k] = (Uri _) => Completer<Object?>().future;
    }
  }

  Future<void> open(WidgetTester t, {Size size = const Size(900, 4000)}) =>
      show(t, MonitorHome(profile: person(AppRole.monitoreo)), size: size);

  final card = find.byType(SiteAlertsCard);
  Finder inCard(Finder f) => find.descendant(of: card, matching: f);
  String all(WidgetTester t) => texts(t).join(' | ');
  final seen = inCard(find.textContaining('Beto lleva 9 min sin señales'));

  testWidgets('C18: el sistema deja de contestar 4 minutos: las mismas alertas siguen, con la hora del dato, sin volver a cargar', (t) async {
    clock(t);
    await open(t);
    expect(seen, findsWidgets);
    final state = t.state(card);
    hang();
    for (var s = 0; s < 240; s++) {
      await t.pump(const Duration(seconds: 1));
      expect(identical(t.state(card), state), isTrue, reason: 'a los $s s la tarjeta es otra');
      expect(inCard(find.byType(LinearProgressIndicator)), findsNothing, reason: 'a los $s s volvió a cargar');
      expect(seen, findsWidgets, reason: 'a los $s s perdió la alerta');
    }
    expect(inCard(find.textContaining('$notUpdated. Lo que ve es de las ')), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C19: aparece y desaparece la franja, y se baja la lista hasta el final: ninguna tarjeta empieza de cero', (t) async {
    clock(t);
    await open(t);
    final cards = [SiteAlertsCard, SupervisorsStatusCard, PushStatusBanner];
    final before = {for (final c in cards) c: t.state(find.byType(c))};
    void same(String when) {
      for (final c in cards) {
        expect(identical(t.state(find.byType(c, skipOffstage: false)), before[c]), isTrue, reason: '$when: $c');
      }
    }

    final good = {...FakeSupabase.answers};
    hang();
    await t.pump(const Duration(seconds: 90));
    expect(find.textContaining('quién está de turno en monitoreo'), findsOneWidget, reason: 'salió la franja');
    same('con la franja');
    FakeSupabase.answers.addAll(good);
    await t.pump(const Duration(seconds: 90));
    await settle(t);
    expect(find.textContaining('quién está de turno en monitoreo'), findsNothing);
    same('sin la franja');

    t.view.physicalSize = const Size(900, 500); // una pantalla baja: al bajar, las tarjetas de arriba salen de la vista
    await t.pump();
    final list = find.byType(ListView).first;
    for (var i = 0; i < 8; i++) {
      await t.drag(list, const Offset(0, -600));
      await t.pump(const Duration(milliseconds: 300));
    }
    same('abajo');
    for (var i = 0; i < 8; i++) {
      await t.drag(list, const Offset(0, 600));
      await t.pump(const Duration(milliseconds: 300));
    }
    same('de vuelta arriba');
    expect(seen, findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C20: cambia el sitio de la ficha: la tarjeta empieza de cero, sin alertas del anterior', (t) async {
    FakeSupabase.answers['alerts'] = (Uri u) => u.toString().contains('s2')
        ? [alert('a2', 'Otra cosa en el dos', site: 's2', name: 'Sitio Dos')]
        : [alert('a1', 'Beto lleva 9 min sin señales')];
    // Con su propio nombre y con el que le pone la pantalla del supervisor, que no cambia al cambiar de sitio.
    for (final key in [null, GlobalKey<SiteAlertsCardState>()]) {
      await show(t, SiteAlertsCard(key: key, siteId: 's1'), page: false);
      expect(seen, findsWidgets);
      final wait = Completer<Object?>();
      final answer = FakeSupabase.answers['alerts'];
      FakeSupabase.answers['alerts'] = (Uri _) => wait.future;
      await t.pumpWidget(MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard(key: key, siteId: 's2')))));
      await t.pump();
      expect(seen, findsNothing, reason: 'mientras carga no muestra las del sitio anterior');
      wait.complete([alert('a2', 'Otra cosa en el dos', site: 's2', name: 'Sitio Dos')]);
      await settle(t);
      expect(inCard(find.textContaining('Otra cosa en el dos')), findsWidgets);
      expect(seen, findsNothing);
      FakeSupabase.answers['alerts'] = answer;
      await t.pumpWidget(const SizedBox());
    }
    await FakeSupabase.closeScreen(t);
  });

  group('C21: un título, una etiqueta y un mensaje por situación', () {
    final now = DateTime(2026, 12, 27, 0, 10);
    final since = DateTime(2026, 12, 27, 0, 1);
    final at = timeOf(DateTime(2026, 12, 27, 0, 7));
    MonitorDuty duty({bool confirmed = true, Duration? silent}) =>
        MonitorDuty.of(since: since, confirmed: confirmed, silentSince: silent == null ? null : DateTime(2026, 12, 27, 0, 7), now: silent == null ? now : DateTime(2026, 12, 27, 0, 7).add(silent));
    final open = 'Está de turno ${fmtSince(since)}';
    const closed = 'Su turno sigue abierto, pero no está contando';

    for (final (name, d, title, label, message, counting) in [
      ('todo bien', duty(), open, 'Conectado', null, true),
      ('no contesta, menos de 2 min', duty(silent: const Duration(seconds: 119)), open, 'Sin respuesta',
          'El sistema no contesta desde las $at. Se reintenta solo.', true),
      ('no contesta, 2 min o más', duty(silent: const Duration(minutes: 2)), closed, 'Sin respuesta',
          'El sistema no contesta desde las $at y aquí pueden faltar alertas. Si necesita saber algo, llame a los sitios. '
              'Deje esta página abierta: cuando conteste, vuelve a contar sola.', false),
      ('no confirmó', duty(confirmed: false), closed, 'Falta confirmar',
          'No confirmó que sigue ahí. Toque Volver al turno para que el monitoreo siga cubierto.', false),
      ('las dos cosas', duty(confirmed: false, silent: const Duration(seconds: 30)), closed, 'Sin respuesta',
          'No confirmó que sigue ahí y el sistema no contesta desde las $at. Toque Volver al turno: contará cuando el sistema conteste. '
              'Mientras tanto aquí pueden faltar alertas; si necesita saber algo, llame a los sitios.', false),
    ]) {
      test(name, () {
        // El título lleva la fecha si el turno empezó otro día que hoy: se compara sin ella.
        expect(d.title.startsWith(title.split(' desde').first), isTrue, reason: d.title);
        expect((d.label, d.message, d.counting, d.bad), (label, message, counting, message != null));
        final line = MonitorDuty.now(names: ['Yo'], me: (name: 'Yo', counting: d.counting), good: true, at: now);
        expect(line.text, counting ? 'De turno ahora: Yo' : 'De turno ahora: nadie');
        expect(line.nobody, !counting);
      });
    }

    test('la persona sale aunque el servidor tarde en reflejarla, y los demás siempre', () {
      expect(MonitorDuty.now(names: ['Ana'], me: (name: 'Yo', counting: true), good: true, at: now).text, 'De turno ahora: Yo, Ana');
      expect(MonitorDuty.now(names: ['Ana', 'Yo'], me: (name: 'Yo', counting: false), good: true, at: now).text, 'De turno ahora: Ana');
      expect(MonitorDuty.now(names: ['Ana'], me: null, good: true, at: now).text, 'De turno ahora: Ana');
    });
  });

  test('C35: el sistema no contesta: "De turno a las …" con la hora del dato, nunca "nadie"', () {
    final at = DateTime(2026, 12, 27, 0, 6);
    final some = MonitorDuty.now(names: ['Ana', 'Luis'], me: (name: 'Luis', counting: false), good: false, at: at);
    expect((some.text, some.nobody), ('De turno a las ${timeOf(at)}: Ana, Luis', false));
    final none = MonitorDuty.now(names: [], me: null, good: false, at: at);
    expect(none.text, 'No había ninguna persona de turno a las ${timeOf(at)}');
    expect(none.nobody, isFalse);
  });

  testWidgets('C21, C22 y C35 en la pantalla: deja de contar a los 2 minutos sin contradecirse, y al volver el sistema cuenta solo', (t) async {
    clock(t);
    await open(t);
    expect(all(t), contains('Está de turno desde'));
    expect(all(t), contains('Conectado'));
    expect(all(t), contains('De turno ahora: Ana Ruiz, Persona Prueba'));
    final good = {...FakeSupabase.answers};
    hang();
    var stopped = false;
    for (var s = 0; s < 300; s++) {
      await t.pump(const Duration(seconds: 1));
      final now = all(t);
      final open = now.contains('Está de turno desde'), not = now.contains('Su turno sigue abierto, pero no está contando');
      expect(open != not, isTrue, reason: 'a los $s s dice las dos cosas, o ninguna');
      if (not) {
        expect(now, contains('y aquí pueden faltar alertas'));
        expect(now, isNot(contains('De turno ahora')), reason: 'a los $s s');
      }
      stopped = stopped || not;
      expect(now, isNot(contains(': nadie')));
    }
    expect(stopped, isTrue);
    expect(all(t), contains('Sin respuesta'));
    expect(all(t), contains('De turno a las '));

    FakeSupabase.answers.addAll(good);
    FakeSupabase.answers['alerts'] = [alert('a1', 'Beto lleva 9 min sin señales'), alert('a9', 'Falla nueva durante la caída')];
    await t.pump(const Duration(seconds: 61));
    await settle(t);
    expect(all(t), contains('Está de turno desde'));
    expect(all(t), contains('Conectado'));
    expect(all(t), contains('De turno ahora: Ana Ruiz, Persona Prueba'));
    expect(all(t), isNot(contains('no está contando')));
    expect(inCard(find.textContaining('Falla nueva durante la caída')), findsWidgets, reason: 'se pone al día');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C21 y C22: quien no confirmó su presencia no sale de turno, y no vuelve a contar sin tocar', (t) async {
    clock(t);
    await open(t);
    await t.pump(const Duration(minutes: 19, seconds: 5));
    expect(find.textContaining('Sigue ahí'), findsWidgets, reason: 'pregunta si sigue ahí');
    for (var i = 0; i < 62; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    await settle(t);
    expect(all(t), contains('Su turno sigue abierto, pero no está contando'));
    expect(all(t), contains('Falta confirmar'));
    expect(all(t), contains('No confirmó que sigue ahí. Toque Volver al turno para que el monitoreo siga cubierto.'));
    expect(all(t), contains('De turno ahora: Ana Ruiz'));
    expect(all(t), isNot(contains('Persona Prueba')));
    await t.pump(const Duration(minutes: 3));
    expect(all(t), contains('Falta confirmar'), reason: 'que conteste el sistema no confirma por la persona');
    await t.tap(find.text('Volver al turno'));
    await settle(t);
    expect(all(t), contains('Está de turno desde'));
    expect(all(t), contains('Conectado'));
    expect(find.text('Volver al turno'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });
}
