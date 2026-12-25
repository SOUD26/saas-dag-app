import 'package:flutter/material.dart';

import '../theme.dart';
import 'vista_entrada.dart';
import 'vista_estado.dart';
import 'vista_mapa.dart';
import 'vista_sitios.dart';

/// La vista de prueba completa: franjas siempre arriba, y debajo la puerta o el tablero. Nada se pinta encima de la escena:
/// lo que va sobre ella (acercar, mapa completo) lo dibuja ella misma.
class VistaPantalla extends StatefulWidget {
  const VistaPantalla({super.key, required this.estado});
  final VistaEstado estado;

  @override
  State<VistaPantalla> createState() => _VistaPantallaState();
}

class _VistaPantallaState extends State<VistaPantalla> with WidgetsBindingObserver {
  bool _sinMapa = false;
  final _mapa = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) =>
      widget.estado.visible(s == AppLifecycleState.resumed || s == AppLifecycleState.inactive);

  void _mapaFallo() {
    setState(() => _sinMapa = true);
    widget.estado.ponerMapaCompleto(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.estado,
        builder: (context, _) {
          final e = widget.estado;
          return Scaffold(
            body: SafeArea(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (e.paso != PasoVista.termino) const _Franja(Icons.visibility_outlined, kFranjaPrueba, oscura: true),
                if (e.esEjemplo) const _Franja(Icons.auto_awesome_mosaic_outlined, kFranjaEjemplo),
                Expanded(child: e.paso == PasoVista.tablero ? _tablero(e) : VistaPuerta(estado: e)),
              ]),
            ),
          );
        },
      );

  Widget _tablero(VistaEstado e) => LayoutBuilder(builder: (context, c) {
        final pc = c.maxWidth >= 840;
        final completo = e.mapaCompleto && !_sinMapa;
        final escena = MapaVista(key: _mapa, estado: e, alFallar: _mapaFallo);
        final panel = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (e.sitio == null) _Cabeza(estado: e),
          if (_sinMapa) const SinMapa(),
          Expanded(
            child: e.sitio == null
                ? ListaSitios(estado: e)
                : e.guardaElegido == null
                    ? FichaSitio(estado: e)
                    : FichaGuarda(estado: e),
          ),
        ]);
        if (_sinMapa) {
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: panel));
        }
        if (completo) return Column(children: [Expanded(child: escena), if (e.sitio != null) _Pie(estado: e)]);
        if (pc) return Row(children: [Expanded(child: escena), SizedBox(width: 400, child: panel)]);
        return PanelQueSube(alto: c.maxHeight, escena: escena, tema: (e.elegido, e.guardaElegido), child: panel);
      });
}

/// En el teléfono: la escena arriba y el panel abajo, que sube y baja con el dedo o con su botón. Nunca tapa la escena: la achica.
class PanelQueSube extends StatefulWidget {
  const PanelQueSube({super.key, required this.alto, required this.escena, required this.tema, required this.child});
  final double alto;
  final Widget escena;

  /// Qué enseña. Si cambia y el panel está abajo, sube a la mitad: tocar algo siempre deja ver su ficha.
  final Object tema;
  final Widget child;

  @override
  State<PanelQueSube> createState() => _PanelQueSubeState();
}

class _PanelQueSubeState extends State<PanelQueSube> {
  static const _asa = 48.0;
  static const _topes = [0.0, 0.46, 0.82]; // parte del alto: abajo, a la mitad y arriba
  int _tope = 1;
  double? _dedo; // alto mientras se arrastra

  double _altoDe(int tope) => tope == 0 ? _asa : widget.alto * _topes[tope];

  @override
  void didUpdateWidget(PanelQueSube old) {
    super.didUpdateWidget(old);
    if (old.tema != widget.tema && _tope == 0) _tope = 1;
  }

  void _soltar(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0, h = _dedo ?? _altoDe(_tope);
    var cerca = 0;
    for (var i = 1; i < _topes.length; i++) {
      if ((_altoDe(i) - h).abs() < (_altoDe(cerca) - h).abs()) cerca = i;
    }
    if (v.abs() > 400 && cerca == _tope) cerca = (_tope + (v < 0 ? 1 : -1)).clamp(0, _topes.length - 1);
    setState(() {
      _tope = cerca;
      _dedo = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final arriba = _tope == _topes.length - 1;
    return Column(children: [
      Expanded(child: widget.escena),
      SizedBox(
        height: _dedo ?? _altoDe(_tope),
        child: Material(
          color: AppColors.bg,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onVerticalDragStart: (_) => setState(() => _dedo = _altoDe(_tope)),
              onVerticalDragUpdate: (d) => setState(() => _dedo = (_dedo! - d.delta.dy).clamp(_asa, _altoDe(_topes.length - 1))),
              onVerticalDragEnd: _soltar,
              onVerticalDragCancel: () => setState(() => _dedo = null),
              child: SizedBox(
                height: _asa,
                child: Row(children: [
                  const SizedBox(width: 48),
                  Expanded(
                    child: Center(
                      child: Container(
                        width: 44,
                        height: 5,
                        decoration: BoxDecoration(color: AppColors.muted, borderRadius: BorderRadius.circular(9)),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: arriba ? 'Bajar el panel' : 'Subir el panel',
                    onPressed: () => setState(() => _tope = arriba ? 0 : _tope + 1),
                    icon: Icon(arriba ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded),
                  ),
                ]),
              ),
            ),
            Expanded(child: widget.child),
          ]),
        ),
      ),
    ]);
  }
}

const kFranjaPrueba = 'Vista de prueba: solo para mirar y no suena. Si hay una emergencia, use la app de siempre.';
const kFranjaEjemplo = 'Datos de ejemplo: ni los sitios ni las personas existen.';

class _Franja extends StatelessWidget {
  const _Franja(this.icono, this.texto, {this.oscura = false});
  final IconData icono;
  final String texto;
  final bool oscura;

  @override
  Widget build(BuildContext context) {
    final tinta = oscura ? Colors.white : AppColors.ink;
    return Container(
      color: oscura ? AppColors.navy : AppColors.line,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      child: Row(children: [
        Icon(icono, size: 18, color: tinta),
        const SizedBox(width: 10),
        Expanded(child: Text(texto, style: TextStyle(color: tinta, fontSize: 13, height: 1.3, fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

/// Quién mira y la salida.
class _Cabeza extends StatelessWidget {
  const _Cabeza({required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final e = estado;
    final empresa = (e.empresa ?? e.quien?.empresa)?.nombre;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 8, 0),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Sitios', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, height: 1.2)),
            if (empresa != null)
              Text(empresa, style: const TextStyle(color: AppColors.muted)),
          ]),
        ),
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: e.salir,
          child: Text(e.esEjemplo ? 'Salir del ejemplo' : 'Salir'),
        ),
      ]),
    );
  }
}

/// Mapa completo con un sitio o un guarda elegido: su resumen y cómo abrir la ficha.
class _Pie extends StatelessWidget {
  const _Pie({required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final s = estado.sitio!, g = estado.guarda;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g?.nombre ?? s.nombre, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            g == null ? Estado(s) : Text(g.puesto),
          ]),
        ),
        const SizedBox(width: 12),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: () => estado.ponerMapaCompleto(false),
          child: const Text('Ver ficha'),
        ),
      ]),
    );
  }
}
