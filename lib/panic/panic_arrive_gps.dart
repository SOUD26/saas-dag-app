import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../place.dart';

/// Por qué el teléfono no pudo dar la ubicación para "Llegué al sitio" (null = sí hay lectura).
/// Regla pura: la pantalla dice el motivo exacto y qué hacer, en vez de quedarse esperando.
String? arrivalGpsProblem({required LocationPermission permission, required bool serviceOn, required bool hasFix}) {
  if (permission == LocationPermission.deniedForever) {
    return 'La app no tiene permiso de ubicación. Ábralo en Ajustes > Aplicaciones > Saas-DAG > Permisos y toque de nuevo.';
  }
  if (permission == LocationPermission.denied || permission == LocationPermission.unableToDetermine) {
    return 'Falta el permiso de ubicación. Toque de nuevo y elija "Permitir".';
  }
  if (!serviceOn) return 'El GPS está apagado. Enciéndalo y toque de nuevo.';
  if (!hasFix) return 'No se pudo leer su ubicación. Salga a un lugar abierto y toque de nuevo.';
  return null;
}

/// Una llegada se prueba con una lectura de AHORA: la última posición guardada (de hace rato) no vale.
bool isFreshFix(Place p, DateTime now) => p.hasFix && p.at != null && now.difference(p.at!).abs() <= const Duration(minutes: 2);

/// Lee la ubicación para "Llegué al sitio" con tope en cada paso: pedir el permiso (20 s) y leer el GPS (20 s).
Future<({Place place, String? problem})> readArrivalGps() async {
  var perm = LocationPermission.unableToDetermine;
  var on = false;
  var place = Place.none;
  try {
    perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission().timeout(const Duration(seconds: 20), onTimeout: () => LocationPermission.denied);
    }
    final allowed = perm == LocationPermission.always || perm == LocationPermission.whileInUse;
    on = allowed && await Geolocator.isLocationServiceEnabled();
    if (on) {
      final read = await readPlace(limit: const Duration(seconds: 20));
      if (isFreshFix(read, DateTime.now())) place = read;
    }
  } on Exception {
    // El motivo sale de lo que sí se supo (permiso, GPS); sin lectura no hay llegada.
  }
  return (place: place, problem: arrivalGpsProblem(permission: perm, serviceOn: on, hasFix: place.hasFix));
}

/// Texto de un fallo al atender o marcar llegada: el del servidor si lo dio; si no hubo respuesta, [noAnswer].
String panicActionError(Object e, String noAnswer) => e is PostgrestException && e.message.isNotEmpty ? e.message : noAnswer;
