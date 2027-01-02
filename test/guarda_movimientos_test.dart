import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/notebook/note_sender.dart';
import 'package:saas_dag_app/notebook/notebook.dart';
import 'package:saas_dag_app/screens/guard/guard_session.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/notebook.dart';

/// Recibir, entregar y cambiar de puesto (docs/disenos/la-app-sube-por-la-puerta.md, C20, C42 y C54): el teléfono no da por suyo un
/// puesto hasta que el servidor lo confirma, y lo que pasó lo dice el cuaderno, no que falte un dato. Qué pasa con lo que va detrás de
/// otra lo decide la base (`supabase/tests/puerta_dependencias.sql`).
void main() {
  late GuardSession s;
  const me = Profile(id: FakeSupabase.uid, fullName: 'Guarda', role: AppRole.guard, active: true);
  const fails = {'answer': 'otra_vez'};
  Map<String, Object?> no(String why) => {'answer': 'no_aplicada', 'reason': why, 'told': true};

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await FakeSupabase.start();
    await FakeSupabase.signIn();
  });
  tearDown(() {
    NoteSender.instance.stop();
    for (final m in [FakeSupabase.answers, FakeSupabase.failures, FakeSupabase.sent]) {
      m.clear();
    }
  });

  final since = DateTime.now().subtract(const Duration(hours: 2));
  Map<String, dynamic> context(String? post, {DateTime? at}) => {
        'sites': [
          {
            'site_id': 's1', 'name': 'Casa', 'posts': [
              {'id': 'p1', 'name': 'Garita'},
              {'id': 'p2', 'name': 'Portón'},
            ],
          },
        ],
        'duty': post == null ? null : {'post_id': post, 'since': (at ?? since).toUtc().toIso8601String()},
      };

  /// El servidor contesta que el guarda está en [post].
  void serverHas(String? post, {DateTime? at}) =>
      FakeSupabase.answers.addAll({'rpc/guard_context': context(post, at: at), 'rpc/post_checklist': [], 'rpc/guard_duty_ended': <String, dynamic>{}});

  Future<void> open({String? at = 'p1'}) async {
    SharedPreferences.setMockInitialValues({});
    quietPhone();
    await Notebook.openForTest(MemoryFiles());
    NoteSender.instance.stop();
    await NoteSender.instance.start(FakeSupabase.uid, role: AppRole.guard);
    final store = await GuardStore.open(FakeSupabase.uid);
    await store.setContext(context(at));
    await store.markContextFresh(DateTime.now());
    await store.setDuty(at);
    s = GuardSession(store, me);
    addTearDown(s.dispose);
  }

  Future<NoteState> move(String id, String from, String to) =>
      s.rotate(label: 'Cambio de puesto', data: {'p_client_id': id, 'p_from_post': from, 'p_to_post': to});
  Future<Note> handover(String id, String kind, String post) =>
      s.handover(label: kind, data: {'p_client_id': id, 'p_kind': kind, 'p_post_id': post}, postId: post, reception: kind == 'reception');
  Future<Note> log(String id) => s.note(id: id, kind: 'log', label: 'Novedad', data: {'p_id': id});
  Future<void> again() async {
    await NoteSender.instance.tryNow();
    await s.refresh();
  }

  test('Cambio aceptado: queda en el puesto nuevo y confirmado', () async {
    await open();
    serverDoor((_) => [serverHas('p2'), null].last);
    expect(await move('m', 'p1', 'p2'), NoteState.applied);
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isTrue);
    expect(s.unconfirmedMove, isNull);
  });

  test('Cambio sin señal: trabaja con el nuevo, pero dice que no está confirmado y cuál tiene su empresa', () async {
    await open();
    serverDoor((_) => throw ClientException('sin red'));
    expect(await move('m', 'p1', 'p2'), NoteState.waiting);
    expect(s.store.dutyPostId, 'p2');
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?.has, 'Garita');
    serverDoor((_) => [serverHas('p2'), null].last);
    await again();
    expect(s.pending, 0);
    expect(s.dutyConfirmed, isTrue);
    expect(s.unconfirmedMove, isNull);
  });

  test('El servidor falla solo con el cambio: lo registrado después sale igual, y el cambio sigue sin confirmar', () async {
    await open();
    serverHas('p1');
    final got = serverDoor((n) => n['p_kind'] == 'rotate' ? fails : null);
    expect(await move('m', 'p1', 'p2'), NoteState.waiting);
    await s.sent(await log('n1'));
    await s.sent(await log('n2'));
    expect([for (final n in got) n['p_id']], ['m', 'n1', 'n2']);
    expect(NoteSender.instance.trouble, SendTrouble.none, reason: 'el servidor contestó: no es falta de señal');
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?.has, 'Garita');
  });

  test('Cambio no aceptado: el teléfono vuelve al puesto que tenía, también si la respuesta llega después', () async {
    await open();
    serverHas('p1');
    serverDoor((_) => no('puesto no encontrado'));
    expect(await move('m', 'p1', 'p2'), NoteState.refused);
    expect(s.store.dutyPostId, 'p1');

    await open();
    serverDoor((_) => throw ClientException('sin red'));
    await move('m', 'p1', 'p2');
    expect(s.store.dutyPostId, 'p2');
    serverHas('p1');
    serverDoor((_) => {'answer': 'por_revisar', 'reason': 'no tiene turnos en Portón', 'told': true});
    await again();
    expect(s.store.dutyPostId, 'p1');
    // Y si después se lo aplican, pasa al nuevo sin que el guarda haga nada.
    serverHas('p2');
    await s.refresh();
    expect(s.store.dutyPostId, 'p2');
  });

  test('Ya se lo recibió otro y el cambio no entra: se queda sin puesto, no vuelve al de antes', () async {
    await open();
    serverHas(null);
    FakeSupabase.answers['rpc/guard_duty_ended'] = {'post_id': 'p1', 'site_id': 's1', 'at': DateTime.now().toUtc().toIso8601String(), 'reason': 'replaced'};
    serverDoor((_) => no('no'));
    await move('m', 'p1', 'p2');
    expect(s.store.dutyPostId, isNull);
    expect(s.dutyEnded, isNotNull, reason: 'se le dice por qué ya no lo tiene');
  });

  test('Ya se lo recibió otro y el servidor falla con el cambio: no dice que sigue en el de antes', () async {
    await open();
    serverHas(null);
    serverDoor((_) => fails);
    await move('m', 'p1', 'p2');
    await s.refresh();
    expect(s.dutyConfirmed, isFalse);
    expect(s.unconfirmedMove?.text, 'Ya no tiene Garita y el cambio a Portón no ha entrado: avise a su supervisor');
  });

  test('Entrega después de un cambio que no ha entrado: no vuelve al puesto que ya dejó', () async {
    await open();
    serverHas('p1');
    serverDoor((n) => n['p_kind'] == 'rotate' ? fails : null);
    await move('m', 'p1', 'p2');
    serverHas(null);
    await handover('e', 'delivery', 'p2');
    expect(s.store.dutyPostId, isNull);
  });

  test('C20 una recepción que no entró: el teléfono vuelve a lo que diga el servidor y queda el renglón con su motivo', () async {
    await open(at: null);
    serverHas(null);
    serverDoor((_) => no('ese puesto ya lo tiene Ana'));
    final n = await handover('r', 'reception', 'p1');
    expect(s.store.book.stateOf(n.id), NoteState.refused);
    expect(s.store.dutyPostId, isNull);
    expect(s.store.book.answeredOf(FakeSupabase.uid).single.end!.reason, 'ese puesto ya lo tiene Ana');
    expect(s.unread, 1);
  });

  test('C54 recibe, entra y la respuesta se pierde: al repetir dice que entró, con sus novedades, y nunca "no hay señal"', () async {
    await open(at: null);
    var times = 0;
    final got = serverDoor((n) {
      serverHas('p1', at: DateTime.parse(n['p_said'] as String));
      if (++times == 1) throw ClientException('se perdió la respuesta');
      return {'answer': 'aplicada', 'result': {'r_severity': 'orange', 'r_detail': 'falta la linterna'}};
    });
    final n = await handover('r', 'reception', 'p1');
    expect(s.store.book.stateOf(n.id), NoteState.waiting);
    await again();
    expect([for (final g in got) g['p_id']], ['r', 'r']);
    expect(s.store.book.stateOf(n.id), NoteState.applied);
    expect((s.store.book.endOf(n.id)!.result as Map)['r_severity'], 'orange');
    expect(s.dutyConfirmed, isTrue);
  });

  test('C42 le aplican el inicio y la recepción con él en el puesto: queda en turno solo, con la hora verdadera y sin el aviso de "pudo perderse"', () async {
    await open(at: null);
    serverHas(null);
    serverDoor((_) => {'answer': 'por_revisar', 'reason': 'no tiene turnos asignados en Casa', 'told': true});
    final start = await s.note(id: 'i', kind: 'verification', label: 'Inicio de turno', data: {'p_client_id': 'i', 'p_kind': 'shift_start', 'p_site_id': 's1'});
    await s.sent(start);
    await handover('r', 'reception', 'p1');
    expect(s.store.dutyPostId, isNull);
    expect(s.startInReview?.id, 'i');
    await s.store.book.read(s.store.book.answeredOf(FakeSupabase.uid)); // ya lo leyó y lo quitó de la vista
    expect(s.startInReview?.id, 'i');

    final six = DateTime(2027, 1, 1, 6);
    serverHas('p1', at: six);
    await s.refresh();
    expect(s.store.dutyPostId, 'p1');
    expect(s.store.startApplied?.post, 'Garita');
    expect(s.store.startApplied?.since.isAtSameMomentAs(six), isTrue);
    expect(s.store.recoveredAt, isNull);
    expect(s.startInReview, isNull);
  });

  test('C80 entrega y recibe, y las dos respuestas llegan casi a la vez: no lee que su turno "se recuperó" y pudo perder algo', () async {
    await open();
    var up = false;
    serverDoor((_) => up ? null : throw ClientException('sin red'));
    await handover('e', 'delivery', 'p1');
    await handover('r', 'reception', 'p2');
    await s.store.setDuty('p2', since: DateTime.now().subtract(const Duration(minutes: 10))); // lo anotó hace rato, sin señal
    serverHas('p2');
    // La primera relectura salió antes de que entrara la recepción, y se lee cuando ya entró.
    var reads = 0;
    FakeSupabase.answers['rpc/guard_context'] = (Uri _) => ++reads == 1 ? Future.delayed(const Duration(milliseconds: 200), () => context(null)) : context('p2');
    up = true;
    await NoteSender.instance.tryNow();
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(reads, greaterThanOrEqualTo(2));
    expect(s.store.dutyPostId, 'p2');
    expect(s.store.recoveredAt, isNull);
  });
}
