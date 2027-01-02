import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_live.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/util/time_text.dart';

import 'support/layout_check.dart';

Map<String, dynamic> _alert(String id, {String state = 'open', String severity = 'red', String title = 'PÁNICO'}) => {
      'id': id,
      'site_id': 's',
      'guard_id': null,
      'source': 'panic',
      'severity': severity,
      'title': title,
      'detail': 'El guarda pidió ayuda.',
      'created_at': DateTime.now().toUtc().subtract(const Duration(minutes: 20)).toIso8601String(),
      'case_state': state,
      'escalated_at': DateTime.now().toUtc().subtract(const Duration(minutes: 5)).toIso8601String(),
      'escalated_auto': true,
      'reviewed_at': null,
      'response_kind': null,
      'sites': {'name': 'PRUEBA Sitio B'},
    };

UnreadChat _chat(DateTime? at) => UnreadChat({
      'alert_id': 'a',
      'unread': 1,
      'last_at': at?.toUtc().toIso8601String(),
      'last_body': 'Hola',
    });

Widget _card(List<Map<String, dynamic>> rows) =>
    Theme(data: buildTheme(), child: Padding(padding: const EdgeInsets.all(16), child: SiteAlertsCard(testRows: rows, posts: const [])));

void main() {
  test('Nunca "Todo atendido" si queda algo abierto', () {
    expect(emptyPendingText(posts: const [], held: 0, decide: 0), 'Todo atendido.');
    expect(emptyPendingText(posts: const [], held: 1, decide: 0), isNot(contains('Todo atendido')));
    expect(emptyPendingText(posts: const [], held: 0, decide: 2), isNot(contains('Todo atendido')));
    expect(emptyPendingText(posts: const [], held: 1, decide: 0), contains('1 sigue abierta'));
    expect(emptyPendingText(posts: const [], held: 2, decide: 1), contains('3 siguen abiertas'));
    // Un pánico en curso sigue abierto aunque alguien ya lo atienda (#332).
    expect(emptyPendingText(posts: const [], held: 0, decide: 0, going: 1), contains('1 sigue abierta'));
  });

  testWidgets('Pánico en manos del administrador: la tarjeta NO dice "Todo atendido"', (tester) async {
    await checkLayout(tester, () => _card([_alert('1', state: 'escalated')]), label: 'Pánico en manos del admin');
    expect(find.text('Todo atendido.'), findsNothing);
    expect(find.textContaining('sigue abierta'), findsOneWidget);
    expect(find.textContaining('En manos del administrador (1)'), findsOneWidget);
  });

  testWidgets('Sin nada abierto sí dice "Todo atendido"', (tester) async {
    await checkLayout(tester, () => _card(const []), label: 'Sin alertas');
    expect(find.text('Todo atendido.'), findsOneWidget);
  });

  test('Un mensaje de más de 24 h ya no cuenta como nuevo', () {
    final now = DateTime.utc(2026, 12, 15, 12);
    final out = AlertLive.freshOnly([
      _chat(now.subtract(const Duration(hours: 2))),
      _chat(now.subtract(const Duration(days: 12))),
      _chat(now.subtract(const Duration(hours: 24, minutes: 1))),
      _chat(null),
    ], now);
    expect(out.length, 2);
  });

  test('"Fase Fase A" se corrige y lo demás no se toca', () {
    expect(dedupeFirstWord('Fase Fase A'), 'Fase A');
    expect(dedupeFirstWord('fase Fase A'), 'Fase A');
    expect(dedupeFirstWord('Fase A'), 'Fase A');
    expect(dedupeFirstWord('Torre Torre 2'), 'Torre 2');
    expect(dedupeFirstWord('Piso 3'), 'Piso 3');
  });
}
