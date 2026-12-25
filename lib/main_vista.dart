import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'theme.dart';
import 'vista/vista_datos.dart';
import 'vista/vista_estado.dart';
import 'vista/vista_pantalla.dart';

/// Vista de prueba, solo para mirar, sobre staging (docs/disenos/vista-de-prueba.md). Es otra entrada: `main.dart` y el APK no
/// la conocen. La publica `.github/workflows/vista.yml` en su propia dirección.
void main() {
  WidgetsFlutterBinding.ensureInitialized().ensureSemantics(); // para lectores de pantalla desde el inicio
  final estado = VistaEstado(servidor: ServidorVista());
  runApp(VistaApp(estado: estado));
  unawaited(estado.abrir());
}

/// El de la app, sin la separación entre letras que trae Material: el diseño se hizo sin ella.
final _tema = () {
  final t = buildTheme(), letras = Typography.material2021();
  TextTheme junta(TextTheme x) => x.apply(letterSpacingFactor: 0);
  return t.copyWith(typography: letras.copyWith(englishLike: junta(letras.englishLike), dense: junta(letras.dense), tall: junta(letras.tall)));
}();

class VistaApp extends StatelessWidget {
  const VistaApp({super.key, required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'SaaS-DAG, vista de prueba',
        debugShowCheckedModeBanner: false,
        theme: _tema, // siempre en claro, aunque el teléfono esté en oscuro (Isaac, 2026-12-25)
        locale: const Locale('es'),
        supportedLocales: const [Locale('es')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: VistaPantalla(estado: estado),
      );
}
