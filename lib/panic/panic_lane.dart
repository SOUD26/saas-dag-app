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

/// El único "no" definitivo del servidor a un pánico (el mismo criterio que `PanicLaneRule.answer` en Android).
/// Cualquier otro error es pasajero: el pánico se sigue intentando.
bool panicRefusedForever(String? code) => code == '22023';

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
    this.onlyWhileOpen = false,
    this.attendedName = '',
  });

  /// Recién presionado. En la web no hay mensaje de texto de respaldo: se dice desde el primer segundo.
  /// [onlyWhileOpen] = lo manda la app misma (no el servicio de Android): si se cierra, deja de intentarse.
  factory PanicProgress.start(DateTime at, {bool onlyWhileOpen = false, bool? canSms}) => PanicProgress(
        pressedAt: at,
        smsFail: canSms ?? NativeAlarm.available ? '' : 'web',
        onlyWhileOpen: onlyWhileOpen,
      );

  final DateTime pressedAt;

  /// El servidor lo recibió (hora de este teléfono).
  final DateTime? receivedAt;

  /// Android confirmó que el SMS salió.
  final DateTime? smsAt;
  final int smsCount;
  final bool smsSending;

  /// '' | 'linea' (sin señal de llamadas) | 'permiso' | 'numeros' | 'web' (no existe en el navegador) | 'otro'
  final String smsFail;

  /// El servidor lo rechazó para siempre (por ejemplo, se presionó con la cuenta desactivada).
  final bool refused;

  /// La llave del teléfono ya no vale: lo manda la app con la sesión.
  final bool keyBad;
  final String serverMessage;
  final bool online;

  /// Solo se sigue intentando mientras la app esté abierta (cola de la app, no el servicio de Android).
  final bool onlyWhileOpen;

  /// Quién lo atiende, si el carril del teléfono lo supo (sirve sin sesión). Vacío = no se sabe.
  final String attendedName;

  bool get received => receivedAt != null;

  PanicProgress copyWith({
    DateTime? receivedAt,
    bool? refused,
    String? serverMessage,
    DateTime? smsAt,
    int? smsCount,
    bool? smsSending,
    String? smsFail,
    bool? onlyWhileOpen,
  }) =>
      PanicProgress(
        pressedAt: pressedAt,
        receivedAt: receivedAt ?? this.receivedAt,
        smsAt: smsAt ?? this.smsAt,
        smsCount: smsCount ?? this.smsCount,
        smsSending: smsSending ?? this.smsSending,
        smsFail: smsFail ?? this.smsFail,
        refused: refused ?? this.refused,
        keyBad: keyBad,
        serverMessage: serverMessage ?? this.serverMessage,
        online: online,
        onlyWhileOpen: onlyWhileOpen ?? this.onlyWhileOpen,
        attendedName: attendedName,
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
      attendedName: (m['attended_name'] as String?) ?? '',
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

  /// Qué pasó y qué hacer, en pocas frases.
  String get detail {
    if (received || refused || !onlyWhileOpen) return _detail;
    return '$_detail No cierre la ${smsFail == 'web' ? 'página' : 'app'}: si se cierra, deja de intentarse.';
  }

  /// Lo que se dice al marcar "fue un error": solo afirma que salió si consta.
  String get cancelledText {
    if (refused) return 'El sistema no aceptó el pánico: no salió. Si sigue en peligro, llame.';
    return received
        ? 'El pánico ya había salido. Se lo van a confirmar con usted; si sigue en peligro, llame.'
        : 'El pánico todavía no ha llegado: sale igual, con la nota de que usted dice que fue un error. Si sigue en peligro, llame.';
  }

  String get _detail {
    if (refused) {
      return '${serverMessage.isEmpty ? 'El sistema no aceptó el pánico.' : serverMessage} Llame ahora: las llamadas sí funcionan.';
    }
    final sms = smsAt == null ? '' : 'Mensaje enviado a las ${timeOf(smsAt!)} a $_people.';
    if (received) {
      return 'El sistema lo recibió a las ${timeOf(receivedAt!)}.${sms.isEmpty ? '' : ' $sms'} '
          '${attendedName.isEmpty ? 'Aquí verá quién lo atiende.' : 'Lo atiende $attendedName.'} Póngase a salvo y llame si puede.';
    }
    if (smsAt != null) return '$sms Por internet todavía no llega: se sigue intentando solo. Llame si puede.';
    if (smsSending) return 'No llega por internet: está saliendo un mensaje de texto a quienes pueden ayudarle.';
    switch (smsFail) {
      case 'linea':
        return 'El teléfono no tiene internet ni señal de llamadas (¿modo avión?). Se sigue intentando solo. '
            'Busque señal o pida ayuda a quien tenga cerca.';
      case 'permiso':
        return 'Por internet todavía no llega y este teléfono no tiene permiso para mandar mensajes. Se sigue intentando solo. Llame ahora.';
      case 'numeros':
        return 'Por internet todavía no llega y este teléfono no tiene guardados los números para el mensaje. Se sigue intentando solo. Llame ahora.';
      case 'web':
        return 'Todavía no llega al sistema: se sigue intentando solo. Aquí no hay mensaje de texto de respaldo: llame ahora.';
      case 'otro':
        return 'Por internet todavía no llega y el mensaje de texto no pudo salir. Se sigue intentando solo. Llame ahora.';
    }
    return online
        ? 'Todavía no llega al sistema: se sigue intentando solo.'
        : 'No hay internet: se intenta por mensaje de texto y se sigue intentando solo.';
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
          'uid': uid,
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

  /// Con la llave rechazada el carril no puede preguntar si ya atienden el pánico, y a los 2 min mandaría un SMS
  /// "Sin atender" falso. Mientras la app viva, pregunta ella ([attended], con la sesión) y se lo dice.
  static Future<void> watchAttended(String id, DateTime pressedAt, Future<bool> Function() attended,
      {Duration every = const Duration(seconds: 10)}) async {
    while (DateTime.now().difference(pressedAt) < const Duration(minutes: 3)) {
      try {
        if (await attended()) {
          await _call<bool>('panicLaneMarkAttended', {'id': id});
          return;
        }
      } catch (_) {
        // sin señal: se vuelve a preguntar; si no se logra, el SMS sale (mejor de más que de menos)
      }
      await Future<void>.delayed(every);
    }
  }

  /// La app lo mandó con la sesión y el servidor dijo que no para siempre.
  static Future<void> markRefused(String id, String message) async =>
      _call<bool>('panicLaneMarkRefused', {'id': id, 'message': message});

  /// Al abrir la app o volver a ella: los pánicos de [uid] cuya llave rechazó el servidor (quizá con la app
  /// cerrada, cuando nadie más podía mandarlos) se entregan a [send], que los manda con la sesión.
  /// [handled] = ya los lleva la app (la pantalla que los sigue, o su cola).
  static Future<void> recover(
    String uid, {
    required bool Function(String id) handled,
    required Future<void> Function(Map<String, dynamic> params, DateTime pressedAt) send,
  }) async {
    final rows = await _call<List<Object?>>('panicLaneNeedingApp', {'uid': uid}) ?? const [];
    for (final m in rows.whereType<Map<Object?, Object?>>()) {
      final id = m['id'] as String;
      if (handled(id)) continue;
      final at = DateTime.fromMillisecondsSinceEpoch(m['pressed_at'] as int);
      await send({
        'p_id': id,
        'p_site_id': m['site_id'],
        'p_post_id': m['post_id'],
        'p_lat': m['lat'],
        'p_lng': m['lng'],
        'p_happened_at': at.toUtc().toIso8601String(),
      }, at);
    }
  }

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
