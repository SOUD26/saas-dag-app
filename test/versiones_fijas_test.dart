import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Dos APK del mismo código llevan el mismo Flutter y las mismas librerías: la versión se escribe solo en la acción
/// (`.github/actions/flutter`) y las librerías salen de `pubspec.lock`.
const accion = '.github/actions/flutter/action.yml';

/// Lo que ejecuta el CI: flujos, acciones y guiones, sin sus notas (`#`).
Map<String, List<String>> ejecutable() => {
      for (final carpeta in ['.github', 'ci'])
        for (final f in Directory(carpeta).listSync(recursive: true).whereType<File>())
          if (RegExp(r'\.(ya?ml|sh|py)$').hasMatch(f.path))
            f.path.replaceAll(r'\', '/'): [
              for (final linea in f.readAsLinesSync())
                if (!linea.trimLeft().startsWith('#')) linea.trim(),
            ],
    };

Set<String> quienesDicen(Pattern algo) =>
    {for (final e in ejecutable().entries) if (e.value.any((l) => l.contains(algo))) e.key};

void main() {
  test('Flutter se instala en un solo lugar, con versión exacta', () {
    expect(quienesDicen(RegExp(r'uses: *subosito/flutter-action|flutter/flutter\b|flutter_infra_release')), {accion});
    expect(quienesDicen(RegExp(r'^flutter-version(-file)?:')), {accion});
    expect(ejecutable()[accion], contains(matches(RegExp(r'^flutter-version: \d+\.\d+\.\d+$'))));
  });

  test('las librerías son las guardadas: nadie las vuelve a resolver en el CI', () {
    expect(quienesDicen(RegExp(r'\bpub (get|upgrade|add|downgrade)\b')), {accion});
    expect(ejecutable()[accion], contains(startsWith('flutter pub get --enforce-lockfile ')));
    // Si no coinciden, dice en español qué pasó y cómo se arregla (docs/ci-y-entorno.md).
    expect(ejecutable()[accion], contains(startsWith('echo "::error title=')));
    expect(File('pubspec.lock').existsSync(), isTrue);
    expect(File('.gitignore').readAsLinesSync().map((l) => l.trim()), isNot(contains('pubspec.lock')));
  });
}
