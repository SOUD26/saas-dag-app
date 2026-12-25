import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/vista/solo_mirar.dart';

/// Qué puede salir de la vista de prueba y hacia dónde (docs/disenos/vista-de-prueba.md, punto 2).
void main() {
  final salio = <String>[];
  late SoloMirar cliente;
  setUp(() {
    salio.clear();
    cliente = SoloMirar(red: MockClient((q) async {
      salio.add('${q.method} ${q.url}');
      return http.Response('[]', 200);
    }))
      ..abierta = true;
  });

  Future<void> pasa(String metodo, String url) async {
    await cliente.send(http.Request(metodo, Uri.parse(url)));
    expect(salio, ['$metodo $url'], reason: '$metodo $url debía pasar');
    salio.clear();
  }

  Future<void> corta(String metodo, String url) async {
    await expectLater(cliente.send(http.Request(metodo, Uri.parse(url))), throwsA(isA<SalidaCortada>()), reason: '$metodo $url');
    expect(salio, isEmpty, reason: '$metodo $url llegó a la red');
  }

  const rest = '$kVistaServidor/rest/v1', auth = '$kVistaServidor/auth/v1';

  test('C1 nada que escriba sale a la red', () async {
    for (final m in ['POST', 'PATCH', 'PUT', 'DELETE']) {
      await corta(m, '$rest/sites?select=id');
      await corta(m, '$kVistaServidor/storage/v1/object/photos/a.jpg');
      await corta(m, '$kVistaServidor/functions/v1/admin-users');
    }
    await corta('GET', '$kVistaServidor/storage/v1/object/photos/a.jpg');
    await corta('GET', '$kVistaServidor/functions/v1/admin-users');
  });

  test('C2 cada renglón de la lista cerrada pasa', () async {
    for (final t in ['companies', 'sites', 'patrol_points', 'patrol_scans']) {
      await pasa('GET', '$rest/$t?select=id,name');
    }
    await pasa('GET', '$rest/profiles?select=role,companies(name,active,time_format)&id=eq.1');
    for (final f in ['supervisor_overview', 'sites_attention', 'site_guard_presence', 'relief_status']) {
      await pasa('POST', '$rest/rpc/$f');
    }
    await pasa('POST', '$auth/token?grant_type=password');
    await pasa('POST', '$auth/token?grant_type=refresh_token');
    await pasa('GET', '$auth/user');
    await pasa('POST', '$auth/logout?scope=local');
  });

  test('C3 lo que no está en la lista no pasa', () async {
    await corta('GET', '$rest/rpc/supervisor_overview');
    await corta('GET', '$rest/rpc/set_alert_steps');
    await corta('POST', '$rest/rpc/alert_respond');
    await corta('POST', '$rest/rpc/relief_status/');
    await corta('GET', '$rest/alerts?select=id');
    await corta('GET', '$rest/staff_records?select=id');
    await corta('GET', '$rest/');
    await corta('HEAD', '$rest/sites?select=id');
    await corta('POST', '$kVistaServidor/graphql/v1');
  });

  test('C3 ni otra tabla colgada de una permitida, ni todas las columnas, ni el código del QR', () async {
    for (final s in [
      'id,alerts(title)',
      'id,a:alerts(title)',
      'id,companies(alerts(title))',
      'id,companies(name),alerts!inner(title)',
      '*',
      'id,companies(*)',
      'id,code',
      'id,x:code',
      '',
    ]) {
      await corta('GET', '$rest/patrol_points?select=${Uri.encodeQueryComponent(s)}');
    }
    await corta('GET', '$rest/sites');
    await corta('GET', '$rest/sites?select=id&select=code');
  });

  test('C4 otro servidor no recibe nada, aunque la ruta sea válida', () async {
    for (final s in [
      'https://ejemplo-inventado.supabase.co',
      'https://tkjgavqmiyinhnvvckvo.supabase.co',
      'http://vculwfdymwjfekrhwiwj.supabase.co',
      'https://vculwfdymwjfekrhwiwj.supabase.co:8443',
      'https://vculwfdymwjfekrhwiwj.supabase.co.ejemplo.invalid',
      'https://alguien@vculwfdymwjfekrhwiwj.supabase.co',
    ]) {
      await corta('GET', '$s/rest/v1/sites?select=id');
      await corta('POST', '$s/auth/v1/token?grant_type=password');
    }
  });

  test('C5 ni cambiar la contraseña ni entrar por otra vía', () async {
    await corta('PUT', '$auth/user');
    await corta('POST', '$auth/token?grant_type=pkce');
    await corta('POST', '$auth/token?grant_type=id_token');
    await corta('POST', '$auth/token');
    await corta('POST', '$auth/token?grant_type=password&grant_type=pkce');
    for (final r in ['signup', 'recover', 'otp', 'magiclink', 'admin/users']) {
      await corta('POST', '$auth/$r');
    }
  });

  test('cerrada (ejemplo o portada) no sale ni lo permitido', () async {
    cliente.abierta = false;
    await corta('GET', '$rest/sites?select=id');
    await corta('POST', '$auth/token?grant_type=refresh_token');
  });
}
