import 'dart:async';

import 'vista_borrador.dart';
import 'vista_datos.dart';

// Editar los recorridos de un sitio: en qué va, qué se le dice a la persona y cuándo se manda (docs/disenos/vista-editar-recorridos.md).
// Qué cambia en la lista lo decide `Borrador`; quién puede, qué lugar vale y si alguien se adelantó, la base.

enum PasoEdicion { cargando, noAbrio, sinPermiso, sinModulo, lista }

/// Algo que se confirma antes de hacerlo.
class Pregunta {
  const Pregunta(this.texto, this.si, this.no, this.alSi);
  final String texto, si, no;
  final void Function() alSi;
}

/// Lo último que pasó, y si hay algo que corregir.
typedef Aviso = ({String texto, bool mal});

class EdicionRecorridos {
  EdicionRecorridos({
    required this.datos,
    required SitioVista? Function() sitio,
    required FichaVista Function() ficha,
    required void Function() alCambiar,
    required void Function(int) ponerHoja,
    required Future<void> Function() alGuardar,
    this.puesto,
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

  /// Se cerró: una respuesta que llegue tarde no toca nada.
  bool _viva = true;
  void cerrar() => _viva = false;

  PasoEdicion paso = PasoEdicion.cargando;
  late AjustesRonda ajustes;
  late Borrador borrador;
  String _marca = '';

  /// De quién es el recorrido en pantalla. Nulo: de todo el sitio.
  String? puesto;

  /// El punto abierto.
  String? elegido;
  PuntoEditado? get punto => paso == PasoEdicion.lista ? borrador.punto(elegido) : null;

  /// Cada toque en el mapa agrega un punto.
  bool poniendo = false;
  bool conQr = false; // se ven los QR del recorrido
  bool ocupada = false; // se está mandando algo
  bool conflicto = false; // otra persona cambió los puntos
  bool sinReleer = false; // se guardó, y no se sabe cómo quedó
  Aviso? aviso;
  Pregunta? pregunta;

  bool get lista => paso == PasoEdicion.lista;
  bool get editable => lista && !ocupada && !sinReleer;
  int get cambios => lista ? borrador.cambios : 0;

  /// Hay algo que mandar o que confirmar: Guardar está a la vista y salir pregunta.
  bool get porGuardar => lista && !sinReleer && borrador.porGuardar;
  List<PuntoEditado> get recorrido => lista ? borrador.de(puesto) : const [];
  PuestoVista? get deQuien => lista ? ajustes.puestos.where((p) => p.id == puesto).firstOrNull : null;

  /// Quien está haciendo ahora el recorrido en pantalla recibe lo que se guarde.
  bool get hayRonda => lista && (_ficha().rondas?.rondas.any((r) => r.abierta && (!ajustes.porPuesto || r.puestoId == puesto)) ?? false);

  // ─────────── Abrir ───────────

  Future<void> abrir() async {
    paso = PasoEdicion.cargando;
    _alCambiar();
    final EditorVista leido;
    try {
      leido = await datos.editor(id);
    } on SinPermiso {
      return _termina(PasoEdicion.sinPermiso);
    } on SinModulo {
      return _termina(PasoEdicion.sinModulo);
    } catch (_) {
      return _termina(PasoEdicion.noAbrio); // se le dice a la persona, con Reintentar
    }
    if (!_viva) return;
    // La base deja leer el recorrido sin el módulo, pero no guardarlo.
    if (_ficha().rondas?.estado == EstadoRondas.sinModulo) return _termina(PasoEdicion.sinModulo);
    _tomar(leido);
    paso = PasoEdicion.lista;
    if (!ajustes.porPuesto) {
      puesto = null;
    } else if (deQuien == null) {
      puesto = ajustes.puestos.firstOrNull?.id;
    }
    _alEntrar();
    _alCambiar();
  }

  void _termina(PasoEdicion p) {
    if (!_viva) return;
    paso = p;
    poniendo = false;
    pregunta = null;
    aviso = null;
    _alCambiar();
  }

  void _tomar(EditorVista l) {
    ajustes = l.ajustes;
    _marca = l.marca;
    borrador = Borrador(l.puntos, vivos: _vivos, porPuesto: ajustes.porPuesto);
    conflicto = sinReleer = false;
  }

  Set<String> get _vivos => {for (final p in ajustes.puestos) p.id};

  /// Un recorrido vacío empieza poniendo puntos, con el mapa libre.
  void _alEntrar() {
    poniendo = editable && recorrido.isEmpty && (sitio?.enMapa ?? false);
    _ponerHoja(poniendo ? 0 : 1);
  }

  void elegirPuesto(String? p) {
    if (p == puesto) return;
    puesto = p;
    elegido = null;
    aviso = null;
    _alEntrar();
    _alCambiar();
  }

  // ─────────── El mapa y la lista ───────────

  void poner(bool v) {
    if (v && (!editable || !(sitio?.enMapa ?? false))) return;
    if (v && borrador.lleno) return _di(_kTope, mal: true);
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
    if (borrador.agregar(ajustes.porPuesto ? puesto : null, lugar) == null) {
      poniendo = false;
      _ponerHoja(1);
      return _di(_kTope, mal: true);
    }
    _alCambiar();
  }

  void mover(String id, (double, double) lugar) {
    if (!editable) return _alCambiar(); // el número vuelve a su lugar
    final antes = borrador.punto(id);
    if (antes == null) return;
    borrador.mover(id, lugar);
    elegido = id;
    aviso = antes.confirmado ? (texto: _kMovioConfirmado, mal: false) : null;
    _alCambiar();
  }

  void elegir(String? id) {
    poniendo = false;
    elegido = id == elegido ? null : id;
    conQr = false;
    aviso = null;
    _ponerHoja(1);
    _alCambiar();
  }

  void pasar(int cuanto) => _cambia(() => borrador.pasar(elegido!, cuanto, puesto));
  void renombrar(String nombre) => _cambia(() => borrador.renombrar(elegido!, nombre));
  void instruir(String texto) => _cambia(() => borrador.instruir(elegido!, texto));
  void quitar() => _cambia(() {
        borrador.quitar(elegido!);
        elegido = null;
      });
  void deshacer() => _cambia(borrador.deshacer);
  void volverAPoner(String id) => _cambia(() {
        if (!borrador.volverAPoner(id)) aviso = (texto: _kTope, mal: true);
      });

  void _cambia(void Function() que) {
    if (!editable) return;
    aviso = null;
    que();
    _alCambiar();
  }

  void verQr(bool v) {
    conQr = v;
    poniendo = false;
    _ponerHoja(v ? 2 : 1);
    _alCambiar();
  }

  // ─────────── Guardar los puntos ───────────

  Future<void> guardar() async {
    if (!editable || conflicto) return;
    if (borrador.sinNombre case final p?) {
      if (ajustes.porPuesto) puesto = p.puestoId;
      elegido = p.id;
      return _di(_kNombre, mal: true);
    }
    ocupada = true;
    poniendo = false;
    aviso = null;
    _alCambiar();
    final eran = recorrido.length, de = ajustes.porPuesto ? deQuien?.nombre : null;
    try {
      await _mandar();
    } catch (e) {
      return _noGuardo(e);
    }
    if (!_viva) return;
    unawaited(_alGuardar());
    await _releer('Guardado. ${eran == 1 ? '1 punto' : '$eran puntos'} en ${de ?? 'todo el sitio'}.');
  }

  Future<void> _mandar() async {
    for (var vuelta = 1;; vuelta++) {
      if (borrador.dudoso) await _verSiEntro();
      if (!_viva) return;
      final antes = borrador.dudoso; // uno anterior sigue sin aclararse, y puede entrar mientras viaja este
      try {
        return await datos.guardarPuntos(id, borrador.mandar(), _marca);
      } on Rechazo catch (e) {
        borrador.rechazado();
        if (e is! OtraPersona || !antes || vuelta == 2) rethrow;
      }
    }
  }

  /// Hay envíos sin respuesta. Si uno entró, y nadie más tocó nada, lo de ahora va encima de él.
  Future<void> _verSiEntro() async {
    final l = await datos.editor(id);
    if (!_viva || l.marca == _marca) return;
    if (!borrador.esLoMandado(l.puntos)) throw const OtraPersona();
    ajustes = l.ajustes;
    borrador = borrador.sobre(l.puntos, vivos: _vivos).borrador;
    _marca = l.marca;
  }

  void _noGuardo(Object e) {
    if (!_viva) return;
    ocupada = false;
    switch (e) {
      case SinPermiso():
        return _termina(PasoEdicion.sinPermiso);
      case SinModulo():
        return _termina(PasoEdicion.sinModulo);
      case OtraPersona():
        conflicto = true;
        elegido = null;
        _ponerHoja(1);
      case NoAceptado(:final porque, :final punto):
        if (borrador.punto(punto) case final p?) {
          if (ajustes.porPuesto) puesto = p.puestoId;
          elegido = p.id;
        }
        aviso = (texto: porque, mal: true);
      default:
        aviso = (texto: 'No sabemos si se guardó: la base de pruebas no respondió. Lo suyo sigue aquí; toque Guardar otra vez para confirmarlo.', mal: true);
    }
    _alCambiar();
  }

  /// Después de guardar siempre se lee otra vez: la base puso los códigos, y la marca es otra.
  Future<void> _releer(String dice) async {
    try {
      final l = await datos.editor(id);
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

  // ─────────── Otra persona cambió los puntos ───────────

  Future<void> ponerLoMio() async {
    if (ocupada || !conflicto) return;
    ocupada = true;
    aviso = null;
    _alCambiar();
    try {
      final l = await datos.editor(id);
      if (!_viva) return;
      final r = (borrador..porPuesto = l.ajustes.porPuesto).sobre(l.puntos, vivos: {for (final p in l.ajustes.puestos) p.id});
      _tomar(l);
      borrador = r.borrador;
      if (!ajustes.porPuesto) {
        puesto = null;
      } else if (puesto != null && deQuien == null) {
        puesto = ajustes.puestos.firstOrNull?.id;
      }
      aviso = (
        texto: [
          for (final n in r.perdidos) 'Quitaron $n: su cambio ahí no se puede poner.',
          cambios == 0 ? 'Lo suyo ya estaba guardado.' : 'Revise el recorrido en el mapa y toque Guardar.',
        ].join(' '),
        mal: false
      );
    } on SinPermiso {
      ocupada = false;
      return _termina(PasoEdicion.sinPermiso);
    } catch (_) {
      if (!_viva) return;
      aviso = (texto: 'La base de pruebas no respondió. Lo suyo sigue aquí; toque otra vez.', mal: true);
    }
    ocupada = false;
    _alCambiar();
  }

  void descartarLoMio() => preguntar(Pregunta(
        cambios == 0 ? 'Verá el recorrido como está ahora en la base.' : cambios == 1 ? 'Se pierde el punto que cambió.' : 'Se pierden los $cambios puntos que cambió.',
        'Descartar',
        'Cancelar',
        () {
          elegido = null;
          unawaited(abrir());
        },
      ));

  // ─────────── Cómo se hacen las rondas ───────────

  void elegirMetodo(MetodoRonda m) {
    if (!editable || m == ajustes.metodo) return;
    void hacer() => unawaited(_ajustar(() => datos.ajustar(id, ajustes, metodo: m), m == MetodoRonda.foto ? _kEsFoto : _kEsQr));
    ajustes.encendidas ? preguntar(Pregunta(_kSeCancela, 'Cambiar', 'Cancelar', hacer)) : hacer();
  }

  void ponerPorPuesto(bool v) {
    if (!editable) return;
    void hacer() => unawaited(_ajustar(() => datos.ajustar(id, ajustes, porPuesto: v), v ? null : kUnaRonda));
    ajustes.encendidas ? preguntar(Pregunta(_kSeCancela, 'Cambiar', 'Cancelar', hacer)) : hacer();
  }

  void encender(bool v) {
    if (!editable) return;
    if (v && ajustes.metodo == null) return _di('Elija primero cómo se marca cada punto: foto o QR.', mal: true);
    if (v && !borrador.hayGuardados) return _di('Ponga y guarde al menos un punto antes de encender las rondas.', mal: true);
    void hacer() => unawaited(_ajustar(() => datos.ajustar(id, ajustes, encendidas: v), v ? 'Encendidas. ${ajustes.horario}' : null));
    v ? hacer() : preguntar(Pregunta('Nadie tendrá que hacer el recorrido hasta que las encienda otra vez.', 'Apagar', 'Cancelar', hacer));
  }

  /// Se manda ese dato y nada más; los puntos sin guardar siguen en el borrador.
  Future<void> _ajustar(Future<AjustesRonda> Function() que, String? dice) async {
    ocupada = true;
    aviso = null;
    _alCambiar();
    try {
      final a = await que();
      if (!_viva) return;
      final antes = ajustes.porPuesto;
      ajustes = a;
      borrador.porPuesto = a.porPuesto;
      if (antes != a.porPuesto) {
        puesto = a.porPuesto ? a.puestos.firstOrNull?.id : null;
        elegido = null;
      }
      aviso = dice == null ? null : (texto: dice, mal: false);
      unawaited(_alGuardar());
    } on SinPermiso {
      ocupada = false;
      return _termina(PasoEdicion.sinPermiso);
    } on SinModulo {
      ocupada = false;
      return _termina(PasoEdicion.sinModulo);
    } on NoAceptado catch (e) {
      aviso = (texto: e.porque, mal: true);
    } catch (_) {
      aviso = (texto: 'No se cambió: la base de pruebas no respondió. Toque otra vez.', mal: true);
    }
    if (!_viva) return;
    ocupada = false;
    _alCambiar();
  }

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

  void _di(String texto, {required bool mal}) {
    aviso = (texto: texto, mal: mal);
    _alCambiar();
  }
}

const kUnaRonda = 'Este sitio tiene una sola ronda con los puntos de todos los puestos.';
const _kTope = 'Un sitio puede tener hasta 60 puntos.';
const _kNombre = 'Póngale un nombre de 2 letras o más, para que el guarda sepa cuál es.';
const _kMovioConfirmado =
    'Lo movió: hay que confirmarlo otra vez con GPS. El QR sigue siendo el mismo. Si el punto cambió de lugar de verdad, mueva también el QR pegado.';
const _kSeCancela = 'La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio.';
const _kEsFoto = 'El guarda toma una foto en cada punto. No hay nada que imprimir.';
const _kEsQr = 'Cada punto necesita su QR impreso y pegado. Hasta entonces nadie podrá marcarlos.';
