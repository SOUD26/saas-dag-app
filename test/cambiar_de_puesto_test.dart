import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';

import 'support/fake_supabase.dart';

/// "Cambiar de puesto": el teléfono no da por suyo el puesto nuevo hasta que el servidor lo confirma, y si ese registro falla
/// lo demás de la cola sale igual. El caso real: dos guardas se cruzan y el servidor contestaba 55000 al segundo.
void main() {
  late GuardSession s;
  const bug = {'code': '55000', 'message': 'record "d" is not assigned yet'};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  tearDown(() {
    FakeSupabase.failures.clear();
    FakeSupabase.answers.clear();
    FakeSupabase.sent.clear();
    FakeSupabase.allDown = null;
  });

  Map<String, dynamic> context(String? post) => {
        'sites': [
          {
            'site_id': 's1', 'name': 'Casa', 'posts': [
              {'id': 'p1', 'name': 'Garita'},
              {'id': 'p2', 'name': 'Portón'},
            ],
          },
        ],
        'duty': post == null ? null : {'post_id': post, 'since': DateTime.now().subtract(const Duration(hours: 2)).toUtc().toIso8601String()},
      };

  /// El servidor contesta que el guarda está en [post].
  void serverHas(String? post) => FakeSupabase.answers.addAll({'rpc/guard_context': context(post), 'rpc/post_checklist': []});

  Future<void> open() async {
    final store = await GuardStore.open('u${DateTime.now().microsecondsSinceEpoch}');
    await store.setContext(context('p1'));
    await store.markContextFresh(DateTime.now());
    await store.setDuty('p1');
    s = GuardSession(store, const Profile(id: FakeSupabase.uid, fullName: 'Guarda', role: AppRole.guard, active: true));
    expect(s.dutyConfirmed, isTrue);
  }

  final t0 = DateTime.now().subtract(const Duration(minutes: 30));
  GuardOp move(String id, String from, String to, {int min = 0}) => GuardOp(
      id: id, kind: 'rotate', label: 'Cambio de puesto', at: t0.add(Duration(minutes: min)),
      params: {'p_client_id': id, 'p_from_post': from, 'p_to_post': to});
  GuardOp log(String id) => GuardOp(id: id, kind: 'log', label: 'Novedad', at: DateTime.now(), params: {'p_id': id});
  GuardOp handover(String id, String kind, String post, {int min = 0}) => GuardOp(
      id: id, kind: 'handover', label: kind, at: t0.add(Duration(minutes: min)), params: {'p_kind': kind, 'p_post_id': post});

  test('aceptado: queda en el puesto nuevo y confirmado', () async {
    await open();
    FakeSupabase.answers['rpc/rotate_post'] = {'delivered': false};
    serverHas('p2');
    await s.rotate(move('m', 'p1', 'p2'));
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isTrue);
    expect(s.unconfirmedMove, isNull);
  });

  test('sin señal: trabaja con el nuevo, pero dice que no está confirmado y cuál tiene su empresa', () async {
    await open();
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await s.rotate(move('m', 'p1', 'p2'));
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?['name'], 'Garita');
    // Vuelve la señal: se envía solo y se confirma.
    FakeSupabase.allDown = null;
    FakeSupabase.answers['rpc/rotate_post'] = {'delivered': false};
    serverHas('p2');
    await s.sync();
    expect(s.store.outbox, isEmpty);
    expect(s.dutyConfirmed, isTrue);
    expect(s.unconfirmedMove, isNull);
  });

  test('el servidor falla con el cambio: lo registrado después sale igual, y el cambio sigue sin confirmar', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    await s.store.enqueue(log('n1'));
    await s.store.enqueue(log('n2'));
    await s.sync();
    expect(s.store.results.keys, isNot(contains('m')));
    expect(FakeSupabase.sent['rpc/add_log_entry'], {'p_id': 'n2'});
    expect(s.store.outbox.map((o) => o.id), contains('m'));
    expect(s.store.outbox.where((o) => o.kind == 'log'), isEmpty);
    expect(s.online, isTrue, reason: 'el servidor contestó: no es falta de señal');
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?['name'], 'Garita');
  });

  test('no aceptado: el teléfono vuelve al puesto que tenía, también si la respuesta llega después', () async {
    await open();
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await s.rotate(move('m', 'p1', 'p2'));
    expect(s.store.dutyPostId, 'p2');
    FakeSupabase.allDown = null;
    FakeSupabase.failures['rpc/rotate_post'] = {'code': '42501', 'message': 'puesto no encontrado'};
    serverHas('p1');
    await s.sync();
    expect(s.store.dutyPostId, 'p1');
    expect(s.store.held.map((o) => o.id), ['m']);
    // Y si después sí lo aceptan, pasa al nuevo sin que el guarda haga nada.
    FakeSupabase.failures.clear();
    FakeSupabase.answers['rpc/rotate_post'] = {'delivered': true};
    serverHas('p2');
    await s.sync();
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isTrue);
  });

  test('un cambio que no entró no lo devuelve al puesto que ya dejó', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    FakeSupabase.answers['rpc/record_handover'] = [{'r_severity': null}];
    serverHas(null);
    await s.handover(handover('e', 'delivery', 'p2', min: 5), postId: 'p2', reception: false);
    expect(s.store.outbox.where((o) => o.kind == 'rotate'), isEmpty, reason: 'ya entregó y se fue');
    expect(s.store.rejected.map((o) => o.id), ['m'], reason: 'no desaparece en silencio: queda avisado');
    expect(s.store.dutyPostId, isNull);
  });

  test('repite el cambio y el segundo entra: queda en el nuevo, no en el viejo', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = {'code': '42501', 'message': 'no'};
    serverHas('p1');
    await s.rotate(move('m1', 'p1', 'p2'));
    expect(s.store.dutyPostId, 'p1');
    await s.enqueue(move('m2', 'p1', 'p2', min: 5));
    // El primero sigue sin aceptarse; el segundo sí.
    FakeSupabase.failures.clear();
    var n = 0;
    FakeSupabase.answers['rpc/rotate_post'] = (Uri _) => ++n;
    serverHas('p2');
    await s.sync();
    expect(s.store.dutyPostId, 'p2');
    expect(s.store.outbox, isEmpty);
  });

  test('un cambio que no entró, y luego recibe ese mismo puesto: sigue en él', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    FakeSupabase.answers['rpc/record_handover'] = [{'r_severity': null}];
    serverHas('p2');
    await s.handover(handover('r', 'reception', 'p2', min: 5), postId: 'p2', reception: true);
    expect(s.store.rejected.map((o) => o.id), ['m']);
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isTrue);
  });

  test('el inicio de turno que falla en el servidor no hace rechazar el puesto: el relevo espera su turno', () async {
    await open();
    await s.store.setDuty(null);
    FakeSupabase.failures['rpc/record_verification'] = {'code': 'XX000', 'message': 'falla'};
    serverHas(null);
    await s.enqueue(GuardOp(id: 'v', kind: 'verification', label: 'Inicio', at: t0, params: {'p_kind': 'shift_start', 'p_site_id': 's1'}));
    await s.enqueue(log('n1'));
    await s.handover(handover('r', 'reception', 'p1', min: 1), postId: 'p1', reception: true);
    expect(s.store.outbox.map((o) => o.kind).where((k) => k != 'evidence'), ['verification', 'handover']);
    expect(s.store.held, isEmpty, reason: 'una falla del servidor no bloquea el inicio de turno');
    expect(s.store.dutyPostId, 'p1');
    expect(FakeSupabase.sent.containsKey('rpc/record_handover'), isFalse);
  });

  test('servidor caído, saturado o boleto vencido: se para y se espera; un error de este registro, no', () {
    for (final c in [null, '', '502', '504', '08006', '40001', '53300', '57014', '55P03', '25006', 'PGRST000', 'PGRST003', 'PGRST301']) {
      expect(GuardStore.failedOnlyThis(c), isFalse, reason: '$c');
    }
    for (final c in ['55000', 'XX000', '42883', '23502', '22012', 'PGRST202', 'PGRST116']) {
      expect(GuardStore.failedOnlyThis(c), isTrue, reason: c);
    }
  });
}
