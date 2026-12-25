import 'dart:math' as math;

import 'vista_modelo.dart';

/// Dueña de por dónde va la línea entre dos puntos de ronda: por las calles del sitio; donde no hay calles, rodeando los edificios; y sin
/// modelo, o sin paso entre los dos, recta (docs/disenos/vista-editar-recorridos.md, "La línea"). Todo en metros al este y al sur del pin.
class Caminos {
  Caminos._(this._plano) : _red = _plano == null ? null : _plano.calles.isEmpty ? _Terreno(_plano) : _Calles(_plano.calles);

  /// Los de un modelo se arman una vez: el mismo modelo da siempre los mismos.
  factory Caminos.de(ModeloSitio? m) => m == null ? _rectos : _hechos[m] ??= Caminos._(m.plano);
  static final _hechos = Expando<Caminos>();
  static final _rectos = Caminos._(null);

  final PlanoSitio? _plano;
  final _Red? _red;
  final Map<(Lugar, Lugar), List<Lugar>> _vistos = {};

  /// De un punto al otro, con los dos incluidos.
  List<Lugar> entre(Lugar a, Lugar b) {
    final p = _plano, red = _red;
    if (p == null || red == null || a == b) return [a, b];
    if (_vistos.length > 500) _vistos.clear(); // mover un punto con el dedo pide muchos
    return _vistos[(a, b)] ??= () {
      final van = red.camino(p.dePin(a), p.dePin(b));
      return [a, for (final m in van) p.aPin(m), b];
    }();
  }

  /// El recorrido entero, punto por punto.
  List<Lugar> porTodos(List<Lugar> puntos) => [
        ...puntos.take(1),
        for (var i = 1; i < puntos.length; i++) ...entre(puntos[i - 1], puntos[i]).skip(1),
      ];

  static double metros(List<Lugar> camino) {
    var m = 0.0;
    for (var i = 1; i < camino.length; i++) {
      m += _lejos(camino[i - 1], camino[i]);
    }
    return m;
  }

  /// "7 puntos, 660 m, unos 10 min caminando", a 4 km/h. [puntos]: los que tienen lugar. [son]: todos los del recorrido.
  String texto(List<Lugar> puntos, int son) {
    final cuantos = '$son punto${son == 1 ? '' : 's'}';
    if (puntos.length < 2) return cuantos;
    final m = metros(porTodos(puntos));
    final largo = m < 995 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(1)} km';
    return '$cuantos, $largo, unos ${math.max(1, (m * 60 / 4000).ceil())} min caminando';
  }
}

double _lejos(Lugar a, Lugar b) => math.sqrt(math.pow(b.$1 - a.$1, 2) + math.pow(b.$2 - a.$2, 2));

/// Qué parte del tramo a-b queda más cerca de [p], de 0 a 1.
double _parte(Lugar p, Lugar a, Lugar b) {
  final dx = b.$1 - a.$1, dz = b.$2 - a.$2, q = dx * dx + dz * dz;
  return q == 0 ? 0 : (((p.$1 - a.$1) * dx + (p.$2 - a.$2) * dz) / q).clamp(0.0, 1.0);
}

/// Lugares unidos por tramos que se pueden caminar.
abstract class _Red {
  final List<Lugar> nudos = [];
  final List<List<(int, double)>> _tramos = [];

  int _nudo(Lugar p) {
    nudos.add(p);
    _tramos.add([]);
    return nudos.length - 1;
  }

  void _une(int a, int b) {
    final d = _lejos(nudos[a], nudos[b]);
    _tramos[a].add((b, d));
    _tramos[b].add((a, d));
  }

  /// Por dónde se pasa entre los dos, sin incluirlos. Vacío: recto.
  List<Lugar> camino(Lugar a, Lugar b);

  int? _cerca(Lugar p) {
    int? mejor;
    var d = double.infinity;
    for (var i = 0; i < nudos.length; i++) {
      final e = _lejos(p, nudos[i]);
      if (e < d) {
        d = e;
        mejor = i;
      }
    }
    return mejor;
  }

  /// El camino más corto entre dos nudos, con los dos incluidos (Dijkstra). Nulo: no hay paso.
  List<int>? _corto(int a, int b) {
    final d = List.filled(nudos.length, double.infinity), de = List.filled(nudos.length, -1), cola = _Monton()..pon(0, a);
    d[a] = 0;
    while (cola.hay) {
      final (hasta, i) = cola.saca();
      if (hasta > d[i]) continue;
      if (i == b) break;
      for (final (j, largo) in _tramos[i]) {
        final van = hasta + largo;
        if (van < d[j]) {
          d[j] = van;
          de[j] = i;
          cola.pon(van, j);
        }
      }
    }
    if (d[b] == double.infinity) return null;
    final van = [b];
    while (van.last != a) {
      van.add(de[van.last]);
    }
    return van.reversed.toList();
  }
}

/// Los pendientes de Dijkstra, con el más cercano siempre adelante.
class _Monton {
  final List<(double, int)> _l = [];
  bool get hay => _l.isNotEmpty;

  void pon(double d, int i) {
    _l.add((d, i));
    for (var k = _l.length - 1; k > 0;) {
      final padre = (k - 1) >> 1;
      if (_l[padre].$1 <= _l[k].$1) break;
      _cambia(k, padre);
      k = padre;
    }
  }

  (double, int) saca() {
    final primero = _l.first, ultimo = _l.removeLast();
    if (_l.isEmpty) return primero;
    _l[0] = ultimo;
    for (var k = 0;;) {
      var menor = k;
      for (final h in [2 * k + 1, 2 * k + 2]) {
        if (h < _l.length && _l[h].$1 < _l[menor].$1) menor = h;
      }
      if (menor == k) return primero;
      _cambia(k, menor);
      k = menor;
    }
  }

  void _cambia(int a, int b) {
    final t = _l[a];
    _l[a] = _l[b];
    _l[b] = t;
  }
}

/// Por las calles. Dos calles que se cruzan o se tocan quedan unidas.
class _Calles extends _Red {
  _Calles(List<List<Lugar>> calles) {
    final duena = <int>[];
    for (final (k, l) in calles.indexed) {
      int? antes;
      for (var i = 1; i < l.length; i++) {
        final a = l[i - 1], b = l[i], n = math.max(1, (_lejos(a, b) / _cada).ceil());
        for (var s = i == 1 ? 0 : 1; s <= n; s++) {
          final este = _nudo((a.$1 + (b.$1 - a.$1) * s / n, a.$2 + (b.$2 - a.$2) * s / n));
          duena.add(k);
          if (antes != null) _une(antes, este);
          antes = este;
        }
      }
    }
    for (var i = 0; i < nudos.length; i++) {
      for (var j = i + 1; j < nudos.length; j++) {
        if (duena[i] != duena[j] && (nudos[i].$1 - nudos[j].$1).abs() < _junta && _lejos(nudos[i], nudos[j]) < _junta) _une(i, j);
      }
    }
  }

  static const _cada = 7.5; // metros entre un nudo y el siguiente
  static const _junta = 7.8; // más de lo que separa a dos nudos: un cruce nunca queda suelto

  @override
  List<Lugar> camino(Lugar a, Lugar b) {
    final i = _cerca(a), j = _cerca(b), van = i == null || j == null || i == j ? null : _corto(i, j);
    if (van == null) return const [];
    final l = [for (final k in van) nudos[k]];
    // El nudo más cercano puede quedar atrás del punto: ir a él y volver dibujaría un pico.
    if (l.length > 1 && _parte(a, l[0], l[1]) > 0) l[0] = _sobre(a, l[0], l[1]);
    final n = l.length;
    if (n > 1 && _parte(b, l[n - 1], l[n - 2]) > 0) l[n - 1] = _sobre(b, l[n - 1], l[n - 2]);
    return l;
  }

  static Lugar _sobre(Lugar p, Lugar a, Lugar b) {
    final t = _parte(p, a, b);
    return (a.$1 + (b.$1 - a.$1) * t, a.$2 + (b.$2 - a.$2) * t);
  }
}

/// Un sitio sin calles dibujadas: se camina por donde no hay edificio.
class _Terreno extends _Red {
  _Terreno(this.plano) {
    final c = plano.caja, paso = math.max(1.5, math.max(c.x1 - c.x0, c.z1 - c.z0) / 200);
    final nx = ((c.x1 - c.x0) / paso).floor() + 1, nz = ((c.z1 - c.z0) / paso).floor() + 1, nudoDe = List.filled(nx * nz, -1);
    for (var i = 0; i < nx; i++) {
      for (var j = 0; j < nz; j++) {
        final p = (c.x0 + i * paso, c.z0 + j * paso);
        if (_estorba(p)) continue;
        final este = nudoDe[i * nz + j] = _nudo(p);
        for (final (di, dj) in const [(-1, 0), (0, -1), (-1, -1), (-1, 1)]) {
          final a = i + di, b = j + dj;
          if (a >= 0 && b >= 0 && b < nz && nudoDe[a * nz + b] >= 0) _une(nudoDe[a * nz + b], este);
        }
      }
    }
  }

  final PlanoSitio plano;
  static const _aire = 1.05; // nadie camina pegado a la pared

  bool _estorba(Lugar p, [double aire = _aire]) => plano.edificios.any((e) {
        final s = math.sin(e.giro), c = math.cos(e.giro), dx = p.$1 - e.centro.$1, dz = p.$2 - e.centro.$2;
        return (dx * c - dz * s).abs() < e.ancho / 2 + aire && (dx * s + dz * c).abs() < e.fondo / 2 + aire;
      });

  /// Se ve de uno a otro sin edificios en medio.
  bool _libre(Lugar a, Lugar b) {
    final n = (_lejos(a, b) / .6).ceil();
    for (var i = 1; i < n; i++) {
      // Un poco menos de aire que en la cuadrícula: así dos nudos vecinos siempre se ven.
      if (_estorba((a.$1 + (b.$1 - a.$1) * i / n, a.$2 + (b.$2 - a.$2) * i / n), _aire - .1)) return false;
    }
    return true;
  }

  @override
  List<Lugar> camino(Lugar a, Lugar b) {
    if (_libre(a, b)) return const [];
    final i = _cerca(a), j = _cerca(b), van = i == null || j == null ? null : _corto(i, j);
    if (van == null) return const [];
    // Del zigzag de la cuadrícula quedan solo las esquinas que hacen falta.
    final l = [a, for (final k in van) nudos[k], b], corto = <Lugar>[];
    for (var k = 0; k < l.length - 1;) {
      var hasta = l.length - 1;
      while (hasta > k + 1 && !_libre(l[k], l[hasta])) {
        hasta--;
      }
      if (hasta < l.length - 1) corto.add(l[hasta]);
      k = hasta;
    }
    return corto;
  }
}
