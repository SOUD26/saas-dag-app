import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/main_vista.dart';
import 'package:saas_dag_app/vista/solo_mirar.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/vista/vista_fotos.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

/// Staging de mentira para la vista de prueba. Contesta lo que diga [respuestas] y anota todo lo que le piden. Lo que la vista
/// no tiene permitido nunca llega aquí: lo corta `SoloMirar`, que es el de verdad.
class Nube {
  Nube._();

  /// Ruta corta (`sites`, `rpc/supervisor_overview`, `auth/token`) → valor, o función que recibe la petición. Una función puede
  /// devolver un Future, para contestar tarde.
  static final Map<String, Object?> respuestas = {};
  static final List<String> pedidas = [];
  static final List<Uri> direcciones = [];

  /// Rutas que contestan error 500, y `*` para todas.
  static final Set<String> caidas = {};

  /// La próxima entrada da un permiso ya vencido.
  static bool vencido = false;

  static late ServidorVista servidor;

  static Future<void> iniciar() async {
    SharedPreferences.setMockInitialValues({});
    servidor = ServidorVista(salida: SoloMirar(red: MockClient(_contestar)), llave: 'prueba');
    await servidor.abrir();
    servidor.cerrar();
  }

  /// Deja todo como recién abierto, sin sesión.
  static Future<void> limpiar() async {
    caidas.clear();
    vencido = false;
    respuestas
      ..clear()
      ..['auth/logout'] = null;
    servidor.salida.abierta = true;
    await servidor.salir();
    servidor.cerrar();
    pedidas.clear();
    direcciones.clear();
  }

  static int veces(String ruta) => pedidas.where((p) => p == ruta).length;

  static Future<http.Response> _contestar(http.Request q) async {
    final ruta = q.url.path.replaceFirst('/rest/v1/', '').replaceFirst('/auth/v1/', 'auth/').replaceFirst('/storage/v1/object/', '');
    pedidas.add(ruta);
    direcciones.add(q.url);
    http.Response dar(Object? v, int estado) => http.Response(jsonEncode(v), estado,
        headers: {'content-type': 'application/json; charset=utf-8'}, request: q);
    if (caidas.contains('*') || caidas.contains(ruta)) return dar({'message': 'caído'}, 500);
    var v = respuestas[ruta];
    if (v is Function) v = await v(q);
    if (v is http.Response) return http.Response.bytes(v.bodyBytes, v.statusCode, headers: v.headers, request: q);
    if (ruta == 'auth/token') return dar(v ?? _sesion(), 200);
    if (ruta == 'auth/user') return dar(v ?? _usuario, 200);
    if (ruta == 'auth/logout') return http.Response('', 204, request: q);
    if ((q.headers['Accept'] ?? q.headers['accept'] ?? '').contains('pgrst.object') && v is List) v = v.firstOrNull;
    return dar(v ?? [], 200);
  }

  static http.Response rechazo(int estado, String codigo, [String? mensaje, String? detalle]) =>
      http.Response(jsonEncode({'code': codigo, 'error_code': codigo, 'message': mensaje ?? codigo, 'msg': codigo, 'details': detalle}), estado,
          headers: {'content-type': 'application/json', 'x-supabase-api-version': '2024-01-01'});

  /// Lo que contesta el servidor de fotos por un archivo: una imagen de verdad, el rechazo medido en staging, o lo que sea.
  static final foto = http.Response.bytes(
      base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='), 200,
      headers: {'content-type': 'image/png'});

  /// Una foto de ese ancho: así se sabe de quién es la que se dibujó.
  static http.Response fotoDe(int ancho) {
    final fila = (ancho * 3 + 3) & ~3; // BMP de 24 bits, un renglón
    final b = ByteData(54 + fila)
      ..setUint16(0, 0x424D)
      ..setUint32(2, 54 + fila, Endian.little)
      ..setUint32(10, 54, Endian.little)
      ..setUint32(14, 40, Endian.little)
      ..setUint32(18, ancho, Endian.little)
      ..setUint32(22, 1, Endian.little)
      ..setUint16(26, 1, Endian.little)
      ..setUint16(28, 24, Endian.little);
    return http.Response.bytes(b.buffer.asUint8List(), 200, headers: {'content-type': 'image/bmp'});
  }

  static http.Response sinFoto(int estado, String error) =>
      http.Response(jsonEncode({'statusCode': '404', 'error': error, 'message': 'Object not found'}), estado,
          headers: {'content-type': 'application/json'});

  static const _usuario = {
    'id': '00000000-0000-0000-0000-000000000001',
    'aud': 'authenticated',
    'app_metadata': <String, Object>{},
    'user_metadata': <String, Object>{},
    'created_at': '2026-01-01T00:00:00Z',
  };

  static Map<String, Object> _sesion() {
    final exp = DateTime.now().add(vencido ? const Duration(minutes: -5) : const Duration(hours: 1));
    vencido = false;
    String parte(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    return {
      'access_token': '${parte({'alg': 'HS256', 'typ': 'JWT'})}.'
          '${parte({'sub': _usuario['id'], 'exp': exp.millisecondsSinceEpoch ~/ 1000, 'role': 'authenticated'})}.${parte('firma')}',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'prueba',
      'user': _usuario,
    };
  }
}

final empresaUno = Respuesta.empresa('e1', 'Empresa Uno');

/// Lo que contesta la base para una cuenta con sus sitios.
void contestar({
  String rol = 'company_admin',
  bool activo = true,
  bool empresaActiva = true,
  Map<String, dynamic>? empresa,
  List<Map<String, dynamic>> sitios = const [],
  List<Map<String, dynamic>>? lugares,
  Map<String, Object?> modelos = const {},
}) {
  final e = empresa ?? empresaUno;
  Nube.respuestas['profiles'] = [
    Respuesta.persona(nombre: 'Persona', rol: rol, activo: activo, empresa: rol == 'super_admin' ? null : e, empresaActiva: empresaActiva),
  ];
  // Copias nuevas en cada vuelta, como las de un servidor.
  Nube.respuestas['rpc/supervisor_overview'] = (_) => [for (final s in sitios) {...s, if (rol == 'monitoreo') 'mine': false}]; // ninguno es suyo
  Nube.respuestas['rpc/site_rounds'] = Respuesta.rondas();
  Nube.respuestas['rpc/guard_place'] = Respuesta.sinUbicacion('apagado');
  Nube.respuestas['rpc/round_path'] = const [];
  Nube.respuestas['rpc/site_marks_view'] = Respuesta.marcas(const [], puede: rol != 'monitoreo');
  Nube.respuestas['rpc/site_outline_view'] = Respuesta.contorno(puede: rol != 'monitoreo');
  darLugares(lugares ?? [for (final s in sitios) Respuesta.lugar('${s['id']}', '${e['id']}', 14.6, -90.5)], modelos);
}

/// `sites` contesta dos cosas: dónde está cada sitio, y el modelo de los que se le pidan.
void darLugares(List<Map<String, dynamic>> lugares, [Map<String, Object?> modelos = const {}]) =>
    Nube.respuestas['sites'] = (http.Request q) => q.url.queryParameters['select'] != kColumnasDelModelo
        ? lugares
        : [
            for (final l in lugares)
              if (q.url.queryParameters['id']!.contains('${l['id']}')) Respuesta.modelo('${l['id']}', modelos[l['id']], cambio: '${l['updated_at']}'),
          ];

/// Cuántas veces se pidió el modelo de algún sitio.
int modelosPedidos() => Nube.direcciones.where((u) => u.queryParameters['select'] == kColumnasDelModelo).length;

/// La vista completa, con su pantalla. [Nube.servidor] es el de todos.
Future<VistaEstado> abrirVista(WidgetTester tester,
    {Size tamano = const Size(1280, 900), DateTime Function()? ahora, double texto = 0.55}) async {
  tester.view
    ..physicalSize = tamano
    ..devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = texto; // la letra de las pruebas mide el doble que la real
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final e = VistaEstado(servidor: Nube.servidor, ahora: ahora ?? DateTime.now);
  await tester.pumpWidget(VistaApp(estado: e));
  await tester.pump();
  return e;
}

/// Deja correr lo que ya contestó, sin mover el reloj de los 60 s. La sesión de Supabase se abrió fuera del reloj de la prueba:
/// sus respuestas llegan con el verdadero. Una foto la abre el motor, que en una máquina ocupada tarda más: se espera a que termine.
Future<void> asentar(WidgetTester tester) async {
  for (var i = 0; i < 12; i = FotosVista.abriendo > 0 ? 0 : i + 1) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump(const Duration(milliseconds: 10));
  }
}

/// Lo mismo, hasta que [algo] termine: una respuesta larga la lee otro hilo, sin tiempo fijo. Si se queda esperando a un servidor
/// mudo, falla y lo dice.
Future<void> asentarHasta(WidgetTester tester, Future<void> algo) async {
  var listo = false;
  unawaited(algo.whenComplete(() => listo = true));
  for (final desde = Stopwatch()..start(); !listo;) {
    if (desde.elapsed > const Duration(seconds: 20)) fail('No terminó en 20 segundos');
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }
  await asentar(tester);
}

/// Por los botones, como una persona.
Future<VistaEstado> entrarVista(WidgetTester tester, {Size tamano = const Size(1280, 900), DateTime Function()? ahora}) async {
  final e = await abrirVista(tester, tamano: tamano, ahora: ahora);
  unawaited(e.abrir()); // como al abrir la página
  await asentar(tester);
  await escribirClave(tester);
  return e;
}

Future<void> escribirClave(WidgetTester tester) async {
  await tester.enterText(find.byType(TextField).first, 'persona@prueba.local');
  await tester.enterText(find.byType(TextField).last, 'x');
  await tester.tap(find.widgetWithText(FilledButton, 'Entrar'));
  await asentar(tester);
}

Future<void> cerrarVista(WidgetTester tester, VistaEstado e) async {
  await tester.pumpWidget(const SizedBox());
  e.dispose();
  Supabase.instance.client.auth.stopAutoRefresh(); // la librería la enciende al volver a la página
  await tester.pump(const Duration(seconds: 30));
}

/// Todo lo escrito en la pantalla.
String loEscrito(WidgetTester tester) =>
    [for (final t in tester.widgetList<RichText>(find.byType(RichText, skipOffstage: false))) t.text.toPlainText()].join('\n');
