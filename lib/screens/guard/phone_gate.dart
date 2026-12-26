import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../push/native_alarm.dart';
import '../../push/push.dart' show reopenPhoneSetup;
import '../../supabase.dart';
import 'guard_ui.dart';
import '../../util/server_error.dart';
import 'readers.dart' show newId;

/// Identidad de ESTE teléfono. En Android sale de ANDROID_ID pasado por un hash: Android la mantiene aunque se
/// borren los datos de la app o se reinstale, y la "app doble" de Xiaomi tiene otra (es otro usuario de Android).
/// En la web (o si Android no la da) queda el identificador guardado en la app, como antes.
/// Transición: los teléfonos ya registrados tenían el identificador guardado ('phone_key1'); [legacy] lo devuelve
/// hasta que el servidor lo pasa a la identidad estable (phone_key_link) y [dropLegacy] lo borra.
class PhoneId {
  static const _key = 'phone_key1';
  static const _ch = MethodChannel('saasdag/alarm');
  static String? _cached;
  static bool? _hadSaved;

  static Future<String> get() async {
    final c = _cached;
    if (c != null) return c;
    final p = await SharedPreferences.getInstance();
    _hadSaved ??= p.getString(_key) != null;
    final stable = await _stable();
    if (stable != null) return _cached = stable;
    var v = p.getString(_key);
    if (v == null) {
      v = newId();
      await p.setString(_key, v);
    }
    return _cached = v;
  }

  /// Identificador viejo guardado en la app, si existe y es distinto de la identidad estable.
  static Future<String?> legacy() async {
    final key = await get();
    final v = (await SharedPreferences.getInstance()).getString(_key);
    return v != null && v != key ? v : null;
  }

  /// Pasa al servidor el identificador viejo para que el registro aprobado, el turno y la llave de pánico sigan
  /// a la identidad estable. Una vez confirmado, el viejo se borra. Sin señal se reintenta en la próxima llamada.
  static Future<void> linkLegacy() async {
    final old = await legacy();
    if (old == null) return;
    await supabase.rpc('phone_key_link', params: {'p_new': await get(), 'p_old': old}).timeout(const Duration(seconds: 6));
    await (await SharedPreferences.getInstance()).remove(_key);
  }

  /// La app llegó sin sus datos para este usuario (borrados o reinstalada): ni marca de uso ni identificador viejo.
  static Future<bool> isFresh(String uid) async {
    await get();
    final p = await SharedPreferences.getInstance();
    return p.getBool('phone_seen1:$uid') != true && _hadSaved != true;
  }

  static Future<void> markSeen(String uid) async =>
      (await SharedPreferences.getInstance()).setBool('phone_seen1:$uid', true);

  static Future<String?> _stable() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
    try {
      final id = await _ch.invokeMethod<String>('androidId');
      if (id == null || id.isEmpty) return null;
      return _uuidFrom(sha256.convert(utf8.encode('saasdag-phone:$id')).bytes);
    } on PlatformException catch (e) {
      debugPrint('PhoneId: Android no dio ANDROID_ID ($e); se usa el identificador guardado');
      return null;
    } on MissingPluginException {
      return null; // pruebas sin Android
    }
  }

  /// UUID versión 5 a partir de un hash (el servidor guarda la identidad como uuid).
  static String _uuidFrom(List<int> h) {
    final b = List<int>.from(h.take(16));
    b[6] = (b[6] & 0x0f) | 0x50;
    b[8] = (b[8] & 0x3f) | 0x80;
    final x = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${x.substring(0, 8)}-${x.substring(8, 12)}-${x.substring(12, 16)}-${x.substring(16, 20)}-${x.substring(20)}';
  }
}

/// Estado de este teléfono frente a la empresa del guarda.
class PhoneState {
  const PhoneState({required this.required, required this.status});
  final bool required; // la empresa exige teléfonos registrados para iniciar turno
  final String? status; // null (desconocido) | 'pending' | 'approved' | 'revoked'

  /// Puede iniciar turno aquí.
  bool get canStart => !required || status == 'approved';

  static PhoneState fromJson(Map<String, dynamic> j) =>
      PhoneState(required: j['required'] == true, status: j['status'] as String?);
}

/// Pregunta al servidor. Sin señal o ante cualquier falla devuelve null y NUNCA se bloquea (regla de la app:
/// un fallo del sistema no deja sin turno al guarda; el servidor tampoco rechaza lo que llega atrasado).
Future<PhoneState?> checkPhone({String? siteId}) async {
  try {
    await PhoneId.linkLegacy();
    final key = await PhoneId.get();
    // Con el sitio, el servidor aplica la regla del sitio (heredar de la empresa / permitir / solo registrados).
    final r = await supabase
        .rpc('phone_check', params: {'p_phone_key': key, if (siteId != null) 'p_site': siteId})
        .timeout(const Duration(seconds: 6));
    if (r is Map) return PhoneState.fromJson(Map<String, dynamic>.from(r));
  } catch (_) {}
  return null;
}

/// Antes de iniciar turno. true = puede seguir. Si la empresa exige teléfonos registrados y este no lo está,
/// explica qué pasa y deja pedir el registro. Solo el inicio de turno; nunca pánico, login ni cierre de sesión.
Future<bool> ensurePhoneAllowed(BuildContext context, {String? siteId}) async {
  final st = await checkPhone(siteId: siteId);
  if (st == null || st.canStart) return true;
  if (!context.mounted) return false;
  if (st.status == 'pending') {
    await showDone(context,
        title: 'Esperando a su administrador',
        sub: 'Ya pidió el registro de este teléfono. Cuando su administrador lo apruebe, vuelva aquí y vuelva a intentarlo.',
        color: gOrange,
        icon: Icons.hourglass_top_rounded);
    return false;
  }
  final ask = await showDialog<bool>(
    context: context,
    builder: (ctx) => guardFrame(
      ctx,
      AlertDialog(
        title: const Text('Este teléfono no está registrado'),
        content: const Text('Este sitio solo permite iniciar turno o recibir el puesto desde teléfonos registrados. '
            'Pida el registro y su administrador lo aprueba. Mientras tanto, si hay una emergencia, el botón de pánico sigue funcionando.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ahora no')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Pedir registro')),
        ],
      ),
    ),
  );
  if (ask != true || !context.mounted) return false;
  try {
    final key = await PhoneId.get();
    // El pedido lleva la lista de preparación del teléfono (la misma del latido). Si le falta algo, el servidor
    // no lo acepta y dice qué: primero se prepara el teléfono (lo hace el supervisor al dejarlo en el sitio).
    final ready = await NativeAlarm.phoneReady();
    ready?.remove('autostart_auto');
    await supabase
        .rpc('phone_request', params: {'p_phone_key': key, if (ready != null) 'p_ready': ready})
        .timeout(const Duration(seconds: 8));
    if (context.mounted) {
      await showDone(context,
          title: 'Pedido enviado',
          sub: 'Avise a su administrador para que apruebe este teléfono. Después vuelva aquí y vuelva a intentarlo.',
          icon: Icons.send_rounded);
    }
  } on PostgrestException catch (e) {
    if (!context.mounted) return false;
    if (e.code == '22023' && e.message.startsWith('Falta preparar')) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => guardFrame(
          ctx,
          AlertDialog(
            title: const Text('Primero hay que preparar este teléfono'),
            content: Text('${serverText(e, 'Falta preparar este teléfono')}.\n\nSon permisos del teléfono: cada uno tiene un botón que abre la pantalla exacta '
                'y se marca solo al volver. Cuando estén todos, pida el registro otra vez.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ahora no')),
              FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Preparar ahora')),
            ],
          ),
        ),
      );
      if (go == true) reopenPhoneSetup();
      return false;
    }
    await showDone(context,
        title: 'No se pudo enviar el pedido',
        sub: serverText(e, 'Revise su conexión e intente de nuevo.'),
        color: gOrange,
        icon: Icons.error_outline_rounded);
  } catch (_) {
    if (context.mounted) {
      await showDone(context,
          title: 'No se pudo enviar el pedido',
          sub: 'Revise su conexión e intente de nuevo.',
          color: gOrange,
          icon: Icons.wifi_off_rounded);
    }
  }
  return false;
}
