import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/theme.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _ev(String id, {bool cancelled = false, String name = 'Carlos Alberto Pichardo Fuentes'}) => {
      'id': id,
      'site_id': 's',
      'sender_name': name,
      'sender_phone': '55512345',
      'happened_at': '2026-12-12T21:45:00Z',
      'lat': 14.6,
      'lng': -90.5,
      'offline': false,
      'guard_cancel_at': cancelled ? '2026-12-12T21:45:03Z' : null,
      'sites': {'name': 'Centro Comercial Plaza Mayor de la Zona Diez', 'lat': 14.6, 'lng': -90.5},
    };

const _sup = Profile(id: 'u', role: AppRole.supervisor, fullName: 'Supervisor Prueba', active: true, companyId: 'c');
const _mon = Profile(id: 'u', role: AppRole.monitoreo, fullName: 'Monitor Prueba', active: true, companyId: 'c');

Widget _host(Profile p, List<Map<String, dynamic>> open, {Set<String> min = const {}}) => Theme(
      data: buildTheme(),
      child: SizedBox(
        height: 900,
        child: PanicHost(profile: p, testOpen: open, testMinimized: min, child: const SizedBox.expand()),
      ),
    );

void main() {
  testWidgets('Pánico del supervisor: alarma con "Ver caso", sin desbordes (360 y 1280 px)', (tester) async {
    await checkLayout(tester, () => _host(_sup, [_ev('a')]), label: 'Alarma de pánico');
  });

  testWidgets('Pánico con "fue un error": falsa alarma y sigue en peligro, sin desbordes', (tester) async {
    await checkLayout(tester, () => _host(_sup, [_ev('a', cancelled: true)]), label: 'Alarma con fue un error');
    await checkLayout(tester, () => _host(_mon, [_ev('a', cancelled: true)]), label: 'Alarma monitoreo con fue un error');
  });

  testWidgets('Pánico reducido: pastilla roja con uno y con varios pánicos', (tester) async {
    await checkLayout(tester, () => _host(_sup, [_ev('a')], min: {'a'}), label: 'Pastilla de pánico');
    await checkLayout(tester, () => _host(_sup, [_ev('a'), _ev('b'), _ev('c')], min: {'a', 'b', 'c'}), label: 'Pastilla de varios pánicos');
  });

  testWidgets('Tocar la pastilla devuelve la alarma grande', (tester) async {
    tester.view.physicalSize = const Size(360 * 2, 900 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: _host(_sup, [_ev('a')], min: {'a'}))));
    await tester.pump();
    expect(find.textContaining('VER CASO Y MÁS OPCIONES'), findsNothing);
    await tester.tap(find.textContaining('PÁNICO ACTIVO'));
    await tester.pump();
    expect(find.textContaining('VER CASO Y MÁS OPCIONES'), findsOneWidget);
    expect(find.textContaining('PÁNICO ACTIVO'), findsNothing);
  });
}
