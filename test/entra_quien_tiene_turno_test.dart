import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/guard/guard_ui.dart';
import 'package:saas_dag_app/screens/guard/my_entry.dart';
import 'package:saas_dag_app/util/clock.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/layout_check.dart';
import 'support/load_fail.dart' show person, settle, show, texts;
import 'support/notebook.dart';

/// Entra quien tiene turno (docs/disenos/entra-quien-tiene-turno.md, reglas base 1 y 4), en el teléfono del guarda. Quién puede recibir lo
/// decide el servidor (`supabase/tests/entra_quien_tiene_turno.sql`); aquí, qué lee y cuándo se enciende el botón.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  setUpAll(() async {
    await FakeSupabase.start();
    await freshNotebook();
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
  setUp(() {
    Clock.setFromDb(null);
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
  });

  final t0 = DateTime(2026, 12, 30, 20); // 8:00 PM; su turno es mañana a las 6:00 AM y puede recibir desde las 4:00
  const early = 'Su turno en Garita empieza a las 6:00 AM de mañana. Puede recibir desde las 4:00 AM de mañana. Si lo necesitan antes, llame a su supervisor.';
  Map<String, dynamic> entry({String? post = 'p1', DateTime? from, DateTime? until, bool ok = false, String code = 'early', String? say = early}) => {
        'post_id': post, 'shift_id': 't1', 'cover_event': null, 'ok': ok, 'code': code, 'say': say,
        'from_at': from?.toUtc().toIso8601String(), 'until_at': until?.toUtc().toIso8601String(),
      };
  Map<String, dynamic> site(List<Map<String, dynamic>>? entries, {List? supervisors, List? contacts}) => {
        'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1',
        'posts': [{'id': 'p1', 'name': 'Garita'}, {'id': 'p2', 'name': 'Portón'}],
        if (entries != null) 'entries': entries,
        'supervisors': supervisors ?? [{'id': 'u', 'name': 'Rosa', 'phone': '50000001'}],
        'sms_contacts': contacts ?? [
          {'name': 'Rosa', 'phone': '50000001', 'wave': 1}, {'name': 'Mario', 'phone': '50000002', 'wave': 1}, {'name': 'Ana', 'phone': '50000003', 'wave': 2},
        ],
      };
  final tomorrow = entry(from: DateTime(2026, 12, 31, 4), until: DateTime(2026, 12, 31, 18));
  PostEntry? pick(List<Map<String, dynamic>> e, DateTime now) => PostEntry.pick(PostEntry.listOf(site(e), saidAt: t0)!, now);

  FilledButton main(WidgetTester t) => t.widget<FilledButton>(find.descendant(of: find.byType(GuardMainButton), matching: find.byType(FilledButton)));

  testWidgets('C27 antes de su hora el botón está apagado y dice por qué; a su hora se enciende solo, sin preguntarle a nadie', (t) async {
    var now = DateTime(2026, 12, 31, 3, 59);
    var taps = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: ReceivePost(entries: PostEntry.listOf(site([tomorrow]), saidAt: t0), people: const [], onReceive: () => taps++, onCall: (_) {}, onAgain: () async {}, now: () => now))));
    expect(find.text('Recibir Garita'), findsOneWidget);
    expect(main(t).onPressed, isNull);
    // Lo dijo ayer: "de mañana" ya sería otro día, así que se lee la hora sola.
    expect(find.text('Puede recibir Garita desde las 4:00 AM. Si lo necesitan antes, llame a su supervisor.'), findsOneWidget);
    now = DateTime(2026, 12, 31, 4);
    await t.pump(const Duration(minutes: 1));
    expect(main(t).onPressed, isNotNull);
    expect(find.textContaining('Puede recibir'), findsNothing);
    await t.tap(find.text('Recibir Garita'));
    expect(taps, 1);
    // Y cuando su turno termina se apaga y lo dice.
    now = DateTime(2026, 12, 31, 18);
    await t.pump(const Duration(hours: 14));
    expect(main(t).onPressed, isNull);
    expect(find.text('Su turno en Garita terminó a las 6:00 PM. Por favor llame a su supervisor.'), findsOneWidget);
  });

  test('C27 cuál puesto se le muestra: el que ya puede recibir; si no, el que abre primero', () {
    final now = DateTime(2026, 12, 30, 21);
    final noon = entry(post: 'p2', from: DateTime(2026, 12, 31, 12), until: DateTime(2026, 12, 31, 20));
    final open = entry(post: 'p2', from: DateTime(2026, 12, 30, 20, 30), until: DateTime(2026, 12, 31), ok: true, code: 'ok', say: null);
    final busy = entry(post: 'p2', until: DateTime(2026, 12, 31), code: 'busy', say: 'Eva tiene Portón.');
    expect(pick([noon, tomorrow], now)!.postId, 'p1');
    expect(pick([tomorrow, open], now)!.postId, 'p2');
    expect(pick([busy, tomorrow], now)!.postId, 'p1');
    expect(pick([tomorrow], now)!.whyNot(now), early);
    expect(pick([busy], now)!.whyNot(now), 'Eva tiene Portón.');
    // Otro día se dice como el servidor: "de ayer", "de mañana" o la fecha con dos cifras.
    String over(DateTime at) => pick([entry(from: DateTime(2026, 12, 30, 6), until: DateTime(2026, 12, 30, 18), ok: true, code: 'ok', say: null)], at)!.whyNot(at)!;
    expect(over(DateTime(2026, 12, 31, 5)), startsWith('Su turno en Garita terminó a las 6:00 PM de ayer.'));
    expect(over(DateTime(2027, 1, 2, 5)), startsWith('Su turno en Garita terminó a las 6:00 PM del 30/12.'));
    // El que ya tiene sigue siendo suyo, aunque el reloj del teléfono vaya unos segundos atrás.
    final mine = {...entry(from: now.add(const Duration(seconds: 5)), ok: true, code: 'yours', say: null), 'until_at': 'infinity'};
    expect(pick([tomorrow, mine], now)!.canReceive(now), isTrue);
    expect(PostEntry.listOf(site(null)), isNull);
  });

  testWidgets('C27 se lee completo a 360 y a 1280 px, también con nombres largos', (t) async {
    final s = {...site([{...tomorrow, 'say': 'Ciolyh Alejandra Pichardo Hernández tiene Portón de proveedores y residentes, bodega norte. Usted puede recibir desde la 1:30 PM de mañana.'}]),
      'posts': [{'id': 'p1', 'name': 'Portón de proveedores y residentes, bodega norte'}]};
    await checkLayout(t, () => ReceivePost(entries: PostEntry.listOf(s, saidAt: t0), people: CallPerson.of(s), onReceive: () {}, onCall: (_) {}, onAgain: () async {}, now: () => t0),
        label: 'Recibir su puesto', afterPump: (t) async {
      expect(t.widget<Text>(find.textContaining('Usted puede recibir')).maxLines, isNull, reason: 'no se corta con puntos suspensivos');
    });
  });

  test('a quién llamar: su supervisor primero, después monitoreo y administración, sin repetir', () {
    expect([for (final p in CallPerson.of(site(null))) '${p.role} ${p.name}'], ['Supervisor Rosa', 'Monitoreo Mario', 'Administración Ana']);
    expect(CallPerson.of(site(null, supervisors: [{'name': 'Rosa', 'phone': null}], contacts: [{'name': 'Ana', 'phone': '3', 'wave': 2}])).single.role, 'Administración');
  });

  Future<List<String>> inicio(WidgetTester t, List<Map<String, dynamic>>? entries, {Map<String, dynamic>? ended, bool online = true}) async {
    final c = {
      'server_time': DateTime.now().toUtc().toIso8601String(), 'company': {'id': 'c1', 'name': 'Empresa'},
      'sites': [site(entries)], 'shifts': const [], 'duty': null,
    };
    if (online) FakeSupabase.answers['rpc/guard_context'] = c;
    if (!online) FakeSupabase.failures['rpc/guard_context'] = const {'code': '57014', 'message': 'x'};
    FakeSupabase.answers['rpc/post_checklist'] = [];
    if (ended != null) FakeSupabase.answers['rpc/guard_duty_ended'] = ended;
    final store = await GuardStore.open(person(AppRole.guard).id);
    await store.setContext(c);
    await store.markContextFresh(DateTime.now());
    await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(360, 3000));
    if (find.text('Entendido').evaluate().isNotEmpty) {
      await t.tap(find.text('Entendido').last);
      await settle(t);
    }
    expect(t.takeException(), isNull);
    return texts(t);
  }

  testWidgets('C1 y C27 sin turno: no hay botón de recibir, dice que llame y a quién', (t) async {
    const none = 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.';
    final lee = await inicio(t, [entry(post: null, code: 'none', say: none)]);
    expect(lee, containsAll([none, 'Llamar a mi supervisor', 'Revisar otra vez']));
    expect(lee.where((x) => x.startsWith('Recibir ') || x == 'Iniciar turno'), isEmpty);
    // Su supervisor le carga el turno mientras hablan: "Revisar otra vez" lo trae.
    FakeSupabase.answers['rpc/guard_context'] = {
      ...FakeSupabase.answers['rpc/guard_context'] as Map,
      'sites': [site([entry(from: DateTime.now().subtract(const Duration(minutes: 1)), until: DateTime.now().add(const Duration(hours: 8)), ok: true, code: 'ok', say: null)])],
    };
    await t.tap(find.text('Revisar otra vez'));
    await settle(t);
    expect(texts(t), contains('Recibir Garita'));
    expect(main(t).onPressed, isNotNull);
  });

  testWidgets('C27 sin señal vale lo último que contestó el servidor', (t) async {
    final n = DateTime.now();
    final lee = await inicio(t, [entry(from: n.subtract(const Duration(minutes: 1)), until: n.add(const Duration(hours: 8)))], online: false);
    expect(lee, contains('Recibir Garita'));
    expect(main(t).onPressed, isNotNull);
  });

  testWidgets('C34 quien pierde el puesto lee lo mismo que el aviso; nadie lee "recibir otro puesto"', (t) async {
    const say = 'Juan recibió Garita a las 2:00 PM. Lo que usted registró quedó guardado. Si su turno no ha terminado, llame a su supervisor para que le diga a qué puesto ir.';
    final lee = await inicio(t, [entry(post: null, code: 'none', say: 'No tiene turnos asignados en Casa. Por favor llame a su supervisor.')], ended: {
      'reason': 'displaced', 'post_id': 'p1', 'post': 'Garita', 'site_id': 's1', 'by': 'Juan', 'say': say,
      'at': DateTime.now().toUtc().toIso8601String(),
    });
    expect(lee, containsAll(['Ya no tiene el puesto Garita', say]));
    expect(lee.where((x) => x.toLowerCase().contains('otro puesto')), isEmpty);
  });
}
