import 'dart:math' as math;

import '../screens/guard/readers.dart' show newId;

/// Un punto de ronda mientras se edita.
class PuntoEditado {
  const PuntoEditado({
    required this.id,
    required this.nombre,
    this.instrucciones,
    this.puestoId,
    this.activo = true,
    this.codigo,
    this.lat,
    this.lng,
    this.confirmado = false,
    this.radio = 30,
    this.nuevo = false,
    this.movido = false,
  });

  final String id;
  final String nombre;
  final String? instrucciones;

  /// Nulo: es de todo el sitio.
  final String? puestoId;
  final bool activo;

  /// Lo que lleva su QR. Nulo hasta que se guarda: lo pone la base.
  final String? codigo;
  final double? lat;
  final double? lng;

  /// Un teléfono parado ahí lo marcó con GPS.
  final bool confirmado;
  final double radio;

  /// Todavía no está en la base.
  final bool nuevo;

  /// Se movió en este borrador. Solo un punto nuevo o movido manda su lugar: el de los demás se queda como está.
  final bool movido;
  bool get conLugar => lat != null && lng != null;

  PuntoEditado con({String? nombre, String? Function()? instrucciones, String? Function()? puestoId, bool? activo, (double, double)? lugar}) => PuntoEditado(
        id: id,
        nombre: nombre ?? this.nombre,
        instrucciones: instrucciones == null ? this.instrucciones : instrucciones(),
        puestoId: puestoId == null ? this.puestoId : puestoId(),
        activo: activo ?? this.activo,
        codigo: codigo,
        lat: lugar?.$1 ?? lat,
        lng: lugar?.$2 ?? lng,
        confirmado: lugar == null && confirmado,
        radio: radio,
        nuevo: nuevo,
        movido: movido || lugar != null,
      );

  /// Lo que la persona puede haber cambiado de él. El lugar cuenta si lo movió, aunque lo dejara casi igual.
  bool igualA(PuntoEditado o) =>
      nombre.trim() == o.nombre.trim() && (instrucciones ?? '').trim() == (o.instrucciones ?? '').trim() && puestoId == o.puestoId && activo == o.activo && !movido;
}

/// El recorrido de un sitio mientras se edita: qué lleva cambiado, en qué orden y qué se manda. No habla con nadie.
class Borrador {
  /// [leido]: todos los puntos del sitio, también los quitados, en el orden de la base. [vivos]: los puestos que siguen abiertos.
  /// [porPuesto]: cada puesto tiene su ronda; si no, hay una sola con los puntos de todos.
  Borrador(List<PuntoEditado> leido, {required this.vivos, required this.porPuesto})
      : _base = List.unmodifiable(leido),
        _l = [...leido];

  /// Como están en la base, hasta donde se sabe.
  final List<PuntoEditado> _base;
  final Set<String> vivos;
  bool porPuesto;
  List<PuntoEditado> _l;

  /// Los envíos de los que no se sabe si entraron, del más viejo al más nuevo: la respuesta no llegó. Cualquiera puede entrar tarde, así que
  /// solo se olvidan al leer lo que quedó en la base, que da otro borrador. Una lista vacía también es un envío.
  final List<List<PuntoEditado>> _dudosos = [];
  bool get dudoso => _dudosos.isNotEmpty;

  /// Lo último que se mandó de cada punto.
  Map<String, PuntoEditado> get _mandados => {for (final l in _dudosos) for (final p in l) p.id: p};

  /// Si hace falta Guardar, y preguntar antes de salir. Con un envío dudoso, aunque lo escrito sea igual a lo que había.
  bool get porGuardar => dudoso || cambios > 0;

  /// El último que se quitó, y dónde iba. Con otro cambio encima ya no se ofrece.
  (PuntoEditado, int)? _quitado;
  PuntoEditado? get ultimoQuitado => _quitado?.$1;

  static const tope = 60;

  List<PuntoEditado> get activos => [for (final p in _l) if (p.activo) p];
  bool get lleno => activos.length >= tope;

  /// El recorrido de un puesto; con [puesto] nulo, el de los puntos que no son de ninguno. Con una sola ronda por sitio, siempre todos.
  List<PuntoEditado> de(String? puesto) => [for (final p in _l) if (p.activo && (!porPuesto || p.puestoId == puesto)) p];

  /// Los quitados que todavía se pueden volver a poner.
  List<PuntoEditado> quitadosDe(String? puesto) => [for (final p in _l) if (!p.activo && (!porPuesto || _vuelveA(p) == puesto)) p];

  /// Un puesto que ya no está abierto no puede recibir puntos: quedan como de todo el sitio.
  String? _vuelveA(PuntoEditado p) => vivos.contains(p.puestoId) ? p.puestoId : null;

  PuntoEditado? punto(String? id) => _l.where((p) => p.id == id).firstOrNull;
  PuntoEditado? _deBase(String id) => _base.where((p) => p.id == id).firstOrNull;

  int _donde(String id) => _l.indexWhere((p) => p.id == id);
  void _cambia(String id, PuntoEditado Function(PuntoEditado) como) {
    final i = _donde(id);
    if (i < 0) return;
    _l[i] = como(_l[i]);
    _quitado = null;
  }

  /// Un punto nuevo al final del recorrido de su puesto, en ese lugar. Nulo si ya hay [tope].
  PuntoEditado? agregar(String? puesto, (double, double) lugar) {
    if (lleno) return null;
    final suyos = de(puesto), nombres = {for (final p in suyos) p.nombre};
    var n = suyos.length + 1;
    while (nombres.contains('Punto $n')) {
      n++;
    }
    final p = PuntoEditado(id: newId(), nombre: 'Punto $n', puestoId: puesto, lat: lugar.$1, lng: lugar.$2, nuevo: true);
    _l.insert(suyos.isEmpty ? _l.length : _donde(suyos.last.id) + 1, p);
    _quitado = null;
    return p;
  }

  void mover(String id, (double, double) lugar) => _cambia(id, (p) => p.con(lugar: lugar));
  void renombrar(String id, String nombre) => _cambia(id, (p) => p.con(nombre: nombre));
  void instruir(String id, String texto) => _cambia(id, (p) => p.con(instrucciones: () => texto.trim().isEmpty ? null : texto));

  /// Lo pasa antes (-1) o después (1) dentro del recorrido de [puesto].
  void pasar(String id, int cuanto, String? puesto) {
    final suyos = de(puesto), i = suyos.indexWhere((p) => p.id == id), j = i + cuanto;
    if (i < 0 || j < 0 || j >= suyos.length) return;
    final a = _donde(id), b = _donde(suyos[j].id), t = _l[a];
    _l[a] = _l[b];
    _l[b] = t;
    _quitado = null;
  }

  /// Quitar es apagar. Uno que nunca se guardó solo desaparece.
  void quitar(String id) {
    final i = _donde(id);
    if (i < 0) return;
    final p = _l[i];
    p.nuevo ? _l.removeAt(i) : _l[i] = p.con(activo: false);
    _quitado = (p, i);
  }

  void deshacer() {
    final (p, i) = _quitado!;
    p.nuevo ? _l.insert(math.min(i, _l.length), p) : _l[_donde(p.id)] = p;
    _quitado = null;
  }

  /// Vuelve al final de su recorrido, con el mismo QR. Si su puesto ya no está abierto, queda como de todo el sitio.
  bool volverAPoner(String id) {
    if (lleno) return false;
    final i = _donde(id);
    if (i < 0) return false;
    final antes = _l.removeAt(i), p = antes.con(activo: true, puestoId: () => _vuelveA(antes)), suyos = de(p.puestoId);
    _l.insert(suyos.isEmpty ? _l.length : _donde(suyos.last.id) + 1, p);
    _quitado = null;
    return true;
  }

  /// Cuántos puntos cambió la persona: por lo que dicen, o por su lugar en la lista.
  int get cambios {
    final antes = {for (final p in _base) p.id: p}, distintos = {
      for (final p in _l)
        if (p.nuevo || !p.igualA(antes[p.id]!)) p.id,
    };
    final a = [for (final p in _base) if (p.activo && (punto(p.id)?.activo ?? false)) p.id];
    final b = [for (final p in _l) if (p.activo && (antes[p.id]?.activo ?? false)) p.id];
    return {...distintos, for (var i = 0; i < a.length; i++) if (a[i] != b[i]) b[i]}.length;
  }

  /// El primero que la base no aceptaría por su nombre.
  PuntoEditado? get sinNombre => activos.where((p) => p.nombre.trim().length < 2).firstOrNull;

  /// Qué se manda: los activos de todo el sitio, en su orden, y después los que se quitaron aquí. Los que ya estaban quitados no van.
  List<PuntoEditado> get envio => [
        ...activos,
        for (final p in _l) if (!p.activo && (_deBase(p.id)?.activo ?? false)) p,
      ];

  /// Sale [envio]. Desde aquí es dudoso, hasta que la base conteste.
  List<PuntoEditado> mandar() {
    final l = envio;
    _dudosos.add(l);
    return l;
  }

  /// La base contestó que no: ese último no entró.
  void rechazado() => _dudosos.removeLast();

  /// Lo que hay en la base es uno de los envíos dudosos: entró, y nadie más cambió nada.
  bool esLoMandado(List<PuntoEditado> leido) {
    final hay = [for (final p in leido) if (p.activo) p];
    return _dudosos.any((l) {
      final mio = [for (final p in l) if (p.activo) p];
      return hay.length == mio.length && Iterable.generate(hay.length).every((i) => hay[i].id == mio[i].id && _dice(hay[i], mio[i]));
    });
  }

  /// Hay algo guardado en la base que un guarda pueda recorrer.
  bool get hayGuardados => _base.any((p) => p.activo);

  /// Lo mío sobre lo que hay ahora en la base ([leido]). Son dos casos distintos: si entró un envío mío y nadie más tocó nada, no hay nada que
  /// juntar; si guardó otra persona, se junta. [perdidos]: los puntos que la otra quitó y donde lo de ella ya no cabe.
  ({Borrador borrador, List<String> perdidos}) sobre(List<PuntoEditado> leido, {required Set<String> vivos}) =>
      esLoMandado(leido) ? (borrador: _sigo(leido, vivos), perdidos: const []) : _junto(leido, vivos);

  /// Vale entero lo que la persona tiene en pantalla. De la base se toma solo lo que pone ella: el código del QR, y si está confirmado mientras
  /// el punto siga en ese lugar. Lo que está activo allá y la persona ya no tiene, se quita.
  Borrador _sigo(List<PuntoEditado> leido, Set<String> vivos) {
    final resto = {for (final p in leido) p.id: p};
    PuntoEditado mio(PuntoEditado p) {
      final hay = resto.remove(p.id), puesto = p.puestoId == hay?.puestoId || vivos.contains(p.puestoId) ? p.puestoId : null;
      if (hay == null) return p.con(puestoId: () => puesto);
      final q = hay.con(nombre: p.nombre, instrucciones: () => p.instrucciones, puestoId: () => puesto, activo: p.activo);
      return !p.conLugar || _lugar(p) == _lugar(hay) ? q : q.con(lugar: (p.lat!, p.lng!));
    }

    final lista = [for (final p in _l) mio(p)];
    return Borrador(leido, vivos: vivos, porPuesto: porPuesto).._l = [...lista, for (final p in resto.values) p.activo ? p.con(activo: false) : p];
  }

  /// Cada dato que la persona cambió queda como ella lo puso, y lo demás como lo dejó la otra.
  ({Borrador borrador, List<String> perdidos}) _junto(List<PuntoEditado> leido, Set<String> vivos) {
    final ahora = {for (final p in leido) p.id: p}, antes = {for (final p in _base) p.id: p}, mandados = _mandados;
    final perdidos = <String>[], hechos = <String, PuntoEditado>{};
    for (final mio in _l) {
      final suyo = ahora[mio.id], base = antes[mio.id], mande = mandados[mio.id];
      if (suyo == null) {
        if (mio.nuevo) hechos[mio.id] = mio.con(puestoId: () => vivos.contains(mio.puestoId) ? mio.puestoId : null);
        continue;
      }
      // Contra qué se mira si cambié un dato: contra lo que mandé, si es lo que quedó en la base; si no, contra lo que leí al abrir.
      bool cambie(Object? Function(PuntoEditado) dato) {
        final entro = mande != null && (base == null || dato(suyo) == dato(mande));
        return dato(mio) != dato(entro ? mande : base ?? mio);
      }

      final nombre = cambie((p) => p.nombre.trim()), instrucciones = cambie((p) => (p.instrucciones ?? '').trim()), puesto = cambie((p) => p.puestoId);
      final activo = cambie((p) => p.activo), lugar = mio.conLugar && cambie(_lugar);
      if (!suyo.activo && mio.activo && !activo) {
        if (nombre || instrucciones || puesto || lugar) perdidos.add(suyo.nombre);
        continue;
      }
      var p = suyo;
      if (nombre) p = p.con(nombre: mio.nombre);
      if (instrucciones) p = p.con(instrucciones: () => mio.instrucciones);
      if (activo) p = p.con(activo: mio.activo);
      if (puesto) p = p.con(puestoId: () => vivos.contains(mio.puestoId) ? mio.puestoId : null);
      if (lugar) p = p.con(lugar: (mio.lat!, mio.lng!));
      hechos[mio.id] = p;
    }
    // Uno que agregué, se mandó y después quité: si entró, se quita.
    for (final p in mandados.values) {
      if (_donde(p.id) < 0 && !antes.containsKey(p.id) && (ahora[p.id]?.activo ?? false)) hechos[p.id] = ahora[p.id]!.con(activo: false);
    }

    final lista = [for (final p in leido) hechos[p.id] ?? p];
    final nuevos = [for (final p in _l) if (!ahora.containsKey(p.id) && hechos.containsKey(p.id)) hechos[p.id]!];
    final orden = _ordene(leido) ? _conMiOrden(lista, nuevos) : _conSuOrden(lista, nuevos);
    final b = Borrador(leido, vivos: vivos, porPuesto: porPuesto).._l = orden;
    return (borrador: b, perdidos: perdidos);
  }

  static (double?, double?) _lugar(PuntoEditado p) => (p.lat, p.lng);
  static bool _dice(PuntoEditado a, PuntoEditado b) =>
      a.nombre.trim() == b.nombre.trim() && (a.instrucciones ?? '').trim() == (b.instrucciones ?? '').trim() && a.puestoId == b.puestoId && _lugar(a) == _lugar(b);

  /// Los activos de [l] que también lo están en [en], en el orden de [l].
  static List<String> _comunes(List<PuntoEditado> l, List<PuntoEditado> en) {
    final otros = {for (final p in en) if (p.activo) p.id};
    return [for (final p in l) if (p.activo && otros.contains(p.id)) p.id];
  }

  static bool _mismoOrden(List<PuntoEditado> a, List<PuntoEditado> b) {
    final x = _comunes(a, b), y = _comunes(b, a);
    return Iterable.generate(x.length).every((i) => x[i] == y[i]);
  }

  /// La persona cambió el orden de los que ya estaban: contra el que mandó, si es el que quedó en la base; si no, contra el que leyó al abrir.
  bool _ordene(List<PuntoEditado> leido) =>
      !_mismoOrden(_l, _dudosos.where((l) => _comunes(l, leido).isNotEmpty && _mismoOrden(l, leido)).firstOrNull ?? _base);

  /// Vale el mío; lo que agregó la otra va al final.
  List<PuntoEditado> _conMiOrden(List<PuntoEditado> lista, List<PuntoEditado> nuevos) {
    final todos = {for (final p in [...lista, ...nuevos]) p.id: p};
    return [
      for (final p in _l) if (todos.remove(p.id) case final q?) q,
      ...todos.values,
    ];
  }

  /// Vale el suyo; lo que agregué yo va al final del recorrido de su puesto.
  static List<PuntoEditado> _conSuOrden(List<PuntoEditado> lista, List<PuntoEditado> nuevos) {
    final l = [...lista];
    for (final p in nuevos) {
      final i = l.lastIndexWhere((q) => q.activo && q.puestoId == p.puestoId);
      l.insert(i < 0 ? l.length : i + 1, p);
    }
    return l;
  }
}
