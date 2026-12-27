import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/alerts/web_alarm_state.dart';
import 'package:saas_dag_app/push/push_status.dart';
import 'package:saas_dag_app/widgets/load_state.dart';
import 'package:saas_dag_app/screens/sites/case_rings.dart';
import 'package:saas_dag_app/util/timed_http.dart';

import 'support/layout_check.dart';

/// PR "la alarma se repite y la web suena": la franja de la web en cada estado, "A quién se avisó" del caso,
/// la franja "No se pudo actualizar" del panel y el límite de tiempo de las consultas.
void main() {
  const none = PushStatusInfo(here: false, phones: []);
  const phone = PushStatusInfo(here: false, phones: ['Motorola Moto G54 5G']);

  Future<void> banner(WidgetTester t, WebAlarmState s, String label, {PushStatusInfo info = none}) =>
      checkLayout(t, () => PushStatusBanner(testInfo: info, testAndroid: false, testWeb: s), label: label);

  testWidgets('Web: sin sonido ni notificaciones lo dice en rojo y ofrece activarlo', (tester) async {
    await banner(tester, const WebAlarmState(supported: true), 'Web sorda');
    expect(find.text('Este navegador todavía NO suena'), findsOneWidget);
    expect(find.text('Activar sonido y avisos'), findsOneWidget);
  });

  testWidgets('Web: con notificaciones pero sin toque, el sonido está en pausa', (tester) async {
    await banner(tester, const WebAlarmState(supported: true, notif: 'granted'), 'Web en pausa');
    expect(find.text('Sin sonido: una alarma ahora no se oye'), findsOneWidget);
  });

  testWidgets('Web: con sonido y sin permiso, pide permitir las notificaciones', (tester) async {
    await banner(tester, const WebAlarmState(supported: true, sound: true, notif: 'default'), 'Web sin permiso');
    expect(find.text('Falta permitir las notificaciones'), findsOneWidget);
  });

  testWidgets('Web: notificaciones bloqueadas, explica cómo permitirlas', (tester) async {
    await banner(tester, const WebAlarmState(supported: true, sound: true, notif: 'denied'), 'Web bloqueada');
    expect(find.text('Las notificaciones están bloqueadas en este navegador'), findsOneWidget);
    expect(find.text('Probar sonido'), findsOneWidget);
  });

  testWidgets('Web: todo listo, y dice dónde suena con la página cerrada', (tester) async {
    await banner(tester, const WebAlarmState(supported: true, sound: true, notif: 'granted'), 'Web lista', info: phone);
    expect(find.textContaining('Este navegador suena con pánicos y alarmas rojas'), findsOneWidget);
    expect(find.textContaining('Motorola Moto G54 5G'), findsOneWidget);
  });

  testWidgets('Web: si la página no logra preguntar, nunca se pinta como lista', (tester) async {
    await banner(tester, const WebAlarmState(supported: true, sound: true, notif: 'granted', failing: true), 'Web sin conexión');
    expect(find.text('Esta página no logra preguntar por sus alarmas'), findsOneWidget);
    expect(find.textContaining('Este navegador suena'), findsNothing);
  });

  Map<String, dynamic> ring(int n, String name, String role, String state, {bool phone = false, bool web = false}) =>
      {'at': '2026-12-21T15:0$n:00Z', 'ring': n, 'name': name, 'role': role, 'state': state, 'phone': phone, 'web': web};

  testWidgets('Caso: a quién se avisó, por cada vez que sonó, y quién no tenía dónde recibir', (tester) async {
    final rings = [
      ring(0, 'Sahir Lopez Supervisor De Nombre Largo', 'supervisor', 'ok', phone: true),
      ring(0, 'Operador de Monitoreo', 'monitoreo', 'ok', web: true),
      ring(1, 'Sahir Lopez Supervisor De Nombre Largo', 'supervisor', 'ok', phone: true, web: true),
      ring(1, 'Josselyn', 'company_admin', 'nowhere'),
      ring(2, 'Josselyn', 'company_admin', 'failed'),
      ring(2, 'Operador de Monitoreo', 'monitoreo', 'pending'),
    ];
    await checkLayout(tester, () => CaseRings(rings: rings), label: 'A quién se avisó');
    // Sale cerrada: que alguien no la recibió lo dice el título.
    expect(find.textContaining('Primer aviso'), findsNothing);
    await tester.tap(find.textContaining('sonó 3 veces · 2 sin recibir'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Primer aviso'), findsOneWidget);
    expect(find.textContaining('Aviso 3'), findsOneWidget);
    expect(find.textContaining('SIN dónde recibir avisos'), findsOneWidget);
    expect(find.textContaining('NO se pudo entregar'), findsOneWidget);
    expect(find.textContaining('teléfono y página abierta'), findsOneWidget);
  });

  testWidgets('Caso: sin avisos anotados no pinta nada', (tester) async {
    await checkLayout(tester, () => const CaseRings(rings: []), label: 'Sin avisos');
    expect(find.textContaining('A quién se avisó'), findsNothing);
  });

  testWidgets('Panel: "No se pudo actualizar" dice de qué hora son los datos y deja reintentar', (tester) async {
    var taps = 0;
    await checkLayout(tester, () => StaleStrip(since: DateTime(2026, 12, 21, 9, 5), onRetry: () => taps++),
        label: 'No se pudo actualizar');
    expect(find.textContaining('No se pudo actualizar. Lo que ve es de las'), findsOneWidget);
    await tester.tap(find.text('Reintentar'));
    expect(taps, 1);
  });

  test('Consultas: una consulta colgada termina con error en el límite, no espera para siempre', () async {
    final hung = MockClient((_) => Completer<http.Response>().future);
    final c = TimedClient(inner: hung, limit: const Duration(milliseconds: 60));
    await expectLater(c.get(Uri.parse('https://x.test/rest/v1/alerts')), throwsA(isA<TimeoutException>()));
  });

  test('Consultas: el límite no toca la sesión, las fotos ni las funciones de servidor', () async {
    final slow = MockClient((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      return http.Response('ok', 200);
    });
    final c = TimedClient(inner: slow, limit: const Duration(milliseconds: 60));
    expect((await c.get(Uri.parse('https://x.test/auth/v1/token'))).body, 'ok');
    expect((await c.get(Uri.parse('https://x.test/storage/v1/object/a'))).body, 'ok');
  });

  test('Consultas: una respuesta normal pasa completa', () async {
    final c = TimedClient(inner: MockClient((_) async => http.Response('[1]', 200)));
    expect((await c.get(Uri.parse('https://x.test/rest/v1/rpc/web_listen'))).body, '[1]');
  });
}
