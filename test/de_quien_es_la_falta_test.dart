import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/push/notice_router.dart';
import 'package:saas_dag_app/screens/admin/admin_data.dart';
import 'package:saas_dag_app/screens/admin/admin_shifts.dart';
import 'package:saas_dag_app/screens/admin/relief_contacts.dart';
import 'package:saas_dag_app/screens/guard/guard_faults_page.dart';
import 'package:saas_dag_app/screens/guard/guard_home.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/sites/alert_history.dart';
import 'package:saas_dag_app/screens/sites/case_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show person, settle, show;

/// De quién es la falta, en pantalla (docs/disenos/de-quien-es-la-falta.md). Lo decide la base; aquí se mira que la pantalla
/// diga el nombre y la explicación, que no marque nada por su cuenta y que el guarda llegue a su falta desde el aviso.
void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const juan = '00000000-0000-0000-0000-0000000000aa', beto = '00000000-0000-0000-0000-0000000000bb';
  const ausente = 'Posible falta de Juan: ausencia. Debía recibir Garita a las 6:00 PM y no llegó. Usted decide.';

  setUpAll(() async {
    await FakeSupabase.start();
    await FakeSupabase.signIn();
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/geolocator'),
        (c) async => switch (c.method) {
              'checkPermission' || 'requestPermission' => 2,
              'isLocationServiceEnabled' => true,
              'getLastKnownPosition' => null,
              _ => throw PlatformException(code: 'sin GPS'),
            });
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/geolocator_service_updates'), (_) async => null);
    messenger.setMockMethodCallHandler(const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (c) async => c.method == 'requestPermissions' ? {for (final p in c.arguments as List) p: 1} : 1);
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FakeSupabase.answers.clear();
    FakeSupabase.failures.clear();
    FakeSupabase.sent.clear();
    NoticeRouter.instance.pending.value = null;
  });

  Map<String, Object?> person37({String? guard = juan, String? name = 'Juan', String? fault = 'absent', String? label = 'Ausencia', String? why = ausente,
          List<String> notes = const [], String? recorded, String? recordedName, String? changed}) =>
      {
        'guard_id': guard, 'name': name, 'fault': fault, 'fault_label': label, 'shift_id': null, 'why': why, 'notes': notes,
        'talk_guard_id': beto, 'talk_name': 'Beto', 'recorded_guard_id': recorded, 'recorded_name': recordedName, 'changed': changed,
      };
  Map<String, Object?> nobody(String? why, [List<String> notes = const []]) =>
      person37(guard: null, name: null, fault: null, label: null, why: why, notes: notes);

  Map<String, Object?> alert({String state = 'open', String? outcome, String? fault, String? faultGuard, bool pending = true}) => {
        'id': 'a1', 'alert_view_role': 'admin', 'guard_id': beto, 'fault_guard_id': faultGuard, 'source': 'relief', 'title': 'Puesto sin guarda',
        'created_at': DateTime.now().toUtc().toIso8601String(), 'case_no': 7, 'case_state': state, 'case_outcome': outcome, 'fault_type': fault,
        'closed_role': state == 'closed' ? 'admin' : null, 'closed_name': state == 'closed' ? 'Josselyn' : null,
        'reopen_count': 0, 'alert_admin_only': false, 'review_pending': pending, 'suggested_fault': 'absent', 'alert_card': <String, Object?>{},
      };

  Future<void> openCase(WidgetTester t, Object? who, {Map<String, Object?>? a}) async {
    FakeSupabase.answers['alerts'] = [a ?? alert()];
    FakeSupabase.answers['rpc/case_fault_person'] = who;
    await show(t, Scaffold(body: SingleChildScrollView(child: CasePanel(key: UniqueKey(), alertId: 'a1'))), size: const Size(360, 1600));
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text).last);
    await t.tap(find.text(text).last);
    await settle(t);
  }

  Finder inDialog(Finder f) => find.descendant(of: find.byType(AlertDialog), matching: f);
  List<String?> marks(WidgetTester t) => [for (final r in t.widgetList<RadioListTile<String>>(inDialog(find.byType(RadioListTile<String>)))) r.groupValue];

  group('El cuadro de cerrar', () {
    testWidgets('C24 abre sin nada marcado, dice el nombre y no deja guardar sin elegir', (t) async {
      await openCase(t, person37());
      expect(find.text(ausente), findsOneWidget, reason: 'el caso ya lo dice antes de abrir el cuadro');
      await tap(t, 'Confirmar falta o justificar');
      expect(marks(t), [null, null]);
      expect(inDialog(find.text(ausente)), findsOneWidget);
      expect(inDialog(find.text('Falta de Juan')), findsOneWidget);
      expect(inDialog(find.text('Se registra y se le avisa.')), findsOneWidget);
      expect(find.textContaining('guarda de turno'), findsNothing);
      await t.enterText(inDialog(find.byType(TextField)), 'No contestó el teléfono');
      await tap(t, 'Guardar');
      expect(find.text('Elija un resultado.'), findsOneWidget);
      expect(FakeSupabase.sent['rpc/case_close'], isNull);

      await tap(t, 'Falta de Juan');
      expect(inDialog(find.text('Ausencia (no llegó al puesto)')), findsOneWidget, reason: 'el tipo que dice la base');
      await tap(t, 'Guardar');
      expect(FakeSupabase.sent['rpc/case_close'], {
        'p_alert_id': 'a1', 'p_outcome': 'fault', 'p_fault_type': 'absent', 'p_note': 'No contestó el teléfono', 'p_guard_id': juan,
        'p_seen_fault': 'absent',
      });
      expect(find.text('Falta registrada en el historial de Juan. Ya le avisamos.'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C24 justificada: se guarda sin nombrar a nadie', (t) async {
      await openCase(t, person37());
      await tap(t, 'Confirmar falta o justificar');
      await tap(t, 'Justificada');
      await t.enterText(inDialog(find.byType(TextField)), 'Tenía permiso');
      await tap(t, 'Guardar');
      expect(FakeSupabase.sent['rpc/case_close'],
          {'p_alert_id': 'a1', 'p_outcome': 'justified', 'p_fault_type': null, 'p_note': 'Tenía permiso', 'p_guard_id': null, 'p_seen_fault': null});
      await FakeSupabase.closeScreen(t);
    });

    for (final (seen, who, name) in [('absent', person37(), 'Juan'), ('none', nobody('Según los registros nadie faltó.'), 'Beto')]) {
      testWidgets('C89 manda la falta que mostraba ($seen), no la que se eligió', (t) async {
        await openCase(t, who);
        await tap(t, 'Confirmar falta o justificar');
        await tap(t, 'Falta de $name');
        await t.tap(inDialog(find.byType(DropdownButtonFormField<String>)));
        await settle(t);
        await tap(t, faultTypes['late']!);
        await t.enterText(inDialog(find.byType(TextField)), 'Se revisó con el sitio');
        await tap(t, 'Guardar');
        final sent = FakeSupabase.sent['rpc/case_close']! as Map;
        expect((sent['p_fault_type'], sent['p_guard_id'], sent['p_seen_fault']), ('late', name == 'Juan' ? juan : beto, seen));
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C24 si la falta cambió de persona, dice de quién es ahora una sola vez y no guarda', (t) async {
      const now = 'No se guardó: ahora la posible falta es de Juan, no de Beto. Revise el caso y vuelva a cerrarlo.';
      FakeSupabase.failures['rpc/case_close'] = const {'code': '22023', 'message': now};
      await openCase(t, person37());
      await tap(t, 'Confirmar falta o justificar');
      await tap(t, 'Falta de Juan');
      await t.enterText(inDialog(find.byType(TextField)), 'No llegó');
      await tap(t, 'Guardar');
      expect(find.text(now), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C24 si no se sabe de quién es, lo dice, deja justificar y deja reintentar', (t) async {
      await openCase(t, person37());
      FakeSupabase.failures['rpc/case_fault_person'] = const {'code': '57014', 'message': 'x'};
      await tap(t, 'Confirmar falta o justificar');
      expect(find.textContaining('No se pudo saber de quién es la posible falta'), findsOneWidget);
      await tap(t, 'Falta del guarda');
      expect(marks(t), [null, null], reason: 'sin nombre no se puede elegir');
      await tap(t, 'Justificada');
      expect(marks(t), ['justified', 'justified']);
      FakeSupabase.failures.clear();
      await t.tap(inDialog(find.text('Reintentar')));
      await settle(t);
      expect(inDialog(find.text('Falta de Juan')), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    // Los textos los arma la base (supabase/tests/de_quien_es_la_falta.sql los mira uno por uno). Aquí: salen enteros y se puede
    // registrar la falta de la persona de quien habla el caso, porque la administración puede no estar de acuerdo.
    for (final (what, who) in [
      ('nadie faltó', nobody('Según los registros nadie faltó: Beto entregó a las 6:02 PM, a su hora, y no había relevo programado.')),
      ('cambió de puesto', nobody('Según los registros nadie faltó: Beto pasó de Garita a Portón a las 3:10 PM. El sistema no guarda quién lo ordenó: si nadie lo autorizó, puede registrar la falta.')),
      ('lo mandaron a cubrir', nobody('Según los registros nadie faltó: Beto dejó Garita a las 3:10 PM porque Sahir lo mandó a cubrir Casa.')),
      ('se fue quien cubría', nobody(null, ['Sahir cubría Garita y se fue a las 9:10 PM sin que nadie recibiera. Lo revisa la administración.'])),
      ('ya tiene su caso', nobody('Según los registros nadie faltó: La ausencia de Juan ya está en su caso #41.')),
      ('encontró el puesto ocupado', nobody('Según los registros nadie faltó: Juan inició turno a las 5:58 PM, pero Garita ya la tenía Ana. No se le propone falta.')),
      ('caso anterior a las estancias', nobody(null, ['Este caso es de antes del 26 de diciembre: el sistema no guardaba quién dejó el puesto. Revise la conversación antes de decidir.'])),
    ]) {
      testWidgets('C25 sin falta propuesta el cuadro explica por qué: $what', (t) async {
        await openCase(t, who);
        await tap(t, 'Confirmar falta o justificar');
        for (final line in [if (who['why'] != null) who['why']! as String, ...who['notes']! as List<String>]) {
          expect(inDialog(find.text(line)), findsOneWidget);
        }
        expect(marks(t), [null, null]);
        expect(inDialog(find.text('Falta de Beto')), findsOneWidget);
        await FakeSupabase.closeScreen(t);
      });
    }

    testWidgets('C25 con falta propuesta y algo más que saber, salen los dos', (t) async {
      const luis = 'A las 6:30 PM le dieron este turno a Luis. La ausencia es de Juan, que lo tenía a las 6:00 PM. A Luis no se le propone falta.';
      await openCase(t, person37(notes: const [luis]));
      await tap(t, 'Confirmar falta o justificar');
      expect(inDialog(find.text(ausente)), findsOneWidget);
      expect(inDialog(find.text(luis)), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C25 una alerta que no es de un puesto (ronda, foto): dice la persona y la falta', (t) async {
      await openCase(t, person37(guard: beto, name: 'Beto', fault: 'round_missed', label: 'Ronda no hecha', why: null));
      await tap(t, 'Confirmar falta o justificar');
      expect(inDialog(find.text('Posible falta de Beto: ronda no hecha. Usted decide.')), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('El caso cerrado', () {
    const changed = 'Los registros cambiaron: Juan recibió Garita a las 5:58 PM sin señal. Si la falta no va, use "Cambiar el resultado".';

    testWidgets('dice de quién es la falta y si los registros cambiaron; corregir tampoco sale marcado', (t) async {
      await openCase(t, person37(guard: null, name: null, fault: null, label: null, why: null, recorded: juan, recordedName: 'Juan', changed: changed),
          a: alert(state: 'closed', outcome: 'fault', fault: 'absent', faultGuard: juan, pending: false));
      expect(find.text('Falta de Juan: Ausencia (no llegó al puesto)'), findsOneWidget);
      expect(find.text(changed), findsOneWidget);
      await tap(t, 'Cambiar resultado');
      expect(marks(t), [null, null]);
      expect(inDialog(find.text('Falta de Juan')), findsOneWidget, reason: 'corregir el tipo sigue siendo de quien ya la tiene');
      await tap(t, 'Justificada');
      await t.enterText(inDialog(find.byType(TextField)), 'Sí llegó, sin señal');
      await tap(t, 'Guardar');
      expect((FakeSupabase.sent['rpc/case_change']! as Map)['p_guard_id'], isNull);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C89 al corregir el tipo manda que la pantalla decía que nadie faltó', (t) async {
      await openCase(t, person37(guard: null, name: null, fault: null, label: null, why: null, recorded: juan, recordedName: 'Juan', changed: changed),
          a: alert(state: 'closed', outcome: 'fault', fault: 'absent', faultGuard: juan, pending: false));
      await tap(t, 'Cambiar resultado');
      await tap(t, 'Falta de Juan');
      await t.enterText(inDialog(find.byType(TextField)), 'Se revisó con el sitio');
      await tap(t, 'Guardar');
      final sent = FakeSupabase.sent['rpc/case_change']! as Map;
      expect((sent['p_guard_id'], sent['p_seen_fault']), (juan, 'none'));
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('el historial busca la falta por la persona que la tiene, no por la de la conversación', (t) async {
      final at = DateTime.now().toUtc().toIso8601String();
      FakeSupabase.answers['rpc/case_files'] = [
        {'id': 'a1', 'case_no': 7, 'title': 'Puesto sin guarda', 'created_at': at, 'site_name': 'Casa', 'guard_id': beto, 'guard_name': 'Beto',
          'fault_guard_id': juan, 'fault_guard_name': 'Juan', 'case_state': 'closed', 'case_outcome': 'fault', 'fault_type': 'absent', 'closed_role': 'admin', 'reopen_count': 0},
        {'id': 'a2', 'case_no': 8, 'title': 'Puesto sin guarda', 'created_at': at, 'site_name': 'Casa', 'guard_id': beto, 'guard_name': 'Beto',
          'fault_guard_id': null, 'case_state': 'open', 'review_pending': true, 'suggested_fault': null, 'reopen_count': 0},
      ];
      await show(t, const AlertHistoryPage(), size: const Size(360, 2400));
      expect(find.textContaining('Falta de Juan: Ausencia'), findsOneWidget);
      expect(find.text('Consecuencia: por decidir'), findsOneWidget);
      expect(find.text('Por revisar'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('Turnos', () {
    AShift shift({DateTime? assignedAt, String? from, String? absenceOf}) => AShift(
        id: 't1', siteId: 's1', guardId: juan, startsAt: DateTime(2026, 12, 26, 18), endsAt: DateTime(2026, 12, 27, 6), grace: 10, cancelled: false,
        status: 'ausente', assignedAt: assignedAt, assignedFrom: from, absenceOf: absenceOf);

    Future<void> openShift(WidgetTester t, AShift x, {void Function()? reloaded}) async {
      final d = AdminData(companyId: 'c1', clients: const [], sites: const [], guards: const [AGuard(juan, 'Juan', true)], assign: const {}, verifs: const []);
      await show(t, Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showShiftSheet(c, d, x, () async => reloaded?.call()), child: const Text('abrir')))),
          size: const Size(360, 1400));
      await tap(t, 'abrir');
    }

    testWidgets('"Cerrar ausencia" dice el nombre, no marca nada y muestra lo que contesta el servidor', (t) async {
      const said = 'Ausencia cerrada. Quedó en su caso. La alerta del puesto sigue abierta.';
      var reloads = 0;
      FakeSupabase.answers['rpc/close_shift_absence'] = {'message': said};
      await openShift(t, shift(), reloaded: () => reloads++);
      await tap(t, 'Cerrar ausencia (justificada o falta)');
      expect(find.text('Ausencia de Juan'), findsOneWidget);
      expect(marks(t), [null, null]);
      await t.enterText(inDialog(find.byType(TextField)), 'No contestó');
      await tap(t, 'Cerrar ausencia');
      expect(find.text('Elija un resultado.'), findsOneWidget);
      await tap(t, 'Falta de Juan');
      await tap(t, 'Cerrar ausencia');
      expect(FakeSupabase.sent['rpc/close_shift_absence'], {'p_shift': 't1', 'p_outcome': 'fault', 'p_note': 'No contestó'});
      expect(find.text(said), findsOneWidget);
      expect(reloads, 1);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('si no había nada que cerrar, lo dice el servidor y no se culpa a la conexión', (t) async {
      const why = 'No se cerró nada. Juan recibió Garita a las 5:58 PM.';
      FakeSupabase.failures['rpc/close_shift_absence'] = const {'code': '22023', 'message': why};
      await openShift(t, shift());
      await tap(t, 'Cerrar ausencia (justificada o falta)');
      await tap(t, 'Justificada');
      await t.enterText(inDialog(find.byType(TextField)), 'Sí llegó');
      await tap(t, 'Cerrar ausencia');
      expect(find.text(why), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C56 si ya estaba decidida, dice en qué caso y no "Ausencia cerrada"', (t) async {
      const why = 'No se cerró nada: esta ausencia ya se decidió en el caso #41: falta de Juan.';
      FakeSupabase.failures['rpc/close_shift_absence'] = const {'code': '22023', 'message': why};
      await openShift(t, shift());
      await tap(t, 'Cerrar ausencia (justificada o falta)');
      await tap(t, 'Justificada');
      await t.enterText(inDialog(find.byType(TextField)), 'Sí llegó');
      await tap(t, 'Cerrar ausencia');
      expect(find.text(why), findsOneWidget);
      expect(find.textContaining('Ausencia cerrada'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C83 si no puede ver a quien lo tenía antes, no le pone la ausencia al nuevo', (t) async {
      await openShift(t, shift(assignedAt: DateTime(2026, 12, 26, 18, 30)));
      expect(find.textContaining('Antes era de otro guarda.'), findsOneWidget);
      await tap(t, 'Cerrar ausencia (justificada o falta)');
      expect(find.text('Ausencia de quien lo tenía antes'), findsOneWidget);
      expect(find.text('Ausencia de Juan'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('turno que le dieron a otro ya empezado: dice a qué hora y de quién era, y la ausencia es del primero', (t) async {
      await openShift(t, shift(assignedAt: DateTime(2026, 12, 26, 18, 30), from: 'Pedro', absenceOf: 'Pedro'));
      expect(find.textContaining('Antes era de Pedro.'), findsOneWidget);
      await tap(t, 'Cerrar ausencia (justificada o falta)');
      expect(find.text('Ausencia de Pedro'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });
  });

  group('El teléfono de quien tiene la falta', () {
    Map<String, Object?> fault(String id, String type) => {
          'alert_id': id, 'case_no': 7, 'fault_type': type, 'title': 'Puesto sin guarda', 'site': 'Casa', 'status': 'active', 'note': 'Nota de $id',
          'recorded_role': 'admin', 'recorded_by': 'Josselyn', 'recorded_at': DateTime.now().toUtc().toIso8601String(), 'replies': <Object?>[],
        };
    const notice = {'kind': 'falta', 'alert_id': 'a2', 'site_id': 's1'};

    Future<void> home(WidgetTester t) async {
      final ctx = {
        'server_time': DateTime.now().toUtc().toIso8601String(),
        'company': {'id': 'c1', 'name': 'Empresa'},
        'sites': [
          {'site_id': 's1', 'name': 'Casa', 'lat': 14.6, 'lng': -90.5, 'radius_m': 50, 'my_post_id': 'p1', 'posts': [{'id': 'p1', 'name': 'Garita'}]},
        ],
        'shifts': <Object?>[],
      };
      FakeSupabase.answers['rpc/guard_context'] = ctx;
      FakeSupabase.answers['rpc/post_checklist'] = <Object?>[];
      FakeSupabase.answers['rpc/guard_alert_threads'] = <Object?>[]; // el caso no es de una conversación suya
      final store = await GuardStore.open(person(AppRole.guard).id);
      await store.setContext(ctx);
      await show(t, GuardHome(profile: person(AppRole.guard)), size: const Size(400, 3000));
      if (find.text('Entendido').evaluate().isNotEmpty) await tap(t, 'Entendido');
      await settle(t);
    }

    testWidgets('C48 toca el aviso con la app abierta: se abre esa falta, primera en la lista', (t) async {
      FakeSupabase.answers['rpc/guard_faults'] = [fault('a1', 'late'), fault('a2', 'not_received')];
      await home(t);
      NoticeRouter.instance.open(notice);
      await settle(t);
      expect(find.byType(GuardFaultsPage), findsOneWidget);
      expect(find.text('Ese caso ya no está disponible'), findsNothing);
      expect(find.textContaining('No recibió el puesto'), findsOneWidget);
      expect(t.getTopLeft(find.text('"Nota de a2"')).dy, lessThan(t.getTopLeft(find.text('"Nota de a1"')).dy));
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C48 toca el aviso con la app cerrada: se abre al terminar de cargar', (t) async {
      FakeSupabase.answers['rpc/guard_faults'] = [fault('a2', 'absent')];
      NoticeRouter.instance.pending.value = notice;
      await home(t);
      expect(find.byType(GuardFaultsPage), findsOneWidget);
      expect(find.text('"Nota de a2"'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    testWidgets('C48 no carga: lo dice y deja reintentar; nunca dice que no existe', (t) async {
      FakeSupabase.failures['rpc/guard_faults'] = const {'code': '57014', 'message': 'x'};
      await home(t);
      NoticeRouter.instance.open(notice);
      await settle(t);
      expect(find.text('No se pudo abrir su falta. Revise la señal y toque Reintentar. Sigue guardada en Mis faltas.'), findsOneWidget);
      expect(find.text('No tiene faltas registradas.'), findsNothing);
      FakeSupabase.failures.clear();
      FakeSupabase.answers['rpc/guard_faults'] = [fault('a2', 'absent')];
      await tap(t, 'Reintentar');
      expect(find.textContaining('No se pudo abrir su falta'), findsNothing);
      expect(find.text('"Nota de a2"'), findsOneWidget);
      await FakeSupabase.closeScreen(t);
    });

    test('C49 el aviso no lleva un tipo que el APK viejo trate como caso, y su texto dice dónde responder', () {
      expect(NoticeRouter.isFault(notice), isTrue);
      // Lo que el APK de antes sabe abrir (estas reglas no cambiaron): con ninguna, abre la app en Inicio.
      for (final old in [NoticeRouter.isCase, NoticeRouter.isRelief, NoticeRouter.isPhoto, NoticeRouter.isReturnQuestion, NoticeRouter.isPanicVoy, NoticeRouter.isPhoneRequest]) {
        expect(old(notice), isFalse);
      }
      final sql = File('supabase/migrations/20261227213700_de_quien_es_la_falta_2_funciones.sql').readAsStringSync();
      final push = sql.substring(sql.indexOf('function private.fault_push('));
      expect(push.substring(0, push.indexOf(r'$$;')), contains("'falta'"));
      final calls = [for (final m in RegExp(r'perform private\.fault_push\([^;]+;').allMatches(sql)) m.group(0)!];
      expect(calls.length, greaterThanOrEqualTo(4));
      for (final c in calls) {
        expect(c, contains('Mis faltas, en Inicio'), reason: c);
      }
    });
  });

  // Falla 62: "El guarda que entregó ya se fue" salía también cuando nadie había recibido el puesto desde que abrió.
  for (final (scene, due) in [
    ('no hay a quién esperar', <Object?>[]),
    ('Juan debía llegar', <Object?>[
      {'user_id': juan, 'name': 'Juan', 'phone': '5555', 'starts_at': '2026-12-27T00:00:00Z', 'state': 'ausente'},
    ]),
  ]) {
    testWidgets('C84 $scene: el tablero dice que el puesto sigue sin guarda y qué hacer, sin afirmar que alguien entregó', (t) async {
      FakeSupabase.answers['rpc/alert_contacts'] = {'due': due, 'supervisors': <Object?>[]};
      await show(t, const Scaffold(body: SingleChildScrollView(child: ReliefContacts(alertId: 'a1', title: 'Puesto sin guarda', site: 'Casa'))), size: const Size(360, 900));
      expect(find.text('El puesto sigue sin guarda. Llame a quien debía llegar; si no contesta, cubra el turno o mande a alguien.'), findsOneWidget);
      expect(find.text('Juan'), due.isEmpty ? findsNothing : findsOneWidget);
      expect(find.text('No hay un guarda programado que deba llegar ahora. Cubra el turno o mande a alguien.'), due.isEmpty ? findsOneWidget : findsNothing);
      // También lo lee el supervisor: no se le pide que se llame a sí mismo.
      expect(find.textContaining('al supervisor'), findsNothing);
      expect(find.textContaining('entregó'), findsNothing);
      await FakeSupabase.closeScreen(t);
    });
  }

  /// Quien lee el guarda de una alerta en la app, y para qué. `guard_id` es la persona con quien se conversa: para una falta se
  /// usa `fault_guard_id` o lo que contesta `case_fault_person`. Un archivo nuevo se agrega aquí con su destino.
  const readers = {
    'lib/screens/admin/admin_data.dart': 'conversación: el nombre en la bandeja',
    'lib/screens/admin/alert_views.dart': 'conversación: el nombre y la llamada en la ficha',
    'lib/screens/sites/alert_chat.dart': 'conversación: a quién se le escribe y dónde está',
    'lib/screens/sites/case_panel.dart': 'conversación: quién reportó; la falta sale de fault_guard_id',
    'lib/screens/sites/site_alerts_card.dart': 'conversación: el título y "El guarda respondió"',
  };

  test('C62 todo archivo que lee el guard_id de un caso está en la lista con su destino', () {
    final found = {
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart')))
        if (_readsCaseGuard(f.readAsStringSync())) f.path,
    };
    expect(found, readers.keys.toSet());
  });

  test('C62 la búsqueda sí ve a un lector nuevo', () {
    expect(_readsCaseGuard("await supabase.from('alerts').select('id, guard_id')"), isTrue);
    expect(_readsCaseGuard("await supabase.rpc('case_files'); final g = r['guard_id'];"), isTrue);
    expect(_readsCaseGuard('String who(AAlert a) => a.guardId!;'), isTrue);
    expect(_readsCaseGuard("await supabase.rpc('case_files'); final g = r['fault_guard_id'];"), isFalse);
  });
}

/// Pide alertas (la tabla o las funciones que las devuelven) y nombra su `guard_id`, o usa el `guardId` de una alerta ya leída.
bool _readsCaseGuard(String code) {
  final asks = RegExp(r"from\('alerts'\)|'case_files'|'guard_alert_threads'").hasMatch(code);
  return asks && RegExp(r'(?<!\w)guard_id(?!\w)').hasMatch(code) || RegExp(r'\bAAlert\b').hasMatch(code) && RegExp(r'\bguardId\b').hasMatch(code);
}
