import '../screens/guard/readers.dart' show newId;
import 'vista_lleva.dart';
import 'vista_modelo.dart' show TipoMarca;

/// Una entrada, una salida o una cámara de un sitio.
class MarcaEditada extends Puesta<MarcaEditada> {
  const MarcaEditada({
    required super.id,
    required super.nombre,
    required this.tipo,
    required this.rumbo,
    this.alcance,
    super.activo,
    super.lat,
    super.lng,
    super.nuevo,
    super.movido,
  });

  final TipoMarca tipo;

  /// Hacia dónde mira, en grados desde el norte: de 0 a 360, sin llegar.
  final double rumbo;

  /// Hasta dónde ve, en metros. Solo de una cámara.
  final double? alcance;
  bool get esCamara => tipo == TipoMarca.camara;

  /// "Hacia el noreste": a donde apunta lo que se ve en el mapa. El rumbo de una puerta mira hacia adentro; la flecha de una salida, hacia afuera.
  String get haciaDonde => 'Hacia ${_vientos[((rumbo + (tipo == TipoMarca.salida ? 180 : 0)) / 45).round() % 8]}';
  static const _vientos = ['el norte', 'el noreste', 'el este', 'el sureste', 'el sur', 'el suroeste', 'el oeste', 'el noroeste'];

  @override
  Map<String, Object?> get datos => {'nombre': nombre.trim(), 'tipo': tipo, 'rumbo': rumbo, 'alcance': alcance};

  @override
  MarcaEditada tomar(String dato, MarcaEditada otra) => switch (dato) {
        'nombre' => con(nombre: otra.nombre),
        // El tipo decide si hay alcance: van juntos.
        'tipo' => _copia(tipo: otra.tipo, alcance: () => otra.esCamara ? otra.alcance ?? kAlcanceNuevo : null),
        // Tal como están en la otra, con todos sus decimales: redondearlos aquí cambiaría una que nadie tocó.
        'rumbo' => _copia(rumbo: otra.rumbo),
        _ => esCamara && otra.alcance != null ? _copia(alcance: () => otra.alcance) : this,
      };

  @override
  MarcaEditada con({String? nombre, bool? activo, (double, double)? lugar, double? rumbo, double? alcance}) => _copia(
      nombre: nombre,
      activo: activo,
      lugar: lugar,
      // Con dos decimales, para que lo que vuelve de la base sea igual a lo que se mandó.
      rumbo: rumbo == null ? null : (rumbo * 100).round() % 36000 / 100,
      alcance: alcance == null ? null : () => (alcance.clamp(kAlcanceMenor, kAlcanceMayor) * 10).round() / 10);

  MarcaEditada _copia({TipoMarca? tipo, String? nombre, bool? activo, (double, double)? lugar, double? rumbo, double? Function()? alcance}) => MarcaEditada(
        id: id,
        nombre: nombre ?? this.nombre,
        tipo: tipo ?? this.tipo,
        rumbo: rumbo ?? this.rumbo,
        alcance: alcance == null ? this.alcance : alcance(),
        activo: activo ?? this.activo,
        lat: lugar?.$1 ?? lat,
        lng: lugar?.$2 ?? lng,
        nuevo: nuevo,
        movido: movido || lugar != null,
      );
}

/// Hasta dónde puede ver una cámara, en metros. La base rechaza lo que se salga (`public.save_site_marks`).
const kAlcanceMenor = 3.0, kAlcanceMayor = 150.0, kAlcanceNuevo = 25.0;

/// Las entradas y cámaras de un sitio mientras se editan.
class BorradorMarcas extends LoQueLleva<MarcaEditada, BorradorMarcas> {
  BorradorMarcas(List<MarcaEditada> leido, {required bool sinCamaras})
      : _dicho = sinCamaras,
        super(leido, sinCamaras);

  bool _dicho;
  bool get conCamaras => activos.any((m) => m.esCamara);

  /// Alguien dijo que el sitio no tiene cámaras. Con una puesta deja de estar dicho.
  bool get sinCamaras => _dicho && !conCamaras;
  set sinCamaras(bool v) => _dicho = v;

  @override
  Object? get aparte => sinCamaras;
  @override
  set aparte(Object? v) => _dicho = v == true;

  /// Una nueva en ese lugar, mirando hacia [rumbo]. Nulo si ya no cabe otra.
  MarcaEditada? agregar(TipoMarca tipo, (double, double) lugar, double rumbo) {
    if (lleno) return null;
    final camara = tipo == TipoMarca.camara;
    final nombre = LoQueLleva.nombreLibre(tipo.nombre, activos.where((m) => m.tipo == tipo));
    final m = MarcaEditada(id: newId(), nombre: nombre, tipo: tipo, rumbo: 0, alcance: camara ? kAlcanceNuevo : null, lat: lugar.$1, lng: lugar.$2, nuevo: true)
        .con(rumbo: rumbo);
    poner(m);
    return m;
  }

  void apuntar(String id, double rumbo, [double? alcance]) => cambiar(id, (m) => m.con(rumbo: rumbo, alcance: m.esCamara ? alcance : null));
}
