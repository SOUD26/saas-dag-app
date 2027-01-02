import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill, smallOutline;
import '../supervisor/site_board.dart' show SiteLevel, SiteLevels;
import 'share_location.dart';
import 'site_location.dart' show openLocation;

/// Lo que muestra la tarjeta de un sitio en la lista y en el mapa (ya calculado, sin consultas).
class SiteCardInfo {
  const SiteCardInfo({
    required this.id,
    required this.name,
    required this.level,
    required this.reason,
    this.client = '',
    this.region = '',
    this.supervisor = '',
    this.supervisorKnown = true,
    this.confirmed = true,
    this.manned,
    this.posts,
    this.alerts = 0,
    this.photos,
    this.problems = const [],
    this.lat,
    this.lng,
    this.listOrder,
  });

  final String id;
  final String name;
  final SiteLevel level;

  /// El porqué del color, con palabras (p. ej. "1 alerta roja · Sin guarda").
  final String reason;
  final String client;
  final String region; // departamento o provincia ('' si no se sabe)
  final String supervisor; // '' = sin supervisor
  final bool supervisorKnown; // falso = no está al día quién supervisa
  final bool confirmed; // falso = algo no cargó: un cero no se escribe como cero
  final int? manned; // puestos con guarda, según la base (null = no se pudo leer)
  final int? posts;
  final int alerts; // alertas por atender (las mismas de la pestaña Alertas)
  final int? photos; // fotos pedidas que el guarda aún no manda (null = módulo apagado)
  final List<String> problems; // "Sin guardas asignados", "Sin verificación hoy"...
  final double? lat;
  final double? lng;
  final int? listOrder;

  bool get hasCoords => lat != null && lng != null;

  /// Arriba siempre ("Requieren atención"): rojo, naranja (p. ej. un puesto sin guarda) o con alertas por atender.
  bool get urgent => level == SiteLevel.red || level == SiteLevel.orange || alerts > 0;

  String get stateWord => SiteLevels.word(level);

  String get mannedText => manned == null ? '—' : (posts == null || posts == 0 ? '$manned' : '$manned de $posts');
}

/// Cómo se ordena lo que no tiene alertas.
enum SitesSort { mine, supervisor, region }

/// Grupos de la lista: "Con alertas" primero (lo más grave arriba) y luego el resto según [sort].
List<(String, List<SiteCardInfo>)> groupSites(List<SiteCardInfo> all, SitesSort sort) {
  int rank(SiteLevel l) =>
      switch (l) { SiteLevel.red => 3, SiteLevel.orange => 2, SiteLevel.yellow => 1, _ => 0 };
  final urgent = all.where((s) => s.urgent).toList()
    ..sort((a, b) {
      final r = rank(b.level).compareTo(rank(a.level));
      if (r != 0) return r;
      final c = b.alerts.compareTo(a.alerts);
      return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
  final rest = sortMine(all.where((s) => !s.urgent).toList());
  final out = <(String, List<SiteCardInfo>)>[
    if (urgent.isNotEmpty) ('Requieren atención', urgent),
  ];
  if (rest.isEmpty) return out;
  if (sort == SitesSort.mine) {
    out.add((urgent.isEmpty ? 'Sitios · en su orden' : 'Demás sitios · en su orden', rest));
    return out;
  }
  final empty = sort != SitesSort.supervisor
      ? 'Sin departamento o provincia'
      : (rest.every((s) => s.supervisorKnown) ? 'Sin supervisor' : 'Supervisor: $kNoData');
  String key(SiteCardInfo s) => (sort == SitesSort.supervisor ? s.supervisor : s.region).trim();
  final names = {for (final s in rest) key(s)}.toList()
    ..sort((a, b) {
      if (a.isEmpty != b.isEmpty) return a.isEmpty ? 1 : -1; // "Sin…" al final
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
  for (final n in names) {
    final title = n.isEmpty ? empty : (sort == SitesSort.supervisor ? 'Supervisor: $n' : n);
    out.add((title, rest.where((s) => key(s) == n).toList()));
  }
  return out;
}

/// "Mi orden": primero los que el administrador ordenó, luego el resto por nombre.
List<SiteCardInfo> sortMine(List<SiteCardInfo> l) => l
  ..sort((a, b) {
    final x = a.listOrder, y = b.listOrder;
    if (x != null && y != null && x != y) return x.compareTo(y);
    if ((x == null) != (y == null)) return x == null ? 1 : -1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

bool matchesQuery(SiteCardInfo s, String q) {
  final t = q.trim().toLowerCase();
  if (t.isEmpty) return true;
  return '${s.name} ${s.client} ${s.supervisor} ${s.region}'.toLowerCase().contains(t);
}

/// Color de la franja, del punto en el mapa y de la etiqueta de estado.
Color levelColor(SiteLevel l) => SiteLevels.colors(l).$1;

// ───────────────────────── Tarjeta ─────────────────────────

class SiteCard extends StatelessWidget {
  const SiteCard({super.key, required this.s, required this.onOpen, this.onUp, this.onDown});
  final SiteCardInfo s;
  final VoidCallback onOpen;

  /// Flechas de "Mi orden" (solo mientras se cambia el orden; null = sin flecha).
  final VoidCallback? onUp;
  final VoidCallback? onDown;

  @override
  Widget build(BuildContext context) {
    final (dot, tint, _) = SiteLevels.colors(s.level);
    final reorder = onUp != null || onDown != null;
    // Un poco de aire a la derecha: en teléfono "puestos con guarda" quedaba pegado a "alertas".
    Widget stat(String value, String label, {Color? color}) => Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value, style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: color ?? AppColors.ink)),
              Text(label, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            ]),
          ),
        );
    return Panel(
      padding: EdgeInsets.zero,
      breathing: s.level == SiteLevel.red,
      onTap: onOpen,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: 5, color: dot),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16, height: 1.25)),
                  if (s.region.isNotEmpty || s.client.isNotEmpty)
                    Text(
                      [if (s.region.isNotEmpty) s.region, if (s.client.isNotEmpty) s.client].join(' · '),
                      style: const TextStyle(fontSize: 12.5, color: AppColors.muted),
                    ),
                ]),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(12)),
                child: Text(s.stateWord, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ]),
            if (s.reason.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(s.reason, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 12),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              stat(s.mannedText, 'puestos con guarda'),
              stat(countText(s.alerts, good: s.confirmed), s.alerts == 1 ? 'alerta' : 'alertas', color: s.alerts > 0 ? AppColors.danger : null),
              if (s.photos != null) stat(countText(s.photos!, good: s.confirmed), s.photos == 1 ? 'foto pendiente' : 'fotos pendientes'),
            ]),
            if (s.problems.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 6, runSpacing: 6, children: [for (final p in s.problems) Pill(p, AppColors.warn)]),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1, color: AppColors.line),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(text: 'Supervisor: '),
                    TextSpan(
                        text: s.supervisor.isNotEmpty ? s.supervisor : (s.supervisorKnown ? 'sin asignar' : kNoData),
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: s.supervisorKnown && s.supervisor.isEmpty ? AppColors.warn : AppColors.ink)),
                  ]),
                  style: const TextStyle(fontSize: 13, color: AppColors.muted),
                ),
              ),
              if (reorder) ...[
                IconButton(
                  tooltip: 'Subir',
                  onPressed: onUp,
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
                IconButton(
                  tooltip: 'Bajar',
                  onPressed: onDown,
                  icon: const Icon(Icons.arrow_downward_rounded),
                ),
              ] else
                const Text('Abrir →', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
            ]),
          ]),
        ),
      ]),
    );
  }
}

/// Una opción del menú "Más" de la lista de Sitios.
class SitesMenuItem {
  const SitesMenuItem(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// Buscador, botón Mapa y menú "Más" (tres puntos) en una sola fila.
class SitesSearchBar extends StatelessWidget {
  const SitesSearchBar({super.key, required this.onQuery, required this.onMap, this.menu = const [], this.onNew});
  final ValueChanged<String> onQuery;
  final VoidCallback onMap;
  final List<SitesMenuItem> menu;
  final VoidCallback? onNew; // "Nuevo sitio": botón redondo pequeño, siempre a la vista

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => _row(c.maxWidth < 480));

  // En teléfono "Mapa" queda solo con su ícono para que el buscador no se quede sin espacio.
  Widget _row(bool narrow) {
    return Row(children: [
      Expanded(
        child: TextField(
          onChanged: onQuery,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search_rounded),
            hintText: 'Buscar',
            isDense: true,
          ),
        ),
      ),
      const SizedBox(width: 8),
      if (narrow)
        IconButton.outlined(tooltip: 'Mapa', onPressed: onMap, icon: const Icon(Icons.map_outlined))
      else
        OutlinedButton.icon(
          style: smallOutline(),
          onPressed: onMap,
          icon: const Icon(Icons.map_outlined),
          label: const Text('Mapa'),
        ),
      if (onNew != null) ...[
        const SizedBox(width: 6),
        IconButton.filled(
          tooltip: 'Nuevo sitio',
          onPressed: onNew,
          icon: const Icon(Icons.add_rounded),
        ),
      ],
      if (menu.isNotEmpty)
        PopupMenuButton<int>(
          tooltip: 'Más opciones',
          icon: const Icon(Icons.more_vert_rounded),
          onSelected: (i) => menu[i].onTap(),
          itemBuilder: (_) => [
            for (var i = 0; i < menu.length; i++)
              PopupMenuItem<int>(
                value: i,
                child: Row(children: [
                  Icon(menu[i].icon, size: 20),
                  const SizedBox(width: 12),
                  Flexible(child: Text(menu[i].label)),
                ]),
              ),
          ],
        ),
    ]);
  }
}

/// "Ordenar por:" con una lista desplegable (Isaac, 2026-12-12). Las flechas para cambiar el orden
/// solo aparecen con "Mi orden" y si quien mira puede ordenar (administrador).
class SitesSortBar extends StatelessWidget {
  const SitesSortBar({
    super.key,
    required this.sort,
    required this.onSort,
    this.canReorder = false,
    this.reordering = false,
    this.onReorder,
  });
  final SitesSort sort;
  final ValueChanged<SitesSort> onSort;
  final bool canReorder;
  final bool reordering;
  final VoidCallback? onReorder;

  static const _labels = {
    SitesSort.mine: 'Mi orden',
    SitesSort.supervisor: 'Supervisor',
    SitesSort.region: 'Provincia',
  };

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Text('Ordenar por:', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
      const SizedBox(width: 10),
      Flexible(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<SitesSort>(
            value: sort,
            isDense: true,
            borderRadius: BorderRadius.circular(12),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: AppColors.ink),
            items: [
              for (final e in _labels.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) {
              if (v != null) onSort(v);
            },
          ),
        ),
      ),
      if (canReorder && sort == SitesSort.mine) ...[
        const SizedBox(width: 4),
        reordering
            ? TextButton.icon(
                onPressed: onReorder,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Listo'),
              )
            : IconButton(
                tooltip: 'Cambiar orden',
                onPressed: onReorder,
                icon: const Icon(Icons.swap_vert_rounded),
              ),
      ],
    ]);
  }
}

/// Tarjetas en columnas según el ancho: 1 en teléfono, 2 en tableta, 3 en computadora.
class SiteCardGrid extends StatelessWidget {
  const SiteCardGrid({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 960 ? 3 : (c.maxWidth >= 620 ? 2 : 1);
      const gap = 14.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final x in children) SizedBox(width: w, child: x)],
      );
    });
  }
}

/// Título de grupo: punto, nombre y cuántos.
class SiteGroupHead extends StatelessWidget {
  const SiteGroupHead(this.title, this.count, {super.key, this.urgent = false});
  final String title;
  final int count;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 10),
      child: Row(children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: urgent ? AppColors.danger : AppColors.muted, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text('$title  ·  $count', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        ),
      ]),
    );
  }
}

// ───────────────────────── Mapa de sitios ─────────────────────────

Future<void> openSitesMap(BuildContext context,
    {required List<SiteCardInfo> sites, required void Function(String id) onOpen}) {
  final good = LoadScope.of(context); // otra pantalla: se lleva consigo si la lista es buena
  return Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => LoadScope(good: good, child: SitesMapPage(sites: sites, onOpen: onOpen)),
  ));
}

class SitesMapPage extends StatefulWidget {
  const SitesMapPage({super.key, required this.sites, required this.onOpen, this.showTiles = true});
  final List<SiteCardInfo> sites;
  final void Function(String id) onOpen;

  /// Pruebas: sin fondo de mapa (no hay internet en las pruebas).
  @visibleForTesting
  final bool showTiles;

  @override
  State<SitesMapPage> createState() => _SitesMapPageState();
}

class _SitesMapPageState extends State<SitesMapPage> {
  late final List<SiteCardInfo> _withMap = widget.sites.where((s) => s.hasCoords).toList();
  String? _sel;

  @override
  void initState() {
    super.initState();
    // Empieza en el más grave (o el primero).
    final l = [..._withMap]..sort((a, b) => b.level.index.compareTo(a.level.index));
    _sel = l.isEmpty ? null : l.first.id;
  }

  SiteCardInfo? get _current {
    for (final s in _withMap) {
      if (s.id == _sel) return s;
    }
    return null;
  }

  MapOptions _options() {
    final pts = [for (final s in _withMap) LatLng(s.lat!, s.lng!)];
    if (pts.length == 1) return MapOptions(initialCenter: pts.first, initialZoom: 15);
    return MapOptions(
      initialCameraFit:
          CameraFit.coordinates(coordinates: pts, padding: const EdgeInsets.fromLTRB(70, 90, 70, 50), maxZoom: 16),
    );
  }

  Widget _map() {
    return FlutterMap(
      options: _options(),
      children: [
        if (widget.showTiles)
          TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'app.saasdag'),
        MarkerLayer(markers: [
          for (final s in _withMap)
            Marker(
              point: LatLng(s.lat!, s.lng!),
              width: 150,
              height: 58,
              alignment: Alignment.topCenter,
              child: _Pin(s: s, selected: s.id == _sel, onTap: () => setState(() => _sel = s.id)),
            ),
        ]),
        if (widget.showTiles) const RichAttributionWidget(attributions: [TextSourceAttribution('OpenStreetMap')]),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final missing = widget.sites.length - _withMap.length;
    return Scaffold(
      appBar: AppBar(title: const Text('Mapa de sitios')),
      body: _withMap.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: NoneText('Ningún sitio tiene ubicación todavía. Márquela en Editar sitio.', textAlign: TextAlign.center),
              ),
            )
          : LayoutBuilder(builder: (context, c) {
              final cur = _current;
              final summary =
                  cur == null ? null : SiteMapSummary(s: cur, onOpen: () => widget.onOpen(cur.id), missing: missing);
              if (c.maxWidth >= 900) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(16), child: _map())),
                    const SizedBox(width: 16),
                    SizedBox(width: 340, child: SingleChildScrollView(child: summary ?? const SizedBox.shrink())),
                  ]),
                );
              }
              return Column(children: [
                Expanded(child: _map()),
                if (summary != null)
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: c.maxHeight * 0.55),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                      child: summary,
                    ),
                  ),
              ]);
            }),
    );
  }
}

/// Nombre corto para la etiqueta del pin (el nombre completo sale en el resumen).
String pinLabel(String name) {
  final n = name.trim();
  return n.length <= 14 ? n : '${n.substring(0, 13).trimRight()}…';
}

class _Pin extends StatelessWidget {
  const _Pin({required this.s, required this.selected, required this.onTap});
  final SiteCardInfo s;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = levelColor(s.level);
    return Semantics(
      button: true,
      label: '${s.name}, ${s.stateWord}',
      child: GestureDetector(
        onTap: onTap,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            constraints: const BoxConstraints(maxWidth: 150),
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: selected ? AppColors.ink : Colors.white,
              border: Border.all(color: c, width: 2),
              borderRadius: BorderRadius.circular(12),
              boxShadow: const [BoxShadow(color: Color(0x3314161A), blurRadius: 8, offset: Offset(0, 2))],
            ),
            child: Text(pinLabel(s.name),
                softWrap: false,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w800, color: selected ? Colors.white : AppColors.ink)),
          ),
          const SizedBox(height: 3),
          Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: c,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: const [BoxShadow(color: Color(0x4D14161A), blurRadius: 6, offset: Offset(0, 2))],
            ),
          ),
        ]),
      ),
    );
  }
}

/// Resumen del sitio tocado en el mapa: estado y tres acciones.
class SiteMapSummary extends StatelessWidget {
  const SiteMapSummary({super.key, required this.s, required this.onOpen, this.missing = 0});
  final SiteCardInfo s;
  final VoidCallback onOpen;
  final int missing; // sitios sin ubicación (solo salen en la lista)

  @override
  Widget build(BuildContext context) {
    final (_, tint, _) = SiteLevels.colors(s.level);
    Widget line(String k, String v) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '$k: '),
              TextSpan(text: v, style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.ink)),
            ]),
            style: const TextStyle(fontSize: 14, color: AppColors.muted),
          ),
        );
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(s.name, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, height: 1.25)),
        if (s.region.isNotEmpty || s.client.isNotEmpty)
          Text([if (s.region.isNotEmpty) s.region, if (s.client.isNotEmpty) s.client].join(' · '),
              style: const TextStyle(fontSize: 13, color: AppColors.muted)),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(12)),
            child: Text(s.stateWord, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
          ),
        ),
        if (s.reason.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(s.reason, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 4),
        line('Puestos con guarda', s.mannedText),
        line('Alertas abiertas', countText(s.alerts, good: s.confirmed)),
        line('Supervisor', s.supervisor.isNotEmpty ? s.supervisor : (s.supervisorKnown ? 'sin asignar' : kNoData)),
        const SizedBox(height: 14),
        FilledButton(onPressed: onOpen, child: const Text('Abrir sitio')),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: smallOutline(),
          onPressed: () => openLocation(context, s.lat!, s.lng!),
          icon: const Icon(Icons.location_on_rounded),
          label: const Text('Ubicación'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          style: smallOutline(),
          onPressed: () => shareLocation(context, name: s.name, lat: s.lat!, lng: s.lng!),
          icon: const Icon(Icons.share_rounded),
          label: const Text('Compartir ubicación'),
        ),
        const SizedBox(height: 10),
        Text(
          'El color del punto es el estado del sitio. Toque otro punto para ver su resumen.'
          '${missing > 0 ? ' $missing sitio${missing == 1 ? '' : 's'} sin ubicación solo sale${missing == 1 ? '' : 'n'} en la lista.' : ''}',
          style: const TextStyle(fontSize: 12, color: AppColors.muted),
        ),
      ]),
    );
  }
}
