import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../supabase.dart';
import '../theme.dart';

/// Número de esta versión de la app. Se sube junto con la migración que cambie `app_settings.min_build`.
const appBuildNumber = 1;

/// Avisa cuando la app instalada es más vieja que la mínima que pide el servidor.
/// Regla de Isaac: esto NUNCA bloquea el pánico ni a un guarda de turno. Quien tiene botón de pánico
/// (guarda, supervisor, administración, monitoreo, garita) solo ve una franja; [canBlock] es para
/// cliente y condómino, que no lo tienen. Sin señal se usa el último dato conocido.
class UpdateGate extends StatefulWidget {
  const UpdateGate({super.key, required this.child, this.canBlock = false});
  final Widget child;
  final bool canBlock;

  @override
  State<UpdateGate> createState() => _UpdateGateState();
}

class _UpdateGateState extends State<UpdateGate> with WidgetsBindingObserver {
  static const _key = 'app_min_build';
  bool _outdated = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_check());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_check());
  }

  Future<void> _check() async {
    final p = await SharedPreferences.getInstance();
    var min = p.getInt(_key) ?? 0;
    try {
      min = (await supabase.rpc('app_min_build') as num).toInt();
      await p.setInt(_key, min);
    } catch (_) {
      // Sin señal: queda el último dato.
    }
    if (mounted && (min > appBuildNumber) != _outdated) setState(() => _outdated = !_outdated);
  }

  Future<void> _update() async {
    try {
      if (kIsWeb) {
        await launchUrl(Uri.base, webOnlyWindowName: '_self');
      } else {
        await launchUrl(Uri.parse(AppConfig.apkUrl), mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  String get _how => kIsWeb ? 'Recargar' : 'Descargar';

  @override
  Widget build(BuildContext context) {
    if (_outdated && widget.canBlock) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.system_update_rounded, size: 56, color: AppColors.navy),
                const SizedBox(height: 16),
                const Text('Actualice la app para continuar',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 20),
                FilledButton(onPressed: _update, child: Text(_how)),
              ],
            ),
          ),
        ),
      );
    }
    // La estructura no cambia al aparecer la franja, para no reiniciar la pantalla de abajo.
    return Column(
      children: [
        if (_outdated)
          Material(
            color: AppColors.danger,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text('Hay una versión nueva obligatoria. Actualice en cuanto pueda.',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    ),
                    TextButton(
                      onPressed: _update,
                      child: Text(_how, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: _outdated, child: widget.child)),
      ],
    );
  }
}
