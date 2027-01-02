import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saas_dag_app/vista/solo_mirar.dart';

/// Qué puede salir de la vista de prueba y hacia dónde (docs/disenos/vista-de-prueba.md, punto 2).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // `TimedClient` lee el contador del teléfono en cada consulta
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

  test('C2 (foto C12) cada renglón de la lista cerrada pasa', () async {
    for (final t in ['companies', 'sites', 'site_log']) {
      await pasa('GET', '$rest/$t?select=id,name');
    }
    await pasa('GET', '$rest/profiles?select=role,companies(name,active,time_format)&id=eq.1');
    for (final f in ['supervisor_overview', 'sites_attention', 'site_guard_presence', 'site_rounds', 'relief_status', 'person_photos']) {
      await pasa('POST', '$rest/rpc/$f');
    }
    await pasa('POST', '$auth/token?grant_type=password');
    await pasa('POST', '$auth/token?grant_type=refresh_token');
    await pasa('GET', '$auth/user');
    await pasa('POST', '$auth/logout?scope=local');
  });

  test('C3 (foto C12) lo que no está en la lista no pasa', () async {
    await corta('GET', '$rest/rpc/supervisor_overview');
    await corta('GET', '$rest/rpc/person_photos');
    await corta('POST', '$rest/rpc/person_photos_todas');
    await corta('GET', '$rest/rpc/set_alert_steps');
    await corta('POST', '$rest/rpc/alert_respond');
    await corta('POST', '$rest/rpc/relief_status/');
    await corta('GET', '$rest/alerts?select=id');
    await corta('GET', '$rest/staff_records?select=id');
    await corta('GET', '$rest/');
    await corta('HEAD', '$rest/sites?select=id');
    await corta('POST', '$kVistaServidor/graphql/v1');
  });

  test('C13 las rondas se piden por su función, y sus tablas ya no', () async {
    await pasa('POST', '$rest/rpc/site_rounds');
    await corta('GET', '$rest/rpc/site_rounds');
    for (final t in ['patrol_points', 'patrol_scans', 'patrol_rounds']) {
      await corta('GET', '$rest/$t?select=id,name');
    }
  });

  test('la ubicación y el camino se piden por su función, y su tabla no sale', () async {
    for (final f in ['guard_place', 'round_path']) {
      await pasa('POST', '$rest/rpc/$f');
      await corta('GET', '$rest/rpc/$f');
    }
    await corta('GET', '$rest/guard_track?select=id');
  });

  test('C124 editar recorridos: salen las tres suyas, y ninguna otra que escriba', () async {
    for (final f in ['patrol_editor', 'save_patrol_points', 'save_patrol_settings']) {
      await pasa('POST', '$rest/rpc/$f');
      await corta('GET', '$rest/rpc/$f');
    }
    for (final f in ['patrol_point_locate', 'patrol_regenerate_code', 'patrol_record', 'save_site_survey', 'save_patrol_points_todos']) {
      await corta('POST', '$rest/rpc/$f');
    }
    for (final m in ['POST', 'PATCH', 'PUT', 'DELETE']) {
      await corta(m, '$rest/patrol_points?id=eq.1');
      await corta(m, '$rest/patrol_settings?site_id=eq.1');
    }
  });

  test('C314 el contorno: salen sus tres funciones, y leer o escribir las tablas directo no', () async {
    for (final f in ['site_outline_view', 'site_outline_outside', 'save_site_outline']) {
      await pasa('POST', '$rest/rpc/$f');
      await corta('GET', '$rest/rpc/$f');
    }
    await corta('POST', '$rest/rpc/save_site_outline_todos');
    for (final t in ['site_outlines', 'site_outline_corners']) {
      for (final m in ['GET', 'POST', 'PATCH', 'PUT', 'DELETE']) {
        await corta(m, '$rest/$t?select=site_id&site_id=eq.1');
      }
    }
  });

  test('C212 entradas y cámaras: salen sus dos funciones, y leer o escribir las tablas directo no', () async {
    for (final f in ['site_marks_view', 'save_site_marks']) {
      await pasa('POST', '$rest/rpc/$f');
      await corta('GET', '$rest/rpc/$f');
    }
    await corta('POST', '$rest/rpc/save_site_marks_todos');
    for (final t in ['site_marks', 'site_marks_sheets']) {
      for (final m in ['GET', 'POST', 'PATCH', 'PUT', 'DELETE']) {
        await corta(m, '$rest/$t?select=id&site_id=eq.1');
      }
    }
  });

  test('M5c de `survey` solo sale el modelo, con su renglón exacto y solo de los sitios', () async {
    await pasa('GET', '$rest/sites?select=${Uri.encodeQueryComponent(kColumnasDelModelo)}&id=in.(s)');
    for (final s in ['survey', 'id,survey', 'id,updated_at,modelo:survey', 'id,survey->modelo', 'id,updated_at,modelo:survey->contactos', '$kColumnasDelModelo,survey', '$kColumnasDelModelo,name']) {
      await corta('GET', '$rest/sites?select=${Uri.encodeQueryComponent(s)}');
    }
    await corta('GET', '$rest/site_log?select=${Uri.encodeQueryComponent(kColumnasDelModelo)}');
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
      await corta('GET', '$rest/site_log?select=${Uri.encodeQueryComponent(s)}');
    }
    await corta('GET', '$rest/sites');
    await corta('GET', '$rest/sites?select=id&select=code');
  });

  test('F1 de las fotos solo pasa el archivo de una persona, y de la bitácora solo columnas por nombre', () async {
    const s = '$kVistaServidor/storage/v1/object', quien = '1b2c3d4e-0000-4000-8000-00000000000a', foto = '$s/avatars/$quien/cara_1.jpg';
    await pasa('GET', foto);
    for (final m in ['POST', 'PUT', 'DELETE', 'HEAD']) {
      await corta(m, foto);
    }
    for (final u in [
      '$s/visitor_docs/$quien/a.jpg',
      '$s/photos/$quien/a.jpg',
      '$s/sign/avatars/$quien/a.jpg',
      '$s/public/avatars/$quien/a.jpg',
      '$s/authenticated/avatars/$quien/a.jpg',
      '$s/list/avatars',
      '$s/avatars',
      '$s/avatars/$quien',
      '$s/avatars/$quien/',
      '$s/avatars/otro/a.jpg',
      '$s/avatars/$quien/b/a.jpg',
      '$s/avatars/$quien/..',
      '$s/avatars/$quien/../../visitor_docs/$quien/a.jpg',
      '$s/avatars/$quien/%2e%2e%2fa.jpg',
      '$s/avatars/$quien/..%2f..%2fvisitor_docs',
      '$s/avatars/$quien/a%2fb.jpg',
      '$foto?download=1',
      '$foto?token=x',
      '$kVistaServidor/storage/v1/render/image/authenticated/avatars/$quien/a.jpg',
    ]) {
      await corta('GET', u);
    }
    await corta('GET', '$rest/site_log?select=*');
    await corta('GET', '$rest/site_log?select=id,profiles(full_name)');
    await corta('POST', '$rest/site_log');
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
