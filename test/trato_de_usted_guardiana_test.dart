import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// La app le habla a la persona de usted. Se revisan los textos de `lib/` buscando las formas de "tú" que no se
/// confunden con otra cosa: los pronombres y verbos de abajo, y una orden al empezar la frase ("Indica…", "Revisa…").
/// Cada excepción va por nombre y con su motivo. Condominios va en su propio PR.
const _exceptions = <String, String>{
  'lib/screens/admin/alert_views.dart': 'alertas',
  'lib/screens/admin/escalation_card.dart': 'alertas',
  'lib/screens/sites/alert_timings_card.dart': 'alertas',
  'lib/screens/sites/phone_grant_box.dart': 'alertas (permiso desde el expediente)',
  'lib/screens/sites/relief_card.dart': 'cubrir',
  'lib/screens/admin/relief_contacts.dart': 'cubrir',
};

final _tu = RegExp(r'\b([Tt]ienes|[Pp]uedes|[Qq]uieres|[Dd]ebes|[Ee]stás|[Ee]res|[Nn]ecesitas|[Tt]u|[Tt]us|[Tt]e|ti|[Cc]ontigo)\b');

/// Órdenes de "tú". Con dos puntos o nada detrás no se confunden con un nombre ("Prueba de alarma", "Activa").
final _order = RegExp(r'(^|[.!?¿¡] *|\\n)(Indica|Escribe|Elige|Revisa|Agrega|Selecciona|Pídele|Pide al|Intenta|Ingresa|Corrige|Verifica|Llama al|Toca (el|los|las|"))[ .,]');
final _enclitic = RegExp(r'\b(bloqu[eé]a|ll[aá]ma|av[ií]sa|t[oó]ca|p[ií]de|esp[eé]ra|conf[ií]rma|justif[ií]ca)(lo|la|le|te)\b', caseSensitive: false);
final _literal = RegExp(r''''((?:\\.|[^'\\\n])*)'|"((?:\\.|[^"\\\n])*)\"''');

bool isTu(String text) {
  // "llámelo", "avísele" son de usted: los enclíticos de arriba solo cuentan con la vocal de "tú".
  final enclitic = _enclitic.allMatches(text).any((m) => m[1]!.endsWith('a') || m[1]!.endsWith('A'));
  return _tu.hasMatch(text) || _order.hasMatch(text) || enclitic;
}

void main() {
  test('ningún texto de la app habla de tú', () {
    final bad = <String>[];
    final unused = _exceptions.keys.toSet();
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      final path = f.path.replaceAll('\\', '/');
      if (path.startsWith('lib/screens/condo/') || path.startsWith('lib/condominio/')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trimLeft();
        if (l.startsWith('//') || l.startsWith('import ')) continue;
        for (final m in _literal.allMatches(l.split(' // ').first)) {
          if (!isTu(m[1] ?? m[2]!)) continue;
          if (_exceptions.containsKey(path)) {
            unused.remove(path);
          } else {
            bad.add('$path:${i + 1} ${m[0]}');
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
    expect(unused, isEmpty, reason: 'ya no hablan de tú: quítelos de las excepciones');
  });

  // C18: "Confírmala como falta o justifícala" se escapó en el caso.
  test('la guardiana reconoce los casos que se habían escapado', () {
    for (final s in ['Indica cada cuánto se hacen las rondas.', 'Listo. Revisa tu conexión.', 'bloquéalo en esos 10 segundos',
      'Confírmala como falta o justifícala.', 'Justifícala.']) {
      expect(isTu(s), isTrue, reason: s);
    }
    for (final s in ['Indique cada cuánto.', 'Si tarda, llámelo.', 'Prueba de alarma', 'Avisa de inmediato al supervisor', 'Toca reporte con foto', 'Toca la ronda', 'Pide registro', 'ver estas fotos']) {
      expect(isTu(s), isFalse, reason: s);
    }
  });
}
