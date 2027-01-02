import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/ritmo.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/fake_supabase.dart';

/// Una pantalla hace UNA pregunta de pánicos (docs/disenos/una-sola-pregunta-de-panicos.md; los números son los de sus casos).
/// La base de mentira contesta como la de verdad: aplica los filtros, el orden y el tope que trae cada consulta. C21, C22, C23 y C26 van
/// contra la base y la web de verdad.
void main() {
  final db = <String, Map<String, dynamic>>{};
  final asked = <Uri>[];
  Object? Function(Uri u, List<Object> rows)? answer; // para colgar o demorar una respuesta
  var beeps = 0;

  bool passes(Map<String, dynamic> e, String col, String f) {
    final v = e[col];
    if (f == 'is.null') return v == null;
    if (f.startsWith('eq.')) return '$v' == f.substring(3);
    if (f.startsWith('gt.')) return '$v'.compareTo(f.substring(3)) > 0;
    if (f.startsWith('in.')) return f.contains('$v');
    throw 'la base de mentira no conoce el filtro $col=$f';
  }

  List<Object> read(Uri u) {
    final q = u.queryParameters;
    final rows = [
      for (final e in db.values)
        if (q.entries.where((x) => !const {'select', 'order', 'limit'}.contains(x.key)).every((x) => passes(e, x.key, x.value))) {...e},
    ];
    final keys = [for (final k in (q['order'] ?? '').split(',')) if (k.isNotEmpty) k.split('.')];
    rows.sort((a, b) {
      for (final k in keys) {
        final (x, y) = (a[k[0]], b[k[0]]);
        if (x == y) continue;
        if (x == null || y == null) return (x == null) == k.contains('nullsfirst') ? -1 : 1;
        final c = '$x'.compareTo('$y');
        if (c != 0) return k.contains('desc') ? -c : c;
      }
      return 0;
    });
    return rows.take(int.parse(q['limit'] ?? '1000')).toList();
  }

  /// Las lecturas de la lista de pánicos; no las del SOS propio.
  Iterable<Uri> lists() => asked.where((u) => u.queryParameters['sender_id'] == null);
  bool isList(Uri u) => u.queryParameters['closed_at'] == 'is.null' && u.queryParameters['sender_id'] == null;
  Iterable<Uri> follows() => asked.where((u) => u.queryParameters['id'] != null);

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  setUp(() {
    db.clear();
    asked.clear();
    answer = null;
    beeps = 0;
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.answers['panic_events'] = (Uri u) {
      asked.add(u);
      final rows = read(u);
      return answer == null ? rows : answer!(u, rows);
    };
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'SystemSound.play') beeps++;
      return null;
    });
    m.setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (_) async => null);
  });

  String ago(Duration d) => DateTime.now().toUtc().subtract(d).toIso8601String();
  Map<String, dynamic> panic(String id, {Duration age = Duration.zero, bool up = false, String sender = 'beto'}) => db[id] = {
        'id': id, 'site_id': 's', 'sender_id': sender, 'sender_name': 'Beto $id', 'sender_role': 'guard', 'sender_phone': '5550',
        'happened_at': ago(age), 'created_at': ago(age), 'attended_at': null, 'attended_by': null, 'attended_name': null, 'attended_role': null,
        'guard_cancel_at': null, 'help_arrived_at': null, 'closed_at': null, 'escalated_at': up ? ago(age) : null, 'sites': {'name': 'Casa'},
      };
  void taken(String id, String by, [Duration since = Duration.zero]) =>
      db[id]!.addAll({'attended_at': ago(since), 'attended_by': by, 'attended_name': by == FakeSupabase.uid ? 'Ana' : 'Marco'});
  void reopened(String id) => db[id]!.addAll({'attended_at': null, 'attended_by': null, 'attended_name': null});
  void closed(String id) => db[id]!['closed_at'] = ago(Duration.zero);
  void old(String id) => db[id]!['created_at'] = ago(const Duration(hours: 13));

  Future<void> passSeconds(WidgetTester t, int s) async {
    for (var i = 0; i < s * 4; i++) {
      await t.pump(const Duration(milliseconds: 250));
      // Una respuesta larga la traduce la librería en otro hilo, que solo avanza con tiempo de verdad.
      if (db.length > 5) await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    }
  }

  Future<void> open(WidgetTester t, [AppRole role = AppRole.supervisor]) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    // El reloj de las pruebas empieza en otro año: avanza como él, pero desde hoy, que es la fecha de los pánicos de [ago].
    final today = DateTime.now(), start = t.binding.clock.now();
    Ritmo.time = PanicHost.time = () => today.add(t.binding.clock.now().difference(start));
    addTearDown(() => Ritmo.time = PanicHost.time = DateTime.now);
    t.view.physicalSize = const Size(720, 3200);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    final p = Profile(id: FakeSupabase.uid, role: role, fullName: 'Ana', active: true, companyId: 'c');
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: TopLayer(child: PanicHost(profile: p, child: const Scaffold(body: Center(child: Text('Inicio'))))),
    ));
    await passSeconds(t, 1);
  }

  Future<void> finish(WidgetTester t) async {
    answer = null;
    await FakeSupabase.closeScreen(t);
    debugDefaultTargetPlatformOverride = null;
  }

  Finder button(String s) => find.widgetWithText(FilledButton, s);
  final go = button('VOY EN CAMINO'), coming = find.text('USTED VA EN CAMINO'), bar = find.byKey(const Key('panic-banner-state'));
  final noSe = find.text('YA LO ATIENDEN O YA SE CERRÓ');

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await passSeconds(t, 1);
  }

  Future<void> rings(WidgetTester t, String id, {String label = 'VOY EN CAMINO'}) async {
    expect(button(label), findsOneWidget);
    expect(find.textContaining('Beto $id'), findsWidgets);
    beeps = 0;
    await passSeconds(t, 3);
    expect(beeps, greaterThan(0), reason: 'la sirena');
  }

  Future<void> quiet(WidgetTester t) async {
    expect(go, findsNothing);
    beeps = 0;
    await passSeconds(t, 3);
    expect(beeps, 0, reason: 'nada suena');
  }

  void serverSaysYes([String id = 'p1']) => FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
        taken(id, FakeSupabase.uid);
        return true;
      };

  Future<void> anaGoes(WidgetTester t) async {
    serverSaysYes();
    await tap(t, go);
    expect(coming, findsOneWidget);
  }

  void arriveSays(Map<String, Object> r) {
    GeolocatorPlatform.instance = _Gps();
    FakeSupabase.answers['rpc/panic_arrive'] = (Uri _) {
      if (r['ok'] == true) db['p1']!['help_arrived_at'] = ago(Duration.zero);
      return r;
    };
  }

  for (final (who, role, label) in [('Ana', AppRole.supervisor, 'VOY EN CAMINO'), ('Marco', AppRole.monitoreo, 'ATENDIENDO')]) {
    testWidgets('C1: Beto aprieta SOS: a $who le suena con la primera respuesta', (t) async {
      panic('p1');
      await open(t, role);
      expect(lists(), hasLength(1));
      await rings(t, 'p1', label: label);
      await finish(t);
    });
  }

  testWidgets('C2: Julia ve en la franja el que el servidor no ha subido, y no le suena; cuando sube, sí', (t) async {
    panic('p1');
    await open(t, AppRole.companyAdmin);
    expect(bar, findsOneWidget);
    await quiet(t);
    db['p1']!['escalated_at'] = ago(Duration.zero);
    await passSeconds(t, 20);
    await rings(t, 'p1');
    await finish(t);
  });

  testWidgets('C3: la pregunta se cuelga y entra un pánico: la siguiente, a los 20 s, lo trae', (t) async {
    answer = (_, __) => Completer<Object?>().future;
    await open(t);
    panic('p1');
    answer = null;
    await passSeconds(t, 18);
    expect(go, findsNothing);
    await passSeconds(t, 2);
    await rings(t, 'p1');
    await finish(t);
  });

  testWidgets('C4: la pregunta falla: lo que suena sigue sonando, y "ayuda en camino" y la franja se quedan', (t) async {
    panic('p1');
    await open(t);
    FakeSupabase.failures['panic_events'] = {'code': '57014', 'message': 'lenta'};
    await passSeconds(t, 45);
    await rings(t, 'p1');
    FakeSupabase.failures.clear();
    await anaGoes(t);
    await passSeconds(t, 20);
    FakeSupabase.failures['panic_events'] = {'code': '57014', 'message': 'lenta'};
    await passSeconds(t, 45);
    expect(coming, findsOneWidget);
    await tap(t, button('OCULTAR'));
    expect(bar, findsOneWidget);
    await finish(t);
  });

  testWidgets('C5: se cuelga todo lo que acompaña: la sirena de otro pánico suena igual', (t) async {
    Object? never(Uri _) => Completer<Object?>().future;
    for (final x in ['panic_responders', 'site_emergency_numbers', 'rpc/panic_off_duty_mine']) {
      FakeSupabase.answers[x] = never;
    }
    answer = (u, rows) => u.queryParameters['id'] != null ? Completer<Object?>().future : rows;
    panic('p1');
    await open(t);
    await rings(t, 'p1');
    closed('p1'); // se pregunta qué pasó, y se cuelga
    await passSeconds(t, 20);
    panic('p2');
    await passSeconds(t, 20);
    await rings(t, 'p2');
    await finish(t);
  });

  testWidgets('C6: una fila rara rompe la franja: el que suena ya sonó', (t) async {
    panic('p1');
    await open(t);
    await tap(t, button('VER CASO Y MÁS OPCIONES')); // reducido: abajo está la franja
    panic('raro')
      ..['attended_name'] = 5
      ..['attended_at'] = ago(Duration.zero)
      ..['sender_name'] = 5;
    closed('p1');
    panic('p2');
    await passSeconds(t, 21);
    t.takeException();
    await rings(t, 'p2');
    await finish(t);
    t.takeException();
  });

  testWidgets('C7 y C8: "VOY" con una respuesta vieja en camino: ese no vuelve a sonar ni se quita; el de otro guarda sí suena', (t) async {
    panic('p1');
    await open(t);
    final late = Completer<Object?>();
    answer = (u, _) => late.future;
    await passSeconds(t, 20); // salió, y se queda en camino
    answer = (u, _) => Completer<Object?>().future; // las que salgan después no contestan
    serverSaysYes();
    await tap(t, go);
    expect(coming, findsOneWidget);
    reopened('p1');
    final before = [{...db['p1']!}, panic('p2')];
    taken('p1', FakeSupabase.uid);
    late.complete(before);
    await passSeconds(t, 1);
    await rings(t, 'p2');
    expect(find.textContaining(' de 2'), findsNothing, reason: 'p1 no volvió a sonar');
    serverSaysYes('p2');
    await tap(t, go);
    expect(coming, findsOneWidget);
    await finish(t);
  });

  testWidgets('C9: "LLEGUÉ" con una respuesta vieja en camino: la llegada no se borra', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    await passSeconds(t, 20);
    final late = Completer<Object?>();
    answer = (u, _) => late.future;
    await passSeconds(t, 20);
    answer = (u, _) => Completer<Object?>().future;
    arriveSays({'ok': true});
    asked.clear();
    await tap(t, find.text('LLEGUÉ AL SITIO'));
    await passSeconds(t, 5);
    expect(lists(), isNotEmpty, reason: 'pregunta ya, sin cancelar la que venía');
    expect(find.text('USTED YA LLEGÓ'), findsOneWidget);
    late.complete([{...db['p1']!, 'attended_at': null, 'attended_by': null, 'help_arrived_at': null}]); // salió cuando el servidor lo había reabierto
    await passSeconds(t, 2);
    expect(find.text('USTED YA LLEGÓ'), findsOneWidget);
    await quiet(t);
    await finish(t);
  });

  testWidgets('C10: nadie marca la llegada y el servidor lo reabre: a Ana le vuelve a sonar', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    await passSeconds(t, 20);
    reopened('p1');
    await passSeconds(t, 20);
    await rings(t, 'p1');
    expect(coming, findsNothing);
    await finish(t);
  });

  testWidgets('C11: Marco lo atiende: a Ana se le quita con esa misma respuesta', (t) async {
    panic('p1');
    await open(t);
    taken('p1', 'marco');
    asked.clear();
    await passSeconds(t, 20);
    await quiet(t);
    expect(noSe, findsNothing);
    expect(bar, findsOneWidget);
    expect(asked, hasLength(1));
    await finish(t);
  });

  testWidgets('C12: Ana lo atendió desde su otro teléfono: aquí pasa a "AYUDA EN CAMINO" con esa misma respuesta', (t) async {
    panic('p1');
    await open(t);
    taken('p1', FakeSupabase.uid);
    asked.clear();
    await passSeconds(t, 20);
    expect(coming, findsOneWidget);
    await quiet(t);
    expect(asked, hasLength(1));
    await finish(t);
  });

  testWidgets('C13: lo cierran mientras Ana lo ve: se pregunta una vez y dice a qué hora', (t) async {
    panic('p1');
    await open(t);
    closed('p1');
    asked.clear();
    await passSeconds(t, 21);
    expect(find.textContaining('PÁNICO CERRADO A LAS'), findsOneWidget);
    expect(follows(), hasLength(1));
    await quiet(t);
    await finish(t);
  });

  testWidgets('C14: a Ana le quitan el sitio: deja de venir y se quita', (t) async {
    panic('p1');
    await open(t);
    db.clear();
    await passSeconds(t, 21);
    expect(find.textContaining('CERR'), findsNothing);
    await quiet(t);
    expect(bar, findsNothing);
    await finish(t);
  });

  testWidgets('C15: uno de hace 13 h sin cerrar: está en la franja y no suena', (t) async {
    panic('p1', age: const Duration(hours: 13));
    await open(t);
    expect(bar, findsOneWidget);
    await quiet(t);
    await finish(t);
  });

  testWidgets('C16: el SOS propio se ve en la franja y no le suena', (t) async {
    panic('p1', sender: FakeSupabase.uid);
    await open(t);
    expect(bar, findsOneWidget);
    await quiet(t);
    await finish(t);
  });

  for (final role in [AppRole.supervisor, AppRole.monitoreo, AppRole.companyAdmin]) {
    testWidgets('C17: cuántas lecturas hace ${role.name}: 3 por minuto en calma, 1 por cambio, 1 si otro atiende y 2 si se cierra', (t) async {
      await open(t, role);
      Future<int> next(int s) async {
        asked.clear();
        await passSeconds(t, s);
        return lists().length;
      }

      expect(await next(60), 3, reason: 'en calma');
      panic('p1', up: true);
      expect(await next(20), 1, reason: 'entra uno');
      expect(button(role == AppRole.monitoreo ? 'ATENDIENDO' : 'VOY EN CAMINO'), findsOneWidget);
      db['p1']!['push_sent_at'] = ago(Duration.zero);
      expect(await next(20), 1, reason: 'un cambio cualquiera');
      taken('p1', 'marco');
      expect(await next(20), 1, reason: 'lo atiende otro');
      reopened('p1');
      await next(20);
      closed('p1');
      expect(await next(20), 2, reason: 'se cierra');
      await finish(t);
    });
  }

  testWidgets('C18: uno que Ana atiende y otro que suena: se ve el que suena', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    panic('p2');
    await passSeconds(t, 20);
    await rings(t, 'p2');
    expect(coming, findsNothing);
    taken('p2', 'marco');
    await passSeconds(t, 20);
    expect(coming, findsOneWidget);
    await finish(t);
  });

  testWidgets('C19: la app se abre con uno que Ana ya atendía: vuelve "AYUDA EN CAMINO"', (t) async {
    panic('p1');
    taken('p1', FakeSupabase.uid);
    await open(t);
    expect(coming, findsOneWidget);
    await finish(t);
  });

  testWidgets('C19: a Marco le vuelve reducido', (t) async {
    panic('p1');
    taken('p1', FakeSupabase.uid);
    await open(t, AppRole.monitoreo);
    expect(find.textContaining('LO ATIENDE USTED · VER'), findsOneWidget);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
    await finish(t);
  });

  test('C20: una sola lectura trae la lista de pánicos, y una sola función la reparte', () {
    final src = {
      for (final f in Directory('lib/panic').listSync(recursive: true).whereType<File>()) f.path: f.readAsStringSync(),
    };
    // Las otras lecturas de la tabla van por un pánico (`id`) o por quien lo pidió (`sender_id`).
    final all = RegExp(r"from\('panic_events'\)[^;]*;");
    final open = [
      for (final e in src.entries)
        for (final m in all.allMatches(e.value))
          if (!RegExp(r"'(id|sender_id)'").hasMatch(m[0]!)) e.key,
    ];
    expect(open, ['lib/panic/panic.dart']);
    expect('panicParts('.allMatches(src['lib/panic/panic.dart']!), hasLength(1));
    expect(src['lib/panic/panic.dart'], isNot(contains('hours: 12')), reason: 'el plazo, en un lugar');
  });

  testWidgets('C24: un cerrado no llega: la pregunta que sale de la app pide solo los que están sin cerrar', (t) async {
    panic('p1', up: true);
    closed('p1');
    panic('p2');
    taken('p2', FakeSupabase.uid);
    closed('p2');
    await open(t);
    await quiet(t);
    expect(bar, findsNothing);
    expect(coming, findsNothing);
    await passSeconds(t, 40);
    expect(lists(), hasLength(3));
    expect(lists().map((u) => u.queryParameters['closed_at']), everyElement('is.null'));
    // C21 y C26 le hacen a la base de verdad esta misma consulta.
    final sent = {...lists().first.queryParameters}..remove('select');
    expect([for (final e in sent.entries) '${e.key}=${e.value}'].join('&'),
        File('test/fixtures/consulta_de_panicos.txt').readAsStringSync().trim());
    await finish(t);
  });

  testWidgets('C25: 150 atendidos sin cerrar y el servidor reabre uno más viejo que todos: suena con la primera respuesta', (t) async {
    for (var i = 0; i < 150; i++) {
      panic('otro$i', age: Duration(minutes: 1 + i));
      taken('otro$i', 'marco', Duration(minutes: 1 + i));
    }
    panic('viejo', age: const Duration(hours: 11));
    await open(t);
    expect(lists(), hasLength(1));
    await rings(t, 'viejo');
    await finish(t);
  });

  testWidgets('C27: 130 sin atender y a Julia solo le toca el más viejo: le suena; lo primero no espera a lo segundo', (t) async {
    for (var i = 0; i < 130; i++) {
      panic('p$i', age: Duration(minutes: 1 + i));
    }
    panic('viejo', age: const Duration(hours: 11), up: true);
    FakeSupabase.failures.clear();
    final slow = Completer<Object?>();
    answer = (u, rows) => u.queryParameters['limit'] == '1000' ? slow.future : rows;
    await open(t, AppRole.companyAdmin);
    expect(bar, findsOneWidget, reason: 'los 100 ya se repartieron');
    expect(go, findsNothing);
    slow.complete(read(asked.last));
    await passSeconds(t, 1);
    await rings(t, 'viejo');

    answer = (u, rows) => u.queryParameters['limit'] == '1000' ? throw const SocketException('se cortó') : rows;
    await passSeconds(t, 40);
    await rings(t, 'viejo'); // la segunda falla: sigue lo que había
    answer = null;
    taken('viejo', 'marco');
    await passSeconds(t, 21);
    await quiet(t);
    await finish(t);
  });

  testWidgets('C27: Ana contesta uno de los que no cupieron: una respuesta que salió antes no lo hace sonar otra vez', (t) async {
    for (var i = 0; i < 100; i++) {
      panic('p$i', age: Duration(minutes: 1 + i), sender: FakeSupabase.uid);
    }
    db.remove('p1');
    panic('p100', age: const Duration(minutes: 200), sender: FakeSupabase.uid);
    panic('p1', age: const Duration(hours: 11));
    await open(t);
    await rings(t, 'p1');
    final late = Completer<Object?>();
    final before = [for (final e in db.values) {...e}];
    answer = (u, rows) => u.queryParameters['limit'] == '1000' ? late.future : rows;
    await passSeconds(t, 20); // salió, y se queda en camino
    answer = (u, rows) => u.queryParameters['limit'] == '1000' ? Completer<Object?>().future : rows;
    await anaGoes(t);
    late.complete(before);
    await passSeconds(t, 2);
    expect(coming, findsOneWidget);
    await quiet(t);
    await finish(t);
  });

  testWidgets('C28: el que Ana atiende queda fuera de los 100: no se le quita "AYUDA EN CAMINO"', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    taken('p1', FakeSupabase.uid, const Duration(hours: 3));
    for (var i = 0; i < 120; i++) {
      panic('otro$i', age: Duration(minutes: 1 + i));
      taken('otro$i', 'marco');
    }
    for (var i = 0; i < 60; i++) {
      await passSeconds(t, 1);
      expect(coming, findsOneWidget);
    }
    expect(read(lists().lastWhere(isList)).any((e) => (e as Map)['id'] == 'p1'), isFalse, reason: 'de verdad quedó fuera');
    closed('p1');
    await passSeconds(t, 41);
    expect(find.textContaining('PÁNICO CERRADO A LAS'), findsOneWidget);
    await finish(t);
  });

  testWidgets('C29: uno que suena cumple 12 h: se calla, queda en la franja y no dice nada', (t) async {
    panic('p1');
    await open(t);
    await rings(t, 'p1');
    old('p1');
    await passSeconds(t, 20);
    await quiet(t);
    expect(noSe, findsNothing);
    expect(bar, findsOneWidget);
    expect(follows(), isEmpty);
    await finish(t);
  });

  testWidgets('C30: uno que Ana atiende cumple 12 h: sale de "AYUDA EN CAMINO", queda en la franja y no dice nada', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    old('p1');
    await passSeconds(t, 21);
    expect(coming, findsNothing);
    expect(noSe, findsNothing);
    expect(find.text('Inicio').hitTestable(), findsOneWidget);
    expect(bar, findsOneWidget);
    expect(follows(), isEmpty);
    await finish(t);
  });

  testWidgets('C31: "VOY", ya lo tiene otro y las lecturas fallan: se calla, lo dice y se insiste hasta saber quién', (t) async {
    panic('p1');
    await open(t);
    FakeSupabase.answers['rpc/attend_panic'] = (Uri _) {
      taken('p1', 'marco');
      return false;
    };
    answer = (u, _) => throw const SocketException('se cortó');
    asked.clear();
    await tap(t, go);
    expect(noSe, findsOneWidget);
    await passSeconds(t, 60);
    expect(noSe, findsOneWidget);
    expect(follows().length, greaterThanOrEqualTo(2));
    await quiet(t);
    answer = null;
    await passSeconds(t, 41);
    expect(find.textContaining('Ya lo atiende Marco'), findsOneWidget);
    await finish(t);
  });

  testWidgets('C32: "LLEGUÉ" rechazado no anota nada: si lo reabren, le suena con la primera respuesta', (t) async {
    panic('p1');
    await open(t);
    await anaGoes(t);
    await passSeconds(t, 20);
    final late = Completer<Object?>();
    answer = (u, _) => late.future;
    await passSeconds(t, 20); // en camino desde antes de tocar
    arriveSays({'ok': false, 'message': 'Está lejos del sitio.'});
    await tap(t, find.text('LLEGUÉ AL SITIO'));
    await passSeconds(t, 5);
    expect(find.textContaining('Está lejos del sitio.'), findsWidgets);
    expect(coming, findsOneWidget);
    reopened('p1');
    late.complete([{...db['p1']!}]);
    await passSeconds(t, 1);
    await rings(t, 'p1');
    await finish(t);
  });

  testWidgets('C33: "VOY" después de varias fallas de quién dijo "Voy": esa lectura sale de una vez', (t) async {
    int peers() => FakeSupabase.asked.where((x) => x == 'panic_responders').length;
    panic('p1');
    FakeSupabase.failures['panic_responders'] = {'code': '57014', 'message': 'lenta'};
    await open(t);
    await passSeconds(t, 130); // ya va espaciada
    FakeSupabase.failures.clear();
    final had = peers();
    await anaGoes(t);
    expect(peers(), greaterThan(had));
    await finish(t);
  });
}

class _Gps extends GeolocatorPlatform {
  final _at = Position(
      latitude: 14.6, longitude: -90.5, timestamp: DateTime.now(), accuracy: 5, altitude: 0, altitudeAccuracy: 0,
      heading: 0, headingAccuracy: 0, speed: 0, speedAccuracy: 0);
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.always;
  @override
  Future<LocationPermission> requestPermission() async => LocationPermission.always;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => _at;
  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => _at;
}
