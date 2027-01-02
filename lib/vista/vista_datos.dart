import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/session_guard.dart';
import '../models/profile.dart';
import '../screens/sites/post_state.dart';
import '../screens/supervisor/site_board.dart';
import '../supabase.dart';
import '../util/orden.dart';
import '../util/run_once.dart';
import '../util/timed_http.dart' show kRestOptions;
import '../widgets/load_state.dart' show PartResult, kNoData, loadPart;
import 'solo_mirar.dart';
import 'vista_borrador.dart';
import 'vista_fotos.dart' show FotoNoEsta;
import 'vista_contorno.dart';
import 'vista_marcas.dart';
import 'vista_modelo.dart';

export 'vista_marcas.dart' show MarcaEditada;

// Lo único de la vista de prueba que habla con el servidor o conoce los nombres de sus campos. Si una respuesta cambia, se
// corrige aquí y en ningún otro archivo de `lib/vista/` (docs/disenos/vista-de-prueba.md, punto 3).
//
// No decide nada: el color y la palabra del sitio son de `SiteLevels`; quién está, quién cubre y quién va, del servidor.

typedef Fila = Map<String, dynamic>;

DateTime? _hora(Object? v) => DateTime.tryParse('${v ?? ''}')?.toLocal();
const kDiasDeIncidentes = Duration(days: 30);

/// La empresa Demo de staging, donde todo es inventado. Solo en ella se enseña lo de muestra de un modelo.
const kEmpresaDemo = 'de300000-0000-4000-8000-000000000001';

double? _num(Object? v) => (v as num?)?.toDouble();
List<Fila> _filas(Object? v) => [for (final x in (v as List? ?? const [])) Fila.from(x as Map)];

/// Quién entró.
class Quien {
  const Quien({required this.nombre, required this.rol, required this.activo, this.empresa});

  final String nombre;
  final AppRole? rol;
  final bool activo;
  final Empresa? empresa; // nula en el súper admin

  bool get esSuper => rol == AppRole.superAdmin;

  bool get puedeMirar =>
      const {AppRole.superAdmin, AppRole.companyAdmin, AppRole.supervisor, AppRole.monitoreo}.contains(rol);

  /// Sin ficha, desactivada o con la empresa desactivada (en los tres casos la base no le da nada).
  static Quien? deFila(Fila? f) {
    if (f == null) return null;
    final rol = parseRole(f['role'] as String?);
    final e = f['companies'] as Map?;
    return Quien(
      nombre: (f['full_name'] as String?) ?? '',
      rol: rol,
      activo: f['active'] == true && (rol == AppRole.superAdmin || (e != null && e['active'] == true)),
      empresa: e == null ? null : Empresa.deFila({...e, 'id': f['company_id']}),
    );
  }
}

class Empresa {
  const Empresa({required this.id, required this.nombre, this.formatoHora});
  factory Empresa.deFila(Fila f) =>
      Empresa(id: '${f['id']}', nombre: (f['name'] as String?) ?? 'Empresa', formatoHora: f['time_format'] as String?);
  final String id;
  final String nombre;
  final String? formatoHora;
}

/// Un guarda de turno, tal como lo da `supervisor_overview`.
class GuardaVista {
  GuardaVista(this._f);
  final Fila _f;
  Map get _turno => (_f['duty'] as Map?)?['shift'] as Map? ?? const {};
  Map get _relevo => (_f['duty'] as Map?)?['relief'] as Map? ?? const {};
  Map? get _cubre => (_f['duty'] as Map?)?['covering'] as Map?;

  String get id => '${_f['guard_id']}';
  String get nombre => (_f['name'] as String?) ?? 'Guarda';
  String get puesto => (_f['post'] as String?) ?? 'Puesto';
  String? get puestoId => _f['post_id'] as String?;
  DateTime? get desde => _hora(_f['since']);
  DateTime? get turnoEmpieza => _hora(_turno['starts_at']);
  DateTime? get turnoTermina => _hora(_turno['ends_at']);

  /// Cuándo termina su último turno seguido: en una estadía de varios días no es el de hoy.
  DateTime? get estadiaTermina => _hora(_turno['block_end']) ?? turnoTermina;
  bool get esEstadia => (_turno['block_days'] as num? ?? 1) > 1;
  String? get relevo => _relevo['name'] as String?;
  DateTime? get relevoEmpieza => _hora(_relevo['starts_at']);
  bool get cubriendo => _cubre != null;
  String? get cubreA => _cubre?['for_name'] as String?;
}

/// El modelo 3D de un sitio, y con qué versión de su fila se leyó.
class ModeloDe {
  const ModeloDe({this.cambio, this.modelo, this.falla});
  final String? cambio; // `updated_at` del sitio
  final ModeloSitio? modelo;
  final FallaModelo? falla;
}

/// Un sitio con lo que el servidor contesta de él.
class SitioVista {
  /// Con [muestra], el sitio suma los avisos inventados de quienes están en esos puestos: aquí, una vez, para que la lista, el letrero
  /// y las fichas digan lo mismo. El color y el orden los sigue decidiendo `SiteLevels`.
  factory SitioVista(Fila f, {Fila? lugar, ModeloDe modelo = const ModeloDe()}) {
    final muestra = modelo.modelo?.muestra;
    final avisos = [
      for (final g in _filas(f['on_duty']))
        if (muestra?.puestos[g['post']]?.aviso case final a?) a,
    ];
    if (avisos.isEmpty) return SitioVista._(f, f, lugar, modelo, muestra);
    num mas(String k, num n) => (f[k] as num? ?? 0) + n;
    final con = {
      ...f,
      'pending_alerts': mas('pending_alerts', avisos.length),
      'unanswered': mas('unanswered', avisos.length),
      'unanswered_min': f['unanswered_min'] ?? avisos.first.minutos,
    };
    return SitioVista._(con, f, lugar, modelo, muestra);
  }

  SitioVista._(this._f, this._real, Fila? lugar, this._modelo, this.muestra)
      : _lugar = lugar,
        lat = _num(lugar?['lat']),
        lng = _num(lugar?['lng']),
        radio = _num(lugar?['radius_m']) ?? 100;

  final Fila _f;
  final Fila _real; // sin lo de muestra
  final Fila? _lugar;
  final ModeloDe _modelo;
  ModeloSitio? get modelo => _modelo.modelo;
  FallaModelo? get falla => _modelo.falla;

  /// Lo inventado de este sitio. Nulo fuera de la empresa Demo, aunque su modelo lo traiga.
  final MuestraSitio? muestra;
  PuestoDeMuestra? muestraDe(GuardaVista g) => muestra?.puestos[g.puesto];
  final double? lat;
  final double? lng;
  final double radio;

  String get id => '${_f['id']}';
  String get nombre => (_f['name'] as String?) ?? 'Sitio';
  String? get direccion => _f['address'] as String?;

  /// Quien mira lo ve haciendo de monitoreo: el operador, y el supervisor que cubre, en los que no lleva. Lo dice la base (`mine`,
  /// docs/disenos/sitios-al-cubrir-monitoreo.md), no la cuenta. De un sitio así no le da quién va en camino ni la ficha de los guardas.
  bool get ajeno => _f['mine'] == false;

  /// Con qué papel lo mira una cuenta de [rol].
  AppRole? papel(AppRole? rol) => ajeno ? AppRole.monitoreo : rol;
  bool get enMapa => lat != null && lng != null;

  /// Lo que se lee en su letrero: sus alertas; si no tiene, la palabra de su estado; y si todo está en orden, cuántos puestos tienen
  /// guarda. Un sitio sin confirmar dice eso y nada más.
  String get letrero => nivel == SiteLevel.unknown ? palabra : avisos ?? (nivel != SiteLevel.ok ? palabra : cuantos);

  /// Un aviso inventado nunca se cuenta como verdadero: esto va pegado a la cuenta en todo lugar que la dice.
  String get _cuantasDeMuestra => switch (alertas - alertasReales) { 0 => '', final n when alertasReales == 0 && n > 0 => ' (de muestra)', final n => ' ($n de muestra)' };

  int get alertas => (_f['pending_alerts'] as num?)?.toInt() ?? 0;
  String? get avisos => alertas == 0 ? null : '$alertas alerta${alertas == 1 ? '' : 's'}$_cuantasDeMuestra';
  String get abiertas => alertas == 0 ? 'Ninguna' : '$alertas abierta${alertas == 1 ? '' : 's'}$_cuantasDeMuestra';

  /// Cómo está cada puesto. Lo contesta la base, igual que al supervisor y a la administración. Nulo si no vino.
  late final List<PostState>? estados = postsOf(_f);

  /// Cómo está hoy un puesto, para nombrarlo: "Garita, hoy con Juan".
  String comoEsta(String id, String nombre) => switch (estados?.where((p) => p.id == id).firstOrNull) {
        PostState(status: PostStatus.occupied, :final people) => '$nombre, hoy con ${people.map((q) => q.name).join(' y ')}',
        PostState(status: PostStatus.off) => '$nombre, no pide guarda a esta hora',
        PostState(alone: true) => '$nombre, hoy sin guarda',
        _ => nombre,
      };

  /// Los puestos de los que la lista de guardas no lo dice todo: sin guarda, fuera de horario, los que alguien cubre, y aquellos cuyo
  /// guarda está fuera o callado, o espera a su relevo.
  Iterable<PostState> get porDecir => (estados ?? const [])
      .where((p) => p.status != PostStatus.occupied || p.goes != null || p.people.any((q) => q.covers || q.away != null));

  /// Qué decir de sus puestos cuando no hay a nadie que tocar en el mapa.
  String get sinNadie => switch (estados) {
        null => kPostsUnread,
        [] => 'Sin puestos',
        final l => aloneShort(l) ?? (l.any((p) => p.status == PostStatus.occupied) ? '$cuantos puestos con guarda' : 'Ningún puesto pide guarda a esta hora'),
      };

  /// En cuántos puestos hay guarda. En la empresa Demo, el que su aviso inventado pone fuera del suyo no cuenta.
  int get cubiertos {
    final fuera = {for (final g in guardas) if (muestraDe(g)?.aviso != null) g.puestoId};
    return [for (final p in estados ?? const <PostState>[]) if (p.status == PostStatus.occupied && !fuera.contains(p.id)) p].length;
  }

  String get cuantos => puestos == 0 ? 'Sin puestos' : estados == null ? kNoData : '$cubiertos de $puestos';

  /// Sus alertas de la base, sin las de muestra.
  int get alertasReales => (_real['pending_alerts'] as num?)?.toInt() ?? 0;
  String? get avisosReales => alertasReales == 0 ? null : '$alertasReales alerta${alertasReales == 1 ? '' : 's'}';
  SiteLevel get nivelReal => SiteLevels.of(_real);
  String get detalleReal => SiteLevels.label(_real, nivelReal);

  SiteLevel get nivel => SiteLevels.of(_f);
  String get palabra => SiteLevels.word(nivel);
  String get detalle => SiteLevels.label(_f, nivel);
  Color get color => SiteLevels.colors(nivel).$1;
  Color get fondo => SiteLevels.colors(nivel).$2;

  int get puestos => (_f['posts'] as num?)?.toInt() ?? 0;

  /// En el orden de las zonas de su modelo; quien no está en una, después y como lo da la base (por hora de llegada).
  late final List<GuardaVista> guardas = () {
    final todos = [for (final g in _filas(_f['on_duty'])) GuardaVista(g)], zonas = modelo?.zonas ?? const <String>{};
    return [
      for (final z in zonas) ...todos.where((g) => g.puesto == z),
      ...todos.where((g) => !zonas.contains(g.puesto)),
    ];
  }();

  String? get proximo => (_f['next_shift'] as Map?)?['name'] as String?;
  DateTime? get proximoEmpieza => _hora((_f['next_shift'] as Map?)?['starts_at']);

  Map? get _llegada => _f['punctuality'] as Map?;

  /// La línea de llegada que ya usa la app (`PunctualityLine`). Sin la de "en camino": esa trae un solo nombre, y quién va
  /// lo dice [FichaVista.enCamino]. Quién cubre ya lo dice el estado del puesto ([porDecir]).
  Map? get llegada => const {'covered_way', 'covered'}.contains(_llegada?['status']) ? null : _llegada;

  static int comparar(SitioVista a, SitioVista b) => SiteLevels.compare(a._f, b._f);
}

/// Último reporte del teléfono de un guarda (`site_guard_presence`, hasta 24 h). La vista dice cuánto hace y no decide cuánto es
/// "reciente".
class ReporteVista {
  ReporteVista(this._f);
  final Fila _f;
  String get guardaId => '${_f['guard_id']}';

  /// Solo si lo último que dijo su teléfono es que está fuera del sitio.
  bool get fuera => _f['inside_site'] == false;
  bool get dentro => _f['inside_site'] == true;
  DateTime? get hora => _hora(_f['seen_at']);
  int? get bateria => (_f['battery'] as num?)?.toInt();
  bool get cargando => _f['charging'] == true;
  int? get metros => (_f['distance_m'] as num?)?.round();

  static const sinReporte = 'Sin reportes en las últimas 24 horas.';
}

/// Por qué no hay ubicación de un guarda, o que sí la hay ([ok]).
enum EstadoLugar { apagado, fueraDeTurno, cubre, sinVersion, sinAviso, sinLecturas, ok }

/// Cómo estaba su internet en la última lectura.
enum InternetVista { con, sin, apagado, noLlega }

/// Qué tanto falla algo en esa zona. Lo decide la base, con las lecturas de todos.
enum FallaZona { casiNunca, aVeces, seguido, sinDatos }

/// Un punto por donde pasó un guarda, con su margen de error.
class Pisada {
  Pisada._(Fila f)
      : hora = _hora(f['a'])!,
        lat = _num(f['lat'])!,
        lng = _num(f['lng'])!,
        margen = _num(f['margen'])!,
        floja = f['floja'] == true,
        hueco = f['hueco'] == true;
  final DateTime hora;
  final double lat;
  final double lng;
  final double margen; // metros
  final bool floja; // con demasiado margen para dibujar un camino con ella
  final bool hueco; // antes de esta pasó demasiado tiempo sin lecturas
}

/// Dónde está un guarda de turno, según su teléfono (`guard_place`). La frase, la dirección y si es dentro o fuera las decide la base.
class LugarVista {
  LugarVista(this._f)
      : estado = const {
              'fuera_de_turno': EstadoLugar.fueraDeTurno,
              'cubre': EstadoLugar.cubre,
              'sin_version': EstadoLugar.sinVersion,
              'sin_aviso': EstadoLugar.sinAviso,
              'sin_lecturas': EstadoLugar.sinLecturas,
              'ok': EstadoLugar.ok,
            }[_f['estado']] ??
            EstadoLugar.apagado;
  final Fila _f;
  final EstadoLugar estado;
  late final Map _ultima = (_f['ultima'] as Map?) ?? const {}, _internet = (_f['internet'] as Map?) ?? const {}, _zona = (_f['zona'] as Map?) ?? const {};

  /// La última lectura, haya dado ubicación o no.
  late final DateTime? hora = _hora(_ultima['a']);

  /// Cuándo llegó a la base, si llegó tarde por falta de internet.
  late final DateTime? llego = _ultima['tarde'] == true ? _hora(_ultima['llego']) : null;
  bool get falsa => _ultima['falsa'] == true;
  bool get ubico => _ultima['ubico'] == true;

  /// La última ubicación que sirve. Puede ser de antes de [hora]. Nula: no hay ninguna.
  late final Pisada? donde = switch (_f['lugar']) { final Map m => Pisada._(Fila.from(m)), _ => null };
  bool get fuera => (_f['lugar'] as Map?)?['lado'] == 'fuera';
  late final List<Pisada> antes = [for (final p in _filas(_f['antes'])) Pisada._(p)];

  /// Hacia dónde iba: en grados desde el norte, y en palabras ("hacia Portón"). Nulo si no se puede saber.
  double? get rumbo => _num(_f['rumbo']);
  String? get hacia => _texto(_f['hacia']);

  InternetVista? get internet =>
      const {'con': InternetVista.con, 'sin': InternetVista.sin, 'apagado': InternetVista.apagado, 'no_llega': InternetVista.noLlega}[_internet['estado']];
  int? get barras => (_internet['barras'] as num?)?.toInt();
  String? get compania => _texto(_internet['compania']);

  /// Los ratos con el internet apagado a mano.
  late final List<(DateTime, DateTime)> apagados = [for (final x in _filas(_f['apagados'])) (_hora(x['de'])!, _hora(x['a'])!)];
  FallaZona get fallaGps => _falla(_zona['gps']);
  FallaZona get fallaInternet => _falla(_zona['internet']);
  static FallaZona _falla(Object? v) =>
      const {'casi_nunca': FallaZona.casiNunca, 'a_veces': FallaZona.aVeces, 'seguido': FallaZona.seguido}[v] ?? FallaZona.sinDatos;
  String? get frase => _texto(_f['frase']);
}

/// Lo que caminó una persona en una ronda, en orden.
class TramoVista {
  TramoVista(Fila f)
      : guardaId = '${f['guarda']}',
        nombre = _texto(f['nombre']),
        desde = _hora(f['desde'])!,
        pasos = [for (final p in _filas(f['puntos'])) Pisada._(p)];
  final String guardaId;
  final String? nombre;
  final DateTime desde; // cuándo recibió el puesto
  final List<Pisada> pasos;
}

/// Alguien que va en camino a un puesto (`relief_status`, lista `going`).
class EnCaminoVista {
  EnCaminoVista(this.puesto, this._f);
  final String puesto;
  final Fila _f;
  String get nombre => (_f['name'] as String?) ?? 'Alguien';
  bool get tarde => _f['late'] == true;
  DateTime? get llega => _hora(_f['eta']);
}

/// Punto de ronda, o lectura de uno: lo único con una coordenada propia dentro del sitio, si alguien la guardó.
class PuntoVista {
  PuntoVista({required this.nombre, required this.lat, required this.lng, this.id, this.leido, this.guardaId, this.puestoId});
  final String? id;
  final String nombre;
  final double? lat;
  final double? lng;
  final DateTime? leido;
  final String? guardaId; // quién lo leyó
  final String? puestoId; // de qué puesto es el punto
  bool get conLugar => lat != null && lng != null;
}

/// Por qué una lectura no contó. Lo decidió la base al recibirla.
enum PorQueNo { lejos, ubicacionFalsa, horaVieja, otroPuesto }

/// Un punto de una ronda: con [leido], ya contó.
class PuntoRonda extends PuntoVista {
  PuntoRonda._(Fila f, Map? intento)
      : tarde = f['late'] == true,
        lejos = f['far'] == true,
        porQueNo = const {'lejos': PorQueNo.lejos, 'ubicacion_falsa': PorQueNo.ubicacionFalsa, 'hora_vieja': PorQueNo.horaVieja, 'otro_puesto': PorQueNo.otroPuesto}[intento?['why']],
        intentoDe = intento?['by'] as String?,
        movido = f['moved'] == true,
        super(
            id: '${f['id']}',
            nombre: (f['name'] as String?) ?? 'Punto',
            lat: _num(f['lat']),
            lng: _num(f['lng']),
            leido: _hora(f['at']),
            guardaId: f['by'] as String?);
  final bool tarde; // la lectura llegó después, por falta de señal
  final bool lejos; // contó aunque lo leyó lejos: ese sitio solo registra el GPS
  final PorQueNo? porQueNo; // tiene una lectura, y no contó
  final String? intentoDe;

  /// La ronda no anotó dónde estaba, y el punto cambió de lugar después: sale donde está hoy.
  final bool movido;
}

/// Una ronda, abierta o cerrada, con los puntos que le tocan.
class RondaVista {
  RondaVista(this._f);
  final Fila _f;
  String get id => '${_f['id']}';

  /// De qué puesto es. Nulo: es de todo el sitio, también donde las rondas van por puesto y hay puntos que no son de ninguno.
  String? get puestoId => _f['post_id'] as String?;
  bool get deTodoElSitio => puestoId == null;

  /// "Garita", o "todo el sitio".
  String get de => deTodoElSitio ? 'todo el sitio' : '${_f['post'] ?? 'un puesto sin nombre'}';
  String? get guardaId => _f['guard_id'] as String?;
  late final DateTime empieza = _hora(_f['due_at'])!;
  late final DateTime vence = _hora(_f['expires_at'])!;
  bool get abierta => _f['status'] == 'pending';
  bool get vencio => _f['status'] == 'missed';
  bool get enEspera => _f['held'] == true;

  /// Nulo: no tuvo alerta.
  bool? get alertaAbierta => _f['alert_open'] as bool?;
  late final List<PuntoRonda> puntos = [for (final p in _filas(_f['points'])) PuntoRonda._(p, p['attempt'] as Map?)];

  /// Cuántos tenía. En una cerrada antes de que la base guardara cuáles eran, pueden ser más que [puntos].
  late final int total = math.max((_f['total'] as num?)?.toInt() ?? 0, puntos.length);

  /// Los leídos, en el orden en que los leyó.
  late final List<PuntoRonda> leidos = [for (final p in puntos) if (p.leido != null) p]..sort((a, b) => a.leido!.compareTo(b.leido!));

  bool laLeyo(String guarda) => leidos.any((p) => p.guardaId == guarda);
}

/// `sinPermiso`: la base contestó "no autorizado". No es una falla: se quita lo que había.
enum EstadoRondas { sinPermiso, sinModulo, apagadas, encendidas }

/// Las rondas de un sitio (`site_rounds`).
class RondasVista {
  RondasVista(this._f) : estado = const {'sin_modulo': EstadoRondas.sinModulo, 'apagadas': EstadoRondas.apagadas}[_f['estado']] ?? EstadoRondas.encendidas;
  RondasVista.sinPermiso()
      : _f = const {},
        estado = EstadoRondas.sinPermiso;
  final Fila _f;
  final EstadoRondas estado;

  /// Cada puesto tiene su ronda. Si no, hay una sola para todo el sitio.
  bool get porPuesto => _f['by_post'] == true;

  /// Quien mira puede encenderlas y cambiar los recorridos.
  bool get puedeEncender => _f['manages'] == true;
  late final List<PuntoVista> puntos = [
    for (final f in _filas(_f['puntos']))
      PuntoVista(id: '${f['id']}', nombre: '${f['name']}', lat: _num(f['lat']), lng: _num(f['lng']), puestoId: f['post_id'] as String?),
  ];

  /// De la más nueva a la más vieja.
  late final List<RondaVista> rondas = [for (final f in _filas(_f['rondas'])) RondaVista(f)];

  /// Las lecturas de 24 h, de la más nueva a la más vieja.
  late final List<PuntoVista> lecturas = [
    for (final f in _filas(_f['lecturas']))
      if (f['lat'] != null && f['lng'] != null)
        PuntoVista(
            nombre: (f['name'] as String?) ?? 'un punto de ronda',
            lat: _num(f['lat']),
            lng: _num(f['lng']),
            leido: _hora(f['scanned_at']),
            guardaId: '${f['guard_id']}'),
  ];
}

/// Un incidente de la bitácora del sitio: el que se reportó como tal, o una novedad que alguien convirtió en incidente.
class IncidenteVista {
  IncidenteVista(this._f);
  final Fila _f;
  String get id => '${_f['id']}';
  String? get autorId => _f['author_id'] as String?;
  String get texto {
    final t = ((_f['body'] as String?) ?? '').trim();
    return t.isEmpty ? 'Sin descripción.' : t;
  }

  late final DateTime hora = _hora(_f['happened_at'])!;
  bool get loVeCliente => _f['client_visible'] == true;
}

String? _texto(Object? v) {
  final t = ((v as String?) ?? '').trim();
  return t.isEmpty ? null : t;
}

/// Las partes de una ficha. Cada una se carga y falla por su cuenta.
enum ParteFicha {
  reportes('los reportes de los guardas'),
  enCamino('quién va en camino'),
  ronda('la ronda'),
  incidentes('los incidentes'),
  marcas('las entradas y cámaras'),
  contorno('el contorno'),
  nombres('los nombres'),
  fotos('las fotos'),
  ubicacion('la ubicación'),
  camino('por dónde caminó');

  const ParteFicha(this.nombre);
  final String nombre;
}

class FichaVista {
  FichaVista({
    this.reportes = const {},
    this.enCamino = const [],
    this.rondas,
    this.incidentes = const [],
    this.nombres = const {},
    this.fotos = const {},
    this.marcas,
    this.contorno,
  });

  /// Las entradas y cámaras. Nulo mientras la base no haya contestado: no es lo mismo que no tener.
  final MarcasVista? marcas;

  /// El contorno. Nulo mientras la base no haya contestado: no es lo mismo que no tener.
  final ContornoVista? contorno;

  /// Los de 30 días en el sitio, del más nuevo al más viejo, hasta [kHistoryRows].
  final List<IncidenteVista> incidentes;

  /// Cómo se llaman quienes están de turno o reportaron un incidente, si la base se lo dice a quien mira.
  final Map<String, String> nombres;

  /// La foto de perfil de quienes están de turno, por los que ya se preguntó. Sin valor: la base no se la muestra a quien mira.
  /// Con la ruta vacía: no tiene.
  final Map<String, ({String? ruta})?> fotos;

  /// La lista llegó hasta su tope: puede haber más viejos que no vinieron.
  bool get conTope => incidentes.length >= kHistoryRows;
  final Map<String, ReporteVista> reportes;
  final List<EnCaminoVista> enCamino;

  /// Nulo mientras la base no haya contestado.
  final RondasVista? rondas;
  List<PuntoVista> get puntos => rondas?.puntos ?? const [];
  List<PuntoVista> get leidas => rondas?.lecturas ?? const [];

  /// Las suyas: la que lleva a cargo, aquella donde leyó algún punto, y la que está abierta en su puesto o en todo el sitio aunque la
  /// lleve otro. De la más nueva a la más vieja.
  List<RondaVista> rondasDe(String guarda, String? puesto) => [
        for (final r in rondas?.rondas ?? const <RondaVista>[])
          if (r.guardaId == guarda || r.laLeyo(guarda) || (r.abierta && (r.deTodoElSitio || (puesto != null && r.puestoId == puesto)))) r,
      ];

  /// Los puntos que le tocan a quien está en ese puesto. Con una sola ronda por sitio, todos.
  List<PuntoVista> puntosDe(GuardaVista g) => [
        for (final p in puntos)
          if (!(rondas?.porPuesto ?? true) || (p.puestoId != null && p.puestoId == g.puestoId)) p,
      ];
  List<PuntoVista> leidasDe(String guarda) => [for (final l in leidas) if (l.guardaId == guarda) l];

  /// La última de cada guarda.
  late final List<PuntoVista> lecturas = () {
    final vistos = <String?>{};
    return [for (final l in leidas) if (vistos.add(l.guardaId)) l];
  }();
}

/// La base contestó, y dijo que no: lo que se mandó no entró. Cualquier otra falla no dice si entró.
sealed class Rechazo implements Exception {
  const Rechazo();
}

/// Quien mira no puede ver eso.
class SinPermiso extends Rechazo {
  const SinPermiso();
}

/// La empresa no tiene el módulo Rondas.
class SinModulo extends Rechazo {
  const SinModulo();
}

/// Otra persona cambió los puntos del sitio desde que se leyeron: no se guardó nada.
class OtraPersona extends Rechazo {
  const OtraPersona();
}

/// La base no aceptó lo que se mandó, y dijo por qué. [punto]: cuál, si es de uno.
class NoAceptado extends Rechazo {
  const NoAceptado(this.porque, {this.punto});
  final String porque;
  final String? punto;
}

enum MetodoRonda { qr, foto }

/// Un puesto abierto del sitio. Quién está en él lo dice [SitioVista.enPuesto]: el `guard_name` que trae `patrol_status` es de la última ronda.
typedef PuestoVista = ({String id, String nombre});

/// Cómo se hacen las rondas de un sitio (`patrol_status`).
class AjustesRonda {
  AjustesRonda(this._f);
  final Fila _f;
  bool get encendidas => _f['enabled'] == true;
  bool get porPuesto => _f['by_zone'] == true;

  /// Nulo: nadie lo ha elegido.
  MetodoRonda? get metodo => const {'qr': MetodoRonda.qr, 'photo': MetodoRonda.foto}[_f['method']];
  late final List<PuestoVista> puestos = [
    for (final z in _filas(_f['zones'])) (id: '${z['post_id']}', nombre: (z['name'] as String?) ?? 'Puesto'),
  ];

  /// Las rondas que alguien está haciendo ahora, o que vencieron y esperan a su teléfono.
  List<Fila> get enCurso => _filas(_f['en_curso']);

  /// "Cada 2 h, con 30 min para hacerla."
  String get horario {
    String dura(num m) => m % 60 == 0 ? '${m ~/ 60} h' : m < 60 ? '$m min' : '${m ~/ 60} h ${m % 60} min';
    final plazo = dura(_f['window_minutes'] as num? ?? 30);
    if (_f['schedule_mode'] == 'random') {
      final n = _f['min_rounds_per_shift'] as num? ?? 1;
      return '$n ronda${n == 1 ? '' : 's'} o más en cada turno de ${_f['shift_hours'] ?? 12} h, a horas que cambian, con $plazo para hacer cada una.';
    }
    return 'Cada ${dura(_f['every_minutes'] as num? ?? 120)}, con $plazo para hacerla.';
  }

  /// Los mismos, con lo que contestó la base al cambiar uno.
  AjustesRonda con(Fila cambiados) => AjustesRonda({..._f, for (final k in cambiados.keys) if (_f.containsKey(k)) k: cambiados[k]});
}

/// Lo que hay guardado de una lista del sitio, para editarla.
abstract interface class LecturaDeSitio {
  /// Cómo estaba al leerla. Al guardar se devuelve, y así la base sabe si alguien la cambió en medio.
  String get marca;
}

/// El contorno de un sitio, como lo da la base.
class ContornoVista implements LecturaDeSitio {
  ContornoVista(Fila f)
      : puede = f['puede'] == true,
        marca = '${f['marca']}',
        forma = switch (f['esquinas']) {
          final List l when l.isNotEmpty => FormaEditada([for (final p in l) (_num((p as List)[0])!, _num(p[1])!)], activo: f['activo'] == true),
          _ => null,
        };

  /// La base contestó que quien mira no puede verlo.
  const ContornoVista.sinPermiso()
      : puede = false,
        marca = '',
        forma = null;

  /// Quien mira puede dibujarlo y quitarlo.
  final bool puede;
  @override
  final String marca;

  /// El que está puesto, o el que tuvo y se quitó. Nulo: nunca tuvo.
  final FormaEditada? forma;
  FormaEditada? get puesta => (forma?.activo ?? false) ? forma : null;
}

/// Algo del sitio que queda fuera de un contorno: qué es (sitio, punto, entrada, camara o puesto) y cuál.
typedef LugarFuera = ({String que, String id});

/// Las entradas y cámaras de un sitio, como las da la base.
class MarcasVista implements LecturaDeSitio {
  MarcasVista(Fila f)
      : puede = f['puede'] == true,
        sinPermiso = false,
        marca = '${f['marca']}',
        sinCamaras = f['sin_camaras'] == true,
        todas = [
          for (final m in _filas(f['marcas']))
            MarcaEditada(
              id: '${m['id']}',
              nombre: '${m['name']}',
              tipo: TipoMarca.values.byName('${m['kind']}'),
              rumbo: _num(m['heading']) ?? 0,
              alcance: _num(m['range_m']),
              activo: m['active'] == true,
              lat: _num(m['lat']),
              lng: _num(m['lng']),
            ),
        ];

  /// La base contestó que quien mira no puede verlas.
  const MarcasVista.sinPermiso()
      : puede = false,
        sinPermiso = true,
        marca = '',
        sinCamaras = false,
        todas = const [];

  /// Quien mira puede ponerlas y moverlas.
  final bool puede;
  final bool sinPermiso;

  /// Alguien dijo que el sitio no tiene. Si no hay ninguna y esto es falso, nadie las ha marcado.
  final bool sinCamaras;
  @override
  final String marca;

  /// En su orden; las quitadas vienen solo para quien puede volver a ponerlas.
  final List<MarcaEditada> todas;
  List<MarcaEditada> get puestas => [for (final m in todas) if (m.activo) m];
}

/// Lo que hace falta para editar los recorridos de un sitio (`patrol_editor`).
class EditorVista implements LecturaDeSitio {
  EditorVista(Fila f)
      : ajustes = AjustesRonda(Fila.from(f['ajustes'] as Map)),
        marca = '${f['marca']}',
        puntos = [
          for (final p in _filas(f['puntos']))
            PuntoEditado(
              id: '${p['id']}',
              nombre: '${p['name']}',
              instrucciones: _texto(p['instructions']),
              puestoId: p['post_id'] as String?,
              activo: p['active'] == true,
              codigo: p['code'] as String?,
              lat: _num(p['lat']),
              lng: _num(p['lng']),
              confirmado: p['confirmed'] == true,
              radio: _num(p['radius_m']) ?? 30,
            ),
        ];
  final AjustesRonda ajustes;
  @override
  final String marca;

  /// Todos, también los quitados, en su orden.
  final List<PuntoEditado> puntos;
}

/// Lo que contesta el servidor, sin tocar. Lo da staging ([ServidorVista]); en las pruebas, una fuente con la misma forma.
abstract class FuenteVista {
  Future<Fila?> quien();
  Future<List<Fila>> empresas();

  /// Los sitios con sus avisos ya unidos ([loadSiteBoard]).
  Future<({List<Fila> sites, bool complete})> tablero();
  Future<List<Fila>> lugares(String? empresa);
  Future<List<Fila>> reportes(String sitio);
  Future<List<Fila>> relevos(String sitio);

  /// Las rondas del sitio, sus puntos y sus lecturas. Lanza [SinPermiso] si la base contestó que quien mira no puede verlas.
  Future<Fila> rondas(String sitio);
  Future<List<Fila>> incidentes(String sitio);
  Future<List<Fila>> nombres(Set<String> ids);

  /// Dónde está la foto de cada una (`avatar_path`). La base solo contesta por las que quien mira puede ver.
  Future<List<Fila>> fotosDe(Set<String> ids);

  /// Esa foto. Lanza [FotoNoEsta] si el servidor contestó que ese archivo no está, y otro error si no
  /// contestó.
  Future<Uint8List> foto(String ruta);

  /// El modelo de esos sitios: `id`, `updated_at` y `modelo` (nulo si no tiene).
  Future<List<Fila>> modelos(Set<String> ids);

  /// Las tres de editar recorridos. Lanzan [SinPermiso], [SinModulo], [OtraPersona] o [NoAceptado] si la base contestó que no.
  Future<Fila> editor(String sitio);
  Future<void> guardarPuntos(String sitio, List<Fila> puntos, String marca);
  Future<Fila> ajustar(String sitio, Fila cambio);

  /// Las entradas y cámaras del sitio, y guardarlas. Contestan que no como las de recorridos.
  Future<Fila> marcas(String sitio);
  Future<void> guardarMarcas(String sitio, List<Fila> marcas, bool sinCamaras, String marca);

  /// La ubicación de un guarda, y el camino de una ronda. Lanzan [SinPermiso] si la base contestó que no.
  Future<Fila> lugar(String guarda, String sitio);
  Future<List<Fila>> camino(String ronda);

  /// El contorno del sitio, qué queda fuera de una forma, y guardarlo. Contestan que no como las de recorridos.
  /// [esquinas]: latitud y longitud de cada una; nulas al guardar, la forma queda como estaba.
  Future<Fila> contorno(String sitio);
  Future<List<Fila>> fueraDelContorno(String sitio, List<List<double>> esquinas, List<Fila> puestos);
  Future<void> guardarContorno(String sitio, List<List<double>>? esquinas, bool activo, String marca);
}

/// Lee una fuente y la convierte en lo que pinta la vista.
class VistaDatos {
  VistaDatos(this.fuente);
  final FuenteVista fuente;

  Future<Quien?> quien() async => Quien.deFila(await fuente.quien());
  Future<List<Empresa>> empresas() async => [for (final f in await fuente.empresas()) Empresa.deFila(f)];

  /// La lista sale SOLO de `supervisor_overview`: `sites` agrega la coordenada y la empresa a los que vinieron ahí, nunca suma
  /// uno. Si esa parte falla quedan las coordenadas de [antes]. [empresa]: la que eligió el súper admin, que recibe los sitios de todas.
  Future<({List<SitioVista> sitios, bool completo, bool conLugares})> sitios({String? empresa, List<SitioVista> antes = const []}) async {
    final lugaresF = loadPart(fuente.lugares(empresa));
    final t = await fuente.tablero();
    final lugares = await lugaresF;
    // Sin saber de qué empresa es cada sitio no se puede enseñar el de una sola: la carga falla, no se mezclan.
    if (empresa != null && !lugares.ok) throw StateError('No se supo de qué empresa es cada sitio');
    final por = lugares.ok
        ? {for (final l in lugares.or(const [])) '${l['id']}': l}
        : {for (final s in antes) if (s._lugar != null) s.id: s._lugar};
    // Al administrador y al supervisor también les vienen los sitios apagados: no se vigilan.
    final suyos = [
      for (final s in t.sites)
        if (s['active'] != false && (empresa == null || por['${s['id']}']?['company_id'] == empresa)) s,
    ];
    final modelos = await _modelos([for (final s in suyos) '${s['id']}'], por, {for (final s in antes) s.id: s._modelo});
    final lista = [
      for (final s in suyos) SitioVista(s, lugar: por['${s['id']}'], modelo: modelos['${s['id']}'] ?? const ModeloDe()),
    ]..sort(SitioVista.comparar);
    return (sitios: lista, completo: t.complete, conLugares: lugares.ok);
  }

  Future<EditorVista> editor(String sitio) async => EditorVista(await fuente.editor(sitio));

  /// El lugar viaja solo en los puntos nuevos y en los movidos: mandarlo en los demás les quitaría la confirmación con GPS.
  Future<void> guardarPuntos(String sitio, List<PuntoEditado> puntos, String marca) => fuente.guardarPuntos(
      sitio,
      [
        for (final p in puntos)
          {
            'id': p.id,
            'name': p.nombre,
            'instructions': p.instrucciones,
            'post_id': p.puestoId,
            'active': p.activo,
            if (p.nuevo || p.movido) ...{'map_lat': p.lat, 'map_lng': p.lng},
          },
      ],
      marca);

  Future<MarcasVista> marcas(String sitio) async => MarcasVista(await fuente.marcas(sitio));

  /// El lugar viaja solo en las nuevas y en las movidas: ahí mira la base qué tan lejos queda del sitio.
  Future<void> guardarMarcas(String sitio, List<MarcaEditada> marcas, {required bool sinCamaras, required String marca}) => fuente.guardarMarcas(
      sitio,
      [
        for (final m in marcas)
          {
            'id': m.id,
            'name': m.nombre,
            'kind': m.tipo.name,
            'heading': m.rumbo,
            if (m.esCamara) 'range_m': m.alcance,
            'active': m.activo,
            if (m.nuevo || m.movido) ...{'lat': m.lat, 'lng': m.lng},
          },
      ],
      sinCamaras,
      marca);

  Future<ContornoVista> contorno(String sitio) async => ContornoVista(await fuente.contorno(sitio));
  static List<List<double>> _pares(List<(double, double)> l) => [for (final (lat, lng) in l) [lat, lng]];

  /// [puestos]: dónde está cada uno. La base no lo guarda: sale del modelo.
  Future<Set<LugarFuera>> fueraDelContorno(String sitio, List<(double, double)> esquinas, Map<String, (double, double)> puestos) async => {
        for (final f in await fuente.fueraDelContorno(sitio, _pares(esquinas), [for (final p in puestos.entries) {'id': p.key, 'lat': p.value.$1, 'lng': p.value.$2}]))
          (que: '${f['que']}', id: '${f['id']}'),
      };

  /// Sin [esquinas], el contorno se quita.
  Future<void> guardarContorno(String sitio, List<(double, double)>? esquinas, String marca) =>
      fuente.guardarContorno(sitio, esquinas == null ? null : _pares(esquinas), esquinas != null, marca);

  /// Cambia un dato y nada más.
  Future<AjustesRonda> ajustar(String sitio, AjustesRonda antes, {bool? encendidas, bool? porPuesto, MetodoRonda? metodo}) async => antes.con(await fuente.ajustar(sitio, {
        if (encendidas != null) 'enabled': encendidas,
        if (porPuesto != null) 'by_zone': porPuesto,
        if (metodo != null) 'method': metodo == MetodoRonda.qr ? 'qr' : 'photo',
      }));

  /// Pide el modelo solo de los sitios cuya fila cambió, o que no se pudo leer la vez pasada. Un sitio grande pesa unos 40 KB.
  Future<Map<String, ModeloDe>> _modelos(List<String> sitios, Map<String, Fila?> lugares, Map<String, ModeloDe> antes) async {
    String? cambio(String id) => lugares[id]?['updated_at'] as String?;
    final pedir = {
      for (final id in sitios)
        if (cambio(id) != null && (antes[id]?.cambio != cambio(id) || antes[id]?.falla == FallaModelo.noCargo)) id,
    };
    if (pedir.isEmpty) return antes;
    final r = await loadPart(fuente.modelos(pedir));
    final filas = {for (final f in r.or(const [])) '${f['id']}': f};
    return {
      ...antes,
      for (final id in pedir) id: r.ok ? _leerModelo(filas[id], cambio(id), antes[id], demo: lugares[id]?['company_id'] == kEmpresaDemo) : ModeloDe(modelo: antes[id]?.modelo, falla: FallaModelo.noCargo),
    };
  }

  static ModeloDe _leerModelo(Fila? f, String? cambio, ModeloDe? antes, {required bool demo}) {
    try {
      final m = ModeloSitio.leer(f?['modelo'], demo: demo);
      final tenia = antes?.modelo != null || antes?.falla == FallaModelo.borrado;
      return ModeloDe(cambio: cambio, modelo: m, falla: m == null && tenia ? FallaModelo.borrado : null);
    } on ModeloMalo catch (e) {
      return ModeloDe(cambio: cambio, falla: e.falla);
    }
  }

  /// La escena no pudo dibujar un modelo aceptado: se suelta, y la ficha deja de usarlo también. Se vuelve a leer si el sitio cambia.
  List<SitioVista> sinModelo(List<SitioVista> sitios, String id) => [
        for (final s in sitios)
          s.id == id && s.modelo != null
              ? SitioVista(s._real, lugar: s._lugar, modelo: ModeloDe(cambio: s._modelo.cambio, falla: FallaModelo.incompleto))
              : s,
      ];

  /// La carga falló: lo que se veía se conserva, pero ningún sitio queda en verde.
  void sinConfirmar(List<SitioVista> sitios) => markUnsure([for (final s in sitios) ...{s._f, s._real}]);

  /// "No autorizado" es una respuesta, no una falla: se dice y se quita lo que había. Lo demás sigue siendo una falla.
  Future<RondasVista> _rondas(String sitio) async {
    try {
      return RondasVista(await fuente.rondas(sitio));
    } on SinPermiso {
      return RondasVista.sinPermiso();
    }
  }

  /// Nulo: quien mira no puede verla.
  Future<LugarVista?> lugar(String guarda, String sitio) async {
    try {
      return LugarVista(await fuente.lugar(guarda, sitio));
    } on SinPermiso {
      return null;
    }
  }

  /// Por dónde se caminó una ronda, un tramo por persona. Vacío: no se guardó.
  Future<List<TramoVista>> camino(String ronda) async {
    try {
      return [for (final f in await fuente.camino(ronda)) TramoVista(f)];
    } on SinPermiso {
      return const [];
    }
  }

  Future<MarcasVista> _marcas(String sitio) async {
    try {
      return await marcas(sitio);
    } on SinPermiso {
      return const MarcasVista.sinPermiso();
    }
  }

  Future<ContornoVista> _contorno(String sitio) async {
    try {
      return await contorno(sitio);
    } on SinPermiso {
      return const ContornoVista.sinPermiso();
    }
  }

  /// Cada parte puede fallar sola: conserva lo que se sabía ([antes]) y se dice cuál fue.
  Future<({FichaVista ficha, Set<ParteFicha> fallo})> ficha(SitioVista s, {FichaVista? antes}) async {
    final ya = antes ?? FichaVista(), sitio = s.id, deTurno = {for (final g in s.guardas) g.id};
    final reportesF = loadPart(fuente.reportes(sitio));
    final relevosF = s.ajeno ? null : loadPart(fuente.relevos(sitio));
    final rondasF = loadPart(_rondas(sitio));
    final marcasF = loadPart(_marcas(sitio));
    final contornoF = loadPart(_contorno(sitio));
    final incidentesF = loadPart(fuente.incidentes(sitio));
    final fotosF = loadPart(_fotos(deTurno));
    // Sin la ficha de los guardas, sus nombres siempre volverían vacíos.
    final nombresF = s.ajeno ? null : loadPart(_nombres(deTurno, incidentesF, rondasF, ya));
    final incidentes = await incidentesF, nombres = await nombresF, fotos = await fotosF;
    final reportes = await reportesF, relevos = await relevosF, rondas = await rondasF, marcas = await marcasF, contorno = await contornoF;
    bool mal(PartResult<Object?>? p) => p != null && !p.ok;
    return (
      ficha: FichaVista(
        reportes: reportes.ok
            ? {for (final f in reportes.or(const [])) '${f['guard_id']}': ReporteVista(f)}
            : ya.reportes,
        // Lo que ya no se pide, porque dejó de ser suyo con la ficha abierta, no se conserva: se quedaría viejo sin decirlo.
        enCamino: relevos != null && !relevos.ok
            ? ya.enCamino
            : [
                for (final p in relevos?.or(const []) ?? const <Fila>[])
                  for (final g in _filas(p['going'])) EnCaminoVista((p['post_name'] as String?) ?? 'Puesto', g),
              ],
        rondas: rondas.ok ? rondas.or(RondasVista.sinPermiso()) : ya.rondas,
        incidentes: incidentes.ok ? [for (final f in incidentes.or(const [])) IncidenteVista(f)] : ya.incidentes,
        nombres: nombres != null && !nombres.ok ? ya.nombres : nombres?.or(const {}) ?? const {},
        fotos: fotos.ok ? fotos.or(const {}) : ya.fotos,
        marcas: marcas.ok ? marcas.or(const MarcasVista.sinPermiso()) : ya.marcas,
        contorno: contorno.ok ? contorno.or(const ContornoVista.sinPermiso()) : ya.contorno,
      ),
      fallo: {
        if (mal(reportes)) ParteFicha.reportes,
        if (mal(relevos)) ParteFicha.enCamino,
        if (mal(rondas)) ParteFicha.ronda,
        if (mal(incidentes)) ParteFicha.incidentes,
        if (mal(marcas)) ParteFicha.marcas,
        if (mal(contorno)) ParteFicha.contorno,
        if (mal(nombres)) ParteFicha.nombres,
        if (mal(fotos)) ParteFicha.fotos,
      },
    );
  }

  /// Quienes están de turno, quienes reportaron los incidentes que se van a leer y quienes hicieron las rondas.
  Future<Map<String, String>> _nombres(Iterable<String> deTurno, Future<PartResult<List<Fila>>> incidentes, Future<PartResult<RondasVista>> rondasF, FichaVista ya) async {
    final r = await incidentes, q = await rondasF, rondas = (q.ok ? q.or(RondasVista.sinPermiso()) : ya.rondas)?.rondas ?? const <RondaVista>[];
    final autores = r.ok ? [for (final f in r.or(const [])) f['author_id'] as String?] : [for (final i in ya.incidentes) i.autorId];
    final deRonda = [for (final x in rondas) ...[x.guardaId, for (final p in x.puntos) ...[p.guardaId, p.intentoDe]]];
    final ids = {...deTurno, ...autores.nonNulls, ...deRonda.nonNulls};
    final filas = ids.isEmpty ? const <Fila>[] : await fuente.nombres(ids);
    return {for (final f in filas) if (_texto(f['full_name']) case final n?) '${f['id']}': n};
  }

  Future<Map<String, ({String? ruta})?>> _fotos(Set<String> deTurno) async {
    final filas = deTurno.isEmpty ? const <Fila>[] : await fuente.fotosDe(deTurno);
    return {for (final id in deTurno) id: null, for (final f in filas) '${f['id']}': (ruta: _texto(f['avatar_path']))};
  }
}

/// Cómo terminó un intento de entrar.
enum Entrada { bien, claveMala, sinRespuesta }

/// Staging. Todo sale por [SoloMirar].
class ServidorVista implements FuenteVista {
  ServidorVista({SoloMirar? salida, this.llave = const String.fromEnvironment('SUPABASE_KEY')}) : salida = salida ?? SoloMirar();

  final SoloMirar salida;
  final String llave;

  static bool _listo = false;

  /// Hay una sesión que nadie pidió cerrar: solo entonces su cierre es noticia. El aviso de la librería llega después de salir.
  bool _dentro = false;

  /// El servidor cerró la sesión, o ya no se pudo renovar. Quedarse sin señal nunca llega aquí (`SessionGuard`).
  final _cerrada = StreamController<void>.broadcast();
  Stream<void> get cerrada => _cerrada.stream;

  /// Abre la salida y dice si ya había una sesión en este navegador.
  Future<bool> abrir() async {
    salida.abierta = true;
    if (!_listo) {
      await Supabase.initialize(
        url: kVistaServidor,
        publishableKey: llave,
        httpClient: salida,
        debug: false,
        postgrestOptions: kRestOptions,
        authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
      );
      _listo = true;
    }
    _oir();
    return _dentro = supabase.auth.currentSession != null;
  }

  StreamSubscription<AuthState>? _sub;
  void _oir() => _sub ??= supabase.auth.onAuthStateChange.listen((e) {
        if (e.event != AuthChangeEvent.signedOut || !_dentro) return;
        _dentro = false;
        if (salida.abierta) _cerrada.add(null);
      }, onError: (Object _) {/* sin señal: la sesión se sigue teniendo y la carga ya dice que falló */});

  void cerrar() => salida.abierta = false;

  Future<Entrada> entrar(String correo, String clave) async {
    try {
      await supabase.auth.signInWithPassword(email: correo.trim(), password: clave);
      await SessionGuard.entered();
      _dentro = true;
      return Entrada.bien;
    } on AuthRetryableFetchException {
      return Entrada.sinRespuesta;
    } on AuthException catch (e) {
      // Solo el servidor puede decir que la clave está mal. Lo demás (límite de intentos, fallo) no se le achaca a la persona.
      return e.code == 'invalid_credentials' || e.code == 'validation_failed' ? Entrada.claveMala : Entrada.sinRespuesta;
    }
  }

  Future<void> salir() async {
    _dentro = false;
    try {
      await supabase.auth.signOut(scope: SignOutScope.local);
    } on AuthException {
      // Sin señal: la sesión de este navegador ya se borró, que es lo que se pidió.
    }
  }

  /// ¿Sigue viva la sesión? La regla es de `SessionGuard`; si la cerraron, avisa por [cerrada].
  Future<void> verificar() => SessionGuard.verify(role: null);

  @override
  Future<Fila?> quien() => supabase
      .from('profiles')
      .select('role, full_name, active, company_id, companies(name, active, time_format)')
      .eq('id', supabase.auth.currentUser!.id)
      .maybeSingle();

  @override
  Future<List<Fila>> empresas() =>
      supabase.from('companies').select('id, name, time_format').eq('active', true).alfabetico('name').limit(kMaxRows);

  @override
  Future<({List<Fila> sites, bool complete})> tablero() => loadSiteBoard();

  @override
  Future<List<Fila>> lugares(String? empresa) {
    final q = supabase.from('sites').select('id, company_id, lat, lng, radius_m, updated_at');
    return runOnce((empresa == null ? q : q.eq('company_id', empresa)).alfabetico('id').limit(kMaxRows));
  }

  /// Es el único renglón de `survey` que [SoloMirar] deja salir: ahí también están las respuestas de seguridad del levantamiento.
  @override
  Future<List<Fila>> modelos(Set<String> ids) =>
      supabase.from('sites').select(kColumnasDelModelo).inFilter('id', [...ids]).limit(kMaxRows);

  @override
  Future<List<Fila>> reportes(String sitio) async =>
      _filas(await supabase.rpc('site_guard_presence', params: {'p_site': sitio}));

  @override
  Future<List<Fila>> relevos(String sitio) async => _filas(await supabase.rpc('relief_status', params: {'p_site': sitio}));

  @override
  Future<Fila> rondas(String sitio) async => Fila.from(await _pedir('site_rounds', {'p_site': sitio}) as Map);

  @override
  Future<Fila> editor(String sitio) async => Fila.from(await _pedir('patrol_editor', {'p_site': sitio}) as Map);

  @override
  Future<void> guardarPuntos(String sitio, List<Fila> puntos, String marca) =>
      _pedir('save_patrol_points', {'p_site': sitio, 'p_points': puntos, 'p_seen': marca});

  @override
  Future<Fila> ajustar(String sitio, Fila cambio) async => Fila.from(await _pedir('save_patrol_settings', {'p_site': sitio, 'p_data': cambio}) as Map);

  @override
  Future<Fila> marcas(String sitio) async => Fila.from(await _pedir('site_marks_view', {'p_site': sitio}) as Map);

  @override
  Future<void> guardarMarcas(String sitio, List<Fila> marcas, bool sinCamaras, String marca) =>
      _pedir('save_site_marks', {'p_site': sitio, 'p_marks': marcas, 'p_no_cameras': sinCamaras, 'p_seen': marca});

  @override
  Future<Fila> lugar(String guarda, String sitio) async => Fila.from(await _pedir('guard_place', {'p_guard': guarda, 'p_site': sitio}) as Map);

  @override
  Future<List<Fila>> camino(String ronda) async => _filas(await _pedir('round_path', {'p_round': ronda}));

  @override
  Future<Fila> contorno(String sitio) async => Fila.from(await _pedir('site_outline_view', {'p_site': sitio}) as Map);

  @override
  Future<List<Fila>> fueraDelContorno(String sitio, List<List<double>> esquinas, List<Fila> puestos) async =>
      _filas(await _pedir('site_outline_outside', {'p_site': sitio, 'p_corners': esquinas, 'p_posts': puestos}));

  @override
  Future<void> guardarContorno(String sitio, List<List<double>>? esquinas, bool activo, String marca) =>
      _pedir('save_site_outline', {'p_site': sitio, 'p_corners': esquinas, 'p_active': activo, 'p_seen': marca});

  /// Un "no" de la base se dice por su nombre; lo demás es una falla, y sigue como llegó.
  Future<Object?> _pedir(String funcion, Fila con) async {
    try {
      return await supabase.rpc<Object?>(funcion, params: con);
    } on PostgrestException catch (e) {
      throw switch (e.code) {
        // El mismo código sale si la petición viaja sin sesión: solo estas dos frases son de estas funciones.
        '42501' when e.message == 'no autorizado' => const SinPermiso(),
        '42501' when e.message.startsWith('Este módulo no está activo') => const SinModulo(),
        'RP001' => const OtraPersona(),
        '22023' => NoAceptado(e.message, punto: _texto(e.details?.toString())),
        _ => e,
      };
    }
  }

  /// El filtro va en la petición: las demás anotaciones de la bitácora nunca gastan el tope de filas.
  @override
  Future<List<Fila>> incidentes(String sitio) => supabase
      .from('site_log')
      .select('id, author_id, body, happened_at, client_visible')
      .eq('site_id', sitio)
      .gte('happened_at', DateTime.now().toUtc().subtract(kDiasDeIncidentes).toIso8601String())
      .or('category.eq.incidente,converted_at.not.is.null')
      .primeroLoMasNuevo('happened_at')
      .limit(kHistoryRows);

  @override
  Future<List<Fila>> nombres(Set<String> ids) =>
      supabase.from('profiles').select('id, full_name').inFilter('id', [...ids]).limit(kMaxRows);

  @override
  Future<List<Fila>> fotosDe(Set<String> ids) async => _filas(await supabase.rpc('person_photos', params: {'p_ids': [...ids]}));

  @override
  Future<Uint8List> foto(String ruta) async {
    try {
      return await supabase.storage.from('avatars').download(ruta);
    } on StorageException catch (e) {
      if (_noEsta(e)) throw FotoNoEsta(ruta);
      rethrow;
    }
  }

  /// Solo `not_found` es "ese archivo no está" (o esta persona no puede verlo). Un permiso vencido también llega como 404, con
  /// `Bucket not found`. En una descarga la librería no lee la respuesta: la deja entera en `message`.
  static bool _noEsta(StorageException e) {
    try {
      final v = jsonDecode(e.message);
      return v is Map && v['error'] == 'not_found';
    } on FormatException {
      return false; // no contestó el servidor de fotos: se vuelve a pedir
    }
  }
}

/// Arma filas con la misma forma que las del servidor, para las pruebas. Está en este archivo para que
/// los nombres de los campos se cambien en un solo lugar.
abstract final class Respuesta {
  static String _iso(DateTime d) => d.toUtc().toIso8601String();

  static Fila persona({required String nombre, required String rol, bool activo = true, Fila? empresa, bool empresaActiva = true}) => {
        'role': rol,
        'full_name': nombre,
        'active': activo,
        'company_id': empresa?['id'],
        'companies': empresa == null ? null : {...empresa, 'active': empresaActiva},
      };

  static Fila empresa(String id, String nombre, {String horas = '12h'}) => {'id': id, 'name': nombre, 'time_format': horas};

  static Fila lugar(String sitio, String empresa, double? lat, double? lng, {double radio = 100, String cambio = '2027-01-01'}) =>
      {'id': sitio, 'company_id': empresa, 'lat': lat, 'lng': lng, 'radius_m': radio, 'updated_at': cambio};
  static Fila modelo(String sitio, Object? modelo, {String cambio = '2027-01-01'}) => {'id': sitio, 'updated_at': cambio, 'modelo': modelo};

  static Fila sitio(
    String id,
    String nombre, {
    String? direccion,
    int puestos = 1,
    List<Fila> deTurno = const [],
    Fila? llegada,
    int alertas = 0,
    int rojas = 0,
    int sinRespuesta = 0,
    int minutos = 0,
    String? faltaEmergencia,
    (String, DateTime)? proximo,
    bool suyo = true,
    List<Fila>? estados,
  }) =>
      {
        'id': id,
        'name': nombre,
        'post_states': estados ?? Respuesta.estados(puestos, deTurno),
        'mine': suyo,
        'address': direccion,
        'posts': puestos,
        'on_duty': deTurno,
        'punctuality': llegada,
        'pending_alerts': alertas,
        'pending_red': rojas,
        'unanswered': sinRespuesta,
        'unanswered_min': minutos,
        'missing_emergency': faltaEmergencia,
        'next_shift': proximo == null ? null : {'name': proximo.$1, 'starts_at': _iso(proximo.$2)},
      };

  /// Una fila de `post_states`. [estado]: occupied, off, coming o empty (`private.post_state`).
  static Fila estado(String puesto, String estado, String color,
          {String? id, DateTime? desde, DateTime? rojoA, bool sinTurno = false, List<Fila> gente = const [], (String?, DateTime, bool)? viene}) =>
      {
        'post_id': id ?? 'puesto-$puesto', 'post': puesto, 'state': estado, 'level': color,
        'since': desde == null ? null : _iso(desde), 'red_at': rojoA == null ? null : _iso(rojoA), 'no_shift': sinTurno,
        'people': gente.isEmpty ? null : gente,
        'coming': viene == null ? null : {'name': viene.$1, 'until': _iso(viene.$2), 'late': viene.$3},
      };

  /// Con guarda, los puestos de quienes están; los demás, solos y todavía en naranja.
  static List<Fila> estados(int puestos, List<Fila> gente) {
    final con = {for (final g in gente) g['post'] as String: g['post_id'] as String?};
    return [
      for (final MapEntry(key: p, value: id) in con.entries)
        estado(p, 'occupied', 'ok', id: id, gente: [
          for (final g in gente)
            if (g['post'] == p) {'guard_id': g['guard_id'], 'name': g['name'], 'since': g['since'], 'cover': g['cover'] ?? false, 'away': g['away']},
        ]),
      for (var i = con.length + 1; i <= puestos; i++) estado('Puesto $i', 'empty', 'orange'),
    ];
  }

  static Fila guarda(String id, String nombre, String puesto, DateTime desde,
          {(DateTime, DateTime)? turno, (DateTime, int)? estadia, (String, DateTime)? relevo, (String?, DateTime)? cubre}) =>
      {
        'guard_id': id,
        'name': nombre,
        'post': puesto,
        'post_id': 'puesto-$puesto',
        'since': _iso(desde),
        'duty': {
          'shift': turno == null ? null : {
              'starts_at': _iso(turno.$1),
              'ends_at': _iso(turno.$2),
              'block_end': _iso(estadia?.$1 ?? turno.$2),
              'block_days': estadia?.$2 ?? 1,
            },
          'relief': relevo == null ? null : {'name': relevo.$1, 'starts_at': _iso(relevo.$2)},
          'covering': cubre == null ? null : {'for_name': cubre.$1, 'since': _iso(cubre.$2)},
        },
      };

  /// [estado]: on_time, late, missing, covered_way, covered… (`private.site_punctuality`).
  static Fila llegada(String estado, String nombre, DateTime turno, {DateTime? inicio, int tarde = 0, String? cubre, DateTime? cubreDesde}) => {
        'status': estado,
        'name': nombre,
        'scheduled': _iso(turno),
        'started_at': inicio == null ? null : _iso(inicio),
        'late_min': tarde,
        'covered_by': cubre,
        'cover_arrived_at': cubreDesde == null ? null : _iso(cubreDesde),
      };

  static Fila reporte(String guarda, DateTime hora, {bool? dentro, int? metros, int? bateria, bool cargando = false}) =>
      {'guard_id': guarda, 'seen_at': _iso(hora), 'inside_site': dentro, 'distance_m': metros, 'battery': bateria, 'charging': cargando};

  static Fila relevos(String puesto, List<Fila> van) => {'post_name': puesto, 'going': van};
  static Fila va(String nombre, DateTime? llega, {bool tarde = false}) =>
      {'name': nombre, 'eta': llega == null ? null : _iso(llega), 'late': tarde};

  static Fila incidente(String id, String? autor, DateTime hora, String? texto, {bool cliente = false}) =>
      {'id': id, 'author_id': autor, 'happened_at': _iso(hora), 'body': texto, 'client_visible': cliente};
  static Fila nombre(String id, String? nombre) => {'id': id, 'full_name': nombre};
  static Fila foto(String id, String? ruta) => {'id': id, 'avatar_path': ruta};

  /// Lo que contesta `site_rounds`.
  static Fila rondas({String estado = 'encendidas', bool porPuesto = true, bool manages = true, List<Fila> puntos = const [], List<Fila> rondas = const [], List<Fila> lecturas = const []}) =>
      {'estado': estado, 'by_post': porPuesto, 'manages': manages, 'puntos': puntos, 'rondas': rondas, 'lecturas': lecturas};
  static Fila punto(String id, String nombre, double? lat, double? lng, {String? puesto}) =>
      {'id': id, 'name': nombre, 'post_id': puesto == null ? null : 'puesto-$puesto', 'lat': lat, 'lng': lng};

  /// Lo que contesta `patrol_editor`. [puestos]: los abiertos del sitio, y quién hizo la última ronda de cada uno.
  static Fila editor(List<Fila> puntos,
          {String marca = 'm1', bool encendidas = true, bool porPuesto = true, String? metodo = 'qr', Map<String, String?> puestos = const {'Garita': null}, List<Fila> enCurso = const []}) =>
      {
        'ajustes': {
          'en_curso': enCurso,
          'enabled': encendidas,
          'by_zone': porPuesto,
          'method': metodo,
          'every_minutes': 120,
          'window_minutes': 30,
          'schedule_mode': 'fixed',
          'min_rounds_per_shift': null,
          'shift_hours': 12,
          'zones': [for (final p in puestos.entries) {'post_id': 'puesto-${p.key}', 'name': p.key, 'guard_name': p.value}],
        },
        'marca': marca,
        'puntos': puntos,
      };
  /// Una ronda abierta, como la dice la base a quien edita. Sin [puesto]: una sola por sitio.
  static Fila enCurso({String? puesto = 'Garita', String? guarda = 'Beto', int leidos = 2, int total = 3, bool vencida = false}) => {
        'id': 'ronda-$puesto',
        'zoned': puesto != null,
        'post_id': puesto == null ? null : 'puesto-$puesto',
        'post': puesto,
        'guarda': guarda,
        'leidos': leidos,
        'total': total,
        'vencida': vencida,
      };
  static Fila editado(String id, String nombre, double? lat, double? lng,
          {String? puesto, bool activo = true, bool confirmado = false, String? revisar, String? codigo}) =>
      {
        ...punto(id, nombre, lat, lng, puesto: puesto),
        'instructions': revisar,
        'active': activo,
        'code': codigo ?? 'codigo-$id',
        'confirmed': confirmado,
        'radius_m': 30,
      };
  static Fila ajustado({bool encendidas = true, bool porPuesto = true, String? metodo = 'qr'}) => {'site_id': 's1', 'enabled': encendidas, 'by_zone': porPuesto, 'method': metodo};

  /// Lo que contesta `site_marks_view`.
  static Fila marcas(List<Fila> marcas, {bool puede = true, String marca = 'e1', bool sinCamaras = false}) =>
      {'puede': puede, 'marca': marca, 'sin_camaras': sinCamaras, 'marcas': marcas};
  static Fila marca(String id, String tipo, String nombre, double lat, double lng, {num rumbo = 0, num? alcance, bool activa = true}) => {
        'id': id,
        'kind': tipo,
        'name': nombre,
        'lat': lat,
        'lng': lng,
        'heading': rumbo,
        'range_m': alcance ?? (tipo == 'camara' ? 25 : null),
        'active': activa,
      };

  /// Lo que contesta `guard_place`. [estado]: apagado, fuera_de_turno, cubre, sin_version, sin_aviso, sin_lecturas u ok.
  static Fila sinUbicacion(String estado, {String? frase}) => {'estado': estado, if (frase != null) 'frase': frase};
  static Fila ubicacion(DateTime hora,
          {DateTime? llego, bool falsa = false, bool ubico = true, Fila? lugar, String lado = 'dentro', List<Fila> antes = const [], num? rumbo, String? hacia, String internet = 'con', int? barras, String? compania, List<(DateTime, DateTime)> apagados = const [], String gps = 'sin_datos', String red = 'sin_datos', String frase = 'Está dentro del sitio, contando el margen de error.'}) =>
      {
        'estado': 'ok',
        'ultima': {'a': _iso(hora), 'llego': _iso(llego ?? hora), 'tarde': llego != null, 'falsa': falsa, 'ubico': ubico},
        'lugar': lugar == null ? null : {...lugar, 'lado': lado},
        'antes': antes,
        'rumbo': rumbo,
        'hacia': hacia,
        'internet': {'estado': internet, 'barras': barras, 'compania': compania},
        'apagados': [for (final (de, a) in apagados) {'de': _iso(de), 'a': _iso(a)}],
        'zona': {'gps': gps, 'internet': red},
        'frase': frase,
      };
  static Fila paso(DateTime hora, double lat, double lng, {num margen = 15, bool floja = false, bool hueco = false}) =>
      {'a': _iso(hora), 'lat': lat, 'lng': lng, 'margen': margen, 'floja': floja, 'hueco': hueco};

  /// Un tramo de lo que contesta `round_path`.
  static Fila tramo(String guarda, String? nombre, DateTime desde, List<Fila> pasos) => {'guarda': guarda, 'nombre': nombre, 'desde': _iso(desde), 'puntos': pasos};

  /// Lo que contesta `site_outline_view`.
  static Fila contorno({List<(double, double)> esquinas = const [], bool activo = true, bool puede = true, String marca = 'c1'}) => {
        'puede': puede,
        'marca': marca,
        'activo': activo && esquinas.isNotEmpty,
        'esquinas': [for (final (lat, lng) in esquinas) [lat, lng]],
      };

  static Fila lectura(String guarda, String punto, DateTime hora, double? lat, double? lng) =>
      {'guard_id': guarda, 'name': punto, 'scanned_at': _iso(hora), 'lat': lat, 'lng': lng};

  /// [estado]: pending, done o missed. [puesto] nulo: es de todo el sitio.
  static Fila ronda(String id, String? guarda, DateTime empieza,
          {String? puesto, String estado = 'pending', int minutos = 30, bool enEspera = false, int? total, bool? alerta, List<Fila> puntos = const []}) =>
      {
        'id': id,
        'post_id': puesto == null ? null : 'puesto-$puesto',
        'post': puesto,
        'guard_id': guarda,
        'due_at': _iso(empieza),
        'expires_at': _iso(empieza.add(Duration(minutes: minutos))),
        'status': estado,
        'held': enEspera,
        'total': total ?? puntos.length,
        'alert_open': alerta,
        'points': puntos,
      };

  /// Con [hora], leído. Con [porque] (lejos, ubicacion_falsa, hora_vieja, otro_puesto), tiene una lectura que no contó.
  static Fila deRonda(String nombre, {DateTime? hora, String? por, bool tarde = false, bool lejos = false, bool movido = false, String? porque, double? lat = 14.6, double? lng = -90.5}) => {
        'id': 'p-$nombre',
        'name': nombre,
        'lat': lat,
        'lng': lng,
        'at': hora == null ? null : _iso(hora),
        'by': hora == null ? null : por,
        'method': hora == null ? null : 'qr',
        'late': tarde,
        'far': lejos,
        'moved': movido,
        'attempt': porque == null ? null : {'at': _iso(DateTime.now()), 'by': por, 'why': porque},
      };
}
