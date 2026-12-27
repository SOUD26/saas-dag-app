import 'dart:async';

import 'vista_contorno.dart';
import 'vista_datos.dart';
import 'vista_edicion_base.dart';
import 'vista_lugares.dart';
import 'vista_modelo.dart' show Lugar;
import 'vista_piezas.dart' show unidos;

/// Dibujar el contorno de un sitio (docs/disenos/vista-contorno.md): lo que tiene de propio. Cómo se abre, se guarda y se sabe si alguien se
/// adelantó lo hace [Edicion]. En el mapa, cada esquina se llama e0, e1…, y la mitad del lado que sale de ella, m0, m1…
class EdicionContorno extends Edicion<ContornoVista, FormaEditada, BorradorContorno> {
  EdicionContorno({
    required super.datos,
    required super.sitio,
    required super.ficha,
    required super.alCambiar,
    required super.ponerHoja,
    required super.alGuardar,
    required this.corrige,
  });

  /// Quien edita puede corregir la ubicación del sitio.
  final bool corrige;

  /// Lo que la última revisión encontró fuera, y la esquina que la base no acepta. Con el siguiente cambio dejan de valer.
  Set<LugarFuera> fuera = const {};
  int? mala;

  List<(double, double)> get esquinas => lista ? borrador.esquinas : const [];
  bool get cerrado => lista && borrador.cerrado;

  /// La que está abierta para moverla o quitarla.
  int? get esquina => cerrado ? _numero(elegido, 'e') : null;
  int? _numero(String? id, String letra) => switch (int.tryParse(id != null && id.startsWith(letra) ? id.substring(1) : '')) {
        final i? when i < esquinas.length => i,
        _ => null,
      };

  @override
  Future<ContornoVista> leer() async {
    final l = await datos.contorno(id);
    return l.puede ? l : throw const SinPermiso(); // puede verlo, pero ya no cambiarlo
  }

  @override
  BorradorContorno borradorDe(ContornoVista l) => BorradorContorno(l.forma);
  @override
  Future<void> mandar(List<FormaEditada> lista, String marca) =>
      datos.guardarContorno(id, lista.where((f) => f.activo).firstOrNull?.esquinas, marca);

  // ─────────── Dibujar ───────────

  /// Mientras no hay una forma cerrada, cada toque pone una esquina.
  @override
  bool get poniendo => editable && !conflicto && !borrador.cerrado && (sitio?.enMapa ?? false);
  @override
  set poniendo(bool v) {}
  @override
  bool get dejaDePoner => false;

  /// Guardar no tiene qué mandar con el dibujo a medias, salvo que un envío anterior siga en duda.
  @override
  bool get guardaPoniendo => borrador.dudoso || !borrador.aMedias;

  @override
  void alEntrar() => ponerHoja(poniendo ? 0 : 1);

  void _hacer(bool Function() que, {String? queda}) {
    if (!editable) return avisar(); // en el mapa vuelve a su lugar
    fuera = const {};
    mala = null;
    pregunta = null;
    aviso = null;
    if (que()) {
      elegido = queda;
    } else {
      aviso = (texto: esTope, mal: true);
    }
    avisar();
  }

  @override
  void tocarLugar((double, double) lugar) {
    if (poniendo) _hacer(() => borrador.agregar(lugar));
  }

  bool get sePuedeCerrar => poniendo && esquinas.length > 2;
  void cerrarForma() {
    if (!sePuedeCerrar) return;
    ponerHoja(1);
    _hacer(() {
      borrador.cerrar();
      return true;
    });
  }

  @override
  void mover(String id, (double, double) lugar) {
    if (!cerrado) return avisar();
    ponerHoja(0);
    if (_numero(id, 'm') case final i?) return _hacer(() => borrador.partirLado(i, lugar), queda: 'e${i + 1}');
    final i = _numero(id, 'e');
    if (i == null) return avisar();
    _hacer(() {
      borrador.moverEsquina(i, lugar);
      return true;
    }, queda: id);
  }

  @override
  void elegir(String? id) {
    if (id == 'e0' && sePuedeCerrar) return cerrarForma();
    if (id != null && !cerrado) return;
    if (_numero(id, 'm') case final i?) return mover('m$i', borrador.mitad(i));
    super.elegir(id);
  }

  /// La esquina abierta, tantos metros al este y al sur.
  void correr(double este, double sur) {
    final i = esquina, s = sitio;
    if (i == null || s == null) return;
    final en = metrosDesde(s, esquinas[i])!;
    _hacer(() {
      borrador.moverEsquina(i, enElMundo(s, en.$1 + este, en.$2 + sur));
      return true;
    }, queda: elegido);
  }

  void quitarEsquina() {
    final i = esquina;
    if (i == null) return;
    _hacer(() {
      borrador.quitarEsquina(i);
      return true;
    });
    if (poniendo) {
      ponerHoja(0);
      avisar();
    }
  }

  @override
  void deshacer() => _hacer(() {
        borrador.deshacer();
        return true;
      });

  @override
  void quitar() => preguntar(Pregunta('El sitio vuelve a verse con su círculo. Puede volver a ponerlo cuando quiera.', 'Quitar', 'Cancelar', () {
        _hacer(() {
          borrador.quitar(FormaEditada.kId);
          return true;
        });
      }));

  void volverAPonerlo() => _hacer(() => borrador.volverAPoner(FormaEditada.kId));

  // ─────────── Guardar ───────────

  /// Quitarlo no deja nada fuera.
  @override
  bool get hayQueRevisar => cerrado;

  /// La base revisa la forma y busca, en ese momento, qué queda fuera.
  @override
  Future<Pregunta?> antesDeGuardar(ContornoVista hoy, void Function() seguir) async {
    final s = sitio;
    if (s == null) return null;
    fuera = await datos.fueraDelContorno(id, esquinas, {
      for (final p in s.modelo?.puestos.entries ?? const <MapEntry<String, Lugar>>[]) p.key: enElMundo(s, p.value.$1, p.value.$2),
    });
    final dice = [_quedanFuera, _sinRevisar(s), if (_salio('sitio')) '$_kPinFuera ${corrige ? 'Corríjala en $kAppDePruebas, en la ficha del sitio.' : kAvise}'].nonNulls.join(' ');
    return dice.isEmpty ? null : Pregunta(dice, 'Guardar así', 'Corregir', seguir);
  }

  @override
  String get noSePudoRevisar => 'No se pudo revisar qué queda fuera.';

  bool _salio(String que) => fuera.any((f) => f.que == que);

  /// "Quedan fuera del contorno: Garita y 2 puntos de ronda."
  String? get _quedanFuera {
    String? son(String que, String uno, String varios) => switch (fuera.where((f) => f.que == que).length) {
          0 => null,
          1 => '1 $uno',
          final n => '$n $varios',
        };
    final l = [
      for (final f in fuera) if (f.que == 'puesto') f.id,
      son('punto', 'punto de ronda', 'puntos de ronda'),
      son('entrada', 'entrada', 'entradas'),
      son('camara', 'cámara', 'cámaras'),
    ].nonNulls.toList();
    return l.isEmpty ? null : '${l.length == 1 && !RegExp(r'^([2-9]|\d\d)').hasMatch(l.first) ? 'Queda' : 'Quedan'} fuera del contorno: ${unidos(l)}.';
  }

  /// Un puesto sin marcar no se pudo revisar: no se dice que quedó dentro.
  static String? _sinRevisar(SitioVista s) {
    final faltan = puestosSinLugar(s);
    if (faltan == null) return null;
    if (s.modelo?.puestos.isEmpty ?? true) return 'No se revisaron los puestos: su lugar no está marcado en este sitio. Mire que queden adentro.';
    return switch (faltan) {
      [] => 'No se revisaron algunos puestos: su lugar no está marcado en este sitio. Mire que queden adentro.',
      [final uno] => 'No se revisó $uno: su lugar no está marcado en este sitio. Mire que quede adentro.',
      _ => 'No se revisaron ${unidos(faltan)}: su lugar no está marcado en este sitio. Mire que queden adentro.',
    };
  }

  /// La base contesta con el número de la esquina, desde 1.
  @override
  void senalar(String? cual) {
    final n = int.tryParse(cual ?? '');
    mala = n == null || n < 1 || n > esquinas.length ? null : n - 1;
    elegido = null;
  }

  @override
  void acomodar({required bool alAbrir}) {
    fuera = const {};
    mala = null;
  }

  @override
  String get dondeQuedo => cerrado ? 'Contorno guardado.' : 'Contorno quitado.';
  @override
  String get losQueEdita => 'el contorno';
  @override
  String get comoQueda => 'Verá el contorno como está ahora en la base.';
  @override
  String sePierden(int cuantos) => 'Se pierde el contorno que dibujó.';
  @override
  String get esTope => 'Ya tiene $kEsquinas esquinas, que es el máximo. Quite una para agregar otra.';
  @override
  String get esIncompleta => kSiga;
}

const kSiga = 'Siga por la orilla. Para terminar, toque la primera esquina o Cerrar.';
const _kPinFuera = 'La ubicación del sitio queda fuera del contorno. Desde ahí se mide la llegada.';
