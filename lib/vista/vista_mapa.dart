import 'dart:convert';

import 'package:flutter/material.dart';

import '../screens/supervisor/site_board.dart' show SiteLevel;
import '../theme.dart';
import '../util/clock.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_mapa_stub.dart' if (dart.library.js_interop) 'vista_mapa_web.dart';

/// Lo que la escena necesita saber, en palabras propias: el JavaScript (`vista_web/mapa.js`) no conoce los campos del servidor
/// ni decide colores o palabras. Entradas, cámaras, el lugar de cada guarda y el recorrido solo existen en el ejemplo: con
/// staging no se manda nada de eso.
Map<String, Object?> datosDelMapa(VistaEstado e) {
  final nombres = {for (final g in e.sitio?.guardas ?? const <GuardaVista>[]) g.id: g.nombre};
  return {
    // Otra fuente u otra empresa: la escena se vacía y se vuelve a encuadrar.
    'encuadre': '${e.esEjemplo}/${e.quien?.nombre}/${e.empresa?.id}',
    'elegido': e.elegido,
    'guarda': e.guarda?.id,
    'completo': e.mapaCompleto,
    'sitios': [
      for (final x in e.sitios)
        {
          'id': x.id,
          'nombre': x.nombre,
          'estado': x.letrero,
          'color': _css(x.color),
          'tinta': switch (x.nivel) { SiteLevel.red => '#ffffff', SiteLevel.orange => _css(AppColors.ink), _ => null },
          if (e.esEjemplo) 'maqueta': x.id,
          if (x.enMapa) ...{'lat': x.lat, 'lng': x.lng, 'radio': x.radio} else 'nota': sinLugar(e),
          'guardas': [
            for (final g in x.guardas) {'id': g.id, 'nombre': g.nombre, 'puesto': g.puesto, 'color': _css(e.colorDe(g.id))},
          ],
        },
    ],
    'puntos': [
      for (final p in e.ficha.puntos) {'nombre': p.nombre, 'lat': p.lat, 'lng': p.lng},
    ],
    'lecturas': [
      for (final p in e.ficha.lecturas)
        {
          'hora': p.leido == null ? 'QR' : 'QR ${fmtWhen(p.leido!)}',
          'texto': '${nombres[p.guardaId] ?? 'Un guarda'} leyó ${p.nombre}${p.leido == null ? '' : ', ${fmtWhen(p.leido!)}'}',
          'color': _css(e.colorDe('${p.guardaId}')),
          'lat': p.lat,
          'lng': p.lng,
        },
    ],
    if (e.esEjemplo && e.guarda != null)
      'recorrido': [
        for (final p in e.ficha.leidasDe(e.guarda!.id).reversed) {'lat': p.lat, 'lng': p.lng},
      ],
  };
}

/// Por qué la maqueta de un sitio está vacía. Que la lectura fallara no es lo mismo que no tenerla.
String sinLugar(VistaEstado e) => e.conLugares
    ? 'Este sitio no tiene ubicación guardada, por eso su maqueta está vacía.'
    : 'No se pudo leer la ubicación de este sitio.';

String iniciales(String nombre) {
  final p = nombre.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).take(2);
  return p.isEmpty ? '?' : p.map((x) => x.characters.first.toUpperCase()).join();
}

String _css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// La escena 3D, o el aviso de que este equipo no pudo abrirlo. La lista nunca depende de él.
class MapaVista extends StatefulWidget {
  const MapaVista({super.key, required this.estado, required this.alFallar});
  final VistaEstado estado;
  final VoidCallback alFallar;

  @override
  State<MapaVista> createState() => _MapaVistaState();
}

class _MapaVistaState extends State<MapaVista> {
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.estado,
        builder: (context, _) => MapaPlataforma(
          datos: jsonEncode(datosDelMapa(widget.estado)),
          alTocar: widget.estado.elegir,
          alGuarda: widget.estado.elegirGuarda,
          alCompleto: widget.estado.ponerMapaCompleto,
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
