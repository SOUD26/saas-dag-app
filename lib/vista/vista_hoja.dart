import 'package:flutter/material.dart';

/// En el teléfono: la escena arriba y la ficha debajo, como una hoja que sube y baja. Tres topes: abajo, a la mitad y arriba.
/// No tapa la escena: le deja su espacio, y ella sabe cuánto habría a la mitad para no volver a encuadrar al subir más.
class HojaQueSube extends StatefulWidget {
  const HojaQueSube({super.key, required this.alto, required this.tope, required this.alTope, required this.mini, required this.escena, required this.fondo, required this.child});
  final double alto;

  /// 0 abajo, 1 a la mitad, 2 arriba.
  final int tope;
  final ValueChanged<int> alTope;

  /// Con el mapa completo y nada abierto, abajo solo queda el asa.
  final bool mini;
  final Widget escena;
  final Color fondo; // el de la escena, detrás de las esquinas
  final Widget child;

  static const asa = 30.0;

  /// Lo que ocupa la ficha a la mitad: la otra mitad es del mapa.
  static const mitad = .5;
  static double altoDe(double alto, int tope, {bool mini = false}) => switch (tope) {
        0 => mini ? asa : 150.0.clamp(asa, alto * mitad),
        1 => (alto * mitad).roundToDouble(),
        _ => (alto - 56).clamp(alto * mitad, alto),
      };

  @override
  State<HojaQueSube> createState() => _HojaQueSubeState();
}

class _HojaQueSubeState extends State<HojaQueSube> {
  double? _dedo; // alto mientras se arrastra

  double _altoDe(int tope) => HojaQueSube.altoDe(widget.alto, tope, mini: widget.mini);

  void _mover(double dy) => setState(() => _dedo = ((_dedo ?? _altoDe(widget.tope)) - dy).clamp(_altoDe(0), _altoDe(2)));

  void _soltar(double velocidad) {
    final h = _dedo;
    if (h == null) return;
    var cerca = 0;
    for (var i = 1; i < 3; i++) {
      if ((_altoDe(i) - h).abs() < (_altoDe(cerca) - h).abs()) cerca = i;
    }
    if (velocidad < -350) cerca = [0, 1, 2].firstWhere((i) => _altoDe(i) > h, orElse: () => 2);
    if (velocidad > 350) cerca = [2, 1, 0].firstWhere((i) => _altoDe(i) < h, orElse: () => 0);
    setState(() => _dedo = null);
    if (cerca != widget.tope) widget.alTope(cerca);
  }

  /// Con la lista en su principio, seguir bajando el dedo baja la hoja.
  bool _alCorrer(ScrollNotification n) {
    if (n is OverscrollNotification && n.dragDetails != null && n.overscroll < 0 && n.metrics.axis == Axis.vertical) {
      _mover(-n.overscroll);
    } else if (n is ScrollUpdateNotification && _dedo != null && n.dragDetails != null) {
      _mover(n.dragDetails!.delta.dy);
    } else if (n is ScrollEndNotification) {
      _soltar(n.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final abajo = widget.tope == 0;
    GestureDetector arrastrable(Widget hijo, {bool toca = false}) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: toca ? () => widget.alTope(abajo ? 1 : 0) : null,
          onVerticalDragUpdate: (d) => _mover(d.delta.dy),
          onVerticalDragEnd: (d) => _soltar(d.primaryVelocity ?? 0),
          onVerticalDragCancel: () => _soltar(0),
          child: hijo,
        );
    final cuerpo = widget.mini && abajo && _dedo == null
        ? const SizedBox.shrink()
        : NotificationListener<ScrollNotification>(onNotification: _alCorrer, child: widget.child);
    return Column(children: [
      Expanded(child: widget.escena),
      Container(
        height: _dedo ?? _altoDe(widget.tope),
        color: widget.fondo,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            boxShadow: [BoxShadow(color: Color(0x22000000), blurRadius: 18, offset: Offset(0, -4))],
          ),
          child: Stack(children: [
            Positioned.fill(
              top: 22,
              // Abajo del todo se arrastra desde cualquier parte: ahí la lista no corre.
              // En los otros topes la lista acepta el dedo aunque quepa entera: con dos sitios también se baja la hoja desde ella.
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context).copyWith(physics: abajo ? const NeverScrollableScrollPhysics() : const AlwaysScrollableScrollPhysics()),
                child: abajo ? arrastrable(cuerpo) : cuerpo,
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: HojaQueSube.asa,
              child: Semantics(
                button: true,
                label: abajo ? 'Subir la ficha' : 'Bajar la ficha',
                child: arrastrable(
                  Align(
                    alignment: Alignment.topCenter,
                    child: Container(
                      width: 44,
                      height: 5,
                      margin: const EdgeInsets.only(top: 9),
                      decoration: BoxDecoration(color: const Color(0xFFAAB2BA), borderRadius: BorderRadius.circular(3)),
                    ),
                  ),
                  toca: true,
                ),
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}

/// En la computadora: la ficha es una tarjeta a la derecha de la escena.
class TarjetaAlLado extends StatelessWidget {
  const TarjetaAlLado({super.key, required this.fondo, required this.child});
  final Color fondo;
  final Widget child;

  static const ancho = 336.0, orilla = 14.0;

  @override
  Widget build(BuildContext context) => Container(
        width: ancho + orilla,
        color: fondo,
        padding: const EdgeInsets.fromLTRB(0, orilla, orilla, orilla),
        child: Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 34, offset: Offset(0, 12))],
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
}
