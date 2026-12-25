import 'package:flutter/material.dart';

import '../theme.dart';
import 'vista_atras.dart';
import 'vista_entrada.dart';
import 'vista_estado.dart';
import 'vista_hoja.dart';
import 'vista_mapa.dart';
import 'vista_persona.dart';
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
    atenderAtras(_cerrarAlgo);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) =>
      widget.estado.visible(s == AppLifecycleState.resumed || s == AppLifecycleState.inactive);

  /// El botón atrás, venga del navegador o de la app de Android: cierra una cosa y dice si había algo que cerrar.
  bool _cerrarAlgo() {
    final atras = widget.estado.atras;
    atras?.call();
    return atras != null;
  }

  void _mapaFallo() {
    setState(() => _sinMapa = true);
    widget.estado.ponerMapaCompleto(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.estado,
        builder: (context, _) {
          final e = widget.estado;
          return PopScope(
            canPop: false, // salir lo hace `salirDeLaPagina`: si lo hace Flutter, el botón queda muerto cuando no hay a dónde volver
            onPopInvokedWithResult: (_, __) {
              if (!_cerrarAlgo()) salirDeLaPagina();
            },
            child: Scaffold(
              body: SafeArea(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (e.paso != PasoVista.termino) const _Franja(Icons.visibility_outlined, kFranjaPrueba, oscura: true),
                  if (e.esEjemplo)
                    _Franja(Icons.auto_awesome_mosaic_outlined, kFranjaEjemplo, salir: ('Salir del ejemplo', e.salir))
                  else if (e.paso == PasoVista.tablero)
                    _Franja(Icons.apartment_rounded, (e.empresa ?? e.quien?.empresa)?.nombre ?? e.quien?.nombre ?? '', salir: ('Salir', e.salir)),
                  Expanded(child: e.paso == PasoVista.tablero ? _tablero(e) : VistaPuerta(estado: e)),
                ]),
              ),
            ),
          );
        },
      );

  Widget _tablero(VistaEstado e) => LayoutBuilder(builder: (context, c) {
        final pc = c.maxWidth >= kAnchoPc, h = c.maxHeight;
        final mini = e.mapaCompleto && !e.conDetalle; // el mapa completo se achica solo para enseñar lo que se tocó
        final fondo = e.plano ? kFondoPlano : kFondo3D;
        final abajo = HojaQueSube.altoDe(h, e.hoja == 0 ? 0 : 1, mini: mini && e.hoja == 0);
        final escena = MapaVista(key: _mapa, estado: e, pc: pc, fondo: pc || _sinMapa ? 0 : h - abajo, alFallar: _mapaFallo);
        final panel = switch (e) {
          VistaEstado(sitio: null) => ListaSitios(estado: e),
          VistaEstado(guardaElegido: _?) => FichaGuarda(estado: e),
          VistaEstado(marca: _?) => FichaDeMarca(estado: e),
          _ => FichaSitio(estado: e),
        };
        if (_sinMapa) {
          return Material(
            color: Colors.white,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const SinMapa(), Expanded(child: panel)]),
              ),
            ),
          );
        }
        if (pc) return Row(children: [Expanded(child: escena), TarjetaAlLado(fondo: fondo, child: panel)]);
        return HojaQueSube(
          alto: h,
          tope: e.hoja,
          alTope: e.ponerHoja,
          mini: mini,
          escena: escena,
          fondo: fondo,
          child: Material(type: MaterialType.transparency, child: panel),
        );
      });
}

/// Desde este ancho la ficha va al lado de la escena.
const kAnchoPc = 840.0;

/// El color con que se ve la escena detrás de la ficha: `FONDO` y `FONDO_PLANO` de `vista_web/mapa.js`.
const kFondo3D = Color(0xFFECF2F8), kFondoPlano = Color(0xFFE6EBF0);

const kFranjaPrueba = 'Vista de prueba: solo para mirar y no suena. Si hay una emergencia, use la app de siempre.';
const kFranjaEjemplo = 'Datos de ejemplo: ni los sitios ni las personas existen.';

class _Franja extends StatelessWidget {
  const _Franja(this.icono, this.texto, {this.oscura = false, this.salir});
  final IconData icono;
  final String texto;
  final bool oscura;
  final (String, VoidCallback)? salir;

  @override
  Widget build(BuildContext context) {
    final tinta = oscura ? Colors.white : AppColors.ink;
    return Container(
      color: oscura ? AppColors.navy : AppColors.line,
      padding: EdgeInsets.fromLTRB(14, salir == null ? 7 : 0, salir == null ? 14 : 4, salir == null ? 7 : 0),
      child: Row(children: [
        Icon(icono, size: 18, color: tinta),
        const SizedBox(width: 10),
        Expanded(child: Text(texto, style: TextStyle(color: tinta, fontSize: 13, height: 1.3, fontWeight: FontWeight.w600))),
        if (salir != null)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 10)),
            onPressed: salir!.$2,
            child: Text(salir!.$1, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
      ]),
    );
  }
}
