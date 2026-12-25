import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../screens/supervisor/site_board.dart' show SiteLevel;
import '../theme.dart';
import '../util/clock.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_mapa_stub.dart' if (dart.library.js_interop) 'vista_mapa_web.dart';
import 'vista_piezas.dart' show atencion;
import 'vista_ronda.dart' show EstadoPunto, estadoDe, nombreDeRonda;

/// Lo que la escena necesita saber, en palabras propias: el JavaScript (`vista_web/mapa.js`) no conoce los campos del servidor
/// ni decide colores o palabras. El modelo de un sitio va aparte ([modelosDelMapa]): pesa, y casi nunca cambia. [fondo]: alto que tendría la escena con la ficha a la mitad (0 en la computadora).
Map<String, Object?> datosDelMapa(VistaEstado e, {bool pc = false, double fondo = 0}) {
  final nombres = {for (final g in e.sitio?.guardas ?? const <GuardaVista>[]) g.id: g.nombre};
  final uno = e.sitio, m = uno?.modelo, r = e.ronda;
  return {
    // Otra cuenta u otra empresa: la escena se vacía y se vuelve a encuadrar.
    'encuadre': '${e.quien?.nombre}/${e.empresa?.id}',
    'carga': e.cargas,
    'elegido': e.elegido,
    'guarda': e.guarda?.id,
    'marca': e.marca,
    'completo': e.mapaCompleto,
    'ciegos': e.ciegos,
    'pc': pc,
    'fondo': fondo,
    'titulo': uno == null ? 'Sitios' : uno.nombre,
    'subtitulo': r != null
        ? nombreDeRonda(e, r)
        : uno == null
        ? 'Toque un sitio'
        : m != null
            ? m.toque ?? 'Toque un guarda${m.conCamaras ? ', una cámara' : ''} o una entrada'
            : uno.guardas.isEmpty
                ? 'Nadie de turno'
                : 'Toque un guarda',
    // Con modelo, afuera solo queda quien no está en su plano; por qué, lo dice la ficha.
    'textoFila': m == null ? 'Los guardas van en fila, afuera: no se sabe en qué punto están.' : 'Afuera del sitio, o en un puesto sin marcar.',
    'ronda': r == null || uno == null ? null : _ronda(e, uno, r),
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
      for (final p in e.ficha.puntos) {'nombre': p.nombre, 'en': _en(uno, p), 'puesto': _puestoDe(uno, p)},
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

/// La ronda abierta en el momento que se mira: sus puntos, cada uno con su estado; en qué orden los leyó, y quién leyó el último.
Map<String, Object?> _ronda(VistaEstado e, SitioVista s, RondaVista r) {
  final puesto = {for (final p in e.ficha.puntos) p.id: _puestoDe(s, p)};
  final hasta = [for (final p in r.leidos) if (estadoDe(e, r, p) == EstadoPunto.leido) p], ultimo = hasta.lastOrNull;
  final quien = ultimo?.guardaId ?? r.guardaId ?? '';
  return {
    'id': r.id,
    'puntos': [
      for (final p in r.puntos)
        {
          'nombre': p.nombre,
          'en': _en(s, p),
          'puesto': puesto[p.id],
          'estado': estadoDe(e, r, p).name,
          'detalle': switch (estadoDe(e, r, p)) { EstadoPunto.leido => 'Leído, ${timeOf(p.leido!)}', EstadoPunto.falta => 'Falta', _ => p.porQueNo == null ? 'No lo leyó' : 'No contó' },
        },
    ],
    'leidos': [for (final p in hasta) r.puntos.indexOf(p)],
    'quien': quien,
    'nombre': e.nombreDe(quien) ?? 'Otro guarda',
    'hora': ultimo == null ? null : 'leyó, ${timeOf(ultimo.leido!)}',
  };
}

/// El modelo ya aceptado de cada sitio que lo tiene.
Map<String, String> modelosDelMapa(VistaEstado e) => {for (final s in e.sitios) if (s.modelo case final m?) s.id: m.escena};

String? _puestoDe(SitioVista? s, PuntoVista p) =>
    p.puestoId == null ? null : s?.guardas.where((g) => g.puestoId == p.puestoId).firstOrNull?.puesto;

List<double>? _en(SitioVista? s, PuntoVista p) => switch (s == null ? null : enMaqueta(s, p)) { (final x, final z) => [x, z], _ => null };

/// Metros del centro a la orilla de la base. El círculo del sitio la ocupa casi toda; uno muy chico no se agranda de más.
double alcance(SitioVista s) => s.radio.clamp(40, 1500) / .88;

/// Dónde va un punto en la maqueta de su sitio, en metros al este y al sur del centro; nulo si queda fuera de la base o no se
/// sabe dónde está el sitio. Es lo único que lo decide: la escena dibuja lo que esto da, y la ficha dice lo que no.
(double, double)? enMaqueta(SitioVista s, PuntoVista p) {
  if (!s.enMapa || !p.conLugar) return null;
  final x = (p.lng! - s.lng!) * 111320 * math.cos(s.lat! * math.pi / 180), z = (s.lat! - p.lat!) * 110540;
  return math.max(x.abs(), z.abs()) <= alcance(s) ? (x, z) : null;
}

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
String sinLugar(VistaEstado e) => e.conLugares
    ? 'Este sitio no tiene ubicación guardada, por eso su maqueta está vacía.'
    : 'No se pudo leer la ubicación de este sitio.';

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
