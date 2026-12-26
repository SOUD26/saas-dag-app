import 'package:flutter/material.dart';

import 'load_state.dart';

/// Ventana emergente de la app (Isaac, 2026-12-11: en la web la hoja quedaba pegada abajo y la cortaba
/// el borde de la pantalla). En pantalla ancha sale centrada; en el teléfono, desde abajo. En ambos
/// casos: alto máximo con su propio desplazamiento y una X de cerrar siempre visible.
/// La ventana se abre fuera de la pantalla: se lleva consigo si lo que la pantalla muestra es bueno ([LoadScope]).
Future<T?> showAppSheet<T>(BuildContext context, {required WidgetBuilder builder}) {
  final wide = MediaQuery.of(context).size.width >= 700;
  final good = LoadScope.of(context);
  Widget frame(BuildContext ctx) {
    final maxH = MediaQuery.of(ctx).size.height * 0.85;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: 640, maxHeight: maxH),
      child: Stack(children: [
        SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: Padding(padding: const EdgeInsets.only(top: 4, right: 36), child: LoadScope(good: good, child: Builder(builder: builder))),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(ctx).pop(),
          ),
        ),
      ]),
    );
  }

  if (wide) {
    return showDialog<T>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.all(24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: frame(ctx),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    builder: (ctx) => SafeArea(child: frame(ctx)),
  );
}
