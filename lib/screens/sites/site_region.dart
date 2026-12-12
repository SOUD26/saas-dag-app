import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../../supabase.dart';

/// Departamento (GT), provincia (CR) o estado de un punto, según OpenStreetMap (Nominatim).
/// Se consulta UNA vez, al guardar la ubicación del sitio (nunca al abrir listas): así se respeta
/// la política de uso de Nominatim. Solo viaja la coordenada, sin nombre del sitio ni de la empresa.
/// Devuelve null si no hubo respuesta (sin señal, servicio caído) y '' si el punto no tiene provincia.
Future<String?> lookupRegion(double lat, double lng) async {
  final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
    'format': 'jsonv2',
    'lat': lat.toStringAsFixed(6),
    'lon': lng.toStringAsFixed(6),
    'zoom': '8',
    'accept-language': 'es',
  });
  try {
    final r = await http
        .get(uri, headers: kIsWeb ? const {} : const {'User-Agent': 'SaasDag/1.0 (sitios)'})
        .timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) return null;
    final a = (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['address'] as Map?;
    if (a == null) return '';
    return cleanRegion((a['state'] ?? a['province'] ?? a['region'] ?? a['county'] ?? '') as String);
  } catch (_) {
    return null;
  }
}

/// "Departamento de Guatemala" -> "Guatemala"; "Provincia de Alajuela" -> "Alajuela".
String cleanRegion(String s) =>
    s.trim().replaceFirst(RegExp(r'^(Departamento|Provincia|Estado) de(l)? ', caseSensitive: false), '').trim();

/// Guarda la provincia del sitio (función con permisos en la base).
Future<void> saveSiteRegion(String siteId, String region) =>
    supabase.rpc('set_site_region', params: {'p_site': siteId, 'p_region': region});

/// Guarda "Mi orden" de los sitios de la empresa (solo administrador).
Future<void> saveSitesOrder(String companyId, List<String> siteIds) =>
    supabase.rpc('set_sites_order', params: {'p_company': companyId, 'p_sites': siteIds});
