import 'package:flutter/material.dart';

import '../panic/emergency_calls.dart';
import '../theme.dart';
import '../widgets/brand.dart';
import '../widgets/sign_out.dart';

class NoAccessScreen extends StatelessWidget {
  const NoAccessScreen({
    super.key,
    required this.title,
    required this.message,
    this.onRetry,
    this.emergency = false,
    this.canSignOut = true,
  });

  final String title;
  final String message;
  final VoidCallback? onRetry;
  final bool emergency; // la app no pudo abrir: las llamadas de emergencia quedan a un toque
  final bool canSignOut;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LogoMark(size: 56),
                const SizedBox(height: 24),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.muted, height: 1.4),
                ),
                const SizedBox(height: 28),
                if (onRetry != null) ...[
                  FilledButton(onPressed: onRetry, child: const Text('Reintentar')),
                  const SizedBox(height: 12),
                ],
                if (canSignOut)
                  OutlinedButton(
                    onPressed: () => confirmSignOut(context),
                    child: const Text('Cerrar sesión'),
                  ),
                if (emergency) ...[
                  const SizedBox(height: 24),
                  const Text('Si es una emergencia, llame:',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  for (final n in nationalEmergency) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                          backgroundColor: AppColors.danger, minimumSize: const Size.fromHeight(56)),
                      onPressed: () => callNumber(n.phone),
                      icon: Icon(n.icon),
                      label: Text('${n.label} · ${n.phone}'),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
