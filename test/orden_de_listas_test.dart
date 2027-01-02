import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/shift_face_photo.dart';
import 'package:saas_dag_app/screens/sites/emergency_card.dart';
import 'package:saas_dag_app/screens/sites/patrol.dart';
import 'package:saas_dag_app/screens/sites/photo_reports.dart';
import 'package:saas_dag_app/screens/sites/site_data.dart';
import 'package:saas_dag_app/screens/super/super_data.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:saas_dag_app/util/orden.dart';
import 'package:saas_dag_app/vista/vista_datos.dart';
import 'package:saas_dag_app/vista/vista_estado.dart';
import 'package:saas_dag_app/widgets/top_layer.dart';

import 'support/base_ordenada.dart';
import 'support/fake_supabase.dart';
import 'support/load_fail.dart';
import 'support/panel.dart';

/// Las listas salen en el orden que puso la empresa (docs/disenos/orden-de-las-listas.md; los números son los de sus casos).
const duena = 'lib/util/orden.dart';
const listaSql = 'supabase/tests/orden_de_las_listas.sql';

/// Una consulta con orden: archivo, tabla, forma, columna y desempate.
typedef Consulta = (String, String, String, String, String);

final _forma = RegExp(r"\.(ordenDeLaEmpresa|alfabetico|primeroLoMasViejo|primeroLoMasNuevo|primeroLoPendiente)\(([^()]*)\)");
final _llamada = RegExp(r"\.\s*(ordenDeLaEmpresa|alfabetico|primeroLoMasViejo|primeroLoMasNuevo|primeroLoPendiente)\b"); // toda mención, se pueda leer o no
final _tabla = RegExp(r"supabase\s*\.from\(\s*'(\w+)'\s*\)");

/// Las consultas con orden de un archivo. Lanza si la columna no está escrita ahí mismo: no se podría comprobar.
List<Consulta> consultasDe(String archivo, String codigo) => [
      for (final llamada in _llamada.allMatches(codigo))
        () {
          final m = _forma.matchAsPrefix(codigo, llamada.start);
          if (m == null) throw '$archivo: no se puede leer qué ordena ${llamada[0]}: escriba la columna ahí mismo';
          final datos = m[2]!.replaceAll(RegExp(r'\s+'), ' ').trim();
          final columna = RegExp(r"^'(\w+)'").firstMatch(datos)?[1] ?? (m[1] == 'ordenDeLaEmpresa' ? 'sort_order' : null);
          final desempate = RegExp(r"desempate: '(\w+)'").firstMatch(datos)?[1] ?? '';
          final antes = _tabla.allMatches(codigo.substring(0, m.start));
          if (columna == null || antes.isEmpty || (datos.contains('desempate') && desempate.isEmpty)) {
            throw '$archivo: no se puede leer qué ordena .${m[1]}($datos)';
          }
          return (archivo, antes.last[1]!, m[1]!, columna, desempate);
        }(),
    ];

/// Dónde se ordena por fuera de la dueña: `.order(` en una línea o partido en dos, y el parámetro escrito a mano.
List<String> porFuera(String archivo, String codigo) => [
      for (final m in RegExp(r"""\.\s*order\s*\(|['"]order['"]|[?&]order=""").allMatches(codigo))
        '$archivo:${'\n'.allMatches(codigo.substring(0, m.start)).length + 1}',
    ];

Map<String, String> codigo() => {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.path.replaceAll('\\', '/') != duena) f.path.replaceAll('\\', '/'): f.readAsStringSync(),
    };

List<Consulta> anotadas(String sql) => [
      for (final m in RegExp(r"^\s*\('(lib/[^']+)', '(\w+)', '(\w+)', '(\w+)', '(\w*)'\)[,;]$", multiLine: true).allMatches(sql))
        (m[1]!, m[2]!, m[3]!, m[4]!, m[5]!),
    ];

/// La vista con la sesión ya abierta en el servidor de mentira de esta prueba.
class _VistaAbierta extends ServidorVista {
  @override
  Future<bool> abrir() async => true;
}

const wide = Size(1280, 3000);

/// De arriba abajo, en el orden en que se ven, los textos de [cuales] que hay en pantalla.
List<String> enPantalla(WidgetTester t, List<String> cuales) {
  final vistos = [
    for (final c in cuales)
      for (final e in find.textContaining(c).evaluate()) (c, t.getTopLeft(find.byElementPredicate((x) => x == e)).dy),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final v in vistos) v.$1];
}

List<Object?> enviado(String rpc, String lista, String campo) =>
    [for (final x in ((FakeSupabase.sent['rpc/$rpc']! as Map)[lista] as List)) (x as Map)[campo]];

Map<String, Object?> puesto(String nombre, int orden) => {
      'id': 'p-$nombre', 'site_id': 's1', 'name': nombre, 'sort_order': orden, 'active': true, 'guards_required': 1,
      'days': [1, 2, 3, 4, 5, 6, 7],
    };

Map<String, Object?> punto(String nombre, int orden, String creado, {bool activo = true}) => {
      'id': 'x-$nombre', 'site_id': 's1', 'name': nombre, 'sort_order': orden, 'active': activo, 'created_at': creado,
      'code': 'C$nombre', 'adhoc': false,
    };

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  setUp(() {
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.answers
      ..clear()
      ..addAll(healthy());
  });

  test('C1 cada forma pide la columna, el sentido y el desempate que dice', () async {
    final pedidos = <String?>[];
    FakeSupabase.answers['sites'] = (Uri u) {
      pedidos.add(u.queryParameters['order']);
      return <Object>[];
    };
    await supabase.from('sites').select().ordenDeLaEmpresa(desempate: 'name');
    await supabase.from('sites').select().alfabetico('name');
    await supabase.from('sites').select().primeroLoMasViejo('created_at', desempate: 'id');
    await supabase.from('sites').select().primeroLoMasNuevo('created_at');
    await supabase.from('sites').select().primeroLoPendiente('closed_at', desempate: 'created_at');
    expect(pedidos, [
      'sort_order.asc.nullslast,name.asc.nullslast',
      'name.asc.nullslast',
      'created_at.asc.nullslast,id.asc.nullslast',
      'created_at.desc.nullslast',
      'closed_at.desc.nullsfirst,created_at.desc.nullslast',
    ]);
  });

  group('C2 nadie ordena por fuera de la dueña', () {
    test('en lib/ solo la dueña llama a .order(', () {
      expect([for (final e in codigo().entries) ...porFuera(e.key, e.value)], isEmpty,
          reason: 'use una de las formas de $duena: .order( ordena de mayor a menor si no se le dice el sentido');
    });

    test('la lista de $listaSql es la del código', () {
      String fila(Consulta c) => "('${c.$1}', '${c.$2}', '${c.$3}', '${c.$4}', '${c.$5}')";
      final hay = [for (final e in codigo().entries) for (final c in consultasDe(e.key, e.value)) fila(c)]..sort();
      final dice = anotadas(File(listaSql).readAsStringSync()).map(fila).toList()..sort();
      expect(hay, dice, reason: 'cambió una consulta con orden: póngala igual en $listaSql, que comprueba que la columna exista');
    });

    test('la guardiana ve lo que tiene que ver', () {
      expect(porFuera('a.dart', "x\nq.order('name')"), ['a.dart:2']);
      expect(porFuera('a.dart', "q.order('name', ascending: true)"), hasLength(1));
      expect(porFuera('a.dart', "q\n    .order(\n  'name')"), hasLength(1));
      expect(porFuera('a.dart', "u.replace(queryParameters: {'order': 'name'})"), hasLength(1));
      expect(porFuera('a.dart', 'q.alfabetico(\'name\'); reorder(x); sort_order'), isEmpty);
      const c = "supabase.from('documents').select().primeroLoMasNuevo('expires_on')";
      expect(consultasDe('a.dart', c), [('a.dart', 'documents', 'primeroLoMasNuevo', 'expires_on', '')]);
      expect(() => consultasDe('a.dart', "supabase.from('t').select().alfabetico(columna)"), throwsA(anything));
      expect(() => consultasDe('a.dart', "supabase.from('t').select().ordenDeLaEmpresa(desempate: d)"), throwsA(anything));
      expect(() => consultasDe('a.dart', "supabase.from('t').select().alfabetico(cual())"), throwsA(anything));
      expect(() => consultasDe('a.dart', "final f = supabase.from('t').select().alfabetico;"), throwsA(anything));
    });
  });

  testWidgets('C3 y C10 alarma de pánico: números en el orden de la empresa y compañeros por orden de "Voy"', (t) async {
    final ahora = DateTime.now().toUtc();
    String hace(int min) => ahora.subtract(Duration(minutes: min)).toIso8601String();
    FakeSupabase.answers.addAll({
      'panic_events': (Uri u) => u.queryParameters.containsKey('attended_by')
          ? <Object>[]
          : [{'id': 'e1', 'site_id': 's1', 'sender_name': 'Beto', 'happened_at': hace(3), 'created_at': hace(3), 'escalated_at': hace(1), 'sites': {'name': 'Sitio'}}],
      'site_emergency_numbers': comoLaBase([
        {'site_id': 's1', 'id': 'n3', 'kind': 'client', 'label': 'Encargado', 'phone': '3333', 'sort_order': 2, 'active': true},
        {'site_id': 's1', 'id': 'n1', 'kind': 'police', 'label': 'Subestación', 'phone': '1111', 'sort_order': 0, 'active': true},
        {'site_id': 's1', 'id': 'n2', 'kind': 'fire', 'label': 'Bomberos del pueblo', 'phone': '2222', 'sort_order': 1, 'active': true},
      ]),
      'panic_responders': comoLaBase([
        {'event_id': 'e1', 'user_name': 'Segundo', 'responded_at': hace(1)},
        {'event_id': 'e1', 'user_name': 'Primero', 'responded_at': hace(2)},
      ]),
    });
    const p = Profile(id: FakeSupabase.uid, role: AppRole.supervisor, fullName: 'Sara', active: true, companyId: 'c1');
    await show(t, const TopLayer(child: PanicHost(profile: p, child: Scaffold(body: Text('Inicio')))), size: const Size(360, 2400));
    await settle(t);
    expect(enPantalla(t, ['ENCARGADO ·', 'BOMBEROS DEL PUEBLO ·', 'SUBESTACIÓN ·']), ['SUBESTACIÓN ·', 'BOMBEROS DEL PUEBLO ·', 'ENCARGADO ·']);
    expect(texts(t).firstWhere((x) => x.startsWith('Compañeros en camino')), matches(RegExp('Primero.*Segundo')));
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C4 tarjeta de emergencia: guardar sin cambiar nada no voltea dos números del mismo tipo', (t) async {
    FakeSupabase.answers['site_emergency_numbers'] = comoLaBase([
      {'id': 'n4', 'kind': 'fire', 'label': 'Bomberos Zona 9', 'phone': '4444', 'sort_order': 3, 'active': true},
      {'id': 'n1', 'kind': 'police', 'label': 'PNC Zona 1', 'phone': '1111', 'sort_order': 0, 'active': true},
      {'id': 'n3', 'kind': 'police', 'label': 'PNC Zona 3', 'phone': '3333', 'sort_order': 2, 'active': true},
      {'id': 'n2', 'kind': 'police', 'label': 'PNC Zona 2', 'phone': '2222', 'sort_order': 1, 'active': true},
    ]);
    await show(t, const SiteEmergencyCard(siteId: 's1'), size: wide, page: false);
    expect(enPantalla(t, ['Bomberos Zona 9', 'PNC Zona 3', 'PNC Zona 2', 'PNC Zona 1']), ['PNC Zona 1', 'PNC Zona 2', 'PNC Zona 3', 'Bomberos Zona 9']);
    await t.tap(find.text('Editar'));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Guardar'));
    await settle(t);
    expect(enviado('save_site_emergency', 'p_items', 'label'), ['PNC Zona 1', 'PNC Zona 2', 'PNC Zona 3', 'Bomberos Zona 9']);
    await FakeSupabase.closeScreen(t);
  });

  test('C5 puestos: abrir y guardar sin cambiar nada no los mueve, y uno nuevo queda de último', () async {
    FakeSupabase.answers['site_posts'] = comoLaBase([puesto('Parqueo', 2), puesto('Garita', 0), puesto('Ronda', 1)]);
    final s = await loadSiteFull('s1');
    List<Object?> manda() => [for (final p in s.toPayload()['posts'] as List) (p as Map)['name']];
    expect(manda(), ['Garita', 'Ronda', 'Parqueo']);
    s.posts.add(EditPost(name: 'Lobby'));
    expect(manda(), ['Garita', 'Ronda', 'Parqueo', 'Lobby']);
  });

  testWidgets('C6 puntos de ronda: desactivar uno no mueve los demás; si empatan, primero el más viejo', (t) async {
    FakeSupabase.answers['patrol_settings'] = [{'enabled': true, 'method': 'qr'}];
    FakeSupabase.answers['rpc/patrol_status'] = {'en_curso': []}; // antes de guardar se pregunta si alguien está haciendo una ronda
    FakeSupabase.answers['patrol_points'] = comoLaBase([
      punto('Piscina', 2, '2026-12-02T00:00:00Z'),
      punto('Portón nuevo', 1, '2026-12-03T00:00:00Z'),
      punto('Portón viejo', 1, '2026-12-01T00:00:00Z', activo: false),
    ]);
    await show(t, const PatrolPage(siteId: 's1', siteName: 'Sitio', asAdmin: true), size: wide);
    const orden = ['Portón viejo', 'Portón nuevo', 'Piscina'];
    expect(enPantalla(t, ['Piscina', 'Portón nuevo', 'Portón viejo']), orden);
    await t.tap(find.descendant(of: find.widgetWithText(ListTile, 'Piscina'), matching: find.byType(PopupMenuButton<String>)));
    await settle(t);
    await t.tap(find.text('Desactivar'));
    await settle(t);
    expect(enviado('save_patrol_points', 'p_points', 'name'), orden);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C7 puntos de foto: guardar sin cambiar nada no los mueve; si empatan, primero el más viejo', (t) async {
    FakeSupabase.answers['photo_points'] = comoLaBase([
      punto('Bodega', 2, '2026-12-02T00:00:00Z'),
      punto('Muelle nuevo', 1, '2026-12-03T00:00:00Z'),
      punto('Muelle viejo', 1, '2026-12-01T00:00:00Z'),
    ]);
    await show(t, const PhotoReportsPage(siteId: 's1', contacts: [], asAdmin: true), size: const Size(1280, 6000));
    await t.tap(find.text('Guardar puntos'));
    await settle(t);
    expect(enviado('save_photo_points', 'p_points', 'name'), ['Muelle viejo', 'Muelle nuevo', 'Bodega']);
    await FakeSupabase.closeScreen(t);
  });

  test('C8 casas: salen en su orden, vuelven igual, y dos niveles numerados desde 1 no se mezclan', () async {
    Map<String, Object?> casa(String c, int n) => {'label': c, 'sort_order': n, 'active': true, 'site_id': 's1'};
    FakeSupabase.answers['site_units'] = comoLaBase([casa('A-3', 3), casa('A-1', 1), casa('A-2', 2)]);
    final casas = await loadSiteUnits('s1');
    expect(casas, ['A-1', 'A-2', 'A-3']);
    await saveSiteUnits('s1', casas);
    expect((FakeSupabase.sent['rpc/save_site_units']! as Map)['p_labels'], ['A-1', 'A-2', 'A-3']);
    for (final filas in [[casa('B-1', 1), casa('A-1', 1)], [casa('A-1', 1), casa('B-1', 1)]]) {
      FakeSupabase.answers['site_units'] = comoLaBase(filas);
      expect(await loadSiteUnits('s1'), ['A-1', 'B-1']);
    }
  });

  /// Un súper administrador, que no pertenece a ninguna empresa, y tres empresas.
  void superAdmin() => FakeSupabase.answers.addAll({
        'profiles': (Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}'
            ? [{'company_id': null, 'role': 'super_admin', 'full_name': 'Súper', 'active': true, 'companies': null}]
            : <Object>[],
        'companies': comoLaBase([
          for (final c in ['Mirador', 'Zafiro', 'Alameda']) {'id': 'c-$c', 'name': c, 'active': true, 'time_format': '24'},
        ]),
      });

  test('C9 nombres de la A a la Z: clientes, sitios, guardas, personal, empresas y países', () async {
    const revueltos = ['Mario', 'Zoila', 'Ana'], az = ['Ana', 'Mario', 'Zoila'];
    final gente = comoLaBase([
      for (final n in revueltos) {'id': 'g-$n', 'full_name': n, 'role': 'guard', 'active': true, 'company_id': 'c1'},
    ]);
    FakeSupabase.answers.addAll({
      'clients': comoLaBase([for (final n in revueltos) {'id': n, 'name': n, 'active': true, 'company_id': 'c1'}]),
      'sites': comoLaBase([for (final n in revueltos) {...site, 'id': n, 'name': n}]),
      'profiles': (Uri u) => u.queryParameters['id'] == 'eq.${FakeSupabase.uid}' ? [{'company_id': 'c1', 'role': 'company_admin'}] : gente(u),
    });
    final d = await loadAdminData();
    expect([for (final x in d.clients) x.name], az);
    expect([for (final x in d.sites) x.name], az);
    expect([for (final x in d.guards) x.name], az);
    expect([for (final x in d.staff) x.name], az);
    FakeSupabase.answers['countries'] = comoLaBase([for (final n in revueltos) {'code': n, 'name': n, 'active': true}]);
    expect([for (final x in await loadCountries()) x.$2], az);
  });

  testWidgets('C11 detalle de una ronda: las lecturas en el orden en que se hicieron', (t) async {
    FakeSupabase.answers.addAll({
      'patrol_settings': [{'enabled': true, 'method': 'qr'}],
      'patrol_points': comoLaBase([
        punto('Entrada', 1, '2026-12-01T00:00:00Z'), punto('Fondo', 2, '2026-12-01T00:00:01Z'), punto('Techo', 3, '2026-12-01T00:00:02Z'),
      ]),
      'patrol_rounds': [{'id': 'r1', 'due_at': '2026-12-20T12:00:00Z', 'expires_at': '2026-12-20T12:30:00Z', 'status': 'done', 'points_total': 3, 'post_id': null, 'zoned': false}],
      'patrol_scans': comoLaBase([
        for (final (n, m) in [('Techo', 9), ('Entrada', 1), ('Fondo', 5)])
          {'id': 'l-$n', 'round_id': 'r1', 'point_id': 'x-$n', 'scanned_at': '2026-12-20T12:0$m:00Z', 'method': 'qr'},
      ]),
    });
    await show(t, const PatrolPage(siteId: 's1', siteName: 'Sitio', asAdmin: true), size: wide);
    await t.tap(find.text('3 de 3  '));
    await settle(t);
    final hoja = find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text));
    expect([for (final x in t.widgetList<Text>(hoja)) if (const ['Entrada', 'Fondo', 'Techo'].contains(x.data)) x.data], ['Entrada', 'Fondo', 'Techo']);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C12 turno con dos llegadas por la app: la foto es la de la primera', (t) async {
    FakeSupabase.answers['shift_events'] = comoLaBase([
      {'id': 'e2', 'source_id': 'v2', 'happened_at': '2026-12-20T18:40:00Z', 'event': 'arrival', 'via': 'app', 'shift_id': 't1'},
      {'id': 'e1', 'source_id': 'v1', 'happened_at': '2026-12-20T18:00:00Z', 'event': 'arrival', 'via': 'app', 'shift_id': 't1'},
    ]);
    String? pedida;
    FakeSupabase.answers['shift_verifications'] = (Uri u) {
      pedida = u.queryParameters['id'];
      return <Object>[];
    };
    await show(t, const ShiftFacePhoto(shiftId: 't1'), page: false);
    expect(pedida, 'eq.v1');
    await FakeSupabase.closeScreen(t);
  });

  test('C13 súper admin sin empresa elegida: la primera por nombre; si eligió, se respeta', () async {
    superAdmin();
    expect((await loadAdminData()).companyId, 'c-Alameda');
    expect((await loadAdminData(selectedCompanyId: 'c-Zafiro')).companyId, 'c-Zafiro');
    final vista = VistaEstado(servidor: _VistaAbierta());
    await vista.abrir();
    expect([for (final e in vista.empresas) e.nombre], ['Alameda', 'Mirador', 'Zafiro']);
    expect(vista.empresa?.nombre, 'Alameda');
    vista.dispose();
  });

  test('C14 lo que iba del más nuevo al más viejo sigue igual: licencia vigente e historial', () async {
    FakeSupabase.answers.addAll({
      'companies': [{'id': 'c1', 'name': 'Empresa'}],
      'documents': comoLaBase([
        {'id': 'vieja', 'number': 'V', 'expires_on': '2024-01-01'},
        {'id': 'vigente', 'number': 'N', 'expires_on': '2028-01-01'},
      ]),
    });
    expect((await loadCompany('c1')).licenseExpires, DateTime(2028));
    final hoy = DateTime.now().toUtc();
    FakeSupabase.answers['shift_log'] = comoLaBase([
      for (final d in [3, 1, 2])
        {
          'shift_id': 'hace-$d', 'site_id': 's1', 'guard_id': 'g1', 'company_id': 'c1', 'status': 'cumplido', 'grace_minutes': 10, 'cancelled': false,
          'starts_at': hoy.subtract(Duration(days: d + 1)).toIso8601String(), 'ends_at': hoy.subtract(Duration(days: d)).toIso8601String(),
        },
    ]);
    expect([for (final x in await loadPastShifts()) x.id], ['hace-1', 'hace-2', 'hace-3']);
  });

  test('C15 dos contactos creados en el mismo guardado salen siempre igual, por nombre', () async {
    Map<String, Object?> c(String n, [String hora = '2026-12-01T00:00:00Z']) => {'id': 'k-$n', 'full_name': n, 'created_at': hora, 'active': true, 'site_id': 's1'};
    for (final filas in [[c('Rosa'), c('Luis'), c('Ada', '2026-12-05T00:00:00Z')], [c('Ada', '2026-12-05T00:00:00Z'), c('Luis'), c('Rosa')]]) {
      FakeSupabase.answers['site_contacts'] = comoLaBase(filas);
      expect([for (final x in (await loadSiteFull('s1')).contacts) x.name], ['Luis', 'Rosa', 'Ada']);
    }
  });
}
