import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/alerts/alert_live.dart';
import 'package:saas_dag_app/alerts/case_watch.dart';
import 'package:saas_dag_app/models/profile.dart' show AppRole;
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:saas_dag_app/screens/sites/case_rings.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/util/ritmo.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SignOutScope, Supabase;

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show down, notUpdated;
import 'support/notebook.dart';

/// Un caso abierto en pantalla hace una sola pregunta chica cada 10 segundos y solo se vuelve a cargar si algo cambió
/// (docs/disenos/el-caso-abierto-no-se-pide-solo.md; los números C son los de sus casos). Aquí la conexión en vivo no
/// existe: todo lo que se ve cambiar, cambia por esa pregunta.

const _stamp = 'rpc/alert_case_stamp';
const _photo = '/storage/v1/object/sign/incident_photos/foto.jpg';
const _asked = '/storage/v1/object/sign/photo_reports/c1/s1/t1.jpg';

/// Lo principal de un caso (lo demás son partes).
const _main = ['alerts', 'alert_messages', 'alert_case_events'];

Map<String, dynamic> alerta([Map<String, dynamic> extra = const {}]) => {
      'id': 'a1', 'source': 'panic', 'source_id': 'p1', 'guard_id': null, 'severity': 'red', 'title': 'PÁNICO', 'detail': 'Detalle',
      'created_at': '2026-12-24T10:00:00Z', 'case_state': 'open', 'alert_view_role': 'admin', 'company_id': 'c1', 'site_id': null,
      'case_no': 7, ...extra,
    };

Map<String, dynamic> mensaje(String body, String at, {String kind = 'text'}) => {
      'author_id': 'otra', 'author_name': 'Beto', 'author_role': 'guard', 'kind': kind, 'body': body, 'created_at': at,
    };

/// Ana lleva la alerta: va a verla ('ve') o a cubrir el puesto ('cubre').
Map<String, dynamic> quienVa({required String how, required bool valid, bool mine = false}) => {
      'needs_cover': how == 'cubre', 'wait': true, 'step': 1, 'next': 'monitoreo',
      'who': {'id': 'u1', 'name': 'Ana', 'how': how, 'until': '2026-12-24T10:30:00Z', 'valid': valid, 'mine': mine},
    };

int veces(String path) => FakeSupabase.asked.where((p) => p == path).length;
int cargas() => FakeSupabase.asked.where(_main.contains).length;

/// Deja pasar [seconds] segundos en la pantalla, contestando lo que se vaya pidiendo.
Future<void> pasan(WidgetTester t, int seconds) async {
  for (var i = 0; i < seconds * 2; i++) {
    await t.pump(const Duration(milliseconds: 500));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 1)));
  }
  await t.pump();
}

Future<void> conSesion(WidgetTester t) async {
  await t.runAsync(FakeSupabase.signIn);
  addTearDown(() => t.runAsync(() => Supabase.instance.client.auth.signOut(scope: SignOutScope.local)));
}

Future<void> abrir(WidgetTester t, Widget w, {bool page = true}) async {
  t.view.physicalSize = const Size(700, 4000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: page ? w : Scaffold(body: SingleChildScrollView(child: w))));
  await pasan(t, 3);
}

/// Contesta cuando la prueba quiera y cuenta cuántas hay a la vez.
class Lenta {
  Lenta(this.answer, this.wait);
  final Object? answer;
  final Duration wait;
  final Map<String, int> _now = {};
  int most = 0;
  Object? call(Uri u) async {
    final k = '${u.queryParameters['select']}';
    _now[k] = (_now[k] ?? 0) + 1;
    if (_now[k]! > most) most = _now[k]!;
    await Future<void>.delayed(wait);
    _now[k] = _now[k]! - 1;
    return answer;
  }
}

Never _sinInternet(Uri _) => throw http.ClientException('sin internet');

void main() {
  setUpAll(FakeSupabase.start);
  setUp(() {
    FakeSupabase.answers
      ..clear()
      ..addAll({
        _stamp: 'h1',
        'alerts': [alerta()],
        'panic_events': [{'sender_id': 'otra'}],
        'rpc/alert_unread': [],
      });
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    addTearDown(() {
      FakeSupabase.failures.clear();
      CaseView.now = DateTime.now;
    });
  });

  testWidgets('C3: con dos expedientes y la conversación montados hay una sola pregunta cada 10 s, y sin cambios nada se vuelve a pedir', (t) async {
    await abrir(t, const Column(children: [CasePanel(alertId: 'a1'), AlertChat(alertId: 'a1'), CasePanel(alertId: 'a1')]), page: false);
    await pasan(t, 10);
    FakeSupabase.asked.clear();
    await pasan(t, 50);
    expect(veces(_stamp), inInclusiveRange(4, 6));
    expect(FakeSupabase.asked.where((p) => p != _stamp && p != 'rpc/alert_unread'), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C8: la conexión en vivo no avisa y el guarda escribe: se ve en 12 s', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_messages': [mensaje('Estoy herido', '2026-12-24T10:01:00Z')]});
    await pasan(t, 12);
    expect(find.text('Estoy herido'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C9: lo que entró durante el corte aparece apenas vuelve la conexión, sin esperar la vuelta', (t) async {
    FakeSupabase.answers[_stamp] = _sinInternet;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await pasan(t, 8);
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_messages': [mensaje('Entró en el corte', '2026-12-24T10:01:00Z')]});
    AlertLive.instance.tick.value++; // la conexión en vivo volvió
    await pasan(t, 2);
    expect(find.text('Entró en el corte'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C10: cinco minutos sin internet se dicen, y al volver se pone al día solo', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(find.textContaining(notUpdated), findsNothing);
    final buenos = Map.of(FakeSupabase.answers);
    for (final k in buenos.keys) {
      FakeSupabase.answers[k] = _sinInternet;
    }
    await pasan(t, 300);
    expect(find.textContaining(notUpdated), findsWidgets);
    expect(find.textContaining(RegExp(r'\d{1,2}:\d\d')), findsWidgets, reason: 'la hora del último dato');
    expect(find.text('Detalle'), findsOneWidget, reason: 'lo último que se vio se queda');
    FakeSupabase.answers.addAll({...buenos, _stamp: 'h2', 'alert_messages': [mensaje('Ya volvió', '2026-12-24T10:06:00Z')]});
    await pasan(t, 12);
    expect(find.text('Ya volvió'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C11: con la base a 20 s, una carga por pieza y hasta dos preguntas a la vez', (t) async {
    final alertas = Lenta([alerta()], const Duration(seconds: 20));
    var n = 0;
    final huella = Lenta(null, const Duration(seconds: 20));
    FakeSupabase.answers['alerts'] = alertas.call;
    FakeSupabase.answers[_stamp] = (Uri u) async {
      final mine = ++n;
      await (huella.call(u) as Future);
      return 'h$mine'; // y además cambia siempre: el peor caso
    };
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await pasan(t, 180);
    expect(huella.most, 2);
    expect(alertas.most, 1);
    expect(find.text('Detalle'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C11: vale la pregunta que salió más tarde: una vieja que contesta después no recarga ni dice que falló', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    for (final tarde in <void Function(Completer<Object?>)>[
      (vieja) => vieja.complete('h1'),
      (vieja) => vieja.completeError(http.ClientException('sin internet')),
    ]) {
      final vieja = Completer<Object?>();
      var n = 0;
      FakeSupabase.answers[_stamp] = (Uri _) => ++n == 1 ? vieja.future : 'h2';
      for (var i = 0; i < 25 && n < 2; i++) {
        await pasan(t, 1); // una vuelta sale y se queda colgada; la siguiente contesta
      }
      expect(n, 2);
      await pasan(t, 2);
      FakeSupabase.asked.clear();
      tarde(vieja);
      await pasan(t, 2);
      expect(cargas(), 0);
      expect(find.textContaining(notUpdated), findsNothing);
    }
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C12: la huella cambió y la recarga falló: la vuelta siguiente la repite', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_messages': [mensaje('A la segunda', '2026-12-24T10:01:00Z')]});
    FakeSupabase.failures['alert_messages'] = down;
    await pasan(t, 11);
    expect(find.textContaining(notUpdated), findsWidgets);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.text('A la segunda'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C13: el enlace de la foto no contesta nunca: se ve lo demás, se dice y el expediente sigue vivo', (t) async {
    FakeSupabase.answers['alerts'] = [alerta({'photo_path': 'foto.jpg'})];
    FakeSupabase.answers[_photo] = (Uri _) => Completer<Object?>().future;
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    expect(find.text('Detalle'), findsOneWidget);
    expect(find.text('Foto adjunta: cargando…'), findsOneWidget);
    await pasan(t, 10);
    expect(find.text('Foto adjunta: no se pudo cargar. Se vuelve a intentar solo.'), findsOneWidget);
    FakeSupabase.answers.addAll({
      _stamp: 'h2',
      'alerts': [alerta({'photo_path': 'foto.jpg', 'case_state': 'closed', 'case_outcome': 'resolved', 'closed_role': 'admin'})],
    });
    await pasan(t, 12);
    expect(find.textContaining('· Cerrado'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C14 y C15 en la tarjeta del sitio: a los 90 s lo dice, y lo que conteste después no pinta encima', (t) async {
    Map<String, dynamic> fila(String title) => alerta({'title': title, 'site_id': 's1', 'source': 'sitio', 'severity': 'orange'});
    Ritmo.time = t.binding.clock.now;
    addTearDown(() => Ritmo.time = DateTime.now);
    FakeSupabase.answers['alerts'] = [fila('Primera')];
    await abrir(t, const SiteAlertsCard(siteId: 's1'), page: false);
    expect(find.textContaining('Primera'), findsWidgets);
    await pasan(t, 8); // entre dos recargas por avisos pasan 8 s
    final colgadas = <Completer<Object?>>[];
    FakeSupabase.answers['alerts'] = (Uri _) => (colgadas..add(Completer())).last.future;
    AlertLive.instance.tick.value++;
    await pasan(t, 5);
    AlertLive.instance.tick.value++; // otro aviso mientras la primera sigue colgada: sale otra carga cuando esa suelte el turno
    await pasan(t, 83);
    expect(colgadas, hasLength(1));
    expect(find.textContaining(notUpdated), findsNothing);
    await pasan(t, 3);
    expect(colgadas, hasLength(2));
    expect(find.textContaining(notUpdated), findsWidgets);
    colgadas.last.complete([fila('Nueva')]);
    await pasan(t, 2);
    expect(find.textContaining('Nueva'), findsWidgets);
    expect(find.textContaining(notUpdated), findsNothing);
    colgadas.first.complete([fila('Vieja')]);
    await pasan(t, 2);
    expect(find.textContaining('Vieja'), findsNothing);
    expect(find.textContaining('Nueva'), findsWidgets);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: respondo sin conexión en vivo: la conversación, el expediente y la lista se ponen al día ya', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await pasan(t, 3);
    FakeSupabase.answers['alert_messages'] = [mensaje('Voy para allá', '2026-12-24T10:01:00Z')];
    FakeSupabase.asked.clear();
    final antes = AlertLive.instance.tick.value;
    await t.enterText(find.byType(TextField), 'Voy para allá');
    await t.tap(find.byTooltip('Enviar'));
    await pasan(t, 1);
    expect(veces('rpc/alert_respond'), 1);
    expect(find.text('Voy para allá'), findsOneWidget);
    expect(veces('alerts'), 2, reason: 'la conversación y el expediente, una vez cada uno');
    expect(AlertLive.instance.tick.value, greaterThan(antes), reason: 'la lista');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C18: el servidor rechaza lo que hice: dice por qué y no se recarga nada', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    FakeSupabase.failures['rpc/alert_respond'] = {'code': 'P0001', 'message': 'Este caso ya está cerrado'};
    FakeSupabase.asked.clear();
    await t.enterText(find.byType(TextField), 'Hola');
    await t.tap(find.byTooltip('Enviar'));
    await pasan(t, 2);
    expect(find.textContaining('Este caso ya está cerrado'), findsOneWidget);
    expect(cargas(), 0);
    expect(find.text('Hola'), findsOneWidget, reason: 'lo escrito no se pierde');
    await FakeSupabase.closeScreen(t);
  });

  Map<String, dynamic> pedido([Map<String, dynamic> extra = const {}]) => alerta(
      {'source': 'photo', 'source_id': 't1', 'guard_id': 'g1', 'title': 'Pedido de foto', 'site_id': 's1', ...extra});

  testWidgets('C19: "leído" falla al ver la foto pedida: se repite y el caso se cierra', (t) async {
    var leido = false;
    FakeSupabase.answers.addAll({
      'alerts': (Uri _) => [pedido(leido ? {'case_state': 'closed', 'case_outcome': 'resolved', 'closed_role': 'system'} : const {})],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': null}],
      _asked: {'signedURL': '/object/sign/x'},
      'rpc/alert_mark_seen': (Uri _) {
        leido = true;
        return null;
      },
    });
    FakeSupabase.failures['rpc/alert_mark_seen'] = down;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(veces('rpc/alert_mark_seen'), 1);
    expect(find.textContaining('Este caso se cerró solo'), findsNothing);
    FakeSupabase.failures.clear();
    await pasan(t, 12);
    expect(veces('rpc/alert_mark_seen'), 2);
    expect(find.textContaining('Este caso se cerró solo'), findsOneWidget);
    await pasan(t, 30);
    expect(veces('rpc/alert_mark_seen'), 2, reason: 'ya quedó leído');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C20: marcar "leído" sin nada nuevo no recarga a nadie', (t) async {
    AlertLive.instance.start();
    addTearDown(AlertLive.instance.stop);
    final leido = Completer<Object?>();
    FakeSupabase.answers['rpc/alert_mark_seen'] = (Uri _) => leido.future;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await pasan(t, 2);
    expect(veces('rpc/alert_mark_seen'), 1);
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    leido.complete(null);
    await pasan(t, 3);
    expect(veces('rpc/alert_unread'), 1, reason: 'se vuelve a contar lo que falta por leer');
    expect(AlertLive.instance.tick.value, antes);
    expect(cargas(), 0);
    AlertLive.instance.stop();
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C21: con un diálogo encima, lo de atrás sigue al día', (t) async {
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    unawaited(showDialog<void>(context: t.element(find.byType(AlertChatPage)), builder: (_) => const AlertDialog(title: Text('Cerrar el caso'))));
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_messages': [mensaje('Detrás del diálogo', '2026-12-24T10:01:00Z')]});
    await pasan(t, 12);
    expect(find.text('Cerrar el caso'), findsOneWidget);
    expect(find.text('Detrás del diálogo'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C22: más de una hora abierto: el enlace de la foto se renueva antes de vencer', (t) async {
    var n = 0;
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'photo_path': 'foto.jpg'})],
      _photo: (Uri _) => {'signedURL': '/object/sign/v${++n}'},
    });
    final inicio = DateTime.now();
    CaseView.now = () => inicio;
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    CaseView.now = () => inicio.add(const Duration(minutes: 49));
    await pasan(t, 11);
    expect(n, 1);
    CaseView.now = () => inicio.add(const Duration(minutes: 51));
    await pasan(t, 30);
    expect(n, 2);
    String url() => (t.widget<Image>(find.byType(Image)).image as NetworkImage).url;
    expect(url(), contains('v2'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C22: también se renueva el enlace de la foto que se le pidió al guarda', (t) async {
    var n = 0;
    FakeSupabase.answers.addAll({
      'alerts': [pedido()],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': null}],
      _asked: (Uri _) => {'signedURL': '/object/sign/v${++n}'},
    });
    final inicio = DateTime.now();
    CaseView.now = () => inicio;
    await abrir(t, const AlertChat(alertId: 'a1'), page: false);
    CaseView.now = () => inicio.add(const Duration(minutes: 49));
    await pasan(t, 11);
    expect(n, 1);
    CaseView.now = () => inicio.add(const Duration(minutes: 51));
    await pasan(t, 30);
    expect(n, 2);
    expect((t.widget<Image>(find.byType(Image)).image as NetworkImage).url, contains('v2'));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C23: oculta o en pausa no pregunta, al volver pregunta de una vez, y sin el foco sigue al día', (t) async {
    void pasa(AppLifecycleState s) => t.binding.handleAppLifecycleStateChanged(s);
    addTearDown(() => pasa(AppLifecycleState.resumed));
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    pasa(AppLifecycleState.inactive);
    FakeSupabase.asked.clear();
    await pasan(t, 31);
    expect(veces(_stamp), greaterThanOrEqualTo(3), reason: 'a la vista sin el foco');
    // La web avisa `hidden` y se queda ahí; el teléfono sigue hasta `paused`. Cada una se prueba sola.
    for (final s in [AppLifecycleState.hidden, AppLifecycleState.paused]) {
      pasa(s);
      await pasan(t, 1);
      FakeSupabase.asked.clear();
      await pasan(t, 60);
      expect(veces(_stamp), 0, reason: '$s');
    }
    pasa(AppLifecycleState.hidden);
    pasa(AppLifecycleState.inactive);
    pasa(AppLifecycleState.resumed);
    await pasan(t, 1);
    expect(veces(_stamp), greaterThanOrEqualTo(1));
    await FakeSupabase.closeScreen(t);
  });

  test('C27: todo lo que piden el expediente y la conversación lo mira la huella, o se dice aquí por qué no', () {
    // Lo que la huella no mira, y por qué. Un dato nuevo entra en `alert_case_stamp` o en esta lista con su motivo.
    const sinHuella = {
      'alert_staff_reads': 'hasta dónde había leído yo al abrir: se pide una vez',
      'photo_tasks': 'la ruta de la foto pedida: se repite sola hasta que llega',
      'incident_photos': 'depósito: la foto no cambia, solo se renueva su enlace',
      'photo_reports': 'depósito: la foto no cambia, solo se renueva su enlace',
      'alert_guard_name': 'el nombre del guarda de la alerta no cambia con el caso abierto',
      'alert_guard_location': 'última ubicación: cambia con cada latido y se pide al abrir',
      'sender_id': 'quién envió el SOS no cambia',
      // Lo que la persona hace: al aceptarlo el servidor, se recarga todo.
      'alert_mark_seen': 'acción',
      'alert_respond': 'acción',
      'alert_case_open': 'acción',
      'ilegible: .rpc(f': 'acción: por ahí salen cerrar, pasar, reabrir, cambiar el resultado y la consecuencia',
      'help_arrived_by': 'se escribe junto con attend_state = en_sitio, que la huella sí mira',
      'help_arrived_name': 'igual que help_arrived_by',
    };
    final sql = _ultimaDefinicion('alert_case_stamp');
    final faltan = <String>{};
    final sobran = {...sinHuella.keys};
    for (final f in ['alert_chat', 'case_panel']) {
      final code = File('lib/screens/sites/$f.dart').readAsStringSync();
      final asks = [
        for (final m in RegExp(r"\.\s*(?:from|rpc)\(\s*'(\w+)'").allMatches(code)) m[1]!,
        // Lo que se pide sin su nombre delante (`.rpc(x`) no se puede leer, y eso ya es una falla. `Map<…>.from(x)` no pide nada.
        for (final m in RegExp(r"(?<!>)\.\s*(?:from|rpc)\(\s*[^'\s)]").allMatches(code)) 'ilegible: ${m[0]}',
        // Columnas que la base calcula y no son de la fila (to_jsonb(a) no las trae).
        for (final m in RegExp(r"\balert_(?:card|view_role|admin_only|own_panic)\b").allMatches(code)) m[0]!,
        // Del pánico la huella mira solo unas columnas.
        for (final m in RegExp(r"from\('panic_events'\)\s*\.select\('([^']*)'").allMatches(code)) ...m[1]!.split(RegExp(r',\s*')),
      ];
      expect(asks, isNotEmpty);
      sobran.removeAll(asks);
      faltan.addAll(asks.where((x) => !RegExp('\\b${RegExp.escape(x)}\\b').hasMatch(sql) && !sinHuella.containsKey(x)));
    }
    // "¿Qué pasó con el teléfono?" se pide en su propio archivo.
    for (final m in RegExp(r"\.\s*(?:from|rpc)\(\s*'(\w+)'").allMatches(File('lib/alerts/alert_return.dart').readAsStringSync())) {
      if (!RegExp('\\b${m[1]}\\b').hasMatch(sql)) faltan.add(m[1]!);
    }
    expect(faltan, isEmpty);
    expect(sobran, isEmpty, reason: 'quite la excepción: ya nadie lo pide');
  });

  const aviso = [
    {'ring': 1, 'at': '2026-12-24T10:00:05Z', 'role': 'supervisor', 'name': 'Sahir', 'state': 'ok', 'phone': true},
  ];

  testWidgets('C28: falla solo "A quién se avisó": en la vuelta siguiente se pide solo eso y aparece', (t) async {
    FakeSupabase.answers['rpc/alert_rings'] = aviso;
    FakeSupabase.failures['rpc/alert_rings'] = down;
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    expect(find.textContaining('$notUpdated: a quién se avisó'), findsOneWidget);
    FakeSupabase.failures.clear();
    FakeSupabase.asked.clear();
    await pasan(t, 11);
    expect(veces('rpc/alert_rings'), 1);
    expect(FakeSupabase.asked.toSet().difference({'rpc/alert_rings', _stamp, 'rpc/alert_unread'}), isEmpty);
    expect(find.textContaining(notUpdated), findsNothing);
    expect(t.widget<CaseRings>(find.byType(CaseRings)).rings, hasLength(1));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('Condición de la revisión: lo pedido con la huella 1 no da por contestada la parte en la huella 2', (t) async {
    final primera = Completer<Object?>();
    var n = 0;
    FakeSupabase.answers['rpc/alert_rings'] = (Uri _) => ++n == 1 ? primera.future : [...aviso, ...aviso];
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    expect(n, 1);
    FakeSupabase.answers[_stamp] = 'h2'; // el aviso cambió mientras la primera pregunta venía en camino
    await pasan(t, 12);
    expect(n, 1, reason: 'no se suma otra mientras la primera no conteste');
    primera.complete(aviso); // contesta lo viejo
    await pasan(t, 1);
    expect(n, 2, reason: 'se pide otra vez');
    expect(t.widget<CaseRings>(find.byType(CaseRings)).rings, hasLength(2));
    await pasan(t, 30);
    expect(n, 2, reason: 'y con la huella 2 contestada, no más');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C29: falla quién envió el SOS: se repite solo y "Entendido" aparece sin tocar nada', (t) async {
    FakeSupabase.failures['panic_events'] = down;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(find.textContaining('quién envió este SOS'), findsOneWidget);
    expect(find.text('Entendido'), findsNothing);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.text('Entendido'), findsOneWidget);
    expect(find.textContaining('quién envió este SOS'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C30: falla la foto pedida: aparece sola cuando el depósito contesta', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [pedido()],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': null}],
      _asked: {'signedURL': '/object/sign/x'},
    });
    FakeSupabase.failures[_asked] = {'statusCode': '503', 'error': 'x', 'message': 'x'};
    await abrir(t, const AlertChat(alertId: 'a1'), page: false);
    expect(find.text('No se pudo cargar la foto. Se vuelve a intentar solo.'), findsOneWidget);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.text('Toque la foto para verla grande'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C30: el guarda dice que mandó la foto y todavía no sube: se dice, y aparece sola cuando llega', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [pedido()],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': null, 'photo_deleted_at': null}],
      _asked: {'signedURL': '/object/sign/x'},
    });
    await abrir(t, const AlertChat(alertId: 'a1'), page: false);
    await pasan(t, 20);
    expect(find.text('La foto todavía no llega al servidor.'), findsOneWidget);
    FakeSupabase.answers['photo_tasks'] = [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': null}];
    await pasan(t, 11);
    expect(find.text('Toque la foto para verla grande'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C31: la foto ya se borró, o una parte no le toca a esta persona: no se pide más', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [pedido()],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': '2026-12-24T11:00:00Z'}],
    });
    FakeSupabase.failures['rpc/alert_rings'] = {'code': '42501', 'message': 'permission denied'};
    await abrir(t, const Column(children: [AlertChat(alertId: 'a1'), CasePanel(alertId: 'a1')]), page: false);
    await pasan(t, 11);
    expect(find.text('La foto ya se borró por el tiempo de guardado.'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    FakeSupabase.asked.clear();
    await pasan(t, 30);
    expect(veces('photo_tasks'), 0);
    expect(veces('rpc/alert_rings'), 0);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C32: una parte falla 10 minutos: una sola pregunta de esa parte cada 10 s y ninguna de las demás', (t) async {
    FakeSupabase.failures['rpc/alert_rings'] = down;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await pasan(t, 10);
    FakeSupabase.asked.clear();
    await pasan(t, 600);
    expect(veces('rpc/alert_rings'), inInclusiveRange(59, 61));
    expect(FakeSupabase.asked.toSet().difference({'rpc/alert_rings', _stamp, 'rpc/alert_unread'}), isEmpty);
    await FakeSupabase.closeScreen(t);
  });

  // ─── Las reglas del vigilante, una por una, sin pantalla de por medio ───

  /// Abre una pieza de mentira que mira el caso `a1`.
  Future<CaseView> mirar(WidgetTester t, Future<Paint> Function() load, {List<CasePart> parts = const []}) async {
    final v = CaseView('a1', load: load, parts: parts, setState: (paint) => paint());
    v.open();
    addTearDown(v.close);
    await pasan(t, 1);
    return v;
  }

  testWidgets('huella igual: lo que se ve vale a esta hora, y se quita el aviso de fallo sin volver a cargar', (t) async {
    var n = 0;
    final parte = CasePart(stamped: true, about: () => 'x', ask: () async => PartAnswer(() {}));
    final v = await mirar(t, () async {
      n++;
      return () {};
    }, parts: [parte]);
    await pasan(t, 2);
    final (antes, deLaParte, cargadas) = (v.state.at!, parte.state.at!, n);
    await pasan(t, 10);
    expect(v.state.at!.isAfter(antes), isTrue);
    expect(parte.state.at!.isAfter(deLaParte), isTrue);
    FakeSupabase.answers[_stamp] = _sinInternet;
    await pasan(t, 10);
    expect(v.state.failed, isTrue);
    FakeSupabase.answers[_stamp] = 'h1';
    await pasan(t, 10);
    expect(v.state.failed, isFalse);
    expect(n, cargadas);
    v.close();
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C14 y C15 en una pieza del caso: a los 90 s falla, y la carga vieja ya no pinta ni dice que falló', (t) async {
    for (final tarde in <void Function(Completer<Paint>, Paint)>[
      (vieja, pinta) => vieja.complete(pinta),
      (vieja, _) => vieja.completeError(http.ClientException('sin internet')),
    ]) {
      final cargas = <Completer<Paint>>[];
      final visto = <String>[];
      final v = await mirar(t, () => (cargas..add(Completer())).last.future);
      await pasan(t, 87);
      expect((cargas.length, v.state.failed), (1, false));
      await pasan(t, 4);
      expect((cargas.length, v.state.failed), (2, true));
      cargas.last.complete(() => visto.add('nueva'));
      await pasan(t, 1);
      tarde(cargas.first, () => visto.add('vieja'));
      await pasan(t, 1);
      expect(visto, ['nueva']);
      expect(v.state.failed, isFalse);
      v.close();
      await FakeSupabase.closeScreen(t);
    }
  });

  testWidgets('lo que hice se vuelve a cargar aunque la huella no cambie, y si esa carga falla se repite', (t) async {
    var n = 0, cae = false;
    final v = await mirar(t, () async {
      n++;
      if (cae) throw http.ClientException('sin internet');
      return () {};
    });
    await pasan(t, 2);
    final antes = n;
    cae = true;
    unawaited(CaseView.acted('a1'));
    await pasan(t, 1);
    expect(n, greaterThan(antes));
    expect(v.state.failed, isTrue);
    final fallidas = n;
    cae = false;
    await pasan(t, 10);
    expect((n, v.state.failed), (fallidas + 1, false));
    await pasan(t, 20);
    expect(n, fallidas + 1);
    v.close();
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('"Reintentar" pide ya la parte que falló, y si una venía en camino sale otra al terminar', (t) async {
    var n = 0;
    var contesta = () => Future<PartAnswer>.error(http.ClientException('sin internet'));
    final parte = CasePart(about: () => 'x', ask: () {
      n++;
      return contesta();
    });
    final v = await mirar(t, () async => () {}, parts: [parte]);
    expect((n, parte.state.failed), (1, true));
    unawaited(v.retry([parte]));
    await pasan(t, 1);
    expect(n, 2, reason: '"Reintentar" de esa parte');
    unawaited(v.reload());
    await pasan(t, 1);
    expect(n, 3, reason: '"Reintentar" de toda la pieza');
    final enCamino = Completer<PartAnswer>();
    contesta = () => enCamino.future;
    unawaited(v.retry([parte]));
    await pasan(t, 1);
    unawaited(v.retry([parte]));
    await pasan(t, 1);
    expect(n, 4);
    contesta = () async => PartAnswer(() {});
    enCamino.completeError(http.ClientException('sin internet'));
    await pasan(t, 1);
    expect((n, parte.state.failed), (5, false));
    v.close();
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('un aviso que llega con las dos preguntas colgadas no se pierde: se pregunta apenas contesta una', (t) async {
    final colgadas = <Completer<Object?>>[];
    FakeSupabase.answers[_stamp] = (Uri _) => (colgadas..add(Completer())).last.future;
    final v = await mirar(t, () async => () {});
    await pasan(t, 11);
    expect(colgadas, hasLength(2));
    AlertLive.instance.tick.value++;
    await pasan(t, 1);
    expect(colgadas, hasLength(2));
    colgadas.last.complete('h1');
    await pasan(t, 1);
    expect(colgadas, hasLength(3));
    for (final c in colgadas.where((c) => !c.isCompleted)) {
      c.complete('h1');
    }
    v.close();
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('la lista avisa si cambió lo que falta por leer, al hacer algo, y cada minuto; si no, calla', (t) async {
    final live = AlertLive.instance..start();
    addTearDown(live.stop);
    await pasan(t, 1);
    var antes = live.tick.value;
    await live.refresh();
    expect(live.tick.value, antes);
    FakeSupabase.answers['rpc/alert_unread'] = [{'alert_id': 'a1', 'unread': 1, 'last_at': DateTime.now().toUtc().toIso8601String()}];
    await live.refresh();
    expect(live.tick.value, antes + 1);
    antes = live.tick.value;
    FakeSupabase.asked.clear();
    live.acted();
    expect(live.tick.value, antes + 1, reason: 'lo que hizo la persona, sin esperar');
    await pasan(t, 1);
    expect(veces('rpc/alert_unread'), 1, reason: 'y se vuelve a contar lo que falta por leer');
    antes = live.tick.value;
    await pasan(t, 61);
    expect(live.tick.value, antes + 1, reason: 'una vez por minuto');
    live.stop();
    await FakeSupabase.closeScreen(t);
  });

  // ─── Lo que pide cada pantalla ───

  testWidgets('una huella nueva vuelve a pedir la cuenta de SMS, la consecuencia y "¿Qué pasó?"', (t) async {
    FakeSupabase.answers['alerts'] = [alerta({'case_state': 'closed', 'case_outcome': 'fault', 'closed_role': 'admin'})];
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    FakeSupabase.asked.clear();
    FakeSupabase.answers[_stamp] = 'h2';
    await pasan(t, 11);
    expect((veces('panic_events'), veces('case_consequences'), veces('case_consequence_events')), (1, 1, 1));
    await FakeSupabase.closeScreen(t);
    FakeSupabase.answers['alerts'] = [alerta({'source': 'presence'})];
    await abrir(t, const CasePanel(key: ValueKey(2), alertId: 'a1'), page: false);
    FakeSupabase.asked.clear();
    FakeSupabase.answers[_stamp] = 'h3';
    await pasan(t, 11);
    expect(veces('rpc/alert_return_info'), 1);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('alerta de presencia: el expediente espera a saber "¿Qué pasó?" antes de ofrecer botones', (t) async {
    final paso = Completer<Object?>();
    FakeSupabase.answers.addAll({'alerts': [alerta({'source': 'presence'})], 'rpc/alert_return_info': (Uri _) => paso.future});
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    expect(find.text('Detalle'), findsNothing);
    paso.complete(null);
    await pasan(t, 1);
    expect(find.text('Detalle'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('el expediente dice qué parte falló: el detalle del aviso, la consecuencia o todo', (t) async {
    FakeSupabase.answers['alerts'] = [alerta({'case_state': 'closed', 'case_outcome': 'fault', 'closed_role': 'admin', 'guard_id': 'g1', 'alert_card': {'fault': {'decides': true}}})];
    FakeSupabase.failures.addAll({'panic_events': down, 'case_consequences': down});
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    expect(find.textContaining('$notUpdated: detalle del aviso'), findsOneWidget);
    expect(find.textContaining('$notUpdated: consecuencia'), findsOneWidget);
    expect(find.textContaining('Por decidir'), findsNothing);
    expect(find.text('Registrar la consecuencia'), findsNothing);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.textContaining(notUpdated), findsNothing);
    expect(find.text('Registrar la consecuencia'), findsOneWidget);
    FakeSupabase.failures[_stamp] = down;
    await pasan(t, 11);
    expect(find.textContaining('$notUpdated. Lo que ve es de las'), findsOneWidget);
    expect(find.text('Registrar la consecuencia'), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: lo que se hace en el expediente también recarga la conversación y la lista ya', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'case_no': null, 'source': 'relief'})],
      'rpc/alert_case_open': {'case_no': 12, 'already': false, 'message': 'Se abrió el caso #12.'},
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    await t.tap(find.text('Abrir caso (darle número)'));
    await pasan(t, 1);
    expect(veces('rpc/alert_case_open'), 1);
    expect(veces('alerts'), 2);
    expect(AlertLive.instance.tick.value, greaterThan(antes));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: "Llegué al sitio" recarga la conversación, el expediente y la lista ya', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'source': 'other', 'site_id': 's1', 'attend_state': 'en_camino', 'alert_card': quienVa(how: 've', valid: true)})],
      'rpc/alert_arrive': {'ok': true},
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    await t.tap(find.text('Llegué al sitio'));
    await pasan(t, 1);
    expect(veces('rpc/alert_arrive'), 1);
    expect(veces('alerts'), 2, reason: 'la conversación y el expediente, una vez cada uno');
    expect(AlertLive.instance.tick.value, greaterThan(antes), reason: 'la lista');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: "Esperar a…" recarga la conversación, el expediente y la lista ya', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'source': 'relief', 'site_id': 's1', 'attend_state': 'tarde', 'cover_shift': 't1', 'alert_card': quienVa(how: 'cubre', valid: false)})],
      'rpc/cover_arrival_minutes': 120,
      'rpc/shift_cover': null,
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await t.tap(find.text('Esperar a Ana'));
    await pasan(t, 1);
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(ChoiceChip)).first);
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'Ya viene cerca');
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    await t.tap(find.widgetWithText(FilledButton, 'Esperar'));
    await pasan(t, 1);
    expect(veces('rpc/shift_cover'), 1);
    expect(veces('alerts'), 2, reason: 'la conversación y el expediente, una vez cada uno');
    expect(AlertLive.instance.tick.value, greaterThan(antes), reason: 'la lista');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: "Llegué al sitio" de quien cubre recarga la conversación, el expediente y la lista ya', (t) async {
    await conSesion(t);
    await t.runAsync(() => openApp(AppRole.supervisor));
    final got = serverDoor((_) => const {'answer': 'aplicada', 'result': {'ok': true}});
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'source': 'relief', 'site_id': 's1', 'attend_state': 'en_camino', 'cover_shift': 't1', 'alert_card': quienVa(how: 'cubre', valid: true, mine: true)})],
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    await t.tap(find.text('Llegué al sitio'));
    await pasan(t, 1);
    expect([for (final n in got) n['p_kind']], ['cover_arrive']);
    expect(veces('alerts'), 2, reason: 'la conversación y el expediente, una vez cada uno');
    expect(AlertLive.instance.tick.value, greaterThan(antes), reason: 'la lista');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C17: "Voy a cubrir" recarga la conversación, el expediente y la lista ya', (t) async {
    await conSesion(t);
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'source': 'relief', 'site_id': 's1', 'post_id': 'p1', 'alert_view_role': 'supervisor', 'alert_card': const {'needs_cover': true}})],
      'profiles': [{'company_id': 'c1'}],
      'rpc/site_cover_options': {'sender': 'manager', 'posts': [{'id': 'p1', 'name': 'Garita'}], 'shifts': <Object>[]},
      'rpc/site_cover_candidates': <Object>[],
      'rpc/cover_arrival_minutes': 45,
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    await t.tap(find.text('Voy a cubrir'));
    await pasan(t, 1);
    await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'No llegó el relevo');
    final antes = AlertLive.instance.tick.value;
    FakeSupabase.asked.clear();
    await t.tap(find.text('Guardar'));
    await pasan(t, 1);
    expect(veces('rpc/site_cover_open'), 1);
    expect(veces('alerts'), 2, reason: 'la conversación y el expediente, una vez cada uno');
    expect(AlertLive.instance.tick.value, greaterThan(antes), reason: 'la lista');
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('llega un mensaje y el caso cambia de estado: la conversación baja hasta el mensaje, y arriba está lo nuevo', (t) async {
    Map<String, dynamic> caso(String state, String attend, Map<String, dynamic> card) => alerta({
          'source': 'late_start', 'guard_id': 'g1', 'site_id': 's1', 'case_state': state, 'escalated_auto': true, 'attend_state': attend,
          'attend_name': 'Ana', 'alert_view_role': 'supervisor', 'alert_card': card,
        });
    final viejos = [for (var i = 0; i < 3; i++) mensaje('Mensaje $i', '2026-12-24T10:0$i:00Z')];
    FakeSupabase.answers.addAll({
      'alerts': [caso('open', 'tarde', quienVa(how: 'cubre', valid: false))],
      'alert_messages': viejos.reversed.toList(),
    });
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    t.view.physicalSize = const Size(1100, 900);
    await pasan(t, 1);
    FakeSupabase.answers.addAll({
      _stamp: 'h2',
      'alerts': [caso('escalated', 'cumplido', const {'needs_cover': true, 'step': 3})],
      'alert_messages': [mensaje('Ana llegó al sitio', '2026-12-24T10:05:00Z'), mensaje('Puesto cubierto', '2026-12-24T10:04:00Z'), ...viejos.reversed],
    });
    await pasan(t, 12);
    expect(find.text('Ana llegó al sitio').hitTestable(), findsOneWidget, reason: 'lo último que se escribió queda a la vista');
    await t.drag(find.byType(ListView).first, const Offset(0, 3000));
    await pasan(t, 1);
    expect(find.text('Cubierto: Ana ya está en el puesto.').hitTestable(), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('si el caso cambia de estado, lo abierto con "Resolverla sin esperar al guarda" se vuelve a esconder', (t) async {
    const abre = 'Resolverla sin esperar al guarda';
    Map<String, dynamic> caso(String state) => alerta({'source': 'presence', 'guard_id': 'g1', 'case_state': state});
    FakeSupabase.answers.addAll({
      'alerts': [caso('open')],
      'rpc/alert_return_info': {
        'kind': 'sin_senales', 'from': '2026-12-24T10:00:00Z', 'to': '2026-12-24T10:19:00Z', 'minutes': 19, 'span': 'sin señal',
        'hold': true, 'state': 'preguntando', 'by_hand': false,
      },
    });
    await abrir(t, const CasePanel(alertId: 'a1'), page: false);
    await t.tap(find.text(abre));
    await pasan(t, 1);
    expect(find.text(abre), findsNothing);
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_case_events': []});
    await pasan(t, 11);
    expect(find.text(abre), findsNothing, reason: 'cambió otra cosa: lo abierto sigue abierto');
    FakeSupabase.answers.addAll({_stamp: 'h3', 'alerts': [caso('escalated')]});
    await pasan(t, 11);
    FakeSupabase.answers.addAll({_stamp: 'h4', 'alerts': [caso('open')]});
    await pasan(t, 11);
    expect(find.text(abre), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('teléfono y ubicación del guarda: si fallan se dice, y aparecen solos', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [alerta({'source': 'relief', 'guard_id': 'g1'})],
      'rpc/alert_guard_location': [{'phone': '55550000', 'guard_name': 'Beto'}],
    });
    FakeSupabase.failures['rpc/alert_guard_location'] = down;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(find.textContaining('$notUpdated: teléfono y ubicación del guarda'), findsOneWidget);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.text('Llamar al guarda · Beto'), findsOneWidget);
    expect(find.textContaining(notUpdated), findsNothing);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('si la conversación nunca cargó, no se ofrece escribir ni cubrir', (t) async {
    FakeSupabase.failures['alerts'] = down;
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(find.textContaining(notUpdated), findsWidgets);
    expect(find.byType(TextField), findsNothing);
    FakeSupabase.failures.clear();
    await pasan(t, 11);
    expect(find.byType(TextField), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C13: el enlace de la foto pedida al guarda no contesta nunca: a los 10 s se dice', (t) async {
    FakeSupabase.answers.addAll({
      'alerts': [pedido()],
      'alert_messages': [mensaje('Foto enviada', '2026-12-24T10:01:00Z', kind: 'photo_done')],
      'photo_tasks': [{'photo_path': 'c1/s1/t1.jpg', 'photo_deleted_at': null}],
      _asked: (Uri _) => Completer<Object?>().future,
    });
    await abrir(t, const AlertChat(alertId: 'a1'), page: false);
    await pasan(t, 9);
    expect(find.text('No se pudo cargar la foto. Se vuelve a intentar solo.'), findsOneWidget);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C4: "leído" se marca otra vez con un mensaje de otra persona, y no con uno mío', (t) async {
    await conSesion(t);
    final uno = mensaje('Hola', '2026-12-24T10:01:00Z');
    final mio = {...mensaje('Voy', '2026-12-24T10:02:00Z'), 'author_id': FakeSupabase.uid};
    final otro = mensaje('Gracias', '2026-12-24T10:03:00Z');
    FakeSupabase.answers['alert_messages'] = [uno]; // el servidor los da del más nuevo al más viejo
    await abrir(t, const AlertChatPage(alertId: 'a1'));
    expect(veces('rpc/alert_mark_seen'), 1);
    FakeSupabase.answers.addAll({_stamp: 'h2', 'alert_messages': [mio, uno]});
    await pasan(t, 11);
    expect(find.text('Voy'), findsOneWidget);
    expect(veces('rpc/alert_mark_seen'), 1);
    FakeSupabase.answers.addAll({_stamp: 'h3', 'alert_messages': [otro, mio, uno]});
    await pasan(t, 11);
    expect(find.text('Gracias'), findsOneWidget);
    expect(veces('rpc/alert_mark_seen'), 2);
    await FakeSupabase.closeScreen(t);
  });
}

/// La definición vigente de una función: la de la última migración que la define.
String _ultimaDefinicion(String fn) {
  final files = Directory('supabase/migrations').listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
  final def = RegExp('create or replace function public\\.$fn\\([\\s\\S]*?\\\$\\\$([\\s\\S]*?)\\\$\\\$', dotAll: true, caseSensitive: false);
  return [for (final f in files) ...def.allMatches(f.readAsStringSync()).map((m) => m[1]!)].last;
}
