import 'dart:async';

import 'package:geolocator/geolocator.dart';

import 'errors/error_reporter.dart';
import 'screens/guard/readers.dart' show newId;
import 'supabase.dart';

/// Una lectura de ubicación con las dos marcas que la vuelven creíble o no:
/// precisión (m) y si el teléfono dice que la ubicación es simulada (GPS falso).
class Place {
  const Place({this.lat, this.lng, this.accuracyM, this.mocked});
  final double? lat;
  final double? lng;
  final double? accuracyM;
  final bool? mocked;

  static const none = Place();

  bool get hasFix => lat != null && lng != null;

  /// Sin ubicación o con precisión peor a 100 m: no es prueba de presencia (el servidor también lo marca).
  bool get weak => !hasFix || (accuracyM ?? 0) > 100;

  factory Place.fromPosition(Position p) =>
      Place(lat: p.latitude, lng: p.longitude, accuracyM: p.accuracy, mocked: p.isMocked);
}

/// Lee la ubicación ahora (sin pedir permisos nuevos). Nunca lanza: sin permiso o sin GPS devuelve [Place.none].
Future<Place> readPlace({Duration limit = const Duration(seconds: 8), LocationAccuracy accuracy = LocationAccuracy.high}) async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) return Place.none;
    final p = await Geolocator.getCurrentPosition(locationSettings: LocationSettings(accuracy: accuracy, timeLimit: limit));
    return Place.fromPosition(p);
  } catch (_) {
    try {
      final p = await Geolocator.getLastKnownPosition();
      return p == null ? Place.none : Place.fromPosition(p);
    } catch (_) {
      return Place.none;
    }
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
