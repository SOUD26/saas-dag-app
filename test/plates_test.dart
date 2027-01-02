import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/plates.dart';

void main() {
  // Mismas reglas que la fila de Guatemala en la tabla countries.
  final gt = <String, dynamic>{
    'prefixes': {
      'M': {'kind': 'motorcycle', 'label': 'Moto'},
      'P': {'kind': 'vehicle', 'label': 'Particular'},
      'C': {'kind': 'vehicle', 'label': 'Comercial'},
      'A': {'kind': 'vehicle', 'label': 'Alquiler'},
      'MI': {'kind': 'vehicle', 'label': 'Misión internacional'},
      'TC': {'kind': 'vehicle', 'label': 'Tráiler o remolque'},
    },
  };

  test('M es moto, P es carro', () {
    expect(guessPlateKind(gt, 'M-123ABC')?.kind, 'motorcycle');
    expect(guessPlateKind(gt, 'm123abc')?.label, 'Moto');
    expect(guessPlateKind(gt, 'P-123ABC')?.kind, 'vehicle');
    expect(guessPlateKind(gt, 'C123ABC')?.label, 'Comercial');
  });

  test('prefijos de dos letras no se confunden con la M', () {
    expect(guessPlateKind(gt, 'MI123ABC')?.kind, 'vehicle');
    expect(guessPlateKind(gt, 'TC123ABC')?.label, 'Tráiler o remolque');
  });

  test('sin dígito todavía no deduce (se está escribiendo)', () {
    expect(guessPlateKind(gt, 'M'), isNull);
    expect(guessPlateKind(gt, 'MI'), isNull);
  });

  test('prefijo desconocido o sin reglas: sin marcar', () {
    expect(guessPlateKind(gt, 'X123ABC'), isNull);
    expect(guessPlateKind(null, 'M123ABC'), isNull);
    expect(guessPlateKind(const {}, 'M123ABC'), isNull);
    expect(guessPlateKind(gt, '123ABC'), isNull);
  });
}
