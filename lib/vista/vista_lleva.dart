import 'dart:math' as math;

/// Algo puesto en el mapa de un sitio mientras se edita: un punto de ronda, una entrada, una cámara o el contorno entero.
abstract class Puesta<P extends Puesta<P>> {
  const Puesta({required this.id, required this.nombre, this.activo = true, this.lat, this.lng, this.nuevo = false, this.movido = false});

  final String id;
  final String nombre;
  final bool activo;
  final double? lat;
  final double? lng;

  /// Todavía no está en la base.
  final bool nuevo;

  /// Se movió en este borrador. Solo lo nuevo o movido manda su lugar: el de lo demás se queda como está.
  final bool movido;
  bool get conLugar => lat != null && lng != null;
  (double?, double?) get lugar => (lat, lng);

  /// Lo que la persona puede cambiar de ella, además del lugar y de quitarla, como se compara: por nombre del dato.
  Map<String, Object?> get datos;

  /// La misma, con ese dato como lo tiene [otra].
  P tomar(String dato, P otra);
  P con({String? nombre, bool? activo, (double, double)? lugar});

  bool mismosDatos(P o) {
    final suyos = o.datos;
    return datos.entries.every((d) => d.value == suyos[d.key]);
  }

  /// El lugar cuenta si la movió, aunque la dejara casi igual.
  bool igualA(P o) => mismosDatos(o) && activo == o.activo && !movido;
}

/// Lo que una persona lleva cambiado de una lista del sitio: qué cambió, en qué orden, qué se manda y cómo se junta con lo que guardó otra.
/// Es una sola para los recorridos ([Borrador]), las entradas y cámaras ([BorradorMarcas]) y el contorno ([BorradorContorno]). No habla con nadie.
abstract class LoQueLleva<P extends Puesta<P>, B extends LoQueLleva<P, B>> {
  /// [leido]: toda la lista del sitio, también lo quitado, en el orden de la base. [_aparteBase]: lo que la base dice [aparte].
  LoQueLleva(List<P> leido, [this._aparteBase])
      : _base = List.unmodifiable(leido),
        _l = [...leido];

  /// Como están en la base, hasta donde se sabe.
  final List<P> _base;
  List<P> _l;

  /// Si van en el mismo grupo: lo nuevo, y lo que se vuelve a poner, queda al final del suyo.
  bool juntas(P a, P b) => true;

  /// [p], con lo que el sitio todavía admite. [hay]: la misma, como está en la base.
  P cabe(P p, P? hay) => p;

  /// Lo que el envío dice además de la lista, si dice algo más.
  Object? get aparte => null;
  set aparte(Object? v) {}
  final Object? _aparteBase;

  /// Los envíos de los que no se sabe si entraron, del más viejo al más nuevo: la respuesta no llegó. Cualquiera puede entrar tarde, así que
  /// solo se olvidan al leer lo que quedó en la base, que da otro borrador. Una lista vacía también es un envío.
  final List<(List<P>, Object?)> _dudosos = [];
  bool get dudoso => _dudosos.isNotEmpty;

  /// Lo último que se mandó de cada una.
  Map<String, P> get _mandados => {for (final (l, _) in _dudosos) for (final p in l) p.id: p};

  /// Si hace falta Guardar, y preguntar antes de salir. Con un envío dudoso, aunque lo escrito sea igual a lo que había.
  bool get porGuardar => dudoso || cambios > 0;

  /// La última que se quitó, y dónde iba. Con otro cambio encima ya no se ofrece.
  (P, int)? _quitado;
  P? get ultimoQuitado => _quitado?.$1;

  /// Hay algo que devolver.
  bool get puedeDeshacer => _quitado != null;

  static const tope = 60;

  List<P> get activos => [for (final p in _l) if (p.activo) p];
  List<P> get quitados => [for (final p in _l) if (!p.activo) p];
  bool get lleno => activos.length >= tope;

  P? punto(String? id) => _l.where((p) => p.id == id).firstOrNull;

  int _donde(String id) => _l.indexWhere((p) => p.id == id);
  void cambiar(String id, P Function(P) como) {
    final i = _donde(id);
    if (i < 0) return;
    _l[i] = como(_l[i]);
    _quitado = null;
  }

  /// Queda esta lista, y nada que devolver.
  void dejar(List<P> l) {
    _l = l;
    _quitado = null;
  }

  static void _alFinal<P>(List<P> l, P p, bool Function(P) suya) {
    final i = l.lastIndexWhere(suya);
    l.insert(i < 0 ? l.length : i + 1, p);
  }

  /// Queda al final de su grupo.
  void poner(P p) {
    _alFinal(_l, p, (q) => q.activo && juntas(q, p));
    _quitado = null;
  }

  /// "Punto 3": el primer número libre entre [suyas], desde el que sigue.
  static String nombreLibre(String que, Iterable<Puesta> suyas) {
    final nombres = {for (final p in suyas) p.nombre};
    var n = suyas.length + 1;
    while (nombres.contains('$que $n')) {
      n++;
    }
    return '$que $n';
  }

  void mover(String id, (double, double) lugar) => cambiar(id, (p) => p.con(lugar: lugar));
  void renombrar(String id, String nombre) => cambiar(id, (p) => p.con(nombre: nombre));

  /// Cambian de lugar en la lista.
  void cruzar(String a, String b) {
    final i = _donde(a), j = _donde(b), t = _l[i];
    _l[i] = _l[j];
    _l[j] = t;
    _quitado = null;
  }

  /// Quitar es apagar. Lo que nunca se guardó solo desaparece.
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

  /// Vuelve al final de su grupo.
  bool volverAPoner(String id) {
    if (lleno) return false;
    final i = _donde(id);
    if (i < 0) return false;
    poner(cabe(_l.removeAt(i).con(activo: true), null));
    return true;
  }

  /// Cuántas cambió la persona: por lo que dicen, o por su lugar en la lista. Lo que se dice aparte cuenta como una.
  int get cambios {
    final antes = {for (final p in _base) p.id: p}, distintos = {
      for (final p in _l)
        if (p.nuevo || !p.igualA(antes[p.id]!)) p.id,
    };
    final a = [for (final p in _base) if (p.activo && (punto(p.id)?.activo ?? false)) p.id];
    final b = [for (final p in _l) if (p.activo && (antes[p.id]?.activo ?? false)) p.id];
    return {...distintos, for (var i = 0; i < a.length; i++) if (a[i] != b[i]) b[i]}.length + (aparte == _aparteBase ? 0 : 1);
  }

  /// La primera a la que le falta algo para mandarla: aquí, el nombre.
  P? get incompleta => activos.where((p) => p.nombre.trim().length < 2).firstOrNull;

  /// Qué se manda: lo activo de todo el sitio, en su orden, y después lo que se quitó aquí. Lo que ya estaba quitado no va.
  List<P> get envio => [
        ...activos,
        for (final p in _l) if (!p.activo && _base.any((q) => q.id == p.id && q.activo)) p,
      ];

  /// Sale [envio]. Desde aquí es dudoso, hasta que la base conteste.
  List<P> mandar() {
    final l = envio;
    _dudosos.add((l, aparte));
    return l;
  }

  /// La base contestó que no: ese último no entró.
  void rechazado() => _dudosos.removeLast();

  /// Hay algo guardado en la base que un guarda pueda recorrer.
  bool get hayGuardados => _base.any((p) => p.activo);

  /// Lo que hay en la base es uno de los envíos dudosos: entró, y nadie más cambió nada. [dice]: lo que la base dice [aparte].
  bool esLoMandado(List<P> leido, {Object? dice}) {
    final hay = [for (final p in leido) if (p.activo) p];
    return _dudosos.any((m) {
      final mio = [for (final p in m.$1) if (p.activo) p];
      return m.$2 == dice &&
          hay.length == mio.length &&
          Iterable.generate(hay.length).every((i) => hay[i].id == mio[i].id && hay[i].mismosDatos(mio[i]) && hay[i].lugar == mio[i].lugar);
    });
  }

  bool entroEn(B hoy) => esLoMandado(hoy._base, dice: hoy.aparte);

  /// Lo mío sobre [hoy], un borrador recién hecho con lo que hay ahora en la base. Son dos casos distintos: si entró un envío mío y nadie más tocó
  /// nada, no hay nada que juntar; si guardó otra persona, se junta. [perdidos]: lo que la otra quitó y donde lo de ella ya no cabe.
  ({B borrador, List<String> perdidos}) juntar(B hoy) => (borrador: hoy, perdidos: entroEn(hoy) ? _sigo(hoy) : _junto(hoy));

  /// Vale entero lo que la persona tiene en pantalla. De la base se toma solo lo que pone ella: el código del QR, y si está confirmado mientras
  /// el punto siga en ese lugar. Lo que está activo allá y la persona ya no tiene, se quita.
  List<String> _sigo(B hoy) {
    final resto = {for (final p in hoy._base) p.id: p};
    P mio(P p) {
      final hay = resto.remove(p.id), q = hoy.cabe(p, hay);
      if (hay == null) return q;
      final r = q.datos.keys.fold(hay, (r, d) => r.tomar(d, q)).con(activo: p.activo);
      return !p.conLugar || p.lugar == hay.lugar ? r : r.con(lugar: (p.lat!, p.lng!));
    }

    final lista = [for (final p in _l) mio(p)];
    hoy._l = [...lista, for (final p in resto.values) p.activo ? p.con(activo: false) : p];
    hoy.aparte = aparte;
    return const [];
  }

  /// Cada dato que la persona cambió queda como ella lo puso, y lo demás como lo dejó la otra.
  List<String> _junto(B hoy) {
    final leido = hoy._base, ahora = {for (final p in leido) p.id: p}, antes = {for (final p in _base) p.id: p}, mandados = _mandados;
    final perdidos = <String>[], hechos = <String, P>{};
    for (final mio in _l) {
      final suyo = ahora[mio.id], base = antes[mio.id], mande = mandados[mio.id];
      if (suyo == null) {
        if (mio.nuevo) hechos[mio.id] = hoy.cabe(mio, null);
        continue;
      }
      // Contra qué se mira si cambié un dato: contra lo que mandé, si es lo que quedó en la base; si no, contra lo que leí al abrir.
      bool cambie(Object? Function(P) dato) {
        final entro = mande != null && (base == null || dato(suyo) == dato(mande));
        return dato(mio) != dato(entro ? mande : base ?? mio);
      }

      final datos = [for (final d in mio.datos.keys) if (cambie((p) => p.datos[d])) d];
      final activo = cambie((p) => p.activo), lugar = mio.conLugar && cambie((p) => p.lugar);
      if (!suyo.activo && mio.activo && !activo) {
        if (datos.isNotEmpty || lugar) perdidos.add(suyo.nombre);
        continue;
      }
      final q = hoy.cabe(mio, null);
      var p = datos.fold(suyo, (p, d) => p.tomar(d, q));
      if (activo) p = p.con(activo: mio.activo);
      if (lugar) p = p.con(lugar: (mio.lat!, mio.lng!));
      hechos[mio.id] = p;
    }
    // Una que agregué, se mandó y después quité: si entró, se quita.
    for (final p in mandados.values) {
      if (_donde(p.id) < 0 && !antes.containsKey(p.id) && (ahora[p.id]?.activo ?? false)) hechos[p.id] = ahora[p.id]!.con(activo: false);
    }

    final lista = [for (final p in leido) hechos[p.id] ?? p];
    final nuevos = [for (final p in _l) if (!ahora.containsKey(p.id) && hechos.containsKey(p.id)) hechos[p.id]!];
    hoy._l = _ordene(leido) ? _conMiOrden(lista, nuevos) : hoy._conSuOrden(lista, nuevos);
    // Lo que se dice aparte, con la misma cuenta: contra lo que mandé, si es lo que quedó; si no, contra lo que leí.
    final entro = _dudosos.isNotEmpty && _dudosos.last.$2 == hoy.aparte;
    if (aparte != (entro ? _dudosos.last.$2 : _aparteBase)) hoy.aparte = aparte;
    return perdidos;
  }

  /// Los activos de [l] que también lo están en [en], en el orden de [l].
  static List<String> _comunes(List<Puesta> l, List<Puesta> en) {
    final otros = {for (final p in en) if (p.activo) p.id};
    return [for (final p in l) if (p.activo && otros.contains(p.id)) p.id];
  }

  static bool _mismoOrden(List<Puesta> a, List<Puesta> b) {
    final x = _comunes(a, b), y = _comunes(b, a);
    return Iterable.generate(x.length).every((i) => x[i] == y[i]);
  }

  /// La persona cambió el orden de lo que ya estaba: contra el que mandó, si es el que quedó en la base; si no, contra el que leyó al abrir.
  bool _ordene(List<P> leido) =>
      !_mismoOrden(_l, _dudosos.where((m) => _comunes(m.$1, leido).isNotEmpty && _mismoOrden(m.$1, leido)).firstOrNull?.$1 ?? _base);

  /// Vale el mío; lo que agregó la otra va al final.
  List<P> _conMiOrden(List<P> lista, List<P> nuevos) {
    final todos = {for (final p in [...lista, ...nuevos]) p.id: p};
    return [
      for (final p in _l) if (todos.remove(p.id) case final q?) q,
      ...todos.values,
    ];
  }

  /// Vale el suyo; lo que agregué yo va al final de su grupo.
  List<P> _conSuOrden(List<P> lista, List<P> nuevos) {
    final l = [...lista];
    for (final p in nuevos) {
      _alFinal(l, p, (q) => q.activo && juntas(q, p));
    }
    return l;
  }
}
