import 'package:flutter/material.dart';

import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_ficha.dart';
import 'vista_lugares.dart' show alEditar, enMaqueta;
import 'vista_piezas.dart';
import 'vista_recorridos.dart' show sinModuloRondas;

// La ronda de un guarda: qué se lee en su ficha, la ficha de la ronda y su reproductor (docs/disenos/vista-ver-su-ronda.md, "Mensajes").
// Aquí no se decide qué lectura cuenta ni cómo terminó una ronda: eso lo contesta la base.

const kNoEsElCamino = 'La línea une los puntos que leyó. No es el camino exacto.';
const kSinCamino = '$kNoEsElCamino De esta ronda no se guardó por dónde caminó.';
const kPorDondeCamino = 'La línea sigue las ubicaciones de su teléfono. Es aproximado.';

/// Si una lectura dice por dónde iba: con demasiado margen, o lejos del sitio, ni mueve la línea ni dice "estaba aquí".
bool _sirve(VistaEstado e, Pisada p) => !p.floja && alEditar(e.sitio!, (p.lat, p.lng)) != null;

/// Lo que se caminó hasta el momento que se mira, un tramo por persona y solo con lecturas que sirven. [corte]: antes de esa hubo un rato
/// sin lecturas. Nulo: de esta ronda no hay camino que dibujar, ni antes ni después.
List<(TramoVista, List<({Pisada paso, bool corte})>)>? caminado(VistaEstado e) {
  if (!(e.camino.valor ?? const <TramoVista>[]).any((t) => t.pasos.any((p) => _sirve(e, p)))) return null;
  final l = <(TramoVista, List<({Pisada paso, bool corte})>)>[];
  for (final t in e.camino.valor!) {
    final van = <({Pisada paso, bool corte})>[];
    var corte = false;
    for (final p in t.pasos.takeWhile((p) => !p.hora.isAfter(e.miraRonda))) {
      corte |= p.hueco;
      if (!_sirve(e, p)) continue;
      van.add((paso: p, corte: corte && van.isNotEmpty));
      corte = false;
    }
    if (van.isNotEmpty) l.add((t, van));
  }
  return l;
}

/// Qué quiere decir la línea. Mientras la base no contesta no se afirma que el camino no se guardó.
String queEsLaLinea(VistaEstado e) => caminado(e) != null ? kPorDondeCamino : e.camino.carga.good && e.camino.valor!.isEmpty ? kSinCamino : kNoEsElCamino;

/// Cada rato sin lecturas en el camino: de cuándo a cuándo.
List<(DateTime, DateTime)> huecosDe(VistaEstado e) => [
      for (final t in e.camino.valor ?? const <TramoVista>[])
        for (var i = 1; i < t.pasos.length; i++)
          if (t.pasos[i].hueco) (t.pasos[i - 1].hora, t.pasos[i].hora),
    ];

/// "4:10 y 4:14 PM", o "11:58 AM y 12:03 PM".
String dosHoras(DateTime de, String une, DateTime a) {
  final x = timeOf(de).split(' '), y = timeOf(a).split(' ');
  return '${x.length > 1 && x.last == y.last ? x.first : x.join(' ')} $une ${y.join(' ')}';
}

String _sinLecturas(DateTime de, DateTime a) => 'Sin lecturas entre ${dosHoras(de, 'y', a)}';

const _huecosALaVista = 5;

/// Lo que hay que saber del camino, debajo de los puntos.
List<String> notasDelCamino(VistaEstado e) {
  final tramos = e.camino.valor ?? const <TramoVista>[], huecos = huecosDe(e), mas = huecos.length - _huecosALaVista;
  return [
    for (final (i, t) in tramos.indexed)
      if (i > 0) 'Cambio de guarda a ${lasHoras(t.desde)}',
    for (final (de, a) in huecos.take(_huecosALaVista)) _sinLecturas(de, a),
    if (mas > 0) 'y ${mas == 1 ? 'una vez más' : '$mas veces más'}',
  ];
}

/// Lo que el sistema espera después del plazo, por si llega algo sin señal, antes de cerrar una ronda (`private.patrol_tick`).
const _espera = Duration(minutes: 5);

/// "las 4:30 PM", "la 1:05 PM"; si no es de hoy, "las 4:30 PM del 24/12".
String lasHoras(DateTime d) => '${d.hour % (Clock.use24h ? 24 : 12) == 1 ? 'la' : 'las'} ${timeOf(d)}${esHoy(d) ? '' : ' del ${fmtDayTime(d).split(' ').first}'}';

String _puntos(int n) => '$n punto${n == 1 ? '' : 's'}';

String _dura(Duration d) => d.inMinutes < 60 ? '${d.inMinutes < 1 ? 'menos de 1' : d.inMinutes} min' : '${d.inHours} h${d.inMinutes % 60 == 0 ? '' : ' ${d.inMinutes % 60} min'}';

/// "Ronda de Garita", o "Ronda de todo el sitio".
String nombreDeRonda(RondaVista r) => 'Ronda de ${r.de}';

/// Quién la lleva, o la llevó si ya terminó, cuando no es [quien].
String? quienLaLleva(VistaEstado e, RondaVista r, String quien) => r.guardaId == quien
    ? null
    : 'La ronda de ${r.de} la ${r.abierta ? 'lleva' : 'llevó'} ${e.nombreDe(r.guardaId) ?? 'otro guarda'}.';

/// Cómo va o cómo terminó: en corto, y qué más se sabe. [toca]: es algo que tiene que hacer quien mira.
({String corto, String detalle, bool toca}) resultadoDe(VistaEstado e, RondaVista r) {
  if (r.abierta) return (corto: 'En curso', detalle: _plazo(r, e.ahora()), toca: false);
  final n = r.leidos.length;
  final sinLeer = [for (final p in r.puntos) if (p.leido == null && p.porQueNo == null) p];
  final noContaron = [for (final p in r.puntos) if (p.leido == null && p.porQueNo != null) p];
  final perdidos = r.total - r.puntos.length; // los que ya no están en el recorrido
  final sinNombre = perdidos == 0 ? '' : perdidos == 1 ? 'Faltó 1 punto que ya no está en el recorrido.' : 'Faltaron $perdidos puntos que ya no están en el recorrido.';
  final pregunte = 'Pregunte a ${e.nombreDe(r.guardaId) ?? 'quien la llevaba'} por qué.';
  String con(String t) => [sinNombre, t].where((x) => x.isNotEmpty).join(' ');
  if (n == 0 && noContaron.isEmpty) return (corto: 'No hizo la ronda', detalle: pregunte, toca: true);
  if (sinLeer.isNotEmpty) {
    return (corto: sinLeer.length == 1 ? 'Faltó ${sinLeer.single.nombre}' : 'Faltaron ${_puntos(sinLeer.length)}', detalle: con(pregunte), toca: true);
  }
  if (noContaron.isNotEmpty) {
    return (
      corto: noContaron.length == 1 ? '${noContaron.single.nombre} no contó' : '${_puntos(noContaron.length)} no contaron',
      detalle: con('Vea por qué en la lista de puntos.'),
      toca: true,
    );
  }
  if (perdidos > 0) return (corto: '$n de ${_puntos(r.total)}', detalle: sinNombre, toca: false);
  if (r.vencio) {
    final alerta = switch (r.alertaAbierta) { true => ' Falta revisar su alerta.', false => ' Su alerta ya está cerrada.', null => '' };
    return (corto: 'Llegó tarde, sin señal', detalle: 'Los puntos llegaron después del plazo, por falta de señal. Los leyó a tiempo.$alerta', toca: r.alertaAbierta ?? false);
  }
  return (corto: 'Ronda completa', detalle: '${_puntos(n)} en ${_dura(r.leidos.last.leido!.difference(r.empieza))}.', toca: false);
}

String _plazo(RondaVista r, DateTime ahora) {
  if (r.enEspera) return 'En espera: su teléfono no reporta. Se revisa cuando vuelva.';
  if (ahora.isBefore(r.vence)) return 'Tiene hasta ${lasHoras(r.vence)}. Si no la termina, se avisa a su supervisor.';
  final cierra = r.vence.add(_espera);
  return ahora.isBefore(cierra)
      ? 'El plazo terminó a ${lasHoras(r.vence)}. Se espera 5 minutos por si llega algo sin señal.'
      : 'El plazo terminó a ${lasHoras(r.vence)} y la ronda sigue abierta: el sistema debió cerrarla a ${lasHoras(cierra)}. Si no cambia en unos minutos, avise a SaaS-DAG.';
}

/// Lo que se sabe en el momento que se está viendo.
({String titulo, String detalle}) momentoDe(VistaEstado e, RondaVista r) {
  final t = e.miraRonda, ultimo = r.leidos.where((p) => !p.leido!.isAfter(t)).lastOrNull;
  if (!r.abierta && e.rondaAlFinal) {
    final x = resultadoDe(e, r);
    return (titulo: x.corto, detalle: x.detalle);
  }
  if (caminado(e)?.lastOrNull case (final tramo, final van)) {
    return (titulo: ultimo == null ? 'Todavía no lee ningún punto.' : 'Leyó ${ultimo.nombre}', detalle: _enElCamino(tramo, van.last.paso, t));
  }
  if (ultimo == null) return (titulo: 'Todavía no lee ningún punto.', detalle: r.abierta && e.rondaAlFinal ? _plazo(r, e.ahora()) : '');
  if (t.difference(ultimo.leido!) > const Duration(minutes: 5)) {
    return (titulo: 'Sin lecturas desde ${ultimo.nombre}.', detalle: 'Se queda en el último punto que leyó: no se sabe por dónde va.');
  }
  return (titulo: 'Leyó ${ultimo.nombre}', detalle: queEsLaLinea(e));
}

/// Dónde iba a esa hora: su última ubicación que sirve, que es donde está la figura, o entre cuáles no hubo lecturas.
String _enElCamino(TramoVista tramo, Pisada aqui, DateTime t) {
  final va = tramo.pasos.lastIndexWhere((p) => !p.hora.isAfter(t)), p = tramo.pasos[va], sigue = tramo.pasos.elementAtOrNull(va + 1);
  if ((sigue?.hueco ?? false) && t.isAfter(p.hora)) return '${_sinLecturas(p.hora, sigue!.hora)}.';
  return 'Su teléfono estaba aquí a ${lasHoras(aqui.hora)}, margen de ${aqui.margen.round()} m.';
}

/// Por qué [g] no tiene ronda que ver, y qué hacer; o quién lleva la suya. Vacío si no hay nada que explicar.
List<String> avisosDeRonda(VistaEstado e, GuardaVista g) {
  final q = e.ficha.rondas, rol = e.quien?.rol;
  if (q == null) return const [];
  final suyas = e.ficha.rondasDe(g.id, g.puestoId), nueva = suyas.firstOrNull;
  final loEnciende = q.puedeEncender ? 'Se encienden en Editar recorridos, en la ficha del sitio.' : 'Pídale al administrador que las encienda.';
  return switch (q.estado) {
    EstadoRondas.sinPermiso => const [kSinPermisoRondas],
    EstadoRondas.sinModulo => [
        sinModuloRondas(rol),
      ],
    _ => [
        if (q.estado == EstadoRondas.apagadas) 'Las rondas de este sitio están apagadas. $loEnciende',
        if (nueva != null)
          ...[if (quienLaLleva(e, nueva, g.id) case final lleva?) lleva]
        else if (q.estado == EstadoRondas.encendidas)
          if (q.porPuesto && e.ficha.puntosDe(g).isEmpty)
            'Este puesto no tiene recorrido.'
          else if (q.puntos.isEmpty)
            'Este sitio no tiene puntos de ronda.'
          else
            'No tiene rondas en las últimas 24 horas.',
      ],
  };
}

const kSinPermisoRondas = 'Ya no tiene permiso para ver las rondas de este sitio. Si debe verlas, pídaselo al administrador.';

/// Los avisos de la ronda en la ficha del guarda.
class AvisosDeRonda extends StatelessWidget {
  const AvisosDeRonda(this.estado, this.guarda, {super.key});
  final VistaEstado estado;
  final GuardaVista guarda;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final a in avisosDeRonda(estado, guarda))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: LoadScope(good: estado.confirmada(ParteFicha.ronda) || estado.ficha.rondasDe(guarda.id, guarda.puestoId).isNotEmpty, child: NoneText(a, style: kApagadoEstilo)),
          ),
      ]);
}

/// El botón negro que abre la más nueva de sus rondas. Sin ninguna, no sale.
class BotonRonda extends StatelessWidget {
  const BotonRonda(this.estado, this.guarda, {super.key});
  final VistaEstado estado;
  final GuardaVista guarda;
  @override
  Widget build(BuildContext context) {
    final r = estado.ficha.rondasDe(guarda.id, guarda.puestoId).firstOrNull;
    if (r == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: kTinta,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: DefaultTextStyle.of(context).style.copyWith(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        onPressed: () => estado.elegirRonda(r.id),
        child: const Text('Ver su ronda'),
      ),
    );
  }
}

enum EstadoPunto { leido, falta, noLoLeyo }

/// Cómo está un punto en el momento que se mira.
EstadoPunto estadoDe(VistaEstado e, RondaVista r, PuntoRonda p) => p.leido != null
    ? (p.leido!.isAfter(e.miraRonda) ? EstadoPunto.falta : EstadoPunto.leido)
    : r.abierta
        ? EstadoPunto.falta
        : EstadoPunto.noLoLeyo;

class FichaRonda extends StatelessWidget {
  const FichaRonda({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio, r = e.ronda, quien = e.guardaElegido;
    if (s == null || quien == null) return const SizedBox.shrink();
    return ListView(
      key: const ValueKey('ronda'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver(e.nombreDe(quien) ?? 'Volver', () => e.elegirRonda(null))),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        FranjaFicha(e),
        if (r == null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
                e.ficha.rondas?.estado == EstadoRondas.sinPermiso
                    ? kSinPermisoRondas
                    : 'Esta ronda ya no está en la lista: se canceló, pasaron más de 24 horas o hay otras más nuevas.',
                style: kApagadoEstilo),
          )
        else
          ..._cuerpo(e, s, r, quien),
      ],
    );
  }

  static List<Widget> _cuerpo(VistaEstado e, SitioVista s, RondaVista r, String quien) {
    final van = [for (final p in r.puntos) if (estadoDe(e, r, p) == EstadoPunto.leido) p].length;
    final x = resultadoDe(e, r), g = e.guarda, rep = e.ficha.reportes[quien], otras = e.ficha.rondasDe(quien, g?.puestoId);
    final variosLeen = {for (final p in r.leidos) p.guardaId}.length > 1;
    return [
      const SizedBox(height: 6),
      Titular('$van de ${_puntos(r.total)}'),
      const SizedBox(height: 4),
      Text('${nombreDeRonda(r)}, ${fmtWhen(r.empieza, now: e.ahora())}. ${s.nombre}', style: kApagadoEstilo),
      if (quienLaLleva(e, r, quien) case final lleva?) Text(lleva, style: kApagadoEstilo),
      const SizedBox(height: 14),
      if (x.toca) const Text('Le toca ahora', style: TextStyle(color: kTinta, fontSize: 14, height: 1.35)),
      Text(r.abierta ? x.detalle : '${x.corto}. ${x.detalle}',
          style: const TextStyle(color: kTinta, fontSize: 18, height: 1.3, fontWeight: FontWeight.w700)),
      const SizedBox(height: 14),
      for (final (i, p) in r.puntos.indexed) _Punto(i + 1, p, estadoDe(e, r, p), _detalle(e, r, p, quien, variosLeen)),
      for (final p in r.puntos)
        if (p.movido) Padding(padding: const EdgeInsets.only(top: 8), child: Text('${p.nombre} se movió después de esta ronda: en el mapa sale en su lugar de hoy.', style: kChico)),
      for (final t in noSalen(s, r.puntos)) Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: kChico)),
      for (final t in notasDelCamino(e)) Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: kChico)),
      Padding(padding: const EdgeInsets.only(top: 12), child: Text(queEsLaLinea(e), style: kNota)),
      if (g != null && r.abierta && rep != null)
        Parte('${g.nombre} ahora', [
          if (rep.hora case final h?) Dato('Última señal', haceCuanto(h, e.ahora())),
          if (rep.bateria case final b?) Dato('Batería', '$b %${rep.cargando ? ', cargando' : ''}'),
        ]),
      if (otras.isNotEmpty)
        Parte('Rondas de las últimas 24 horas', [
          for (final o in otras) _OtraRonda(o, resultadoDe(e, o), e.ahora(), elegida: o.id == r.id, alTocar: () => e.elegirRonda(o.id)),
        ]),
    ];
  }

  static String? _detalle(VistaEstado e, RondaVista r, PuntoRonda p, String quien, bool variosLeen) {
    if (estadoDe(e, r, p) == EstadoPunto.leido) {
      final l = [
        if (p.tarde) 'llegó tarde, sin señal',
        if (variosLeen || p.guardaId != quien) 'lo leyó ${e.nombreDe(p.guardaId) ?? 'otro guarda'}',
      ].join('; ');
      final t = l.isEmpty ? '' : '${l[0].toUpperCase()}${l.substring(1)}.';
      return [if (t.isNotEmpty) t, if (p.lejos) 'Lo leyó lejos de su lugar. En este sitio cuenta.'].join(' ').nullIfEmpty;
    }
    if (p.leido != null) return null; // lo leyó después del momento que se mira
    return switch (p.porQueNo) {
      null => null,
      PorQueNo.lejos => 'Lo leyó lejos de su lugar: no cuenta.',
      PorQueNo.ubicacionFalsa => 'Su teléfono dio una ubicación falsa: no cuenta. Hay una alerta.',
      PorQueNo.horaVieja => 'Llegó una lectura con hora de hace más de 2 horas: no cuenta, y no se sabe de qué ronda es. Hay una alerta.',
      PorQueNo.otroPuesto => 'Lo leyó ${e.nombreDe(p.intentoDe) ?? 'otro guarda'}, que no tenía este puesto: no cuenta.',
    };
  }
}

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

/// Los puntos que la escena no puede dibujar, y por qué.
List<String> noSalen(SitioVista s, List<PuntoRonda> puntos) {
  if (!s.enMapa && puntos.isNotEmpty) return const ['Los puntos no salen en el mapa: este sitio no tiene ubicación guardada.'];
  String frase(List<String> l, String uno, String varios) => '${l.length == 1 ? 'No sale' : 'No salen'} en el mapa: ${unidos(l)} ${l.length == 1 ? uno : varios}.';
  final sin = [for (final p in puntos) if (!p.conLugar) p.nombre], lejos = [for (final p in puntos) if (p.conLugar && enMaqueta(s, p) == null) p.nombre];
  return [
    if (sin.isNotEmpty) frase(sin, 'no tiene ubicación guardada', 'no tienen ubicación guardada'),
    if (lejos.isNotEmpty) frase(lejos, 'queda lejos del sitio', 'quedan lejos del sitio'),
  ];
}

const kNaranja = Color(0xFFF58A1F), kSobreNaranja = Color(0xFF1D1206);

class _Punto extends StatelessWidget {
  const _Punto(this.n, this.p, this.estado, this.detalle);
  final int n;
  final PuntoRonda p;
  final EstadoPunto estado;
  final String? detalle;
  @override
  Widget build(BuildContext context) {
    final (fondo, borde, tinta) = switch (estado) {
      EstadoPunto.leido => (kBien, kBien, Colors.white),
      EstadoPunto.falta => (Colors.white, kLinea, kTinta),
      EstadoPunto.noLoLeyo => (kNaranja, kNaranja, kSobreNaranja),
    };
    final (dice, fuerte) = switch (estado) {
      EstadoPunto.leido => (timeOf(p.leido!), false),
      EstadoPunto.falta => (p.porQueNo != null && p.leido == null ? 'No contó' : 'Falta', p.porQueNo != null && p.leido == null),
      EstadoPunto.noLoLeyo => (p.porQueNo != null ? 'No contó' : 'No lo leyó', true),
    };
    return MergeSemantics(
      child: Linea(
        alto: 44,
        child: Row(crossAxisAlignment: detalle == null ? CrossAxisAlignment.center : CrossAxisAlignment.start, children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: fondo, shape: BoxShape.circle, border: Border.all(color: borde, width: 2.5)),
            child: Text('$n', style: TextStyle(color: tinta, fontSize: 14, height: 1, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(p.nombre, style: const TextStyle(color: kTinta, fontSize: 16, height: 1.4, fontWeight: FontWeight.w600))),
                const SizedBox(width: 10),
                Text(dice, style: fuerte ? kFuerte.copyWith(height: 1.4) : kApagadoEstilo.copyWith(height: 1.4)),
              ]),
              if (detalle case final d?) Text(d, style: kChico),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _OtraRonda extends StatelessWidget {
  const _OtraRonda(this.r, this.x, this.ahora, {required this.elegida, required this.alTocar});
  final RondaVista r;
  final ({String corto, String detalle, bool toca}) x;
  final DateTime ahora;
  final bool elegida;
  final VoidCallback alTocar;
  @override
  Widget build(BuildContext context) => Semantics(
        selected: elegida,
        button: true,
        child: Linea(
          alto: 48,
          alTocar: alTocar,
          child: Row(children: [
            // La raya va separada de la letra: el subrayado del texto se pega.
            Container(
              padding: const EdgeInsets.only(bottom: 2),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: elegida ? kTinta : Colors.transparent, width: 3))),
              child: Text(fmtWhen(r.empieza, now: ahora), style: kFuerte.copyWith(height: 1.25)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(x.corto,
                  textAlign: TextAlign.right, style: x.toca ? const TextStyle(color: kTinta, fontSize: 15, height: 1.3, fontWeight: FontWeight.w700) : kApagadoEstilo.copyWith(fontSize: 15, height: 1.3)),
            ),
            if (x.toca) Container(width: 10, height: 10, margin: const EdgeInsets.only(left: 7), decoration: const BoxDecoration(color: kNaranja, shape: BoxShape.circle)),
          ]),
        ),
      );
}

/// Botón, qué pasaba, la hora y la barra. En el teléfono va abajo de todo; en la computadora, arriba.
class Reproductor extends StatelessWidget {
  const Reproductor({super.key, required this.estado, required this.pc});
  final VistaEstado estado;
  final bool pc;

  static const fondo = Color(0xFFE2E7EA);

  @override
  Widget build(BuildContext context) {
    final e = estado, r = e.ronda;
    if (r == null) return const SizedBox.shrink();
    final t = e.tramoRonda, m = momentoDe(e, r), mira = e.miraRonda;
    final total = t == null ? 1 : t.$2.difference(t.$1).inMilliseconds;
    final va = t == null ? 1.0 : (mira.difference(t.$1).inMilliseconds / total).clamp(0.0, 1.0);
    final suave = e.reproduciendo && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    final (nombre, dibujo) = e.reproduciendo ? ('Pausar', _Que.pausa) : e.rondaAlFinal ? ('Repetir', _Que.repetir) : ('Reproducir', _Que.seguir);
    return Material(
      color: fondo,
      child: Container(
        decoration: pc ? null : const BoxDecoration(border: Border(top: BorderSide(color: kLinea))),
        padding: pc ? const EdgeInsets.fromLTRB(20, 12, 20, 4) : const EdgeInsets.fromLTRB(16, 12, 16, 2),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (t != null) ...[
              Semantics(
                button: true,
                label: nombre,
                child: Material(
                  color: kTinta,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: e.reproduciendo ? e.pausar : e.reproducir,
                    child: SizedBox.square(dimension: 52, child: CustomPaint(painter: _Dibujo(dibujo))),
                  ),
                ),
              ),
              const SizedBox(width: 16),
            ],
            Expanded(
              // Siempre el mismo alto: si creciera con cada texto, la escena saltaría.
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: MediaQuery.textScalerOf(context).scale(pc ? 48 : 84)),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(m.titulo, style: const TextStyle(color: kTinta, fontSize: 18, height: 1.2, fontWeight: FontWeight.w700)),
                  if (m.detalle.isNotEmpty) Text(m.detalle, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.3)),
                ]),
              ),
            ),
            if (t != null) ...[
              const SizedBox(width: 16),
              Text(timeOf(mira),
                  style: TextStyle(
                      color: kTinta, fontSize: pc ? 22 : 18, height: 1.2, fontWeight: FontWeight.w700, letterSpacing: -.4, fontFeatures: const [FontFeature.tabularFigures()])),
            ],
          ]),
          if (t != null)
            TweenAnimationBuilder<double>(
              tween: Tween(end: va),
              duration: suave ? kPasoRonda : Duration.zero,
              builder: (context, v, _) => SliderTheme(
                data: const SliderThemeData(
                  trackHeight: 8,
                  activeTrackColor: kTinta,
                  inactiveTrackColor: kLinea,
                  thumbShape: _Bola(),
                  overlayColor: Color(0x2214171B),
                  trackShape: _Barra(),
                ),
                child: SizedBox(
                  height: 44,
                  // La barra pone una capa suya encima de todo lo que la contiene. Sin este límite sería la pantalla entera, y en la
                  // web esa capa se queda con los toques del mapa.
                  child: Overlay.wrap(
                    clipBehavior: Clip.none,
                    child: Slider(value: v.clamp(0.0, 1.0), onChanged: e.moverRonda, semanticFormatterCallback: (x) => timeOf(t.$1.add(t.$2.difference(t.$1) * x))),
                  ),
                ),
              ),
            )
          else
            const SizedBox(height: 10),
        ]),
      ),
    );
  }
}

enum _Que { seguir, pausa, repetir }

class _Dibujo extends CustomPainter {
  const _Dibujo(this.que);
  final _Que que;
  @override
  void paint(Canvas c, Size s) {
    c.translate(s.width / 2 - 12, s.height / 2 - 12);
    final trazo = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    switch (que) {
      case _Que.seguir:
        c.drawPath(dibujo('M8 5l11 7-11 7z'), Paint()..color = Colors.white);
      case _Que.pausa:
        c.drawPath(dibujo('M8 5v14M16 5v14'), trazo..strokeWidth = 4);
      case _Que.repetir:
        c.drawArc(const Rect.fromLTWH(4, 4, 16, 16), 3.7, 5, false, trazo..strokeWidth = 2.2);
        c.drawPath(dibujo('M4 4v5h5'), trazo);
    }
  }

  @override
  bool shouldRepaint(_Dibujo o) => o.que != que;
}

class _Bola extends SliderComponentShape {
  const _Bola();
  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.square(26);
  @override
  void paint(PaintingContext context, Offset center,
      {required Animation<double> activationAnimation,
      required Animation<double> enableAnimation,
      required bool isDiscrete,
      required TextPainter labelPainter,
      required RenderBox parentBox,
      required SliderThemeData sliderTheme,
      required TextDirection textDirection,
      required double value,
      required double textScaleFactor,
      required Size sizeWithOverflow}) {
    context.canvas
      ..drawCircle(center, 13, Paint()..color = Reproductor.fondo)
      ..drawCircle(center, 9, Paint()..color = kTinta);
  }
}

/// La barra de lado a lado, sin la orilla que le deja Flutter.
class _Barra extends RoundedRectSliderTrackShape {
  const _Barra();
  @override
  Rect getPreferredRect({required RenderBox parentBox, Offset offset = Offset.zero, required SliderThemeData sliderTheme, bool isEnabled = false, bool isDiscrete = false}) =>
      Rect.fromLTWH(offset.dx, offset.dy + (parentBox.size.height - 8) / 2, parentBox.size.width, 8);
}
