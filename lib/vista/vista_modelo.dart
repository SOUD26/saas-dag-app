import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Color;

// El modelo 3D de un sitio (`sites.survey.modelo`, docs/disenos/vista-sitios-modelados.md). Quién decide si sirve es
// [ModeloSitio.leer], y nadie más: la ficha usa su resultado y la escena recibe solo lo que él aceptó.

const kTopeBytes = 200 * 1024, kTopePiezas = 4000, kTopeMetros = 2000.0, kTopeLetras = 120, kTopeNota = 600;

/// Por qué un sitio no se ve con su modelo. Con cualquiera se ven los edificios del mapa público.
enum FallaModelo {
  noCargo('No se pudo cargar el modelo de este sitio. Se vuelve a pedir solo cada minuto.'),
  incompleto('El modelo de este sitio está incompleto. Se ven los edificios del mapa público.'),
  grande('El modelo de este sitio es demasiado grande. Se ven los edificios del mapa público.'),
  borrado('El modelo de este sitio ya no está en la base. Se ven los edificios del mapa público.');

  const FallaModelo(this.texto);
  final String texto;
}

/// Lanza esto [ModeloSitio.leer] cuando el modelo no sirve.
class ModeloMalo implements Exception {
  const ModeloMalo(this.falla, this.donde);
  final FallaModelo falla;
  final String donde;
  @override
  String toString() => 'Modelo ${falla.name}: $donde';
}

enum TipoMarca {
  entrada('Entrada', Color(0xFF1A9A55)),
  salida('Salida', Color(0xFFE0222D)),
  ambas('Entrada y salida', Color(0xFF2F6FED)),
  camara('Cámara', Color(0xFF2B5FB3));

  const TipoMarca(this.nombre, this.color);
  final String nombre;
  final Color color;
}

/// Una entrada o una cámara, en el orden en que la escena las numera.
class MarcaSitio {
  const MarcaSitio(this.tipo, this.nombre, this.ve);
  final TipoMarca tipo;
  final String nombre;

  /// De una cámara, lo que alcanza a ver. De una entrada, la cámara que la ve.
  final List<String> ve;
}

/// Un lugar del sitio en metros: al este y al sur.
typedef Lugar = (double, double);

/// Una casa o una nave vista desde arriba: su centro, su ancho, su fondo y su giro.
typedef Planta = ({Lugar centro, double ancho, double fondo, double giro});

/// El sitio visto desde arriba, en metros del modelo: por dónde se camina, qué estorba y hasta dónde llega el terreno.
class PlanoSitio {
  const PlanoSitio({required this.origen, required this.giro, required this.calles, required this.edificios, required this.caja});

  /// Dónde está el pin del sitio, y cuánto está girado el modelo respecto al norte.
  final Lugar origen;
  final double giro;

  /// Las calles de adentro y el puente.
  final List<List<Lugar>> calles;
  final List<Planta> edificios;
  final ({double x0, double x1, double z0, double z1}) caja;

  /// De metros al este y al sur del pin, al modelo. La escena hace la misma cuenta para dibujar (`desdePin`, en `vista_web/modelo.js`).
  Lugar dePin(Lugar p) {
    final s = math.sin(giro), c = math.cos(giro);
    return (origen.$1 + p.$1 * c + p.$2 * s, origen.$2 + p.$2 * c - p.$1 * s);
  }

  /// Y de vuelta.
  Lugar aPin(Lugar m) {
    final s = math.sin(giro), c = math.cos(giro), a = m.$1 - origen.$1, b = m.$2 - origen.$2;
    return (a * c - b * s, a * s + b * c);
  }

  /// Cae sobre el terreno dibujado.
  bool adentro(Lugar m) => m.$1 >= caja.x0 && m.$1 <= caja.x1 && m.$2 >= caja.z0 && m.$2 <= caja.z1;
}

/// Un aviso inventado, para enseñar cómo se vería. Siempre dice que es de muestra.
class AvisoDeMuestra {
  const AvisoDeMuestra({required String corto, required this.titulo, required this.detalle, required this.falta, required this.donde, required this.minutos, required this.en})
      : corto = '$corto (de muestra)';
  final String corto;
  final String titulo;
  final String detalle;
  final String falta;
  final String donde;
  final int minutos;
  final (double, double) en; // dónde se dibuja, en metros del modelo
}

/// Lo que se enseña de quien esté en un puesto y la vista todavía no lee de la base.
class PuestoDeMuestra {
  const PuestoDeMuestra({required this.color, required this.tez, this.faltas = 0, this.documentos = 'Al día', this.aviso});
  final Color color;
  final Color tez;
  final int faltas;
  final String documentos;
  final AvisoDeMuestra? aviso;
}

class MuestraSitio {
  const MuestraSitio({this.supervisor, this.ingresos, this.puestos = const {}});
  final String? supervisor;
  final String? ingresos;
  final Map<String, PuestoDeMuestra> puestos;
}

class ModeloSitio {
  const ModeloSitio._({
    required this.escena,
    required this.marcas,
    required this.sinCamaras,
    required this.puestos,
    required this.zonas,
    required this.plano,
    required this.medidas,
    required this.nota,
    required this.fuente,
    required this.toque,
    required this.muestra,
  });

  /// Lo que se le manda a la escena: el modelo reescrito, solo con lo que aquí se entendió. No lleva lo de muestra.
  final String escena;
  final List<MarcaSitio> marcas;

  /// El modelo dice que no hay. No es lo mismo que no haberlas marcado.
  final bool sinCamaras;
  final Set<String> puestos;

  /// Los nombres de sus zonas, en el orden en que se recorren.
  final Set<String> zonas;
  final PlanoSitio plano;
  final List<(String, String)> medidas;
  final String? nota;
  final String? fuente; // de quién son las calles y las casas
  final String? toque; // qué se puede tocar

  /// Nulo fuera de la empresa Demo.
  final MuestraSitio? muestra;

  bool get conCamaras => marcas.any((m) => m.tipo == TipoMarca.camara);

  /// La cámara que mira a ese puesto. Nulo: ninguna.
  String? camaraDe(String puesto) {
    final n = [for (final m in marcas) if (m.tipo == TipoMarca.camara && m.ve.contains(puesto)) m.nombre];
    return n.isEmpty ? null : n.join(', ');
  }

  /// Lo de `muestra` solo se lee si el sitio es de la empresa Demo ([demo]); en otra ni se mira, aunque venga y esté mal escrito.
  ///
  /// Nulo si el sitio no tiene modelo. Lanza [ModeloMalo] si tiene uno que no se puede dibujar entero: a medias engañaría.
  static ModeloSitio? leer(Object? crudo, {required bool demo}) {
    if (crudo == null) return null;
    if (utf8.encode(jsonEncode(crudo)).length > kTopeBytes) throw const ModeloMalo(FallaModelo.grande, 'pesa de más');
    return _Lector(crudo, demo).leer();
  }
}

const _materiales = {
  'lote', 'lote2', 'via', 'cemento', 'muro', 'block', 'pared', 'techo', 'casa', 'casa2', 'hueco', 'verde', 'agua', //
  'azul', 'azul2', 'claro', 'lamina', 'orilla', 'porton', 'arbol', 'linea', 'cancha',
};

class _Lector {
  _Lector(this.crudo, this.demo);
  final Object crudo;
  final bool demo;
  double _ox = 0, _oz = 0;
  int _piezas = 0;

  Never _mal(String donde) => throw ModeloMalo(FallaModelo.incompleto, donde);

  void _cuenta() {
    if (++_piezas > kTopePiezas) throw const ModeloMalo(FallaModelo.grande, 'tiene piezas de más');
  }

  Map _mapa(Object? v, String en) => v is Map ? v : _mal(en);
  List _lista(Object? v, String en, {int min = 0, int? son}) {
    final l = v == null && min == 0 && son == null ? const [] : v;
    return l is List && l.length >= min && (son == null || l.length == son) ? l : _mal(en);
  }

  double _n(Object? v, String en, [double min = -kTopeMetros, double max = kTopeMetros]) =>
      v is num && v.isFinite && v >= min && v <= max ? v.toDouble() : _mal(en);
  double _medida(Object? v, String en) => _n(v, en, .001);
  double _giro(Object? v, String en) => v == null ? 0 : _n(v, en, -7, 7);

  String _texto(Object? v, String en, [int max = kTopeLetras]) => v is String && v.trim().isNotEmpty && v.length <= max ? v.trim() : _mal(en);
  String? _siHay(Object? v, String en, [int max = kTopeLetras]) => v == null ? null : _texto(v, en, max);
  String _material(Object? v, String en) => _materiales.contains(v) ? v! as String : _mal('$en: material');

  /// Un lugar del sitio: nada queda a más de 2 km del pin.
  List<double> _en(Object? x, Object? z, String en) {
    final a = _n(x, en, -2 * kTopeMetros, 2 * kTopeMetros), b = _n(z, en, -2 * kTopeMetros, 2 * kTopeMetros);
    return math.sqrt(math.pow(a - _ox, 2) + math.pow(b - _oz, 2)) <= kTopeMetros ? [a, b] : _mal('$en: a más de 2 km');
  }

  List<List<double>> _camino(Object? v, String en, {int min = 2}) => [
        for (final p in _lista(v, en, min: min))
          () {
            _cuenta();
            final l = _lista(p, en, son: 2);
            return _en(l[0], l[1], en);
          }(),
      ];

  /// Una lista de piezas, cada una con su lector.
  List<T> _cada<T>(Object? v, String en, T Function(Object? p) una) => [
        for (final p in _lista(v, en))
          () {
            _cuenta();
            return una(p);
          }(),
      ];

  ModeloSitio leer() {
    final m = _mapa(crudo, 'modelo');
    if (m['version'] != 1) _mal('version');
    final o = _mapa(m['origen'], 'origen');
    _ox = _n(o['x'], 'origen');
    _oz = _n(o['z'], 'origen');
    final centro = _lista(m['centro'], 'centro', son: 2);
    final suelo = _cada(m['suelo'], 'suelo', (p) {
      final s = _mapa(p, 'suelo');
      return {'borde': _camino(s['borde'], 'suelo', min: 3), 'material': _material(s['material'], 'suelo'), 'alto': _n(s['alto'] ?? 0, 'suelo', 0, 20)};
    });
    if (suelo.isEmpty) _mal('suelo');
    List<Object> via(Object? p) {
      final l = _lista(p, 'calles', son: 2);
      return [_medida(l[0], 'calles'), _camino(l[1], 'calles')];
    }

    final marcas = _cada(m['marcas'], 'marcas', _marca);
    final puestos = {
      for (final p in _mapa(m['puestos'] ?? const {}, 'puestos').entries)
        _texto(p.key, 'puestos'): () {
          final l = _lista(p.value, 'puestos', son: 2);
          return _en(l[0], l[1], 'puestos');
        }(),
    };
    final rutas = [
      for (final r in _mapa(m['recorridos'] ?? const {}, 'recorridos').values)
        if (_ruta(_mapa(r, 'recorridos')) case final ruta?) ruta,
    ];
    final medidas = _mapa(m['medidas'] ?? const {}, 'medidas');
    final puente = m['puente'] == null ? null : _mapa(m['puente'], 'puente');
    final sinCamaras = switch (m['camaras']) { null => false, 'no tiene' => true, _ => _mal('camaras') };
    if (sinCamaras && marcas.any((x) => x.$1.tipo == TipoMarca.camara)) _mal('camaras');
    final zonas = _cada(m['zonas'], 'zonas', (p) {
      final l = _lista(p, 'zonas', son: 5);
      return [_texto(l[0], 'zonas'), ..._en(l[1], l[2], 'zonas'), _medida(l[3], 'zonas'), _medida(l[4], 'zonas')];
    });
    final escena = <String, Object?>{
      'origen': {'x': _ox, 'z': _oz, 'giro': _giro(o['giro'], 'origen')},
      'centro': _en(centro[0], centro[1], 'centro'),
      'vista': _vista(_mapa(m['vista'], 'vista')),
      'suelo': suelo,
      'calles': _cada(m['calles'], 'calles', via),
      'afuera': _cada(m['afuera'], 'afuera', via),
      'redondos': _cada(m['redondos'], 'redondos', (p) {
        final l = _lista(p, 'redondos', son: 5);
        return [..._en(l[0], l[1], 'redondos'), _medida(l[2], 'redondos'), _medida(l[3], 'redondos'), _material(l[4], 'redondos')];
      }),
      'arboles': _camino(m['arboles'], 'arboles', min: 0),
      'casas': _cada(m['casas'], 'casas', (p) {
        final l = _lista(p, 'casas', son: 5);
        return [..._en(l[0], l[1], 'casas'), _medida(l[2], 'casas'), _medida(l[3], 'casas'), _giro(l[4], 'casas')];
      }),
      'naves': _cada(m['naves'], 'naves', (p) {
        final n = _mapa(p, 'naves'), en = _en(n['x'], n['z'], 'naves'), hombro = _medida(n['hombro'], 'naves');
        return {
          'x': en[0],
          'z': en[1],
          for (final k in const ['ancho', 'largo']) k: _medida(n[k], 'naves'),
          'hombro': hombro,
          'punta': _n(n['punta'], 'naves', hombro, 200),
          'zocalo': _n(n['zocalo'] ?? 0, 'naves', 0, hombro),
          'giro': _giro(n['giro'], 'naves'),
          'claros': [
            for (final c in _lista(n['claros'], 'naves'))
              () {
                final l = _lista(c, 'naves', son: 2);
                return [_n(l[0], 'naves', -1, 1), _n(l[1], 'naves')];
              }(),
          ],
        };
      }),
      'muros': _cada(m['muros'], 'muros', (p) {
        final n = _mapa(p, 'muros');
        return {
          'camino': _camino(n['camino'], 'muros'),
          'alto': _medida(n['alto'], 'muros'),
          'grueso': _medida(n['grueso'], 'muros'),
          'material': _material(n['material'], 'muros'),
        };
      }),
      'huecos': _cada(m['huecos'], 'huecos', (p) {
        final l = _lista(p, 'huecos', son: 3);
        return [..._en(l[0], l[1], 'huecos'), _medida(l[2], 'huecos')];
      }),
      'puente': puente == null ? null : {'camino': _camino(puente['camino'], 'puente'), 'ancho': _medida(puente['ancho'], 'puente')},
      'portones': _cada(m['portones'], 'portones', (p) {
        final l = _lista(p, 'portones', son: 4);
        return [..._en(l[0], l[1], 'portones'), _medida(l[2], 'portones'), _giro(l[3], 'portones')];
      }),
      'piezas': _cada(m['piezas'], 'piezas', (p) {
        final l = _lista(p, 'piezas', min: 7);
        if (l.length > 8) _mal('piezas');
        return [
          ..._en(l[0], l[1], 'piezas'),
          for (var i = 2; i < 5; i++) _medida(l[i], 'piezas'),
          _material(l[5], 'piezas'),
          _n(l[6], 'piezas', 0, 200),
          _giro(l.elementAtOrNull(7), 'piezas'),
        ];
      }),
      'marcas': [for (final x in marcas) x.$2],
      'sinCamaras': sinCamaras,
      'puestos': puestos,
      'rutas': rutas,
      'credito': _siHay(m['credito'], 'credito'),
      'zonas': zonas,
    };
    return ModeloSitio._(
      escena: jsonEncode(escena),
      marcas: [for (final x in marcas) x.$1],
      sinCamaras: sinCamaras,
      puestos: {...puestos.keys},
      zonas: {for (final z in zonas) z.first as String},
      plano: _plano(escena),
      medidas: [
        for (final d in _lista(medidas['datos'], 'medidas'))
          () {
            _cuenta();
            final l = _lista(d, 'medidas', son: 2);
            return (_texto(l[0], 'medidas'), _texto(l[1], 'medidas'));
          }(),
      ],
      nota: _siHay(medidas['nota'], 'medidas', kTopeNota),
      fuente: _siHay(m['fuente'], 'fuente', kTopeNota),
      toque: _siHay(m['toque'], 'toque'),
      muestra: !demo || m['muestra'] == null ? null : _muestra(_mapa(m['muestra'], 'muestra')),
    );
  }

  (MarcaSitio, Map<String, Object?>) _marca(Object? p) {
    final q = _mapa(p, 'marcas'), en = _en(q['x'], q['z'], 'marcas');
    final tipo = TipoMarca.values.asNameMap()[q['tipo']] ?? _mal('marcas: tipo'), nombre = _texto(q['nombre'], 'marcas');
    return (
      MarcaSitio(tipo, nombre, [for (final v in _lista(q['ve'], 'marcas')) _texto(v, 'marcas')]),
      {
        'tipo': tipo.name,
        'nombre': nombre,
        'x': en[0],
        'z': en[1],
        'mira': _giro(q['mira'], 'marcas'),
        'alcance': tipo == TipoMarca.camara ? _n(q['alcance'], 'marcas', 1, 500) : null,
      },
    );
  }

  /// Por dónde pasa la ronda, solo para saber qué calles quedan sin cámara ni ronda. Los puntos del recorrido son los de la base, y su línea
  /// la calcula `Caminos`: un modelo cargado antes trae los suyos, y ya no se leen.
  List<List<double>>? _ruta(Map r) => switch (r['ruta'] ?? r['camino']) { null => null, final v => _camino(v, 'recorridos') };

  /// Lo mismo que se le manda a la escena, para caminar por él.
  PlanoSitio _plano(Map<String, Object?> e) {
    Lugar en(Object? p) => ((p! as List)[0] as double, (p as List)[1] as double);
    List<Lugar> camino(Object? l) => [for (final p in l! as List) en(p)];
    final orillas = [for (final s in e['suelo']! as List) ...camino((s as Map)['borde'])];
    final xs = [for (final p in orillas) p.$1], zs = [for (final p in orillas) p.$2];
    return PlanoSitio(
      origen: (_ox, _oz),
      giro: (e['origen']! as Map)['giro'] as double,
      calles: [
        for (final c in e['calles']! as List) camino((c as List)[1]),
        if (e['puente'] case final Map p) camino(p['camino']),
      ],
      edificios: [
        for (final c in e['casas']! as List)
          if (c case [final double x, final double z, final double w, final double d, final double g]) (centro: (x, z), ancho: w, fondo: d, giro: g),
        for (final n in e['naves']! as List)
          if (n case {'x': final double x, 'z': final double z, 'ancho': final double w, 'largo': final double d, 'giro': final double g})
            (centro: (x, z), ancho: w, fondo: d, giro: g),
      ],
      caja: (x0: xs.reduce(math.min), x1: xs.reduce(math.max), z0: zs.reduce(math.min), z1: zs.reduce(math.max)),
    );
  }

  Map<String, Object?> _vista(Map v) {
    List<double>? par(String k, [double min = -kTopeMetros]) =>
        v[k] == null ? null : [for (final n in _lista(v[k], 'vista', son: 2)) _n(n, 'vista', min)];
    final mira = v['mira'] == null
        ? null
        : [
            for (final l in _lista(v['mira'], 'vista', son: 2))
              () {
                final q = _lista(l, 'vista', son: 4);
                return [..._en(q[0], q[1], 'vista'), _n(q[2], 'vista', 0, 20000), _n(q[3], 'vista', 0, 20000)];
              }(),
          ];
    final cabe = par('cabe', 1);
    if ((mira == null) == (cabe == null)) _mal('vista');
    final limites = [for (final n in _lista(v['limites'], 'vista', son: 4)) _n(n, 'vista', -2 * kTopeMetros, 2 * kTopeMetros)];
    if (limites[0] >= limites[1] || limites[2] >= limites[3]) _mal('vista');
    return {
      'escala': _n(v['escala'], 'vista', .001, 2),
      'alto': _n(v['alto'] ?? 1, 'vista', .1, 5),
      'sube': _n(v['sube'] ?? 0, 'vista', -2, 2),
      'persona': _n(v['persona'], 'vista', .5, 10),
      'giro': [for (final n in _lista(v['giro'], 'vista', son: 2)) _giro(n, 'vista')],
      'limites': limites,
      'placa': par('placa', 1),
      'mira': mira,
      'cabe': cabe,
    };
  }

  static final _hex = RegExp(r'^#[0-9a-fA-F]{6}$');
  Color _color(Object? v) => v is String && _hex.hasMatch(v) ? Color(0xFF000000 | int.parse(v.substring(1), radix: 16)) : _mal('muestra: color');

  MuestraSitio _muestra(Map m) => MuestraSitio(
        supervisor: _siHay(m['supervisor'], 'muestra'),
        ingresos: _siHay(m['ingresos'], 'muestra'),
        puestos: {
          for (final p in _mapa(m['puestos'] ?? const {}, 'muestra').entries)
            _texto(p.key, 'muestra'): () {
              final q = _mapa(p.value, 'muestra'), a = q['aviso'] == null ? null : _mapa(q['aviso'], 'muestra');
              return PuestoDeMuestra(
                color: _color(q['color']),
                tez: _color(q['tez']),
                faltas: _n(q['faltas'] ?? 0, 'muestra', 0, 99).toInt(),
                documentos: _texto(q['documentos'], 'muestra'),
                aviso: a == null
                    ? null
                    : AvisoDeMuestra(
                        corto: _texto(a['corto'], 'muestra'),
                        titulo: _texto(a['titulo'], 'muestra'),
                        detalle: _texto(a['detalle'], 'muestra'),
                        falta: _texto(a['falta'], 'muestra'),
                        donde: _texto(a['donde'], 'muestra'),
                        minutos: _n(a['minutos'], 'muestra', 0, 600).toInt(),
                        en: () {
                          final l = _lista(a['en'], 'muestra', son: 2), en = _en(l[0], l[1], 'muestra');
                          return (en[0], en[1]);
                        }(),
                      ),
              );
            }(),
        },
      );
}
