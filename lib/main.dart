import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth/auth_gate.dart';
import 'config.dart';
import 'errors/error_reporter.dart';
import 'push/native_alarm.dart';
import 'theme.dart';
import 'util/timed_http.dart';
import 'widgets/top_layer.dart';

export 'notebook/cartero_vacio.dart' show carteroVacio;

Future<void> main() async {
  // Todo fallo que se escape (de Flutter, de la plataforma o de una tarea sin atender) se anota en nuestra base.
  await runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    ErrorReporter.install();
    // El teléfono va siempre de pie (de lado la barra de abajo tapaba media pantalla). La web no cambia.
    if (!kIsWeb) await SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp, DeviceOrientation.portraitDown]);
    await Supabase.initialize(
      url: AppConfig.supabaseUrl,
      anonKey: AppConfig.supabaseKey,
      httpClient: TimedClient(), // ninguna consulta espera para siempre
      postgrestOptions: kRestOptions, // ni se repite sola por detrás
    );
    unawaited(NativeAlarm.setServer(AppConfig.supabaseUrl, AppConfig.supabaseKey));
    runApp(const SaasDagApp());
  }, (error, stack) => ErrorReporter.report(error, stack, area: 'zona'));
}

class SaasDagApp extends StatelessWidget {
  const SaasDagApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      // Calendarios y textos de sistema en español.
      locale: const Locale('es'),
      supportedLocales: const [Locale('es'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Barra de estado de Android (hora, wifi, batería): transparente y con íconos oscuros, siempre visible.
      builder: (context, child) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
        ),
        child: TopLayer(child: child ?? const SizedBox.shrink()),
      ),
      home: const AuthGate(),
    );
  }
}
