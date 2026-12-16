import 'package:geolocator/geolocator.dart';

/// Estado de la ubicación del teléfono, separando los 3 casos que piden acciones distintas.
enum GpsState {
  /// Permiso dado y GPS encendido.
  ok,

  /// El permiso está dado pero el GPS del teléfono está apagado: se arregla en los ajustes de ubicación.
  serviceOff,

  /// Falta el permiso y Android todavía deja pedirlo en pantalla.
  needsPermission,

  /// El permiso se negó para siempre: solo se activa en Información de la app.
  blockedPermission,
}

extension GpsStateText on GpsState {
  bool get isOk => this == GpsState.ok;

  /// Título corto del aviso.
  String get title => switch (this) {
        GpsState.ok => 'Ubicación activa',
        GpsState.serviceOff => 'Active la ubicación (GPS) del teléfono',
        GpsState.needsPermission => 'Falta el permiso de ubicación',
        GpsState.blockedPermission => 'El permiso de ubicación está bloqueado',
      };

  /// Qué hacer, en palabras simples.
  String get how => switch (this) {
        GpsState.ok => '',
        GpsState.serviceOff => 'Sin ubicación su supervisor no puede ver que usted está en el sitio. Toque aquí para activarla.',
        GpsState.needsPermission => 'Toque aquí y elija "Permitir" para que su supervisor sepa que está bien.',
        GpsState.blockedPermission =>
          'Toque aquí, entre a Permisos y active Ubicación para esta app.',
      };

  /// Texto del botón.
  String get action => switch (this) {
        GpsState.ok => '',
        GpsState.serviceOff => 'Activar ubicación',
        GpsState.needsPermission => 'Dar permiso',
        GpsState.blockedPermission => 'Abrir permisos de la app',
      };
}

/// Lee el estado actual. Nunca lanza: si el teléfono no responde se trata como permiso por pedir.
Future<GpsState> readGpsState() async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.deniedForever) return GpsState.blockedPermission;
    if (perm == LocationPermission.denied || perm == LocationPermission.unableToDetermine) {
      return GpsState.needsPermission;
    }
    return await Geolocator.isLocationServiceEnabled() ? GpsState.ok : GpsState.serviceOff;
  } catch (_) {
    return GpsState.needsPermission;
  }
}

/// Hace lo que corresponde a cada caso (y solo eso) y devuelve el estado después.
/// Para el GPS apagado y el permiso bloqueado abre los ajustes: el estado nuevo se ve al volver a la app.
Future<GpsState> fixGps(GpsState state) async {
  try {
    switch (state) {
      case GpsState.ok:
        break;
      case GpsState.serviceOff:
        await Geolocator.openLocationSettings();
      case GpsState.needsPermission:
        await Geolocator.requestPermission();
      case GpsState.blockedPermission:
        await Geolocator.openAppSettings();
    }
  } catch (_) {
    // Si el teléfono no deja abrir la pantalla, el aviso sigue ahí y se vuelve a intentar.
  }
  return readGpsState();
}
