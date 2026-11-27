import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../supabase.dart';
import '../theme.dart';
import 'firebase_options.dart';

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Puerta obligatoria para guarda, supervisor y administrador en Android: sin los 3 permisos
/// la alarma de pánico puede no sonar, así que no se pasa de aquí hasta tenerlos.
/// Cuando están completos, registra el teléfono para recibir las alertas con la app cerrada.
class PushGate extends StatefulWidget {
  const PushGate({super.key, required this.child});

  final Widget child;

  @override
  State<PushGate> createState() => _PushGateState();
}

class _PushGateState extends State<PushGate> with WidgetsBindingObserver {
  bool? _notif;
  bool? _battery;
  bool? _dnd;
  bool _started = false;
  StreamSubscription<String>? _refreshSub;

  bool get _allOk => _notif == true && _battery == true && _dnd == true;

  @override
  void initState() {
    super.initState();
    if (!_isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshSub?.cancel();
    super.dispose();
  }

  // Al volver de los ajustes del teléfono se revisa de nuevo.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final notif = await Permission.notification.isGranted;
    final battery = await Permission.ignoreBatteryOptimizations.isGranted;
    final dnd = await Permission.accessNotificationPolicy.isGranted;
    if (!mounted) return;
    setState(() {
      _notif = notif;
      _battery = battery;
      _dnd = dnd;
    });
    if (_allOk && !_started) {
      _started = true;
      unawaited(_register());
    }
  }

  Future<void> _ask(Permission p) async {
    final status = await p.request();
    if (status.isPermanentlyDenied) await openAppSettings();
    await _check();
  }

  Future<void> _register() async {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: firebaseAndroidOptions);
      }
      final messaging = FirebaseMessaging.instance;
      final token = await messaging.getToken();
      if (token != null) await _send(token);
      _refreshSub = messaging.onTokenRefresh.listen(_send);
    } catch (e) {
      debugPrint('Push: no se pudo registrar el teléfono: $e');
      _started = false; // se reintenta al volver a la app
    }
  }

  Future<void> _send(String token) async {
    try {
      await supabase.rpc('register_device_token', params: {
        'p_token': token,
        'p_platform': 'android',
      });
    } catch (e) {
      debugPrint('Push: registro del token falló: $e');
      _started = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAndroid) return widget.child;
    if (_notif == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.navy)),
      );
    }
    if (_allOk) return widget.child;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 12),
            const Icon(Icons.notifications_active, size: 56, color: AppColors.danger),
            const SizedBox(height: 12),
            const Text(
              'Preparar este teléfono',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 8),
            const Text(
              'Si alguien presiona el botón de pánico, la alarma debe sonar aunque la app esté cerrada '
              'o el teléfono bloqueado. Para eso hacen falta estos 3 permisos.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 20),
            _Step(
              ok: _notif == true,
              title: '1. Notificaciones',
              body: 'Para que llegue el aviso de pánico.',
              action: 'Permitir',
              onTap: () => _ask(Permission.notification),
            ),
            _Step(
              ok: _battery == true,
              title: '2. Batería sin restricción',
              body: 'Para que el teléfono no duerma la app y siga recibiendo avisos.',
              action: 'Quitar restricción',
              onTap: () => _ask(Permission.ignoreBatteryOptimizations),
            ),
            _Step(
              ok: _dnd == true,
              title: '3. Acceso a "No molestar"',
              body: 'Para que la alarma suene aunque el teléfono esté en silencio. '
                  'Se abre una lista: busca SaaS-DAG y actívalo.',
              action: 'Abrir ajustes',
              onTap: () => _ask(Permission.accessNotificationPolicy),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => supabase.auth.signOut(),
              child: const Text('Cerrar sesión'),
            ),
          ],
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.ok,
    required this.title,
    required this.body,
    required this.action,
    required this.onTap,
  });

  final bool ok;
  final String title;
  final String body;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            Icon(ok ? Icons.check_circle : Icons.error_outline,
                color: ok ? Colors.green : AppColors.danger, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(body, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                ],
              ),
            ),
            if (!ok) ...[
              const SizedBox(width: 8),
              FilledButton(onPressed: onTap, child: Text(action)),
            ],
          ],
        ),
      ),
    );
  }
}
