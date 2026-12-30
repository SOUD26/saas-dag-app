import 'package:flutter/material.dart';

import 'panic_screens.dart';

/// Los colores de la tabla, como los pide Flutter.
extension PanicToneColors on PanicTone {
  Color get fill => Color(background);
  Color get letter => Color(ink);
  Color get onWhite => Color(strong);
  Color get onSoft => Color(soft);
}

/// Cómo se acomoda la pantalla del pánico en la app y en la web. Parado, una columna. Acostado no cabe una: a la
/// izquierda quién, dónde y qué pasa; a la derecha los botones. En la pantalla del teléfono lo mismo vive en
/// `PanicAlarmActivity.kt`.
class PanicPage extends StatelessWidget {
  const PanicPage({super.key, required this.tone, required this.told, required this.buttons});
  final PanicTone tone;
  final List<Widget> told, buttons;

  /// Menos de 480 puntos de alto y más ancho que alto.
  static bool wide(BuildContext context) {
    final s = MediaQuery.sizeOf(context);
    return s.height < 480 && s.width > s.height;
  }

  @override
  Widget build(BuildContext context) => wide(context)
      ? Row(children: [Expanded(child: _Part(told, tone, pad: 12)), Expanded(child: _Part(buttons, tone, pad: 12))])
      : _Part([...told, ...buttons], tone, pad: 22);
}

/// Con letra grande no cabe todo: se desplaza, y la barra que lo dice se ve siempre.
class _Part extends StatefulWidget {
  const _Part(this.children, this.tone, {required this.pad});
  final PanicTone tone;
  final List<Widget> children;
  final double pad;

  @override
  State<_Part> createState() => _PartState();
}

class _PartState extends State<_Part> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawScrollbar(
        controller: _scroll,
        thumbVisibility: true,
        thumbColor: widget.tone.letter,
        thickness: 5,
        radius: const Radius.circular(3),
        child: Center(
          child: SingleChildScrollView(
            controller: _scroll,
            padding: EdgeInsets.all(widget.pad),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
            ),
          ),
        ),
      );
}
