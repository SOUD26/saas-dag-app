import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/panic_sms.dart';
import 'package:saas_dag_app/place.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 10, 14, 21);

  String sms({String name = 'José Pérez', String site = 'Condominio Peñón', Place pos = Place.none}) => panicSmsText(
      name: name, site: site, start: now, queued: true, pos: pos, now: now, phone: '87654333');

  test('lleva el enlace de la última posición y su antigüedad, sin tildes', () {
    final t = sms(pos: Place(lat: 14.634915, lng: -90.506882, at: now.subtract(const Duration(minutes: 3))));
    expect(t, 'PANICO: Jose Perez en Condominio Penon, 14:21. No llego al sistema. '
        'maps.google.com/?q=14.63491,-90.50688 (hace 3 min) Llame: 87654333');
  });

  test('sin posición, o con una de ayer, lo dice', () {
    expect(sms(), contains('Ubic: sin GPS'));
    expect(sms(pos: Place(lat: 14.6, lng: -90.5, at: now.subtract(const Duration(days: 1)))), contains('Ubic: sin GPS'));
  });

  test('con nombres largos cabe en un SMS y el enlace queda entero', () {
    final t = sms(
        name: 'María de los Ángeles Hernández Villagrán de la Cruz',
        site: 'Residencial Las Cumbres de San Cristóbal sector cuatro',
        pos: Place(lat: -14.634915, lng: -90.506882, at: now.subtract(const Duration(hours: 11))));
    expect(t.length, lessThanOrEqualTo(160));
    expect(t, contains('maps.google.com/?q=-14.63491,-90.50688 (hace 11 h)'));
    expect(t, endsWith('Llame: 87654333'));
  });

  test('la posición guardada se recupera', () async {
    SharedPreferences.setMockInitialValues({});
    await rememberPlace(Place(lat: 14.6, lng: -90.5, at: now));
    final p = await rememberedPlace();
    expect(p.lat, 14.6);
    expect(p.at!.toLocal(), now);
  });
}