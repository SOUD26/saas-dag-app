import 'dart:math' as math;

import '../models/profile.dart' show AppRole;
import 'vista_datos.dart';
import 'vista_modelo.dart' show Lugar;

// Dónde cae una coordenada en la maqueta de un sitio, y qué sale en ella (docs/disenos/vista-entradas-y-camaras.md, "Función dueña de la regla").
// La escena dibuja lo que esto da, y las fichas dicen lo que no.

/// Metros del centro a la orilla de la base. El círculo del sitio la ocupa casi toda; uno muy chico no se agranda de más.
double alcance(SitioVista s) => s.radio.clamp(40, 1500) / .88;

/// Dónde va un punto en la maqueta de su sitio, en metros al este y al sur del centro; nulo si queda fuera de la base o no se
/// sabe dónde está el sitio.
Lugar? enMaqueta(SitioVista s, PuntoVista p) {
  final q = metrosDesde(s, (p.lat, p.lng)), plano = s.modelo?.plano;
  return q != null && (math.max(q.$1.abs(), q.$2.abs()) <= alcance(s) || (plano != null && plano.adentro(plano.dePin(q)))) ? q : null;
}

/// Lo que se edita se ve también algo afuera de la base: ahí es donde se corrige. Más lejos no sale.
Lugar? alEditar(SitioVista s, (double?, double?) p) =>
    switch (metrosDesde(s, p)) { final q? when math.max(q.$1.abs(), q.$2.abs()) <= alcance(s) * 5 => q, _ => null };

/// Las entradas y cámaras que salen en la maqueta, con su lugar. Son las que recibe la escena y las únicas de las que contesta.
Map<MarcaEditada, Lugar> marcasEnMaqueta(SitioVista s, List<MarcaEditada> marcas) => {
      for (final m in marcas)
        if (alEditar(s, m.lugar) case final en?) m: en,
    };

/// Los puestos que no están marcados en el modelo: los que se conocen, por quien está de turno en ellos. Sin nombres: falta alguno y no se sabe
/// cuál. Nulo: están todos.
List<String>? puestosSinLugar(SitioVista s) {
  final marcados = s.modelo?.puestos ?? const <String, Lugar>{};
  final faltan = {for (final g in s.guardas) if (!marcados.containsKey(g.puesto)) g.puesto}.toList();
  return faltan.isEmpty && s.puestos <= marcados.length ? null : faltan;
}

/// Metros al este y al sur del centro del sitio.
Lugar? metrosDesde(SitioVista s, (double?, double?) p) => switch (p) {
      (final lat?, final lng?) when s.enMapa => ((lng - s.lng!) * _porGrado(s), (s.lat! - lat) * _metrosPorGrado),
      _ => null,
    };

/// La cuenta inversa: la coordenada (latitud y longitud) de un lugar de la maqueta, en metros al este y al sur del centro del sitio.
(double, double) enElMundo(SitioVista s, double este, double sur) => (s.lat! - sur / _metrosPorGrado, s.lng! + este / _porGrado(s));

const _metrosPorGrado = 110540.0; // de latitud
double _porGrado(SitioVista s) => 111320 * math.cos(s.lat! * math.pi / 180); // de longitud, a esa altura

/// "660 m" o "1.2 km".
String largoDe(double m) => m < 995 ? '${(m / 10).round() * 10} m' : '${(m / 1000).toStringAsFixed(1)} km';

const kAppDePruebas = 'la app de pruebas (saas-dag-staging.pages.dev)';

/// Por qué un sitio no tiene lugar en la maqueta: no tener ubicación no es lo mismo que no haberla podido leer.
String sinUbicacion({required bool leida}) => leida ? 'Este sitio no tiene ubicación guardada' : 'No se pudo leer la ubicación de este sitio';

/// Qué puede hacer cada quien con la ubicación de un sitio. La cambia quien puede guardar su ficha (`public.save_site`); el supervisor no puede
/// en un sitio ya aprobado, así que a él y a monitoreo se les manda a avisar.
bool corrigeUbicacion(AppRole? rol) => rol == AppRole.companyAdmin || rol == AppRole.superAdmin;
const kAvise = 'Avise a la administración.';
String ponerUbicacion(AppRole? rol) => corrigeUbicacion(rol) ? 'Póngala en $kAppDePruebas, en la ficha del sitio.' : kAvise;

/// Lo que se lee en vez de los botones de poner, al editar un sitio sin lugar. [sinElla]: qué no se puede poner.
String noSePuedePoner(String sinElla, {required bool leida, required AppRole? rol}) =>
    leida ? '${sinUbicacion(leida: true)}, y sin ella $sinElla no tiene coordenada. ${ponerUbicacion(rol)}' : '${sinUbicacion(leida: false)}.';
