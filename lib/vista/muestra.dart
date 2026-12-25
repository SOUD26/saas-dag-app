import 'dart:ui' show Color;

// Lo que el diseño enseña y la base todavía no guarda (o esta vista no lee): entradas, cámaras, cuánto se vigila, señal exacta,
// batería, incidentes por persona. Solo los datos de ejemplo lo traen (`EjemploVista.muestra`); en un sitio de verdad es nulo y
// la pantalla dice qué falta. Así nada inventado puede aparecer junto a datos de staging.

enum TipoMarca {
  entrada('Entrada', Color(0xFF1A9A55)),
  salida('Salida', Color(0xFFE0222D)),
  ambas('Entrada y salida', Color(0xFF2F6FED)),
  camara('Cámara', Color(0xFF2B5FB3));

  const TipoMarca(this.nombre, this.color);
  final String nombre;
  final Color color;
}

/// Una entrada o una cámara, en el mismo orden que en `vista_web/maquetas.js`.
class MuestraMarca {
  const MuestraMarca(this.tipo, this.nombre, this.ve);
  final TipoMarca tipo;
  final String nombre;

  /// De una cámara, lo que alcanza a ver. De una entrada, la cámara que la ve.
  final String ve;
}

class MuestraIncidente {
  const MuestraIncidente(this.hora, this.texto, {this.cliente = true});
  final String hora;
  final String texto;
  final bool cliente; // si el cliente lo ve
}

class MuestraAviso {
  const MuestraAviso(this.corto, this.titulo, this.detalle, this.falta);
  final String corto; // "Fuera del puesto, 7 min"
  final String titulo;
  final String detalle;
  final String falta; // qué falta que alguien haga
}

class MuestraPersona {
  const MuestraPersona({
    required this.color,
    required this.tez,
    this.trenzas = false,
    required this.desde,
    this.donde = 'En su puesto',
    required this.senal,
    required this.bateria,
    this.camara = 'Ninguna',
    this.faltas = 0,
    this.documentos = 'Al día',
    this.aviso,
    this.nota,
    this.recorrido,
    this.puntos = const [],
    this.incidentes = const [],
  });

  final Color color;
  final Color tez;
  final bool trenzas;
  final String desde;
  final String donde;
  final String senal;
  final int bateria;
  final String camara;
  final int faltas;
  final String documentos;
  final MuestraAviso? aviso;
  final String? nota;
  final String? recorrido; // "6 puntos, 190 m, unos 3 min caminando"
  final List<(String nombre, String detalle)> puntos;
  final List<MuestraIncidente> incidentes;
}

class MuestraSitio {
  const MuestraSitio({
    required this.corto,
    required this.cubiertos,
    required this.puestos,
    this.alertas = 'Ninguna',
    this.rondas = 'Sin rondas',
    required this.ingresos,
    required this.vigila,
    required this.marcas,
    this.sinCamara,
  });

  final String corto;
  final int cubiertos;
  final int puestos;
  final String alertas;
  final String rondas;
  final String ingresos;

  /// Porcentajes de las calles: con cámara, solo con ronda, punto ciego. Salen de la geometría de `vista_web/maquetas.js`
  /// (`puntosCiegos`, en `mapa.js`); `e2e/vista.js` comprueba que coincidan.
  final (int, int, int) vigila;
  final List<MuestraMarca> marcas;
  final String? sinCamara;

  String get cuantos => '$cubiertos de $puestos';
}

class MuestraVista {
  const MuestraVista({required this.supervisor, required this.sitios, required this.personas});
  final String supervisor;

  /// Por id, en el orden en que se enseñan.
  final Map<String, MuestraSitio> sitios;
  final Map<String, MuestraPersona> personas;
}
