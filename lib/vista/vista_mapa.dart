import 'dart:convert';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../util/clock.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_mapa_stub.dart' if (dart.library.js_interop) 'vista_mapa_web.dart';

/// Lo que el mapa necesita saber, en palabras propias: el JavaScript (`vista_web/mapa.js`) no conoce los campos del servidor.
Map<String, Object?> datosDelMapa(VistaEstado e) {
  final s = e.sitio;
  final nombres = {for (final g in s?.guardas ?? const <GuardaVista>[]) g.id: g.nombre};
  return {
    // Otra fuente u otra empresa: el mapa vuelve a encuadrar todo.
    'encuadre': '${e.esEjemplo}/${e.quien?.nombre}/${e.empresa?.id}',
    'elegido': e.elegido,
    'completo': e.mapaCompleto,
    'sitios': [
      for (final x in e.sitios)
        if (x.enMapa)
          {
            'id': x.id,
            'nombre': x.nombre,
            'estado': x.palabra,
            'color': _css(x.color),
            'lat': x.lat,
            'lng': x.lng,
            'radio': x.radio,
            'guardas': [for (final g in x.guardas) iniciales(g.nombre)],
          },
    ],
    'puntos': [
      for (final p in e.ficha.puntos) {'nombre': p.nombre, 'lat': p.lat, 'lng': p.lng},
    ],
    'lecturas': [
      for (final p in e.ficha.lecturas)
        {
          'siglas': iniciales(nombres[p.guardaId] ?? 'Guarda'),
          'texto': '${nombres[p.guardaId] ?? 'Un guarda'} leyó ${p.nombre}${p.leido == null ? '' : ', ${fmtWhen(p.leido!)}'}',
          'lat': p.lat,
          'lng': p.lng,
        },
    ],
  };
}

String iniciales(String nombre) {
  final p = nombre.trim().split(RegExp(r'\s+')).where((x) => x.isNotEmpty).take(2);
  return p.isEmpty ? '?' : p.map((x) => x.characters.first.toUpperCase()).join();
}

String _css(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// El mapa 3D, o el aviso de que este equipo no pudo abrirlo. La lista nunca depende de él.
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
