import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/profile.dart';
import '../screens/guard/patrol_code.dart' show patrolPayload;
import '../widgets/load_state.dart';
import 'vista_borrador.dart';
import 'vista_datos.dart';
import 'vista_edicion.dart';
import 'vista_estado.dart';
import 'vista_imprimir.dart';
import 'vista_mapa.dart' show enMaqueta, puntoDe, textoRecorrido;
import 'vista_piezas.dart';

// El panel de editar recorridos: qué se lee y qué se toca (docs/disenos/vista-editar-recorridos.md, "Cómo se ve" y "Mensajes").
// Qué pasa después de cada toque lo decide `EdicionRecorridos`.

const _kAppDePruebas = 'la app de pruebas (saas-dag-staging.pages.dev)';
const kQrDePrueba = 'Son de prueba. No los pegue en un sitio real: ahí no sirven.';
const _kEspacio = SizedBox(height: 10);

/// Los botones con que se entra a editar. Solo le salen a quien puede.
class BotonRecorridos extends StatelessWidget {
  const BotonRecorridos(this.estado, this.texto, {super.key, this.puesto});
  final VistaEstado estado;
  final String texto;
  final String? puesto;
  @override
  Widget build(BuildContext context) => estado.ficha.rondas?.puedeEncender ?? false
      ? Padding(padding: const EdgeInsets.only(top: 10), child: _Boton(texto, () => estado.editarRecorridos(puesto)))
      : const SizedBox.shrink();
}

class _Boton extends StatelessWidget {
  const _Boton(this.texto, this.alTocar, {this.fuerte = false, this.alto = 50});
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
class _Opciones<T> extends StatelessWidget {
  const _Opciones(this.opciones, this.elegida, this.alElegir);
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

class _Numero extends StatelessWidget {
  const _Numero(this.n, {this.elegido = false});
  final int n;
  final bool elegido;
  @override
  Widget build(BuildContext context) => Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: elegido ? kTinta : null,
          border: Border.all(color: elegido ? kTinta : const Color(0xFF59636E), width: 2.5),
        ),
        child: Text('$n', style: TextStyle(color: elegido ? Colors.white : kTinta, fontSize: 16, height: 1)),
      );
}

class PanelRecorridos extends StatelessWidget {
  const PanelRecorridos({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, x = e.edicion, s = e.sitio;
    if (x == null || s == null) return const SizedBox.shrink();
    final volver = Transform.translate(offset: const Offset(-6, 0), child: Volver(x.conQr ? 'Recorridos' : e.guarda?.nombre ?? s.nombre, x.conQr ? () => x.verQr(false) : e.salirDeEditar));
    final pie = _pie(e, x);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: ListView(
          key: ValueKey('recorridos-${x.paso.name}-${x.conQr}-${x.poniendo}-${x.puesto}-${x.elegido}'),
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
          children: switch (x.paso) {
            PasoEdicion.cargando => [volver, const Padding(padding: EdgeInsets.only(top: 16), child: Text('Abriendo el recorrido…', style: kApagadoEstilo))],
            PasoEdicion.noAbrio => [volver, _kEspacio, const Text('No se pudo abrir el recorrido.', style: kApagadoEstilo), _kEspacio, _Boton('Reintentar', x.abrir)],
            PasoEdicion.sinPermiso => [
                volver,
                _kEspacio,
                const Text('Ya no tiene permiso para editar los recorridos de este sitio. Si debe hacerlo, pídaselo al administrador.', style: kApagadoEstilo),
              ],
            PasoEdicion.sinModulo => [volver, _kEspacio, Text(sinModuloRondas(e.quien?.rol), style: kApagadoEstilo)],
            PasoEdicion.lista when x.conQr => [volver, ..._qrs(x, s)],
            PasoEdicion.lista when x.poniendo => [..._poniendo(x, s), volver],
            PasoEdicion.lista => [volver, ..._lista(x, s)],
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

  // ─────────── Abajo, siempre a la vista ───────────

  static List<Widget> _pie(VistaEstado e, EdicionRecorridos x) {
    if (!x.lista) return const [];
    Widget dos(Widget a, Widget b) => Row(children: [Expanded(child: a), const SizedBox(width: 8), Expanded(child: b)]);
    if (x.pregunta case final p?) {
      return [
        Semantics(liveRegion: true, child: Text(p.texto, style: kFuerte)),
        _kEspacio,
        dos(_Boton(p.no, () => x.responder(false)), _Boton(p.si, () => x.responder(true), fuerte: true)),
      ];
    }
    final dice = x.aviso;
    final aviso = [
      if (dice != null)
        Semantics(liveRegion: true, child: Text(dice.texto, style: TextStyle(color: dice.mal ? kMal : kTinta, fontSize: 15, height: 1.35, fontWeight: FontWeight.w600))),
    ];
    if (x.poniendo) return aviso;
    if (x.sinReleer) {
      return [
        const Text('Guardado. No se pudo volver a leer el recorrido.', style: kFuerte),
        _kEspacio,
        _Boton(x.ocupada ? 'Leyendo…' : 'Reintentar', x.ocupada ? null : x.releer, fuerte: true),
      ];
    }
    if (x.conflicto) {
      return [
        Semantics(
          liveRegion: true,
          child: const Text('Otra persona cambió los puntos de este sitio mientras usted editaba. Lo suyo sigue aquí, sin guardar.', style: kFuerte),
        ),
        if (aviso.isNotEmpty) ...[const SizedBox(height: 6), ...aviso],
        _kEspacio,
        _Boton(x.ocupada ? 'Leyendo…' : 'Poner lo mío sobre lo nuevo', x.ocupada ? null : x.ponerLoMio, fuerte: true),
        const SizedBox(height: 8),
        _Boton('Descartar lo mío', x.ocupada ? null : x.descartarLoMio),
      ];
    }
    final ultimo = x.borrador.ultimoQuitado;
    return [
      ...aviso,
      if (ultimo != null) ...[
        Text(ultimo.nuevo ? 'Quitó ${ultimo.nombre}.' : '${ultimo.nombre}: se quita del recorrido al guardar. Su historial queda, y su QR deja de aceptarse.', style: kChico.copyWith(color: kTinta)),
        if (x.recorrido.isEmpty && x.ajustes.encendidas)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Sin puntos no habrá rondas nuevas aquí. Si hay una en curso, saldrá como no hecha y se avisará.', style: kChico.copyWith(color: kTinta, fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: 8),
        _Boton('Deshacer', x.editable ? x.deshacer : null),
      ],
      if (x.ocupada)
        const Padding(padding: EdgeInsets.only(top: 8), child: _Boton('Guardando…', null))
      else if (x.porGuardar) ...[
        if (aviso.isNotEmpty || ultimo != null) const SizedBox(height: 8),
        dos(_Boton(x.borrador.dudoso ? 'Salir' : 'Salir sin guardar', e.salirDeEditar), _Boton('Guardar', x.guardar, fuerte: true)),
      ],
    ];
  }

  // ─────────── Poniendo puntos ───────────

  static List<Widget> _poniendo(EdicionRecorridos x, SitioVista s) => [
        Text(x.recorrido.isEmpty ? 'Toque en el mapa el primer punto.' : 'Toque el lugar del siguiente punto.', style: kFuerte.copyWith(fontSize: 18)),
        _kEspacio,
        _Boton('Terminar de poner puntos', () => x.poner(false), fuerte: true, alto: 62),
        _kEspacio,
        Text(_deQuien(x), style: kChico),
        if (x.recorrido.isEmpty) _vacio(x) else Text(_texto(x, s), style: kFuerte),
        const SizedBox(height: 6),
      ];

  // ─────────── La lista ───────────

  static String _texto(EdicionRecorridos x, SitioVista s) => textoRecorrido(s, [for (final p in x.recorrido) puntoDe(p)]);
  static String _deQuien(EdicionRecorridos x) => switch (x.deQuien) {
        null => 'Todo el sitio',
        (:final nombre, :final guarda, id: _) => guarda == null ? '$nombre, hoy sin guarda' : '$nombre, hoy con $guarda',
      };

  static Widget _vacio(EdicionRecorridos x) => LoadScope(
        good: true, // solo se llega aquí con el recorrido leído
        child: NoneText(x.ajustes.porPuesto && x.puesto != null ? 'Este puesto no tiene recorrido.' : 'Este sitio no tiene puntos de ronda${x.ajustes.porPuesto ? ' que no sean de un puesto' : ''}.', style: kApagadoEstilo),
      );

  static List<Widget> _lista(EdicionRecorridos x, SitioVista s) {
    final a = x.ajustes, puntos = x.recorrido, quitados = x.borrador.quitadosDe(x.puesto), p = x.punto;
    final fuera = [for (final q in puntos) if (!puntoDe(q).conLugar || enMaqueta(s, puntoDe(q)) == null) q.nombre];
    return [
      if (p != null && p.activo)
        _Punto(x, p, puntos.indexWhere((q) => q.id == p.id), puntos.length, key: ValueKey(p.id))
      else ...[
        const Titular('Recorridos'),
        const SizedBox(height: 4),
        Text(a.porPuesto ? 'El recorrido es del puesto. Si cambia el guarda, el nuevo lo recibe igual.' : kUnaRonda, style: kApagadoEstilo),
      ],
      if (a.porPuesto) ...[
        const SizedBox(height: 14),
        _Opciones<String?>([for (final q in a.puestos) (q.id, q.nombre), (null, 'Todo el sitio')], x.puesto, x.elegirPuesto),
      ],
      const SizedBox(height: 14),
      Text(_deQuien(x), style: kChico),
      if (puntos.isEmpty) _vacio(x) else Text(_texto(x, s), style: kFuerte.copyWith(fontSize: 18)),
      if (x.hayRonda)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Hay una ronda en curso. Lo que guarde le toca ya a quien la está haciendo.', style: kChico)),
      const SizedBox(height: 12),
      if (s.enMapa)
        _Boton('Poner puntos', x.editable ? () => x.poner(true) : null, fuerte: true, alto: 62)
      else
        const Text('Este sitio no tiene ubicación guardada, y sin ella un punto no tiene coordenada. Póngala en $_kAppDePruebas, en la ficha del sitio.', style: kApagadoEstilo),
      if (puntos.isNotEmpty)
        Parte('En este orden', [
          for (final (i, q) in puntos.indexed)
            Semantics(
              button: true,
              selected: q.id == x.elegido,
              child: Renglon(
                alto: 52,
                antes: _Numero(i + 1, elegido: q.id == x.elegido),
                nombre: q.nombre.trim().isEmpty ? 'Sin nombre' : q.nombre,
                detalle: q.instrucciones,
                alTocar: () => x.elegir(q.id),
              ),
            ),
          if (fuera.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('No ${fuera.length == 1 ? 'sale' : 'salen'} en el mapa: ${fuera.join(', ')}.', style: kChico)),
          if (a.metodo != MetodoRonda.foto) ...[_kEspacio, _Boton('Ver los QR para imprimir', () => x.verQr(true))],
        ]),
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
      Parte('Cómo se marca cada punto', [
        Align(
          alignment: Alignment.centerLeft,
          child: _Opciones<MetodoRonda?>(const [(MetodoRonda.foto, 'Foto'), (MetodoRonda.qr, 'QR')], a.metodo, (m) => x.elegirMetodo(m!)),
        ),
        const SizedBox(height: 6),
        Text(
          switch (a.metodo) {
            MetodoRonda.foto => 'El guarda toma una foto en cada punto.',
            MetodoRonda.qr => 'El guarda escanea el QR pegado en cada punto.',
            null => 'Todavía no se ha elegido.',
          },
          style: kChico,
        ),
      ]),
      Parte('Rondas', [
        Interruptor(a.encendidas ? 'Encendidas' : 'Apagadas', a.encendidas ? a.horario : 'Las rondas de este sitio están apagadas: nadie tiene que hacer el recorrido.', valor: a.encendidas, alCambiar: x.encender),
        Interruptor('Un recorrido por puesto', a.porPuesto ? 'Cada puesto hace el suyo.' : 'Una sola ronda, con los puntos de todos los puestos.', valor: a.porPuesto, alCambiar: x.ponerPorPuesto),
        const Padding(padding: EdgeInsets.only(top: 8), child: Text('El horario se cambia en Rondas, en $_kAppDePruebas.', style: kNota)),
      ]),
    ];
  }

  // ─────────── Los QR ───────────

  static List<Widget> _qrs(EdicionRecorridos x, SitioVista s) {
    final puntos = x.recorrido, listos = [for (final (i, p) in puntos.indexed) if (p.codigo != null) (nombre: '${i + 1}. ${p.nombre}', qr: patrolPayload(p.codigo!))];
    final faltan = puntos.length - listos.length, titulo = '${s.nombre}, ${x.deQuien?.nombre ?? 'todo el sitio'}';
    return [
      Titular(x.ajustes.porPuesto ? 'QR de ${x.deQuien?.nombre ?? 'todo el sitio'}' : 'QR del recorrido'),
      const SizedBox(height: 6),
      const Text(kQrDePrueba, style: kFuerte),
      const SizedBox(height: 12),
      if (listos.isNotEmpty)
        if (puedeImprimir)
          _Imprimir(titulo, listos)
        else
          const Text('Para imprimirlos, abra la vista en una computadora.', style: kApagadoEstilo),
      if (faltan > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(faltan == 1 ? 'Falta 1: su QR sale al guardar.' : 'Faltan $faltan: su QR sale al guardar.', style: kApagadoEstilo),
        ),
      const SizedBox(height: 6),
      for (final p in listos)
        Linea(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 6),
            _Qr(p.qr, p.nombre, 220, 10),
            Text(p.nombre, textAlign: TextAlign.center, style: kFuerte),
            const SizedBox(height: 6),
          ]),
        ),
    ];
  }
}

/// El QR de un punto. Se anuncia como imagen, con el nombre de su punto.
class _Qr extends StatelessWidget {
  const _Qr(this.dato, this.nombre, this.lado, this.margen);
  final String dato, nombre;
  final double lado, margen;
  @override
  Widget build(BuildContext context) => Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Semantics(
          image: true,
          label: 'QR de $nombre',
          excludeSemantics: true,
          child: QrImageView(data: dato, size: lado, padding: EdgeInsets.all(margen), backgroundColor: Colors.white),
        ),
      );
}

class _Imprimir extends StatefulWidget {
  const _Imprimir(this.titulo, this.puntos);
  final String titulo;
  final List<({String nombre, String qr})> puntos;
  @override
  State<_Imprimir> createState() => _ImprimirState();
}

class _ImprimirState extends State<_Imprimir> {
  bool _noAbrio = false;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _Boton('Imprimir', () => setState(() => _noAbrio = !imprimirQr(widget.titulo, kQrDePrueba, widget.puntos)), fuerte: true),
        if (_noAbrio)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('El navegador no dejó abrir la hoja. Permita ventanas emergentes para esta página y toque Imprimir otra vez.', style: TextStyle(color: kMal, fontSize: 15, height: 1.35)),
          ),
      ]);
}

/// El punto abierto: su nombre, qué revisar, dónde está y su QR.
class _Punto extends StatefulWidget {
  const _Punto(this.x, this.p, this.i, this.de, {super.key});
  final EdicionRecorridos x;
  final PuntoEditado p;
  final int i, de;
  @override
  State<_Punto> createState() => _PuntoState();
}

class _PuntoState extends State<_Punto> {
  late final _nombre = TextEditingController(text: widget.p.nombre);
  late final _revisar = TextEditingController(text: widget.p.instrucciones);

  @override
  void didUpdateWidget(_Punto old) {
    super.didUpdateWidget(old);
    // Lo cambió otra cosa que no es este campo: guardar, o lo que trajo la otra persona.
    if (_nombre.text != widget.p.nombre) _nombre.text = widget.p.nombre;
    if (_revisar.text.trim() != (widget.p.instrucciones ?? '').trim()) _revisar.text = widget.p.instrucciones ?? '';
  }

  @override
  void dispose() {
    _nombre.dispose();
    _revisar.dispose();
    super.dispose();
  }

  Widget _campo(String titulo, TextEditingController c, int largo, ValueChanged<String> alCambiar, {int renglones = 1}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 12),
        Text(titulo, style: kChico.copyWith(color: kTinta, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        TextField(
          controller: c,
          enabled: widget.x.editable,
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

  @override
  Widget build(BuildContext context) {
    final x = widget.x, p = widget.p, foto = x.ajustes.metodo == MetodoRonda.foto;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        _Numero(widget.i + 1, elegido: true),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Semantics(
              header: true,
              child: Text(p.nombre.trim().isEmpty ? 'Sin nombre' : p.nombre, style: const TextStyle(color: kTinta, fontSize: 22, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -.44)),
            ),
            Text(p.conLugar ? '${p.lat!.toStringAsFixed(5)}, ${p.lng!.toStringAsFixed(5)}' : 'Sin ubicación', style: kChico),
          ]),
        ),
        if (!foto) ...[
          const SizedBox(width: 12),
          if (p.codigo case final c?)
            InkWell(
              onTap: () => x.verQr(true),
              child: _Qr(patrolPayload(c), p.nombre, 84, 4),
            )
          else
            const SizedBox(width: 84, child: Text('Su QR sale al guardar.', textAlign: TextAlign.center, style: kChico)),
        ],
      ]),
      _campo('Nombre del punto', _nombre, 80, x.renombrar),
      _campo('Qué revisar ahí (opcional)', _revisar, 300, x.instruir, renglones: 4),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: _Boton('Pasa antes', x.editable && widget.i > 0 ? () => x.pasar(-1) : null)),
        const SizedBox(width: 8),
        Expanded(child: _Boton('Pasa después', x.editable && widget.i < widget.de - 1 ? () => x.pasar(1) : null)),
      ]),
      const SizedBox(height: 8),
      _Boton('Quitar', x.editable ? x.quitar : null),
      const SizedBox(height: 10),
      Text(
        p.confirmado
            ? 'Confirmado con GPS. Se acepta a ${p.radio.round()} m o menos.'
            : 'Sin confirmar con GPS: por ahora se acepta dentro del sitio o cerca de donde lo puso. Para exigir ${p.radio.round()} m, párese en el punto con $_kAppDePruebas y toque Marcar el lugar, en Rondas.',
        style: kNota,
      ),
      const SizedBox(height: 6),
      Text('Arrástrelo en el mapa para moverlo.${foto ? '' : ' El QR sigue siendo el mismo.'}', style: kNota),
    ]);
  }
}

/// La empresa no tiene Rondas, y quién lo resuelve.
String sinModuloRondas(AppRole? rol) => 'Esta empresa no tiene el módulo Rondas. ${switch (rol) {
      AppRole.superAdmin => 'Se enciende en Súper admin, en los módulos de la empresa.',
      AppRole.companyAdmin => 'Pídalo a SaaS-DAG.',
      _ => 'Pídaselo al administrador.',
    }}';
