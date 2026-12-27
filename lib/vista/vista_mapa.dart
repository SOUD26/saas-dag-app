import 'dart:convert';

import 'package:flutter/material.dart';

import '../screens/supervisor/site_board.dart' show SiteLevel;
import '../theme.dart';
import '../util/clock.dart';
import 'vista_borrador.dart';
import 'vista_camino.dart';
import 'vista_datos.dart';
import 'vista_edicion.dart';
import 'vista_edicion_contorno.dart';
import 'vista_edicion_marcas.dart';
import 'vista_estado.dart';
import 'vista_lugar.dart' show lugarEnMapa;
import 'vista_lugares.dart';
import 'vista_marcas.dart' show kAlcanceMayor, kAlcanceMenor;
import 'vista_modelo.dart' show Lugar;
import 'vista_mapa_stub.dart' if (dart.library.js_interop) 'vista_mapa_web.dart';
import 'vista_piezas.dart' show atencion;
import 'vista_ronda.dart' show EstadoPunto, caminado, estadoDe, nombreDeRonda;

/// Lo que la escena necesita saber, en palabras propias: el JavaScript (`vista_web/mapa.js`) no conoce los campos del servidor
/// ni decide colores o palabras. El modelo de un sitio va aparte ([modelosDelMapa]): pesa, y casi nunca cambia. [fondo]: alto que tendría la escena con la ficha a la mitad (0 en la computadora).
Map<String, Object?> datosDelMapa(VistaEstado e, {bool pc = false, double fondo = 0}) {
  final nombres = {for (final g in e.sitio?.guardas ?? const <GuardaVista>[]) g.id: g.nombre};
  final uno = e.sitio, m = uno?.modelo, r = e.ronda, x = e.edicion;
  return {
    // Otra cuenta u otra empresa: la escena se vacía y se vuelve a encuadrar.
    'encuadre': '${e.quien?.nombre}/${e.empresa?.id}',
    'carga': e.cargas,
    'elegido': e.elegido,
    'guarda': e.guarda?.id,
    'marca': e.marcaElegida,
    'completo': e.mapaCompleto,
    'ciegos': e.ciegos,
    'pc': pc,
    'fondo': fondo,
    'titulo': uno == null ? 'Sitios' : uno.nombre,
    'subtitulo': x != null
        ? _editandoQue(x)
        : r != null
        ? nombreDeRonda(r)
        : uno == null
        ? 'Toque un sitio'
        : m?.toque ?? _queTocar(uno, marcasEnMaqueta(uno, e.marcas ?? const []).keys),
    // Con modelo, afuera solo queda quien no está en su plano; por qué, lo dice la ficha.
    'textoFila': m == null ? 'Los guardas van en fila, afuera: no se sabe en qué punto están.' : 'Afuera del sitio, o en un puesto sin marcar.',
    'ronda': r == null || uno == null || x != null ? null : _ronda(e, uno, r),
    'lugar': uno == null ? null : _lugar(e, uno),
    'recorrido': uno == null || r != null ? null : _recorrido(e, uno),
    // [de]: qué recorrido es. Al cambiar, la escena lo encuadra; al poner o mover un punto, no se mueve.
    'editando': x == null
        ? null
        : {
            'de': switch (x) { EdicionRecorridos(lista: true, :final puesto) => 'edita ${puesto ?? 'todo'}', EdicionMarcas() => 'edita marcas', EdicionContorno() => 'edita contorno', _ => 'edita ' },
            'marcas': x is EdicionMarcas,
            'poniendo': x.poniendo && x.editable,
            'mueve': x.editable,
            'elegido': x.elegido,
            if (x is EdicionMarcas) 'alcance': const [kAlcanceMenor, kAlcanceMayor],
            // Las esquinas van numeradas: e0, e1… y la mitad del lado que sale de cada una, m0, m1…
            if (x is EdicionContorno) ...{'contorno': true, 'cierra': x.sePuedeCerrar, 'mala': x.mala, 'fuera': [for (final f in x.fuera) '${f.que} ${f.id}']},
          },
    'contorno': uno == null || (e.contorno == null && x is! EdicionContorno)
        ? null
        : {
            'esquinas': [for (final p in e.contorno?.esquinas ?? const <(double, double)>[]) _par(metrosDesde(uno, p))].nonNulls.toList(),
            'cerrado': e.contorno?.cerrada ?? false,
            'radio': uno.enMapa ? uno.radio : null,
          },
    'marcas': [
      if (uno != null)
        for (final MapEntry(key: q, value: en) in marcasEnMaqueta(uno, e.marcas ?? const []).entries)
          {'id': q.id, 'tipo': q.tipo.name, 'nombre': q.nombre, 'en': _par(en), 'rumbo': q.rumbo, 'alcance': q.alcance},
    ],
    'sitios': [
      for (final x in e.sitios)
        {
          'id': x.id,
          'nombre': x.nombre,
          'estado': x.letrero,
          'tono': _css(atencion(x.nivel)?.$1 ?? x.color),
          'tinta': switch (atencion(x.nivel)) { final a? => _css(a.$2), _ => null },
          'modelo': x.modelo != null,
          if (x.enMapa) ...{'lat': x.lat, 'lng': x.lng, 'radio': x.radio, 'alcance': alcance(x)},
          'guardas': [
            for (final g in x.guardas)
              {
                'id': g.id,
                'nombre': g.nombre,
                'puesto': g.puesto,
                'color': _css(e.colorDe(g.id)),
                if (x.id == e.elegido && e.estaFuera(g)) 'fuera': true,
                if (x.muestraDe(g)?.aviso case final a?)
                  'aviso': {'en': [a.en.$1, a.en.$2], 'texto': a.corto, 'tono': _css(atencion(SiteLevel.orange)!.$1), 'tinta': _css(atencion(SiteLevel.orange)!.$2)},
              },
          ],
        },
    ],
    'puntos': [
      for (final p in e.ficha.puntos)
        {'id': p.id, 'nombre': p.nombre, 'en': x is EdicionContorno && uno != null ? _par(alEditar(uno, (p.lat, p.lng))) : _en(uno, p)},
    ],
    'lecturas': [
      for (final p in e.ficha.lecturas)
        {
          'hora': p.leido == null ? 'QR' : 'QR ${fmtWhen(p.leido!)}',
          'texto': '${nombres[p.guardaId] ?? 'Un guarda'} leyó ${p.nombre}${p.leido == null ? '' : ', ${fmtWhen(p.leido!)}'}',
          'color': _css(e.colorDe('${p.guardaId}')),
          'en': _en(uno, p),
        },
    ],
  };
}

/// "Toque un guarda, una cámara o una entrada": lo que hay en ese sitio.
String _queTocar(SitioVista s, Iterable<MarcaEditada> marcas) {
  final hay = [
    if (s.guardas.isNotEmpty) 'un guarda',
    if (marcas.any((q) => q.esCamara)) 'una cámara',
    if (marcas.any((q) => !q.esCamara)) 'una entrada',
  ];
  if (hay.isEmpty) return 'Nadie de turno';
  final ultimo = hay.removeLast();
  return 'Toque ${hay.isEmpty ? '' : '${hay.join(', ')} o '}$ultimo';
}

String _editandoQue(Edicion x) => switch (x) {
      EdicionMarcas(:final tipo?) => 'Toque el mapa para poner la ${tipo.nombre.toLowerCase()}',
      EdicionMarcas() => 'Editando entradas y cámaras',
      EdicionContorno() => x.poniendo ? 'Toque el mapa para poner las esquinas' : 'Editando el contorno',
      _ => x.poniendo ? 'Toque el mapa para poner puntos' : 'Editando recorridos',
    };

/// El recorrido que se está editando, o el del puesto del guarda elegido: sus puntos en su orden, y por dónde pasa la línea.
Map<String, Object?>? _recorrido(VistaEstado e, SitioVista s) {
  if (e.edicion is EdicionMarcas || e.edicion is EdicionContorno) return null;
  final x = e.edicion as EdicionRecorridos?, g = e.guarda;
  if (x == null && (g == null || s.modelo == null || lugarEnMapa(e)?.fuera == true)) return null; // si se fue, importa dónde está
  final puntos = x != null ? [for (final p in x.recorrido) puntoDe(p)] : e.ficha.puntosDe(g!);
  if (puntos.isEmpty) return null;
  final quien = x == null ? g : s.guardas.where((q) => q.puestoId == x.puesto).firstOrNull;
  final en = [for (final p in puntos) x == null ? enMaqueta(s, p) : alEditar(s, (p.lat, p.lng))];
  return {
    'color': _css(quien == null ? kTintes[4] : e.colorDe(quien.id)),
    'puntos': [for (final (i, p) in puntos.indexed) {'id': p.id, 'nombre': p.nombre, 'en': _par(en[i])}],
    'camino': [for (final q in Caminos.de(s.modelo).porTodos([...en.nonNulls])) _par(q)],
  };
}

List<double>? _par(Lugar? p) => p == null ? null : [(p.$1 * 100).roundToDouble() / 100, (p.$2 * 100).roundToDouble() / 100];

PuntoVista puntoDe(PuntoEditado p) => PuntoVista(id: p.id, nombre: p.nombre, lat: p.lat, lng: p.lng, puestoId: p.puestoId);

/// "7 puntos, 660 m, unos 10 min caminando": lo que se camina por la línea que dibuja la escena.
String textoRecorrido(SitioVista s, List<PuntoVista> puntos) => Caminos.de(s.modelo).texto([...puntos.map((p) => metrosDesde(s, (p.lat, p.lng))).nonNulls], puntos.length);

/// Dónde está el guarda elegido: su última ubicación con su margen, las de antes y hacia dónde iba.
Map<String, Object?>? _lugar(VistaEstado e, SitioVista s) {
  final l = lugarEnMapa(e), p = l?.donde;
  if (l == null || p == null) return null;
  return {
    'guarda': e.guarda!.id,
    'en': _pisada(s, p),
    'margen': p.margen,
    'antes': [for (final a in l.antes) _pisada(s, a)].nonNulls.toList(),
    'rumbo': l.rumbo,
  };
}

List<double>? _pisada(SitioVista s, Pisada p) => _par(alEditar(s, (p.lat, p.lng)));

/// Por dónde iba hasta el momento que se mira: rayas seguidas, y aparte cada rato sin lecturas. De una persona a la que la relevó no hay
/// línea.
List<Map<String, Object?>> _camino(SitioVista s, List<({Pisada paso, bool corte})> van) {
  final l = <Map<String, Object?>>[];
  var via = <List<double>>[];
  for (final (:paso, :corte) in van) {
    final en = _pisada(s, paso)!;
    if (corte) {
      l.addAll([
        {'via': via, 'hueco': false},
        {'via': [via.last, en], 'hueco': true},
      ]);
      via = [];
    }
    via.add(en);
  }
  return [...l, {'via': via, 'hueco': false}];
}

/// La ronda abierta en el momento que se mira: sus puntos, cada uno con su estado; en qué orden los leyó, y quién leyó el último.
Map<String, Object?> _ronda(VistaEstado e, SitioVista s, RondaVista r) {
  final hasta = [for (final p in r.leidos) if (estadoDe(e, r, p) == EstadoPunto.leido) p], ultimo = hasta.lastOrNull;
  final tramos = caminado(e);
  final (va, van) = tramos?.lastOrNull ?? (null, null);
  final quien = va?.guardaId ?? ultimo?.guardaId ?? r.guardaId ?? '';
  final puestos = [...hasta.map((p) => enMaqueta(s, p)).nonNulls], caminos = Caminos.de(s.modelo);
  return {
    'id': r.id,
    'puntos': [
      for (final p in r.puntos)
        {
          'nombre': p.nombre,
          'en': _en(s, p),
          'estado': estadoDe(e, r, p).name,
          'detalle': switch (estadoDe(e, r, p)) { EstadoPunto.leido => 'Leído, ${timeOf(p.leido!)}', EstadoPunto.falta => 'Falta', _ => p.porQueNo == null ? 'No lo leyó' : 'No contó' },
        },
    ],
    'leidos': [for (final p in hasta) r.puntos.indexOf(p)],
    // De cada lectura a la siguiente, entre las que salen en la maqueta.
    'vias': [for (var i = 1; i < puestos.length; i++) [for (final q in caminos.entre(puestos[i - 1], puestos[i])) _par(q)]],
    // Por dónde caminó de verdad. Nulo: no se guardó, y se unen los puntos.
    'camino': tramos == null ? null : [for (final (_, van) in tramos) ..._camino(s, van)],
    'quien': quien,
    'nombre': va?.nombre ?? e.nombreDe(quien) ?? 'Otro guarda',
    'hora': van != null
        ? 'aquí, ${timeOf(van.last.paso.hora)}'
        : ultimo == null
        ? null
        : 'leyó, ${timeOf(ultimo.leido!)}',
  };
}

/// El modelo ya aceptado de cada sitio que lo tiene.
Map<String, String> modelosDelMapa(VistaEstado e) => {for (final s in e.sitios) if (s.modelo case final m?) s.id: m.escena};

List<double>? _en(SitioVista? s, PuntoVista p) => _par(s == null ? null : enMaqueta(s, p));

/// Cuántos puntos de ronda hay y cuáles no salen en la maqueta.
String textoPuntos(SitioVista s, List<PuntoVista> puntos) {
  final n = puntos.length, hay = '$n punto${n == 1 ? '' : 's'} con ubicación';
  if (!s.enMapa) return '$hay. Sin la ubicación del sitio no se pueden poner en la maqueta.';
  final fuera = [for (final p in puntos) if (enMaqueta(s, p) == null) p.nombre], k = fuera.length;
  if (k == 0) return '$hay, con su número en la maqueta.';
  final cuales = '${fuera.take(3).join(', ')}${k > 3 ? ' y ${k - 3} más' : ''}';
  return '$hay. ${k == n ? 'Ninguno sale' : k == 1 ? '1 no sale' : '$k no salen'} en la maqueta porque ${k == 1 ? 'queda' : 'quedan'} lejos del centro del sitio: $cuales.';
}

/// Por qué la maqueta de un sitio está vacía. Que la lectura fallara no es lo mismo que no tenerla.
String sinLugar(VistaEstado e) => '${sinUbicacion(leida: e.conLugares)}${e.conLugares ? ', por eso su maqueta está vacía' : ''}.';

String _css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// La escena 3D, o el aviso de que este equipo no pudo abrirlo. La lista nunca depende de él.
class MapaVista extends StatefulWidget {
  const MapaVista({super.key, required this.estado, required this.alFallar, this.pc = false, this.fondo = 0});
  final VistaEstado estado;
  final bool pc;
  final double fondo;
  final VoidCallback alFallar;

  @override
  State<MapaVista> createState() => _MapaVistaState();
}

class _MapaVistaState extends State<MapaVista> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.estado,
        builder: (context, _) => MapaPlataforma(
          modelos: modelosDelMapa(widget.estado),
          datos: jsonEncode(datosDelMapa(widget.estado, pc: widget.pc, fondo: widget.fondo)),
          avisar: widget.estado.tocado,
          alFallar: widget.alFallar,
        ),
      );
}

class SinMapa extends StatelessWidget {
  const SinMapa({super.key});
  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(20),
        child: Row(children: [
          Icon(Icons.map_outlined, color: AppColors.muted),
          SizedBox(width: 12),
          Expanded(
            child: Text('Este equipo no pudo abrir el mapa. La lista de sitios sigue completa.',
                style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}
