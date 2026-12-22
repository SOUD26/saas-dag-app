import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:shared_preferences/shared_preferences.dart';

import '../place.dart';
import '../screens/guard/patrol_code.dart';
import '../supabase.dart';

/// QR de la entrada de los sitios sin GPS (contrato de turnos R18). Lo que se imprime es "DAGE1:<código>": un QR de ronda
/// (DAG1:) no sirve aquí. Qué QR vale y qué alerta sale lo decide el servidor; el teléfono solo sabe el md5, para comprobarlo
/// sin internet.
const entryPrefix = 'DAGE1:';

String entryPayload(String code) => '$entryPrefix$code';

/// Los sitios donde a esta persona le toca marcar con el QR: {sitio: md5 del código}. Queda guardado para trabajar sin señal.
class EntryQr {
  EntryQr._();

  static final ValueNotifier<Map<String, String>> sites = ValueNotifier(const {});
  static String? _uid;

  static String? hashFor(String? siteId) =>
      siteId == null || _uid != supabase.auth.currentUser?.id ? null : sites.value[siteId];

  /// Pregunta al servidor. Sin señal se queda lo último que se supo.
  static Future<void> load() async {
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (_uid != uid) {
      sites.value = _parse(jsonDecode(prefs.getString(_key(uid)) ?? '{}'));
      _uid = uid;
    }
    try {
      final r = await supabase.rpc('my_entry_qr').timeout(const Duration(seconds: 6));
      if (_uid != uid || r is! Map) return;
      final fresh = _parse(r);
      if (!mapEquals(fresh, sites.value)) sites.value = fresh;
      await prefs.setString(_key(uid), jsonEncode(fresh));
    } catch (e) {
      debugPrint('QR de la entrada: se usa lo último guardado ($e)');
    }
  }

  /// El servidor acaba de decir cuál es el QR vigente de ese sitio.
  static void know(String siteId, String hash) {
    _uid = supabase.auth.currentUser?.id;
    if (sites.value[siteId] != hash) sites.value = {...sites.value, siteId: hash};
  }

  static String _key(String uid) => 'entry_qr_$uid';
  static Map<String, String> _parse(Object? j) => {
        if (j is Map)
          for (final e in j.entries) '${e.key}': '${e.value}',
      };
}

/// Lo que la persona hizo en la entrada: leyó el QR ([code]) o no pudo ([photo] = foto de la entrada; null si la cámara falló).
class EntryProof {
  EntryProof({this.code, this.photo, DateTime? at}) : at = at ?? DateTime.now();
  final String? code;
  final String? photo;
  final DateTime at;

  /// Lo que se le manda al servidor. [now] = ubicación de este momento (o ninguna); [last] = la última que recordaba el teléfono.
  Map<String, dynamic> toJson(String id, {required Place now, required Place last}) => {
        'id': id,
        'at': at.toUtc().toIso8601String(),
        if (code != null) 'code': code,
        if (photo != null) 'photo': true,
        ..._whereJson(now, last),
      };
}

/// "Sigo en el puesto" en un sitio así: no hay entrada que escanear; va con su foto y la última ubicación del teléfono.
Map<String, dynamic> stayEntry({required Place now, required Place last}) => {'stay': true, ..._whereJson(now, last)};

Map<String, dynamic> _whereJson(Place now, Place last) {
  final fix = now.hasFix ? now : last;
  return {
    if (now.mocked == true) 'mocked': true,
    if (fix.hasFix && fix.at != null)
      'last': {'lat': fix.lat, 'lng': fix.lng, 'acc': fix.accuracyM, 'at': fix.at!.toUtc().toIso8601String()},
  };
}

/// ¿El GPS ya lo pone adentro, y no hace falta escanear? La regla es del servidor (private.fix_inside); aquí solo se decide si se
/// abre la cámara, y se dejan 5 m de margen para nunca saltarse el QR cuando el servidor sí lo va a pedir.
bool insideByGps(Place p, {double? lat, double? lng, num? radiusM}) =>
    p.hasFix &&
    lat != null &&
    lng != null &&
    p.mocked != true &&
    (p.accuracyM ?? 0) <= 100 &&
    Geolocator.distanceBetween(lat, lng, p.lat!, p.lng!) <= (radiusM ?? 100) - 5;

/// Código leído en la entrada, o null si no es un QR de entrada.
String? entryCodeFrom(String? raw) => qrCodeFrom(entryPrefix, raw);
