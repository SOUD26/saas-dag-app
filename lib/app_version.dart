import 'package:flutter/material.dart';

import 'errors/error_reporter.dart' show appBuild;
import 'theme.dart';

/// Número de compilación del CI (github.run_number): sube en cada APK/web que se publica.
const appRun = String.fromEnvironment('APP_RUN', defaultValue: '');

/// Hora en que el CI compiló esta versión (UTC, ISO 8601). Vacío en compilaciones locales.
const appBuiltAt = String.fromEnvironment('APP_BUILT_AT', defaultValue: '');

/// «Versión 412 · compilada 18/12 01:15 · 2072a73», en la hora del teléfono. Sirve para saber qué APK tiene cada quien.
String appVersionLabel() {
  final parts = <String>[appRun.isEmpty ? 'Versión de prueba local' : 'Versión $appRun'];
  final at = DateTime.tryParse(appBuiltAt)?.toLocal();
  if (at != null) {
    String two(int n) => n.toString().padLeft(2, '0');
    parts.add('compilada ${two(at.day)}/${two(at.month)} ${two(at.hour)}:${two(at.minute)}');
  }
  parts.add(appBuild);
  return parts.join(' · ');
}

/// Línea discreta con la versión (pie de la pantalla de entrar y menús de cuenta).
class AppVersionText extends StatelessWidget {
  const AppVersionText({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(appVersionLabel(),
            textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: color ?? AppColors.muted)),
      );
}
