import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/alerts/alert_live.dart';
import 'package:saas_dag_app/alerts/case_watch.dart';
import 'package:saas_dag_app/alerts/web_alarm_state.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_track.dart';
import 'package:saas_dag_app/place.dart';
import 'package:saas_dag_app/screens/admin/admin_home.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/util/ritmo.dart';
import 'package:saas_dag_app/util/saves.dart';
import 'package:saas_dag_app/util/timed_http.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestClient;

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show healthy, notUpdated, person, settle, show;

/// Una consulta lenta no se amontona (docs/disenos/una-consulta-lenta-no-se-amontona.md; los números C son los de sus casos).
/// C19 está en caso_abierto_test.dart y C20 en auditoria/locales/base-lenta-sin-fila.js.

/// Un servidor que contesta cuando la prueba quiere, y anota lo que la app canceló, como hacen el navegador y el teléfono.
class Servidor extends http.BaseClient {
  final List<(http.BaseRequest, Completer<http.StreamedResponse>)> llegaron = [];
  final List<String> cancelaron = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest r) {
    final c = Completer<http.StreamedResponse>();
    llegaron.add((r, c));
    if (r is http.Abortable) {
      unawaited(r.abortTrigger?.then((_) {
        if (c.isCompleted) return;
        cancelaron.add(r.url.path);
        c.completeError(http.RequestAbortedException(r.url));
      }));
    }
    return c.future;
  }

  void contesta(int i, [String body = '[]']) => llegaron[i].$2.complete(http.StreamedResponse(Stream.value(body.codeUnits), 200));
}

/// Una lectura de mentira: cada pregunta queda esperando en [preguntas].
class Lectura {
  final List<Completer<String>> preguntas = [];
  final List<String> vistos = [];
  int fallas = 0;
  Future<String> call() => (preguntas..add(Completer())).last.future;
  bool ve(String x) {
    vistos.add(x);
    return true;
  }

  int get enCamino => preguntas.where((c) => !c.isCompleted).length;
}

void main() {
  final u = Uri.parse('https://x.test/rest/v1/alerts');
  Uri rpc(String n) => Uri.parse('https://x.test/rest/v1/rpc/$n');

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start(timed: true);
    await FakeSupabase.signIn();
  });

  void reloj(WidgetTester t) {
    Ritmo.time = PanicHost.time = t.binding.clock.now;
    addTearDown(() => Ritmo.time = PanicHost.time = DateTime.now);
  }

  group('qué se cancela', () {
    testWidgets('C1 y C3: el pánico, "Voy" y "Llegué" con la base lenta no se cancelan', (t) async {
      final s = Servidor();
      final c = TimedClient(inner: s);
      final fallas = <Object>[];
      final envios = ['panic_route', 'trigger_panic', 'attend_panic', 'panic_coming', 'panic_arrive', 'panic_answer', 'guard_beat'];
      for (final n in envios) {
        unawaited(c.post(rpc(n), body: '{}').then((_) {}, onError: (Object e) => fallas.add(e)));
      }
      for (final m in ['POST', 'PATCH', 'DELETE']) {
        unawaited(c.send(http.Request(m, u)).then((_) {}, onError: (Object e) => fallas.add(e)));
      }
      await t.pump(const Duration(seconds: 30));
      expect(fallas, everyElement(isA<TimeoutException>()));
      expect(fallas, hasLength(envios.length + 3), reason: 'se deja de esperar, y su cola lo repite con el mismo número');
      expect(s.cancelaron, isEmpty);
      expect(s.llegaron.where((x) => x.$1 is http.Abortable), isEmpty);
    });

    testWidgets('C2: con una lectura colgada, el SOS sale ya', (t) async {
      final s = Servidor();
      final c = TimedClient(inner: s);
      unawaited(c.get(u).then((_) {}, onError: (_) {}));
      final sos = c.post(rpc('panic_route'), body: '{}');
      await t.pump();
      expect(s.llegaron, hasLength(2));
      s.contesta(1, 'true');
      expect((await sos).body, 'true');
      await t.pump(const Duration(seconds: 30));
    });

    // docs/disenos/el-panel-pide-solo-lo-que-cambio.md
    for (final slow in [false, true]) {
      testWidgets('C30 del panel por partes: el pánico, "Voy" y un guardado salen igual aunque falle quien escucha los guardados${slow ? ', y sin respuesta' : ''}', (t) async {
        Future<(List<String>, List<Object?>)> send(void Function(Set<String>)? heard) async {
          if (heard != null) Saves.listen(heard);
          final s = Servidor();
          final c = TimedClient(inner: s);
          final got = <Object?>[];
          for (final n in ['panic_route', 'trigger_panic', 'panic_coming', 'attend_panic', 'guard_beat', 'save_site']) {
            unawaited(c.post(rpc(n), body: '{"p_id":"7"}').then((r) => got.add('${r.statusCode} ${r.body}'), onError: (Object e) => got.add(e.runtimeType)));
          }
          await t.pump();
          final sent = [for (final (r, _) in s.llegaron) '${r.method} ${r.url} ${(r as http.Request).body}'];
          if (!slow) {
            for (var i = 0; i < s.llegaron.length; i++) {
              s.contesta(i, '"$i"');
            }
          }
          await t.pump(const Duration(seconds: 30));
          if (heard != null) Saves.unlisten(heard);
          return (sent, got);
        }

        final alone = await send(null);
        expect(alone.$1, hasLength(6));
        expect(alone.$2, hasLength(6));
        var calls = 0;
        final errors = <FlutterErrorDetails>[];
        final before = FlutterError.onError;
        FlutterError.onError = errors.add;
        final broken = await send((_) {
          calls++;
          throw StateError('quien escucha falla');
        });
        FlutterError.onError = before;
        expect(broken.$1, alone.$1, reason: 'los mismos envíos');
        expect(broken.$2, alone.$2, reason: 'y las mismas respuestas');
        expect(calls, 6);
        expect(errors.map((e) => e.library), everyElement('saves'), reason: 'la falla se reporta como de quien escuchaba');
        expect(errors, hasLength(6));
      });
    }

    test('un guardado de varios envíos avisa una vez al terminar, también si se corta; después de cerrar no calla a los que siguen', () async {
      final heard = <Set<String>>[];
      void broken(Set<String> _) => throw StateError('quien escucha falla');
      void hear(Set<String> n) => heard.add(n);
      Saves.listen(broken);
      Saves.listen(hear);
      final before = FlutterError.onError;
      FlutterError.onError = (_) {};
      addTearDown(() {
        FlutterError.onError = before;
        Saves.unlisten(broken);
        Saves.unlisten(hear);
      });

      final late = Completer<void>();
      final done = await Saves.group(() async {
        Saves.sent(() => {'save_staff_file'});
        await Saves.group(() async => Saves.sent(() => {'profiles'})); // uno dentro de otro es el mismo guardado
        expect(heard, isEmpty, reason: 'todavía no termina');
        unawaited(late.future.then((_) => Saves.sent(() => {'panic_route'})));
        return 'listo';
      });
      expect(done, 'listo', reason: 'el formulario termina aunque falle quien escucha');
      expect(heard, [{'save_staff_file', 'profiles'}], reason: 'y los demás se enteran');

      late.complete();
      await pumpEventQueue();
      expect(heard.last, {'panic_route'}, reason: 'lo que sale después de cerrar avisa por su cuenta');

      await expectLater(
          Saves.group<void>(() async {
            Saves.sent(() => {'admin-users'});
            throw StateError('se cortó a la mitad');
          }),
          throwsStateError);
      expect(heard.last, {'admin-users'}, reason: 'lo que alcanzó a salir');
      Saves.sent(() => {'sites'});
      expect(heard.last, {'sites'});
      expect(heard, hasLength(4));
    });

    testWidgets('C11: una lectura que pasa de 25 s se cancela, también si la respuesta se queda a medias', (t) async {
      final s = Servidor();
      final c = TimedClient(inner: s);
      final fallas = <Object>[];
      unawaited(c.get(u).then((_) {}, onError: (Object e) => fallas.add(e)));
      unawaited(c.post(rpc('alert_case_stamp'), body: '{}').then((_) {}, onError: (Object e) => fallas.add(e)));
      final medias = StreamController<List<int>>();
      unawaited(c.get(u).then((_) {}, onError: (Object e) => fallas.add(e)));
      await t.pump();
      s.llegaron[2].$2.complete(http.StreamedResponse(medias.stream, 200));
      await t.pump(const Duration(seconds: 24));
      expect((fallas.length, s.cancelaron.length), (0, 0));
      await t.pump(const Duration(seconds: 1));
      expect(fallas, hasLength(3));
      expect(s.cancelaron, ['/rest/v1/alerts', '/rest/v1/rpc/alert_case_stamp']);
      await medias.close();
    });

    test('la lectura sale igual: dirección, cuerpo y permisos', () async {
      final s = Servidor();
      final r = TimedClient(inner: s).post(rpc('alert_rings'), body: '{"p_alert":"a1"}', headers: {'apikey': 'k'});
      await Future<void>.delayed(Duration.zero);
      final q = s.llegaron.single.$1 as http.Request;
      expect((q.method, q.url, q.body, q.headers['apikey']), ('POST', rpc('alert_rings'), '{"p_alert":"a1"}', 'k'));
      s.contesta(0);
      await r;
    });

    test('C18: toda función de la lista es de solo lectura en su última migración, salvo web_listen', () {
      final sql = [
        for (final f in Directory('supabase/migrations').listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path)))
          f.readAsStringSync().toLowerCase(),
      ].join('\n');
      for (final n in kReads) {
        final defs = RegExp('create (?:or replace )?function public\\.$n\\s*\\((.*?)\\bas\\s+\\\$', dotAll: true).allMatches(sql);
        expect(defs, isNotEmpty, reason: '$n no existe en las migraciones');
        final despues = sql.substring(defs.last.end);
        final cambiada = RegExp('alter function public\\.$n\\s*\\([^)]*\\)\\s+volatile').hasMatch(despues);
        expect(RegExp(r'\b(stable|immutable)\b').hasMatch(defs.last.group(1)!) && !cambiada, n != 'web_listen', reason: n);
      }
    });

    testWidgets('C32: una lectura de tabla que falla sale una sola vez, y su error llega de una vez', (t) async {
      final s = Servidor();
      final db = PostgrestClient('https://x.test/rest/v1', httpClient: TimedClient(inner: s), retryEnabled: kRestOptions.retryEnabled);
      final fallas = <Object>[];
      Future<void> pide() => db.from('alerts').select().then((_) {}, onError: (Object e) => fallas.add(e));
      for (var i = 0; i < 3; i++) {
        unawaited(pide());
      }
      await t.pump();
      s.llegaron[0].$2.completeError(const SocketException('sin red'));
      s.llegaron[1].$2.complete(http.StreamedResponse(Stream.value('{"message":"ocupada"}'.codeUnits), 503));
      await t.pump(const Duration(milliseconds: 100));
      expect(fallas, hasLength(2));
      await t.pump(const Duration(seconds: 25));
      expect(fallas.last, isA<TimeoutException>());
      await t.pump(const Duration(minutes: 3));
      expect((fallas.length, s.llegaron.length), (3, 3));
    });

    test('C32: toda conexión con la base lleva esas opciones', () {
      var n = 0;
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        for (final m in RegExp(r'\b(Supabase\.initialize|SupabaseClient|PostgrestClient)\(').allMatches(src)) {
          n++;
          final call = src.substring(m.end, (m.end + 700).clamp(0, src.length));
          expect(call.split(');\n').first, contains('postgrestOptions: kRestOptions'), reason: f.path);
        }
      }
      expect(n, 2);
    });

    testWidgets('C18: lo que no es una lectura no puede entrar al ritmo', (t) async {
      final c = TimedClient(inner: Servidor());
      Object? error;
      final r = Ritmo<http.Response>(() => c.post(rpc('alert_mark_seen'), body: '{}'),
          every: Every.panics, clock: false, got: (_) => true, failed: (e, _) => error = e);
      await r.now();
      expect(error, isA<AssertionError>());
      r.dispose();
      await t.pump(const Duration(minutes: 1));
    });
  });

  group('una lectura normal', () {
    Ritmo<String> normal(Lectura l, {Duration every = Every.panics, bool clock = true, Duration gap = Duration.zero}) =>
        Ritmo(l.call, every: every, clock: clock, gap: gap, got: l.ve, failed: (_, __) => l.fallas++);

    testWidgets('C10: la base tarda más que el ritmo: una sola en camino', (t) async {
      reloj(t);
      final l = Lectura();
      final r = normal(l);
      unawaited(r.start());
      for (var i = 0; i < 80; i++) {
        await t.pump(const Duration(seconds: 1));
        r.notice();
        expect(l.enCamino, 1);
      }
      r.dispose();
    });

    testWidgets('C12 y C13: si falla pregunta a los 20, 40 y 60 s, no más seguido; al contestar recupera su ritmo', (t) async {
      reloj(t);
      final l = Lectura();
      final salieron = <int>[];
      var ahora = 0, sirve = true;
      final r = Ritmo<String>(() async {
        salieron.add(ahora);
        return sirve ? 'bien' : throw const SocketException('lenta');
      }, every: Every.panics, got: l.ve, failed: (_, __) => l.fallas++);
      unawaited(r.start());
      Future<void> hasta(int s) async {
        while (ahora < s) {
          ahora++;
          await t.pump(const Duration(seconds: 1));
        }
      }

      sirve = false;
      await hasta(245);
      expect(salieron, [0, 20, 60, 120, 180, 240]);
      sirve = true;
      await hasta(345);
      expect(salieron.sublist(6), [300, 320, 340]);
      r.dispose();
    });

    testWidgets('C14 y C16: "Reintentar" o volver a la app preguntan ya, en medio del espaciado', (t) async {
      reloj(t);
      final l = Lectura();
      final r = normal(l);
      unawaited(r.start());
      l.preguntas.last.completeError('no');
      await t.pump(const Duration(seconds: 2));
      expect(l.fallas, 1);
      r.notice();
      await t.pump();
      expect(l.preguntas, hasLength(1), reason: 'un aviso espera su turno');
      bool? contesto;
      unawaited(r.now().then((x) => contesto = x));
      await t.pump();
      expect(l.preguntas, hasLength(2));
      l.preguntas.last.complete('bien');
      await t.pump();
      expect(contesto, isTrue);
      expect(l.vistos, ['bien']);
      r.pause();
      await t.pump(const Duration(minutes: 5));
      expect(l.preguntas, hasLength(2));
      unawaited(r.start());
      expect(l.preguntas, hasLength(3));
      r.dispose();
    });

    testWidgets('lo que pide la persona sale después de lo que ya iba en camino, y se entera de esa', (t) async {
      reloj(t);
      final l = Lectura();
      final r = normal(l);
      unawaited(r.start());
      bool? contesto;
      unawaited(r.now().then((x) => contesto = x));
      l.preguntas.first.complete('vieja');
      await t.pump();
      expect((contesto, l.preguntas.length), (null, 2));
      l.preguntas.last.completeError('no');
      await t.pump();
      expect(contesto, isFalse, reason: 'no se pudo: nunca "nada" como si fuera una respuesta');
      r.dispose();
    });

    testWidgets('C17: una de varias consultas se cuelga: a los 90 s suelta su lugar y sigue', (t) async {
      reloj(t);
      final l = Lectura();
      final r = normal(l);
      unawaited(r.start());
      await t.pump(const Duration(seconds: 89));
      expect((l.fallas, l.preguntas.length), (0, 1));
      await t.pump(const Duration(seconds: 1));
      expect(l.fallas, 1);
      l.preguntas.first.complete('tarde');
      await t.pump(const Duration(seconds: 20));
      expect(l.preguntas, hasLength(2));
      expect(l.vistos, isEmpty);
      r.dispose();
    });

    testWidgets('C15: al cerrar la pantalla lo que venía se cancela, no pinta y nadie queda esperando', (t) async {
      reloj(t);
      final s = Servidor();
      final c = TimedClient(inner: s);
      var pinto = 0;
      final r = Ritmo<http.Response>(() => c.get(u), every: Every.panics, got: (_) => ++pinto > 0, failed: (_, __) => pinto++);
      bool? contesto;
      unawaited(r.start().then((x) => contesto = x));
      await t.pump();
      r.dispose();
      await t.pump();
      expect((s.cancelaron.length, pinto, contesto), (1, 0, false));
      expect(await r.now(), isFalse);
      r.notice();
      await t.pump(const Duration(minutes: 5));
      expect(s.llegaron, hasLength(1));
    });

    testWidgets('C15: la persona cambia lo que se pregunta: lo que venía se cancela, no pinta, y sale otra ya aunque esté espaciada', (t) async {
      reloj(t);
      final l = Lectura();
      final r = Ritmo<String>(l.call, every: Every.panics, got: l.ve, failed: (_, __) => l.fallas++, clock: false);
      final quienes = <String>[];
      unawaited(r.now().then((ok) => quienes.add('primera $ok')));
      unawaited(r.now().then((ok) => quienes.add('segunda $ok')));
      await t.pump();
      unawaited(r.renew().then((ok) => quienes.add('nueva $ok')));
      expect(l.preguntas, hasLength(2), reason: 'sale ya, y lo que esperaba turno queda contestado con esta');
      l.preguntas[0].complete('vieja');
      await t.pump();
      expect([...l.vistos, ...quienes], isEmpty);
      l.preguntas[1].complete('nueva');
      await t.pump();
      expect(l.vistos, ['nueva']);
      expect(quienes, unorderedEquals(['primera true', 'segunda true', 'nueva true']));
      unawaited(r.now());
      l.preguntas[2].completeError('no');
      await t.pump();
      expect((l.preguntas.length, l.fallas), (3, 1));
      unawaited(r.renew());
      expect(l.preguntas, hasLength(4));
      r.dispose();
    });

    testWidgets('C24: diez avisos mientras una lista está espaciada: una sola carga, a su turno', (t) async {
      reloj(t);
      final l = Lectura();
      final r = normal(l, every: Every.notices, gap: Every.notices, clock: false);
      r.notice();
      l.preguntas.last.completeError('no');
      await t.pump();
      for (var i = 0; i < 10; i++) {
        r.notice();
        await t.pump(const Duration(seconds: 1));
      }
      expect(l.preguntas, hasLength(1));
      await t.pump(const Duration(seconds: 6));
      expect(l.preguntas, hasLength(2), reason: 'a los 16 s: el doble de 8');
      l.preguntas.last.complete('bien');
      await t.pump(const Duration(seconds: 1));
      r.notice();
      await t.pump(const Duration(seconds: 5));
      expect(l.preguntas, hasLength(2));
      await t.pump(const Duration(seconds: 2));
      expect(l.preguntas, hasLength(3), reason: 'contestó: vuelve a los 8 s');
      r.dispose();
    });
  });

  group('una lectura urgente', () {
    testWidgets('C5 y C21: con dos en camino no sale una tercera; el aviso que llegó sale apenas se libera una', (t) async {
      reloj(t);
      final l = Lectura();
      final r = Ritmo.urgent(l.call, every: Every.panics, got: l.ve);
      unawaited(r.start());
      await t.pump(const Duration(seconds: 90 - 1));
      expect(l.preguntas, hasLength(2));
      r.notice();
      r.notice();
      await t.pump();
      expect(l.preguntas, hasLength(2));
      l.preguntas.first.completeError('no');
      await t.pump();
      expect(l.preguntas, hasLength(3));
      await t.pump(const Duration(seconds: 1));
      expect(l.preguntas, hasLength(3), reason: 'los dos avisos eran una sola pregunta');
      r.dispose();
    });

    testWidgets('C7: la vieja que contesta después de la nueva no vale; la vieja que contesta antes sí', (t) async {
      reloj(t);
      final l = Lectura();
      final r = Ritmo.urgent(l.call, every: Every.panics, got: l.ve);
      unawaited(r.start());
      await t.pump(const Duration(seconds: 20));
      l.preguntas[1].complete('nueva');
      await t.pump();
      l.preguntas[0].complete('vieja');
      await t.pump();
      expect(l.vistos, ['nueva']);
      await t.pump(const Duration(seconds: 40));
      l.preguntas[2].complete('primera');
      await t.pump();
      l.preguntas[3].complete('segunda');
      await t.pump();
      expect(l.vistos, ['nueva', 'primera', 'segunda']);
      r.dispose();
    });

    testWidgets('quien la pide sabe a los 25 s de pedirla, aunque las dos de adelante sigan colgadas', (t) async {
      reloj(t);
      final l = Lectura();
      final r = Ritmo.urgent(l.call, every: Every.panics, got: l.ve);
      unawaited(r.start());
      await t.pump(const Duration(seconds: 20));
      bool? contesto;
      unawaited(r.now().then((x) => contesto = x));
      await t.pump(const Duration(seconds: 24));
      expect(contesto, isNull);
      await t.pump(const Duration(seconds: 1));
      expect(contesto, isFalse);
      r.dispose();
    });

    testWidgets('no se espacia aunque falle siempre', (t) async {
      reloj(t);
      var n = 0;
      final r = Ritmo<String>.urgent(() async {
        n++;
        throw 'no';
      }, every: Every.alarms, got: (_) => true);
      unawaited(r.start());
      await t.pump();
      for (var i = 0; i < 20; i++) {
        await t.pump(Every.alarms);
      }
      expect(n, 21);
      r.dispose();
    });

    testWidgets('el golpe de afuera y el del propio reloj, casi juntos, cuentan como uno', (t) async {
      reloj(t);
      var n = 0;
      final r = Ritmo<String>.urgent(() async => '${n++}', every: Every.alarms, got: (_) => true);
      unawaited(r.start());
      await t.pump(const Duration(milliseconds: 14900));
      for (var i = 0; i < 4; i++) {
        r.beat(); // el hilo aparte, un instante antes que el reloj de la página
        r.beat();
        await t.pump(Every.alarms);
      }
      expect(n, 6, reason: 'al abrir y cada 15 s: a los 14.9, 29.9, 44.9, 59.9 y 74.9');
      r.dispose();
    });

    testWidgets('con los dos relojes, dé primero el que dé y a la distancia que sea, se pregunta a su ritmo', (t) async {
      reloj(t);
      for (var ms = 1; ms < Every.alarms.inMilliseconds; ms += 499) {
        var n = 0;
        final r = Ritmo<String>.urgent(() async => '${n++}', every: Every.alarms, got: (_) => true);
        unawaited(r.start());
        await t.pump(Duration(milliseconds: ms)); // el hilo aparte arrancó después que el reloj de la página
        final hilo = Timer.periodic(Every.alarms, (_) => r.beat());
        await t.pump(const Duration(seconds: 120) - Duration(milliseconds: ms));
        // La primera y sus 8 vueltas. Si el hilo va más de media vuelta atrás, la primera de él cuenta y de ahí en adelante van juntos.
        expect(n, ms < Every.alarms.inMilliseconds ~/ 2 ? 9 : lessThanOrEqualTo(10), reason: 'a $ms ms');
        hilo.cancel();
        r.dispose();
      }
    });

    testWidgets('si al teléfono le corrigen la hora dos horas atrás, nada se queda esperando a que el reloj la alcance', (t) async {
      var atras = Duration.zero;
      reloj(t);
      Ritmo.time = () => t.binding.clock.now().subtract(atras);
      final l = Lectura();
      final r = Ritmo<String>(l.call, every: Every.panics, got: l.ve, clock: false);
      var golpes = 0;
      final u = Ritmo<String>.urgent(() async => 'bien', every: Every.alarms, got: (_) => true, onBeat: () => golpes++, clock: false);
      u.beat();
      unawaited(r.now());
      await t.pump(const Duration(seconds: 5));
      atras = const Duration(hours: 2);
      l.preguntas[0].completeError('no');
      await t.pump();
      r.notice();
      u.beat();
      await t.pump(const Duration(minutes: 1));
      expect((l.preguntas.length, golpes), (2, 2));
      r.dispose();
      u.dispose();
    });

    testWidgets('C31: 45 s sin respuesta de las alarmas se dice; con respuestas que tardan 15 s, no', (t) async {
      reloj(t);
      var sirve = true;
      final dicho = <bool>[];
      late final Ritmo<String> r;
      r = Ritmo.urgent(() async {
        await Future<void>.delayed(const Duration(seconds: 15));
        return sirve ? 'bien' : throw 'no';
      }, every: Every.alarms, got: (_) => true, onBeat: () => dicho.add(WebAlarmState.lost(r.silence)));
      unawaited(r.start());
      for (var i = 0; i < 300; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(dicho, everyElement(isFalse));
      sirve = false;
      dicho.clear();
      for (var i = 0; i < 90; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(dicho.last, isTrue);
      expect(dicho.where((x) => !x).length, inInclusiveRange(2, 3), reason: 'ni antes de 45 s ni mucho después');
      r.dispose();
      await t.pump(const Duration(seconds: 20));
    });
  });

  group('la pantalla roja', () {
    var pitidos = 0;
    var callados = 0;
    String hora() => DateTime.now().toUtc().toIso8601String();
    Map<String, dynamic> panico(String id, {bool sitio = true, bool subio = false}) => {
          'id': id, 'site_id': sitio ? 's' : null, 'sites': sitio ? {'name': 'Casa'} : null, 'sender_id': 'beto', 'sender_role': 'guard',
          'sender_name': 'Beto $id', 'happened_at': hora(), 'created_at': hora(), 'attended_at': null, 'closed_at': null,
          'supervisors_at': null, 'escalated_at': subio ? hora() : null,
        };
    Future<Object?> nunca() => Completer<Object?>().future;

    /// [lista]: los pánicos sin cerrar; [demas]: qué pasó con uno que ya no viene y si hay un SOS propio.
    void base({required Object? Function() lista, Object? Function()? demas}) => FakeSupabase.answers['panic_events'] =
        (Uri u) => u.queryParameters['closed_at'] == 'is.null' && u.queryParameters['sender_id'] == null ? lista() : (demas == null ? <Object>[] : demas());

    int listas() => FakeSupabase.asked.where((x) => x == 'panic_events').length;

    Future<void> pasan(WidgetTester t, int s) async {
      for (var i = 0; i < s * 2; i++) {
        await t.pump(const Duration(milliseconds: 500));
      }
    }

    Future<void> abre(WidgetTester t, AppRole rol) async {
      reloj(t);
      t.view.physicalSize = const Size(720, 2800);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      final p = Profile(id: FakeSupabase.uid, role: rol, fullName: 'Ana', active: true, companyId: 'c');
      await t.pumpWidget(MaterialApp(home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Text('Inicio'))))));
      await t.pump();
      await t.pump();
    }

    final roja = find.widgetWithText(FilledButton, 'VOY EN CAMINO');

    setUp(() {
      pitidos = callados = 0;
      FakeSupabase.answers.clear();
      FakeSupabase.failures.clear();
      FakeSupabase.asked.clear();
      final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'SystemSound.play') pitidos++;
        return null;
      });
      m.setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (c) async {
        if (c.method == 'stopAll') callados++;
        return null;
      });
    });

    Future<void> suena(WidgetTester t, {bool si = true}) async {
      pitidos = 0;
      await pasan(t, 3);
      expect(roja, si ? findsWidgets : findsNothing);
      expect(pitidos, si ? greaterThan(0) : 0);
    }

    testWidgets('C4: la lista se cuelga y entra un pánico: la vuelta siguiente, a los 20 s, lo trae', (t) async {
      base(lista: nunca);
      await abre(t, AppRole.supervisor);
      base(lista: () => [panico('p1')]);
      await pasan(t, 19);
      expect(roja, findsNothing);
      await pasan(t, 2);
      await suena(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C6: la base contesta siempre en 15 s: la sirena arranca con la lista, a los 15 s', (t) async {
      Future<Object?> lento(Object? x) => Future.delayed(const Duration(seconds: 15), () => x);
      base(lista: () => lento([panico('p1')]), demas: () => lento(<Object>[]));
      await abre(t, AppRole.supervisor);
      await pasan(t, 14);
      expect((pitidos, roja.evaluate().length), (0, 0));
      await pasan(t, 2);
      await suena(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C8: se cuelga lo que acompaña: suena igual y la lista sigue a su ritmo', (t) async {
      base(lista: () => [panico('p1')], demas: nunca);
      FakeSupabase.answers['panic_responders'] = (Uri _) => nunca();
      await abre(t, AppRole.supervisor);
      await suena(t);
      base(lista: () => [panico('p1'), panico('p2')], demas: nunca);
      await pasan(t, 20);
      expect(find.textContaining(' de 2'), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C33: los teléfonos del sitio fallan la primera vez: salen a la siguiente sin tocar nada, y no se piden más', (t) async {
      int veces() => FakeSupabase.asked.where((x) => x == 'site_emergency_numbers').length;
      final bomberos = find.text('BOMBEROS · 123');
      base(lista: () => [panico('p1')]);
      FakeSupabase.failures['site_emergency_numbers'] = {'code': '57014', 'message': 'lenta'};
      await abre(t, AppRole.supervisor);
      await suena(t);
      expect((veces(), bomberos.evaluate().length), (1, 0));
      FakeSupabase.failures.clear();
      FakeSupabase.answers['site_emergency_numbers'] = [{'site_id': 's', 'kind': 'fire', 'label': 'Bomberos', 'phone': '123'}];
      await pasan(t, 45);
      expect((veces(), bomberos.evaluate().length), (2, 1));
      await pasan(t, 120);
      expect(veces(), 2);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C34: al recargar con mala señal se sigue preguntando si hay un SOS en ruta abierto, y su posición vuelve a salir', (t) async {
      final (pos, post, native, open, arranca) =
          (PanicTrack.readPos, PanicTrack.post, PanicTrack.nativeResume, PanicTrack.readOpen, PanicTrack.nativeStart);
      var preguntas = 0, falla = true;
      String? abierto = 'p1';
      final mandadas = <String>[];
      PanicTrack.nativeResume = () async => false;
      PanicTrack.readPos = () async => const Place(lat: 14.6, lng: -90.5, accuracyM: 8);
      PanicTrack.post = (id, _) async {
        mandadas.add(id);
        return false; // con una basta: el servidor dice que ya no hace falta
      };
      PanicTrack.readOpen = (_) async {
        preguntas++;
        return falla ? throw const SocketException('sin señal') : abierto;
      };
      try {
        base(lista: () => <Object>[]);
        await abre(t, AppRole.supervisor);
        await pasan(t, 5);
        expect(preguntas, 1);
        expect(mandadas, isEmpty);
        falla = false;
        await pasan(t, 45);
        expect(preguntas, 2);
        expect(mandadas, ['p1']);
        await pasan(t, 120);
        expect(preguntas, 2);
        await FakeSupabase.closeScreen(t);

        abierto = null; // no hay ninguno abierto: tampoco se pide más
        await abre(t, AppRole.supervisor);
        await pasan(t, 120);
        expect((preguntas, mandadas.length), (3, 1));
        await FakeSupabase.closeScreen(t);

        falla = true; // cerró sesión: se deja de preguntar
        await abre(t, AppRole.supervisor);
        await FakeSupabase.closeScreen(t);
        await pasan(t, 120);
        expect(preguntas, 4);

        // La respuesta venía en camino cuando cerró sesión, o cuando apretó otro SOS: ya no se sigue el viejo.
        for (final otroSos in [false, true]) {
          final tarde = Completer<String?>();
          mandadas.clear();
          PanicTrack.readOpen = (_) => tarde.future;
          await abre(t, AppRole.supervisor);
          if (otroSos) {
            PanicTrack.nativeStart = (_, __) async => false;
            await PanicTrack.start('nuevo', 'k');
          } else {
            await FakeSupabase.closeScreen(t);
          }
          tarde.complete('viejo');
          await pasan(t, 45);
          expect(mandadas, otroSos ? ['nuevo'] : isEmpty);
          if (otroSos) await FakeSupabase.closeScreen(t);
        }

        // Cerró sesión mientras el teléfono todavía no decía si su servicio lo lleva.
        final servicio = Completer<bool>();
        PanicTrack.nativeResume = () => servicio.future;
        preguntas = 0;
        PanicTrack.readOpen = (_) async => '${preguntas++}';
        await abre(t, AppRole.supervisor);
        await FakeSupabase.closeScreen(t);
        servicio.complete(false);
        await pasan(t, 45);
        expect(preguntas, 0);
      } finally {
        PanicTrack.readPos = pos;
        PanicTrack.nativeStart = arranca;
        PanicTrack.post = post;
        PanicTrack.nativeResume = native;
        PanicTrack.readOpen = open;
      }
    });

    testWidgets('C9: la base deja de contestar: la pantalla roja sigue ahí y sonando', (t) async {
      base(lista: () => [panico('p1')]);
      await abre(t, AppRole.supervisor);
      base(lista: nunca, demas: nunca);
      await pasan(t, 90);
      await suena(t);
      FakeSupabase.answers.clear();
      FakeSupabase.allDown = {'code': '57014', 'message': 'lenta'};
      addTearDown(() => FakeSupabase.allDown = null);
      await pasan(t, 60);
      await suena(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: al supervisor le suena ya el de un sitio; el de fuera de turno se le muestra al vencer la pregunta', (t) async {
      FakeSupabase.answers['rpc/panic_off_duty_mine'] = (Uri _) => nunca();
      base(lista: () => [panico('p1'), panico('p2', sitio: false)]);
      await abre(t, AppRole.supervisor);
      await suena(t);
      expect(find.textContaining(' de 2'), findsNothing);
      await pasan(t, 24);
      expect(find.textContaining(' de 2'), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: al administrador le suena ya el que el servidor subió; los demás, si cubre monitoreo, apenas contesta', (t) async {
      final turno = Completer<Object?>();
      FakeSupabase.answers['monitor_shifts'] = (Uri _) => turno.future;
      base(lista: () => [panico('p1', subio: true), panico('p2')]);
      await abre(t, AppRole.companyAdmin);
      await suena(t);
      expect(find.textContaining(' de 2'), findsNothing);
      turno.complete([{'id': 'm1'}]);
      await pasan(t, 1);
      expect(find.textContaining(' de 2'), findsWidgets);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: al administrador que no cubre, y al que no se le pudo preguntar, no le suena el que no ha subido', (t) async {
      FakeSupabase.answers['monitor_shifts'] = <Object>[];
      base(lista: () => [panico('p1')]);
      await abre(t, AppRole.companyAdmin);
      await suena(t, si: false);
      FakeSupabase.failures['monitor_shifts'] = {'code': '57014', 'message': 'lenta'};
      await pasan(t, 20);
      await suena(t, si: false);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C9 y C25: lo que ya le suena al administrador que cubre no se calla mientras la pregunta está pendiente o falla', (t) async {
      FakeSupabase.answers['monitor_shifts'] = [{'id': 'm1'}];
      base(lista: () => [panico('p1')]);
      await abre(t, AppRole.companyAdmin);
      await suena(t);
      callados = 0;
      FakeSupabase.answers['monitor_shifts'] = (Uri _) => nunca();
      for (var i = 0; i < 60; i++) {
        await pasan(t, 1);
        expect(roja, findsWidgets);
      }
      FakeSupabase.failures['monitor_shifts'] = {'code': '57014', 'message': 'lenta'};
      await pasan(t, 60);
      await suena(t);
      expect(callados, 0);
      FakeSupabase.failures.clear();
      FakeSupabase.answers['monitor_shifts'] = <Object>[];
      await pasan(t, 45);
      await suena(t, si: false); // solo una respuesta que lo diga lo quita
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25: mientras no se sabe si le toca, la app no le manda callar al teléfono, que puede estar sonando', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final turno = Completer<Object?>();
        FakeSupabase.answers['monitor_shifts'] = (Uri _) => turno.future;
        base(lista: () => [panico('p1')]);
        await abre(t, AppRole.companyAdmin);
        await pasan(t, 10);
        expect(callados, 0);
        turno.complete(<Object>[]);
        await pasan(t, 1);
        expect(callados, 1);
        await FakeSupabase.closeScreen(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('C9: el pánico que ya atendió no vuelve a sonar aunque la lista falle después y "¿le toca?" conteste tarde', (t) async {
      final turno = Completer<Object?>();
      FakeSupabase.answers['monitor_shifts'] = (Uri _) => turno.future;
      FakeSupabase.answers['rpc/attend_panic'] = true;
      base(lista: () => [panico('p1', subio: true), panico('p2')], demas: nunca);
      await abre(t, AppRole.companyAdmin);
      await suena(t);
      FakeSupabase.failures['panic_events'] = {'code': '57014', 'message': 'lenta'};
      await t.tap(roja.first);
      await pasan(t, 5);
      expect(find.text('USTED VA EN CAMINO'), findsOneWidget);
      turno.complete(<Object>[]);
      await pasan(t, 45);
      await suena(t, si: false);
      expect(find.text('USTED VA EN CAMINO'), findsOneWidget);
      // Solo una lista que salió después lo suelta: si el servidor lo reabrió, vuelve a sonar.
      FakeSupabase.failures.clear();
      await pasan(t, 20);
      await suena(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C9: una respuesta que salió antes de atender no le quita "Ayuda en camino"', (t) async {
      final vieja = Completer<Object?>();
      FakeSupabase.answers['rpc/attend_panic'] = true;
      base(lista: () => [panico('p1')]);
      await abre(t, AppRole.supervisor);
      await suena(t);
      base(lista: () => vieja.future);
      await pasan(t, 20); // sale otra, y se queda en camino
      final mio = {...panico('p1'), 'attended_at': hora(), 'attended_by': FakeSupabase.uid};
      base(lista: nunca, demas: nunca);
      await t.tap(roja.first);
      await pasan(t, 1);
      vieja.complete([panico('p1')]);
      for (var i = 0; i < 20; i++) {
        await pasan(t, 1);
        expect(find.text('USTED VA EN CAMINO'), findsOneWidget);
      }
      base(lista: () => [mio]);
      await pasan(t, 30);
      expect(find.text('USTED VA EN CAMINO'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C26: un pánico reducido cumple 2 min con la base sin contestar: una pregunta, y a los 25 s vuelve a sonar', (t) async {
      base(lista: () => [panico('p1')]);
      FakeSupabase.answers['alerts'] = <Object>[];
      await abre(t, AppRole.supervisor);
      await t.tap(find.text('VER CASO Y MÁS OPCIONES'));
      await pasan(t, 1);
      await suena(t, si: false);
      base(lista: nunca, demas: nunca);
      await pasan(t, 114);
      expect(roja, findsNothing);
      await pasan(t, 34);
      await suena(t);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C26: si contesta que ya se cerró, no vuelve', (t) async {
      base(lista: () => [panico('p1')]);
      await abre(t, AppRole.supervisor);
      await t.tap(find.text('VER CASO Y MÁS OPCIONES'));
      await pasan(t, 100);
      base(lista: () => <Object>[]);
      await pasan(t, 60);
      await suena(t, si: false);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C22: con la página oculta los pánicos siguen; el caso abierto no pregunta, y al volver pregunta de una vez', (t) async {
      base(lista: () => <Object>[]);
      FakeSupabase.answers.addAll({'rpc/alert_case_stamp': 'h', 'rpc/alert_unread': <Object>[]});
      int huellas() => FakeSupabase.asked.where((x) => x == 'rpc/alert_case_stamp').length;
      await abre(t, AppRole.supervisor);
      final caso = CaseView('a1', load: () async => () {}, setState: (p) => p())..open();
      await pasan(t, 1);
      final b = t.binding;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
        b.handleAppLifecycleStateChanged(s);
      }
      final (antes, panicos) = (huellas(), listas());
      await pasan(t, 45);
      expect(huellas(), antes);
      expect(listas(), greaterThan(panicos + 1));
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        b.handleAppLifecycleStateChanged(s);
      }
      await t.pump();
      expect(huellas(), antes + 1);
      caso.close();
      await FakeSupabase.closeScreen(t);
    });
  });

  group('los avisos en vivo', () {
    setUp(() {
      FakeSupabase.answers
        ..clear()
        ..addAll({'alerts': <Object>[], 'rpc/alert_unread': <Object>[], 'rpc/alert_engine_on': false, 'rpc/alert_case_stamp': 'h'});
      FakeSupabase.failures.clear();
      FakeSupabase.asked.clear();
    });
    int veces(String x) => FakeSupabase.asked.where((y) => y == x).length;
    Future<void> pasan(WidgetTester t, int s) async {
      for (var i = 0; i < s; i++) {
        await t.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('C11 y C29: la lista dice que no se pudo actualizar; con lo que hace la persona pregunta ya aunque esté espaciada', (t) async {
      reloj(t);
      FakeSupabase.failures['alerts'] = {'code': '57014', 'message': 'lenta'};
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard()))));
      await pasan(t, 2);
      expect(find.textContaining(notUpdated), findsWidgets);
      final antes = veces('alerts');
      AlertLive.instance.tick.value++;
      await pasan(t, 2);
      expect(veces('alerts'), antes, reason: 'un aviso espera su turno');
      FakeSupabase.failures.clear();
      unawaited(CaseView.acted('a1'));
      await pasan(t, 1);
      expect(veces('alerts'), antes + 1);
      expect(find.textContaining(notUpdated), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C30: con la cuenta de sin leer colgada, el aviso llega igual al caso y a las listas', (t) async {
      reloj(t);
      FakeSupabase.answers['rpc/alert_unread'] = (Uri _) => Completer<Object?>().future;
      await t.pumpWidget(const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: SiteAlertsCard()))));
      final caso = CaseView('a1', load: () async => () {}, setState: (p) => p())..open();
      await pasan(t, 9);
      final (lista, huella) = (veces('alerts'), veces('rpc/alert_case_stamp'));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed); // avisa como un cambio en vivo: "algo pudo cambiar"
      await t.pump(const Duration(milliseconds: 500));
      await t.pump();
      expect((veces('alerts'), veces('rpc/alert_case_stamp')), (lista + 1, huella + 1));
      final minuto = veces('alerts');
      await pasan(t, 65);
      expect(veces('alerts'), greaterThan(minuto), reason: 'y el repaso de cada minuto tampoco la espera');
      caso.close();
      await FakeSupabase.closeScreen(t);
    });
  });

  // C23. Una prueba no puede adivinar qué hace un reloj: aquí está la tabla del diseño, archivo por archivo. Uno nuevo sale en rojo, y
  // quien lo agregue tiene que decir su tipo. "Lee la base" solo se achica: toda lectura que se repite va por lib/util/ritmo.dart.
  const relojes = <String, (int, String)>{
    'lib/panic/guard_panic.dart': (3, 'envía: pánico sin sesión, y hasta cuándo se sigue el del carril'),
    'lib/panic/panic_outbox.dart': (1, 'envía'),
    'lib/panic/panic_voy.dart': (1, 'envía'),
    'lib/panic/panic_track.dart': (1, 'envía'),
    'lib/panic/panic_lane.dart': (1, 'envía'),
    'lib/screens/supervisor/supervisor_home.dart': (1, 'envía: supervisor_beat'),
    'lib/screens/monitor/monitor_home.dart': (3, 'envía monitor_beat; repinta cada 1 s; segundo PR: 60 s, que pide por el ritmo'),
    'lib/panic/panic.dart': (3, 'cuenta de 1 s, sonido de 2 s, y pánico reducido de 5 s, que pregunta por el ritmo'),
    'lib/screens/guard/guard_patrol.dart': (2, 'repinta cada 20 s; segundo PR: 60 s'),
    'lib/screens/guard/guard_reports.dart': (2, 'repinta cada 20 s; segundo PR: 60 s'),
    'lib/screens/monitor/beep_web.dart': (1, 'suena'),
    'lib/widgets/breathing.dart': (1, 'repinta'),
    'lib/vista/vista_estado.dart': (2, 'reproduce la ronda; segundo PR: 30 s'),
    'lib/alerts/alert_live.dart': (1, 'espera corta: 400 ms'),
    'lib/screens/condo/client_visits.dart': (1, 'espera corta: búsqueda'),
    'lib/screens/sites/visit_history.dart': (1, 'espera corta: búsqueda'),
    'lib/screens/guard/guard_beat.dart': (1, 'espera corta: confirmar GPS'),
    'lib/screens/guard/my_entry.dart': (1, 'repinta una vez, a la hora en que ya puede recibir'),
    'lib/alerts/coalesced_loader.dart': (1, 'espera corta: tope de una carga'),
    'lib/panic/panic_answer.dart': (1, 'espera corta: hasta cuándo se insiste al atender (PR 283)'),
    'lib/util/ritmo.dart': (2, 'el golpe del ritmo y su espaciado'),
    'lib/alerts/web_alarm_web.dart': (1, 'hilo aparte: le da el golpe al ritmo'),
    'lib/screens/supervisor/cover_active.dart': (1, 'segundo PR: 45 s'),
    'lib/screens/supervisor/cover_off_card.dart': (1, 'segundo PR: 45 s'),
    'lib/screens/admin/supervisors_status_card.dart': (1, 'segundo PR: 60 s'),
    'lib/screens/admin/phones_card.dart': (2, 'segundo PR: 60 s'),
    'lib/screens/guard/guard_relief.dart': (1, 'segundo PR: 60 s'),
    'lib/screens/guard/guard_alert_chat.dart': (1, 'segundo PR: 30 s'),
    'lib/screens/guard/que_paso.dart': (1, 'segundo PR: 45 s'),
    'lib/notebook/note_sender.dart': (1, 'el cartero del cuaderno: la hora del próximo intento'),
    'lib/screens/guard/guard_home.dart': (2, 'cola del guarda, 45 s, con su propio orden; espera corta: 15 min tras el pánico'),
    'lib/screens/gate/gate_session.dart': (1, 'garita, 30 s: envía su cola en la misma vuelta'),
    'lib/auth/auth_gate.dart': (2, 'sesión, 5 min; ficha guardada, 30 s'),
  };

  // C35. Una lectura de pánico que se pide sola se repite hasta que conteste. La que no va por el ritmo dice aquí por qué.
  const lecturasDePanico = <String, (int, String)>{
    'lib/panic/panic.dart': (7, 'seis por el ritmo; el caso que se abre al tocar: si falla, se lo dice a la persona'),
    'lib/panic/emergency_calls.dart': (1, 'por el ritmo: quién va'),
    'lib/panic/panic_track.dart': (1, 'por el ritmo: si hay un SOS en ruta abierto'),
    'lib/panic/panic_lane.dart': (1, 'insiste por su cuenta: si ya atendieron, antes del SMS'),
    'lib/panic/panic_outbox.dart': (2, 'insiste por su cuenta: si ya atendieron, antes del SMS; y el nombre de quien pide auxilio, con lo guardado en el teléfono'),
  };

  group('C15: una respuesta que salió antes no le gana a lo que la persona acaba de hacer', () {
    setUp(() {
      FakeSupabase.answers
        ..clear()
        ..addAll(healthy());
      FakeSupabase.failures.clear();
      FakeSupabase.asked.clear();
    });
    tearDown(FakeSupabase.answers.clear);

    testWidgets('el súper administrador cambia de empresa con una carga en camino: se queda en la que eligió', (t) async {
      const empresas = [{'id': 'c1', 'name': 'Empresa Uno'}, {'id': 'c2', 'name': 'Empresa Dos'}];
      FakeSupabase.answers['profiles'] =
          (Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}' ? [{'company_id': null, 'role': 'super_admin'}] : <Object>[];
      FakeSupabase.answers['companies'] = empresas;
      await show(t, AdminHome(profile: person(AppRole.superAdmin)), size: const Size(900, 3000));
      String? elegida() => t.widget<DropdownButton<String>>(find.byType(DropdownButton<String>).first).value;
      expect(elegida(), 'c1');
      final vieja = Completer<Object?>();
      FakeSupabase.answers['companies'] = (Uri _) => vieja.future;
      FakeSupabase.asked.clear();
      await t.tap(find.descendant(of: find.byType(AppBar), matching: find.byTooltip('Actualizar')));
      await settle(t);
      expect(FakeSupabase.asked, contains('companies'));
      FakeSupabase.answers['companies'] = empresas;
      t.widget<DropdownButton<String>>(find.byType(DropdownButton<String>).first).onChanged!('c2');
      vieja.complete(empresas);
      await settle(t);
      await settle(t);
      expect(elegida(), 'c2');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('monitoreo termina su turno: la respuesta vieja no lo vuelve a poner de turno', (t) async {
      FakeSupabase.answers['monitor_shifts'] = [{'id': 'm1', 'started_at': '2026-12-26T12:00:00Z'}];
      await show(t, MonitorHome(profile: person(AppRole.monitoreo)), size: const Size(900, 3000));
      final vieja = Completer<Object?>();
      FakeSupabase.answers['rpc/monitor_status'] = (Uri _) => vieja.future;
      await t.pump(const Duration(seconds: 61));
      await settle(t);
      FakeSupabase.answers['rpc/monitor_status'] = (Uri _) => Completer<Object?>().future;
      FakeSupabase.answers['monitor_shifts'] = <Object>[];
      await t.tap(find.text('Terminar turno').first);
      await settle(t);
      await t.tap(find.text('Terminar').last);
      await settle(t);
      expect(FakeSupabase.asked, contains('rpc/monitor_end'));
      FakeSupabase.asked.clear();
      vieja.complete({'on_duty': <Object>[], 'required': false, 'presence_minutes': 20});
      await settle(t);
      await t.pump(const Duration(seconds: 46));
      expect(FakeSupabase.asked, isNot(contains('rpc/monitor_beat')));
      await FakeSupabase.closeScreen(t);
    });
  });

  test('C35: ninguna lectura de pánico se pide una sola vez y calla', () {
    final hay = <String, int>{};
    for (final f in Directory('lib/panic').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final n = RegExp(r"\.from\('(?!avatars)").allMatches(f.readAsStringSync()).length;
      if (n > 0) hay[f.path] = n;
    }
    expect(hay, {for (final e in lecturasDePanico.entries) e.key: e.value.$1});
  });

  test('C23: ninguna pantalla repite una lectura con reloj propio', () {
    final hay = <String, int>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final src = f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
      final n = RegExp(r'(?<![\w])Timer(\.periodic)?\(|Stream\.periodic|setInterval\(').allMatches(src).length;
      if (n > 0) hay[f.path] = n;
    }
    expect(hay, {for (final e in relojes.entries) e.key: e.value.$1});
  });
}
