import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';

void main() {
  final recibio = DateTime.utc(2026, 12, 10, 20, 33);
  Map<String, dynamic> duty(DateTime since, {bool stale = true}) => {'since': since.toIso8601String(), 'stale': stale};
  bool vence(Object? d, {DateTime? local, bool pendiente = false}) =>
      dutyExpired(d, localSince: local ?? recibio, handoverPending: pendiente);

  test('la recepción que el servidor da por vencida se olvida en el teléfono', () {
    expect(vence(duty(recibio)), isTrue);
  });
  test('si el servidor la da por vigente, o no dice nada, se queda', () {
    expect(vence(duty(recibio, stale: false)), isFalse);
    expect(vence(null), isFalse);
  });
  test('sin señal, con el relevo todavía por enviar, no se toca', () {
    expect(vence(duty(recibio), pendiente: true), isFalse);
  });
  test('una recepción nueva del teléfono no se borra por la vieja del servidor', () {
    expect(vence(duty(recibio), local: recibio.add(const Duration(hours: 20))), isFalse);
  });
}