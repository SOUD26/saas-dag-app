import 'dart:math' as math;

import 'vista_datos.dart';
import 'vista_edicion_base.dart';
import 'vista_marcas.dart';
import 'vista_modelo.dart' show TipoMarca;

/// Poner, mover, apuntar y quitar las entradas y cámaras de un sitio (docs/disenos/vista-entradas-y-camaras.md): lo que tienen de propio. Cómo se
/// abre, se guarda y se junta con lo de otra persona lo hace [Edicion].
class EdicionMarcas extends Edicion<MarcasVista, MarcaEditada, BorradorMarcas> {
  EdicionMarcas({
    required super.datos,
    required super.sitio,
    required super.ficha,
    required super.alCambiar,
    required super.ponerHoja,
    required super.alGuardar,
  });

  /// Qué se va a poner al tocar el mapa.
  TipoMarca? _tipo;
  TipoMarca? get tipo => poniendo ? _tipo : null;

  List<MarcaEditada> get puestas => lista ? borrador.activos : const [];

  @override
  Future<MarcasVista> leer() async {
    final l = await datos.marcas(id);
    return l.puede ? l : throw const SinPermiso(); // puede verlas, pero ya no cambiarlas
  }

  @override
  Future<void> mandar(List<MarcaEditada> lista, String marca) => datos.guardarMarcas(id, lista, sinCamaras: borrador.sinCamaras, marca: marca);
  @override
  BorradorMarcas borradorDe(MarcasVista l) => BorradorMarcas(l.todas, sinCamaras: l.sinCamaras);

  void marcar(TipoMarca t) {
    final otra = t != tipo;
    _tipo = t;
    poner(otra);
  }

  /// Mira hacia el centro del sitio, que para una entrada es hacia adentro.
  @override
  MarcaEditada? nueva((double, double) lugar) {
    final s = sitio!, este = (s.lng! - lugar.$2) * math.cos(s.lat! * math.pi / 180), norte = s.lat! - lugar.$1;
    return borrador.agregar(_tipo!, lugar, math.atan2(este, norte) * 180 / math.pi);
  }

  /// Queda puesta y elegida, para apuntarla de una vez.
  @override
  void alPoner(MarcaEditada p) => elegir(p.id);

  void apuntar(String id, double rumbo, [double? alcance]) {
    if (!editable) return avisar(); // en el mapa vuelve a donde miraba
    borrador.apuntar(id, rumbo, alcance);
    elegido = id;
    aviso = null;
    avisar();
  }

  void girar(double grados) => apuntar(elegido!, punto!.rumbo + grados);
  void alcanzar(double metros) => apuntar(elegido!, punto!.rumbo, punto!.alcance! + metros);
  void ponerSinCamaras(bool v) => cambia(() => borrador.sinCamaras = v);

  @override
  String get dondeQuedo {
    final camaras = puestas.where((m) => m.esCamara).length, entradas = puestas.length - camaras;
    final partes = [
      if (entradas > 0) entradas == 1 ? '1 entrada' : '$entradas entradas',
      if (camaras > 0) camaras == 1 ? '1 cámara' : '$camaras cámaras',
    ];
    return 'Guardado. ${partes.isEmpty ? 'No queda ninguna entrada ni cámara.' : '${partes.join(' y ')}.'}';
  }

  @override
  String get losQueEdita => 'las entradas y cámaras';
  @override
  String get comoQueda => 'Verá las entradas y cámaras como están ahora en la base.';
  @override
  String sePierden(int cuantos) => cuantos == 1 ? 'Se pierde el cambio que hizo.' : 'Se pierden los $cuantos cambios que hizo.';
  @override
  String get esTope => 'Un sitio puede tener hasta 60 entradas y cámaras.';
  @override
  String get esIncompleta => 'Póngale un nombre de 2 letras o más, para saber cuál es.';
}
