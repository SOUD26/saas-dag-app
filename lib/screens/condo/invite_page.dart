// Página que abre el enlace de invitación del condómino (?invitacion=CÓDIGO).
// Alta solo por invitación: sin este enlace no se puede crear una cuenta de condómino.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../config.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import 'condo_data.dart';

/// Clave donde se guarda la invitación mientras la persona entra con Google.
const kPendingInvite = 'pending_invite';

class InvitePage extends StatefulWidget {
  const InvitePage({super.key, required this.token, required this.onDone});
  final String token;
  final VoidCallback onDone;

  @override
  State<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<InvitePage> {
  final LoadState _state = LoadState();
  Map<String, dynamic>? _info;
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_email, _pass, _pass2]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await supabase.rpc('member_invite_info', params: {'p_token': widget.token}));
      if (!mounted) return;
      setState(() {
        _info = r;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _redeem({bool useSession = false}) async {
    if (!useSession) {
      final e = _email.text.trim();
      String? problem;
      if (!e.contains('@') || !e.contains('.')) {
        problem = 'Escriba un correo válido.';
      } else if (_pass.text.length < 8) {
        problem = 'La contraseña debe tener al menos 8 caracteres.';
      } else if (_pass.text != _pass2.text) {
        problem = 'Las contraseñas no coinciden.';
      }
      if (problem != null) {
        setState(() => _error = problem);
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await supabase.functions.invoke('resident-invite', body: {
        'token': widget.token,
        if (useSession) 'use_session': true else ...{'email': _email.text.trim(), 'password': _pass.text},
      });
      final data = asMap(res.data);
      if (data['ok'] != true) throw Exception(data['error'] ?? 'No se pudo activar.');
      if (!useSession) {
        await supabase.auth.signInWithPassword(email: _email.text.trim(), password: _pass.text);
      }
      widget.onDone();
    } on FunctionException catch (e) {
      final d = e.details;
      if (mounted) setState(() => _error = d is Map && d['error'] != null ? '${d['error']}' : 'No se pudo activar la cuenta.');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _google() async {
    setState(() => _busy = true);
    try {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString(kPendingInvite, widget.token);
      } catch (_) {}
      await supabase.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: kIsWeb ? '${Uri.base.origin}/?invitacion=${widget.token}' : AppConfig.mobileRedirect,
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo abrir el acceso con Google.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    final status = i?['status'];
    final List<Widget> body;
    if (i == null) {
      body = [
        FirstLoad(load: _state, onRetry: _load),
        if (_state.failed) ...[
          const SizedBox(height: 16),
          FilledButton(onPressed: widget.onDone, child: const Text('Ir a la app')),
        ],
      ];
    } else if (status != 'ok') {
      body = [
        Text(
          switch (status) {
            'used' => 'Este enlace ya se usó.',
            'expired' => 'Este enlace venció.',
            _ => 'Este enlace ya no es válido.',
          },
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(status == 'used'
            ? 'Si ya creó su cuenta, entre con su correo y contraseña.'
            : 'Pida uno nuevo a la administración del condominio o al titular de su casa.'),
        const SizedBox(height: 16),
        FilledButton(onPressed: widget.onDone, child: const Text('Ir a la app')),
      ];
    } else {
      body = [
        Text('Bienvenido, ${i['full_name']}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('${i['site']} · casa ${i['unit']}', style: const TextStyle(fontSize: 17, color: AppColors.muted)),
        const SizedBox(height: 8),
        const Text('Cree su cuenta para anunciar visitas y recibir los avisos del condominio. '
            'Este enlace es personal: sirve una sola vez.'),
        const SizedBox(height: 18),
        if (supabase.auth.currentUser != null) ...[
          Text('Está dentro como ${supabase.auth.currentUser!.email ?? 'otra cuenta'}.', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          FilledButton(onPressed: _busy ? null : () => _redeem(useSession: true), child: const Text('Activar con esta cuenta')),
          TextButton(
            onPressed: _busy ? null : () async {
              await supabase.auth.signOut();
              if (mounted) setState(() {});
            },
            child: const Text('Usar otra cuenta'),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
        ] else ...[
        OutlinedButton.icon(onPressed: _busy ? null : _google, icon: const Icon(Icons.account_circle_rounded), label: const Text('Continuar con Google')),
        const SizedBox(height: 14),
        const Text('o con correo y contraseña', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
        TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Correo')),
        TextField(
          controller: _pass,
          obscureText: _hide,
          decoration: InputDecoration(
            labelText: 'Contraseña (mínimo 8)',
            suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility_outlined : Icons.visibility_off_outlined)),
          ),
        ),
        TextField(controller: _pass2, obscureText: _hide, decoration: const InputDecoration(labelText: 'Repita la contraseña')),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
        const SizedBox(height: 16),
        FilledButton(onPressed: _busy ? null : () => _redeem(), child: Text(_busy ? 'Activando…' : 'Crear mi cuenta')),
        ],
      ];
    }
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                Text(AppConfig.appName, style: const TextStyle(color: AppColors.navy, fontWeight: FontWeight.w900, fontSize: 16)),
                const SizedBox(height: 16),
                ...body,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
