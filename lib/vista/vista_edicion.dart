import 'dart:async';

import 'package:flutter/foundation.dart';

import '../widgets/aviso_ronda_en_curso.dart';
import 'vista_borrador.dart';
import 'vista_datos.dart';
import 'vista_edicion_base.dart';

export 'vista_edicion_base.dart';

// Editar los recorridos de un sitio (docs/disenos/vista-editar-recorridos.md): lo que tienen de propio. Cómo se abre, se guarda y se junta con lo
// de otra persona lo hace `Edicion`.

class EdicionRecorridos extends Edicion<EditorVista, PuntoEditado, Borrador> {
  EdicionRecorridos({
    required super.datos,
    required super.sitio,
    required super.ficha,
    required super.alCambiar,
    required super.ponerHoja,
    required super.alGuardar,
    this.puesto,
  });

  late AjustesRonda ajustes;

  /// De quién es el recorrido en pantalla. Nulo: de todo el sitio.
  String? puesto;
  bool conQr = false; // se ven los QR del recorrido

  List<PuntoEditado> get recorrido => lista ? borrador.de(puesto) : const [];
  PuestoVista? get deQuien => lista ? ajustes.puestos.where((p) => p.id == puesto).firstOrNull : null;

  /// Alguien está haciendo ahora el recorrido en pantalla.
  bool get hayRonda => lista && (ficha.rondas?.rondas.any((r) => r.abierta && (!ajustes.porPuesto || r.puestoId == puesto)) ?? false);

  // ─────────── Lo suyo de editar ───────────

  @override
  Future<EditorVista> leer() => datos.editor(id);
  @override
  Future<void> mandar(List<PuntoEditado> lista, String marca) => datos.guardarPuntos(id, lista, marca);
  @override
  void tomarLoDemas(EditorVista l) {
    ajustes = l.ajustes;
    _leidos = _dePuesto(l.puntos);
  }
  @override
  Borrador borradorDe(EditorVista l) => Borrador(l.puntos, vivos: {for (final p in l.ajustes.puestos) p.id}, porPuesto: l.ajustes.porPuesto);

  /// La base deja leer el recorrido sin el módulo, pero no guardarlo.
  @override
  bool get sinModulo => ficha.rondas?.estado == EstadoRondas.sinModulo;

  @override
  void acomodar({required bool alAbrir}) {
    if (!ajustes.porPuesto) {
      puesto = null;
    } else if (deQuien == null && (alAbrir || puesto != null)) {
      puesto = ajustes.puestos.firstOrNull?.id;
    }
  }

  /// Con el recorrido vacío no hay a qué volver.
  @override
  bool get dejaDePoner => recorrido.isNotEmpty;

  /// Un recorrido vacío empieza poniendo puntos, con el mapa libre.
  @override
  void alEntrar() {
    poniendo = editable && recorrido.isEmpty && (sitio?.enMapa ?? false);
    ponerHoja(poniendo ? 0 : 1);
  }

  @override
  PuntoEditado? nueva((double, double) lugar) => borrador.agregar(ajustes.porPuesto ? puesto : null, lugar);

  @override
  void mostrar(PuntoEditado p) {
    if (ajustes.porPuesto) puesto = p.puestoId;
    super.mostrar(p);
  }

  @override
  String? alMover(PuntoEditado antes) => antes.confirmado ? _kMovioConfirmado : null;

  /// Si solo cambió un nombre, un lugar o el orden, no toca ninguna ronda. Con un envío en duda no se sabe qué hay en la base: se revisa.
  @override
  bool get hayQueRevisar => borrador.dudoso || !mapEquals(_dePuesto(borrador.activos), _leidos);

  /// Alguien está haciendo una ronda que este cambio toca. Qué cambio la toca, y con qué palabras se dice, lo decide [avisoRondaEnCurso].
  @override
  Pregunta? antesDeGuardar(EditorVista hoy, void Function() seguir) {
    final a = avisoRondaEnCurso(hoy.ajustes.enCurso, _dePuesto(hoy.puntos), _dePuesto(borrador.activos));
    return a == null ? null : Pregunta(['${a.titulo}.', ...a.renglones].join('\n'), 'Guardar', 'Volver', seguir);
  }

  @override
  String get noSePudoRevisar => 'No se pudo revisar si alguien está haciendo una ronda.';

  Recorrido _leidos = const {}; // los puntos que había en la base la última vez que se leyó, y de qué puesto es cada uno
  static Recorrido _dePuesto(List<PuntoEditado> l) => {for (final p in l) if (p.activo) p.id: p.puestoId};

  @override
  String get dondeQuedo {
    final eran = recorrido.length, de = ajustes.porPuesto ? deQuien?.nombre : null;
    return 'Guardado. ${eran == 1 ? '1 punto' : '$eran puntos'} en ${de ?? 'todo el sitio'}.';
  }

  @override
  String get losQueEdita => 'el recorrido';
  @override
  String get comoQueda => 'Verá el recorrido como está ahora en la base.';
  @override
  String sePierden(int cuantos) => cuantos == 1 ? 'Se pierde el punto que cambió.' : 'Se pierden los $cuantos puntos que cambió.';
  @override
  String get esTope => 'Un sitio puede tener hasta 60 puntos.';
  @override
  String get esIncompleta => 'Póngale un nombre de 2 letras o más, para que el guarda sepa cuál es.';

  // ─────────── La lista ───────────

  void elegirPuesto(String? p) {
    if (p == puesto) return;
    puesto = p;
    elegido = null;
    aviso = null;
    alEntrar();
    avisar();
  }

  @override
  void elegir(String? id) {
    conQr = false;
    super.elegir(id);
  }

  void pasar(int cuanto) => cambia(() => borrador.pasar(elegido!, cuanto, puesto));
  void instruir(String texto) => cambia(() => borrador.instruir(elegido!, texto));

  void verQr(bool v) {
    conQr = v;
    poniendo = false;
    ponerHoja(v ? 2 : 1);
    avisar();
  }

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
    if (v && ajustes.metodo == null) return di('Elija primero cómo se marca cada punto: foto o QR.', mal: true);
    if (v && !borrador.hayGuardados) return di('Ponga y guarde al menos un punto antes de encender las rondas.', mal: true);
    void hacer() => unawaited(_ajustar(() => datos.ajustar(id, ajustes, encendidas: v), v ? 'Encendidas. ${ajustes.horario}' : null));
    v ? hacer() : preguntar(Pregunta('Nadie tendrá que hacer el recorrido hasta que las encienda otra vez.', 'Apagar', 'Cancelar', hacer));
  }

  /// Se manda ese dato y nada más; los puntos sin guardar siguen en el borrador.
  Future<void> _ajustar(Future<AjustesRonda> Function() que, String? dice) async {
    ocupada = true;
    aviso = null;
    avisar();
    try {
      final a = await que();
      if (!viva) return;
      final antes = ajustes.porPuesto;
      ajustes = a;
      borrador.porPuesto = a.porPuesto;
      if (antes != a.porPuesto) {
        puesto = a.porPuesto ? a.puestos.firstOrNull?.id : null;
        elegido = null;
      }
      aviso = dice == null ? null : (texto: dice, mal: false);
      unawaited(alGuardar());
    } on SinPermiso {
      ocupada = false;
      return termina(PasoEdicion.sinPermiso);
    } on SinModulo {
      ocupada = false;
      return termina(PasoEdicion.sinModulo);
    } on NoAceptado catch (e) {
      aviso = (texto: e.porque, mal: true);
    } catch (_) {
      aviso = (texto: 'No se cambió: la base de pruebas no respondió. Toque otra vez.', mal: true);
    }
    if (!viva) return;
    ocupada = false;
    avisar();
  }
}

const kUnaRonda = 'Este sitio tiene una sola ronda con los puntos de todos los puestos.';
const _kMovioConfirmado =
    'Lo movió: hay que confirmarlo otra vez con GPS. El QR sigue siendo el mismo. Si el punto cambió de lugar de verdad, mueva también el QR pegado.';
const _kSeCancela = 'La ronda en curso se cancela sin alerta. La siguiente ya sale con el cambio.';
const _kEsFoto = 'El guarda toma una foto en cada punto. No hay nada que imprimir.';
const _kEsQr = 'Cada punto necesita su QR impreso y pegado. Hasta entonces nadie podrá marcarlos.';
