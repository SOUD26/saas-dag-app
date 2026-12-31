import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/emergency_calls.dart';
import 'package:saas_dag_app/theme.dart';

/// Los números de la pantalla de emergencia (docs/disenos/el-sos-nunca-queda-tapado.md): tres botones grandes, el resto en "Más
/// números", y ninguno dos veces.
void main() {
  final guatemala = EmergencyRules.current;
  tearDown(() => EmergencyRules.current = guatemala);

  List<String> phones(List<EmergencyNumber> l) => [for (final n in l) n.phone];
  EmergencyNumber site(String label, String phone, [String kind = 'police']) => EmergencyNumber(kind, label, phone);

  test('C16: el sitio tiene anotado el 110: sale una sola vez', () {
    final b = emergencyButtons(local: [site('PNC del sitio', '110')], supervisorPhone: '55550000');
    expect([...phones(b.main), ...phones(b.more)].where((p) => p == '110'), hasLength(1));
  });

  test('C17: tres grandes y no se pierde ninguno', () {
    final b = emergencyButtons(local: [site('Encargado', '777', 'client')], supervisorName: 'Ana López', supervisorPhone: '55550000');
    expect(phones(b.main), ['110', '122', '55550000']);
    expect(b.main.last.label, 'Supervisor Ana');
    expect(phones(b.more), ['777', '123', '125']);
  });

  test('C18: el supervisor es también un contacto del sitio, con +502: sale una vez, como supervisor', () {
    final b = emergencyButtons(local: [site('Ana', '+502 5555 0000', 'other')], supervisorPhone: '5555-0000');
    expect(b.main.last.label, 'Mi supervisor');
    expect(phones(b.more), ['123', '125']);
  });

  test('C19: sin supervisor conocido, Policía y Bomberos', () {
    for (final none in [null, '', '  ']) {
      expect(phones(emergencyButtons(supervisorPhone: none).main), ['110', '122']);
    }
  });

  test('C20: Costa Rica, un solo número: un botón', () {
    EmergencyRules.current = const [EmergencyNumber('police', '911', '911'), EmergencyNumber('fire', 'Bomberos', '911')];
    final b = emergencyButtons();
    expect(phones(b.main), ['911']);
    expect(b.more, isEmpty);
  });

  test('C21: dos números cortos que terminan igual no se juntan; los largos con y sin código de país, sí', () {
    expect(sameNumber('110', '1110'), isFalse);
    expect(sameNumber('5550000', '25550000'), isFalse, reason: 'uno de los dos tiene menos de 8 cifras');
    expect(sameNumber('+502 5555 0000', '55550000'), isTrue);
    expect(sameNumber('55550000', '55550001'), isFalse);
  });

  test('C32: en Guatemala el grande es el 122 y dice que es ambulancia; 123 y 125 en "Más números"', () {
    final b = emergencyButtons();
    expect(b.main.last.phone, '122');
    expect(b.main.last.label, contains('ambulancia'));
    expect(phones(b.more), ['123', '125']);
  });

  Future<void> open(WidgetTester t, {String? supervisor, List<EmergencyNumber> local = const [], Object? row, double text = 1}) async {
    t.view.physicalSize = const Size(360, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(),
      builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(text)), child: child!),
      home: EmergencyCallsPage(
        queued: false,
        local: local,
        supervisorPhone: supervisor,
        panicId: row == null ? null : 'p1',
        testAsk: row == null ? null : () async => row as Map<String, dynamic>,
      ),
    ));
    await t.pump(const Duration(milliseconds: 100));
  }

  testWidgets('C17: "Más números" los enseña todos a un toque', (t) async {
    await open(t, supervisor: '55550000', local: [site('Encargado', '777', 'client')]);
    expect(find.textContaining('· 123'), findsNothing);
    await t.tap(find.text('Más números (3)'));
    await t.pump();
    for (final p in ['110', '122', '55550000', '777', '123', '125']) {
      expect(find.textContaining('· $p'), findsOneWidget, reason: p);
    }
    expect(find.textContaining('Más números'), findsNothing);
  });

  testWidgets('C33: después de un SOS de Ana o de Julia, Policía y Bomberos', (t) async {
    await open(t);
    expect(find.textContaining('· 110'), findsOneWidget);
    expect(find.textContaining('· 122'), findsOneWidget);
    expect(find.textContaining('upervisor'), findsNothing);
  });

  test('C22: con el pánico cerrado la lista es Policía y supervisor, sin nada detrás', () {
    final b = emergencyButtons(local: [site('Encargado', '777', 'client')], supervisorPhone: '55550000', closed: true);
    expect(phones(b.main), ['110', '55550000']);
    expect(b.more, isEmpty);
  });

  testWidgets('C22: pánico cerrado: Policía y supervisor, como hoy', (t) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await open(t, supervisor: '55550000', row: <String, dynamic>{'id': 'p1', 'closed_at': now});
    expect(find.textContaining('· 110'), findsOneWidget);
    expect(find.textContaining('· 55550000'), findsOneWidget);
    expect(find.textContaining('· 122'), findsNothing);
    expect(find.textContaining('Más números'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('C24: la pantalla de emergencia cabe a 360 px con letra grande', (t) async {
    await open(t, supervisor: '55550000', text: 1.3);
    expect(t.takeException(), isNull);
  });
}
