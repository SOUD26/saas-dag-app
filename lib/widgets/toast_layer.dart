import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';

/// Aviso corto que se quita solo ("No se pudo guardar…", "Guardado"). Lo pide `toast()` (admin_ui.dart).
///
/// Se dibuja en [TopLayer], por fuera del Navigator. Antes era un SnackBar, que sale en la pantalla de abajo: con una
/// ventana o una hoja abierta encima quedaba tapado y la persona no sabía por qué no se había guardado (22 dic,
/// fallas-pantalla-pr199-206, punto 7). Aquí no hay ventana que lo tape; solo la alarma de pánico va por encima.
class ToastLayer extends StatefulWidget {
  const ToastLayer({super.key});

  static final ValueNotifier<ToastMessage?> _current = ValueNotifier(null);

  /// Muestra [text]; reemplaza al aviso que hubiera.
  static void show(String text) => _current.value = ToastMessage(text);

  /// Lo que se está mostrando ahora (para pruebas).
  @visibleForTesting
  static String? get showing => _current.value?.text;

  @override
  State<ToastLayer> createState() => _ToastLayerState();
}

class ToastMessage {
  ToastMessage(this.text);
  final String text;

  /// Tiempo en pantalla: 4 s, y más si el texto es largo (unas 15 letras por segundo), hasta 10 s.
  Duration get stay => Duration(seconds: (text.length / 15).ceil().clamp(4, 10));
}

class _ToastLayerState extends State<ToastLayer> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    ToastLayer._current.addListener(_changed);
    _changed();
  }

  @override
  void dispose() {
    ToastLayer._current.removeListener(_changed);
    _timer?.cancel();
    super.dispose();
  }

  void _changed() {
    _timer?.cancel();
    final m = ToastLayer._current.value;
    if (m != null) {
      _timer = Timer(m.stay, () {
        if (identical(ToastLayer._current.value, m)) ToastLayer._current.value = null;
      });
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final m = ToastLayer._current.value;
    final media = MediaQuery.of(context);
    // Encima del teclado, si está abierto, y de la barra de gestos del teléfono.
    final bottom = (media.viewInsets.bottom > 0 ? media.viewInsets.bottom : media.padding.bottom) + 16;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, bottom),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          child: m == null
              ? const SizedBox.shrink()
              : ConstrainedBox(
                  key: ObjectKey(m),
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Semantics(
                    liveRegion: true,
                    container: true,
                    child: Material(
                      color: AppColors.navy,
                      elevation: 6,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        // Tocarlo lo quita: no debe estorbar al botón que quede debajo.
                        onTap: () {
                          if (identical(ToastLayer._current.value, m)) ToastLayer._current.value = null;
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          child: Text(m.text, style: const TextStyle(fontFamily: kFont, color: Colors.white, fontSize: 15)),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
