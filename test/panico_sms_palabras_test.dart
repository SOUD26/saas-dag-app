import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/panic_lane.dart' show panicSmsCount;

/// Las palabras de la cuenta de los SMS del pánico están escritas dos veces: `panicSmsCount` (app: pantalla de quien
/// presionó y el caso) y `PanicLaneRule.Tally.words` (Kotlin: la notificación, que sale con la app cerrada). Esta lista
/// es el acuerdo entre las dos: aquí se compara con la app y en `PanicSmsWordsTest.kt` con el teléfono. Si alguien cambia
/// las palabras en un solo lado, una de las dos pruebas falla (menor m1 de la revisión del PR 201).
///
/// Para cambiar las palabras a propósito: cambiar los dos lados y regenerar la lista con
/// `ACTUALIZAR_PALABRAS=1 flutter test test/panico_sms_palabras_test.dart`.
void main() {
  final file = File('test/fixtures/panico_sms_palabras.txt');

  // Todas las combinaciones de 0 a 2 por grupo: cubre "falta 1"/"faltan 2", cada grupo solo y todos juntos.
  String lines() {
    final b = StringBuffer();
    for (var sent = 0; sent <= 2; sent++) {
      for (var ok = 0; ok <= sent; ok++) {
        for (var sending = 0; sending <= 2; sending++) {
          for (var missing = 0; missing <= 2; missing++) {
            for (var unknown = 0; unknown <= 2; unknown++) {
              final words = panicSmsCount(ok: ok, sent: sent, sending: sending, missing: missing, unknown: unknown);
              b.writeln('$ok $sent $sending $missing $unknown|$words');
            }
          }
        }
      }
    }
    return b.toString();
  }

  test('las palabras de la cuenta son las acordadas con el teléfono', () {
    if (Platform.environment['ACTUALIZAR_PALABRAS'] == '1') file.writeAsStringSync(lines());
    expect(lines().split('\n').length, greaterThan(150));
    expect(lines(), file.readAsStringSync(),
        reason: 'Cambiaron las palabras de panicSmsCount. Cambie también PanicLaneRule.Tally.words (Kotlin) y regenere '
            'test/fixtures/panico_sms_palabras.txt (ver arriba).');
  });

  test('la lista dice lo que el contrato pide (no solo que los dos lados coinciden)', () {
    final l = file.readAsLinesSync();
    expect(l, contains('1 1 0 2 0|enviado a 1, confirmado a 1, faltan 2'));
    expect(l, contains('1 1 2 0 0|enviado a 1, confirmado a 1, 2 saliendo'));
    expect(l, contains('0 0 0 2 0|no ha salido, faltan 2'));
    expect(l, contains('0 0 0 1 0|no ha salido, falta 1'));
    expect(l, contains('1 2 0 0 1|enviado a 2, confirmado a 1, 1 sin saber si salió'));
    expect(l, contains('0 0 0 0 0|'));
  });
}
