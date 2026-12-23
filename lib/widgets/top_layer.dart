import 'package:flutter/material.dart';

import 'toast_layer.dart';

/// Capa encima de todas las pantallas (va en `MaterialApp.builder`, por fuera del Navigator).
/// La usa la alarma de pánico: dibujada dentro de la pantalla de inicio, cualquier pantalla
/// abierta encima (un caso, un formulario) la tapaba. Los avisos cortos ([ToastLayer]) también van aquí, debajo de la
/// alarma: dibujados en la pantalla, una ventana abierta los tapaba.
class TopLayer extends StatelessWidget {
  const TopLayer({super.key, required this.child});
  final Widget child;

  static final List<(Object, WidgetBuilder)> _layers = [];
  static final ValueNotifier<int> _changes = ValueNotifier(0);

  /// Si hay varios dueños, se dibuja el último que se anotó.
  static void attach(Object owner, WidgetBuilder builder) => _layers.add((owner, builder));

  static void detach(Object owner) {
    _layers.removeWhere((l) => identical(l.$1, owner));
    // Se llama desde dispose(): redibujar en el mismo cuadro no se permite.
    WidgetsBinding.instance.addPostFrameCallback((_) => changed());
  }

  static void changed() => _changes.value++;

  /// Espacio que la capa ocupa arriba de forma fija (la franja de pánico abierto): las pantallas se bajan ese
  /// tanto para que la franja no tape su barra ni sus botones.
  static final ValueNotifier<double> topInset = ValueNotifier(0);

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder<double>(
          valueListenable: topInset,
          child: child,
          builder: (context, inset, child) => Padding(padding: EdgeInsets.only(top: inset), child: child),
        ),
        const ToastLayer(),
        ValueListenableBuilder<int>(
          valueListenable: _changes,
          builder: (context, _, __) => _layers.isEmpty ? const SizedBox.shrink() : _layers.last.$2(context),
        ),
      ],
    );
  }
}