import 'package:flutter/material.dart';

import 'vista_datos.dart';
import 'vista_edicion.dart';
import 'vista_edicion_contorno.dart';
import 'vista_edicion_marcas.dart';
import 'vista_estado.dart';
import 'vista_lleva.dart' show Puesta;
import 'vista_panel_contorno.dart';
import 'vista_panel_marcas.dart';
import 'vista_piezas.dart';
import 'vista_recorridos.dart';

// El panel de editar: las dos pestañas, en qué va y la barra de Guardar. Es uno solo para los recorridos (`PartesRecorridos`), las entradas y
// cámaras (`PartesMarcas`) y el contorno (`PartesContorno`), que ponen su contenido y sus palabras. Qué pasa después de cada toque lo decide `Edicion`.

const kEspacio = SizedBox(height: 10);

/// Los botones con que se entra a editar. Solo le salen a quien puede.
class BotonRecorridos extends StatelessWidget {
  const BotonRecorridos(this.estado, this.texto, {super.key, this.puesto});
  final VistaEstado estado;
  final String texto;
  final String? puesto;
  @override
  Widget build(BuildContext context) => estado.ficha.rondas?.puedeEncender ?? false
      ? Padding(padding: const EdgeInsets.only(top: 10), child: BotonPanel(texto, () => estado.editarRecorridos(puesto)))
      : const SizedBox.shrink();
}

class BotonMarcas extends StatelessWidget {
  const BotonMarcas(this.estado, {super.key});
  final VistaEstado estado;
  @override
  Widget build(BuildContext context) => estado.ficha.marcas?.puede ?? false
      ? Padding(padding: const EdgeInsets.only(top: 10), child: BotonPanel('Entradas y cámaras', estado.editarMarcas))
      : const SizedBox.shrink();
}

class BotonContorno extends StatelessWidget {
  const BotonContorno(this.estado, {super.key});
  final VistaEstado estado;
  @override
  Widget build(BuildContext context) => estado.ficha.contorno?.puede ?? false
      ? Padding(padding: const EdgeInsets.only(top: 10), child: BotonPanel('Contorno del sitio', estado.editarContorno))
      : const SizedBox.shrink();
}

class BotonPanel extends StatelessWidget {
  const BotonPanel(this.texto, this.alTocar, {super.key, this.fuerte = false, this.alto = 50});
  final String texto;
  final VoidCallback? alTocar;
  final bool fuerte;
  final double alto;
  @override
  Widget build(BuildContext context) => FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: fuerte ? kTinta : kSuave,
          foregroundColor: fuerte ? Colors.white : kTinta,
          minimumSize: Size.fromHeight(alto),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(alto > 55 ? 16 : 14)),
          textStyle: DefaultTextStyle.of(context).style.copyWith(fontSize: alto > 55 ? 19 : 16, height: 1.2, fontWeight: alto > 55 ? FontWeight.w700 : FontWeight.w600),
        ),
        onPressed: alTocar,
        child: Text(texto, textAlign: TextAlign.center),
      );
}

/// Dos o más opciones, con la elegida en negro.
class Opciones<T> extends StatelessWidget {
  const Opciones(this.opciones, this.elegida, this.alElegir, {super.key});
  final List<(T, String)> opciones;
  final T elegida;
  final ValueChanged<T>? alElegir;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: kSuave, borderRadius: BorderRadius.circular(14)),
        child: Wrap(spacing: 4, runSpacing: 4, children: [
          for (final (valor, texto) in opciones)
            Semantics(
              button: true,
              selected: valor == elegida,
              child: Material(
                color: valor == elegida ? kTinta : Colors.transparent,
                borderRadius: BorderRadius.circular(11),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: alElegir == null ? null : () => alElegir!(valor),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44, minWidth: 64),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Center(
                      widthFactor: 1,
                      heightFactor: 1,
                      child: Text(texto, style: TextStyle(color: valor == elegida ? Colors.white : kTinta, fontSize: 15, height: 1.2, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      );
}

/// Un dato que se escribe. Con [alCambiar] nulo no se puede cambiar.
class Campo extends StatelessWidget {
  const Campo(this.titulo, this.c, this.largo, this.alCambiar, {super.key, this.renglones = 1});
  final String titulo;
  final TextEditingController c;
  final int largo, renglones;
  final ValueChanged<String>? alCambiar;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 12),
        Text(titulo, style: kChico.copyWith(color: kTinta, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        TextField(
          controller: c,
          enabled: alCambiar != null,
          maxLength: largo,
          minLines: 1,
          maxLines: renglones,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(color: kTinta, fontSize: 16),
          decoration: InputDecoration(
            counterText: '',
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kLinea)),
          ),
          onChanged: alCambiar,
        ),
      ]);
}

Widget dosBotones(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 8), Expanded(child: b)]);

/// Lo que cambia de un panel a otro.
abstract class PartesPanel {
  const PartesPanel(this.estado);
  final VistaEstado estado;
  Edicion get x;

  String get titulo; // el de su pestaña
  String get lo; // "el recorrido"
  String get losDelSitio; // "los recorridos"
  String get loQueCambio; // "los puntos"

  /// Al cambiar, la ficha vuelve arriba.
  Object? get pagina => null;

  /// Una página dentro del panel, con su propio volver.
  ({String a, VoidCallback alTocar})? get adentro => null;

  List<Widget> poniendo(SitioVista s);
  List<Widget> lista(SitioVista s);

  /// Qué se lee de lo último que se quitó, encima de Deshacer.
  List<Widget> alQuitar(SitioVista s);

  /// El botón de devolver lo último.
  Widget get deshacer => BotonPanel('Deshacer', x.editable ? x.deshacer : null);

  /// Lo que va abajo mientras se ponen cosas.
  List<Widget> get alPoner => const [];

  /// Otra persona se adelantó: qué se dice, y las dos salidas.
  ({String dice, String mio, String suyo}) get conflicto => (
        dice: 'Otra persona cambió $loQueCambio de este sitio mientras usted editaba. Lo suyo sigue aquí, sin guardar.',
        mio: 'Poner lo mío sobre lo nuevo',
        suyo: 'Descartar lo mío',
      );

  /// Lo que se quitó y todavía se puede volver a poner.
  List<Widget> losQuitados(List<Puesta> quitados) => [
        if (quitados.isNotEmpty)
          Parte('Quitados', [
            for (final q in quitados)
              Linea(
                alto: 52,
                child: Row(children: [
                  Expanded(child: Text(q.nombre, style: kApagadoEstilo)),
                  const SizedBox(width: 8),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: kTinta, minimumSize: const Size(0, 44)),
                    onPressed: x.editable ? () => x.volverAPoner(q.id) : null,
                    child: const Text('Volver a poner', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ]),
              ),
          ]),
      ];
}

class PanelDeEditar extends StatelessWidget {
  const PanelDeEditar({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio;
    final PartesPanel? p = switch (e.edicion) {
      final EdicionRecorridos x => PartesRecorridos(e, x),
      final EdicionMarcas x => PartesMarcas(e, x),
      final EdicionContorno x => PartesContorno(e, x),
      _ => null,
    };
    if (p == null || s == null) return const SizedBox.shrink();
    final x = p.x, dentro = p.adentro, pie = _pie(e, p, s);
    final arriba = [
      Transform.translate(offset: const Offset(-6, 0), child: Volver(dentro?.a ?? e.guarda?.nombre ?? s.nombre, dentro?.alTocar ?? e.salirDeEditar)),
      if (dentro == null) _pestanas(e, p),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(
          key: ValueKey('${p.titulo}-${x.paso.name}-${x.poniendo}-${p.pagina}-${x.elegido}'),
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
          children: switch (x.paso) {
            PasoEdicion.cargando => [...arriba, Padding(padding: const EdgeInsets.only(top: 16), child: Text('Abriendo ${p.lo}…', style: kApagadoEstilo))],
            PasoEdicion.noAbrio => [...arriba, kEspacio, Text('No se pudo abrir ${p.lo}.', style: kApagadoEstilo), kEspacio, BotonPanel('Reintentar', x.abrir)],
            PasoEdicion.sinPermiso => [
                ...arriba,
                kEspacio,
                Text('Ya no tiene permiso para editar ${p.losDelSitio} de este sitio. Si debe hacerlo, pídaselo al administrador.', style: kApagadoEstilo),
              ],
            PasoEdicion.sinModulo => [...arriba, kEspacio, Text(sinModuloRondas(e.quien?.rol), style: kApagadoEstilo)],
            PasoEdicion.lista when x.poniendo => [...p.poniendo(s), arriba.first],
            PasoEdicion.lista => [...arriba, ...p.lista(s)],
          },
        ),
      ),
      if (pie.isNotEmpty)
        Container(
          padding: EdgeInsets.fromLTRB(orilla, 10, orilla, 12),
          decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: kLinea))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: pie),
        ),
    ]);
  }

  /// Entradas y cámaras, y Recorridos: las que esta persona puede cambiar. Con una sola, su título.
  static Widget _pestanas(VistaEstado e, PartesPanel p) {
    final marcas = e.edicion is EdicionMarcas;
    final ambas = (marcas || (e.ficha.marcas?.puede ?? false)) && (!marcas || (e.ficha.rondas?.puedeEncender ?? false));
    if (!ambas || e.edicion is EdicionContorno) return Padding(padding: const EdgeInsets.only(bottom: 4), child: Titular(p.titulo));
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 10),
      child: Opciones<bool>(const [(true, 'Entradas y cámaras'), (false, 'Recorridos')], marcas, (v) {
        if (v != marcas) v ? e.editarMarcas() : e.editarRecorridos();
      }),
    );
  }

  // ─────────── Abajo, siempre a la vista ───────────

  static List<Widget> _pie(VistaEstado e, PartesPanel p, SitioVista s) {
    final Edicion x = p.x;
    if (!x.lista) return const [];
    if (x.pregunta case final q?) {
      return [
        Semantics(liveRegion: true, child: Text(q.texto, style: kFuerte)),
        kEspacio,
        dosBotones(BotonPanel(q.no, () => x.responder(false)), BotonPanel(q.si, () => x.responder(true), fuerte: true)),
      ];
    }
    final dice = x.aviso;
    final aviso = [
      if (dice != null)
        Semantics(liveRegion: true, child: Text(dice.texto, style: TextStyle(color: dice.mal ? kMal : kTinta, fontSize: 15, height: 1.35, fontWeight: FontWeight.w600))),
    ];
    if (x.poniendo && !x.guardaPoniendo) return [...aviso, if (aviso.isNotEmpty) const SizedBox(height: 8), ...p.alPoner];
    if (x.sinReleer) {
      return [
        Text('Guardado. No se pudo volver a leer ${p.lo}.', style: kFuerte),
        kEspacio,
        BotonPanel(x.ocupada ? 'Leyendo…' : 'Reintentar', x.ocupada ? null : x.releer, fuerte: true),
      ];
    }
    if (x.conflicto) {
      return [
        Semantics(
          liveRegion: true,
          child: Text(p.conflicto.dice, style: kFuerte),
        ),
        if (aviso.isNotEmpty) ...[const SizedBox(height: 6), ...aviso],
        kEspacio,
        BotonPanel(x.ocupada ? 'Leyendo…' : p.conflicto.mio, x.ocupada ? null : x.ponerLoMio, fuerte: true),
        const SizedBox(height: 8),
        BotonPanel(p.conflicto.suyo, x.ocupada ? null : x.descartarLoMio),
      ];
    }
    final quito = x.borrador.puedeDeshacer;
    return [
      ...aviso,
      if (quito) ...[
        ...p.alQuitar(s),
        const SizedBox(height: 8),
        p.deshacer,
      ],
      if (x.ocupada)
        const Padding(padding: EdgeInsets.only(top: 8), child: BotonPanel('Guardando…', null))
      else if (x.porGuardar) ...[
        if (aviso.isNotEmpty || quito) const SizedBox(height: 8),
        dosBotones(BotonPanel(x.borrador.dudoso ? 'Salir' : 'Salir sin guardar', e.salirDeEditar), BotonPanel('Guardar', x.guardar, fuerte: true)),
      ],
    ];
  }
}
