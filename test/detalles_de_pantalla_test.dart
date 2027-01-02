import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/config.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/monitor/monitor_home.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart';

/// docs/disenos/dos-detalles-de-pantalla.md.
void main() {
  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  tearDown(() => FakeSupabase.answers.clear());

  testWidgets('C1: "Terminar relevo" usa el color de letra del tema, no blanco', (t) async {
    FakeSupabase.answers.addAll({
      ...healthy(),
      'rpc/monitor_relief_state': {'state': 'vigente', 'until': DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String()},
    });
    await show(t, Theme(data: buildTheme(), child: MonitorHome(profile: person(AppRole.supervisor), covering: true)),
        size: const Size(360, 2000));
    await settle(t);
    final letra = t.renderObject(find.text('Terminar relevo')) as dynamic;
    expect((letra.text as TextSpan).style!.color, AppColors.ink);
    await FakeSupabase.closeScreen(t);
  });

  test('C2: un espacio en el usuario o en el código no cambia la cuenta', () {
    const cuenta = 'prueba.guarda2@c2193e.guardas.invalid';
    expect(AppConfig.guardEmail('prueba. guarda2', 'C2193E'), cuenta);
    expect(AppConfig.guardEmail(' Prueba.Guarda2 ', 'c2193e'), cuenta);
    expect(AppConfig.guardEmail('prueba.guarda2', 'C2 193E'), cuenta);
  });
}
