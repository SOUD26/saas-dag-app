import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/auth/session_guard.dart';
import 'package:saas_dag_app/screens/no_access_screen.dart';

void main() {
  test('sin número guardado se adopta el del servidor (primera vez o app recién actualizada)', () {
    expect(SessionGuard.decide(saved: null, server: 0), SessionVerdict.adopt);
    expect(SessionGuard.decide(saved: null, server: 3), SessionVerdict.adopt);
  });

  test('mismo número = la sesión sigue bien', () {
    expect(SessionGuard.decide(saved: 0, server: 0), SessionVerdict.ok);
    expect(SessionGuard.decide(saved: 2, server: 2), SessionVerdict.ok);
  });

  test('el servidor subió el número (cambiaron la clave) = sesión revocada', () {
    expect(SessionGuard.decide(saved: 0, server: 1), SessionVerdict.revoked);
    expect(SessionGuard.decide(saved: 2, server: 5), SessionVerdict.revoked);
  });

  testWidgets('pantalla "Su clave cambió": botón para entrar de nuevo y llamadas de emergencia a un toque', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: NoAccessScreen(
        title: 'Su clave cambió',
        message: 'Por seguridad, entre de nuevo con su clave nueva. Su turno no se cierra.',
        emergency: true,
        signOutLabel: 'Entrar de nuevo',
      ),
    ));
    expect(find.text('Su clave cambió'), findsOneWidget);
    expect(find.text('Entrar de nuevo'), findsOneWidget);
    expect(find.text('Cerrar sesión'), findsNothing);
    expect(find.textContaining('Si es una emergencia'), findsOneWidget);
  });
}
