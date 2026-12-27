import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/alerts/alert_card.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/alert_views.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/sites/alert_chat.dart';
import 'package:saas_dag_app/screens/sites/phone_grant_box.dart';
import 'package:saas_dag_app/screens/sites/site_alerts_card.dart';

import 'fake_supabase.dart';
import 'quien_va.dart';

/// Qué ofrece cada pantalla según el hecho de la alerta (docs/disenos/que-hecho-es-una-alerta.md, casos C31 y C33 a C36).
///
/// `fixtures/hecho_de_la_alerta_hoy_<rol>.json` es lo que ofrecía la app de antes, que leía el título; lo guardó este mismo archivo corriendo
/// aquella app (GUARDAR_HOY=1). Nadie lo edita a mano. `fixtures/hecho_de_la_alerta_hechos.tsv` es lo que contesta la base de cada
/// hecho; `supabase/tests/hecho_de_la_alerta.sql` comprueba que siga siendo eso.
/// Al comparar, el título que recibe la app no dice nada: si alguna pantalla todavía lo mirara, saldría en rojo.
final _guardar = Platform.environment['GUARDAR_HOY'] == '1';
File _hoy(String rol) => File('test/fixtures/hecho_de_la_alerta_hoy_$rol.json');
const _mudo = 'Título que no dice nada';

typedef Hecho = ({String source, String title, String kind, bool cover, bool coverNoSite, bool phone});

final List<Hecho> _hechos = [
  for (final l in File('test/fixtures/hecho_de_la_alerta_hechos.tsv').readAsLinesSync().skip(1).map((l) => l.split('\t')))
    (source: l[0], title: l[1], kind: l[2], cover: l[3] == 'true', coverNoSite: l[4] == 'true', phone: l[5] == 'true'),
];

/// Cómo va la alerta: lo que le agrega a la fila. Lo de quien va está como lo leía aquella app; a la de ahora le llega como lo manda el
/// servidor ([conQuienVa]).
const _estados = <String, Map<String, dynamic>>{
  'nadie va': {},
  'va alguien': {'cover_state': 'en_camino', 'cover_name': 'Persona A'},
  'cubierta': {'cover_state': 'cubierto', 'cover_name': 'Persona A'},
  'no llegó': {'cover_state': 'tarde', 'cover_name': 'Persona A'},
  'atendida': {'attend_state': 'en_camino', 'attend_name': 'Persona A'},
  'con administración': {'case_state': 'escalated'},
  'cerrada': {'case_state': 'closed', 'resolved_at': '2026-12-25T06:00:00Z', 'reviewed_at': '2026-12-25T06:00:00Z'},
};

const _textos = {
  'Voy a cubrir',
  'Mandar a alguien',
  'Cambiar a quien va',
  'Voy en camino',
  'Llegué al sitio',
  'Entendido, ya lo veo',
  'Entendido',
  'Supervisor',
  'Dijo que cubría',
  'Turno de',
  'Guarda',
  'Relacionado',
  'Abrir la conversación con el guarda',
  'Abrir la conversación del caso',
};

/// Un rol por archivo de prueba, para repartir el trabajo.
void pruebasDelHecho(String rol) {
  setUpAll(() async {
    WidgetController.hitTestWarningShouldBeFatal = true;
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });

  final guardado = _guardar ? <String, Object?>{} : jsonDecode(_hoy(rol).readAsStringSync()) as Map<String, dynamic>;
  tearDownAll(() {
    if (_guardar) _hoy(rol).writeAsStringSync('${const JsonEncoder.withIndent(' ').convert(guardado)}\n');
  });

  Map<String, dynamic> filaDe(Hecho h, Map<String, dynamic> estado, {bool sitio = true, String? guarda}) => {
    'id': 'a1',
    'site_id': sitio ? 's1' : null,
    'post_id': 'p1',
    'guard_id': guarda,
    'source': h.source,
    'source_id': 'x1',
    'severity': 'red',
    'title': _guardar ? h.title : _mudo,
    'created_at': '2026-12-25T05:00:00Z',
    'case_state': 'open',
    'alert_view_role': rol, // con qué papel la mira: lo contesta la base
    'sites': {'name': 'Casa'},
    'alert_card': {
      'group': 'actuar_ya',
      'color': 'rojo',
      if (!_guardar) ...{'kind': h.kind, 'needs_cover': sitio ? h.cover : h.coverNoSite, 'phone_grant': h.phone},
    },
    ...estado,
  };

  Map<String, dynamic> fila(Hecho h, Map<String, dynamic> estado, {bool sitio = true, String? guarda}) {
    final cubre = const {'en_camino': 'va', 'cubierto': 'cubierto', 'tarde': 'tarde'}[estado['cover_state']];
    final f = filaDe(h, _guardar || cubre == null ? estado : const {}, sitio: sitio, guarda: guarda);
    if (_guardar) return f;
    if (cubre != null) return conQuienVa(f, cubre);
    return estado['attend_state'] == null || h.source == 'panic' ? f : conQuienVa(f, 'va', who: const {'how': 'va'});
  }

  /// Lo que se ve de lo que depende del hecho.
  String ofrece(WidgetTester t) {
    final vistos = <String>{};
    for (final w in t.widgetList<Text>(find.byType(Text))) {
      final s = w.data ?? '';
      if (_textos.contains(s)) vistos.add(s);
      if (s.contains('se cierra sola cuando se corrige')) vistos.add('dice que se cierra sola');
      if (s.startsWith('Conversación con el guarda que entregó')) vistos.add('conversación con quien entregó');
      if (s.startsWith('El puesto está sin guarda')) vistos.add('dice que el puesto está sin guarda');
    }
    if (find.byType(PhoneGrantBox).evaluate().isNotEmpty) vistos.add('aprobar el teléfono');
    if (find.byType(ReliefContacts).evaluate().isNotEmpty) vistos.add('a quién llamar');
    return (vistos.toList()..sort()).join(' | ');
  }

  /// [yaNo]: lo que esa pantalla dejó de ofrecer a propósito; si vuelve, la comparación cae.
  void comparar(String pantalla, Map<String, List<String>> ofrecido, {Set<String> yaNo = const {}}) {
    if (_guardar) {
      guardado[pantalla] = ofrecido;
      return;
    }
    final hoy = (guardado[pantalla] as Map).map((k, v) => MapEntry('$k', (v as List).cast<String>()));
    final distintos = <String>[];
    final antes = {
      for (final e in hoy.entries)
        for (final c in e.value) c: e.key.split(' | ').where((x) => !yaNo.contains(x)).join(' | '),
    };
    final ahora = {
      for (final e in ofrecido.entries)
        for (final c in e.value) c: e.key,
    };
    for (final c in {...antes.keys, ...ahora.keys}) {
      if (antes[c] != ahora[c]) distintos.add('$c\n   antes: ${antes[c]}\n   ahora: ${ahora[c]}');
    }
    expect(distintos, isEmpty, reason: '$pantalla ofrece otra cosa que antes');
  }

  void grande(WidgetTester t) {
    t.view.physicalSize = const Size(1280, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(FakeSupabase.answers.clear);
  }

  Future<void> carga(WidgetTester t) async {
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  String caso(Hecho h, String como) => '${h.source} · ${h.title} · $como';

  testWidgets('C33, C34: la conversación ofrece lo mismo que antes ($rol)', (t) async {
    grande(t);
    final o = <String, List<String>>{};
    for (final h in _hechos) {
      for (final e in _estados.entries) {
        for (final sitio in [true, if (e.key == 'nadie va') false]) {
          final f = fila(h, e.value, sitio: sitio, guarda: 'g1');
          FakeSupabase.answers['alerts'] = [f];
          await t.pumpWidget(
            MaterialApp(
              home: AlertChatPage(key: UniqueKey(), alertId: 'a1'),
            ),
          );
          await carga(t);
          (o[ofrece(t)] ??= []).add(caso(h, '${e.key}${sitio ? '' : ', sin sitio'}'));
        }
      }
    }
    comparar('conversación, $rol', o);
    await FakeSupabase.closeScreen(t);
  });

  testWidgets('C33: la hoja de una alerta sin guarda ofrece lo mismo que antes ($rol)', (t) async {
    grande(t);
    final o = <String, List<String>>{};
    for (final h in _hechos) {
      // El SOS sin guarda no abre esta hoja: abre su conversación.
      if (h.source == 'panic') continue;
      for (final e in _estados.entries) {
        for (final sitio in [true, if (e.key == 'nadie va') false]) {
          final f = fila(h, e.value, sitio: sitio);
          await t.pumpWidget(const SizedBox()); // cierra la hoja anterior
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: SingleChildScrollView(
                  child: SiteAlertsCard(key: UniqueKey(), testRows: [f], includeEscalated: true),
                ),
              ),
            ),
          );
          final titulo = find.text(f['title'] as String);
          if (titulo.evaluate().isEmpty) {
            await t.tap(find.textContaining('Atendidas en'));
            await t.pump();
          }
          await t.tap(titulo.first);
          await t.pump();
          await t.pump(const Duration(milliseconds: 400));
          (o[ofrece(t)] ??= []).add(caso(h, '${e.key}${sitio ? '' : ', sin sitio'}'));
        }
      }
    }
    // Monitoreo atiende a distancia: la base ya le rechazaba la llegada y la hoja se la seguía ofreciendo.
    comparar('hoja, $rol', o, yaNo: rol == 'monitor' ? const {'Voy en camino', 'Llegué al sitio'} : const {});
    await FakeSupabase.closeScreen(t);
  });

  if (rol != 'admin') return;

  /// Aquí solo cuentan si alguien va y si está cerrada; los demás estados no cambian esta hoja.
  const estadosDeLaHoja = ['nadie va', 'va alguien', 'cerrada'];
  testWidgets('C34, C35: la hoja del administrador ofrece lo mismo que antes', (t) async {
    grande(t);
    final o = <String, List<String>>{};
    for (final h in _hechos) {
      for (final e in _estados.entries.where((e) => estadosDeLaHoja.contains(e.key))) {
        for (final (quien, guarda, otro) in const [('sin guarda', null, null), ('con guarda', 'g1', null), ('con guarda y otro', 'g1', 'g2')]) {
          final f = {...fila(h, e.value, guarda: guarda), 'alert_view_role': 'admin'};
          FakeSupabase.answers.addAll({
            'profiles': [
              {'role': 'company_admin'},
            ],
            'alerts': [f],
          });
          final a = AAlert(
            id: 'a1',
            source: h.source,
            severity: 'red',
            title: f['title'] as String,
            createdAt: DateTime.utc(2026, 12, 25, 5),
            siteId: 's1',
            guardId: guarda,
            relatedGuardId: otro,
            caseState: f['case_state'] as String,
            attendState: f['attend_state'] as String?,
            attendName: f['attend_name'] as String?,
            reviewedAt: f['reviewed_at'] == null ? null : DateTime.utc(2026, 12, 25, 6),
            card: AlertCard.parse(f['alert_card']),
          );
          final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [], assign: const {}, verifs: const [], alerts: [a]);
          await t.pumpWidget(
            MaterialApp(
              home: Scaffold(
                key: UniqueKey(),
                body: Builder(
                  builder: (c) => TextButton(onPressed: () => showAlertSheet(c, d, a, () async {}), child: const Text('abrir')),
                ),
              ),
            ),
          );
          await t.tap(find.text('abrir'));
          await carga(t);
          await t.pump(const Duration(milliseconds: 400));
          (o[ofrece(t)] ??= []).add(caso(h, '${e.key}, $quien'));
          await t.pumpWidget(const SizedBox());
        }
      }
    }
    comparar('hoja del administrador', o);
    await FakeSupabase.closeScreen(t);
  });
}
