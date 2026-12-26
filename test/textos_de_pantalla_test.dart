import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/guard/guard_nav.dart';
import 'package:saas_dag_app/util/server_error.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

void main() {
  test('del servidor solo se muestra lo escrito para la persona', () {
    String t(String message, String code) => serverText(PostgrestException(message: message, code: code), 'No se guardó.');
    expect(t('El sitio está apagado', '22023'), 'El sitio está apagado');
    expect(t('permission denied for table sites', '42501'), kNoPermission);
    expect(t('new row violates row-level security policy for table "x"', '42501'), kNoPermission);
    expect(t('no autorizado', '42501'), kNoPermission);
    expect(t('duplicate key value violates unique constraint "x_pkey"', '23505'), 'No se guardó.');
    expect(serverText(Exception('SocketException'), 'No se guardó.'), 'No se guardó.');
  });

  testWidgets('sin control de visitas el guarda no ve la pestaña "Dentro"', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: GuardNavBar(tab: 0, onTab: (_) {}, visits: false))));
    expect(find.text('Dentro'), findsNothing);
    expect(find.text('Inicio'), findsOneWidget);
  });

  testWidgets('en pantalla ancha la barra de abajo queda centrada y no crece en alto', (t) async {
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(bottomNavigationBar: GuardNavBar(tab: 0, onTab: (_) {}))));
    expect(t.getSize(find.byType(AppNavBar)).height, lessThan(130));
    expect(t.getCenter(find.text('Inicio')).dx, inInclusiveRange(400, 880));
    expect(t.getTopLeft(find.text('Dentro')).dx, greaterThan(300));
  });
}
