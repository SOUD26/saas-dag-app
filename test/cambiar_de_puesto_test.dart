import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    expect(s.unconfirmedMove?.has, 'Garita');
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
    expect(s.unconfirmedMove?.has, 'Garita');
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

  test('ya se lo recibió otro y el cambio falla: no dice que sigue en el de antes', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas(null);
    await s.rotate(move('m', 'p1', 'p2'));
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?.has, isNull);
    expect(s.unconfirmedMove?.text, 'Ya no tiene Garita y el cambio a Portón no ha entrado: avise a su supervisor');
  });

  test('ya se lo recibió otro y el cambio queda retenido: se queda sin puesto, no vuelve al de antes', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = {'code': '42501', 'message': 'no'};
    FakeSupabase.answers.addAll({
      'rpc/guard_context': context(null),
      'rpc/post_checklist': [],
      'rpc/guard_duty_ended': {'post_id': 'p1', 'site_id': 's1', 'at': DateTime.now().toUtc().toIso8601String(), 'reason': 'replaced'},
    });
    await s.rotate(move('m', 'p1', 'p2'));
    expect(s.store.held.map((o) => o.id), ['m']);
    expect(s.store.dutyPostId, isNull);
    expect(s.dutyEnded, isNotNull, reason: 'se le dice por qué ya no lo tiene');
    // Por fin lo aceptan: queda en el nuevo, sin el aviso de "turno recuperado".
    FakeSupabase.failures.clear();
    FakeSupabase.answers['rpc/rotate_post'] = {'delivered': false};
    serverHas('p2');
    await s.sync();
    expect(s.store.dutyPostId, 'p2');
    expect(s.store.recoveredAt, isNull);
  });

  /// Como lo arma la pantalla de rondas. [zone]: de qué puesto es la ronda que le bajó el servidor (null: sitio sin rondas por zona).
  GuardOp scan(String id, {String? zone, String kind = 'patrol_scan'}) => GuardOp(
      id: id, kind: kind, label: 'Ronda', at: DateTime.now(),
      params: {'p_id': id, 'p_code': 'X', '_post': s.roundPost({'id': 'r', 'post_name': zone})});

  test('la ronda del puesto nuevo espera al cambio; la del puesto que ya tenía y la novedad salen', () async {
    await open();
    FakeSupabase.allDown = {'code': '503', 'message': 'sin servicio'};
    await s.enqueue(scan('antes', zone: 'Garita'));
    await s.rotate(move('m', 'p1', 'p2'));
    await s.enqueue(scan('despues', zone: 'Portón'));
    await s.enqueue(log('n'));
    FakeSupabase.allDown = null;
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.sync();
    expect(s.store.outbox.where((o) => o.kind != 'evidence').map((o) => o.id), ['m', 'despues']);
    expect(FakeSupabase.sent['rpc/patrol_scan'], {'p_id': 'antes', 'p_code': 'X'}, reason: 'sin las claves propias del teléfono');
    FakeSupabase.failures.clear();
    FakeSupabase.answers['rpc/rotate_post'] = {'delivered': true};
    serverHas('p2');
    await s.sync();
    expect(s.store.outbox.where((o) => o.kind != 'evidence'), isEmpty);
    expect((FakeSupabase.sent['rpc/patrol_scan'] as Map)['p_id'], 'despues');
  });

  test('sitio SIN rondas por zona: la ronda no espera, ni a un cambio que no entra ni a una recepción retenida', () async {
    for (final why in [bug, {'code': '42501', 'message': 'teléfono no registrado'}]) {
      await open();
      FakeSupabase.failures['rpc/rotate_post'] = why;
      serverHas('p1');
      await s.enqueue(move('m', 'p1', 'p2'));
      await s.store.setDuty('p2');
      await s.enqueue(scan('cambio'));
      await s.sync();
      expect((FakeSupabase.sent['rpc/patrol_scan'] as Map)['p_id'], 'cambio', reason: '$why');

      await open();
      FakeSupabase.failures['rpc/record_handover'] = why;
      serverHas(null);
      await s.enqueue(handover('r', 'reception', 'p2'));
      await s.store.setDuty('p2');
      await s.enqueue(scan('recepcion'));
      await s.enqueue(scan('zona', zone: 'Portón'));
      await s.sync();
      expect((FakeSupabase.sent['rpc/patrol_scan'] as Map)['p_id'], 'recepcion', reason: '$why');
      expect(s.store.outbox.where((o) => o.kind == 'patrol_scan').map((o) => o.id), ['zona'], reason: 'la de su zona sí espera a que entre');
    }
  });

  test('por zona, con el cambio sin entrar: la ronda del puesto que el servidor le tiene sale ya', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    await s.enqueue(scan('garita', zone: 'Garita'));
    await s.sync();
    expect((FakeSupabase.sent['rpc/patrol_scan'] as Map)['p_id'], 'garita');
  });

  /// Pasan 11 minutos (también si la app se cerró: queda guardado en el teléfono).
  Future<void> later() async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'guard1:${s.store.uid}:outbox';
    await prefs.setString(key, jsonEncode([
      for (final o in jsonDecode(prefs.getString(key)!) as List)
        {...o as Map, if (o['failing_since'] != null) 'failing_since': DateTime.now().subtract(const Duration(minutes: 11)).toIso8601String()},
    ]));
  }

  test('si el servidor falla siempre con un registro, a los 10 minutos se avisa al supervisor, una vez, y se sigue intentando', () async {
    await open();
    FakeSupabase.failures['rpc/add_log_entry'] = bug;
    await s.enqueue(log('n'));
    await s.sync();
    expect(s.store.failing.map((o) => o.id), ['n']);
    expect(FakeSupabase.sent.containsKey('rpc/report_rejected_op'), isFalse, reason: 'recién empieza a fallar');
    await later();
    await s.sync();
    final told = FakeSupabase.sent['rpc/report_rejected_op'] as Map;
    expect([told['p_id'], told['p_retrying']], ['n', true]);
    expect(s.store.outbox.where((o) => o.id == 'n').single.reported, isTrue);
    FakeSupabase.sent.clear();
    await s.sync();
    expect(FakeSupabase.sent.containsKey('rpc/report_rejected_op'), isFalse);
    // Entra, pero la señal se corta antes de avisarlo: el "se guardó" queda en la cola y sale después.
    FakeSupabase.failures.clear();
    FakeSupabase.failures['rpc/report_op_saved'] = {'code': '503', 'message': 'sin servicio'};
    await s.sync();
    expect(s.store.outbox.map((o) => o.kind), ['op_saved']);
    expect(s.store.failing, isEmpty, reason: 'es interno: al guarda no se le muestra');
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    await s.sync();
    expect((FakeSupabase.sent['rpc/report_op_saved'] as Map)['p_id'], 'n');
    expect(s.store.outbox, isEmpty);
  });

  test('si entra antes de los 10 minutos no se avisa nada; si al final no se acepta, se avisa como rechazo y nunca como guardado', () async {
    await open();
    FakeSupabase.failures['rpc/add_log_entry'] = bug;
    await s.enqueue(log('n'));
    await s.sync();
    FakeSupabase.failures.clear();
    await s.sync();
    expect(FakeSupabase.sent.containsKey('rpc/report_op_saved'), isFalse);

    FakeSupabase.failures['rpc/add_log_entry'] = bug;
    await s.enqueue(log('x'));
    await s.sync();
    await later();
    await s.sync();
    expect((FakeSupabase.sent['rpc/report_rejected_op'] as Map)['p_retrying'], isTrue);
    FakeSupabase.failures['rpc/add_log_entry'] = {'code': '22023', 'message': 'dato inválido'};
    await s.sync();
    final told = FakeSupabase.sent['rpc/report_rejected_op'] as Map;
    expect([told['p_id'], told['p_retrying'], told['p_error']], ['x', false, 'dato inválido']);
    expect(FakeSupabase.sent.containsKey('rpc/report_op_saved'), isFalse);
    expect(s.store.rejected.single.reported, isTrue);
  });

  test('el orden entre cambios es el de la cola: el reloj del teléfono atrasado no revive un cambio viejo', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2', min: 10));
    FakeSupabase.answers['rpc/record_handover'] = [{'r_severity': null}];
    serverHas(null);
    await s.handover(handover('e', 'delivery', 'p2', min: 5), postId: 'p2', reception: false);
    expect(s.store.outbox.where((o) => o.kind == 'rotate'), isEmpty);
    expect(s.store.dutyPostId, isNull);
  });

  test('se va con el cambio sin entrar: también entrega el puesto que el servidor le tenía, para que no quede solo sin que nadie sepa', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    FakeSupabase.answers['rpc/record_handover'] = [{'r_severity': null}];
    await s.handover(handover('e', 'delivery', 'p2', min: 5), postId: 'p2', reception: false);
    final last = FakeSupabase.sent['rpc/record_handover'] as Map;
    expect([last['p_kind'], last['p_post_id'], last['p_client_id']], ['delivery', 'p1', 'm']);
    expect(s.store.outbox.where((o) => o.kind != 'evidence'), isEmpty);
  });

  test('si esa entrega del puesto anterior también falla, no detiene su siguiente turno', () async {
    await open();
    FakeSupabase.failures['rpc/rotate_post'] = bug;
    serverHas('p1');
    await s.rotate(move('m', 'p1', 'p2'));
    var n = 0;
    FakeSupabase.answers['rpc/record_handover'] = (Uri _) {
      if (++n == 1) FakeSupabase.failures['rpc/record_handover'] = bug; // entra la entrega y falla la que sigue
      return [{'r_severity': null}];
    };
    await s.handover(handover('e', 'delivery', 'p2', min: 5), postId: 'p2', reception: false);
    expect(s.store.outbox.where((o) => o.kind == 'handover').map((o) => o.params['p_post_id']), ['p1']);
    FakeSupabase.sent.clear();
    await s.enqueue(GuardOp(id: 'v', kind: 'verification', label: 'Inicio', at: DateTime.now(), params: {'p_kind': 'shift_start', 'p_site_id': 's1'}));
    await s.sync();
    expect(FakeSupabase.sent.containsKey('rpc/record_verification'), isTrue);
  });

  test('servidor caído, saturado o boleto vencido: se para y se espera; un error de este registro, no', () {
    for (final c in [null, '', '502', '504', '08006', '53300', '57014', '25006', 'PGRST000', 'PGRST003', 'PGRST301']) {
      expect(GuardStore.failedOnlyThis(c), isFalse, reason: '$c');
    }
    for (final c in ['55000', '40P01', '55P03', 'XX000', '42883', '23502', '22012', 'PGRST202', 'PGRST116']) {
      expect(GuardStore.failedOnlyThis(c), isTrue, reason: c);
    }
  });

  test('cambio no aceptado: dice el motivo, qué puesto tiene y qué hacer', () {
    const why = 'No puede recibir Portón: a las 21:30 se le avisó que ya no fuera a cubrir ese puesto.';
    expect(moveRefusedText(from: 'Garita', to: 'Portón', has: 'Garita', why: why),
        '$why\nTodavía no tiene Portón: su puesto sigue siendo Garita. Avise a su supervisor.');
    expect(moveRefusedText(from: 'Garita', to: 'Portón', has: null, why: why),
        '$why\nYa no tiene Garita y tampoco tiene Portón. Avise a su supervisor.');
    // Sin motivo (no respondió el servidor) no queda un renglón vacío.
    expect(moveRefusedText(from: 'Garita', to: 'Portón', has: 'Garita'),
        'Todavía no tiene Portón: su puesto sigue siendo Garita. Avise a su supervisor.');
  });

  test('recepción no aceptada: si el puesto no le toca no se le pide repetir; en lo demás, sí', () {
    const why = 'No puede recibir Garita: a las 21:30 se canceló su ida a cubrir ese puesto. Si lo necesitan ahí, su supervisor tiene que mandarlo otra vez y entonces podrá recibirlo.';
    expect(receptionRefusedText(why), '$why\nLlame a su supervisor.');
    expect(receptionRefusedText('la lista de implementos está incompleta'),
        'la lista de implementos está incompleta\nAvise a su supervisor y vuelva a intentarlo.');
    expect(receptionRefusedText(null), 'Avise a su supervisor y vuelva a intentarlo.');
  });
}
