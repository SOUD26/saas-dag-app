import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:saas_dag_app/auth/session_guard.dart';
import 'package:saas_dag_app/models/profile.dart';
import 'package:saas_dag_app/panic/panic_ticket.dart';
import 'package:saas_dag_app/screens/guard/guard_store.dart';
import 'package:saas_dag_app/screens/login_screen.dart';
import 'package:saas_dag_app/supabase.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';
import 'support/load_fail.dart' show settle, show;
import 'support/notebook.dart';

// Cambio de clave: la app solo cierra la sesión si el servidor dice que ya no existe, nunca por falta de señal ni por una falla suya.
void main() {
  final json = FakeSupabase.json;

  test('sesión borrada en el servidor = sesión revocada', () {
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '403', code: 'session_not_found')), isTrue);
    expect(SessionGuard.isRevokedError(const AuthException('x', code: 'refresh_token_not_found')), isTrue);
    expect(SessionGuard.isRevokedError(const AuthException('x', code: 'user_not_found')), isTrue);
  });

  test('sin señal o servidor caído NO cierra la sesión', () {
    expect(SessionGuard.isRevokedError(AuthRetryableFetchException(message: 'sin red')), isFalse);
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '500')), isFalse);
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '401')), isFalse, reason: 'sin código no prueba nada');
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '409', code: 'conflict')), isFalse);
    expect(SessionGuard.isRevokedError(Exception('SocketException')), isFalse);
    expect(SessionGuard.isRevokedError(AuthSessionMissingException()), isFalse);
  });

  test('boleto vencido (bad_jwt) NO cierra la sesión: se renueva', () {
    // Caso real 18/12: app quieta 70 min, al abrir /user respondió 403 bad_jwt "token is expired" y la app sacó al guarda.
    expect(SessionGuard.isRevokedError(const AuthException('token is expired', statusCode: '403', code: 'bad_jwt')), isFalse);
    expect(SessionGuard.isRevokedError(const AuthException('x', statusCode: '403', code: 'otro_motivo')), isFalse);
  });

  group('Con la librería real', () {
    const uid = FakeSupabase.uid;
    TestWidgetsFlutterBinding.ensureInitialized()
        .defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('saasdag/alarm'), (_) async => null);

    setUpAll(() async {
    await FakeSupabase.start(timed: true);
    await freshNotebook();
  });

    /// [user] contesta "¿sigue viva mi sesión?" y [renew] la renovación; null = bien.
    http.Response? Function()? user, renew;
    var asked = 0;
    final posted = <Map<String, dynamic>>[];
    final network = PanicTicket.post;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'panic_ticket_v1': jsonEncode({'uid': uid, 'token': 'llave'})});
      await SessionGuard.entered();
      user = renew = null;
      asked = 0;
      posted.clear();
      PanicTicket.post = (_, __, body) async {
        posted.add(jsonDecode(body) as Map<String, dynamic>);
        return http.Response('"ok"', 200);
      };
      FakeSupabase.auth = (r) {
        if (FakeSupabase.renews(r)) return renew?.call();
        if (r.url.path != '/auth/v1/user') return null;
        asked++;
        return user?.call() ?? json(200, FakeSupabase.session()['user']);
      };
    });
    tearDown(() {
      FakeSupabase.auth = null;
      PanicTicket.post = network;
    });

    Future<void> onDuty() async => (await GuardStore.open(uid)).setDuty('p1', since: DateTime(2026, 12, 27));

    test('C9: 401 sin código y la renovación sale bien: no se cierra', () async {
      await FakeSupabase.signIn();
      user = () => json(401, {'message': 'x'});
      await SessionGuard.verify(role: AppRole.guard);
      expect(asked, 2, reason: 'renovó y preguntó una vez más, sin insistir');
      expect(supabase.auth.currentSession, isNotNull);
      expect(SessionGuard.ended.value, isNull);
    });

    test('C9: 401 sin código y la renovación dice session_not_found: se cierra', () async {
      await FakeSupabase.signIn();
      await onDuty();
      user = () => json(401, {'message': 'x'});
      renew = () => json(400, {'error_code': 'session_not_found', 'msg': 'x'});
      await SessionGuard.verify(role: AppRole.guard);
      expect(supabase.auth.currentSession, isNull);
      final e = SessionGuard.ended.value!;
      expect((e.uid, e.role, e.duty, e.elsewhere), (uid, AppRole.guard, true, false));
      // Queda guardado: al abrir otra vez la app, sigue.
      SessionGuard.ended.value = null;
      await SessionGuard.restore();
      expect((SessionGuard.ended.value!.uid, SessionGuard.ended.value!.duty), (uid, true));
    });

    testWidgets('C26: "¿sigue viva?" se cuelga: a los 25 s deja de esperar, no cierra y la siguiente sí pregunta', (t) async {
      await t.runAsync(FakeSupabase.signIn);
      final base = FakeSupabase.auth!;
      FakeSupabase.auth = (r) {
        if (r.url.path != '/auth/v1/user') return base(r);
        asked++;
        return Completer<http.Response?>().future;
      };
      var done = false;
      unawaited(SessionGuard.verify(role: AppRole.supervisor).then((_) => done = true));
      await t.pump(const Duration(seconds: 24));
      expect(done, isFalse);
      await t.pump(const Duration(seconds: 2));
      expect(done, isTrue);
      expect(supabase.auth.currentSession, isNotNull);
      expect(SessionGuard.ended.value, isNull);
      FakeSupabase.auth = base;
      await SessionGuard.verify(role: AppRole.supervisor);
      expect(asked, 2);
    });

    for (final libraryFirst in [true, false]) {
      testWidgets('C27: el cierre llega dos veces, ${libraryFirst ? 'primero la librería' : 'primero SessionGuard'}: queda quién era y el pánico sale',
          (t) async {
        late GuardStore store;
        await t.runAsync(() async {
          await FakeSupabase.signIn();
          await onDuty();
          store = await GuardStore.open(uid);
          await store.enqueuePanic(GuardOp(id: 'sos', kind: 'panic', label: 'Pánico', at: DateTime.now(), params: {'p_id': 'sos', 'p_site_id': 's1'}));
          // Lo que hace la puerta de la app con el aviso de la librería, que no siempre sabe el rol.
          final byLibrary = supabase.auth.onAuthStateChange.listen((d) {
            if (d.signOutReason == SignOutReason.sessionExpired) unawaited(SessionGuard.closed(uid: uid, role: AppRole.guard));
          }, onError: (_) {});
          if (libraryFirst) {
            renew = () => json(400, {'error_code': 'refresh_token_not_found', 'msg': 'x'}); // la renovación cierra la librería
            user = () => json(403, {'error_code': 'bad_jwt', 'msg': 'x'});
          } else {
            user = () => json(403, {'error_code': 'session_not_found', 'msg': 'x'});
          }
          await SessionGuard.verify(role: AppRole.guard);
          // El segundo aviso, con menos datos, no pisa el primero.
          await SessionGuard.closed(uid: 'otro', role: null);
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await byLibrary.cancel();
        });
        expect(supabase.auth.currentSession, isNull);
        expect((SessionGuard.ended.value!.uid, SessionGuard.ended.value!.role, SessionGuard.ended.value!.duty), (uid, AppRole.guard, true));

        await show(t, const LoginScreen(), size: const Size(420, 2400));
        await settle(t);
        expect(posted.map((p) => p['p_id']), ['sos']);
        expect(store.panics, isEmpty);
        await FakeSupabase.closeScreen(t);
      });
    }
  });
}
