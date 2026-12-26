import 'package:flutter/material.dart';

import '../supabase.dart';

const kSignOutBody = 'Para volver a entrar necesitará internet, su usuario y su contraseña.';

/// Cerrar sesión desde un botón se pregunta antes: un toque suelto no saca a nadie. Las pantallas de Condominios
/// (`lib/screens/condo/`) van en su propio PR.
Future<void> confirmSignOut(BuildContext context) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('¿Cerrar sesión?'),
      content: const Text(kSignOutBody),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('Cerrar sesión'),
        ),
      ],
    ),
  );
  if (ok == true) await supabase.auth.signOut();
}
