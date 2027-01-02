import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/auth/profile_cache.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Sin señal la app tiene que saber quién es para abrir su pantalla con el botón de pánico.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('lo guardado al entrar con señal sirve para abrir sin señal', () async {
    SharedPreferences.setMockInitialValues({});
    await ProfileCache.save('u1', {'id': 'u1', 'role': 'guard', 'full_name': 'Ana Pérez', 'active': true});
    final p = await ProfileCache.read('u1');
    expect(p?.role, AppRole.guard);
    expect(p?.fullName, 'Ana Pérez');
    expect(await ProfileCache.read('otro'), isNull);
  });

  test('un guarda que actualiza la app y la abre sin señal entra con sus datos de turno', () async {
    SharedPreferences.setMockInitialValues({
      'guard1:u1:ctx': jsonEncode({'guard': {'name': 'Ana Pérez'}, 'sites': []}),
    });
    final p = await ProfileCache.read('u1');
    expect(p?.role, AppRole.guard);
    expect(p?.active, isTrue);
  });

  test('al cerrar sesión se borra', () async {
    SharedPreferences.setMockInitialValues({});
    await ProfileCache.save('u1', {'id': 'u1', 'role': 'supervisor', 'active': true});
    await ProfileCache.remove('u1');
    expect(await ProfileCache.read('u1'), isNull);
  });
}