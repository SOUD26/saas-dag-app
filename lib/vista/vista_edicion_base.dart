import 'dart:async';

import 'vista_datos.dart';
import 'vista_lleva.dart';

enum PasoEdicion { cargando, noAbrio, sinPermiso, sinModulo, lista }

/// Algo que se confirma antes de hacerlo.
class Pregunta {
  const Pregunta(this.texto, this.si, this.no, this.alSi);
  final String texto, si, no;
  final void Function() alSi;
}

/// Lo último que pasó, y si hay algo que corregir.
typedef Aviso = ({String texto, bool mal});

/// Editar una lista de cosas puestas en el mapa de un sitio: en qué va, qué se le dice a la persona y cuándo se manda. Es una sola para los
/// recorridos, las entradas y cámaras, y el contorno. Qué cambia en la lista lo decide [LoQueLleva]; quién puede, qué lugar vale y si alguien se adelantó,
/// la base. [L]: lo que contesta la base al leer.
abstract class Edicion<L extends LecturaDeSitio, P extends Puesta<P>, B extends LoQueLleva<P, B>> {
  Edicion({
    required this.datos,
    required SitioVista? Function() sitio,
    required FichaVista Function() ficha,
    required void Function() alCambiar,
    required void Function(int) ponerHoja,
    required Future<void> Function() alGuardar,
  })  : _sitio = sitio,
        _ficha = ficha,
        _alCambiar = alCambiar,
        _ponerHoja = ponerHoja,
        _alGuardar = alGuardar,
        id = sitio()!.id {
    unawaited(abrir());
  }

  final VistaDatos datos;
  final String id; // del sitio
  final SitioVista? Function() _sitio;
  final FichaVista Function() _ficha;
  final void Function() _alCambiar;
  final void Function(int) _ponerHoja;
  final Future<void> Function() _alGuardar;
  SitioVista? get sitio => _sitio();
  FichaVista get ficha => _ficha();
  void avisar() => _alCambiar();
  void ponerHoja(int h) => _ponerHoja(h);

  // ─────────── Lo que cambia de una lista a otra ───────────

  Future<L> leer();
  Future<void> mandar(List<P> lista, String marca);

  /// Un borrador recién hecho con lo que hay en la base.
  B borradorDe(L l);

  /// Lo demás que trae la lectura.
  void tomarLoDemas(L l) {}
  bool get sinModulo => false;

  /// Acaba de abrir, o de juntar lo de dos personas: que en pantalla no quede algo que ya no existe.
  void acomodar({required bool alAbrir}) {}

  /// Con qué empieza el mapa.
  void alEntrar() => ponerHoja(1);

  /// Se tocó el mapa ahí. Nulo si ya no cabe otra.
  P? nueva((double, double) lugar) => null;
  void alPoner(P p) {}

  /// Que se vea [p], que hay que corregir.
  void mostrar(P p) => elegido = p.id;

  /// La base dijo cuál no acepta.
  void senalar(String? cual) {
    if (borrador.punto(cual) case final p?) mostrar(p);
  }

  String? alMover(P antes) => null;

  /// El botón atrás deja de poner cosas, y no sale todavía.
  bool get dejaDePoner => true;

  /// La barra de Guardar sigue a la vista mientras se ponen cosas.
  bool get guardaPoniendo => false;

  /// Lo escrito toca algo que la persona tiene que saber antes de mandarlo: se lee la base en ese momento.
  bool get hayQueRevisar => false;

  /// Lo que hay que decirle con lo que hay en [hoy]. Nulo: se manda. Si dice que sí, sigue [seguir].
  FutureOr<Pregunta?> antesDeGuardar(L hoy, void Function() seguir) => null;
  String get noSePudoRevisar => 'No se pudo revisar.';

  String get dondeQuedo; // "Guardado. ..."
  String get losQueEdita; // "el recorrido"
  String get comoQueda; // si se descarta lo propio
  String sePierden(int cuantos);
  String get esTope;
  String get esIncompleta;

  // ─────────── En qué va ───────────

  /// Se cerró: una respuesta que llegue tarde no toca nada.
  bool _viva = true;
  bool get viva => _viva;
  void cerrar() => _viva = false;

  PasoEdicion paso = PasoEdicion.cargando;
  late B borrador;
  String _marca = '';

  /// Lo que está abierto.
  String? elegido;
  P? get punto => lista ? borrador.punto(elegido) : null;

  /// Cada toque en el mapa pone algo.
  bool poniendo = false;
  bool ocupada = false; // se está mandando algo
  bool conflicto = false; // otra persona cambió la lista
  bool sinReleer = false; // se guardó, y no se sabe cómo quedó
  Aviso? aviso;
  Pregunta? pregunta;

  bool get lista => paso == PasoEdicion.lista;

  /// Con una pregunta abierta no se cambia nada: se contesta sobre lo que se está viendo.
  bool get editable => lista && !ocupada && !sinReleer && pregunta == null;
  int get cambios => lista ? borrador.cambios : 0;

  /// Hay algo que mandar o que confirmar: Guardar está a la vista y salir pregunta.
  bool get porGuardar => lista && !sinReleer && borrador.porGuardar;

  // ─────────── Abrir ───────────

  Future<void> abrir() async {
    paso = PasoEdicion.cargando;
    _alCambiar();
    final L leido;
    try {
      leido = await leer();
    } on SinPermiso {
      return termina(PasoEdicion.sinPermiso);
    } on SinModulo {
      return termina(PasoEdicion.sinModulo);
    } catch (_) {
      return termina(PasoEdicion.noAbrio); // se le dice a la persona, con Reintentar
    }
    if (!_viva) return;
    if (sinModulo) return termina(PasoEdicion.sinModulo);
    _tomar(leido);
    paso = PasoEdicion.lista;
    acomodar(alAbrir: true);
    alEntrar();
    _alCambiar();
  }

  void termina(PasoEdicion p) {
    if (!_viva) return;
    paso = p;
    poniendo = false;
    pregunta = null;
    aviso = null;
    _alCambiar();
  }

  void _tomar(L l) {
    tomarLoDemas(l);
    _marca = l.marca;
    borrador = borradorDe(l);
    conflicto = sinReleer = false;
  }

  // ─────────── El mapa y la lista ───────────

  void poner(bool v) {
    if (v && (!editable || !(sitio?.enMapa ?? false))) return;
    if (v && borrador.lleno) return di(esTope, mal: true);
    poniendo = v;
    elegido = null;
    aviso = null;
    _ponerHoja(v ? 0 : 1);
    _alCambiar();
  }

  /// Se tocó el mapa ahí.
  void tocarLugar((double, double) lugar) {
    if (!poniendo || !editable) return;
    aviso = null;
    final p = nueva(lugar);
    if (p == null) {
      poniendo = false;
      _ponerHoja(1);
      return di(esTope, mal: true);
    }
    alPoner(p);
    _alCambiar();
  }

  void mover(String id, (double, double) lugar) {
    if (!editable) return _alCambiar(); // en el mapa vuelve a su lugar
    final antes = borrador.punto(id);
    if (antes == null) return;
    borrador.mover(id, lugar);
    elegido = id;
    final dice = alMover(antes);
    aviso = dice == null ? null : (texto: dice, mal: false);
    _alCambiar();
  }

  void elegir(String? id) {
    poniendo = false;
    elegido = id == elegido ? null : id;
    aviso = null;
    _ponerHoja(1);
    _alCambiar();
  }

  void renombrar(String nombre) => cambia(() => borrador.renombrar(elegido!, nombre));
  void quitar() => cambia(() {
        borrador.quitar(elegido!);
        elegido = null;
      });
  void deshacer() => cambia(() => borrador.deshacer());
  void volverAPoner(String id) => cambia(() {
        if (!borrador.volverAPoner(id)) aviso = (texto: esTope, mal: true);
      });

  void cambia(void Function() que) {
    if (!editable) return;
    aviso = null;
    que();
    _alCambiar();
  }

  // ─────────── Guardar ───────────

  Future<void> guardar() async {
    if (!editable || conflicto) return;
    if (borrador.incompleta case final p?) {
      mostrar(p);
      return di(esIncompleta, mal: true);
    }
    ocupada = true;
    poniendo = false;
    aviso = null;
    _alCambiar();
    if (!hayQueRevisar) return _guardar();
    final leida = _marca;
    final Pregunta? ojo;
    try {
      final hoy = await leer();
      if (!_viva) return;
      _alcanzar(hoy); // antes de decirle qué toca su cambio, que sea suyo
      if (!borrador.porGuardar) return await _guardado(dondeQuedo); // lo que mandó antes ya había entrado
      ojo = await antesDeGuardar(hoy, () => unawaited(_guardar()));
    } on Rechazo catch (e) {
      return _noGuardo(e);
    } catch (_) {
      if (!_viva) return;
      ocupada = false;
      final queda = switch (null) {
        _ when borrador.dudoso => 'Seguimos sin saber si se guardó lo que mandó antes.',
        _ when _marca != leida => 'Lo que mandó antes sí se guardó; lo último, no.',
        _ => 'No se guardó nada.',
      };
      return preguntar(Pregunta('$noSePudoRevisar $queda', 'Reintentar', 'Volver', () => unawaited(guardar())));
    }
    if (!_viva) return;
    if (ojo == null) return _guardar();
    ocupada = false;
    preguntar(ojo);
  }

  Future<void> _guardar() async {
    ocupada = true;
    _alCambiar();
    final dice = dondeQuedo;
    try {
      await _mandar();
    } catch (e) {
      return _noGuardo(e);
    }
    if (!_viva) return;
    await _guardado(dice);
  }

  Future<void> _guardado(String dice) {
    unawaited(alGuardar());
    return _releer(dice);
  }

  Future<void> alGuardar() => _alGuardar();

  Future<void> _mandar() async {
    for (var vuelta = 1;; vuelta++) {
      if (borrador.dudoso) {
        final hoy = await leer();
        if (!_viva) return;
        _alcanzar(hoy);
      }
      final antes = borrador.dudoso; // uno anterior sigue sin aclararse, y puede entrar mientras viaja este
      try {
        return await mandar(borrador.mandar(), _marca);
      } on Rechazo catch (e) {
        borrador.rechazado();
        if (e is! OtraPersona || !antes || vuelta == 2) rethrow;
      }
    }
  }

  /// La base cambió desde que se leyó. Si fue por un envío propio sin respuesta, y nadie más tocó nada, lo de ahora va encima de él; si no, fue
  /// otra persona.
  void _alcanzar(L l) {
    if (l.marca == _marca) return;
    final hoy = borradorDe(l);
    if (!borrador.entroEn(hoy)) throw const OtraPersona();
    tomarLoDemas(l);
    borrador = borrador.juntar(hoy).borrador;
    _marca = l.marca;
  }

  void _noGuardo(Object e) {
    if (!_viva) return;
    ocupada = false;
    switch (e) {
      case SinPermiso():
        return termina(PasoEdicion.sinPermiso);
      case SinModulo():
        return termina(PasoEdicion.sinModulo);
      case OtraPersona():
        conflicto = true;
        elegido = null;
        _ponerHoja(1);
      case NoAceptado(:final porque, :final punto):
        senalar(punto);
        aviso = (texto: porque, mal: true);
      default:
        aviso = (texto: 'No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo.', mal: true);
    }
    _alCambiar();
  }

  /// Después de guardar siempre se lee otra vez: la base puso lo suyo, y la marca es otra.
  Future<void> _releer(String dice) async {
    try {
      final l = await leer();
      if (!_viva) return;
      _tomar(l);
      aviso = (texto: dice, mal: false);
    } catch (_) {
      if (!_viva) return;
      sinReleer = true;
      aviso = null;
    }
    ocupada = false;
    _alCambiar();
  }

  Future<void> releer() async {
    if (ocupada) return;
    ocupada = true;
    _alCambiar();
    await _releer('Guardado.');
  }

  // ─────────── Otra persona cambió la lista ───────────

  Future<void> ponerLoMio() async {
    if (ocupada || !conflicto) return;
    ocupada = true;
    aviso = null;
    _alCambiar();
    try {
      final l = await leer();
      if (!_viva) return;
      final mio = borrador;
      _tomar(l);
      final r = mio.juntar(borrador);
      borrador = r.borrador;
      acomodar(alAbrir: false);
      aviso = (
        texto: [
          for (final n in r.perdidos) 'Quitaron $n: su cambio ahí no se puede poner.',
          cambios == 0 ? 'Lo suyo ya estaba guardado.' : 'Revise $losQueEdita en el mapa y toque Guardar.',
        ].join(' '),
        mal: false
      );
    } on SinPermiso {
      ocupada = false;
      return termina(PasoEdicion.sinPermiso);
    } catch (_) {
      if (!_viva) return;
      aviso = (texto: 'La base de pruebas no respondió. Lo suyo sigue aquí; toque otra vez.', mal: true);
    }
    ocupada = false;
    _alCambiar();
  }

  void descartarLoMio() => preguntar(Pregunta(
        cambios == 0 ? comoQueda : sePierden(cambios),
        'Descartar',
        'Cancelar',
        () {
          elegido = null;
          unawaited(abrir());
        },
      ));

  // ─────────── Preguntas ───────────

  void preguntar(Pregunta p) {
    pregunta = p;
    aviso = null;
    _ponerHoja(1);
    _alCambiar();
  }

  void responder(bool si) {
    final p = pregunta;
    pregunta = null;
    if (poniendo) _ponerHoja(0);
    if (si) p?.alSi();
    _alCambiar();
  }

  void di(String texto, {required bool mal}) {
    aviso = (texto: texto, mal: mal);
    _alCambiar();
  }
}
