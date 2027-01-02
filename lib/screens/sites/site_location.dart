import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, toast;
import 'share_location.dart';

/// Enlace `geo:` del punto: el teléfono pregunta con qué abrirlo (Maps, Waze o la que tenga la persona).
Uri geoLink(double lat, double lng) => Uri.parse('geo:$lat,$lng?q=$lat,$lng');

/// Respaldo donde no hay enlace `geo:` (computadora, iPhone): Google Maps en el navegador, con la ruta hacia allá.
Uri webMapLink(double lat, double lng) => Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng');

/// Abre el punto en la app de mapas que elija la persona. Única manera de abrir una ubicación en toda la app.
Future<void> openLocation(BuildContext context, double lat, double lng) async {
  for (final uri in [if (defaultTargetPlatform == TargetPlatform.android) geoLink(lat, lng), webMapLink(lat, lng)]) {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } on PlatformException {
      // Este teléfono no tiene con qué abrir ese enlace: sigue con el próximo y, si ninguno abre, se avisa abajo.
    }
  }
  if (context.mounted) toast(context, 'No se pudo abrir el mapa en este teléfono.');
}

/// El único botón de ubicación: "Ubicación". Maps o Waze lo elige la persona al tocarlo.
class LocationButton extends StatelessWidget {
  const LocationButton({super.key, required this.lat, required this.lng, this.big = false, this.onTone});
  final double lat;
  final double lng;
  final bool big; // pantallas de emergencia: botón grande
  final Color? onTone; // en la pantalla del pánico: botón blanco con esta letra
  @override
  Widget build(BuildContext context) {
    final size = Size.fromHeight(big ? 60 : 52);
    final icon = Icon(Icons.location_on_rounded, size: big ? 24 : 20);
    final label = Text('Ubicación', style: TextStyle(fontSize: big ? 17 : 16, fontWeight: FontWeight.w700));
    void open() => openLocation(context, lat, lng);
    if (!big) {
      return OutlinedButton.icon(style: OutlinedButton.styleFrom(minimumSize: size), onPressed: open, icon: icon, label: label);
    }
    return FilledButton.icon(
      style: onTone != null
          ? FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: onTone, minimumSize: size)
          : FilledButton.styleFrom(minimumSize: size),
      onPressed: open,
      icon: icon,
      label: label,
    );
  }
}

/// Tarjeta de ubicación del sitio, compacta y plegable: mini mapa con el perímetro, si los guardas
/// de turno están dentro, y botones para llegar o compartir la ubicación.
class SiteLocationCard extends StatefulWidget {
  const SiteLocationCard({
    super.key,
    required this.lat,
    required this.lng,
    this.address = '',
    this.canEdit = false,
    this.name = '',
    this.radius,
    this.siteId,
    this.onDuty = const [],
    this.testPresence,
    this.showTiles = true,
  });
  final double? lat;
  final double? lng;
  final String address;
  final bool canEdit; // quien puede editar ve el aviso de "sin ubicación" con la instrucción
  final String name; // para el texto de "Compartir ubicación"
  final int? radius; // perímetro en metros (círculo punteado)
  final String? siteId; // con sitio y guardas de turno, dice si están dentro del perímetro
  final List<Map<String, dynamic>> onDuty; // {guard_id, name, post}

  /// Pruebas: presencia ya leída y sin fondo de mapa.
  @visibleForTesting
  final List<Map<String, dynamic>>? testPresence;
  @visibleForTesting
  final bool showTiles;

  @override
  State<SiteLocationCard> createState() => _SiteLocationCardState();
}

class _SiteLocationCardState extends State<SiteLocationCard> {
  bool _open = true;
  final LoadState _state = LoadState();
  Map<String, Map<String, dynamic>> _presence = {}; // guardId -> latido (inside_site, distance_m)

  @override
  void initState() {
    super.initState();
    final t = widget.testPresence;
    if (t != null) {
      _presence = {for (final x in t) '${x['guard_id']}': x};
      _state.ok();
    } else {
      _loadPresence();
    }
  }

  @override
  void didUpdateWidget(SiteLocationCard old) {
    super.didUpdateWidget(old);
    if (widget.testPresence == null && old.onDuty.length != widget.onDuty.length) _loadPresence();
  }

  Future<void> _loadPresence() async {
    final id = widget.siteId;
    if (id == null || widget.onDuty.isEmpty) return;
    try {
      final r = await supabase.rpc('site_guard_presence', params: {'p_site': id});
      if (!mounted) return;
      setState(() {
        _presence = {for (final x in (r as List)) '${(x as Map)['guard_id']}': Map<String, dynamic>.from(x)};
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  /// Qué guardas de turno están dentro del perímetro según su último latido. Solo se dice si se pudo preguntar ahora:
  /// "está dentro" y "sin latido" con un dato viejo serían los dos falsos.
  (int, List<String>) get _inside {
    var inside = 0;
    final lines = <String>[];
    for (final g in widget.onDuty) {
      final p = _presence['${g['guard_id']}'];
      final name = ((g['name'] as String?) ?? 'Guarda').split(' ').first;
      if (p == null) {
        lines.add('$name: sin latido reciente');
      } else if (p['inside_site'] == true) {
        inside++;
      } else if (p['inside_site'] == false) {
        final m = (p['distance_m'] as num?)?.round();
        lines.add('$name está fuera del perímetro${m == null ? '' : ' (a $m m)'}');
      }
    }
    return (inside, lines);
  }

  @override
  Widget build(BuildContext context) {
    final la = widget.lat, ln = widget.lng;
    if (la == null || ln == null) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.location_off_rounded, color: AppColors.danger),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                  widget.canEdit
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
    final duty = widget.onDuty.length;
    final (inside, lines) = _inside;
    final summary = duty == 0 ? null : (!_state.good || _presence.isEmpty ? '$duty de turno' : '$inside de $duty dentro');
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        padding: EdgeInsets.zero,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
              child: Row(children: [
                const Icon(Icons.place_rounded, color: AppColors.navy),
                const SizedBox(width: 8),
                const Expanded(
                    child: Text('Mapa del sitio', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
                Flexible(
                  child: Text(
                    _open ? 'Ocultar' : (summary == null ? 'Mostrar' : 'Mostrar · $summary'),
                    textAlign: TextAlign.end,
                    style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
                Icon(_open ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: AppColors.muted),
              ]),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (widget.address.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(widget.address, style: const TextStyle(color: AppColors.muted, fontSize: 14)),
                  ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    height: 170,
                    child: FlutterMap(
                      options: MapOptions(
                        initialCenter: point,
                        initialZoom: 16,
                        interactionOptions: const InteractionOptions(flags: InteractiveFlag.none),
                        onTap: (_, __) => openLocation(context, la, ln),
                      ),
                      children: [
                        if (widget.showTiles)
                          TileLayer(
                              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                              userAgentPackageName: 'app.saasdag'),
                        if (widget.radius != null)
                          CircleLayer(circles: [
                            CircleMarker(
                              point: point,
                              radius: widget.radius!.toDouble(),
                              useRadiusInMeter: true,
                              color: AppColors.navy.withValues(alpha: 0.10),
                              borderColor: AppColors.navy,
                              borderStrokeWidth: 2,
                            ),
                          ]),
                        MarkerLayer(markers: [
                          Marker(
                              point: point,
                              width: 40,
                              height: 40,
                              alignment: Alignment.topCenter,
                              child: const Icon(Icons.location_on, size: 40, color: AppColors.danger)),
                        ]),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (widget.radius != null)
                  Text('Círculo: perímetro de ${widget.radius} m del sitio.',
                      style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                if (duty > 0 && _state.failed)
                  StaleStrip.card(since: _state.at, what: 'quién está dentro del sitio', onRetry: _loadPresence),
                if (duty > 0 && _state.good && _presence.isNotEmpty)
                  Text(
                    inside == duty
                        ? (duty == 1 ? 'El guarda de turno está dentro.' : 'Los $duty guardas de turno están dentro.')
                        : '$inside de $duty guardas de turno dentro.',
                    style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        color: inside == duty ? AppColors.ink : AppColors.warn),
                  ),
                if (_state.good)
                  for (final l in lines)
                  Text(l, style: const TextStyle(fontSize: 13, color: AppColors.warn, fontWeight: FontWeight.w600)),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: coords));
                      if (context.mounted) toast(context, 'Coordenadas copiadas');
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(coords),
                  ),
                ),
                LocationButton(lat: la, lng: ln),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: () =>
                      shareLocation(context, name: widget.name.isEmpty ? 'Sitio' : widget.name, lat: la, lng: ln),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Compartir ubicación'),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Botón "Ubicación" con el punto del sitio (para alertas donde no hay ubicación del guarda).
class SiteLocationButton extends StatefulWidget {
  const SiteLocationButton({super.key, required this.siteId});
  final String siteId;
  @override
  State<SiteLocationButton> createState() => _SiteLocationButtonState();
}

class _SiteLocationButtonState extends State<SiteLocationButton> {
  double? _lat, _lng;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.from('sites').select('lat, lng').eq('id', widget.siteId).maybeSingle();
      if (!mounted) return;
      setState(() {
        _lat = (r?['lat'] as num?)?.toDouble();
        _lng = (r?['lng'] as num?)?.toDouble();
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final la = _lat, ln = _lng;
    if (_state.failed) return StaleStrip.card(since: _state.at, what: 'ubicación del sitio', onRetry: _load);
    if (la == null || ln == null) return const SizedBox.shrink();
    return LocationButton(lat: la, lng: ln);
  }
}
