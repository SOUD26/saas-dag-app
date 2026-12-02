import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:saas_dag_app/screens/guard/entry_backend.dart';
import 'package:saas_dag_app/screens/guard/guard_entry.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';

class _Fake implements EntryBackend {
  @override
  Map<String, dynamic>? get site => {
        'site_mode': 'standard',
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
  Future<int> saveEntry({
    required String id,
    required DateTime at,
    required Map<String, dynamic> data,
    required InsideEntry inside,
    String? photoPath,
  }) async =>
      0;
}

void main() {
  Future<void> toPlate(WidgetTester t) async {
    t.view.physicalSize = const Size(420, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: GuardEntryPage(backend: _Fake())));
    await t.tap(find.text('En vehículo'));
    await t.pumpAndSettle();
  }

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
}
