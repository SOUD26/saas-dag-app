import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_answer.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';

/// Qué queda a la vista de un pánico en la app y en la web, y que acostado quepa. Los casos C son los de
/// docs/disenos/la-pantalla-roja-dice-la-verdad.md; lo de la pantalla roja del teléfono está en PanicScreenTest.kt.
void main() {
  const alarm = MethodChannel('saasdag/alarm');
  final shown = <String>[]; // lo que la app le dijo a Android que enseña en grande
  var hushed = 0;
  final db = <String, Map<String, dynamic>>{};
  String? closedBy; // quién cerró el caso
  var unreadable = false; // la fila de un pánico que dejó de venir no se puede leer
  final shut = DateTime.utc(2026, 12, 27, 18, 19);
  final cerrado = 'PÁNICO CERRADO A LAS ${timeOf(shut.toLocal())}';
  const sinDudas = 'Ya no tiene que ir. Si tiene dudas, llame a la central o a la administración.';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  setUp(() {
    shown.clear();
    hushed = 0;
    db.clear();
    closedBy = null;
    unreadable = false;
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    // Contesta como la base: cada consulta con sus filtros.
    FakeSupabase.answers['panic_events'] = (Uri u) {
      final q = u.queryParameters;
      if (q['id'] != null && unreadable) throw const SocketException('se cortó');
      if (q['sender_id'] != null) return <Object>[];
      return [
        for (final e in db.values)
          if (!(q['attended_at'] == 'is.null' && e['attended_at'] != null) &&
              !(q['closed_at'] == 'is.null' && e['closed_at'] != null) &&
              !(q['attended_by'] != null && q['attended_by'] != 'eq.${e['attended_by']}') &&
              !(q['id'] != null && !q['id']!.contains('${e['id']}')))
            e
      ];
    };
    FakeSupabase.answers['alerts'] = (Uri u) {
      final by = u.queryParameters['resolved_by'];
      return [
        for (final e in db.values)
          if (e['closed_at'] != null && by == 'eq.$closedBy') {'source_id': e['id']}
      ];
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(alarm, (c) async {
      if (c.method == 'stopAll') hushed++;
      if (c.method == 'panicShown') shown.add('${(c.arguments as Map)['id']}');
      return null;
    });
  });

  Map<String, dynamic> panic([String id = 'p1', String who = 'Beto']) {
    final now = DateTime.now().toUtc().toIso8601String();
    return db[id] = {
      'id': id, 'site_id': 's', 'sender_id': who, 'sender_name': who, 'sender_role': 'guard', 'sender_phone': '5550',
      'happened_at': now, 'created_at': now, 'attended_at': null, 'attended_by': null, 'attended_name': null, 'guard_cancel_at': null,
      'help_arrived_at': null, 'closed_at': null, 'escalated_at': now, 'sites': {'name': 'Casa'},
    };
  }

  void taken(String by, [String name = 'Carlos', String id = 'p1']) =>
      db[id]!.addAll({'attended_at': DateTime.now().toUtc().toIso8601String(), 'attended_by': by, 'attended_name': name});
  void close([String id = 'p1']) => db[id]!['closed_at'] = shut.toIso8601String();
  void rings([String id = 'p1']) => db[id]!.addAll({'attended_at': null, 'attended_by': null, 'attended_name': null});

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 16; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> nextRead(WidgetTester t) async {
    await t.pump(const Duration(seconds: 20));
    await settle(t);
  }

  Future<void> open(WidgetTester t, {AppRole role = AppRole.supervisor, Size size = const Size(360, 1600), double text = 1}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = size * 2;
    t.view.devicePixelRatio = 2;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    final p = Profile(id: FakeSupabase.uid, role: role, fullName: 'Ana', active: true, companyId: 'c');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Center(child: Text('Inicio'))))),
    ));
    await settle(t);
  }

  Future<void> finish(WidgetTester t) async {
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  Finder button(String label) => find.widgetWithText(FilledButton, label);

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  /// Ana tocó "Voy en camino" y quedó.
  Future<void> anaGoes(WidgetTester t) async {
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      taken(FakeSupabase.uid, 'Ana');
      return true;
    };
    await tap(t, button('VOY EN CAMINO'));
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
  }

  test('C7 y C10: la tabla y las frases son las del acuerdo', () {
    final steps = {for (final s in PanicStep.values) s.key: s};
    var cells = 0, texts = 0;
    for (final row in File('test/fixtures/panico_respuesta_frases.txt').readAsLinesSync()) {
      final p = row.split('|');
      // El compañero, "sin llave" y la prueba de sonidos solo existen en la pantalla roja del teléfono.
      if (p.first == 'queda' && p[2] != 'companero' && (p[1] == 'nada' || steps.containsKey(p[1]))) {
        expect(PanicAnswer.after(steps[p[1]], PanicFact.values.firstWhere((f) => f.key == p[3])).key, p[4], reason: row);
        cells++;
      }
      if (p.first == 'texto' && p[2] != 'companero' && p[1].contains(RegExp('cerrado|ahora'))) {
        final sure = p[1] == 'cerrado';
        expect(
            // En la pantalla roja se le manda a la app; aquí ya está dentro.
            PanicAnswer.text(p[1].startsWith('cerrado') ? PanicStep.closed : PanicStep.other,
                remote: p[2] == 'atiende', site: true, name: 'Carlos', at: sure ? '12:19' : '', was: p[1] == 'ahora_otro'),
            p[4].replaceFirst('Abra la app para ver el caso.', 'Puede ver el caso en la lista de alertas.'),
            reason: row);
        texts++;
      }
    }
    expect((cells, texts), ((1 + PanicStep.values.length) * 2 * PanicFact.values.length, 6));
  });

  for (final (label, role, words) in [
    ('iba', AppRole.supervisor, sinDudas),
    ('atendía a distancia', AppRole.monitoreo, 'Ya no tiene que atenderlo.'),
    ('no había contestado', AppRole.companyAdmin, sinDudas),
  ]) {
    testWidgets('C22: $label, en grande, y se cierra: lo lee con la hora hasta ENTENDIDO', (t) async {
      panic();
      await open(t, role: role);
      if (role == AppRole.supervisor) await anaGoes(t);
      if (role == AppRole.monitoreo) {
        FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
          taken(FakeSupabase.uid, 'Ana');
          return true;
        };
        await tap(t, button('ATENDIENDO'));
      }
      close();
      await nextRead(t);
      expect(find.text('$cerrado. $words'), findsOneWidget);
      expect(find.text('Beto · Casa'), findsOneWidget);
      expect(find.text('AYUDA EN CAMINO'), findsNothing);
      expect(hushed, greaterThan(0));
      await t.pump(const Duration(minutes: 5));
      await settle(t);
      expect(find.text('$cerrado. $words'), findsOneWidget, reason: 'no se va solo');
      await tap(t, button('ENTENDIDO'));
      expect(find.textContaining('CERRADO'), findsNothing);
      expect(find.text('Inicio').hitTestable(), findsOneWidget);
      await nextRead(t);
      expect(find.textContaining('CERRADO'), findsNothing, reason: 'leído una vez, no vuelve');
      await finish(t);
    });
  }

  testWidgets('C23: lo tenía reducido y se cierra: pastilla con ENTENDIDO, sin tapar el trabajo', (t) async {
    panic();
    await open(t);
    await tap(t, button(PanicAnswer.hush()));
    expect(find.textContaining('PÁNICO ACTIVO'), findsOneWidget);
    close();
    await nextRead(t);
    final pill = find.text('$cerrado · Beto · Casa · ENTENDIDO');
    expect(pill, findsOneWidget);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
    await tap(t, pill);
    expect(pill, findsNothing);
    await finish(t);
  });

  testWidgets('C23: iba, lo tenía reducido y se cierra: también', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    await tap(t, button('OCULTAR'));
    expect(find.textContaining('MARCAR LLEGADA'), findsOneWidget);
    close();
    await nextRead(t);
    expect(find.text('$cerrado · Beto · Casa · ENTENDIDO'), findsOneWidget);
    expect(find.textContaining('MARCAR LLEGADA'), findsNothing);
    await finish(t);
  });

  testWidgets('C24: lo atiende otro y no había contestado: se quita, y no dice cerrado', (t) async {
    panic();
    await open(t);
    taken('carlos');
    await nextRead(t);
    expect(find.textContaining('CERR'), findsNothing);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
    await finish(t);
  });

  testWidgets('C24: iba y lo atiende otro: dice quién y que llame; si luego se cierra, lo dice', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    taken('carlos');
    await nextRead(t);
    expect(find.text('Ahora lo atiende Carlos. Llame a la central o a la administración para saber si usted sigue yendo.'), findsOneWidget);
    expect(button('ENTENDIDO'), findsOneWidget);
    close();
    await nextRead(t);
    expect(find.text('$cerrado. $sinDudas'), findsOneWidget);
    await finish(t);
  });

  testWidgets('C32: monitoreo lo atendía en la app o la web y lo toma otro: ya está dentro, no se le manda abrir la app', (t) async {
    panic();
    await open(t, role: AppRole.monitoreo);
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      taken(FakeSupabase.uid, 'Ana');
      return true;
    };
    await tap(t, button('ATENDIENDO'));
    taken('carlos');
    await nextRead(t);
    expect(find.text('Ahora lo atiende Carlos. Puede ver el caso en la lista de alertas.'), findsOneWidget);
    expect(find.textContaining('Abra la app'), findsNothing);
    await finish(t);
  });

  testWidgets('C33: ya marcó "Llegué" y se cierra: dice que se cerró y la hora, nada más', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    // La llegada se lee de la base: esta pantalla no la marcó.
    db['p1']!['help_arrived_at'] = DateTime.now().toUtc().toIso8601String();
    close();
    await nextRead(t);
    expect(find.text('$cerrado.'), findsOneWidget);
    expect(find.textContaining('Ya no tiene que ir'), findsNothing);
    expect(find.text('Beto · Casa'), findsOneWidget);
    await tap(t, button('ENTENDIDO'));
    expect(find.textContaining('CERRADO'), findsNothing);
    await finish(t);
  });

  for (final (label, then, words) in [
    ('lo atiende otro', () => taken('carlos'), 'Ya lo atiende Carlos. La sirena se calló aquí.'),
    ('se cerró', () => close(), '$cerrado. $sinDudas'),
  ]) {
    testWidgets('C34: toca atender y ya no era suyo: no afirma cuál de los dos fue hasta saberlo; $label', (t) async {
      const unsure = 'Este pánico ya lo atiende otra persona o ya se cerró. La sirena se calló aquí.';
      panic();
      await open(t);
      FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
        then();
        unreadable = true;
        return false;
      };
      await tap(t, button('VOY EN CAMINO'));
      expect(hushed, greaterThan(0));
      expect(find.text(unsure), findsOneWidget);
      unreadable = false;
      await t.pump(const Duration(minutes: 1));
      await settle(t);
      expect(find.text(words), findsOneWidget);
      expect(find.text(unsure), findsNothing);
      await finish(t);
    });
  }

  testWidgets('C24: iba y vuelve a sonar: la alarma empieza de cero, y no dice cerrado', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    rings();
    await nextRead(t);
    expect(button('VOY EN CAMINO'), findsOneWidget);
    expect(find.textContaining('CERR'), findsNothing);
    await finish(t);
  });

  testWidgets('C24: no se pudo leer qué pasó: no dice nada, sigue lo que había, y pregunta otra vez', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    unreadable = true;
    close();
    await nextRead(t);
    expect(find.textContaining('CERR'), findsNothing);
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    unreadable = false;
    await t.pump(const Duration(minutes: 1));
    await settle(t);
    expect(find.text('$cerrado. $sinDudas'), findsOneWidget);
    await finish(t);
  });

  testWidgets('C24: se cierra mientras avisa: dice cerrado, y la respuesta tardía no lo cambia', (t) async {
    panic();
    await open(t);
    final go = Completer<bool>();
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => go.future;
    await tap(t, button('VOY EN CAMINO'));
    close();
    // Sale de la primera ola: la lista de sin atender ya no lo trae.
    taken('sistema', 'Sistema');
    await t.pump(const Duration(seconds: 9));
    await t.pump(const Duration(seconds: 11));
    await settle(t);
    expect(find.text('$cerrado. $sinDudas'), findsOneWidget);
    go.complete(false);
    await settle(t);
    expect(find.text('$cerrado. $sinDudas'), findsOneWidget);
    expect(find.textContaining('Ya lo atiende'), findsNothing);
    await finish(t);
  });

  testWidgets('C25: lo cerró esta misma persona desde el caso: no se le dice', (t) async {
    panic();
    await open(t);
    await anaGoes(t);
    closedBy = FakeSupabase.uid;
    close();
    await nextRead(t);
    expect(find.textContaining('CERR'), findsNothing);
    expect(find.text('AYUDA EN CAMINO'), findsNothing);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
    await finish(t);
  });

  testWidgets('C26: con el "cerrado" en pantalla entra otro pánico: la alarma va por encima', (t) async {
    panic();
    await open(t);
    close();
    await nextRead(t);
    expect(find.textContaining('CERRADO'), findsOneWidget);
    panic('p2', 'Luis');
    await nextRead(t);
    expect(find.text('Luis'), findsOneWidget);
    expect(button('VOY EN CAMINO'), findsOneWidget);
    expect(find.textContaining('CERRADO'), findsNothing);
    taken('carlos', 'Carlos', 'p2');
    await nextRead(t);
    expect(find.textContaining('CERRADO'), findsOneWidget, reason: 'lo que faltaba por leer sigue ahí');
    await finish(t);
  });

  testWidgets('C31: Ana lo atendió desde la web: su teléfono pasa a AYUDA EN CAMINO', (t) async {
    panic();
    await open(t);
    taken(FakeSupabase.uid, 'Ana');
    await nextRead(t);
    expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
    expect(find.textContaining('lo atiende'), findsNothing);
    await finish(t);
  });

  testWidgets('C27: SOLO CALLAR dice qué hace, calla, no atiende, y vuelve a los 2 minutos', (t) async {
    final start = DateTime.now();
    var gone = Duration.zero;
    PanicHost.time = () => start.add(gone);
    addTearDown(() => PanicHost.time = DateTime.now);
    panic();
    await open(t);
    expect(find.text('La sirena sigue hasta que quede registrado que usted va o toque SOLO CALLAR ESTE TELÉFONO. Abrir la app no la calla.'), findsOneWidget);
    expect(
        t.getTopLeft(find.text(PanicAnswer.hushes()).first).dy, greaterThan(t.getTopLeft(button('SOLO CALLAR ESTE TELÉFONO')).dy));
    await tap(t, button('SOLO CALLAR ESTE TELÉFONO'));
    expect(hushed, 1);
    expect(FakeSupabase.asked, isNot(contains('rpc/attend_panic')));
    expect(find.textContaining('PÁNICO ACTIVO'), findsOneWidget);
    gone = const Duration(minutes: 2);
    await nextRead(t);
    expect(button('VOY EN CAMINO'), findsOneWidget);
    await finish(t);
  });

  test('C27: en la web dice "equipo"', () {
    expect(PanicAnswer.hush(web: true), 'SOLO CALLAR ESTE EQUIPO');
    expect(PanicAnswer.hushes(web: true), startsWith('Calla solo este equipo; no atiende el pánico.'));
    expect(PanicAnswer.ringing(remote: true, web: true),
        'La sirena sigue hasta que quede registrado que usted lo atiende o toque SOLO CALLAR ESTE EQUIPO.');
  });

  testWidgets('C16: Android sabe qué pánico enseña la app en grande', (t) async {
    panic();
    await open(t);
    expect(shown, ['p1']);
    await tap(t, button(PanicAnswer.hush()));
    expect(shown, ['p1', ''], reason: 'reducido ya no está en grande');
    await tap(t, find.textContaining('PÁNICO ACTIVO'));
    expect(shown.last, 'p1');
    await finish(t);
  });

  /// Entero a la vista, sin deslizar.
  void whole(WidgetTester t, Finder f, Size size, String why) {
    expect(f, findsOneWidget, reason: why);
    final r = t.getRect(f);
    expect(Offset.zero & size, predicate<Rect>((s) => s.contains(r.topLeft) && s.contains(r.bottomRight - const Offset(.1, .1))), reason: '$why: $r');
  }

  testWidgets('C20: acostado cabe entero en cada estado; parado y en la compu, una columna', (t) async {
    const lying = Size(800, 360);
    for (final role in [AppRole.supervisor, AppRole.monitoreo]) {
      for (final step in <Object?>[null, 'cancel', {'code': '42501', 'message': 'no'}, PanicStep.offline, PanicStep.sending, PanicStep.done]) {
        final why = '$role, $step';
        FakeSupabase.failures.clear();
        final e = panic('p1', 'José Alejandro Hernández');
        e['sites'] = {'name': 'Residenciales Prados de San Cristóbal', 'lat': 14.6, 'lng': -90.5};
        if (step == 'cancel') e['guard_cancel_at'] = e['created_at'];
        FakeSupabase.answers['rpc/attend_panic'] = switch (step) {
          PanicStep.offline => (Uri _) => throw const SocketException('Failed host lookup'),
          PanicStep.sending => (Uri _) => Completer<bool>().future,
          _ => (Uri _) {
              taken(FakeSupabase.uid, 'Ana');
              return true;
            },
        };
        if (step is Map) FakeSupabase.failures['rpc/attend_panic'] = step;
        await open(t, role: role, size: lying);
        if (step != null && step != 'cancel') await tap(t, button(role == AppRole.monitoreo ? 'ATENDIENDO' : 'VOY EN CAMINO'));
        final mine = step == PanicStep.done;
        whole(t, find.text(mine ? (role == AppRole.monitoreo ? 'LO ATIENDE USTED' : 'AYUDA EN CAMINO') : 'PÁNICO'), lying, why);
        whole(t, find.text('José Alejandro Hernández'), lying, why);
        whole(t, find.text('Residenciales Prados de San Cristóbal'), lying, why);
        for (var i = 0; i < 2; i++) {
          whole(t, find.byType(FilledButton).at(i), lying, '$why, botón $i');
        }
        expect(find.byType(RawScrollbar), findsNWidgets(2), reason: why);
        await finish(t);
      }
    }
    for (final size in const [Size(360, 800), Size(1280, 800)]) {
      panic();
      await open(t, size: size);
      expect(find.byType(RawScrollbar), findsOneWidget, reason: 'una columna en $size');
      whole(t, button('VOY EN CAMINO'), size, '$size');
      whole(t, button(PanicAnswer.hush()), size, '$size');
      await finish(t);
    }
  });

  testWidgets('C21: letra grande, parado y acostado: se llega a todos los botones y la barra se ve', (t) async {
    for (final size in const [Size(360, 800), Size(800, 360)]) {
      panic();
      await open(t, size: size, text: 1.5);
      for (final b in ['VOY EN CAMINO', 'SOLO CALLAR ESTE TELÉFONO', 'LLAMAR A BETO', 'VER CASO Y MÁS OPCIONES']) {
        await t.ensureVisible(button(b));
        await t.pump();
        whole(t, button(b), size, '$b en $size');
      }
      for (final s in t.widgetList<RawScrollbar>(find.byType(RawScrollbar))) {
        expect((s.thumbVisibility, s.thumbColor), (true, Colors.white));
      }
      expect(t.takeException(), isNull);
      await finish(t);
    }
  });
}
