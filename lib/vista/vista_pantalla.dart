import 'package:flutter/material.dart';

import '../theme.dart';
import 'vista_entrada.dart';
import 'vista_estado.dart';
import 'vista_mapa.dart';
import 'vista_sitios.dart';

/// La vista de prueba completa: franjas siempre arriba, y debajo la puerta o el tablero. Nada se pinta encima del mapa: lo que
/// va sobre él (acercar, mapa completo) lo dibuja el propio mapa.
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
        final ancho = c.maxWidth >= 840;
        final completo = e.mapaCompleto && !_sinMapa;
        final mapa = Column(key: const ValueKey('mapa'), children: [
          if (!e.esEjemplo) const _Nota('En la base de pruebas los sitios están corridos de lugar a propósito.'),
          Expanded(child: MapaVista(key: _mapa, estado: e, alFallar: _mapaFallo)),
        ]);
        final panel = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (e.sitio == null) _Cabeza(estado: e),
          if (_sinMapa) const SinMapa(),
          Expanded(child: e.sitio == null ? ListaSitios(estado: e) : FichaSitio(estado: e)),
        ]);
        if (_sinMapa) {
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: panel));
        }
        if (completo) return Column(children: [Expanded(child: mapa), if (e.sitio != null) _Pie(estado: e)]);
        if (ancho) return Row(children: [SizedBox(width: 400, child: panel), Expanded(child: mapa)]);
        return Column(children: [SizedBox(height: c.maxHeight * 0.45, child: mapa), Expanded(child: panel)]);
      });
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

class _Nota extends StatelessWidget {
  const _Nota(this.texto);
  final String texto;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        color: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Text(texto, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      );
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

/// Mapa completo con un sitio elegido: su resumen y cómo abrir la ficha.
class _Pie extends StatelessWidget {
  const _Pie({required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final s = estado.sitio!;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.nombre, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Estado(s),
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
