import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../models/profile.dart';
import '../screens/guard/patrol_code.dart' show patrolPayload;
import '../widgets/load_state.dart';
import 'vista_borrador.dart';
import 'vista_datos.dart';
import 'vista_edicion.dart';
import 'vista_imprimir.dart';
import 'vista_lugares.dart' show enMaqueta, kAppDePruebas, noSePuedePoner;
import 'vista_mapa.dart' show puntoDe, textoRecorrido;
import 'vista_panel.dart';
import 'vista_piezas.dart';

// El panel de editar recorridos: qué se lee y qué se toca (docs/disenos/vista-editar-recorridos.md, "Cómo se ve" y "Mensajes").
// Qué pasa después de cada toque lo decide `EdicionRecorridos`.

const kQrDePrueba = 'Son de prueba. No los pegue en un sitio real: ahí no sirven.';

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

class PartesRecorridos extends PartesPanel {
  const PartesRecorridos(super.estado, this.x);
  @override
  final EdicionRecorridos x;

  @override
  String get titulo => 'Recorridos';
  @override
  String get lo => 'el recorrido';
  @override
  String get losDelSitio => 'los recorridos';
  @override
  String get loQueCambio => 'los puntos';

  @override
  Object get pagina => (x.conQr, x.puesto);
  @override
  ({String a, VoidCallback alTocar})? get adentro => x.conQr ? (a: 'Recorridos', alTocar: () => x.verQr(false)) : null;

  @override
  List<Widget> alQuitar(SitioVista s) {
    final ultimo = x.borrador.ultimoQuitado!;
    return [
      Text(ultimo.nuevo ? 'Quitó ${ultimo.nombre}.' : '${ultimo.nombre}: al guardar, ya no sale en rondas nuevas. Su QR solo sirve para terminar una ronda que ya lo tenía. Su historial queda.', style: kChico.copyWith(color: kTinta)),
      if (x.recorrido.isEmpty && x.ajustes.encendidas)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('Sin puntos no habrá rondas nuevas aquí. La que está en curso termina con los puntos que tenía y, si falta alguno, se avisará.', style: kChico.copyWith(color: kTinta, fontWeight: FontWeight.w700)),
        ),
    ];
  }

  // ─────────── Poniendo puntos ───────────

  @override
  List<Widget> poniendo(SitioVista s) => [
        Text(x.recorrido.isEmpty ? 'Toque en el mapa el primer punto.' : 'Toque el lugar del siguiente punto.', style: kFuerte.copyWith(fontSize: 18)),
        kEspacio,
        BotonPanel('Terminar de poner puntos', () => x.poner(false), fuerte: true, alto: 62),
        kEspacio,
        Text(_deQuien(x, s), style: kChico),
        if (x.recorrido.isEmpty) _vacio(x) else Text(_texto(x, s), style: kFuerte),
        const SizedBox(height: 6),
      ];

  // ─────────── La lista ───────────

  static String _texto(EdicionRecorridos x, SitioVista s) => textoRecorrido(s, [for (final p in x.recorrido) puntoDe(p)]);
  static String _deQuien(EdicionRecorridos x, SitioVista s) => switch (x.deQuien) {
        null => 'Todo el sitio',
        (:final id, :final nombre) => switch (s.enPuesto(id)) { null => '$nombre, hoy sin guarda', final guarda => '$nombre, hoy con $guarda' },
      };

  static Widget _vacio(EdicionRecorridos x) => LoadScope(
        good: true, // solo se llega aquí con el recorrido leído
        child: NoneText(x.ajustes.porPuesto && x.puesto != null ? 'Este puesto no tiene recorrido.' : 'Este sitio no tiene puntos de ronda${x.ajustes.porPuesto ? ' que no sean de un puesto' : ''}.', style: kApagadoEstilo),
      );

  @override
  List<Widget> lista(SitioVista s) {
    if (x.conQr) return _qrs(x, s);
    final a = x.ajustes, puntos = x.recorrido, quitados = x.borrador.quitadosDe(x.puesto), p = x.punto;
    final fuera = [for (final q in puntos) if (!puntoDe(q).conLugar || enMaqueta(s, puntoDe(q)) == null) q.nombre];
    return [
      if (p != null && p.activo)
        _Punto(x, p, puntos.indexWhere((q) => q.id == p.id), puntos.length, key: ValueKey(p.id))
      else ...[
        Text(a.porPuesto ? 'El recorrido es del puesto. Si cambia el guarda, el nuevo lo recibe igual.' : kUnaRonda, style: kApagadoEstilo),
      ],
      if (a.porPuesto) ...[
        const SizedBox(height: 14),
        Opciones<String?>([for (final q in a.puestos) (q.id, q.nombre), (null, 'Todo el sitio')], x.puesto, x.elegirPuesto),
      ],
      const SizedBox(height: 14),
      Text(_deQuien(x, s), style: kChico),
      if (puntos.isEmpty) _vacio(x) else Text(_texto(x, s), style: kFuerte.copyWith(fontSize: 18)),
      if (x.hayRonda)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Hay una ronda en curso: termina con los puntos que tenía. Agregar o quitar vale desde la siguiente.', style: kChico)),
      const SizedBox(height: 12),
      if (s.enMapa)
        BotonPanel('Poner puntos', x.editable ? () => x.poner(true) : null, fuerte: true, alto: 62)
      else
        Text(noSePuedePoner('un punto', leida: estado.conLugares, rol: estado.quien?.rol), style: kApagadoEstilo),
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
          if (a.metodo != MetodoRonda.foto) ...[kEspacio, BotonPanel('Ver los QR para imprimir', () => x.verQr(true))],
        ]),
      ...losQuitados(quitados),
      Parte('Cómo se marca cada punto', [
        Align(
          alignment: Alignment.centerLeft,
          child: Opciones<MetodoRonda?>(const [(MetodoRonda.foto, 'Foto'), (MetodoRonda.qr, 'QR')], a.metodo, (m) => x.elegirMetodo(m!)),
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
        const Padding(padding: EdgeInsets.only(top: 8), child: Text('El horario se cambia en Rondas, en $kAppDePruebas.', style: kNota)),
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
        BotonPanel('Imprimir', () => setState(() => _noAbrio = !imprimirQr(widget.titulo, kQrDePrueba, widget.puntos)), fuerte: true),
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
      Campo('Nombre del punto', _nombre, 80, x.editable ? x.renombrar : null),
      Campo('Qué revisar ahí (opcional)', _revisar, 300, x.editable ? x.instruir : null, renglones: 4),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: BotonPanel('Pasa antes', x.editable && widget.i > 0 ? () => x.pasar(-1) : null)),
        const SizedBox(width: 8),
        Expanded(child: BotonPanel('Pasa después', x.editable && widget.i < widget.de - 1 ? () => x.pasar(1) : null)),
      ]),
      const SizedBox(height: 8),
      BotonPanel('Quitar', x.editable ? x.quitar : null),
      const SizedBox(height: 10),
      Text(
        p.confirmado
            ? 'Confirmado con GPS. Se acepta a ${p.radio.round()} m o menos.'
            : 'Sin confirmar con GPS: por ahora se acepta dentro del sitio o cerca de donde lo puso. Para exigir ${p.radio.round()} m, párese en el punto con $kAppDePruebas y toque Marcar el lugar, en Rondas.',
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
