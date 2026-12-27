import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../config.dart';
import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart' show NativeAlarm;
import '../supabase.dart';
import '../util/clock.dart';
import 'fresh_contacts.dart';
import 'panic_sms.dart';
import 'panic_ticket.dart';

/// El único "no" definitivo del servidor a un pánico (el mismo criterio que `PanicLaneRule.answer` en Android).
/// Cualquier otro error es pasajero: el pánico se sigue intentando.
bool panicRefusedForever(String? code) => code == '22023';

/// Cómo se cuenta el SMS de respaldo, igual para quien presionó y para quien ve el caso. Que la red no confirme no es que
/// no llegó (el 2026-12-22 llegaron 3 y la red solo confirmó 1): se dicen los dos números. Tampoco se calla a los demás, y
/// cada grupo con su nombre: [missing] = con seguridad no les ha salido; [sending] = está saliendo; [unknown] = no se sabe.
/// La cuenta la hace el teléfono (`PanicLaneRule.tally`); aquí solo se dice.
String panicSmsCount({required int ok, required int sent, int sending = 0, int missing = 0, int unknown = 0}) => [
      if (sent > 0) 'enviado a $sent, confirmado a $ok',
      if (sent == 0 && missing > 0 && sending + unknown == 0) 'no ha salido',
      if (missing > 0) missing == 1 ? 'falta 1' : 'faltan $missing',
      if (sending > 0) '$sending saliendo',
      if (unknown > 0) '$unknown sin saber si salió',
    ].join(', ');

/// Cómo va un pánico presionado, con lo que DE VERDAD pasó: el servidor contestó, Android confirmó el SMS.
/// La pantalla solo dice "recibido" o "mensaje enviado" cuando esto lo dice (antes decía "PÁNICO ENVIADO" al tocar).
@immutable
class PanicProgress {
  const PanicProgress({
    required this.pressedAt,
    this.receivedAt,
    this.smsAt,
    this.smsOk = 0,
    this.smsSent = 0,
    this.smsMissing = 0,
    this.smsNoLine = 0,
    this.smsUnknown = 0,
    this.smsRev = 0,
    this.smsTelling = false,
    this.smsSending = 0,
    this.smsPending = false,
    this.smsRetrying = false,
    this.smsFail = '',
    this.refused = false,
    this.keyBad = false,
    this.noSession = false,
    this.serverMessage = '',
    this.online = true,
    this.onlyWhileOpen = false,
    this.attendedName = '',
    this.closed = false,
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

  /// Hora del primer SMS que la red confirmó.
  final DateTime? smsAt;

  /// A cuántos números se les confirmó, y a cuántos se les mandó.
  final int smsOk;
  final int smsSent;

  /// A cuántos no les ha salido con seguridad, y cuántos de esos por falta de línea.
  final int smsMissing;
  final int smsNoLine;

  /// De cuántos no se sabe si salió (la app murió justo al entregarlo).
  final int smsUnknown;

  /// Número de orden de la cuenta: el servidor se queda con la última aunque dos lleguen cruzadas.
  final int smsRev;

  /// La cuenta ya se le puede decir al caso (lo decide el teléfono, `PanicLaneRule.Tally.telling`).
  final bool smsTelling;

  /// A cuántos les está saliendo: la red todavía no contesta.
  final int smsSending;

  /// Queda algo por esperar del SMS (alguno por mandar, por repetir o sin respuesta): hay que seguir pendiente de él.
  /// No sirve para armar las palabras; para eso están los grupos de la cuenta.
  final bool smsPending;

  /// A quien no tenía línea se le sigue intentando; pasado el tiempo, o si ya atienden, no.
  final bool smsRetrying;

  /// '' | 'linea' (sin señal de llamadas) | 'permiso' | 'numeros' | 'web' (no existe en el navegador) | 'otro'
  final String smsFail;

  /// El servidor lo rechazó para siempre (por ejemplo, se presionó con la cuenta desactivada).
  final bool refused;

  /// El servidor no acepta la llave del teléfono: lo manda la app con la sesión.
  final bool keyBad;

  /// Se apretó en la pantalla de entrar, con la sesión cerrada por el servidor: solo puede salir con la llave.
  final bool noSession;

  /// La llave no vale y no hay sesión: nadie más puede mandarlo. No ha entrado, y se dice.
  bool get needsUser => keyBad && noSession && !received && !refused;
  final String serverMessage;
  final bool online;

  /// Solo se sigue intentando mientras la app esté abierta (cola de la app, no el servicio de Android).
  final bool onlyWhileOpen;

  /// Quién lo atiende, si el carril del teléfono lo supo (sirve sin sesión). Vacío = no se sabe.
  final String attendedName;

  /// El caso ya se cerró, si el carril del teléfono lo supo.
  final bool closed;

  bool get received => receivedAt != null;

  PanicProgress copyWith({
    DateTime? receivedAt,
    bool? refused,
    bool? keyBad,
    bool? noSession,
    String? serverMessage,
    String? smsFail,
    bool? onlyWhileOpen,
  }) =>
      PanicProgress(
        pressedAt: pressedAt,
        receivedAt: receivedAt ?? this.receivedAt,
        smsAt: smsAt,
        smsOk: smsOk,
        smsSent: smsSent,
        smsMissing: smsMissing,
        smsNoLine: smsNoLine,
        smsUnknown: smsUnknown,
        smsRev: smsRev,
        smsTelling: smsTelling,
        smsSending: smsSending,
        smsPending: smsPending,
        smsRetrying: smsRetrying,
        smsFail: smsFail ?? this.smsFail,
        refused: refused ?? this.refused,
        keyBad: keyBad ?? this.keyBad,
        noSession: noSession ?? this.noSession,
        serverMessage: serverMessage ?? this.serverMessage,
        online: online,
        onlyWhileOpen: onlyWhileOpen ?? this.onlyWhileOpen,
        attendedName: attendedName,
        closed: closed,
      );

  /// Lo del SMS sale de [p] (el teléfono); lo demás se queda como está (lo lleva la app).
  PanicProgress withSmsOf(PanicProgress p) => PanicProgress(
        pressedAt: pressedAt,
        receivedAt: receivedAt,
        smsAt: p.smsAt,
        smsOk: p.smsOk,
        smsSent: p.smsSent,
        smsMissing: p.smsMissing,
        smsNoLine: p.smsNoLine,
        smsUnknown: p.smsUnknown,
        smsRev: p.smsRev,
        smsTelling: p.smsTelling,
        smsSending: p.smsSending,
        smsPending: p.smsPending,
        smsRetrying: p.smsRetrying,
        smsFail: p.smsFail,
        refused: refused,
        keyBad: keyBad,
        noSession: noSession,
        serverMessage: serverMessage,
        online: online,
        onlyWhileOpen: onlyWhileOpen,
        attendedName: attendedName,
        closed: closed,
      );

  static PanicProgress fromNative(Map<Object?, Object?> m, {required DateTime fallbackPressed}) {
    DateTime? at(Object? ms) => ms is int && ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
    return PanicProgress(
      pressedAt: at(m['pressed_at']) ?? fallbackPressed,
      receivedAt: at(m['sent_at']),
      smsAt: at(m['sms_at']),
      smsOk: (m['sms_ok'] as int?) ?? 0,
      smsSent: (m['sms_sent'] as int?) ?? 0,
      smsMissing: (m['sms_missing'] as int?) ?? 0,
      smsNoLine: (m['sms_no_line'] as int?) ?? 0,
      smsUnknown: (m['sms_unknown'] as int?) ?? 0,
      smsRev: (m['sms_rev'] as int?) ?? 0,
      smsTelling: m['sms_telling'] == true,
      smsSending: (m['sms_sending'] as int?) ?? 0,
      smsPending: m['sms_pending'] == true,
      smsRetrying: m['sms_retrying'] == true,
      smsFail: (m['sms_fail'] as String?) ?? '',
      refused: m['refused'] == true,
      keyBad: m['key_bad'] == true,
      serverMessage: (m['server_message'] as String?) ?? '',
      online: m['online'] != false,
      attendedName: (m['attended_name'] as String?) ?? '',
      closed: m['closed'] == true,
    );
  }

  /// "Mensaje de texto: enviado a 1, confirmado a 1, faltan 2 (no hay línea, se sigue intentando)." Mientras nadie
  /// confirma y todavía están saliendo, no se cuenta: pueden resultar "sin línea".
  String get _sms {
    if (smsOk == 0 && smsSending > 0) return '';
    final count = panicSmsCount(ok: smsOk, sent: smsSent, sending: smsSending, missing: smsMissing, unknown: smsUnknown);
    if (count.isEmpty) return '';
    final why = smsNoLine == 0 ? '' : (smsRetrying ? ' (no hay línea, se sigue intentando)' : ' (no hubo línea)');
    return 'Mensaje de texto: $count$why.'
        '${smsOk > 0 && smsOk < smsSent ? ' La red no siempre avisa aunque el mensaje llegue.' : ''}';
  }

  /// Título corto en mayúsculas para la pantalla roja.
  String get title {
    if (refused) return 'NO SE PUDO ENVIAR';
    if (received) return 'PÁNICO RECIBIDO';
    if (smsOk > 0) return 'MENSAJE ENVIADO';
    if (needsUser) return 'EL PÁNICO NO HA ENTRADO AL SISTEMA';
    if (smsSending > 0) return 'ENVIANDO POR MENSAJE…';
    if (smsFail == 'linea') return 'SIN SEÑAL: NO HA SALIDO';
    if (smsSent + smsUnknown > 0) return 'MENSAJE SIN CONFIRMAR';
    return 'ENVIANDO PÁNICO…';
  }

  /// Qué pasó y qué hacer, en pocas frases.
  String get detail {
    if (received || refused || needsUser || !onlyWhileOpen) return _detail;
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
    final sms = _sms;
    if (received) {
      return 'El sistema lo recibió a las ${timeOf(receivedAt!)}.${sms.isEmpty ? '' : ' $sms'} '
          '${attendedName.isEmpty ? 'Aquí verá quién lo atiende.' : 'Lo atiende $attendedName.'} Póngase a salvo y llame si puede.';
    }
    if (smsOk > 0) return '$sms Por internet todavía no llega: se sigue intentando solo. Llame si puede.';
    if (needsUser) {
      return 'Por ahora este teléfono no puede mandarlo sin su usuario. Llame ahora: las llamadas sí funcionan. '
          'Si puede, entre con su usuario y sale solo.';
    }
    if (smsSending > 0) return 'No llega por internet: está saliendo un mensaje de texto a quienes pueden ayudarle.';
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
        return 'Por internet todavía no llega y la red no confirma el mensaje de texto. ${sms.isEmpty ? '' : '$sms '}'
            'Se sigue intentando solo. Llame ahora.';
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

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String? siteId) readInfo = _readInfo;

  static Future<Map<String, dynamic>> _readInfo(String? siteId) async => Map<String, dynamic>.from(
      await supabase.rpc('panic_lane_info', params: {'p_site': siteId}).timeout(const Duration(seconds: 8)) as Map);

  /// Con señal: guarda en el teléfono a qué sitio va el pánico y a quién va el SMS (toda la cadena).
  /// La regla vive en el servidor (`panic_lane_info`); aquí solo se guarda su respuesta. false = no se pudo.
  static Future<bool> warm(String uid, {String? siteId}) async {
    try {
      final m = await readInfo(siteId);
      final numbers = <String>{
        for (final c in (m['contacts'] as List? ?? const []))
          if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
      }.toList();
      await (await SharedPreferences.getInstance()).setString(_infoKey, jsonEncode({'uid': uid, ...m}));
      await _call<bool>('panicLaneContacts', {'numbers': numbers});
      return true;
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'carril-panico-contactos'); // queda lo guardado antes
      return false;
    }
  }

  static final _fresh = FreshContacts();

  /// Renueva la lista si está vieja (`FreshContacts`), o ya con [force].
  static Future<void> keepFresh(String uid, {String? siteId, bool force = false}) =>
      _fresh.keep('$uid/$siteId', () => warm(uid, siteId: siteId), force: force);

  // ───── SMS de un pánico que manda la app (supervisor, o guarda sin llave) ─────

  /// El teléfono lleva el SMS: a quién se le mandó, a quién se le confirmó y a quién repetirle por falta de línea.
  /// [text] mientras el pánico no llega al sistema;
  /// [textReceived] cuando ya llegó y nadie lo atiende. false = no se pudo guardar en el teléfono.
  static Future<bool> startSms(
          {required String id, required DateTime pressedAt, required List<String> numbers, required String text, required String textReceived}) async =>
      await _call<bool>('panicSmsStart', {
        'id': id,
        'pressed_at': pressedAt.millisecondsSinceEpoch,
        'numbers': numbers,
        'text': text,
        'text_received': textReceived,
      }) ??
      false;

  /// Lo que habla con el servidor, separado para poder probarlo sin él.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function(String id) readPanic = _readPanic;
  @visibleForTesting
  static Future<void> Function(String id, PanicProgress p) reportSms = _reportSms;
  @visibleForTesting
  static Duration smsLook = const Duration(seconds: 1), smsAsk = const Duration(seconds: 10);

  static Future<Map<String, dynamic>?> _readPanic(String id) =>
      supabase.from('panic_events').select('attended_at, closed_at').eq('id', id).maybeSingle().timeout(const Duration(seconds: 8));

  static Future<void> _reportSms(String id, PanicProgress p) => supabase.rpc('panic_sms_report', params: {
        'p_id': id,
        'p_confirmed': p.smsOk,
        'p_total': p.smsSent,
        'p_sending': p.smsSending,
        'p_missing': p.smsMissing,
        'p_unknown': p.smsUnknown,
        'p_rev': p.smsRev,
        'p_at': p.smsAt?.toUtc().toIso8601String(),
      }).timeout(const Duration(seconds: 8));

  static final Set<String> _following = {};

  /// Sigue ese SMS mientras la app viva: cuenta en [onSms] lo que confirma la red, avisa al teléfono en cuanto alguien
  /// atiende el pánico (para que no mande los que faltan por no tener línea) y le dice la cuenta al caso. Termina solo; el mismo pánico no se sigue dos veces.
  /// [received] = la app ya sabe que llegó al sistema (si no, lo dice el servidor al preguntarle).
  static Future<void> followSms(String id, DateTime pressedAt, {void Function(PanicProgress p)? onSms, bool Function()? received}) async {
    if (!_following.add(id)) return;
    try {
      await _followSms(id, pressedAt, onSms, received);
    } finally {
      _following.remove(id);
    }
  }

  static Future<void> _followSms(
      String id, DateTime pressedAt, void Function(PanicProgress p)? onSms, bool Function()? received) async {
    final until = DateTime.now().add(const Duration(minutes: 12));
    var inSystem = false, attended = false;
    var told = '';
    var asking = false, telling = false;
    final failed = <String>{}; // cada error se informa una vez, no cada 10 s

    void note(Object e, StackTrace st, String area) {
      if (e is PostgrestException && failed.add('$area ${e.code}')) ErrorReporter.report(e, st, area: area);
      // Lo demás es sin señal: se vuelve a intentar en la siguiente vuelta.
    }

    Future<void> arrived() async {
      if (inSystem) return;
      inSystem = true;
      await markSent(id);
    }

    // El freno: nada más puede atrasarlo ni impedirlo (revisión del PR 191, F1).
    Future<void> ask() async {
      asking = true;
      try {
        if (received?.call() ?? false) await arrived();
        final r = await readPanic(id);
        if (r == null) return;
        await arrived();
        if (r['attended_at'] == null && r['closed_at'] == null) return;
        attended = true;
        await _call<bool>('panicLaneMarkAttended', {'id': id});
      } catch (e, st) {
        note(e, st, 'panico-sms-atendido');
      } finally {
        asking = false;
      }
    }

    // La cuenta para el caso: solo una anotación, va aparte.
    Future<void> tell(PanicProgress p, String count) async {
      telling = true;
      try {
        await reportSms(id, p);
        told = count;
      } catch (e, st) {
        note(e, st, 'panico-sms-cuenta');
        if (e is PostgrestException && (e.code == '42501' || e.code == '22023')) told = count; // no cambia por insistir
      } finally {
        telling = false;
      }
    }

    var next = DateTime.now();
    while (DateTime.now().isBefore(until)) {
      final p = await status(id, pressedAt: pressedAt);
      if (p == null) return;
      onSms?.call(p);
      final count = '${p.smsOk}/${p.smsSent}/${p.smsSending}/${p.smsMissing}/${p.smsUnknown}';
      if (!DateTime.now().isBefore(next)) {
        next = DateTime.now().add(smsAsk);
        if (!attended && !asking) unawaited(ask());
        if (inSystem && !telling && p.smsTelling && count != told) unawaited(tell(p, count));
      }
      if (!p.smsPending && inSystem && (!p.smsTelling || count == told)) return;
      await Future<void>.delayed(smsLook);
    }
  }

  /// Al abrir la app: los SMS que ella había pedido y el teléfono siguió mandando solo se vuelven a seguir. Sin esto nadie
  /// le decía al teléfono que ya atienden el pánico (revisión del PR 191, F2).
  static Future<void> resumeSms() async {
    final rows = await _call<List<Object?>>('panicSmsPending') ?? const [];
    for (final m in rows.whereType<Map<Object?, Object?>>()) {
      unawaited(followSms(m['id'] as String, DateTime.fromMillisecondsSinceEpoch(m['pressed_at'] as int)));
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
      final p = (await status(id, pressedAt: progress.value.pressedAt))?.copyWith(noSession: progress.value.noSession);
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
