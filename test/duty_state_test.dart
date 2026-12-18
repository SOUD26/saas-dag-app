import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';

// El teléfono solo dice "En turno" si el servidor lo confirmó hace poco (auditoría 2026-12-18).
void main() {
  final ahora = DateTime(2026, 12, 18, 7, 0);
  DutyState estado({String? local = 'p1', Object? server, DateTime? at}) =>
      dutyStateOf(localPost: local, serverDuty: server, serverAt: at, now: ahora);
  Map<String, dynamic> duty(String post, {bool stale = false}) => {'post_id': post, 'stale': stale};

  test('sin puesto en el teléfono: sin turno', () {
    expect(estado(local: null, server: duty('p1'), at: ahora), DutyState.none);
  });
  test('el servidor confirmó este puesto hace poco: en turno', () {
    expect(estado(server: duty('p1'), at: ahora.subtract(const Duration(minutes: 14))), DutyState.confirmed);
  });
  test('la confirmación es vieja (sin señal): sin confirmar, nunca "en turno" verde', () {
    expect(estado(server: duty('p1'), at: ahora.subtract(const Duration(minutes: 16))), DutyState.unconfirmed);
    expect(estado(server: duty('p1'), at: null), DutyState.unconfirmed);
  });
  test('el servidor no lo tiene, tiene otro puesto o lo da por vencido: pendiente', () {
    expect(estado(server: null, at: ahora), DutyState.pending);
    expect(estado(server: duty('p2'), at: ahora), DutyState.pending);
    expect(estado(server: duty('p1', stale: true), at: ahora), DutyState.pending);
  });
}
