import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/push/push_status.dart';
import 'package:saas_dag_app/screens/admin/push_people_card.dart';

import 'support/layout_check.dart';

/// Un teléfono = un usuario (PR 1 del plan de arreglos): la franja de cada rol y la lista de la administración,
/// en cada estado, a 360 y 1280 px. Lo importante: un fallo de carga nunca se pinta como "todo bien".
void main() {
  const none = PushStatusInfo(here: false, phones: []);
  const here = PushStatusInfo(here: true, phones: ['Xiaomi Redmi Note 12']);
  const elsewhere = PushStatusInfo(here: false, phones: ['Motorola Moto G54 5G', 'Samsung Galaxy A15']);

  testWidgets('Franja: este teléfono recibe avisos (con Probar aviso)', (tester) async {
    await checkLayout(tester, () => const PushStatusBanner(testInfo: here, testAndroid: true), label: 'Franja recibe');
    expect(find.text('Este teléfono recibe sus avisos.'), findsOneWidget);
    expect(find.text('Probar aviso'), findsOneWidget);
  });

  testWidgets('Franja: teléfono que todavía no recibe', (tester) async {
    await checkLayout(tester, () => const PushStatusBanner(testInfo: none, testAndroid: true), label: 'Franja teléfono sin ficha');
    expect(find.text('Este teléfono todavía NO recibe sus avisos'), findsOneWidget);
    expect(find.text('Reintentar'), findsOneWidget);
  });

  testWidgets('Franja: web sin ningún teléfono (administración y monitoreo hoy)', (tester) async {
    await checkLayout(tester, () => const PushStatusBanner(testInfo: none, testAndroid: false), label: 'Franja web sin teléfono');
    expect(find.text('Usted NO recibe avisos con sonido'), findsOneWidget);
    expect(find.text('Probar aviso'), findsNothing);
  });

  testWidgets('Franja: web con teléfonos registrados', (tester) async {
    await checkLayout(tester, () => const PushStatusBanner(testInfo: elsewhere, testAndroid: false), label: 'Franja web con teléfonos');
    expect(find.textContaining('sus 2 teléfonos'), findsOneWidget);
  });

  testWidgets('Franja: si no se pudo preguntar, lo dice (nunca "todo bien")', (tester) async {
    await checkLayout(tester, () => const PushStatusBanner(testFailed: true, testAndroid: true), label: 'Franja fallo');
    expect(find.text('No se pudo comprobar si este equipo recibe avisos'), findsOneWidget);
    expect(find.text('Este teléfono recibe sus avisos.'), findsNothing);
  });

  Map<String, dynamic> person(String name, String role, {List<String> labels = const [], String? version}) => {
        'id': name,
        'name': name,
        'role': role,
        'phones': labels.length,
        'labels': labels,
        'since': labels.isEmpty ? null : '2026-12-20T19:47:25Z',
        'app_version': version,
      };

  testWidgets('Lista de la administración: quién no recibe va primero y en rojo', (tester) async {
    final rows = [
      person('Josselyn Administradora de Nombre Muy Largo Para Probar', 'company_admin'),
      person('Operador de Monitoreo', 'monitoreo'),
      person('Sahir Lopez', 'supervisor', labels: ['Motorola Moto G54 5G'], version: '2805'),
      person('Isaac Guarda', 'guard', labels: ['Xiaomi Redmi Note 12', 'Samsung Galaxy A15'], version: '2805'),
    ];
    await checkLayout(tester, () => PushPeopleCard(testRows: rows), label: 'Quién recibe avisos');
    expect(find.text('No recibe avisos'), findsNWidgets(2));
    expect(find.text('Recibe avisos'), findsNWidgets(2));
    expect(find.textContaining('2 de 4 personas no tienen dónde recibir ahora'), findsOneWidget);
  });

  testWidgets('Lista larga: abre con los que no reciben y deja ver a todos', (tester) async {
    final rows = [
      person('Admin', 'company_admin'),
      for (var i = 1; i <= 12; i++) person('Guarda $i', 'guard', labels: ['Teléfono $i'], version: '2805'),
    ];
    await checkLayout(tester, () => PushPeopleCard(testRows: rows), label: 'Quién recibe avisos (larga)');
    expect(find.text('Guarda 5'), findsNothing);
    await tester.tap(find.text('Ver a todos (13)'));
    await tester.pump();
    expect(find.text('Guarda 5'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Lista: todos reciben', (tester) async {
    await checkLayout(tester, () => PushPeopleCard(testRows: [person('Sahir', 'supervisor', labels: ['Moto G'])]), label: 'Todos reciben');
    expect(find.textContaining('Todos tienen dónde les suenen las alarmas'), findsOneWidget);
  });

  testWidgets('Lista: quien tiene la página abierta cuenta como que recibe, y se dice que es solo mientras siga abierta', (tester) async {
    final rows = [
      {...person('Josselyn', 'company_admin'), 'web': true},
      person('Operador de Monitoreo', 'monitoreo'),
    ];
    await checkLayout(tester, () => PushPeopleCard(testRows: rows), label: 'Página abierta');
    expect(find.text('Recibe avisos'), findsOneWidget);
    expect(find.text('No recibe avisos'), findsOneWidget);
    expect(find.textContaining('solo con la página abierta'), findsOneWidget);
    expect(find.textContaining('1 de 2 personas no tiene dónde recibir ahora'), findsOneWidget);
  });

  testWidgets('Lista: si no carga, lo dice (no desaparece ni dice que todos reciben)', (tester) async {
    await checkLayout(tester, () => const PushPeopleCard(testFailed: true), label: 'Lista fallo');
    expect(find.text('No se pudo cargar quién recibe avisos. Toque actualizar.'), findsOneWidget);
    expect(find.textContaining('Todos tienen'), findsNothing);
  });
}
