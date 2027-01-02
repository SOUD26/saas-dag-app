import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart' show AndroidSettings;
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:saas_dag_app/place.dart';

class _Gps extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  _Gps({required this.on});
  final bool on;
  LocationSettings? asked;

  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;

  @override
  Future<bool> isLocationServiceEnabled() async => on;

  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => null;

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async {
    asked = locationSettings;
    return Position(
      latitude: 14.6,
      longitude: -90.5,
      timestamp: DateTime(2026),
      accuracy: 8,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }
}

// El pánico lee la ubicación sin que Android pueda abrir su ventana encima.
void main() {
  test('con el GPS apagado no se pide la posición (eso abre la ventana de Google)', () async {
    final gps = _Gps(on: false);
    GeolocatorPlatform.instance = gps;
    final place = await readPlace(quiet: true);
    expect(place.hasFix, isFalse);
    expect(gps.asked, isNull);
  });

  test('con el GPS encendido el pánico lee la posición sin pasar por Google', () async {
    final gps = _Gps(on: true);
    GeolocatorPlatform.instance = gps;
    final place = await readPlace(quiet: true);
    expect(place.hasFix, isTrue);
    expect((gps.asked as AndroidSettings).forceLocationManager, isTrue);
  });
}