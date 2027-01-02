import 'dart:async';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/errors/error_reporter.dart';
import 'package:saas_dag_app/notebook/note_door.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/phone_clock.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' show ClientException, Response;
import 'package:http/testing.dart';

import 'support/fake_supabase.dart';
import 'support/notebook.dart';
import 'support/phone_up.dart';

/// La foto "foto" da error al leerse las primeras [times] veces.
class _BadPhoto extends MemoryFiles {
  _BadPhoto(this.times);
  int times;
  @override
  Future<Uint8List?> photo(String id) async => id == 'foto' && times-- > 0 ? throw const FileSystemException('no se pudo abrir') : super.photo(id);
}

/// Los fallos que la app reporta.
class _Reports implements ErrorSink {
  final List<String> said = [];
  @override
  Future<void> send(ErrorReport r) async => said.add('${r.area}: ${r.message}');
}

/// Algo falla en el teléfono, sin llegar a hablar con el servidor.
class _BrokenDoor extends FakeDoor {
  _BrokenDoor({this.panic = false, this.account = false, FutureOr<DoorAnswer> Function(Note)? answer}) : super(answer);
  bool panic, account;
  @override
  Future<bool> panicWaiting(String person, String panicId) async => panic ? throw StateError('no se pudo leer') : false;
  @override
  Future<void> ask(role) async => [await super.ask(role), if (account) throw StateError('no se pudo leer')];
}

/// El cartero (docs/disenos/la-app-sube-por-la-puerta.md): cuándo manda, qué hace con cada respuesta y cuándo insiste.
void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final m in [FakeSupabase.answers, FakeSupabase.failures, FakeSupabase.sent]) {
      m.clear();
    }
    FakeSupabase.asked.clear();
  });
  final noSignal = ClientException('sin red');

  testWidgets('C1 diez cosas de clases distintas sin señal: al volver suben todas, en orden, una vez y con su hora', (t) async {
    var up = false;
    final p = await Phone.on(t, door: FakeDoor((n) => up ? applied : throw noSignal));
    await p.start();
    final ten = DateTime(2027, 1, 1, 10);
    const kinds = ['verification', 'handover', 'entry', 'exit', 'log', 'incident', 'report', 'patrol_scan', 'alert_reply', 'rotate'];
    for (final (i, k) in kinds.indexed) {
      await p.add(k, id: '$i', at: ten.add(Duration(minutes: i)), data: {if (k == 'exit') 'p_id': '2'});
    }
    await p.wait(1);
    expect(p.book.pendingOf(beto).length, 10);
    expect(p.sender.trouble, SendTrouble.noSignal);
    up = true;
    p.door.sent.clear();
    await p.wait(301);
    expect(p.door.ids, [for (var i = 0; i < 10; i++) '$i']);
    expect([for (final n in p.door.sent) n.at], [for (var i = 0; i < 10; i++) ten.add(Duration(minutes: i))]);
    expect(p.book.pendingOf(beto), isEmpty);
    expect(p.files.notes.keys.where((k) => k.startsWith('n~')), isEmpty);
    await p.off();
  });

  group('C7 cada respuesta', () {
    Future<Phone> two(WidgetTester t, DoorAnswer first) async {
      final p = await Phone.on(t, door: FakeDoor((n) => n.id == 'a' ? first : applied));
      await p.start();
      await p.add('log', id: 'a');
      await p.add('log', id: 'b');
      await p.wait(0);
      return p;
    }

    testWidgets('aplicada: se borra y no queda renglón', (t) async {
      final p = await two(t, applied);
      expect([p.book.pendingOf(beto), p.book.answeredOf(beto)], [isEmpty, isEmpty]);
      expect(p.book.stateOf('a'), NoteState.applied);
      await p.off();
    });
    for (final (a, state) in [(NoteAnswer.review, NoteState.review), (NoteAnswer.refused, NoteState.refused)]) {
      testWidgets('${a.db}: deja de insistir, queda el renglón con su motivo y si avisó, y la siguiente sale', (t) async {
        final p = await two(t, says(a, reason: 'no tiene turnos', told: true));
        await p.wait(3600);
        expect(p.door.ids, ['a', 'b']);
        final n = p.book.answeredOf(beto).single;
        expect((n.id, n.end!.reason, n.end!.told, p.book.stateOf('a')), ('a', 'no tiene turnos', true, state));
        await p.off();
      });
    }
    testWidgets('otra_vez con segundos: espera todo ese tiempo, y sigue en orden', (t) async {
      final p = await two(t, says(NoteAnswer.again, wait: 20));
      expect(p.door.ids, ['a']);
      await p.wait(19);
      expect(p.door.ids, ['a']);
      p.door.answer = null;
      await p.wait(2);
      expect(p.door.ids, ['a', 'a', 'b']);
      await p.off();
    });
    testWidgets('otra_vez sin segundos: falla solo esa, la otra sale, y se dice si ya se avisó', (t) async {
      final p = await two(t, says(NoteAnswer.again));
      expect(p.door.ids, ['a', 'b']);
      expect(p.book.pendingOf(beto).single.failing!.told, isFalse);
      p.door.answer = (_) => says(NoteAnswer.again, told: true);
      await p.wait(46);
      expect(p.door.ids, ['a', 'b', 'a']);
      expect(p.book.pendingOf(beto).single.failing!.told, isTrue);
      await p.off();
    });
    testWidgets('espera: se queda, la otra sale, y no se dice que falla', (t) async {
      final p = await two(t, says(NoteAnswer.wait));
      expect(p.door.ids, ['a', 'b']);
      expect(p.book.pendingOf(beto).single.failing, isNull);
      await p.off();
    });
  });

  testWidgets('C9 no hay lugar: todo espera los segundos dichos, también lo que se anote mientras', (t) async {
    final p = await Phone.on(t, door: FakeDoor((n) => says(NoteAnswer.again, wait: 30)));
    await p.start();
    await p.add('log', id: 'a');
    await p.wait(0);
    await p.add('log', id: 'b');
    await p.wait(29);
    expect(p.door.ids, ['a']);
    await p.off();
  });

  testWidgets('C10 el servidor no contesta: las esperas crecen, nunca pasan de 5 minutos y vuelven a cero al contestar', (t) async {
    final at = <Duration>[], start = t.binding.clock.now();
    final p = await Phone.on(t, door: FakeDoor((n) {
      at.add(t.binding.clock.now().difference(start));
      throw StateError('502');
    }));
    await p.start();
    await p.add('log');
    for (var i = 0; i < 3600; i += 5) {
      await t.pump(const Duration(seconds: 5));
    }
    final gaps = [for (var i = 1; i < at.length; i++) (at[i] - at[i - 1]).inSeconds];
    expect(gaps[0], inInclusiveRange(22, 50));
    expect(gaps[1], inInclusiveRange(45, 95));
    expect(gaps[2], inInclusiveRange(90, 185));
    expect(gaps.skip(3), everyElement(inInclusiveRange(150, 305)));
    expect(p.sender.trouble, SendTrouble.noAnswer);
    p.door.answer = null;
    await p.wait(301);
    expect(p.sender.trouble, SendTrouble.none);
    var tries = 0;
    p.door.answer = (_) {
      tries++;
      throw StateError('502');
    };
    await p.add('log');
    await p.wait(50);
    expect(tries, inInclusiveRange(2, 3), reason: 'vuelve a empezar desde 45 segundos');
    await p.off();
  });

  testWidgets('C11 vuelve la señal con 100 teléfonos: ningún segundo junta más de unos pocos envíos', (t) async {
    final perSecond = <int, int>{};
    final start = t.binding.clock.now(), phones = <NoteSender>[];
    for (var i = 0; i < 100; i++) {
      final book = await Notebook.openForTest(MemoryFiles());
      var up = false;
      final s = NoteSender(
          now: t.binding.clock.now,
          random: Random(i),
          door: FakeDoor((n) {
            if (!up) throw noSignal;
            final sec = t.binding.clock.now().difference(start).inSeconds;
            perSecond.update(sec, (n) => n + 1, ifAbsent: () => 1);
            return applied;
          }));
      await s.start(beto);
      await book.add(person: beto, kind: 'log', label: '', data: const {});
      await t.pump();
      up = true;
      phones.add(s);
    }
    for (final s in phones) {
      s.signalBack();
    }
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(perSecond.values.fold(0, (a, b) => a + b), 100);
    expect(perSecond.values.reduce(max), lessThanOrEqualTo(10));
    for (final s in phones) {
      s.stop();
    }
  });

  testWidgets('C12 con señal y sin nada pendiente, el toque sale en el acto', (t) async {
    final p = await Phone.on(t);
    await p.start();
    await p.add('log', id: 'a');
    await p.wait(0);
    expect(p.door.ids, ['a']);
    await p.off();
  });

  testWidgets('C13 con el cuaderno lleno y esperando, el pánico sale en el acto', (t) async {
    await FakeSupabase.signIn();
    final p = await Phone.on(t, door: FakeDoor((n) => throw noSignal));
    for (var i = 0; i < 20; i++) {
      await p.add('log');
    }
    await p.start();
    await p.sender.tryNow();
    final store = await GuardStore.open(FakeSupabase.uid);
    await store.enqueuePanic(GuardOp(id: 'sos', kind: 'panic', label: 'Pánico', at: DateTime.now(), params: {'p_client_id': 'sos'}));
    await t.runAsync(store.syncPanics);
    expect(FakeSupabase.asked, contains('rpc/trigger_panic'));
    expect(p.book.pendingOf(beto).length, 20);
    await p.off();
  });

  group('C14 la sesión vence con cosas guardadas', () {
    testWidgets('la renueva y siguen', (t) async {
      var old = true;
      final p = await Phone.on(t);
      p.door.answer = (_) {
        if (!old) return applied;
        old = false;
        throw const DoorClosed(expired: true);
      };
      await p.start();
      await p.add('log', id: 'a');
      await p.add('log', id: 'b');
      await p.wait(0);
      expect(p.door.log, ['renovar sesión']);
      expect(p.door.ids, ['a', 'a', 'b']);
      expect(p.book.pendingOf(beto), isEmpty);
      await p.off();
    });
    testWidgets('si no puede renovarla, nada se borra y no lo saca', (t) async {
      final p = await Phone.on(t);
      p.door
        ..answer = ((_) => throw const DoorClosed(expired: true))
        ..renewFails = noSignal;
      await p.start();
      await p.add('log');
      await p.wait(900);
      expect(p.book.pendingOf(beto).length, 1);
      expect(p.door.log, isNot(contains('preguntar por la cuenta')));
      await p.off();
    });
  });

  testWidgets('C18 el cambio de puesto falla: la ronda del puesto nuevo no sale, y una novedad sí', (t) async {
    final p = await Phone.on(t, door: FakeDoor((n) => n.id == 'cambio' ? says(NoteAnswer.again) : applied));
    await p.start();
    await p.add('rotate', id: 'cambio', data: {'p_to_post': 'porton'});
    await p.add('patrol_scan', id: 'ronda', data: {'_post': 'porton'});
    await p.add('log', id: 'novedad');
    await p.wait(0);
    expect(p.door.ids, ['cambio', 'novedad']);
    p.door.answer = null;
    await p.wait(46);
    expect(p.door.ids, ['cambio', 'novedad', 'cambio', 'ronda']);
    await p.off();
  });

  testWidgets('C23 "Llegué" con la llave del pánico vencida: la renueva y entra', (t) async {
    final p = await Phone.on(t);
    p.door.answer = (_) => p.door.log.contains('renovar llave') ? applied : says(NoteAnswer.wait);
    await p.start();
    await p.add('cover_arrive', id: 'a', data: {'p_shift': 't1', 'p_entry': {'qr': 'x'}});
    NoteState? said;
    p.sender.settled('a').then((s) => said = s).ignore();
    await p.wait(0);
    expect(said, NoteState.applied);
    expect(p.door.log, ['renovar llave']);
    expect([for (final n in p.door.sent) n.data['p_entry']], [{'qr': 'x'}, {'qr': 'x'}]);
    await p.off();
  });

  testWidgets('C48 "Llegué" sin poder renovar la llave: insiste con las esperas de siempre, sin plazo, y lo dice', (t) async {
    final p = await Phone.on(t, door: FakeDoor((_) => says(NoteAnswer.wait)));
    await p.start();
    await p.add('cover_arrive', id: 'a');
    await p.wait(0);
    expect(p.sender.heldAlone('a'), isTrue);
    for (var i = 0; i < 8; i++) {
      await p.wait(301);
    }
    expect(p.door.ids.length, greaterThanOrEqualTo(16));
    expect(p.book.isPending('a'), isTrue);
    expect(p.sender.heldAlone('a'), isTrue);
    await p.off();
  });

  testWidgets('C24 "No puedo llegar" y después "Me atraso" del mismo envío: en ese orden aunque el primero falle', (t) async {
    final p = await Phone.on(t, door: FakeDoor((n) => n.id == 'no' ? says(NoteAnswer.again) : applied));
    await p.start();
    await p.add('cover_cant', id: 'no', data: {'p_shift': 't1'});
    await p.add('cover_delay', id: 'tarde', data: {'p_shift': 't1'});
    await p.add('cover_delay', id: 'otro', data: {'p_shift': 't2'});
    await p.wait(0);
    expect(p.door.ids, ['no', 'otro']);
    p.door.answer = null;
    await p.wait(46);
    expect(p.door.ids, ['no', 'otro', 'no', 'tarde']);
    await p.off();
  });

  testWidgets('C67 entra otra persona mientras sube una foto: lo de Beto sigue a su nombre, lo de Ana sale, y lo suyo sube cuando él vuelve', (t) async {
    await t.runAsync(() async {
      Future<void> enters(String who) async {
        FakeSupabase.auth = (_) => FakeSupabase.json(200, FakeSupabase.session(uid: who));
        await FakeSupabase.signIn();
      }

      Future<void> until(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }

      addTearDown(() => FakeSupabase.auth = null);
      await enters(beto);
      final book = await Notebook.openForTest(MemoryFiles()), s = NoteSender(door: const SupabaseDoor());
      addTearDown(s.stop);
      var change = true;
      FakeSupabase.answers['/functions/v1/note-photo'] = (Uri _) async {
        if (change) {
          change = false;
          await enters(ana);
          s.stop();
          await s.start(ana);
          await book.add(person: ana, kind: 'log', id: 'deAna', label: 'x', data: const {});
        }
        return {'saved': true};
      };
      final withSession = <String>[];
      final got = serverDoor((n) {
        withSession.add(supabase.auth.currentUser!.id);
        return const {'answer': 'aplicada'};
      });
      await s.start(beto);
      await book.add(person: beto, kind: 'patrol_photo', id: 'deBeto', label: 'x', data: const {}, photo: 'f');
      await until(() => got.isNotEmpty);
      expect([for (final n in got) (n['p_id'], n['p_owner'])], [('deAna', ana)]);
      expect(withSession, [ana]);
      expect([for (final n in book.pendingOf(beto)) n.id], ['deBeto']);
      s.stop();
      await enters(beto);
      await s.start(beto);
      await s.tryNow();
      await until(() => got.length > 1);
      expect([for (final n in got) (n['p_id'], n['p_owner'])], [('deAna', ana), ('deBeto', beto)]);
      expect(withSession.last, beto);
      expect(book.pendingOf(beto), isEmpty);
    });
  });

  // La hora del servidor al enviar (docs/disenos/la-hora-de-un-envio-demorado.md): la app abrió sin que nadie le contestara todavía.
  group('Antes de mandar lo primero pregunta la hora', () {
    final server = DateTime.utc(2027, 1, 2, 4, 7, 9);
    late PhoneUp phone;
    late List<Map<String, dynamic>> got;
    late int asked;

    /// La puerta de verdad. [says] = qué contesta el servidor cuando le preguntan la hora.
    Future<(Notebook, NoteSender)> opens(WidgetTester t, Future<Response> Function() says) async {
      await FakeSupabase.signIn();
      phone = PhoneUp();
      asked = 0;
      PhoneClock.client = MockClient((_) {
        asked++;
        return says();
      });
      got = serverDoor();
      final book = await Notebook.openForTest(MemoryFiles()), s = NoteSender(door: const SupabaseDoor(), now: t.binding.clock.now);
      addTearDown(s.stop);
      await s.start(FakeSupabase.uid);
      return (book, s);
    }

    Future<void> writes(Notebook book, String id) =>
        book.add(person: FakeSupabase.uid, kind: 'log', id: id, label: 'x', data: {'p_id': id});
    Response with_(int status, [String? date]) => Response('', status, headers: {if (date != null) 'date': date});
    List<Object?> ids() => [for (final n in got) n['p_id']];

    for (final silent in [false, true]) {
      testWidgets('C98 ${silent ? 'nadie contesta en 20 segundos' : 'no hay señal'}: la nota sigue pendiente, no se mandó nada, y sale sola', (t) async {
        var back = false;
        final (book, s) = await opens(t, () async => back
            ? with_(200, httpDate(server))
            : silent
                ? Completer<Response>().future
                : throw noSignal);
        await writes(book, 'a');
        await t.pump(const Duration(seconds: 21));
        expect(got, isEmpty);
        expect(book.isPending('a'), isTrue);
        expect(s.trouble, silent ? SendTrouble.noAnswer : SendTrouble.noSignal);
        back = true;
        await t.pump(const Duration(minutes: 1));
        await t.pump();
        expect(ids(), ['a']);
        expect(book.pendingOf(FakeSupabase.uid), isEmpty);
        s.stop();
      });
    }

    testWidgets('C99 el servidor contesta a los 12 segundos: la nota sale, con su hora', (t) async {
      final (book, s) = await opens(t, () => Future.delayed(const Duration(seconds: 12), () {
            phone.ms += 12000;
            return with_(200, httpDate(server));
          }));
      await writes(book, 'a');
      await t.pump(const Duration(seconds: 11));
      expect(got, isEmpty);
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(ids(), ['a']);
      expect((got.single['p_clock'] as Map)['server'], server.add(const Duration(seconds: 6)).toIso8601String());
      expect((got.single['p_clock'] as Map)['age_s'], 12);
      s.stop();
    });

    for (final status in [401, 500, 502, 503, 504]) {
      testWidgets('C99 contesta $status: la nota sale igual, con la hora', (t) async {
        final (book, s) = await opens(t, () async => with_(status, httpDate(server)));
        await writes(book, 'a');
        await t.pump();
        await t.pump();
        expect((got.single['p_clock'] as Map)['server'], server.toIso8601String());
        s.stop();
      });
    }

    testWidgets('C100 contesta sin una hora que se entienda: la nota sale sin ella y queda reportado; la siguiente vuelve a preguntar', (t) async {
      final reports = _Reports(), was = ErrorReporter.sink;
      ErrorReporter.sink = reports;
      addTearDown(() => ErrorReporter.sink = was);
      final (book, s) = await opens(t, () async => asked == 1 ? with_(200) : asked == 2 ? with_(200, 'ayer') : with_(200, httpDate(server)));
      for (final id in ['a', 'b', 'c', 'd']) {
        await writes(book, id);
        await t.pump();
        await t.pump();
      }
      expect(ids(), ['a', 'b', 'c', 'd']);
      expect([for (final n in got) (n['p_clock'] as Map).containsKey('server')], [false, false, true, true]);
      expect(asked, 3);
      expect(reports.said, ['reloj: Bad state: el servidor contestó 200 sin su hora']);
      s.stop();
    });
  });

  testWidgets('C67 la respuesta de Beto llega con Ana adentro: la final vale, y ninguna le toca a Ana sus esperas', (t) async {
    for (final a in [applied, says(NoteAnswer.again, wait: 300), says(NoteAnswer.wait)]) {
      final hold = Completer<DoorAnswer>();
      final p = await Phone.on(t, door: FakeDoor((n) => n.person == beto ? hold.future : applied));
      await p.start();
      await p.add('log', id: 'deBeto');
      await p.wait(0);
      await p.add('log', id: 'deAna', person: ana);
      p.sender.stop();
      await p.start(ana);
      hold.complete(a);
      await p.wait(46);
      expect(p.door.ids, ['deBeto', 'deAna']);
      expect(p.book.pendingOf(beto).length, a == applied ? 0 : 1);
      expect(p.sender.trouble, SendTrouble.none);
      await p.off();
    }
  });

  testWidgets('C69 teléfono lleno y un cambio por revisar: se aparta solo, su foto se borra, y su entrega y lo demás salen', (t) async {
    final files = MemoryFiles();
    DoorAnswer says2(Note n) => n.id == 'cambio' ? says(NoteAnswer.review, reason: 'sin turno ahí') : applied;
    var p = await Phone.on(t, files: files, door: FakeDoor(says2));
    await t.runAsync(() => p.add('rotate', id: 'cambio', photo: 'f'));
    expect((await p.add('handover', id: 'entrega')).after, 'cambio');
    await p.add('log', id: 'novedad');
    files.room = 0;
    await p.start();
    await p.wait(46);
    expect(p.door.ids.toSet(), {'cambio', 'entrega', 'novedad'});
    expect(files.photos, isEmpty);
    expect([for (final n in p.book.unwrittenOf(beto)) n.id], ['cambio']);
    expect(p.book.pendingOf(beto), isEmpty);
    expect(p.sender.trouble, SendTrouble.none);
    expect(p.door.ids.where((i) => i != 'cambio').length, 2, reason: 'una vez cada una');
    await p.off();

    // La app se cierra y se abre: no quedó escrito, se pregunta otra vez y contesta lo mismo. Ya hay espacio.
    p = await Phone.on(t, files: files..room = null, door: FakeDoor(says2));
    expect([for (final n in p.book.pendingOf(beto)) n.id], ['cambio']);
    await p.start();
    await p.wait(46);
    expect(p.door.ids, ['cambio']);
    expect(p.book.unwrittenOf(beto), isEmpty);
    expect([for (final n in p.book.answeredOf(beto)) (n.id, n.end!.reason)], [('cambio', 'sin turno ahí')]);
    await p.off();
  });

  testWidgets('C69 la llegada que no cabe no pierde la dirección de su foto', (t) async {
    final files = MemoryFiles();
    final p = await Phone.on(t, files: files, door: FakeDoor((n) => n.kind == 'cover_arrive' ? says(NoteAnswer.applied, result: {'photo_path': 'c/s/x.jpg'}) : applied));
    await t.runAsync(() => p.add('cover_arrive', id: 'llegue', attached: (kind: 'cover_photo', label: 'Foto', data: const {}, photo: 'f')));
    files.room = 0;
    await p.start();
    await p.wait(46);
    expect(p.door.sent.firstWhere((n) => n.kind == 'cover_photo').data['path'], 'c/s/x.jpg');
    await p.off();
  });

  testWidgets('C70 con un renglón viejo que no se entiende, la app tiene cartero', (t) async {
    final ok = {'id': 'bien', 'kind': 'log', 'label': 'x', 'at': '2027-01-01T10:00:00', 'params': {}};
    final p = await Phone.on(t, old: {'guard1:$beto:outbox': jsonEncode([ok, {'id': 'mal', 'kind': 'log', 'at': '2027-01-01T10:00:00'}])});
    await p.start();
    await p.add('log', id: 'nueva');
    await p.wait(301);
    expect(p.door.ids, unorderedEquals(['bien', 'nueva']));
    await p.off();
  });

  testWidgets('C26 la garita anota ingreso con foto y salida sin señal: suben con su sesión, en orden', (t) async {
    var up = false;
    final p = await Phone.on(t, door: FakeDoor((n) => up ? applied : throw noSignal));
    // Guardar una foto toca archivos de verdad: no avanza con el reloj de la prueba.
    await t.runAsync(() => p.add('gate_entry', id: 'ingreso', person: ana, attached: (kind: 'gate_photo', label: 'Foto', data: const {'entry_id': 'ingreso'}, photo: 'dpi')));
    await p.add('gate_exit', person: ana, data: {'p_id': 'ingreso'});
    await p.add('log', person: beto);
    await p.start(ana);
    await p.wait(46);
    expect(p.sender.trouble, SendTrouble.noSignal);
    up = true;
    p.door.sent.clear();
    await p.wait(301);
    expect([for (final n in p.door.sent) (n.kind, n.person, n.after)], [('gate_entry', ana, null), ('gate_photo', ana, 'ingreso'), ('gate_exit', ana, 'ingreso')]);
    expect(p.door.photos.length, 1);
    expect(p.files.photos, isEmpty);
    expect(p.book.pendingOf(beto).length, 1, reason: 'lo de otra persona espera a que ella entre');
    await p.off();
  });

  testWidgets('C33 quien llegó y no puede recibir, sin señal: el aviso sale al volver, con su hora', (t) async {
    var up = false;
    final p = await Phone.on(t, door: FakeDoor((n) => up ? applied : throw noSignal)), at = DateTime(2027, 1, 1, 5, 50);
    await p.start();
    await p.add('no_entry', at: at);
    await p.wait(1);
    up = true;
    await p.wait(301);
    expect((p.door.sent.last.kind, p.door.sent.last.at), ('no_entry', at));
    expect(p.book.pendingOf(beto), isEmpty);
    await p.off();
  });

  testWidgets('C47 desactivan la cuenta con cosas guardadas: se pregunta donde siempre, nada se borra, y al reactivarla suben', (t) async {
    final p = await Phone.on(t, door: FakeDoor((_) => throw const DoorClosed(expired: false)));
    await p.start();
    await p.add('log', id: 'a');
    await p.wait(0);
    expect(p.door.log, ['preguntar por la cuenta']);
    p.sender.stop(); // lo saca con su mensaje
    await p.wait(3600);
    expect(p.door.ids, ['a']);
    expect(p.book.pendingOf(beto).length, 1);
    p.door.answer = null;
    await p.start();
    await p.wait(46);
    expect(p.book.pendingOf(beto), isEmpty);
    await p.off();
  });

  testWidgets('C65 el parte espera a su pánico y lo demás no; si el pánico se rechazó para siempre, sale sin él', (t) async {
    final p = await Phone.on(t, door: FakeDoor()..panicStuck = true);
    await p.start();
    await p.add('incident', id: 'parte', data: {'p_panic_id': 'sos'});
    await p.add('log', id: 'novedad');
    await p.wait(0);
    expect(p.door.ids, ['novedad']);
    p.door.panicStuck = false; // llegó, o se rechazó
    await p.wait(46);
    expect(p.door.ids, ['novedad', 'parte']);
    await p.off();
  });

  testWidgets('Sin sesión no manda nada ni gasta intentos', (t) async {
    final p = await Phone.on(t, door: FakeDoor()..session = false);
    await p.start();
    await p.add('log');
    await p.wait(300);
    expect(p.door.sent, isEmpty);
    expect(p.book.pendingOf(beto).length, 1);
    await p.off();
  });

  for (final (:times, :uploaded) in [(times: 2, uploaded: 1), (times: 99, uploaded: 0)]) {
    testWidgets('C74 la foto da error al leerse ${times == 2 ? 'dos veces: sube entera' : 'siempre: a la tercera va sin ella'}', (t) async {
      final files = _BadPhoto(times);
      final p = await Phone.on(t, files: files, door: FakeDoor((n) => n.id == 'foto' && uploaded == 0 ? says(NoteAnswer.refused, reason: 'la foto no llegó') : applied));
      await t.runAsync(() => p.add('log_photo', id: 'foto', photo: 'x'));
      await p.add('log', id: 'novedad');
      await p.start();
      await p.wait(46);
      expect(p.door.ids, ['novedad'], reason: 'lo que iba después no la espera');
      expect(p.sender.trouble, SendTrouble.none);
      expect(files.photos, isNotEmpty);
      await p.wait(50);
      await p.wait(100);
      expect(p.door.ids, ['novedad', 'foto']);
      expect(p.door.photos.length, uploaded);
      expect(p.book.pendingOf(beto), isEmpty);
      expect(files.photos, isEmpty);
      await p.off();
    });
  }

  for (final gone in [true, false]) {
    testWidgets('C75 ${gone ? 'la foto ya no está' : 'el servidor no acepta la foto por pesada'}: se manda una vez y la respuesta la cierra', (t) async {
      final p = await Phone.on(t, door: FakeDoor((_) => says(NoteAnswer.refused, reason: 'la foto no llegó')));
      await t.runAsync(() => p.add('log_photo', id: 'foto', photo: 'x'));
      if (gone) p.files.photos.clear();
      await p.start();
      await p.wait(600);
      expect(p.door.ids, ['foto']);
      expect(p.door.photos.length, gone ? 0 : 1);
      expect(p.book.pendingOf(beto), isEmpty);
      expect(p.files.photos, isEmpty);
      await p.off();
    });
  }

  testWidgets('C77 falla en el teléfono la pregunta por un pánico: lo demás sale, y el parte cuando se pueda', (t) async {
    final door = _BrokenDoor(panic: true), p = await Phone.on(t, door: door);
    await p.start();
    await p.add('incident', id: 'parte', data: {'p_panic_id': 'sos'});
    await p.add('log', id: 'novedad');
    await p.wait(1);
    expect(door.ids, ['novedad']);
    expect(p.sender.trouble, SendTrouble.none);
    door.panic = false;
    await p.wait(46);
    expect(door.ids, ['novedad', 'parte']);
    await p.off();
  });

  testWidgets('C77 falla en el teléfono la pregunta por la cuenta: se vuelve a intentar solo', (t) async {
    final door = _BrokenDoor(account: true, answer: (_) => throw const DoorClosed(expired: false)), p = await Phone.on(t, door: door);
    await p.start();
    await p.add('log', id: 'novedad');
    await p.wait(1);
    expect(door.log, ['preguntar por la cuenta']);
    door.answer = null;
    await p.wait(46);
    expect(p.book.pendingOf(beto), isEmpty);
    await p.off();
  });

  testWidgets('C78 la misma persona entra, sale y vuelve a entrar mientras se pasa lo viejo: un solo cartero, y al salir no queda nadie escuchando', (t) async {
    final ok = {'id': 'vieja', 'kind': 'log', 'label': 'x', 'at': '2027-01-01T10:00:00', 'params': {}};
    final p = await Phone.on(t, old: {'guard1:$beto:outbox': jsonEncode([ok])});
    unawaited(p.sender.start(beto));
    p.sender.stop();
    await p.start();
    await p.wait(46);
    await p.add('log', id: 'nueva');
    await p.wait(46);
    expect(p.door.ids, ['vieja', 'nueva']);
    p.sender.stop();
    await p.add('log', id: 'otra');
    await p.wait(300);
    expect(p.door.ids, ['vieja', 'nueva']);
    expect(t.takeException(), isNull);
    await p.off();
  });
}
