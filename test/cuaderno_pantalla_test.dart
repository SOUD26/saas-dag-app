import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:saas_dag_app/auth/auth_gate.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/notebook/note_ui.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/notebook/notebook_card.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/supervisor/cover_notes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show person, settle, show, texts;
import 'support/notebook.dart';

/// Lo que la persona lee de su cuaderno (docs/disenos/la-app-sube-por-la-puerta.md, C34, C43, C55, C63, C64 y C76).
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const me = FakeSupabase.uid;
  final now = DateTime.now(), ten = DateTime(now.year, now.month, now.day, 10, 15), six = DateTime(now.year, now.month, now.day, 6);

  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (c) async => switch (c.method) {
              'checkPermission' || 'requestPermission' => 2,
              'isLocationServiceEnabled' => true,
              'getLastKnownPosition' => null,
              _ => throw PlatformException(code: 'sin GPS'),
            });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: 1} : 1);
  });
  late MemoryFiles files;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    for (final m in [FakeSupabase.answers, FakeSupabase.failures, FakeSupabase.sent]) {
      m.clear();
    }
    files = await openApp();
  });

  Future<Note> note(String kind, {DateTime? at, Map<String, dynamic> data = const {}, String site = 's1'}) =>
      Notebook.current!.add(person: me, kind: kind, label: noteKindName(kind), data: data, at: at ?? ten, site: site);

  /// El teléfono se apagó a media escritura y el archivo de [kind] quedó ilegible. Al abrir la app otra vez, así se encuentra.
  Future<void> damage(String kind, {DateTime? at}) async {
    NoteSender.instance.stop();
    final n = await note(kind, at: at);
    files.notes[n.name] = '{"label":"No';
    await Notebook.openForTest(files);
    await NoteSender.instance.start(me);
  }

  void cut() => serverDoor((_) => throw ClientException('sin red'));
  Future<void> send() => NoteSender.instance.tryNow();

  Future<void> reads(WidgetTester t, String text, {bool gate = false, bool online = true, List<String> buttons = const [], String label = ''}) async {
    final store = await t.runAsync(() => GuardStore.open(me));
    await checkLayout(t, () => NotebookCard(key: UniqueKey(), store: store!, online: online, gate: gate, onCall: gate ? null : () {}), label: label, afterPump: (t) async {
      expect(texts(t), containsAll([text, ...buttons]), reason: label);
    });
    await FakeSupabase.closeScreen(t);
  }

  group('C34 cada mensaje se lee completo a 360 y a 1280', () {
    testWidgets('lo que falta por subir', (t) async {
      await t.runAsync(() async {
        cut();
        for (var i = 0; i < 3; i++) {
          await note('log');
        }
        await send();
      });
      await reads(t, '3 guardados, sin enviar. Se envían solos cuando haya señal.', online: false);
      await t.runAsync(() async {
        serverDoor((_) => throw StateError('502'));
        await NoteSender.instance.start(me);
        await send();
      });
      await reads(t, '3 guardados, sin enviar. El sistema no contesta. Se vuelve a intentar solo.', buttons: ['Intentar ahora']);
    });

    testWidgets('por revisar y no aceptados: cuáles, por qué y a quién le toca', (t) async {
      await t.runAsync(() async {
        serverDoor((n) => switch (n['p_kind']) {
              'verification' => {'answer': 'por_revisar', 'reason': 'no tiene turnos asignados en Casa', 'told': true},
              'log' => {'answer': 'no_aplicada', 'reason': 'la novedad está vacía', 'told': (n['p_data'] as Map)['n'] == 1},
              _ => {'answer': 'por_revisar', 'reason': 'no tiene el puesto', 'told': true},
            });
        await note('verification', at: six);
        await note('entry');
        await note('patrol_scan');
        await note('log', data: {'n': 1});
        await note('log', data: {'n': 2});
        await send();
      });
      await reads(t, 'Su inicio de las 6:00 AM ya está guardado en el sistema, pero no cuenta todavía: no tiene turnos asignados en Casa. Llame a su supervisor para que lo revise.',
          buttons: ['Llamar', 'Entendido', '2 registros ya están en el sistema y los va a revisar su supervisor. Toque para ver cuáles.', '2 registros no se aceptaron. Toque para ver cuál y por qué.']);
      // C64: a quién se le avisó lo dice la respuesta; si a nadie, se le pide llamar.
      final store = await t.runAsync(() => GuardStore.open(me));
      await show(t, Scaffold(body: SingleChildScrollView(child: NotebookCard(store: store!, online: true, onCall: () {}))), size: const Size(360, 1600));
      await t.tap(find.textContaining('no se aceptaron'));
      await settle(t);
      final list = texts(t).join('\n');
      expect(list, contains('Novedad\nLa novedad está vacía.\nSu supervisor ya tiene el aviso.'), reason: 'C64: avisó');
      expect(list, contains('Novedad\nLa novedad está vacía.\nLlame a su supervisor.'), reason: 'C64: no avisó a nadie');
      expect(narrowTexts(t), isEmpty);
      await t.tap(find.text('Ya lo leí, quitar'));
      await settle(t);
      expect(texts(t).join(), isNot(contains('no se aceptaron')));
      expect(texts(t).join(), contains('2 registros ya están en el sistema'), reason: 'leer unos no quita los otros');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('falla del sistema: dice si ya se avisó', (t) async {
      var told = false;
      await t.runAsync(() async {
        serverDoor((_) => {'answer': 'otra_vez', if (told) 'told': true});
        await note('log');
        await send();
      });
      const same = '1 registro no se ha podido guardar. Es una falla del sistema, no de su señal. Se sigue intentando solo. ';
      await reads(t, '${same}Si sigue así 10 minutos, se le avisa a su supervisor.');
      told = true;
      await t.runAsync(() async {
        await NoteSender.instance.start(me);
        await send();
      });
      await reads(t, '${same}Su supervisor ya fue avisado.');
    });

    testWidgets('todo subió', (t) async => reads(t, 'Todo enviado'));
  });

  group('C63 un archivo dañado', () {
    testWidgets('sin señal todavía no dice que avisó; con la respuesta dice si avisó o pide llamar', (t) async {
      for (final told in [true, false]) {
        await t.runAsync(() async {
          cut();
          files = await openApp();
          await damage('log');
        });
        await reads(t, 'Un registro se dañó en este teléfono: Novedad, 10:15 AM. Si lo recuerda, anótelo otra vez. Se le avisa a su supervisor cuando haya señal.');
        await t.runAsync(() async {
          serverDoor((_) => {'answer': 'no_aplicada', 'reason': 'el archivo se dañó en el teléfono', 'told': told});
          await NoteSender.instance.start(me);
          await send();
        });
        await reads(
            t,
            'Un registro se dañó en este teléfono y no se pudo enviar: Novedad, 10:15 AM. '
            '${told ? 'Su supervisor ya tiene el aviso.' : 'Llame a su supervisor para contarle.'} Si lo recuerda, anótelo otra vez.',
            buttons: ['Entendido']);
      }
    });

    testWidgets('de lo que no le suena a nadie, la pantalla no dice que avisó', (t) async {
      for (final (kind, text, gate) in [
        ('evidence', 'Se dañó la ubicación de un registro, 10:15 AM. El registro se envía aparte. No tiene que hacer nada.', false),
        ('no_entry', 'No se pudo avisar que usted llegó a las 10:15 AM: se dañó en este teléfono. Llame a su supervisor y dígale que ya está en el sitio.', false),
        ('gate_entry', 'Un registro se dañó en este aparato y no se pudo enviar: Ingreso, 10:15 AM. Anótelo otra vez y avise a la administración.', true),
      ]) {
        await t.runAsync(() async {
          serverDoor((_) => const {'answer': 'no_aplicada', 'reason': 'el archivo se dañó en el teléfono', 'told': false});
          files = await openApp();
          await damage(kind);
          await send();
        });
        await reads(t, text, gate: gate, label: kind, buttons: [if (kind == 'no_entry') 'Llamar']);
      }
    });

    testWidgets('lo que dijo quien va a cubrir se le dice en una ventana, con qué hacer', (t) async {
      for (final (kind, text, buttons) in [
        ('cover_arrive', 'Su llegada de las 10:15 AM no quedó guardada: se dañó en este teléfono. Si sigue en el sitio, toque «Llegué» otra vez. Si no, llame a quien lo mandó.', ['Llegué', 'Llamar']),
        ('cover_cant', 'No quedó guardado que no puede llegar: se dañó en este teléfono. Quien lo mandó todavía lo espera. Tóquelo otra vez o llámelo.', ['Llamar']),
        ('cover_delay', 'No quedó guardado que se atrasa: se dañó en este teléfono. Quien lo mandó todavía lo espera. Tóquelo otra vez o llámelo.', ['Llamar']),
        ('cover_photo', 'Su llegada se envía aparte. No tiene que hacer nada.', <String>[]),
      ]) {
        await t.runAsync(() async {
          cut();
          files = await openApp();
          await damage(kind);
        });
        await show(t, const Scaffold(body: Text('inicio')), size: const Size(360, 800));
        var did = '';
        final done = CoverNotes.tellAll(t.element(find.text('inicio')), phone: '5555', onCall: (_) => did = 'Llamar', onArrive: () => did = 'Llegué');
        await settle(t);
        expect(texts(t), containsAll([text, 'Entendido', ...buttons]), reason: kind);
        expect(find.byType(FilledButton), findsNWidgets(buttons.length), reason: kind);
        expect(narrowTexts(t), isEmpty, reason: kind);
        await t.tap(find.text(buttons.firstOrNull ?? 'Entendido'));
        await settle(t);
        await done;
        expect(did, buttons.firstOrNull ?? '', reason: kind);
        await FakeSupabase.closeScreen(t);
      }
    });
  });

  for (final arrived in [true, false]) {
    testWidgets('C76 se perdió la foto de la llegada de quien cubre${arrived ? ': se le dice, y que su llegada sí entró' : ', y su llegada no entró: solo se le dice lo de la llegada'}', (t) async {
      const lost = 'la foto de su llegada no llegó al sistema y ya no está en el teléfono. Su llegada sí quedó guardada. No tiene que hacer nada';
      await t.runAsync(() async {
        files = await openApp();
        serverDoor((n) => n['p_kind'] == 'cover_photo'
            ? {'answer': 'no_aplicada', 'reason': arrived ? lost : 'su registro no se aceptó', 'told': false}
            : {'answer': arrived ? 'aplicada' : 'no_aplicada', if (!arrived) 'reason': 'está a 900 m del sitio', 'told': false});
        await Notebook.current!.add(person: me, kind: 'cover_arrive', label: 'Llegada', data: const {}, at: ten, site: 's1',
            attached: (kind: 'cover_photo', label: 'Foto', data: const {'path': 'c/s/x.jpg'}, photo: 'x'));
        await send();
      });
      await show(t, const Scaffold(body: Text('inicio')), size: const Size(360, 800));
      final done = CoverNotes.tellAll(t.element(find.text('inicio')));
      await settle(t);
      expect(texts(t), contains(arrived ? '${lost.replaceFirst('la', 'La')}.' : 'Está a 900 m del sitio.'));
      expect(narrowTexts(t), isEmpty);
      await t.tap(find.text('Entendido'));
      await settle(t);
      expect(find.text('Entendido'), findsNothing);
      await done;
      await FakeSupabase.closeScreen(t);
    });
  }

  group('Con el inicio por revisar', () {
    Map<String, dynamic> context(String? post) {
      String at(int min) => now.toUtc().add(Duration(minutes: min)).toIso8601String();
      return {
        'server_time': at(0),
        'company': {'id': 'c1', 'name': 'Empresa'},
        'supervisors': [{'id': 'v1', 'name': 'Sahir', 'phone': '55550000'}],
        'sites': [
          {
            'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1', 'visitor_control': true,
            'posts': [{'id': 'p1', 'name': 'Garita'}, {'id': 'p2', 'name': 'Portón'}],
          },
        ],
        'duty': post == null ? null : {'post_id': post, 'site_id': 's1', 'since': at(-120), 'stale': false},
      };
    }

    Future<void> home(WidgetTester t, String? post, {Size size = const Size(360, 5000)}) async {
      FakeSupabase.answers.addAll({'rpc/guard_context': context(post), 'rpc/post_checklist': [], 'visitor_companies': [], 'rpc/site_inside': []});
      await t.runAsync(() async {
        serverDoor((_) => const {'answer': 'por_revisar', 'reason': 'no tiene turnos asignados en Casa', 'told': true});
        final n = await note('verification', at: six, data: {'p_kind': 'shift_start'});
        await send();
        expect(Notebook.current!.stateOf(n.id), NoteState.review);
        if (post != null) await (await GuardStore.open(me)).setDuty(post, since: six); // recibió en este teléfono, y eso sí entró
      });
      await show(t, GuardHome(profile: person(AppRole.guard)), size: size);
      for (var i = 0; i < 3 && find.text('Entendido').evaluate().length > 1; i++) {
        await t.tap(find.text('Entendido').last); // los avisos de la primera vez
        await settle(t);
      }
    }

    testWidgets('C43 sin puesto: SOS, novedad y visita se pueden; ronda y entrega dicen por qué no', (t) async {
      await home(t, null);
      expect(find.byType(PanicButton).hitTestable(), findsOneWidget);
      expect(texts(t).join('\n'), contains('Su inicio de las 6:00 AM ya está guardado en el sistema, pero no cuenta todavía'));
      for (final b in ['INGRESO', 'SALIDA', 'Hacer la ronda', 'Entregar puesto']) {
        expect(find.text(b), findsOneWidget, reason: b);
      }
      for (final b in ['Hacer la ronda', 'Entregar puesto']) {
        await t.ensureVisible(find.text(b));
        await t.tap(find.text(b));
        await settle(t);
        expect(texts(t), containsAll(['Todavía no tiene un puesto a su nombre', 'Puede anotar novedades y visitas, y su SOS funciona. Llame a su supervisor.']), reason: b);
        await t.tap(find.text('Aceptar').last);
        await settle(t);
      }
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C55 con la recepción adentro: tiene su puesto, y la ronda, la entrega y el cambio no se le cierran', (t) async {
      await home(t, 'p1');
      final all = texts(t).join('\n');
      expect(all, contains('Casa · Garita'));
      expect(all, contains('Su inicio de las 6:00 AM ya está guardado en el sistema'));
      await t.ensureVisible(find.text('Entregar puesto'));
      await t.tap(find.text('Entregar puesto'));
      await settle(t);
      expect(find.text('Todavía no tiene un puesto a su nombre'), findsNothing);
      // La ronda y el cambio salen del puesto que tiene el teléfono, que es el que le tiene el servidor.
      expect((await t.runAsync(() => GuardStore.open(me)))!.dutyPostId, 'p1');
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C34 con los avisos encima, en un teléfono chico, el SOS queda a la mano', (t) async {
      await t.runAsync(() async {
        serverDoor((_) => const {'answer': 'no_aplicada', 'reason': 'la novedad está vacía', 'told': false});
        await note('log');
        await send();
      });
      await home(t, null, size: const Size(360, 640));
      expect(texts(t).join('\n'), contains('1 registro no se aceptó'));
      expect(find.byType(PanicButton).hitTestable(), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  testWidgets('C69 la pantalla dice que no cabe la respuesta', (t) async {
    await t.runAsync(() async {
      serverDoor((_) => const {'answer': 'por_revisar', 'reason': 'sin turno ahí'});
      files.room = 1;
      await note('log');
      await NoteSender.instance.tryNow();
    });
    await show(t, Scaffold(body: NotebookCard(store: (await t.runAsync(() => GuardStore.open(me)))!, online: true)));
    await settle(t);
    expect(texts(t).join('\n'), contains('1 registro ya llegó al sistema, pero en este teléfono no cabe la respuesta. Borre fotos o videos. No se ha perdido.'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C73 la foto que no se puede leer se toma otra vez: no dice que el teléfono está lleno', (t) async {
    Object? kept = 'algo';
    await show(t, Builder(builder: (c) => TextButton(onPressed: () async => kept = await saving<Note>(c, () => throw const BadPhoto()), child: const Text('guardar'))));
    await t.tap(find.text('guardar'));
    await settle(t);
    expect(texts(t), contains('No se pudo leer la foto. Tómela otra vez.'));
    expect(texts(t).join('\n'), isNot(contains('lleno')));
    await t.tap(find.text('Entendido'));
    await settle(t);
    expect(kept, isNull);
    await FakeSupabase.closeScreen(t);
  });

  // De último: cambia la sesión de las demás.
  for (final online in [true, false]) {
    testWidgets('C26 la garita abre la app ${online ? 'con' : 'sin'} señal: lo que anota sale', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      NoteSender.instance.stop();
      FakeSupabase.auth = (_) => FakeSupabase.json(200, FakeSupabase.session(meta: {'kind': 'gate'}));
      await t.runAsync(FakeSupabase.signIn);
      if (!online) FakeSupabase.answers['profiles'] = (Uri _) => throw ClientException('sin red');
      final got = serverDoor();
      await show(t, const AuthGate(), size: const Size(420, 3000));
      await settle(t);
      await note('gate_entry');
      await t.pump(const Duration(minutes: 2));
      await settle(t);
      expect([for (final n in got) (n['p_kind'], n['p_owner'])], [('gate_entry', me)]);
      await FakeSupabase.closeScreen(t);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
