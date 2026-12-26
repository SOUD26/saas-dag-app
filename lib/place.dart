import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'errors/error_reporter.dart';
import 'screens/guard/readers.dart' show newId;
import 'supabase.dart';

/// Una lectura de ubicación con las dos marcas que la vuelven creíble o no:
/// precisión (m) y si el teléfono dice que la ubicación es simulada (GPS falso).
class Place {
  const Place({this.lat, this.lng, this.accuracyM, this.mocked, this.at});
  final double? lat;
  final double? lng;
  final double? accuracyM;
  final bool? mocked;
  final DateTime? at; // cuándo se tomó la lectura

  static const none = Place();

  bool get hasFix => lat != null && lng != null;

  /// Sin ubicación o con precisión peor a 100 m: no es prueba de presencia (el servidor también lo marca).
  bool get weak => !hasFix || (accuracyM ?? 0) > 100;

  factory Place.fromPosition(Position p) =>
      Place(lat: p.latitude, lng: p.longitude, accuracyM: p.accuracy, mocked: p.isMocked, at: p.timestamp);
}

const _fixKey = 'last_fix1';

/// La última posición buena queda en el teléfono: el SMS de pánico la lleva aunque el GPS ya esté apagado.
Future<void> rememberPlace(Place p) async {
  final at = p.at;
  if (!p.hasFix || at == null || p.mocked == true) return;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_fixKey, jsonEncode({'lat': p.lat, 'lng': p.lng, 'at': at.toUtc().toIso8601String()}));
  } catch (_) {}
}

Future<Place> rememberedPlace() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final m = jsonDecode(prefs.getString(_fixKey) ?? 'null');
    if (m is! Map) return Place.none;
    return Place(lat: (m['lat'] as num?)?.toDouble(), lng: (m['lng'] as num?)?.toDouble(), at: DateTime.tryParse('${m['at']}'));
  } catch (_) {
    return Place.none;
  }
}

/// Lee la ubicación ahora (sin pedir permisos nuevos). Nunca lanza: sin permiso o sin GPS devuelve [Place.none].
/// Con [quiet] (pánico y registros) Android no puede abrir su ventana de "active la ubicación" encima de la app.
Future<Place> readPlace(
    {Duration limit = const Duration(seconds: 8), LocationAccuracy accuracy = LocationAccuracy.high, bool quiet = false}) async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return Place.none;
    // Con el GPS apagado no se pide la posición: pedirla es lo que abre la ventana de Google.
    if (!await Geolocator.isLocationServiceEnabled()) return await _lastKnown();
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    final p = await Geolocator.getCurrentPosition(
        locationSettings: quiet && android
            ? AndroidSettings(accuracy: accuracy, timeLimit: limit, forceLocationManager: true)
            : LocationSettings(accuracy: accuracy, timeLimit: limit));
    final place = Place.fromPosition(p);
    unawaited(rememberPlace(place));
    return place;
  } catch (_) {
    return await _lastKnown();
  }
}

/// La última ubicación que el teléfono recuerda, aunque sea vieja (trae su hora). No prueba dónde está ahora.
Future<Place> lastKnownPlace() async {
  final p = await _lastKnown();
  return p.hasFix && p.mocked != true ? p : rememberedPlace();
}

Future<Place> _lastKnown() async {
  try {
    final p = await Geolocator.getLastKnownPosition();
    return p == null ? Place.none : Place.fromPosition(p);
  } catch (_) {
    return Place.none;
  }
}

/// Evidencia de ubicación para quien trabaja con señal (supervisor, administrador): se manda directo y sin esperar.
/// Si falla se ignora: es un extra, nunca estorba al registro principal.
Future<void> sendPlaceEvidence(String kind, String refId, Place pos, {String? siteId}) async {
  try {
    await supabase.rpc('record_location_evidence', params: {
      'p_id': newId(),
      'p_kind': kind,
      'p_ref_id': refId,
      'p_site_id': siteId,
      'p_lat': pos.lat,
      'p_lng': pos.lng,
      'p_accuracy_m': pos.accuracyM,
      'p_is_mocked': pos.mocked,
      'p_happened_at': DateTime.now().toUtc().toIso8601String(),
    }).timeout(const Duration(seconds: 8));
  } catch (e, st) {
    ErrorReporter.reportUnlessOffline(e, st, area: 'evidencia');
  }
}
