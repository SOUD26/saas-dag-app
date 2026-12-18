import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../alerts/alert_live.dart';
import '../legal/terms_gate.dart';
import '../models/profile.dart';
import '../panic/panic.dart';
import '../push/push.dart';
import '../screens/admin/admin_home.dart';
import '../screens/condo/client_home.dart';
import '../screens/condo/invite_page.dart';
import '../screens/condo/resident_home.dart';
import '../screens/gate/gate_home.dart';
import '../screens/gate/gate_link_page.dart';
import '../screens/guard/guard_home.dart';
import '../screens/guard/guard_store.dart' show GuardStore;
import '../screens/login_screen.dart';
import '../screens/monitor/monitor_home.dart';
import '../screens/no_access_screen.dart';
import '../screens/role_screen.dart';
import '../screens/super/super_home.dart';
import '../screens/supervisor/supervisor_home.dart';
import '../supabase.dart';
import '../modules.dart';
import '../theme.dart';
import '../widgets/phone.dart';
import '../update/update_gate.dart';
import 'profile_cache.dart';
import 'session_guard.dart';
import '../util/clock.dart';

/// Decide qué pantalla se ve: login, "sin acceso" o la pantalla del rol.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> with WidgetsBindingObserver {
  late final StreamSubscription<AuthState> _sub;
  Timer? _sessionTimer; // pregunta cada minuto si le cambiaron la clave (ver SessionGuard)
  String? _userId = supabase.auth.currentUser?.id;
  Profile? _profile;
  bool _loading = true;
  Object? _error;
  Timer? _again; // se abrió con la ficha guardada: se vuelve a pedir hasta que el servidor conteste

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addObserver(this);
    SessionGuard.instance.revoked.addListener(_onRevoked);
    unawaited(SessionGuard.instance.restore());
    _sessionTimer = Timer.periodic(const Duration(minutes: 1), (_) => _checkSession());
    unawaited(_checkSession());
    // Invitación pendiente: si entró con Google, la dirección de vuelta puede perder el código.
    SharedPreferences.getInstance().then((p) {
      final t = p.getString(kPendingInvite);
      if (t != null && _invite == null && mounted) setState(() => _invite = t);
    }).catchError((_) {});
    _sub = supabase.auth.onAuthStateChange.listen((data) {
      final newId = data.session?.user.id;
      if (newId == _userId) return;
      final old = _userId;
      if (newId == null && old != null) {
        unawaited(ProfileCache.remove(old));
        unawaited(SessionGuard.instance.clear(old));
      }
      // Entró con su clave: el número de sesión del servidor es el de ESTA sesión.
      if (newId != null) unawaited(SessionGuard.instance.adopt());
      _userId = newId;
      _load();
    });
  }

  void _onRevoked() {
    if (mounted) setState(() {});
  }

  /// La garita no tiene clave de persona: no se revisa. Sin sesión tampoco.
  Future<void> _checkSession() async {
    if (_userId == null || _isGate) return;
    await SessionGuard.instance.check();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_checkSession());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    SessionGuard.instance.revoked.removeListener(_onRevoked);
    _sessionTimer?.cancel();
    _again?.cancel();
    _sub.cancel();
    super.dispose();
  }

  /// Primero lo guardado en el teléfono (abre al instante, haya o no señal); el servidor confirma después.
  Future<void> _load() async {
    _again?.cancel();
    final userId = supabase.auth.currentUser?.id;
    AppModules.clear();
    setState(() {
      _loading = true;
      _error = null;
      _profile = null;
    });
    if (userId == null) return;
    final saved = await ProfileCache.read(userId);
    if (!mounted || userId != _userId) return;
    if (saved != null) {
      Clock.setFromDb(saved.timeFormat);
      AlertLive.instance.companyId = saved.role == AppRole.superAdmin ? null : saved.companyId;
      if (saved.role != AppRole.superAdmin) await AppModules.loadSaved();
      if (!mounted || userId != _userId) return;
      setState(() {
        _profile = saved;
        _loading = false;
      });
    }
    await _fetch(userId);
  }

  /// Suma a la ficha el formato de hora de la empresa. Va aparte a propósito: si no se puede leer
  /// (sin señal o base sin actualizar) se queda con el que ya estaba guardado y la entrada nunca falla por esto.
  Future<Map<String, dynamic>> _withTimeFormat(String userId, Map<String, dynamic> row) async {
    final out = Map<String, dynamic>.from(row);
    final co = out['companies'];
    if (co is! Map || out['company_id'] == null) return out;
    String? fmt;
    try {
      final c = await supabase.from('companies').select('time_format').eq('id', out['company_id'] as String).maybeSingle();
      fmt = c?['time_format'] as String?;
    } catch (_) {
      fmt = (await ProfileCache.read(userId))?.timeFormat;
    }
    out['companies'] = {...Map<String, dynamic>.from(co), 'time_format': fmt};
    return out;
  }

  Future<void> _fetch(String userId) async {
    try {
      final fetched = await supabase
          .from('profiles')
          .select('id, role, full_name, active, company_id, companies(name, code), clients(name)')
          .eq('id', userId)
          .maybeSingle();
      final row = fetched == null ? null : await _withTimeFormat(userId, fetched);
      final prof = row == null ? null : Profile.fromRow(row);
      if (prof != null && prof.active) {
        await ProfileCache.save(userId, row!);
      } else {
        await ProfileCache.remove(userId);
      }
      if (!mounted || userId != _userId) return;
      Clock.setFromDb(prof?.timeFormat);
      AlertLive.instance.companyId = prof?.role == AppRole.superAdmin ? null : prof?.companyId;
      if (prof != null && prof.role != AppRole.superAdmin) {
        await AppModules.load();
        unawaited(PhoneRules.loadMine());
      }
      if (!mounted || userId != _userId) return;
      setState(() {
        _profile = prof;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || userId != _userId) return;
      if (_profile != null) {
        _again = Timer(const Duration(seconds: 30), () => _fetch(userId));
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Widget _noModule(String name) => NoAccessScreen(
        title: 'Módulo no activo',
        message: 'Su empresa no tiene activo el módulo «$name». Pídalo a su proveedor.',
      );

  /// Código de garita en la dirección (?garita=ABCD2345): lo pone el QR del administrador.
  String? _gateCode = Uri.base.queryParameters['garita'];

  bool get _isGate => supabase.auth.currentUser?.appMetadata['kind'] == 'gate';

  /// Enlace de invitación de un condómino (?invitacion=CÓDIGO).
  String? _invite = Uri.base.queryParameters['invitacion'];

  Widget _home(Profile profile) {
    // Términos de uso: todos menos el súper admin los aceptan en su primer ingreso (cada rol su texto).
    Widget terms(Widget child, {Future<bool> Function()? deferWhile, bool showPanic = false}) =>
        TermsGate(role: profile.role, deferWhile: deferWhile, showPanic: showPanic, child: child);
    if (profile.role == AppRole.superAdmin) return SuperHome(profile: profile);
    if (profile.role == AppRole.companyAdmin) return PushGate(child: PanicHost(profile: profile, child: terms(AdminHome(profile: profile))));
    if (profile.role == AppRole.supervisor) return PushGate(needsLocation: true, child: PanicHost(profile: profile, child: terms(SupervisorHome(profile: profile))));
    if (profile.role == AppRole.monitoreo) {
      if (!AppModules.on('monitoreo')) return _noModule('Central de monitoreo');
      return PushGate(child: PanicHost(profile: profile, showButton: false, child: terms(MonitorHome(profile: profile))));
    }
    if (profile.role == AppRole.guard) {
      // Un guarda ya en turno no se interrumpe: los términos se piden al abrir la app sin turno.
      return PushGate(
        needsLocation: true,
        child: terms(
          GuardHome(profile: profile),
          showPanic: true,
          deferWhile: () async => (await GuardStore.open(profile.id)).dutyPostId != null,
        ),
      );
    }
    if (profile.role == AppRole.client) return terms(ClientHome(profile: profile));
    if (profile.role == AppRole.resident) {
      if (!AppModules.on('condominos')) return _noModule('Condominios');
      return terms(ResidentHome(profile: profile));
    }
    return RoleScreen(profile: profile);
  }

  @override
  Widget build(BuildContext context) {
    final code = _gateCode;
    if (code != null && !_isGate) {
      return GateLinkPage(code: code, onCancel: () => setState(() => _gateCode = null));
    }
    final invite = _invite;
    if (invite != null && !_isGate) {
      return InvitePage(
        token: invite,
        onDone: () => setState(() {
          SharedPreferences.getInstance().then((p) => p.remove(kPendingInvite)).catchError((_) => false);
          _invite = null;
          _userId = supabase.auth.currentUser?.id;
          _load();
        }),
      );
    }
    if (_userId == null) return const LoginScreen();
    // Le cambiaron la clave: se pide entrar de nuevo. El turno NO se cierra (es del servidor) y las llamadas
    // de emergencia quedan a un toque.
    if (SessionGuard.instance.revoked.value && !_isGate) {
      return const NoAccessScreen(
        title: 'Su clave cambió',
        message: 'Por seguridad, entre de nuevo con su clave nueva. Su turno no se cierra.',
        emergency: true,
        signOutLabel: 'Entrar de nuevo',
      );
    }
    // La garita no tiene perfil: abre directo (también sin señal, con lo guardado).
    if (_isGate) return UpdateGate(key: ValueKey(_userId), child: GateHome(key: ValueKey(_userId)));

    if (_loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.navy)),
      );
    }
    if (_error != null) {
      return NoAccessScreen(
        title: 'No pudimos cargar tu cuenta',
        message: 'Revisa tu conexión e intenta de nuevo.',
        onRetry: _load,
        emergency: true,
        // Sin señal no se ofrece cerrar la sesión: después no podría volver a entrar.
        canSignOut: _error is PostgrestException,
      );
    }
    final profile = _profile;
    if (profile == null) {
      return const NoAccessScreen(
        title: 'Tu cuenta aún no tiene acceso',
        message:
            'Ingresaste correctamente, pero tu correo no está dado de alta. '
            'Pide a tu administrador que te cree el usuario.',
      );
    }
    if (!profile.active) {
      return const NoAccessScreen(
        title: 'Cuenta desactivada',
        message: 'Tu acceso fue desactivado. Habla con tu administrador.',
      );
    }
    // Cliente y condómino no tienen botón de pánico: a ellos sí se les puede exigir actualizar ya.
    return UpdateGate(
      key: ValueKey(profile.id),
      canBlock: profile.role == AppRole.client || profile.role == AppRole.resident,
      child: _home(profile),
    );
  }
}
