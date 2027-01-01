import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import 'notebook_files.dart';

const _channel = MethodChannel('saasdag/cartero_vacio');

/// SOLO PARA UNA PRUEBA, no se publica: lo que corre cuando Android enciende la app sin pantalla (`CarteroVacio.kt`). Cuenta los archivos del
/// cuaderno y toca la puerta del servidor, sin sesión y sin mandar nada.
@pragma('vm:entry-point')
Future<void> carteroVacio() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  String saved, net;
  try {
    saved = '${(await (await NotebookFiles.open()).names()).where((n) => n.startsWith('n~')).length} en el cuaderno';
  } catch (e) {
    saved = 'cuaderno: ${e.runtimeType}';
  }
  try {
    final r = await http.get(Uri.parse('${AppConfig.supabaseUrl}/auth/v1/health'), headers: {'apikey': AppConfig.supabaseKey}).timeout(const Duration(seconds: 20));
    net = 'servidor ${r.statusCode}';
  } catch (e) {
    net = 'servidor: ${e.runtimeType}';
  }
  await _channel.invokeMethod('listo', '$saved, $net');
}

/// Cuánto tardó en guardarse un toque, a la misma lista.
void medirGuardado(String kind, int ms) =>
    unawaited(_channel.invokeMethod('guardado', '$kind en $ms ms').then<void>((_) {}, onError: (Object e) => debugPrint('cartero-vacio: $e')));
