import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;

import '../models/profile.dart' show AppRole;
import '../theme.dart';
import '../util/clock.dart';
import '../widgets/load_state.dart' show LoadState, loadPart;
import 'vista_datos.dart';
import 'vista_edicion.dart';
import 'vista_contorno.dart';
import 'vista_edicion_contorno.dart';
import 'vista_edicion_marcas.dart';
import 'vista_fotos.dart';
import 'vista_lugares.dart' show corrigeUbicacion, enElMundo;
import 'vista_modelo.dart' show FallaModelo;
import 'vista_ven.dart';

/// Último día de la vista de prueba (docs/disenos/vista-de-prueba.md, "Cómo se acaba"). Alargarlo pide cambiar el diseño.
final kVistaTermina = DateTime(2027, 2, 28);

const kCadaCuanto = Duration(seconds: 60);

/// Lo que tarda cada paso al reproducir una ronda.
const kPasoRonda = Duration(milliseconds: 950);

enum PasoVista { entrar, cargando, sinRespuesta, rechazo, tablero, termino }

/// Colores de las personas: los cuatro del diseño y cuatro más. Ninguno es de estado (rojo, naranja, amarillo, verde) ni de
/// entrada (verde, rojo, azul). Con más guardas que colores se repiten: a cada uno lo distingue su nombre.
const kTintes = [
  Color(0xFF7C5CFC), Color(0xFF0F9DB8), Color(0xFFD6409F), Color(0xFFA0714F), Color(0xFF2E3A59), Color(0xFF8E7CC3), Color(0xFF5FA3B3), Color(0xFFCF7FB5), //
];

/// Todo lo que la vista tiene cargado, y cuándo se borra. Cambiar de cuenta o de empresa pasa siempre
/// por [_limpiar]: nada de lo anterior queda, ni una respuesta que llegue tarde ([_vuelta]).
class VistaEstado extends ChangeNotifier {
  VistaEstado({required this.servidor, this.ahora = DateTime.now}) {
    if (_vencida) paso = PasoVista.termino;
    _oye = servidor.cerrada.listen((_) => _sesionCerrada());
    _reloj = Timer.periodic(kCadaCuanto, (_) => _pulso());
  }

  final ServidorVista servidor;
  final DateTime Function() ahora;
  late final StreamSubscription<void> _oye;
  late final Timer _reloj;

  PasoVista paso = PasoVista.cargando;
  String? mensaje; // qué se le dice a la persona en la entrada o el rechazo
  bool ocupado = false;

  VistaDatos? _datos;
  Quien? quien;
  List<Empresa> empresas = const [];
  Empresa? empresa; // la que mira el súper admin

  LoadState carga = LoadState();
  bool conLugares = true;
  List<SitioVista> sitios = const [];

  /// Cuántas veces terminó de actualizarse, bien o mal: la escena vuelve a pedir ahí los edificios que no le llegaron.
  int cargas = 0;

  String? elegido;
  LoadState cargaFicha = LoadState();
  Set<ParteFicha> falloFicha = const {};
  FichaVista ficha = FichaVista();
  late final FotosVista fotos = FotosVista(notifyListeners);

  /// Esa parte de la ficha llegó bien la última vez: solo entonces se puede leer "ninguno" o "no tiene".
  bool confirmada(ParteFicha p) => !cargaFicha.waiting && !falloFicha.contains(p);

  /// Lo que no se pudo actualizar de la ficha abierta: la de un guarda solo habla de su propia foto.
  String? get faltaFicha {
    final sin = [for (final g in sitio?.guardas ?? const <GuardaVista>[]) if ((_guarda == null || g.id == _guarda) && fotos.sinRespuesta(g.id)) g.nombre];
    // Se piden a la vez: si no llegó ninguna de las dos, se dicen juntas.
    final mal = {...falloFicha, if (lugar.carga.failed) ParteFicha.ubicacion, if (camino.carga.failed) ParteFicha.camino};
    final ambas = falloFicha.containsAll(const {ParteFicha.nombres, ParteFicha.fotos});
    final partes = [
      for (final p in ParteFicha.values)
        if (mal.contains(p) && !(ambas && p == ParteFicha.fotos)) ambas && p == ParteFicha.nombres ? 'los nombres y las fotos' : p.nombre,
      if (sin.length == 1) _guarda == null ? 'la foto de ${sin.single}' : 'la foto',
      if (sin.length > 1) '${sin.length} fotos',
    ];
    return partes.isEmpty ? null : partes.join(', ');
  }

  /// Desde cuándo está sin actualizar: la hora de la más vieja de las partes que fallaron. Nula si alguna no ha llegado nunca.
  DateTime? get fichaDesde {
    final horas = [for (final c in [cargaFicha, lugar.carga, camino.carga]) if (c.failed) c.at];
    return horas.isEmpty ? cargaFicha.at : horas.contains(null) ? null : horas.nonNulls.reduce((a, b) => a.isBefore(b) ? a : b);
  }

  /// Quién reportó un incidente. Nulo si la base no dio su nombre.
  String? autorDe(IncidenteVista i) => nombreDe(i.autorId);

  String? _guarda; // a quién se le abrió la ficha, dentro del sitio elegido
  String? get guardaElegido => _guarda;

  /// Nulo también cuando ya no está de turno: la ficha lo dice.
  GuardaVista? get guarda => sitio?.guardas.where((g) => g.id == _guarda).firstOrNull;

  /// Cómo se llama alguien, si está de turno o la base dio su nombre.
  String? nombreDe(String? id) => sitio?.guardas.where((g) => g.id == id).firstOrNull?.nombre ?? ficha.nombres[id];

  // ─────────── Dónde está, y por dónde caminó ───────────

  /// La ubicación del guarda abierto. Sin valor: no ha llegado, o quien mira no puede verla.
  late final lugar = Aparte<LugarVista>(notifyListeners);

  /// Por dónde se caminó la ronda abierta, un tramo por persona. Vacío: no se guardó.
  late final camino = Aparte<List<TramoVista>>(notifyListeners);

  /// Pide lo del guarda y lo de la ronda que están abiertos. Lo que llegue cuando ya se abrió otra cosa no se usa.
  Future<void> _seguir() async {
    final datos = _datos, s = elegido, g = guarda, r = ronda;
    if (datos == null || s == null) return;
    await Future.wait([
      if (g != null) lugar.traer(datos.lugar(g.id, s), ahora),
      if (r != null) camino.traer(datos.camino(r.id), ahora),
    ]);
  }

  // ─────────── La ronda abierta ───────────

  String? _ronda;
  String? get rondaElegida => _ronda;

  /// Nula también cuando ya no llega: la ficha lo dice.
  RondaVista? get ronda => _ronda == null ? null : ficha.rondas?.rondas.where((r) => r.id == _ronda).firstOrNull;

  /// Hasta qué momento se está viendo. Nulo: hasta el final, que en una abierta es ahora.
  DateTime? _mira;
  Timer? _corre;
  bool get reproduciendo => _corre != null;
  int _hojaAntes = 0;

  /// De cuándo a cuándo se reproduce: del comienzo a su última lectura (de un punto o de por dónde iba), o a ahora si sigue abierta. Nulo si no hay nada que recorrer.
  (DateTime, DateTime)? get tramoRonda {
    final r = ronda;
    if (r == null) return null;
    final horas = [for (final p in r.leidos) p.leido!, for (final t in camino.valor ?? const <TramoVista>[]) for (final p in t.pasos) p.hora]..sort();
    final primera = horas.firstOrNull, ultima = horas.lastOrNull;
    final desde = primera != null && primera.isBefore(r.empieza) ? primera : r.empieza;
    final ya = ahora(), hasta = !r.abierta ? ultima : ultima != null && ultima.isAfter(ya) ? ultima : ya;
    return hasta == null || !hasta.isAfter(desde) ? null : (desde, hasta);
  }

  /// El momento que se está viendo. El final es de verdad el final: una lectura de ese mismo minuto ya cuenta.
  DateTime get miraRonda {
    final t = tramoRonda;
    if (t == null) return ahora();
    return _mira == null || _mira!.isAfter(t.$2) ? t.$2 : _mira!;
  }

  bool get rondaAlFinal => _mira == null || !miraRonda.isBefore(tramoRonda?.$2 ?? miraRonda);

  /// Abre una ronda del guarda elegido: una abierta empieza a reproducirse; una terminada sale completa.
  void elegirRonda(String? id) {
    if (id == _ronda || (id != null && _guarda == null)) return;
    if (_ronda == null) {
      _hojaAntes = hoja;
      hoja = 0; // la escena, primero
    } else if (id == null) {
      hoja = _hojaAntes;
    }
    _pararRonda();
    _mira = null;
    _ronda = id;
    camino.soltar();
    unawaited(_seguir());
    if (ronda?.abierta ?? false) return reproducir();
    notifyListeners();
  }

  void _pararRonda() {
    _corre?.cancel();
    _corre = null;
  }

  void _soltarRonda() {
    _pararRonda();
    _ronda = null;
    _mira = null;
    camino.soltar();
  }

  /// Cada paso dura [kPasoRonda] y avanza un minuto; en una ronda larga, más, para que nunca pase de unos 30 pasos.
  void reproducir() {
    final t = tramoRonda;
    _pararRonda();
    if (t != null) {
      if (rondaAlFinal) _mira = t.$1;
      final paso = Duration(minutes: math.max(1, (t.$2.difference(t.$1).inMinutes / 30).ceil()));
      _corre = Timer.periodic(kPasoRonda, (_) {
        final fin = tramoRonda?.$2, sigue = miraRonda.add(paso);
        if (fin == null || !sigue.isBefore(fin)) {
          _pararRonda();
          _mira = null;
        } else {
          _mira = sigue;
        }
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void pausar() {
    _pararRonda();
    notifyListeners();
  }

  /// Lleva la ronda a esa parte de su tiempo (0 a 1) y la deja ahí.
  void moverRonda(double parte) {
    final t = tramoRonda;
    if (t == null) return;
    _pararRonda();
    _mira = parte >= 1 ? null : t.$1.add(t.$2.difference(t.$1) * math.max(0, parte));
    notifyListeners();
  }

  // ─────────── Editar los recorridos, las entradas y cámaras, y el contorno ───────────

  /// Con esto abierto, el mapa y la ficha son de lo que se edita. La ficha de donde se vino sigue debajo.
  Edicion? edicion;

  /// Abre los recorridos del sitio, en los de ese puesto.
  void editarRecorridos([String? puesto]) => _editar((d) => EdicionRecorridos(
        datos: d,
        sitio: () => sitio,
        ficha: () => ficha,
        alCambiar: notifyListeners,
        ponerHoja: (v) => hoja = v,
        alGuardar: _cargarFicha,
        puesto: puesto,
      ));

  void editarMarcas() => _editar((d) => EdicionMarcas(
        datos: d,
        sitio: () => sitio,
        ficha: () => ficha,
        alCambiar: notifyListeners,
        ponerHoja: (v) => hoja = v,
        alGuardar: _cargarFicha,
      ));

  void editarContorno() => _editar((d) => EdicionContorno(
        datos: d,
        sitio: () => sitio,
        ficha: () => ficha,
        alCambiar: notifyListeners,
        ponerHoja: (v) => hoja = v,
        alGuardar: _cargarFicha,
        corrige: corrigeUbicacion(quien?.rol),
      ));

  /// El contorno que se ve en el mapa: mientras se edita, el del borrador.
  FormaEditada? get contorno => switch (edicion) {
        EdicionContorno(lista: true, :final borrador) => borrador.activos.firstOrNull,
        _ => ficha.contorno?.puesta,
      };

  /// De una pestaña a la otra se sale como por el botón: con cambios sin guardar, pregunta.
  void _editar(Edicion Function(VistaDatos) nueva) {
    final datos = _datos;
    if (sitio == null || datos == null) return;
    if (edicion != null) {
      return salirDeEditar(() {
        _soltarEdicion();
        edicion = nueva(datos);
      });
    }
    _soltarRonda();
    ciegos = false;
    _hojaAntes = hoja;
    edicion = nueva(datos);
  }

  /// Sale de editar. Con cambios sin guardar, o sin saber si se guardaron, pregunta.
  void salirDeEditar([VoidCallback? otra]) {
    final cerrar = otra ?? _cerrarEdicion;
    final x = edicion;
    if (x == null || x.ocupada) return;
    if (!x.porGuardar) return cerrar();
    x.preguntar(x.borrador.dudoso
        ? Pregunta('No sabemos si se guardó lo último que mandó. Para confirmarlo, siga editando y toque Guardar.', 'Salir así', 'Seguir editando', cerrar)
        : Pregunta('Tiene cambios sin guardar.', 'Salir sin guardar', 'Seguir editando', cerrar));
  }

  void _cerrarEdicion() {
    _soltarEdicion();
    hoja = _hojaAntes;
    notifyListeners();
  }

  void _soltarEdicion() {
    edicion?.cerrar();
    edicion = null;
  }

  String? _marca; // la entrada o la cámara abierta
  String? get marcaElegida => _marca;

  /// Nula también cuando ya no está puesta: la ficha lo dice.
  MarcaEditada? get marca => marcas?.where((m) => m.id == _marca).firstOrNull;

  /// Las entradas y cámaras que se ven en el mapa: mientras se editan, las del borrador. Nulo si la base no ha contestado o no las deja ver.
  List<MarcaEditada>? get marcas => switch (edicion) {
        EdicionMarcas(lista: true, :final puestas) => puestas,
        _ => (ficha.marcas?.sinPermiso ?? true) ? null : ficha.marcas!.puestas,
      };

  /// Qué ve cada cámara. Nulo si no se sabe cuáles hay.
  Vigilancia? get vigilancia {
    final s = sitio, l = marcas;
    return s == null || l == null ? null : Vigilancia(sitio: s, marcas: l, puede: ficha.marcas?.puede ?? false, rol: papel, leido: conLugares, cuenta: _ven?.$1 == s.id ? _ven!.$2 : null, sinMapa: sinMapa);
  }

  (String, Map<String, LoQueVe>)? _ven;

  /// Este equipo no pudo abrir el mapa, o se cayó a medio uso.
  bool sinMapa = false;
  void mapaFallo() {
    sinMapa = true;
    ponerMapaCompleto(false);
  }

  /// Qué parte de las calles tiene cámara, solo ronda, o nada, en porcentaje.
  ({String sitio, List<int> partes})? vigila;
  bool ciegos = false; // se oscurece lo que nadie vigila

  /// En el teléfono, hasta dónde está subida la ficha: 0 abajo, 1 a la mitad, 2 arriba.
  int hoja = 0;
  bool plano = false; // la escena se ve desde arriba

  /// Lo que la escena avisa de su mapa: de dónde salen los edificios o por qué faltan. Se lee en la ficha: sobre la escena taparía
  /// los sitios.
  String notaMapa = '';

  /// Hay un guarda, una entrada, una cámara o un recorrido abierto.
  bool get conDetalle => _guarda != null || _marca != null || edicion != null;

  final Map<String, int> _tintes = {};

  /// El color que da la muestra de su puesto, para el primero que esté en él.
  final Map<String, Color> _fijos = {};

  /// El color de cada persona, el mismo en la escena y en la ficha. Se reparte una vez: actualizar no lo cambia.
  Color colorDe(String guarda) =>
      _fijos[guarda] ?? (_tintes.containsKey(guarda) ? kTintes[_tintes[guarda]! % kTintes.length] : AppColors.muted);

  void _repartirTintes() {
    _fijos.clear();
    for (final s in sitios) {
      final puestos = <String>{};
      for (final g in s.guardas) {
        if (s.muestraDe(g) case final m? when puestos.add(g.puesto)) _fijos.putIfAbsent(g.id, () => m.color);
      }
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
    mapaCompleto = plano = false;
    notaMapa = '';
    hoja = 0;
  }

  void _limpiarEmpresa() {
    carga = LoadState();
    conLugares = true;
    sitios = const [];
    fotos.limpiar();
    _tintes.clear();
    _fijos.clear();
    _limpiarFicha();
    Clock.setFromDb(null);
  }

  void _limpiarFicha() {
    elegido = null;
    _guarda = _marca = null;
    lugar.soltar();
    _ven = null;
    vigila = null;
    _soltarRonda();
    _soltarEdicion();
    ciegos = false;
    cargaFicha = LoadState();
    falloFicha = const {};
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

  /// Abre la vista: con la sesión guardada, directo en los sitios; si no, en la entrada.
  Future<void> abrir() async {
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
    _limpiar(PasoVista.cargando);
    notifyListeners();
    final v = _vuelta;
    await servidor.salir();
    if (v != _vuelta) return;
    paso = PasoVista.entrar;
    notifyListeners();
  }

  void _sesionCerrada() {
    if (_datos == null) return;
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
        return _rechazar('Esta cuenta no está activa en la base de pruebas. Entre con otra.');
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
      fotos.conservar({for (final s in sitios) for (final g in s.guardas) g.id});
      _repartirTintes();
      conLugares = r.conLugares;
      r.completo && r.conLugares ? carga.ok(now: ahora()) : carga.fail();
      if (elegido != null && sitio == null) _limpiarFicha(); // ya no es suyo
    } catch (_) {
      if (v != _vuelta) return;
      datos.sinConfirmar(sitios);
      carga.fail();
    }
    cargas++;
    notifyListeners();
    await _cargarFicha();
    if (v == _vuelta) _enCurso = null;
  }

  /// Con qué papel mira el sitio elegido.
  AppRole? get papel => sitio?.papel(quien?.rol);

  /// Por qué no se ve el modelo del sitio elegido.
  FallaModelo? get fallaModelo => sitio?.falla;

  /// Su teléfono reportó fuera del sitio: se dibuja afuera. Solo se sabe con la ficha del sitio cargada.
  bool estaFuera(GuardaVista g) => ficha.reportes[g.id]?.fuera ?? false;

  Future<void> _cargarFicha() async {
    final s = sitio, id = elegido, datos = _datos;
    if (s == null || datos == null) return;
    final v = _vuelta, sigue = _seguir();
    final r = await datos.ficha(s, antes: ficha);
    if (v != _vuelta || id != elegido) return;
    ficha = r.ficha;
    if (ronda == null) _pararRonda(); // ya no llega: la ficha lo dice
    falloFicha = r.fallo;
    r.fallo.isEmpty ? cargaFicha.ok(now: ahora()) : cargaFicha.fail();
    notifyListeners();
    // La foto no detiene la actualización de lo demás.
    fotos.traer({
      for (final g in sitio?.guardas ?? const <GuardaVista>[])
        if (ficha.fotos.containsKey(g.id)) g.id: ficha.fotos[g.id]?.ruta,
    }, datos.fuente.foto);
    await sigue;
  }

  Future<void> elegir(String? id) async {
    if (id == elegido) return;
    _limpiarFicha();
    elegido = id;
    notifyListeners();
    await _cargarFicha();
  }

  /// Abre la ficha de un guarda del sitio elegido, o vuelve a la del sitio (nulo).
  void elegirGuarda(String? id) => _detalle(id, null);

  /// Abre la ficha de una entrada o una cámara del sitio elegido.
  void elegirMarca(String? id) => _detalle(null, id);

  void _detalle(String? guarda, String? marca) {
    if (sitio == null || (guarda == _guarda && marca == _marca)) return;
    _guarda = guarda;
    _marca = marca;
    lugar.soltar();
    _soltarRonda();
    unawaited(_seguir());
    notifyListeners();
  }

  void ponerCiegos(bool v) {
    ciegos = v;
    notifyListeners();
  }

  void ponerHoja(int v) {
    hoja = v;
    notifyListeners();
  }

  /// Lo que se toca en la escena (`vista_web/mapa.js`).
  void tocado(String que, Object? v) {
    if (edicion case final x? when _deEditar(x, que, v)) return;
    switch (que) {
      case 'sitio':
        elegir(v as String?);
      case 'guarda':
        elegirGuarda(v as String?);
      case 'marca':
        elegirMarca(v as String?);
      case 'completo':
        ponerMapaCompleto(v == true);
      case 'ciegos':
        ponerCiegos(v == true);
      case 'plano':
        plano = v == true;
        notifyListeners();
      case 'nota':
        notaMapa = '$v';
        notifyListeners();
      case 'sinModelo': // la escena no lo pudo dibujar
        final datos = _datos;
        if (datos == null) return;
        sitios = datos.sinModelo(sitios, '$v');
        ciegos = false;
        _repartirTintes();
        notifyListeners();
      case 'vigila': // cuánto se vigila lo calcula la escena, con la geometría del modelo
        final [id, ...partes] = v as List;
        vigila = (sitio: '$id', partes: [for (final p in partes) (p as num).round()]);
        notifyListeners();
      case 'ven': // qué ve cada cámara: [el sitio, y por cada una su id, los puestos y las entradas]
        final [id, ...camaras] = v as List;
        _ven = ('$id', {for (final c in camaras.cast<List>()) '${c[0]}': (puestos: {for (final p in c[1] as List) '$p'}, entradas: {for (final e in c[2] as List) '$e'})});
        notifyListeners();
      case 'zona': // va a una parte del sitio: se cierra lo abierto y la ficha baja
        _guarda = _marca = null;
        lugar.soltar();
        _soltarRonda();
        hoja = 0;
        notifyListeners();
    }
  }

  /// Lo que se toca editando. Abrir otra cosa no lo cierra: para salir está su botón, que pregunta si hay cambios.
  bool _deEditar(Edicion x, String que, Object? v) {
    (double, double) lugar(List l) => enElMundo(sitio!, (l[l.length - 2] as num).toDouble(), (l.last as num).toDouble());
    switch ((que, x)) {
      case ('ponerPunto', _): // metros al este y al sur del centro
        x.tocarLugar(lugar(v! as List));
      case ('moverPunto', _): // cuál, y a dónde
        x.mover('${(v! as List).first}', lugar(v as List));
      case ('punto', EdicionRecorridos()) || ('esquina', EdicionContorno()) || ('marca', EdicionMarcas()):
        x.elegir('$v');
      case ('girarMarca', final EdicionMarcas m): // cuál, a cuántos grados del norte y, una cámara, hasta cuántos metros
        final [id, rumbo as num, alcance as num?] = v! as List;
        m.apuntar('$id', rumbo.toDouble(), alcance?.toDouble());
      case ('completo' || 'plano' || 'nota' || 'vigila' || 'ven' || 'sinModelo', _):
        return false;
    }
    return true;
  }

  /// Quien toca Reintentar espera también a las fotos; la actualización de cada minuto, no.
  Future<void> reintentarFicha() async {
    await _cargarFicha();
    await fotos.terminar();
  }

  void ponerMapaCompleto(bool v) {
    mapaCompleto = v;
    if (edicion == null) hoja = 0;
    notifyListeners();
  }

  /// Lo que cierra el botón atrás del teléfono o del navegador, de adentro hacia afuera. Nulo: no queda nada, y se sale de la vista.
  /// La sesión de una cuenta no se cierra así: para eso está "Salir".
  VoidCallback? get atras => switch (this) {
        _ when paso == PasoVista.rechazo => salir,
        _ when paso != PasoVista.tablero => null,
        _ when edicion != null => _atrasDeEditar,
        _ when _ronda != null => () => elegirRonda(null),
        _ when conDetalle => () => elegirGuarda(null),
        _ when mapaCompleto => () => ponerMapaCompleto(false),
        _ when elegido != null => () => elegir(null),
        _ => null,
      };

  void _atrasDeEditar() {
    final x = edicion!;
    if (x.pregunta != null) return x.responder(false);
    if (x case EdicionRecorridos(conQr: true)) return x.verQr(false);
    if (x.poniendo && x.dejaDePoner) return x.poner(false);
    if (x.elegido != null) return x.elegir(null);
    salirDeEditar();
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
    if (_pulsos++ % 5 == 0) unawaited(servidor.verificar());
    unawaited(cargar());
  }

  @override
  void dispose() {
    _vuelta++;
    _reloj.cancel();
    _soltarEdicion();
    _soltarRonda();
    lugar.soltar();
    fotos.limpiar();
    unawaited(_oye.cancel());
    super.dispose();
  }
}

/// Algo que se pide aparte de la ficha y se suelta al cerrar lo que se estaba viendo. Vale solo la última respuesta que se pidió.
class Aparte<T extends Object> {
  Aparte(this._avisar);
  final VoidCallback _avisar;
  T? valor;
  LoadState carga = LoadState();
  int _pedido = 0;

  void soltar() {
    _pedido++;
    valor = null;
    carga = LoadState();
  }

  Future<void> traer(Future<T?> pedido, DateTime Function() ahora) async {
    final mio = ++_pedido, r = await loadPart(pedido);
    if (mio != _pedido) return;
    valor = r.or(valor); // una falla no borra lo que ya se sabía
    r.ok ? carga.ok(now: ahora()) : carga.fail();
    _avisar();
  }
}

const kSinRespuesta = 'La base de pruebas no responde. No es su contraseña: intente en unos minutos.';
