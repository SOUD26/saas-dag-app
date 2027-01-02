import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/web_alarm_state.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/panic/panic_answer.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/panic/panic_open_banner.dart';
import 'package:saas_dag_app/panic/panic_page.dart';
import 'package:saas_dag_app/panic/panic_screens.dart';
import 'package:saas_dag_app/screens/sites/alert_attend.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:saas_dag_app/util/ritmo.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import '../tool/pantallas_del_panico.dart';
import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/quien_va.dart';

/// Los casos de docs/disenos/la-pantalla-del-panico-en-un-solo-lugar.md que se ven en la app y en la web, y los de la tabla.
/// Los de la pantalla del teléfono están en PanicScreensTest.kt; los de la base, en panico_sin_hora_inventada.sql.
void main() {
  final noon = DateTime(2026, 12, 30, 12, 5); // la hora de pared de quien mira
  final seen = timeOf(noon);
  String iso(DateTime d) => d.toUtc().toIso8601String();
  final goes = <String, dynamic>{
    'id': 'p1', 'attended_at': iso(noon), 'attended_name': 'Ana', 'attended_role': 'supervisor',
    'help_eta': iso(noon.add(const Duration(minutes: 10))), 'reopen_count': 0,
  };
  final remote = {...goes, 'attended_name': 'Carlos', 'attended_role': 'monitoreo'};
  final someone = {...goes, 'attended_name': 'Carlos', 'attended_role': null};
  final arrived = {...goes, 'help_arrived_at': iso(noon), 'help_arrived_name': 'Ana'};
  const nobody = <String, dynamic>{'id': 'p1', 'attended_at': null, 'reopen_count': 0};
  final again = <String, dynamic>{...nobody, 'reopen_count': 1, 'reopened_at': '2026-12-30T18:15:00Z'};
  final shut = noon.add(const Duration(minutes: 14));
  final closed = {...goes, 'closed_at': iso(shut)};
  final closedAt = 'PÁNICO CERRADO A LAS ${timeOf(shut)}';

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 16; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  void screenSize(WidgetTester t, Size size, [double text = 1]) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
  }

  String allText(WidgetTester t) => [for (final x in t.widgetList<Text>(find.byType(Text))) x.data ?? ''].join('\n');
  Finder button(String label) => find.widgetWithText(FilledButton, label);

  /// Color, título, texto y letra: los de la fila.
  void looksLike(WidgetTester t, PanicScreen row, Color fill, {String? why}) {
    expect(fill, Color(row.tone.background), reason: why ?? row.state);
    expect(find.text(row.title), findsOneWidget, reason: why ?? row.state);
    expect(t.widget<Text>(find.text(row.title)).style!.color, Color(row.tone.ink), reason: why ?? row.state);
    if (row.text.isNotEmpty) expect(find.text(row.text), findsWidgets, reason: why ?? row.state); // también sale abajo, por si ya se fue la pantalla
  }

  // ---------- La tabla ----------

  test('C5: el archivo de Kotlin es exactamente el que sale de la tabla', () {
    expect(File(kPanicScreensKt).readAsStringSync(), panicScreensKt(),
        reason: 'Cambió uno solo de los dos. Se cambia panic_screens.dart y se corre: dart run tool/pantallas_del_panico.dart');
  });

  test('C6: nadie más escribe esos títulos ni esos tres colores', () {
    final titles = {for (final r in PanicScreens.rows) r.title.split('{').first.trim()}..removeAll({'', 'PÁNICO'});
    final colors = [for (final tone in PanicTone.values) tone.background.toRadixString(16).substring(2)];
    final kotlin = Directory('android/app/src/main/kotlin').path;
    var files = 0;
    for (final dir in ['lib', kotlin]) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>()) {
        if (f.path.endsWith('panic_screens.dart') || f.path == kPanicScreensKt || !f.path.contains(RegExp(r'\.(dart|kt)$'))) continue;
        files++;
        for (final (i, line) in f.readAsLinesSync().indexed) {
          final code = line.trimLeft();
          if (code.startsWith(RegExp(r'//|\*|/\*'))) continue;
          final at = '${f.path}:${i + 1}';
          for (final x in titles) {
            expect(line.contains(x), isFalse, reason: '$at escribe "$x"');
          }
          for (final c in colors) {
            expect(line.toLowerCase().contains(c), isFalse, reason: '$at escribe el color $c');
          }
          if (dir == kotlin) {
            expect(line, isNot(anyOf(contains('"PÁNICO'), contains('Color.rgb(198'), contains('"QUITAR'))), reason: at);
          }
        }
      }
    }
    expect(files, greaterThan(200));
  });

  double light(int c) {
    double part(int v) {
      final s = (v & 0xFF) / 255;
      return s <= .03928 ? s / 12.92 : pow((s + .055) / 1.055, 2.4).toDouble();
    }

    return .2126 * part(c >> 16) + .7152 * part(c >> 8) + .0722 * part(c);
  }

  double contrast(int a, int b) => (max(light(a), light(b)) + .05) / (min(light(a), light(b)) + .05);

  test('C7: se lee cada letra sobre su fondo y sobre sus botones, y el naranja se distingue del rojo por su claridad', () {
    for (final x in PanicTone.values) {
      expect(contrast(x.background, x.ink), greaterThanOrEqualTo(4.5), reason: '$x');
      expect(contrast(0xFFFFFFFF, x.strong), greaterThanOrEqualTo(4.5), reason: '$x, botón blanco');
      expect(contrast(x.soft, 0xFFFFFFFF), greaterThanOrEqualTo(4.5), reason: '$x, los demás botones');
    }
    expect(contrast(PanicTone.red.background, PanicTone.orange.background), greaterThan(1.8));
    expect({for (final x in PanicTone.values) x.background}, hasLength(3));
  });

  test('C8: el botón de cada estado es el de su celda, y nada que suena trae ENTENDIDO ni OCULTAR', () {
    const blue = {'otro', 'ahora_otro', 'no_se_sabe', 'cerrado', 'cerrado_llego', 'cerrado_sin_ida', 'prueba'};
    const rings = {'suena', 'avisando', 'fallo', 'sin_respuesta', 'sin_internet', 'rechazo', 'sin_llave'};
    for (final r in PanicScreens.rows) {
      final state = r.state.replaceFirst('_sin_hora', '');
      if (r.eyes.contains(PanicEye.asked)) {
        expect((r.phone, r.app), (PanicLeave.absent, blue.contains(state) ? PanicLeave.understood : PanicLeave.close), reason: r.state);
      } else if (rings.contains(state)) {
        expect(r.tone, PanicTone.red, reason: r.state);
        expect({r.phone, r.app}.difference({PanicLeave.none, PanicLeave.absent}), isEmpty, reason: r.state);
      } else if (blue.contains(state)) {
        expect(r.tone, PanicTone.blue, reason: r.state);
        expect({r.phone, r.app}.difference({PanicLeave.understood, PanicLeave.absent}), isEmpty, reason: r.state);
      } else {
        expect(r.tone, PanicTone.orange, reason: r.state);
        expect(r.phone, state == 'llego' ? PanicLeave.absent : PanicLeave.understood, reason: r.state);
        expect(r.app, r.eyes.contains(PanicEye.peer) ? PanicLeave.absent : PanicLeave.hide, reason: r.state);
      }
    }
    expect({for (final l in PanicLeave.values) l.label}, {'', 'ENTENDIDO', 'OCULTAR', 'Cerrar'});
  });

  test('ninguna fila deja un marcador sin llenar, y cada estado y cada persona tiene una sola', () {
    final once = <String>{};
    for (final r in PanicScreens.rows) {
      for (final eye in r.eyes) {
        expect(once.add('${r.state} ${eye.key}'), isTrue, reason: '${r.state} $eye está dos veces');
        for (final site in [true, false]) {
          final x = PanicScreens.of(r.state, eye, name: 'Beto', at: r.state.endsWith('_sin_hora') ? '' : '12:05', site: site);
          expect('${x.title}${x.text}', isNot(contains('{')), reason: r.state);
        }
      }
    }
    for (final s in PanicStep.values) {
      for (final eye in [PanicEye.goes, PanicEye.remote]) {
        expect(PanicScreens.of(s.key, eye).title, isNotEmpty);
        expect(PanicScreens.of(s.key, eye, site: false).text, isNot(contains('llame al sitio')));
      }
    }
  });

  test('C24: los dos avisos que la base le manda a Beto dicen lo de la tabla, letra por letra', () {
    final last = ([
      for (final f in Directory('supabase/migrations').listSync().whereType<File>())
        if (f.readAsStringSync().contains(RegExp(r'create (or replace )?function public\.attend_panic\(', caseSensitive: false))) f
    ]..sort((a, b) => a.path.compareTo(b.path)))
        .last
        .readAsStringSync();
    final from = last.lastIndexOf(RegExp(r'function public\.attend_panic\(p_id', caseSensitive: false));
    final sql = last.substring(from, last.indexOf(r'end $$', from)).replaceAll(RegExp(r'\s+'), ' ');
    // Las palabras de la fila, como las arma la base: el nombre y la hora van aparte.
    String said(String state) {
      final t = PanicScreens.rows.firstWhere((r) => r.state == state && r.eyes.contains(PanicEye.asked)).text;
      return "'${t.replaceFirst('{nombre}', '').replaceFirst('{hora}', "' || v_since || '")}'";
    }

    String title(String state) {
      final t = PanicScreens.of(state, PanicEye.asked).title;
      return "'🚨 ${t[0]}${t.substring(1).toLowerCase()}'";
    }

    expect('private.push_enqueue('.allMatches(sql), hasLength(1));
    expect(sql, contains("case when v_goes then ${title('va')} else ${title('a_distancia')} end, "
        "coalesce(v_name, 'Alguien') || case when v_goes then ${said('va')} else ${said('a_distancia')} end,"));
    expect(sql, contains('v_since := private.hora(e.company_id, now())'));
  });

  test('C27: la franja, el renglón de las listas y la tarjeta dicen la misma frase corta', () {
    for (final (state, row, line) in [
      (null, nobody, 'Sin atender'),
      ('en_camino', goes, 'Ana va en camino'),
      ('a_distancia', remote, 'Carlos lo atiende a distancia'),
      ('tomada', someone, 'Carlos lo atiende'),
      ('en_sitio', arrived, 'Ana ya llegó'),
      ('tarde', again, 'Volvió a sonar: nadie marcó la llegada'),
    ]) {
      final st = PanicHelpStatus.fromRow(row);
      expect(st.how.line(st.who, PanicEye.watches), line);
      final alert = {'source': 'panic', 'attend_state': state, 'attend_name': row['attended_name'], 'site_id': 's'};
      // La alerta sola no dice quién llegó: en las listas no se nombra a quien atiende.
      final listed = state == 'en_sitio' ? 'La ayuda ya llegó' : line;
      expect(attendSummary(alert), state == null ? null : listed, reason: 'en las listas, sin atender no dice nada');
    }
  });

  testWidgets('C27 y C13: la tarjeta, con su color, y "Llegué" si no hay sitio', (t) async {
    for (final (state, site, line, below, tone) in [
      ('en_camino', 's', 'Ana va en camino.', 'Debe marcar "Llegué al sitio".', PanicTone.orange),
      ('en_camino', null, 'Ana va en camino.', 'Debe marcar "Llegué".', PanicTone.orange),
      ('a_distancia', 's', 'Ana lo atiende a distancia.',
          'Nadie va en camino todavía. A los 10 minutos vuelve a sonar y ahí el supervisor puede tocar "VOY EN CAMINO".', PanicTone.orange),
      ('en_sitio', 's', 'La ayuda ya llegó.', null, PanicTone.orange),
      ('tarde', 's', 'Volvió a sonar: nadie marcó la llegada.', null, PanicTone.red),
    ]) {
      final alert = {
        'source': 'panic', 'attend_state': state, 'attend_name': 'Ana', 'site_id': site,
        'attend_eta': iso(noon.add(const Duration(minutes: 10))), // C14: la de un pánico viejo no se enseña
      };
      await t.pumpWidget(MaterialApp(home: Scaffold(body: attendCard(alert))));
      expect(find.text(line), findsOneWidget);
      if (below != null) expect(find.text(below), findsOneWidget);
      expect(t.widgetList(find.byType(Text)), hasLength(below == null ? 1 : 2));
      expect(t.widget<Icon>(find.byType(Icon)).color, Color(tone.background));
      expect(allText(t), isNot(contains('llega a las')));
    }
  });

  test('C12: donde alguien sí prometió hora, se sigue diciendo', () {
    final a = conQuienVa({'source': 'late_start', 'site_id': 's'}, 'va', name: 'Ana');
    expect(attendSummary(a), startsWith('En camino: Ana · llega '));
  });

  // ---------- La de quien pidió auxilio ----------

  Object? row = nobody; // lo que contesta la base; un error, si no contesta
  final lane = ValueNotifier(PanicProgress(pressedAt: noon, receivedAt: noon));

  Future<void> beto(WidgetTester t, {Object? starts = nobody, String? supervisor = '5550', Size size = const Size(360, 1600), double text = 1}) async {
    screenSize(t, size, text);
    row = starts;
    lane.value = PanicProgress(pressedAt: noon, receivedAt: noon);
    final base = t.binding.clock.now();
    Ritmo.time = () => noon.add(t.binding.clock.now().difference(base));
    addTearDown(() => Ritmo.time = DateTime.now);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: EmergencyCallsPage(
        key: UniqueKey(),
        queued: false,
        progress: lane,
        local: const [EmergencyNumber('client', 'Encargado', '777')],
        supervisorName: 'Ana López',
        supervisorPhone: supervisor,
        panicId: 'p1',
        testAsk: () async => row is Map<String, dynamic> ? row! as Map<String, dynamic> : throw const SocketException('sin internet'),
      ),
    ));
    await settle(t);
  }

  Color fill(WidgetTester t) => t.widget<Scaffold>(find.byType(Scaffold)).backgroundColor!;
  Future<void> next(WidgetTester t, Object? r, [Duration wait = Every.help]) async {
    row = r;
    await t.pump(wait);
    await settle(t);
  }

  void betoSees(WidgetTester t, String state, {String name = '', String at = ''}) {
    final r = PanicScreens.of(state, PanicEye.asked, name: name, at: at);
    looksLike(t, r, fill(t));
    expect(t.widget<AppBar>(find.byType(AppBar)).backgroundColor, fill(t));
    expect(button(r.app.label), findsOneWidget);
    expect(button(r.app == PanicLeave.close ? 'ENTENDIDO' : 'Cerrar'), findsNothing);
  }

  testWidgets('C2: Beto pasa de rojo a naranja, sin recuadro verde, y a azul con la hora; no se quita sola', (t) async {
    await beto(t);
    expect(fill(t), Color(PanicTone.red.background));
    expect(find.text('PÁNICO RECIBIDO'), findsOneWidget);
    expect(button('Cerrar'), findsOneWidget);
    await next(t, goes);
    betoSees(t, 'va', name: 'Ana', at: seen);
    expect(find.text('Ana va hacia usted desde las $seen. Mantenga la calma.'), findsOneWidget);
    for (final c in t.widgetList<Container>(find.byType(Container))) {
      expect((c.decoration as BoxDecoration?)?.color, isNot(const Color(0xFF1B5E20)));
    }
    await next(t, closed);
    betoSees(t, 'cerrado', at: timeOf(shut));
    expect(find.text(closedAt), findsOneWidget);
    await t.pump(const Duration(minutes: 5));
    await settle(t);
    expect(find.text(closedAt), findsOneWidget, reason: 'no se quita sola');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C3: cerrado, solo supervisor y policía; abierto, la lista completa', (t) async {
    await beto(t, starts: goes);
    expect(find.textContaining('Bomberos'), findsWidgets);
    await t.tap(find.textContaining('Más números'));
    await t.pump();
    expect(find.textContaining('Encargado'), findsOneWidget);
    expect(find.textContaining('son gratis'), findsOneWidget);
    await next(t, closed);
    List<String> buttons() => [
          for (final b in find.byWidgetPredicate((w) => w is FilledButton).evaluate())
            t.widget<Text>(find.descendant(of: find.byWidget(b.widget), matching: find.byType(Text)).last).data!
        ];
    expect(buttons(), ['ENTENDIDO', 'Policía · 110', 'Supervisor Ana · 5550']);
    expect(find.textContaining('son gratis'), findsNothing);
    for (final none in [null, '']) {
      await beto(t, starts: closed, supervisor: none);
      expect(buttons(), ['ENTENDIDO', 'Policía · 110']);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C4: Beto, cada estado con su fila', (t) async {
    for (final (r, state, name, at) in <(Map<String, dynamic>, String, String, String)>[
      (goes, 'va', 'Ana', seen),
      ({...goes, 'attended_role': 'company_admin'}, 'va', 'Ana', seen),
      (remote, 'a_distancia', 'Carlos', seen),
      (someone, 'atienden', 'Carlos', seen),
      (arrived, 'llego', 'Ana', ''),
      (again, 'volvio', '', ''),
      (closed, 'cerrado', '', timeOf(shut)),
      ({...arrived, 'closed_at': iso(shut)}, 'cerrado_sin_ida', '', timeOf(shut)),
    ]) {
      await beto(t, starts: r);
      betoSees(t, state, name: name, at: at);
      expect(allText(t), isNot(contains(timeOf(noon.add(const Duration(minutes: 10))))), reason: 'C14: el plazo interno no se enseña');
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C28: se cierra después de que la ayuda llegó: no lee que ya nadie va', (t) async {
    await beto(t, starts: arrived);
    betoSees(t, 'llego', name: 'Ana');
    await next(t, {...arrived, 'closed_at': iso(shut)});
    expect(find.text(closedAt), findsOneWidget);
    expect(find.text('Si todavía necesita ayuda, llame o presione el SOS otra vez.'), findsOneWidget);
    expect(find.textContaining('nadie va hacia usted'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C15: vuelve a sonar: rojo y por qué; si otro lo toma, naranja', (t) async {
    await beto(t, starts: goes);
    await next(t, again);
    betoSees(t, 'volvio');
    expect(fill(t), Color(PanicTone.red.background));
    await next(t, {...remote, 'reopen_count': 1});
    betoSees(t, 'a_distancia', name: 'Carlos');
    await t.pumpWidget(const SizedBox());
  });

  /// La última respuesta llegó a las [seen]; desde ahí, nada.
  const lost = SocketException('sin internet');
  for (final (r, state, name) in [(goes, 'va', 'Ana'), (remote, 'a_distancia', 'Carlos'), (someone, 'atienden', 'Carlos')]) {
    testWidgets('C16 y C30: se va el internet con "$state": a los 45 s lo dice en rojo, con la hora y sin inventar', (t) async {
      await beto(t, starts: r);
      await next(t, lost, const Duration(seconds: 39));
      betoSees(t, state, name: name, at: seen);
      await next(t, lost, Every.help);
      betoSees(t, '${state}_sin_noticias', name: name, at: seen);
      expect(fill(t), Color(PanicTone.red.background));
      expect(find.text('SIN NOTICIAS DESDE LAS $seen'), findsOneWidget);
      if (state != 'va') expect(allText(t).toLowerCase(), isNot(contains('camino')), reason: 'nadie dijo que iba');
      if (state != 'va') expect(allText(t), isNot(contains('hacia usted')));
      // Vuelve la señal: lo que de verdad hay.
      for (final (now, then) in [(r, state), (again, 'volvio'), (closed, 'cerrado')]) {
        await next(t, lost, const Duration(minutes: 1));
        await next(t, now);
        betoSees(t, then, name: then == state ? name : '', at: then == 'cerrado' ? timeOf(shut) : seen);
      }
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('C16: un corte más corto no cambia nada, y el tiempo sale del mismo lugar que el de la página de alarmas', (t) async {
    expect(WebAlarmState.lostAfter, const Duration(seconds: 45));
    expect(File('lib/panic/emergency_calls.dart').readAsStringSync(), contains('WebAlarmState.lost(_help.silence)'));
    await beto(t, starts: goes);
    for (var i = 0; i < 4; i++) {
      await next(t, lost, const Duration(seconds: 30));
      expect(find.text('AYUDA EN CAMINO'), findsOneWidget);
      await next(t, goes);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C25: sin internet y sin nadie: sigue rojo y lo agrega. Con la ayuda ya llegada o cerrado, no cambia', (t) async {
    final phrase = find.textContaining('Este teléfono no recibe noticias desde las $seen: puede que ya lo atiendan. Llame ahora.');
    for (final (r, title) in [(nobody, 'PÁNICO RECIBIDO'), (again, 'SU PÁNICO VUELVE A SONAR')]) {
      await beto(t, starts: r);
      expect(phrase, findsNothing);
      await next(t, lost, const Duration(minutes: 1));
      expect(find.text(title), findsOneWidget);
      expect(phrase, findsOneWidget);
      expect(fill(t), Color(PanicTone.red.background));
    }
    for (final (r, title) in [(arrived, 'LA AYUDA LLEGÓ'), (closed, closedAt)]) {
      await beto(t, starts: r);
      final before = allText(t);
      await next(t, lost, const Duration(minutes: 1));
      expect(allText(t), before);
      expect(find.text(title), findsOneWidget);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C25: si no consta que el sistema lo recibió, no dice que alguien pueda estar atendiéndolo', (t) async {
    await beto(t, starts: lost);
    lane.value = PanicProgress(pressedAt: noon, online: false);
    await next(t, lost, const Duration(minutes: 2));
    expect(find.textContaining('puede que ya lo atiendan'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C17: no pudo leer y el envío ya sabe quién atiende: naranja, sin decir que alguien va', (t) async {
    await beto(t, starts: lost);
    await t.pump(const Duration(seconds: 30));
    final told = timeOf(Ritmo.time());
    lane.value = PanicProgress(pressedAt: noon, receivedAt: noon, attendedName: 'Carlos');
    await settle(t);
    betoSees(t, 'atienden', name: 'Carlos');
    expect(allText(t).toLowerCase(), isNot(contains('camino')));
    // También es una noticia: el tiempo se cuenta desde ella.
    await next(t, lost, const Duration(seconds: 30));
    betoSees(t, 'atienden', name: 'Carlos');
    await next(t, lost, const Duration(seconds: 24));
    betoSees(t, 'atienden_sin_noticias', name: 'Carlos', at: told);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C26: el envío supo del cierre y la lectura no: azul, sin hora', (t) async {
    await beto(t, starts: goes);
    row = lost;
    lane.value = PanicProgress(pressedAt: noon, receivedAt: noon, attendedName: 'Ana', closed: true);
    await settle(t);
    betoSees(t, 'cerrado');
    expect(find.text('ESTE PÁNICO YA SE CERRÓ'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  // ---------- La grande de la app y la web ----------

  final db = <String, dynamic>{};
  void rings() => db.addAll({'attended_at': null, 'attended_by': null, 'attended_name': null, 'closed_at': null, 'help_arrived_at': null});
  void taken(String by, String name) => db.addAll({'attended_at': iso(DateTime.now()), 'attended_by': by, 'attended_name': name});

  Future<void> host(WidgetTester t, {AppRole role = AppRole.supervisor, Size size = const Size(360, 1600), double text = 1, Map<String, dynamic> more = const {}}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    screenSize(t, size, text);
    final now = iso(DateTime.now());
    db
      ..clear()
      ..addAll({
        'id': 'p1', 'site_id': 's', 'sender_id': 'b', 'sender_name': 'Beto', 'sender_role': 'guard', 'sender_phone': '5550', 'happened_at': now,
        'created_at': now, 'escalated_at': now, 'guard_cancel_at': null, 'sites': {'name': 'Casa'}, 'help_eta': iso(noon), ...more,
      });
    rings();
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.answers['panic_events'] = (Uri u) {
      final q = u.queryParameters;
      final out = q['sender_id'] != null ||
          q['attended_at'] == 'is.null' && db['attended_at'] != null ||
          q['closed_at'] == 'is.null' && db['closed_at'] != null ||
          q['attended_by'] != null && q['attended_by'] != 'eq.${db['attended_by']}';
      return [if (!out) db];
    };
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      taken(FakeSupabase.uid, 'Ana');
      return true;
    };
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(
        child: PanicHost(
          key: UniqueKey(),
          profile: Profile(id: FakeSupabase.uid, role: role, fullName: 'Ana', active: true, companyId: 'c'),
          child: const Scaffold(body: Center(child: Text('Inicio'))),
        ),
      ),
    ));
    await settle(t);
  }

  Future<void> leave(WidgetTester t) async {
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> read(WidgetTester t) async {
    await t.pump(const Duration(seconds: 20));
    await settle(t);
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await settle(t);
  }

  Color page(WidgetTester t) => t.widget<Material>(find.ancestor(of: find.byType(PanicPage), matching: find.byType(Material)).first).color!;
  Color pill(WidgetTester t, String has) =>
      t.widget<Material>(find.ancestor(of: find.textContaining(has), matching: find.byType(Material)).first).color!;

  void appSees(WidgetTester t, String state, PanicEye eye, {String name = '', String at = '', bool words = true, String? why}) {
    final r = PanicScreens.of(state, eye, name: name, at: at);
    looksLike(t, words ? r : r.saying(r.title, ''), page(t), why: '$state, $eye $why');
    expect(t.widget<PanicPage>(find.byType(PanicPage)).tone, r.tone);
    for (final x in ['ENTENDIDO', 'OCULTAR']) {
      expect(button(x), r.app.label == x ? findsOneWidget : findsNothing, reason: '$state, $eye: $x');
    }
    expect(button(PanicScreens.hush(web: false)), r.app == PanicLeave.none ? findsOneWidget : findsNothing, reason: '$state, $eye');
  }

  for (final role in [AppRole.supervisor, AppRole.companyAdmin, AppRole.monitoreo]) {
    final eye = role == AppRole.monitoreo ? PanicEye.remote : PanicEye.goes;
    final attend = button(role == AppRole.monitoreo ? 'ATENDIENDO' : 'VOY EN CAMINO');

    testWidgets('C4, C8, C18, C19 y C22: $role, la app dibuja cada estado con su fila', (t) async {
      await host(t, role: role);
      appSees(t, 'suena', eye);
      expect(find.text(PanicScreens.ringing(eye, web: false)), findsOneWidget);

      final slow = Completer<bool>();
      final ok = FakeSupabase.answers['rpc/attend_panic'];
      FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => slow.future;
      await tap(t, attend);
      appSees(t, 'avisando', eye);
      taken(FakeSupabase.uid, 'Ana');
      slow.complete(true);
      await settle(t);
      // Quedó: debajo del título va cómo marcar la llegada, no el texto del teléfono bloqueado.
      appSees(t, 'quedo', eye, words: false);
      expect(find.textContaining('QUEDÓ REGISTRADO'), findsNothing);

      await tap(t, button('OCULTAR'));
      expect(pill(t, PanicScreens.of('quedo', eye).title), Color(PanicTone.orange.background));
      await tap(t, find.textContaining(PanicScreens.of('quedo', eye).title));

      taken('c', 'Carlos');
      await read(t);
      appSees(t, 'ahora_otro', eye, name: 'Carlos'); // C18
      if (eye == PanicEye.goes) expect(find.textContaining('para saber si usted sigue yendo'), findsOneWidget);

      rings(); // C19: con la azul abierta
      await read(t);
      appSees(t, 'suena', eye);
      expect(attend, findsOneWidget);

      FakeSupabase.answers['rpc/attend_panic'] = ok;
      await tap(t, attend);
      appSees(t, 'quedo', eye, words: false);
      rings(); // C19: con la naranja abierta
      await read(t);
      appSees(t, 'suena', eye);

      // C22: la pastilla roja, y azul si se cerró.
      await tap(t, button(PanicScreens.hush(web: false)));
      expect(pill(t, 'PÁNICO ACTIVO'), Color(PanicTone.red.background));
      db['closed_at'] = iso(shut);
      await read(t);
      expect(pill(t, closedAt), Color(PanicTone.blue.background));
      await leave(t);

      await host(t, role: role);
      await tap(t, attend);
      db['closed_at'] = iso(shut);
      await read(t);
      appSees(t, 'cerrado', eye, at: timeOf(shut));
      await leave(t);
    });

    testWidgets('C4: $role, tocó y no pudo, o ya no era suyo', (t) async {
      for (final (state, fail) in <(String, Object)>[
        ('fallo', {'code': '57014', 'message': 'x'}),
        ('rechazo', {'code': '42501', 'message': 'x'}),
        ('sin_respuesta', {'message': 'x'}),
      ]) {
        await host(t, role: role);
        FakeSupabase.failures['rpc/attend_panic'] = fail;
        await tap(t, attend);
        await t.pump(const Duration(seconds: 30));
        await settle(t);
        appSees(t, state, eye);
        await leave(t);
      }
      await host(t, role: role);
      FakeSupabase.answers['rpc/attend_panic'] = (Uri _) => throw const SocketException('Failed host lookup');
      await tap(t, attend);
      appSees(t, 'sin_internet', eye);
      await leave(t);

      for (final known in [false, true]) {
        await host(t, role: role);
        FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
          taken('c', 'Carlos');
          if (!known) FakeSupabase.answers['panic_events'] = (Uri _) => throw const SocketException('se cortó');
          return false;
        };
        await tap(t, attend);
        appSees(t, known ? 'otro' : 'no_se_sabe', eye, name: 'Carlos');
        await leave(t);
      }
    });
  }

  testWidgets('C4: quien ya marcó «Llegué» lee que se cerró y nada más; si no vino la hora, no la inventa', (t) async {
    await host(t);
    await tap(t, button('VOY EN CAMINO'));
    db.addAll({'help_arrived_at': iso(noon), 'closed_at': iso(shut)});
    await read(t);
    appSees(t, 'cerrado_llego', PanicEye.goes, at: timeOf(shut));
    expect(find.textContaining('Ya no tiene que'), findsNothing);
    await leave(t);
  });

  testWidgets('C13: un SOS sin sitio conserva su título, en rojo', (t) async {
    for (final (role, title) in [('supervisor', 'SOS DEL SUPERVISOR'), ('company_admin', 'SOS DEL ADMINISTRADOR'), ('guard', 'PIDIÓ AYUDA')]) {
      await host(t, role: AppRole.monitoreo, more: {'site_id': null, 'sites': null, 'sender_role': role});
      expect(find.text(title), findsOneWidget);
      expect(page(t), Color(PanicTone.red.background));
      await leave(t);
    }
  });

  // ---------- Que quepa ----------

  // La letra de las pruebas es el doble de ancha que la de verdad: 0,55 es la normal, y 0,83 la grande (1,5).
  const sizes = [(Size(360, 800), .55), (Size(360, 800), .83), (Size(800, 360), .55), (Size(800, 360), .83), (Size(1280, 800), .55)];

  /// Ninguna palabra partida, nada fuera de los lados, y se llega al título y al botón.
  Future<void> fits(WidgetTester t, String title, String leave, String why) async {
    expect(t.takeException(), isNull, reason: why);
    expect(narrowTexts(t), isEmpty, reason: why);
    final wide = t.view.physicalSize.width;
    for (final f in [find.text(title), button(leave)]) {
      await t.ensureVisible(f);
      await t.pump();
      final r = t.getRect(f);
      expect((r.left >= 0, r.right <= wide), (true, true), reason: why);
    }
  }

  testWidgets('C21: los títulos caben enteros en la pantalla de Beto', (t) async {
    for (final (size, text) in sizes) {
      for (final (r, title) in [(goes, 'AYUDA EN CAMINO'), (again, 'SU PÁNICO VUELVE A SONAR'), (closed, closedAt)]) {
        await beto(t, starts: r, size: size, text: text);
        await fits(t, title, r == closed ? 'ENTENDIDO' : 'Policía · 110', '$title en $size, letra $text');
      }
      await beto(t, starts: goes, size: size, text: text);
      await next(t, lost, const Duration(minutes: 1));
      await fits(t, 'SIN NOTICIAS DESDE LAS $seen', 'Policía · 110', 'sin noticias en $size, letra $text');
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C21: y en la grande de la app y la web', (t) async {
    for (final (size, text) in sizes) {
      await host(t, size: size, text: text);
      await tap(t, button('VOY EN CAMINO'));
      await fits(t, 'USTED VA EN CAMINO', 'OCULTAR', 'quedó en $size, letra $text');
      taken('c', 'Carlos');
      await read(t);
      await fits(t, 'LO ATIENDE OTRA PERSONA', 'ENTENDIDO', 'otro en $size, letra $text');
      db['closed_at'] = iso(shut);
      await read(t);
      await fits(t, closedAt, 'ENTENDIDO', 'cerrado en $size, letra $text');
      for (final s in t.widgetList<RawScrollbar>(find.byType(RawScrollbar))) {
        expect(s.thumbColor, Colors.white);
      }
      await leave(t);
    }
  });

  testWidgets('la franja de arriba sigue roja, con el rojo de la tabla', (t) async {
    await t.pumpWidget(MaterialApp(home: PanicOpenBanner(rows: [goes], onOpen: (_) {})));
    expect(find.textContaining('PÁNICO · Ana va en camino'), findsOneWidget);
    expect(pill(t, 'Ana va en camino'), Color(PanicTone.red.background));
  });
}
