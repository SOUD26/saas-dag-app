import '../screens/guard/readers.dart' show newId;
import 'vista_lleva.dart';

/// Un punto de ronda mientras se edita.
class PuntoEditado extends Puesta<PuntoEditado> {
  const PuntoEditado({
    required super.id,
    required super.nombre,
    this.instrucciones,
    this.puestoId,
    super.activo,
    this.codigo,
    super.lat,
    super.lng,
    this.confirmado = false,
    this.radio = 30,
    super.nuevo,
    super.movido,
  });

  final String? instrucciones;

  /// Nulo: es de todo el sitio.
  final String? puestoId;

  /// Lo que lleva su QR. Nulo hasta que se guarda: lo pone la base.
  final String? codigo;

  /// Un teléfono parado ahí lo marcó con GPS.
  final bool confirmado;
  final double radio;

  @override
  Map<String, Object?> get datos => {'nombre': nombre.trim(), 'instrucciones': (instrucciones ?? '').trim(), 'puesto': puestoId};

  @override
  PuntoEditado tomar(String dato, PuntoEditado otra) => switch (dato) {
        'nombre' => con(nombre: otra.nombre),
        'instrucciones' => con(instrucciones: () => otra.instrucciones),
        _ => con(puestoId: () => otra.puestoId),
      };

  @override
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
}

/// El recorrido de un sitio mientras se edita.
class Borrador extends LoQueLleva<PuntoEditado, Borrador> {
  /// [vivos]: los puestos que siguen abiertos. [porPuesto]: cada puesto tiene su ronda; si no, hay una sola con los puntos de todos.
  Borrador(super.leido, {required this.vivos, required this.porPuesto});

  final Set<String> vivos;
  bool porPuesto;

  @override
  bool juntas(PuntoEditado a, PuntoEditado b) => !porPuesto || a.puestoId == b.puestoId;

  /// Un puesto que ya no está abierto no puede recibir puntos: quedan como de todo el sitio.
  @override
  PuntoEditado cabe(PuntoEditado p, PuntoEditado? hay) =>
      p.puestoId == hay?.puestoId || vivos.contains(p.puestoId) ? p : p.con(puestoId: () => null);

  /// El recorrido de un puesto; con [puesto] nulo, el de los puntos que no son de ninguno. Con una sola ronda por sitio, siempre todos.
  List<PuntoEditado> de(String? puesto) => [for (final p in activos) if (!porPuesto || p.puestoId == puesto) p];

  /// Los quitados que todavía se pueden volver a poner.
  List<PuntoEditado> quitadosDe(String? puesto) => [for (final p in quitados) if (!porPuesto || cabe(p, null).puestoId == puesto) p];

  /// Un punto nuevo al final del recorrido de su puesto, en ese lugar. Nulo si ya no cabe otro.
  PuntoEditado? agregar(String? puesto, (double, double) lugar) {
    if (lleno) return null;
    final p = PuntoEditado(
        id: newId(), nombre: LoQueLleva.nombreLibre('Punto', de(puesto)), puestoId: puesto, lat: lugar.$1, lng: lugar.$2, nuevo: true);
    poner(p);
    return p;
  }

  void instruir(String id, String texto) => cambiar(id, (p) => p.con(instrucciones: () => texto.trim().isEmpty ? null : texto));

  /// Lo pasa antes (-1) o después (1) dentro del recorrido de [puesto].
  void pasar(String id, int cuanto, String? puesto) {
    final suyos = de(puesto), i = suyos.indexWhere((p) => p.id == id), j = i + cuanto;
    if (i < 0 || j < 0 || j >= suyos.length) return;
    cruzar(id, suyos[j].id);
  }

  ({Borrador borrador, List<String> perdidos}) sobre(List<PuntoEditado> leido, {required Set<String> vivos}) =>
      juntar(Borrador(leido, vivos: vivos, porPuesto: porPuesto));
}
