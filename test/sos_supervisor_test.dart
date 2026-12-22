import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/panic/panic_lane.dart';
import 'package:saas_dag_app/panic/panic_outbox.dart';
import 'package:saas_dag_app/place.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

/// El supervisor también anda en la calle: su barra de abajo lleva el mismo SOS que la del guarda (PR 4).
/// Es una prueba del armado: la pantalla del supervisor necesita la base y no se monta aquí.
void main() {
  test('la barra del supervisor y la del guarda usan el mismo botón SOS', () {
    final sup = File('lib/screens/supervisor/supervisor_home.dart').readAsStringSync();
    final guard = File('lib/screens/guard/guard_nav.dart').readAsStringSync();
    expect(sup, contains('SosNavItem(role: AppRole.supervisor)'));
    expect(guard, contains('SosNavItem(role: AppRole.guard)'));
  });

  final t0 = DateTime(2026, 12, 21, 14);
  String all(PanicProgress p) => '${p.title} ${p.detail}';

  group('El SOS del supervisor dice solo lo que pasó', () {
    test('en la web no promete mensaje de texto: manda a llamar y a no cerrar la página', () {
      final p = PanicProgress.start(t0, onlyWhileOpen: true, canSms: false);
      expect(all(p), contains('no hay mensaje de texto'));
      expect(all(p), contains('llame ahora'));
      expect(all(p), contains('No cierre la página'));
    });

    test('recibido: no afirma que ya suena a "los demás supervisores"', () {
      final p = PanicProgress.start(t0, onlyWhileOpen: true).copyWith(receivedAt: t0);
      expect(p.title, 'PÁNICO RECIBIDO');
      expect(all(p), isNot(contains('supervisores')));
      expect(all(p), isNot(contains('suena')));
    });

    test('"fue un error" solo dice que salió si salió', () {
      final p = PanicProgress.start(t0);
      expect(p.cancelledText, isNot(contains('ya había salido')));
      expect(p.copyWith(receivedAt: t0).cancelledText, contains('ya había salido'));
      expect(p.copyWith(refused: true).cancelledText, contains('no salió'));
    });
  });

  group('La cola del supervisor cuenta el resultado real', () {
    late List<String> smsTo;
    var smsResult = 2;

    setUp(() {
      smsTo = [];
      smsResult = 2;
      SharedPreferences.setMockInitialValues({
        'flutter.panic_sms:s': jsonEncode([
          {'phone': '50200000001'},
          {'phone': '50200000002'},
        ]),
      });
      PanicOutbox.smsAfter = const Duration(milliseconds: 150);
      PanicOutbox.smsSender = (n, _) async {
        smsTo.addAll(n);
        return smsResult;
      };
    });

    var n = 0;
    Future<(ValueNotifier<PanicProgress>, String)> fire(Object? error) async {
      final id = 'p${n++}';
      PanicOutbox.trigger = (_) async {
        if (error != null) throw error;
      };
      final progress = ValueNotifier(PanicProgress.start(DateTime.now(), onlyWhileOpen: true));
      await PanicOutbox.send(
          id: id, siteId: 's', siteName: 'Casa', senderName: 'Sahir', senderPhone: null, pos: const Place(lat: 1, lng: 1), progress: progress);
      return (progress, id);
    }

    Future<List> queue() async => jsonDecode((await SharedPreferences.getInstance()).getString('panic_out_v1') ?? '[]') as List;
    Future<void> smsTime() => Future<void>.delayed(const Duration(milliseconds: 350));

    test('rechazado para siempre: lo dice, sale de la cola y no manda SMS', () async {
      final (p, _) = await fire(const PostgrestException(message: 'La cuenta estaba desactivada.', code: '22023'));
      await smsTime();
      expect(p.value.title, 'NO SE PUDO ENVIAR');
      expect(p.value.detail, isNot(contains('intentando')));
      expect(await queue(), isEmpty);
      expect(smsTo, isEmpty);
    });

    test('error pasajero del servidor: sigue en la cola y el SMS sale; dice a cuántos solo cuando Android confirma', () async {
      final (p, _) = await fire(const PostgrestException(message: 'cuota', code: '402'));
      expect(p.value.title, 'ENVIANDO PÁNICO…');
      expect(await queue(), hasLength(1));
      await smsTime();
      expect(smsTo, hasLength(2));
      expect(p.value.title, 'MENSAJE ENVIADO');
      expect(p.value.detail, contains('2 personas'));
      expect(p.value.detail, contains('No cierre la app'));
    });

    test('sin permiso de mensajes: no dice que salió', () async {
      smsResult = -1;
      final (p, _) = await fire(TimeoutException('sin señal'));
      await smsTime();
      expect(p.value.smsAt, isNull);
      expect(p.value.detail, contains('no tiene permiso para mandar mensajes'));
    });

    test('"fue un error" sin señal: el pánico sigue en la cola pero el SMS no sale', () async {
      final (_, id) = await fire(TimeoutException('sin señal'));
      await PanicOutbox.cancel(id);
      await smsTime();
      expect(smsTo, isEmpty);
      expect((await queue()).single['cancel'], isTrue);
    });
  });
}
