import 'package:flutter/material.dart';

import 'vista_datos.dart';
import 'vista_edicion_marcas.dart';
import 'vista_lugares.dart' show noSePuedePoner;
import 'vista_marcas.dart';
import 'vista_modelo.dart' show TipoMarca;
import 'vista_panel.dart';
import 'vista_piezas.dart';

// Editar las entradas y cámaras de un sitio: qué se lee y qué se toca (docs/disenos/vista-entradas-y-camaras.md, "Cómo se ve" y "Mensajes").

class PartesMarcas extends PartesPanel {
  const PartesMarcas(super.estado, this.x);
  @override
  final EdicionMarcas x;

  @override
  String get titulo => 'Entradas y cámaras';
  @override
  String get lo => 'las entradas y cámaras';
  @override
  String get losDelSitio => 'las entradas y cámaras';
  @override
  String get loQueCambio => 'las entradas y cámaras';

  @override
  List<Widget> alQuitar(SitioVista s) => [Text('Quitó ${x.borrador.ultimoQuitado!.nombre}.', style: kFuerte)];

  static const _tipos = [
    (TipoMarca.entrada, 'Entrada', 'la entrada'),
    (TipoMarca.salida, 'Salida', 'la salida'),
    (TipoMarca.ambas, 'Ambas', 'la entrada y salida'),
    (TipoMarca.camara, 'Cámara', 'la cámara'),
  ];

  Widget get _botones => Opciones<TipoMarca?>([for (final (t, nombre, _) in _tipos) (t, nombre)], x.tipo, x.editable ? (t) => x.marcar(t!) : null);

  @override
  List<Widget> poniendo(SitioVista s) => [
        Text('Toque en el mapa dónde está ${_tipos.firstWhere((t) => t.$1 == x.tipo).$3}.', style: kFuerte.copyWith(fontSize: 18)),
        kEspacio,
        _botones,
        kEspacio,
        BotonPanel('Cancelar', () => x.poner(false)),
        const SizedBox(height: 6),
      ];

  @override
  List<Widget> lista(SitioVista s) {
    final m = x.punto, puestas = x.puestas, b = x.borrador, v = estado.vigilancia!;
    return [
      if (m != null && m.activo)
        _Marca(x, m, v.noSale(m) ?? v.falta ?? (m.esCamara ? v.deCamara(m) : v.conCamaras ? v.deEntrada(m) : null), key: ValueKey(m.id))
      else
        const Text('Elija qué va a marcar.', style: kFuerte),
      const SizedBox(height: 12),
      if (s.enMapa)
        _botones
      else
        Text(noSePuedePoner('una entrada o una cámara', leida: estado.conLugares, rol: estado.quien?.rol), style: kApagadoEstilo),
      if (puestas.isNotEmpty)
        Parte('En este sitio', [
          for (final q in puestas)
            Semantics(
              button: true,
              selected: q.id == x.elegido,
              child: Renglon(
                alto: 52,
                antes: FichaMarca(q.tipo),
                nombre: q.nombre.trim().isEmpty ? 'Sin nombre' : q.nombre,
                detalle: v.enLista(q),
                alTocar: () => x.elegir(q.id),
              ),
            ),
          if (v.aviso case final a?) Padding(padding: const EdgeInsets.only(top: 6), child: Text(a, style: kNota)),
        ]),
      if (!b.conCamaras)
        Parte('Cámaras', [
          Interruptor(
            'Este sitio no tiene cámaras',
            !b.sinCamaras
                ? 'Las cámaras de este sitio no están marcadas.'
                : b.aparte != estado.ficha.marcas?.sinCamaras
                    ? 'Quedará escrito que este sitio no tiene cámaras.'
                    : 'Está escrito que no tiene.',
            valor: b.sinCamaras,
            alCambiar: x.ponerSinCamaras,
          ),
        ]),
      ...losQuitados(b.quitados),
    ];
  }
}

/// La entrada o la cámara elegida: su nombre, hacia dónde mira y hasta dónde ve.
class _Marca extends StatefulWidget {
  const _Marca(this.x, this.m, this.ve, {super.key});
  final EdicionMarcas x;
  final MarcaEditada m;
  final String? ve;
  @override
  State<_Marca> createState() => _MarcaState();
}

class _MarcaState extends State<_Marca> {
  late final _nombre = TextEditingController(text: widget.m.nombre);

  @override
  void didUpdateWidget(_Marca old) {
    super.didUpdateWidget(old);
    // Lo cambió otra cosa que no es este campo: guardar, o lo que trajo la otra persona.
    if (_nombre.text != widget.m.nombre) _nombre.text = widget.m.nombre;
  }

  @override
  void dispose() {
    _nombre.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final x = widget.x, m = widget.m, puede = x.editable;
    VoidCallback? si(bool cabe, VoidCallback que) => puede && cabe ? que : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        FichaMarca(m.tipo),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              child: Text(m.nombre.trim().isEmpty ? 'Sin nombre' : m.nombre, style: const TextStyle(color: kTinta, fontSize: 22, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -.44)),
            ),
            Text([m.tipo.nombre, m.haciaDonde, if (m.alcance case final a?) 'Alcanza ${a.round()} m'].join('. '), style: kChico),
          ]),
        ),
      ]),
      const SizedBox(height: 8),
      Text(
        m.esCamara ? 'Arrastre la cámara a su lugar. Luego arrastre el punto blanco hasta donde alcanza a ver.' : 'Arrastre la flecha a su lugar. El punto blanco la gira.',
        style: kApagadoEstilo,
      ),
      if (widget.ve case final v?) Padding(padding: const EdgeInsets.only(top: 6), child: Text(v, style: kFuerte)),
      Campo('Nombre', _nombre, 40, puede ? x.renombrar : null),
      const SizedBox(height: 12),
      dosBotones(BotonPanel('Girar a la izquierda', si(true, () => x.girar(-kGiro))), BotonPanel('Girar a la derecha', si(true, () => x.girar(kGiro)))),
      if (m.alcance case final a?) ...[
        const SizedBox(height: 8),
        dosBotones(
          BotonPanel('Menos alcance', si(a > kAlcanceMenor, () => x.alcanzar(-kPasoAlcance))),
          BotonPanel('Más alcance', si(a < kAlcanceMayor, () => x.alcanzar(kPasoAlcance))),
        ),
      ],
      const SizedBox(height: 8),
      BotonPanel('Quitar', si(true, x.quitar)),
    ]);
  }
}

/// Lo que cambia cada toque de los botones: grados y metros.
const kGiro = 15.0, kPasoAlcance = 5.0;
