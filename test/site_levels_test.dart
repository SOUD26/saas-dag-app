import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart';
import 'package:saas_dag_app/vista/vista_datos.dart' show Respuesta;

Map<String, dynamic> site(
        {int red = 0,
        int pend = 0,
        int posts = 1,
        List<String> guards = const ['Ana'],
        String? ps,
        String? miss,
        int missed = 0,
        String name = 'Sitio'}) =>
    {
      'name': name,
      'posts': posts,
      'pending_red': red,
      'pending_alerts': pend,
      'missing_emergency': miss,
      'on_duty': [
        for (final g in guards) {'guard_id': g, 'name': g}
      ],
      'post_states': Respuesta.estados(posts, [for (final g in guards) {'guard_id': g, 'name': g, 'post': 'Garita'}]),
      'punctuality': ps == null ? null : {'status': ps, 'name': 'Ana'},
      'photo_24h': {'done': 3, 'missed': missed},
    };

void main() {
  unansweredTests();
  test('el color de un sitio sale de su problema más grave', () {
    expect(SiteLevels.of(site()), SiteLevel.ok);
    expect(SiteLevels.of(site(pend: 1)), SiteLevel.yellow);
    expect(SiteLevels.of(site(miss: 'bomberos')), SiteLevel.yellow);
    expect(SiteLevels.of(site(missed: 2)), SiteLevel.yellow);
    expect(SiteLevels.of(site(pend: 3)), SiteLevel.orange);
    expect(SiteLevels.of(site(guards: const [])),
        SiteLevel.orange); // puesto sin guarda
    expect(SiteLevels.of(site(ps: 'late')), SiteLevel.orange);
    // Llegada tarde ya marcada "Visto": la tarjeta vuelve a verde.
    expect(SiteLevels.of(site(ps: 'late_seen')), SiteLevel.ok);
    expect(SiteLevels.of(site(red: 1)), SiteLevel.red);
    // Falla 85: el del turno no inició, pero otro tiene el puesto. El puesto tiene guarda y el sitio no se pinta.
    expect(SiteLevels.of(site(ps: 'missing')), SiteLevel.ok);
    // Lo más grave manda aunque haya cosas menores.
    expect(
        SiteLevels.of(site(red: 1, pend: 5, miss: 'bomberos')), SiteLevel.red);
  });

  test('un sitio sin puestos y sin alertas no se pinta como problema', () {
    final s = site(posts: 0, guards: const []);
    expect(SiteLevels.of(s), SiteLevel.ok);
    expect(SiteLevels.label(s, SiteLevel.ok), 'Sin puestos configurados');
  });

  test('cada tarjeta dice su estado con palabras', () {
    expect(SiteLevels.label(site(), SiteLevel.ok), 'Todo en orden');
    expect(SiteLevels.label(site(red: 2), SiteLevel.red), '2 alertas rojas');
    expect(SiteLevels.label(site(red: 1), SiteLevel.red), '1 alerta roja');
    expect(SiteLevels.label(site(pend: 4, ps: 'late'), SiteLevel.orange),
        '4 alertas por atender · Guarda llegó tarde');
    expect(SiteLevels.label(site(pend: 1, miss: 'bomberos'), SiteLevel.yellow),
        '1 alerta · Falta bomberos');
  });

  test(
      'los más graves van primero y, a igual nivel, el que tiene más problemas',
      () {
    final list = [
      site(name: 'Verde'),
      site(name: 'Amarillo', pend: 1),
      site(name: 'Rojo', red: 1),
      site(name: 'Naranja', pend: 3),
      site(name: 'Naranja con más', pend: 9),
    ]..sort(SiteLevels.compare);
    expect(list.map((s) => s['name']),
        ['Rojo', 'Naranja con más', 'Naranja', 'Amarillo', 'Verde']);
  });
}

void unansweredTests() {
  test('un aviso sin respuesta nunca deja el sitio en "todo en orden"', () {
    final s = site()..addAll({'unanswered': 1, 'unanswered_min': 20, 'unanswered_escalated': 1});
    final l = SiteLevels.of(s);
    expect(l, isNot(SiteLevel.ok));
    final text = SiteLevels.label(s, l);
    expect(text, contains('sin respuesta'));
    expect(text, contains('supervisor sin responder'));
    expect(text, isNot(contains('Todo en orden')));
  });

  test('sin avisos sin respuesta, el sitio sigue en orden', () {
    final s = site()..addAll({'unanswered': 0});
    expect(SiteLevels.of(s), SiteLevel.ok);
    expect(SiteLevels.label(s, SiteLevel.ok), 'Todo en orden');
  });
}
