import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:saas_dag_app/screens/guard/entry_backend.dart';
import 'package:saas_dag_app/screens/guard/guard_entry.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';

class _Fake implements EntryBackend {
  _Fake([this.mode = 'vehicles']);
  final String mode;
  @override
  Map<String, dynamic>? get site => {
        'site_mode': 'standard',
        'entry_mode': mode,
        'plate_rules': {
          'prefixes': {
            'M': {'kind': 'motorcycle', 'label': 'Moto'},
            'P': {'kind': 'vehicle', 'label': 'Particular'},
          },
        },
      };
  @override
  List<Map<String, dynamic>> get visitorCompanies => const [];
  @override
  bool get showPanic => false;
  @override
  Future<Map<String, dynamic>?> recognizePlate(String plate) async => null;
  @override
  Future<List<Map<String, dynamic>>> passesNow() async => const [];
  @override
  Future<XFile?> capture(BuildContext context, String purpose, {int quality = 85, double maxWidth = 1600}) async => null;
  @override
  Future<SavedEntry> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  }) async =>
      throw UnimplementedError();
}

void main() {
  Future<void> open(WidgetTester t, String mode) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: GuardEntryPage(backend: _Fake(mode))));
    await t.pumpAndSettle();
  }

  // Solo vehículos: abre directo en la placa, sin preguntar qué entra.
  Future<void> toPlate(WidgetTester t) => open(t, 'vehicles');

  bool nextEnabled(WidgetTester t) {
    final b = t.widget<FilledButton>(find.ancestor(of: find.text('Siguiente'), matching: find.byType(FilledButton)).first);
    return b.onPressed != null;
  }

  testWidgets('M-123ABC deja Moto marcado; P-123ABC carro; X desconocido exige marcar', (t) async {
    await toPlate(t);
    expect(find.text('Marque si es carro o moto.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'M123ABC');
    await t.pump();
    expect(find.text('Marcado por la placa: Moto. Toque el otro si no es.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'P123ABC');
    await t.pump();
    expect(find.text('Marcado por la placa: Particular. Toque el otro si no es.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'X123ABC');
    await t.pump();
    expect(find.text('Marque si es carro o moto.'), findsOneWidget);
    expect(nextEnabled(t), isFalse);
    await t.tap(find.text('Moto'));
    await t.pump();
    expect(find.text('Marcado por usted.'), findsOneWidget);
    expect(nextEnabled(t), isTrue);
  });

  testWidgets('el guarda corrige con un toque y se respeta', (t) async {
    await toPlate(t);
    await t.enterText(find.byType(TextField), 'M123ABC');
    await t.pump();
    await t.tap(find.text('Carro o camión'));
    await t.pump();
    expect(find.text('Marcado por usted.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'M123ABD');
    await t.pump();
    expect(find.text('Marcado por usted.'), findsOneWidget);
  });

  testWidgets('solo vehículos abre directo en la placa, sin preguntar el tipo de ingreso', (t) async {
    await open(t, 'vehicles');
    expect(find.text('Placa'), findsWidgets);
    expect(find.text('En vehículo'), findsNothing);
    expect(find.text('A pie'), findsNothing);
    expect(find.text('Atrás'), findsNothing);
  });

  testWidgets('solo peatones abre directo en el documento', (t) async {
    await open(t, 'pedestrians');
    expect(find.text('Documento de la persona'), findsOneWidget);
    expect(find.text('Es un vehículo'), findsNothing);
    expect(find.text('Atrás'), findsNothing);
  });

  testWidgets('mixta: una sola foto; se corrige con un toque en cualquier sentido', (t) async {
    await open(t, 'mixed');
    expect(find.text('Tomar foto'), findsOneWidget);
    expect(find.text('Carro o camión'), findsNothing);
    await t.tap(find.text('Entra a pie'));
    await t.pumpAndSettle();
    expect(find.text('Documento de la persona'), findsOneWidget);
    await t.tap(find.text('Es un vehículo'));
    await t.pumpAndSettle();
    expect(find.text('Carro o camión'), findsOneWidget);
    await t.tap(find.text('No es vehículo: entra a pie'));
    await t.pumpAndSettle();
    expect(find.text('Documento de la persona'), findsOneWidget);
  });
}
