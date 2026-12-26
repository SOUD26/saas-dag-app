import 'package:flutter/material.dart';

import '../util/clock.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_lugares.dart';
import 'vista_piezas.dart';
import 'vista_ronda.dart' show dosHoras, lasHoras;

// Dónde está un guarda según su teléfono: la frase que ayuda a decidir y sus datos (docs/disenos/ubicacion-real-del-guarda.md, "Mensajes").
// Aquí no se decide nada: la frase, hacia dónde iba y cómo falla la zona las contesta la base.

const kAyuda = 'Le ayuda a decidir. La alerta sigue igual.';

/// Lo que se dibuja de ese guarda en la escena. Nulo: no hay ubicación, queda lejos del sitio, o lo que se ve es un aviso de muestra.
/// Mientras se ve una ronda, la figura va por la ronda.
LugarVista? lugarEnMapa(VistaEstado e) {
  final s = e.sitio, g = e.guarda, l = e.lugar.valor, p = l?.donde;
  if (s == null || g == null || p == null || e.rondaElegida != null || e.edicion != null || s.muestraDe(g)?.aviso != null) return null;
  return alEditar(s, (p.lat, p.lng)) == null ? null : l;
}

/// Por qué no hay ubicación, y qué hacer. Nulo: la hay, o no toca decir nada.
String? sinUbicacionDe(LugarVista l, String nombre) => switch (l.estado) {
      EstadoLugar.cubre => 'Está cubriendo sin haber recibido el puesto. Su recorrido no se guarda.',
      EstadoLugar.sinVersion => 'Su teléfono no manda el recorrido. Necesita la versión nueva de la app.',
      EstadoLugar.sinAviso => '$nombre no ha aceptado el aviso de ubicación. Pídale que abra la app y toque Entendido.',
      EstadoLugar.sinLecturas => 'Todavía no hay ubicaciones de este turno.',
      EstadoLugar.ok || EstadoLugar.apagado || EstadoLugar.fueraDeTurno => null,
    };

/// De cuándo es la última ubicación y qué tan exacta es.
String ultimaUbicacion(LugarVista l) {
  final p = l.donde, buena = p == null ? null : '${fmtWhen(p.hora)}, margen de ${p.margen.round()} m. Es aproximado.';
  if (l.ubico && !l.falsa && buena != null) return buena;
  final que = l.falsa ? 'su teléfono dio una ubicación falsa' : 'el GPS no dio ubicación';
  return 'A ${lasHoras(l.hora!)} $que.${p == null ? '' : ' La última es de ${lasHoras(p.hora)}.'}';
}

String _gps(LugarVista l) => l.falsa
    ? 'Ubicación falsa'
    : !l.ubico
        ? 'No dio ubicación'
        : '${l.donde!.floja ? 'Malo' : 'Bueno'}, margen de ${l.donde!.margen.round()} m';

String? _internet(LugarVista l) {
  final compania = l.compania == null ? '' : ' (${l.compania})';
  return switch (l.internet) {
    null => null,
    InternetVista.con => 'Con internet${switch (l.barras) { null => '', 1 => ', 1 barra', final n => ', $n barras' }}$compania',
    InternetVista.sin => 'Sin internet$compania',
    InternetVista.noLlega => 'Tiene internet, pero no llegó$compania',
    InternetVista.apagado => 'Lo apagó en el teléfono, o puso modo avión',
  };
}

String _zona(LugarVista l) {
  String falla(String que, FallaZona f) => switch (f) {
        FallaZona.casiNunca => '$que casi nunca falla',
        FallaZona.aVeces => '$que a veces falla',
        FallaZona.seguido => '$que falla seguido',
        FallaZona.sinDatos => '$que, sin datos suficientes',
      };
  return l.fallaGps == FallaZona.sinDatos && l.fallaInternet == FallaZona.sinDatos
      ? 'Sin datos suficientes'
      : '${falla('El GPS', l.fallaGps)}. ${falla('El internet', l.fallaInternet)}';
}

String _haciaDonde(LugarVista l) {
  final t = l.hacia?.replaceFirst(RegExp('^hacia '), '');
  return t == null ? 'Dirección desconocida' : '${t[0].toUpperCase()}${t.substring(1)}';
}

class SuUbicacion extends StatelessWidget {
  const SuUbicacion(this.estado, this.sitio, this.guarda, {super.key});
  final VistaEstado estado;
  final SitioVista sitio;
  final GuardaVista guarda;

  @override
  Widget build(BuildContext context) {
    final l = estado.lugar.valor;
    if (l == null) return const SizedBox.shrink();
    final sin = sinUbicacionDe(l, guarda.nombre), hay = l.estado == EstadoLugar.ok;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (l.frase case final f?) _Frase(f),
      if (sin != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(sin, style: kApagadoEstilo)),
      if (hay) ...[
        Dato('Última ubicación', ultimaUbicacion(l)),
        if (l.donde != null) Dato('Iba hacia', _haciaDonde(l)),
        Dato('GPS', _gps(l)),
        if (_internet(l) case final t?) Dato('Internet', t),
        if (l.donde != null) Dato('Esta zona', _zona(l)),
        for (final t in [
          if (l.llego case final h?) 'Tomada sin internet a ${lasHoras(l.hora!)}. Llegó a ${lasHoras(h)}.',
          for (final (de, a) in l.apagados) 'De ${dosHoras(de, 'a', a)} tuvo el internet apagado en el teléfono.',
          if (l.donde != null) _enElMapa(l),
        ].nonNulls)
          Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: kChico)),
        const SizedBox(height: 8),
      ],
    ]);
  }

  /// Qué es cada cosa que se dibujó, o por qué no se dibujó.
  String? _enElMapa(LugarVista l) {
    if (estado.sinMapa) return null;
    if (!sitio.enMapa) return 'No sale en el mapa: ${sinUbicacion(leida: estado.conLugares).toLowerCase()}.';
    if (lugarEnMapa(estado) == null) return 'No sale en el mapa: queda lejos del sitio.';
    return 'En el mapa: el círculo es el margen de error${l.antes.isEmpty ? '' : '; los puntos, sus ubicaciones anteriores'}${l.rumbo == null ? '' : '; la flecha, hacia dónde iba'}.';
  }
}

/// La caja gris: lo primero que se lee.
class _Frase extends StatelessWidget {
  const _Frase(this.frase);
  final String frase;
  @override
  Widget build(BuildContext context) {
    final i = frase.indexOf('. '), primera = i < 0 ? frase : frase.substring(0, i + 1), resto = i < 0 ? '' : frase.substring(i + 2);
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(color: kSuave, borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(primera, style: const TextStyle(color: kTinta, fontSize: 19, height: 1.2, fontWeight: FontWeight.w700, letterSpacing: -.2)),
        if (resto.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(resto, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.3, fontWeight: FontWeight.w700))),
        const SizedBox(height: 5),
        const Text(kAyuda, style: kChico),
      ]),
    );
  }
}
