import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart' show NativeAlarm;
import '../supabase.dart';
import '../util/clock.dart';
import 'panic_sms.dart';
import 'panic_ticket.dart';

/// Cómo va un pánico presionado, con lo que DE VERDAD pasó: el servidor contestó, Android confirmó el SMS.
/// La pantalla solo dice "recibido" o "mensaje enviado" cuando esto lo dice (antes decía "PÁNICO ENVIADO" al tocar).
@immutable
class PanicProgress {
  const PanicProgress({
    required this.pressedAt,
    this.receivedAt,
    this.smsAt,
    this.smsCount = 0,
    this.smsSending = false,
    this.smsFail = '',
    this.refused = false,
    this.keyBad = false,
    this.serverMessage = '',
    this.online = true,
  });

  final DateTime pressedAt;

  /// El servidor lo recibió (hora de este teléfono).
  final DateTime? receivedAt;

  /// Android confirmó que el SMS salió.
  final DateTime? smsAt;
  final int smsCount;
  final bool smsSending;

  /// '' | 'linea' (sin señal de llamadas) | 'permiso' | 'numeros' | 'otro'
  final String smsFail;

  /// El servidor lo rechazó para siempre (por ejemplo, se presionó con la cuenta desactivada).
  final bool refused;

  /// La llave del teléfono ya no vale: lo manda la app con la sesión.
  final bool keyBad;
  final String serverMessage;
  final bool online;

  bool get received => receivedAt != null;

  PanicProgress copyWith({DateTime? receivedAt, bool? refused, String? serverMessage}) => PanicProgress(
        pressedAt: pressedAt,
        receivedAt: receivedAt ?? this.receivedAt,
        smsAt: smsAt,
        smsCount: smsCount,
        smsSending: smsSending,
        smsFail: smsFail,
        refused: refused ?? this.refused,
        keyBad: keyBad,
        serverMessage: serverMessage ?? this.serverMessage,
        online: online,
      );

  static PanicProgress fromNative(Map<Object?, Object?> m, {required DateTime fallbackPressed}) {
    DateTime? at(Object? ms) => ms is int && ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    return PanicProgress(
      pressedAt: at(m['pressed_at']) ?? fallbackPressed,
      receivedAt: at(m['sent_at']),
      smsAt: at(m['sms_at']),
      smsCount: (m['sms_count'] as int?) ?? 0,
      smsSending: m['sms_sending'] == true,
      smsFail: (m['sms_fail'] as String?) ?? '',
      refused: m['refused'] == true,
      keyBad: m['key_bad'] == true,
      serverMessage: (m['server_message'] as String?) ?? '',
      online: m['online'] != false,
    );
  }

  String get _people => '$smsCount ${smsCount == 1 ? 'persona' : 'personas'}';

  /// Título corto en mayúsculas para la pantalla roja.
  String get title {
    if (refused) return 'NO SE PUDO ENVIAR';
    if (received) return 'PÁNICO RECIBIDO';
    if (smsAt != null) return 'MENSAJE ENVIADO';
    if (smsSending) return 'ENVIANDO POR MENSAJE…';
    if (smsFail == 'linea') return 'SIN SEÑAL: NO HA SALIDO';
    return 'ENVIANDO PÁNICO…';
  }

  /// Qué pasó y qué hacer, en una o dos frases.
  String get detail {
    if (refused) {
      return '${serverMessage.isEmpty ? 'El sistema no aceptó el pánico.' : serverMessage} Llame ahora: las llamadas sí funcionan.';
    }
    final sms = smsAt == null ? '' : 'Mensaje enviado a las ${timeOf(smsAt!)} a $_people.';
    if (received) {
      return 'El sistema lo recibió a las ${timeOf(receivedAt!)}.${sms.isEmpty ? '' : ' $sms'} '
          'Aquí verá quién lo atiende. Póngase a salvo y llame si puede.';
    }
    if (smsAt != null) return '$sms Por internet todavía no llega: se sigue intentando solo. Llame si puede.';
    if (smsSending) return 'No llega por internet: está saliendo un mensaje de texto a su supervisor, a la central y a la administración.';
    switch (smsFail) {
      case 'linea':
        return 'El teléfono no tiene internet ni señal de llamadas (¿modo avión?). Se sigue intentando solo. '
            'Busque señal o pida ayuda a quien tenga cerca.';
      case 'permiso':
        return 'Por internet todavía no llega y este teléfono no tiene permiso para mandar mensajes. Se sigue intentando solo. Llame ahora.';
      case 'numeros':
        return 'Por internet todavía no llega y este teléfono no tiene guardados los números para el mensaje. Se sigue intentando solo. Llame ahora.';
      case 'otro':
        return 'Por internet todavía no llega y el mensaje de texto no pudo salir. Se sigue intentando solo. Llame ahora.';
    }
    return online
        ? 'Todavía no llega al sistema: se sigue intentando solo.'
        : 'No hay internet: sale un mensaje de texto y se sigue intentando solo.';
  }
}

/// Puente con el carril propio del pánico en Android (`PanicLaneService`): el pánico del guarda no pasa por la
/// cola de registros, no necesita sesión (va con la llave del teléfono) y sigue saliendo aunque la app se cierre.
/// En la web, o si este teléfono todavía no tiene llave, `fire` devuelve false y quien llama usa la sesión.
class PanicLane {
  PanicLane._();

  static const _ch = MethodChannel('saasdag/alarm');
  static const _infoKey = 'panic_lane_info_v1';

  static Future<T?> _call<T>(String method, [Map<String, Object?>? args]) async {
    if (!NativeAlarm.available) return null;
    try {
      return await _ch.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null; // APK anterior o pruebas sin Android
    } on PlatformException catch (e, st) {
      ErrorReporter.report(e, st, area: 'carril-panico');
      return null;
    }
  }

  /// Entrega al carril la llave del teléfono (la misma del latido). Sin llave todavía, el carril queda apagado.
  static Future<bool> configure(String uid) async {
    final ticket = await PanicTicket.tokenFor(uid);
    return await _call<bool>('panicLaneConfig', {
          'ticket': ticket,
          'url': AppConfig.supabaseUrl,
          'key': AppConfig.supabaseKey,
        }) ??
        false;
  }

  /// Con señal: guarda en el teléfono a qué sitio va el pánico y a quién va el SMS (toda la cadena).
  /// La regla vive en el servidor (`panic_lane_info`); aquí solo se guarda su respuesta.
  static Future<void> warm(String uid, {String? siteId}) async {
    try {
      final r = await supabase.rpc('panic_lane_info', params: {'p_site': siteId}).timeout(const Duration(seconds: 8));
      final m = Map<String, dynamic>.from(r as Map);
      final numbers = <String>{
        for (final c in (m['contacts'] as List? ?? const []))
          if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
      }.toList();
      await (await SharedPreferences.getInstance()).setString(_infoKey, jsonEncode({'uid': uid, ...m}));
      await _call<bool>('panicLaneContacts', {'numbers': numbers});
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'carril-panico-contactos'); // queda lo guardado antes
    }
  }

  /// Lo último que dijo el servidor para este guarda: {site_id, site_name, contacts}.
  static Future<Map<String, dynamic>> remembered(String uid) async {
    try {
      final m = jsonDecode((await SharedPreferences.getInstance()).getString(_infoKey) ?? '{}') as Map;
      return m['uid'] == uid ? Map<String, dynamic>.from(m) : const {};
    } catch (_) {
      return const {};
    }
  }

  /// Presionado: queda guardado en el carril y sale por él. false = este teléfono no tiene carril (web, sin llave).
  static Future<bool> fire({
    required String uid,
    required String id,
    required String? siteId,
    required String? postId,
    required Place pos,
    required String senderName,
    required String? senderPhone,
    required String siteName,
    required bool noSession,
  }) async {
    if (!NativeAlarm.available) return false;
    if (!await configure(uid)) return false;
    final now = DateTime.now();
    final place = pos.hasFix ? pos : await rememberedPlace();
    String text(bool queued) =>
        panicSmsText(name: senderName, site: siteName, start: now, queued: queued, pos: place, now: now, phone: senderPhone);
    return await _call<bool>('panicLaneFire', {
          'id': id,
          'site_id': siteId,
          'post_id': postId,
          'lat': pos.lat,
          'lng': pos.lng,
          'no_session': noSession,
          'sms_not_received': text(true),
          'sms_unattended': text(false),
        }) ??
        false;
  }

  static Future<PanicProgress?> status(String id, {required DateTime pressedAt}) async {
    final m = await _call<Map<Object?, Object?>>('panicLaneStatus', {'id': id});
    return m == null ? null : PanicProgress.fromNative(m, fallbackPressed: pressedAt);
  }

  /// "Fue un error": el pánico sigue saliendo; solo se evita el SMS.
  static Future<void> cancel(String id) async => _call<bool>('panicLaneCancel', {'id': id});

  /// La app lo mandó con la sesión: el carril deja de insistir con ese pánico.
  static Future<void> markSent(String id) async => _call<bool>('panicLaneMarkSent', {'id': id});

  /// Al abrir la app: si quedó un pánico a medias, el carril sigue con él.
  static Future<void> resume() async => _call<bool>('panicLaneResume');

  /// Mantiene [progress] al día con el estado real mientras alguien lo mira (cada segundo). Se detiene con [stop].
  /// [onKeyBad] se llama una vez si el carril no pudo mandarlo con su llave: la app lo manda con la sesión.
  static Timer follow(String id, ValueNotifier<PanicProgress> progress, {Future<void> Function()? onKeyBad, VoidCallback? onReceived}) {
    var keyBadSeen = false;
    var receivedSeen = false;
    Future<void> tick() async {
      final p = await status(id, pressedAt: progress.value.pressedAt);
      if (p == null) return;
      // Lo que la app ya logró por su cuenta (envío con sesión) no se pierde.
      progress.value = p.received || !progress.value.received ? p : p.copyWith(receivedAt: progress.value.receivedAt);
      if (p.received && !receivedSeen) {
        receivedSeen = true;
        onReceived?.call();
      }
      if (p.keyBad && !p.received && !keyBadSeen) {
        keyBadSeen = true;
        await onKeyBad?.call();
      }
    }

    unawaited(tick());
    return Timer.periodic(const Duration(seconds: 1), (_) => unawaited(tick()));
  }
}
