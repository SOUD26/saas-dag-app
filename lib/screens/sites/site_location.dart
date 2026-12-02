import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, toast;

/// Abre el punto en Google Maps (como ruta hacia allá si el teléfono lo permite).
Future<void> openInGoogleMaps(BuildContext context, double lat, double lng) =>
    _open(context, Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng'), 'Google Maps');

/// Abre el punto en Waze, listo para navegar.
Future<void> openInWaze(BuildContext context, double lat, double lng) =>
    _open(context, Uri.parse('https://waze.com/ul?ll=$lat,$lng&navigate=yes'), 'Waze');

Future<void> _open(BuildContext context, Uri uri, String app) async {
  var ok = false;
  try {
    ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!ok && context.mounted) toast(context, 'No se pudo abrir $app en este teléfono.');
}

/// Botones "Google Maps" y "Waze" para un punto. Si no hay coordenadas, no muestra nada.
class MapButtons extends StatelessWidget {
  const MapButtons({super.key, required this.lat, required this.lng, this.big = false, this.light = false});
  final double lat;
  final double lng;
  final bool big; // pantallas de emergencia: botones grandes
  final bool light; // sobre fondo rojo
  @override
  Widget build(BuildContext context) {
    final h = big ? 60.0 : 46.0;
    Widget b(String label, IconData icon, VoidCallback f) {
      final style = light
          ? FilledButton.styleFrom(
              backgroundColor: Colors.white, foregroundColor: const Color(0xFFB3261E), minimumSize: Size(0, h))
          : FilledButton.styleFrom(minimumSize: Size(0, h));
      return Expanded(
        child: FilledButton.icon(
          style: style,
          onPressed: f,
          icon: Icon(icon, size: big ? 24 : 19),
          label: Text(label, style: TextStyle(fontSize: big ? 17 : 14, fontWeight: FontWeight.w800)),
        ),
      );
    }

    return Row(children: [
      b('Google Maps', Icons.map_rounded, () => openInGoogleMaps(context, lat, lng)),
      const SizedBox(width: 8),
      b('Waze', Icons.navigation_rounded, () => openInWaze(context, lat, lng)),
    ]);
  }
}

/// Tarjeta de ubicación del sitio: mini mapa, coordenadas y botones para salir rápido.
class SiteLocationCard extends StatelessWidget {
  const SiteLocationCard({super.key, required this.lat, required this.lng, this.address = '', this.canEdit = false});
  final double? lat;
  final double? lng;
  final String address;
  final bool canEdit; // quien puede editar ve el aviso de "sin ubicación" con la instrucción

  @override
  Widget build(BuildContext context) {
    final la = lat, ln = lng;
    if (la == null || ln == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.location_off_rounded, color: AppColors.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                  canEdit
                      ? 'Este sitio no tiene ubicación. Agréguela en Editar con "Usar mi ubicación" o marcándola en el mapa.'
                      : 'Este sitio no tiene ubicación registrada. Avise al administrador.',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      );
    }
    final point = LatLng(la, ln);
    final coords = '${la.toStringAsFixed(5)}, ${ln.toStringAsFixed(5)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.place_rounded, color: AppColors.navy),
            const SizedBox(width: 8),
            const Expanded(child: Text('Ubicación del sitio', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
            TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: coords));
                if (context.mounted) toast(context, 'Coordenadas copiadas');
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(coords),
            ),
          ]),
          if (address.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(address, style: const TextStyle(color: AppColors.muted, fontSize: 14)),
            ),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 150,
              child: FlutterMap(
                options: MapOptions(
                  initialCenter: point,
                  initialZoom: 16,
                  interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
                  onTap: (_, __) => openInGoogleMaps(context, la, ln),
                ),
                children: [
                  TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'app.saasdag'),
                  MarkerLayer(markers: [
                    Marker(
                        point: point,
                        width: 44,
                        height: 44,
                        alignment: Alignment.topCenter,
                        child: const Icon(Icons.location_on, size: 44, color: AppColors.danger)),
                  ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          MapButtons(lat: la, lng: ln),
        ]),
      ),
    );
  }
}

/// Lee las coordenadas del sitio y muestra los botones de mapa (para alertas y emergencias).
class SiteMapButtons extends StatefulWidget {
  const SiteMapButtons({super.key, required this.siteId, this.big = false, this.light = false});
  final String siteId;
  final bool big;
  final bool light;
  @override
  State<SiteMapButtons> createState() => _SiteMapButtonsState();
}

class _SiteMapButtonsState extends State<SiteMapButtons> {
  double? _lat, _lng;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.from('sites').select('lat, lng').eq('id', widget.siteId).maybeSingle();
      if (!mounted || r == null) return;
      setState(() {
        _lat = (r['lat'] as num?)?.toDouble();
        _lng = (r['lng'] as num?)?.toDouble();
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final la = _lat, ln = _lng;
    if (la == null || ln == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: MapButtons(lat: la, lng: ln, big: widget.big, light: widget.light),
    );
  }
}
