import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../alerts/alert_live.dart';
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
import '../screens/login_screen.dart';
import '../screens/monitor/monitor_home.dart';
import '../screens/no_access_screen.dart';
import '../screens/role_screen.dart';
import '../screens/super/super_home.dart';
import '../screens/supervisor/supervisor_home.dart';
import '../supabase.dart';
import '../modules.dart';
import '../theme.dart';
import '../update/update_gate.dart';

/// Decide qué pantalla se ve: login, "sin acceso" o la pantalla del rol.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  late final StreamSubscription<AuthState> _sub;
  String? _userId = supabase.auth.currentUser?.id;
  Future<Profile?>? _profile;

  @override
  void initState() {
    super.initState();
    _profile = _load();
    // Invitación pendiente: si entró con Google, la dirección de vuelta puede perder el código.
    SharedPreferences.getInstance().then((p) {
      final t = p.getString(kPendingInvite);
      if (t != null && _invite == null && mounted) setState(() => _invite = t);
    }).catchError((_) {});
    _sub = supabase.auth.onAuthStateChange.listen((data) {
      final newId = data.session?.user.id;
      if (newId == _userId) return;
      setState(() {
        _userId = newId;
        _profile = _load();
      });
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  Future<Profile?> _load() async {
    final user = supabase.auth.currentUser;
    if (user == null) return null;
    final row = await supabase
        .from('profiles')
        .select('id, role, full_name, active, company_id, companies(name, code), clients(name)')
        .eq('id', user.id)
        .maybeSingle();
    if (row == null) return null;
    final prof = Profile.fromRow(row);
    AlertLive.instance.companyId = prof?.role == AppRole.superAdmin ? null : prof?.companyId;
    AppModules.clear();
    if (prof != null && prof.role != AppRole.superAdmin) await AppModules.load();
    return prof;
  }

  void _retry() => setState(() => _profile = _load());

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
    if (profile.role == AppRole.superAdmin) return SuperHome(profile: profile);
    if (profile.role == AppRole.companyAdmin) return PushGate(child: PanicHost(profile: profile, child: AdminHome(profile: profile)));
    if (profile.role == AppRole.supervisor) return PushGate(needsLocation: true, child: PanicHost(profile: profile, child: SupervisorHome(profile: profile)));
    if (profile.role == AppRole.monitoreo) {
      if (!AppModules.on('monitoreo')) return _noModule('Central de monitoreo');
      return PushGate(child: PanicHost(profile: profile, showButton: false, child: MonitorHome(profile: profile)));
    }
    if (profile.role == AppRole.guard) return PushGate(needsLocation: true, child: GuardHome(profile: profile));
    if (profile.role == AppRole.client) return ClientHome(profile: profile);
    if (profile.role == AppRole.resident) {
      if (!AppModules.on('condominos')) return _noModule('Condominios');
      return ResidentHome(profile: profile);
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
          _profile = _load();
        }),
      );
    }
    if (_userId == null) return const LoginScreen();
    // La garita no tiene perfil: abre directo (también sin señal, con lo guardado).
    if (_isGate) return UpdateGate(key: ValueKey(_userId), child: GateHome(key: ValueKey(_userId)));

    return FutureBuilder<Profile?>(
      future: _profile,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator(color: AppColors.navy)),
          );
        }
        if (snap.hasError) {
          return NoAccessScreen(
            title: 'No pudimos cargar tu cuenta',
            message: 'Revisa tu conexión e intenta de nuevo.',
            onRetry: _retry,
          );
        }
        final profile = snap.data;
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
      },
    );
  }
}
