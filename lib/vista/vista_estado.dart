import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;

import '../theme.dart';
import '../util/clock.dart';
import '../widgets/load_state.dart' show LoadState;
import 'ejemplo.dart';
import 'vista_datos.dart';

/// Último día de la vista de prueba (docs/disenos/vista-de-prueba.md, "Cómo se acaba"). Alargarlo pide cambiar el diseño.
final kVistaTermina = DateTime(2027, 2, 28);

const kCadaCuanto = Duration(seconds: 60);

enum PasoVista { portada, entrar, cargando, sinRespuesta, rechazo, tablero, termino }

/// Colores de las personas. Ninguno es de estado (rojo, naranja, amarillo, verde) ni de entrada (verde, rojo, azul). Con más
/// guardas que colores se repiten: a cada uno lo distingue su nombre.
const kTintes = [
  Color(0xFF6A3FC4), Color(0xFF0E7490), Color(0xFFB0358F), Color(0xFF6B4A36), Color(0xFF2E3A59), Color(0xFF8E7CC3), Color(0xFF5FA3B3), Color(0xFFCF7FB5), //
];

/// Todo lo que la vista tiene cargado, y cuándo se borra. Cambiar de ejemplo a staging, de cuenta o de empresa pasa siempre
/// por [_limpiar]: nada de lo anterior queda, ni una respuesta que llegue tarde ([_vuelta]).
class VistaEstado extends ChangeNotifier {
  VistaEstado({required this.servidor, this.ahora = DateTime.now, EjemploVista? ejemplo})
      : ejemplo = ejemplo ?? EjemploVista(ahora: ahora) {
    if (_vencida) paso = PasoVista.termino;
    _oye = servidor.cerrada.listen((_) => _sesionCerrada());
    _reloj = Timer.periodic(kCadaCuanto, (_) => _pulso());
  }

  final ServidorVista servidor;
  final EjemploVista ejemplo;
  final DateTime Function() ahora;
  late final StreamSubscription<void> _oye;
  late final Timer _reloj;

  PasoVista paso = PasoVista.portada;
  String? mensaje; // qué se le dice a la persona en la portada, la entrada o el rechazo
  bool ocupado = false;

  VistaDatos? _datos;
  bool get esEjemplo => _datos?.fuente is EjemploVista;

  Quien? quien;
  List<Empresa> empresas = const [];
  Empresa? empresa; // la que mira el súper admin

  LoadState carga = LoadState();
  bool conLugares = true;
  List<SitioVista> sitios = const [];

  String? elegido;
  LoadState cargaFicha = LoadState();
  List<String> falloFicha = const [];
  FichaVista ficha = FichaVista();

  String? _guarda; // a quién se le abrió la ficha, dentro del sitio elegido
  String? get guardaElegido => _guarda;

  /// Nulo también cuando ya no está de turno: la ficha lo dice.
  GuardaVista? get guarda => sitio?.guardas.where((g) => g.id == _guarda).firstOrNull;

  final Map<String, int> _tintes = {};

  /// El color de cada persona, el mismo en la escena y en la ficha. Se reparte una vez: actualizar no lo cambia.
  Color colorDe(String guarda) => _tintes.containsKey(guarda) ? kTintes[_tintes[guarda]! % kTintes.length] : AppColors.muted;

  void _repartirTintes() {
    for (final s in sitios) {
      final usados = {for (final g in s.guardas) _tintes[g.id]};
      for (final g in s.guardas) {
        if (_tintes.containsKey(g.id)) continue;
        var n = 0;
        while (usados.contains(n)) {
          n++;
        }
        usados.add(_tintes[g.id] = n);
      }
    }
  }

  bool mapaCompleto = false;
  bool _visible = true;
  int _vuelta = 0;
  int? _enCurso; // vuelta que está cargando: no se pide otra mientras siga
  int _pulsos = 0;

  bool get _vencida => !ahora().isBefore(kVistaTermina);
  SitioVista? get sitio => sitios.where((s) => s.id == elegido).firstOrNull;

  void _limpiar(PasoVista a, {String? mensaje}) {
    _vuelta++;
    _enCurso = null;
    paso = a;
    this.mensaje = mensaje;
    ocupado = false;
    quien = null;
    empresas = const [];
    empresa = null;
    _limpiarEmpresa();
    mapaCompleto = false;
  }

  void _limpiarEmpresa() {
    carga = LoadState();
    conLugares = true;
    sitios = const [];
    _tintes.clear();
    _limpiarFicha();
    Clock.setFromDb(null);
  }

  void _limpiarFicha() {
    elegido = null;
    _guarda = null;
    cargaFicha = LoadState();
    falloFicha = const [];
    ficha = FichaVista();
  }

  bool _terminar() {
    if (!_vencida) return false;
    servidor.cerrar();
    _datos = null;
    _limpiar(PasoVista.termino);
    notifyListeners();
    return true;
  }

  // ─────────── De dónde salen los datos ───────────

  void portada() {
    if (_terminar()) return;
    servidor.cerrar();
    _datos = null;
    _limpiar(PasoVista.portada);
    notifyListeners();
  }

  Future<void> verEjemplo() async {
    if (_terminar()) return;
    servidor.cerrar();
    _limpiar(PasoVista.cargando);
    _datos = VistaDatos(ejemplo);
    notifyListeners();
    await _presentarse();
  }

  Future<void> verStaging() async {
    if (_terminar()) return;
    _limpiar(PasoVista.cargando);
    _datos = VistaDatos(servidor);
    notifyListeners();
    final v = _vuelta;
    final yaEntro = await servidor.abrir();
    if (v != _vuelta) return;
    if (yaEntro) return _presentarse();
    paso = PasoVista.entrar;
    notifyListeners();
  }

  Future<void> entrar(String correo, String clave) async {
    if (ocupado || _terminar()) return;
    ocupado = true;
    mensaje = null;
    notifyListeners();
    final v = _vuelta;
    final r = await servidor.entrar(correo, clave);
    if (v != _vuelta) return;
    ocupado = false;
    if (r == Entrada.bien) return _presentarse();
    mensaje = r == Entrada.claveMala
        ? 'El correo o la contraseña no coinciden. Aquí van los de la base de pruebas, no los de siempre.'
        : kSinRespuesta;
    notifyListeners();
  }

  Future<void> salir() async {
    if (esEjemplo) return portada();
    _limpiar(PasoVista.cargando);
    notifyListeners();
    final v = _vuelta;
    await servidor.salir();
    if (v != _vuelta) return;
    paso = PasoVista.entrar;
    notifyListeners();
  }

  void _sesionCerrada() {
    if (_datos?.fuente is! ServidorVista) return;
    _limpiar(PasoVista.entrar, mensaje: 'Su sesión se cerró. Entre otra vez.');
    notifyListeners();
  }

  /// Quién es, qué empresa mira y su tablero.
  Future<void> _presentarse() async {
    final datos = _datos!;
    final v = _vuelta;
    paso = PasoVista.cargando;
    notifyListeners();
    try {
      final q = await datos.quien();
      if (v != _vuelta) return;
      if (q != null && q.rol != null && !q.puedeMirar) {
        return _rechazar('Esta vista es para administrador, supervisor y monitoreo. Use la app de siempre.');
      }
      if (q == null || !q.activo || !q.puedeMirar) {
        return _rechazar('Esta cuenta no está activa en la base de pruebas. Entre con otra o mire los datos de ejemplo.');
      }
      final lista = q.esSuper ? await datos.empresas() : const <Empresa>[];
      if (v != _vuelta) return;
      quien = q;
      empresas = lista;
      empresa = q.esSuper ? lista.firstOrNull : null;
      Clock.setFromDb((empresa ?? q.empresa)?.formatoHora);
    } catch (_) {
      // La falla se le dice a la persona, con su botón de reintentar.
      if (v != _vuelta) return;
      paso = PasoVista.sinRespuesta;
      mensaje = kSinRespuesta;
      return notifyListeners();
    }
    paso = PasoVista.tablero;
    notifyListeners();
    await cargar();
  }

  void _rechazar(String por) {
    paso = PasoVista.rechazo;
    mensaje = por;
    notifyListeners();
  }

  Future<void> reintentarEntrada() => _presentarse();

  Future<void> elegirEmpresa(Empresa e) async {
    if (e.id == empresa?.id || !(quien?.esSuper ?? false)) return;
    _vuelta++;
    _enCurso = null;
    _limpiarEmpresa();
    empresa = e;
    Clock.setFromDb(e.formatoHora);
    notifyListeners();
    await cargar();
  }

  // ─────────── Cargas ───────────

  Future<void> cargar() async {
    final datos = _datos, q = quien;
    if (paso != PasoVista.tablero || datos == null || q == null || _enCurso == _vuelta) return;
    if (q.esSuper && empresa == null) {
      carga.ok();
      return notifyListeners();
    }
    final v = _enCurso = _vuelta;
    try {
      final r = await datos.sitios(empresa: empresa?.id, antes: sitios);
      if (v != _vuelta) return;
      sitios = r.sitios;
      _repartirTintes();
      conLugares = r.conLugares;
      r.completo && r.conLugares ? carga.ok(now: ahora()) : carga.fail();
      if (elegido != null && sitio == null) _limpiarFicha(); // ya no es suyo
    } catch (_) {
      if (v != _vuelta) return;
      datos.sinConfirmar(sitios);
      carga.fail();
    }
    notifyListeners();
    await _cargarFicha();
    if (v == _vuelta) _enCurso = null;
  }

  Future<void> _cargarFicha() async {
    final id = elegido, datos = _datos, q = quien;
    if (id == null || datos == null || q == null) return;
    final v = _vuelta;
    final r = await datos.ficha(id, q, antes: ficha);
    if (v != _vuelta || id != elegido) return;
    ficha = r.ficha;
    falloFicha = r.fallo;
    r.fallo.isEmpty ? cargaFicha.ok(now: ahora()) : cargaFicha.fail();
    notifyListeners();
  }

  Future<void> elegir(String? id) async {
    if (id == elegido) return;
    _limpiarFicha();
    elegido = id;
    notifyListeners();
    await _cargarFicha();
  }

  /// Abre la ficha de un guarda del sitio elegido, o vuelve a la del sitio (nulo).
  void elegirGuarda(String? id) {
    if (id == _guarda || sitio == null) return;
    _guarda = id;
    notifyListeners();
  }

  Future<void> reintentarFicha() => _cargarFicha();

  void ponerMapaCompleto(bool v) {
    mapaCompleto = v;
    notifyListeners();
  }

  // ─────────── Cada cuánto ───────────

  /// La página se tapó o volvió: tapada no pide nada; al volver, se actualiza.
  void visible(bool v) {
    if (v == _visible) return;
    _visible = v;
    if (v) {
      _pulsos = 0;
      _pulso();
    }
  }

  void _pulso() {
    if (!_visible || paso == PasoVista.termino || _terminar()) return;
    if (paso != PasoVista.tablero) return;
    if (!esEjemplo && _pulsos++ % 5 == 0) unawaited(servidor.verificar());
    unawaited(cargar());
  }

  @override
  void dispose() {
    _vuelta++;
    _reloj.cancel();
    unawaited(_oye.cancel());
    super.dispose();
  }
}

const kSinRespuesta =
    'La base de pruebas no responde. No es su contraseña: intente en unos minutos o mire los datos de ejemplo.';
