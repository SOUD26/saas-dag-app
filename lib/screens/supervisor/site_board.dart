import 'package:flutter/material.dart';

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/time_text.dart';
import '../../widgets/breathing.dart';
import '../../widgets/ring_avatar.dart';
import '../admin/admin_ui.dart' show Panel, Pill, kOk, toast;
import '../sites/site_data.dart' show kOrange;
import 'shift_cover.dart';

/// Tarjeta de estado de un sitio (de `supervisor_overview`): quién está de turno, si llegó a
/// tiempo, próximo turno, alertas, números de emergencia, reportes con foto y visitas dentro.
/// Tocar al guarda abre su detalle (llegada, horas en el puesto, fin de turno, relevo).
/// La usan la pantalla del supervisor y la central de monitoreo.
class SiteBoardTile extends StatefulWidget {
  const SiteBoardTile(
      {super.key,
      required this.site,
      required this.onOpen,
      this.canMarkSeen = false,
      this.canMarkArrival = false,
      this.onChanged});
  final Map<String, dynamic> site;
  final void Function(String siteId) onOpen;

  /// Supervisor y administrador pueden marcar "Visto" la llegada tarde; monitoreo solo la ve.
  final bool canMarkSeen;

  /// Marcar la llegada a mano (supervisor, administrador y monitoreo), con motivo.
  final bool canMarkArrival;
  final Future<void> Function()? onChanged;

  /// Para ordenar: los sitios con problemas primero.
  static int trouble(Map<String, dynamic> s) => _SiteBoardTileState.trouble(s);

  @override
  State<SiteBoardTile> createState() => _SiteBoardTileState();
}

class _SiteBoardTileState extends State<SiteBoardTile> {
  @override
  Widget build(BuildContext context) => _siteTile(widget.site);

  static String _hm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    final t =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final now = DateTime.now();
    if (d.year == now.year && d.month == now.month && d.day == now.day)
      return t;
    return '${d.day}/${d.month} $t';
  }

  /// Algo que el supervisor debe mirar: alertas, sin guarda o sin números de emergencia.
  static int trouble(Map<String, dynamic> s) {
    var n = 0;
    if (((s['pending_red'] as num?) ?? 0) > 0) n += 100;
    if (((s['pending_alerts'] as num?) ?? 0) > 0) n += 10;
    n += 20 * (((s['unanswered'] as num?) ?? 0).toInt().clamp(0, 4));
    if ((s['on_duty'] as List? ?? const []).isEmpty &&
        ((s['posts'] as num?) ?? 0) > 0) n += 5;
    final ps = (s['punctuality'] as Map?)?['status'];
    if (ps == 'missing') n += 50;
    if (ps == 'late') n += 3;
    if (ps == 'covered_way') n += 30;
    if (s['missing_emergency'] != null) n += 1;
    return n;
  }

  static Widget _punctLine(Map p,
          {bool canMark = false,
          bool canArrive = false,
          Future<void> Function()? onChanged}) =>
      PunctualityLine(
          p: p, canMark: canMark, canArrive: canArrive, onChanged: onChanged);

  static String _dayHm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    const days = [
      'lunes',
      'martes',
      'miércoles',
      'jueves',
      'viernes',
      'sábado',
      'domingo'
    ];
    final now = DateTime.now();
    final t =
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    final diff = DateTime(d.year, d.month, d.day)
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;
    if (diff == 0) return 'hoy a las $t';
    if (diff == 1) return 'mañana a las $t';
    if (diff == -1) return 'ayer a las $t';
    return '${days[d.weekday - 1]} ${d.day}/${d.month} a las $t';
  }

  static String _dur(Duration d) {
    if (d.isNegative) return '0 min';
    final h = d.inHours, m = d.inMinutes % 60;
    if (h >= 24) return '${h ~/ 24} d ${h % 24} h';
    return h > 0 ? '$h h $m min' : '$m min';
  }

  /// Detalle del guarda de turno: llegada, horas en el puesto, fin del turno y del bloque, relevo.
  static void _guardSheet(
      BuildContext context, Map<String, dynamic> g, String siteName, String siteId) {
    final duty = (g['duty'] as Map?) ?? const {};
    final shift = duty['shift'] as Map?;
    final relief = duty['relief'] as Map?;
    final since = DateTime.tryParse((g['since'] as String?) ?? '')?.toLocal();
    Widget row(IconData i, String label, String value, {Color? color}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, color: color ?? AppColors.navy, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label,
                        style: const TextStyle(
                            color: AppColors.muted, fontSize: 13)),
                    Text(value,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: color)),
                  ]),
            ),
          ]),
        );
    String? arrival;
    Color? arrivalColor;
    if (shift != null) {
      final diff = (shift['diff_min'] as num?)?.toInt();
      final grace = (shift['grace'] as num?)?.toInt() ?? 0;
      if (shift['started_at'] == null) {
        arrival =
            'No ha iniciado turno en la app (le tocaba ${_dayHm(shift['starts_at'] as String?)})';
        arrivalColor = AppColors.danger;
      } else if (diff! <= 0) {
        arrival = diff == 0 ? 'Llegó puntual' : 'Llegó ${-diff} min antes';
        arrivalColor = kOk;
      } else if (diff <= grace) {
        arrival =
            'Llegó $diff min después (dentro de la tolerancia de $grace min)';
        arrivalColor = kOk;
      } else {
        arrival = 'Llegó $diff min tarde';
        arrivalColor = kOrange;
      }
    }
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text((g['name'] as String?) ?? 'Guarda',
                style:
                    const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            Text('$siteName · ${g['post'] ?? ''}',
                style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 8),
            if (since != null)
              row(Icons.timer_outlined, 'En el puesto desde',
                  '${_dayHm(g['since'] as String?)} · lleva ${_dur(DateTime.now().difference(since))}'),
            if (shift == null && duty['covering'] is Map)
              row(Icons.swap_horiz_rounded, 'Turno',
                  '${(duty['covering'] as Map)['for_name'] == null ? 'Cubriendo el puesto sin guarda' : 'Cubriendo a ${(duty['covering'] as Map)['for_name']}'} desde ${_dayHm((duty['covering'] as Map)['since'] as String?)} · el turno termina ${_dayHm((duty['covering'] as Map)['ends_at'] as String?)}')
            else if (shift == null)
              row(Icons.event_busy_rounded, 'Turno programado',
                  'Sin turno cargado. Cárguelo en Turnos para saber si llegó a tiempo, cuándo termina y quién lo releva.',
                  color: kOrange)
            else ...[
              row(Icons.schedule_rounded, 'Llegada', arrival!,
                  color: arrivalColor),
              row(Icons.event_rounded, 'Turno de hoy',
                  '${_dayHm(shift['starts_at'] as String?)} → ${_dayHm(shift['ends_at'] as String?)}'),
              if (((shift['block_days'] as num?) ?? 1) > 1)
                row(
                    Icons.date_range_rounded,
                    'Termina su semana (${shift['block_days']} turnos seguidos)',
                    _dayHm(shift['block_end'] as String?)),
              if (relief != null)
                row(Icons.swap_horiz_rounded, 'Lo releva',
                    '${relief['name'] ?? 'Guarda'} · ${_dayHm(relief['starts_at'] as String?)}')
              else
                row(Icons.swap_horiz_rounded, 'Lo releva',
                    'Nadie programado todavía en Turnos',
                    color: kOrange),
            ],
            _PhoneRow(siteId: siteId, guardId: g['guard_id'] as String?),
            const SizedBox(height: 12),
            Row(children: [
              if (g['phone'] != null)
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => callNumber(g['phone'] as String),
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Llamar al guarda'),
                  ),
                ),
              if (g['phone'] != null && relief?['phone'] != null)
                const SizedBox(width: 8),
              if (relief?['phone'] != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => callNumber(relief!['phone'] as String),
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Llamar al relevo'),
                  ),
                ),
            ]),
            if (g['phone'] == null)
              const Text('Este guarda no tiene teléfono registrado.',
                  style: TextStyle(color: AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  Widget _siteTile(Map<String, dynamic> s) {
    final duty = [
      for (final x in (s['on_duty'] as List? ?? const []))
        Map<String, dynamic>.from(x as Map)
    ];
    final posts = (s['posts'] as num?)?.toInt() ?? 0;
    final pend = (s['pending_alerts'] as num?)?.toInt() ?? 0;
    final red = (s['pending_red'] as num?)?.toInt() ?? 0;
    final missing = s['missing_emergency'] as String?;
    final inside = (s['inside'] as num?)?.toInt();
    final next = s['next_shift'] as Map?;
    final active = (s['active'] as bool?) ?? true;
    final punct = s['punctuality'] as Map?;
    final photos = s['photo_24h'] as Map?;
    final pDone = (photos?['done'] as num?)?.toInt() ?? 0;
    final pMiss = (photos?['missed'] as num?)?.toInt() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Panel(
        breathing: red > 0, // alerta roja pendiente: la tarjeta respira
        onTap: () => widget.onOpen(s['id'] as String),
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.place_rounded,
                color: red > 0 ? AppColors.danger : AppColors.navy),
            const SizedBox(width: 10),
            Expanded(
              child: Text((s['name'] as String?) ?? 'Sitio',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            if (!active) const Pill('Inactivo', AppColors.muted),
            const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
          ]),
          const SizedBox(height: 6),
          // Quién está de turno ahora, con llamada directa.
          if (posts == 0)
            const Text('Sin puestos configurados.',
                style: TextStyle(color: AppColors.muted))
          else if (duty.isEmpty)
            const Row(children: [
              Icon(Icons.person_off_rounded, color: kOrange, size: 20),
              SizedBox(width: 6),
              Expanded(
                child: Text('Sin guarda de turno registrado',
                    style:
                        TextStyle(color: kOrange, fontWeight: FontWeight.w700)),
              ),
            ])
          else
            for (final g in duty)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () =>
                    _guardSheet(context, g, (s['name'] as String?) ?? 'Sitio', s['id'] as String),
                child: Row(children: [
                  const Icon(Icons.shield_rounded, color: kOk, size: 20),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${g['name'] ?? 'Guarda'}${posts > 1 ? ' · ${g['post'] ?? ''}' : ''} · desde ${_hm(g['since'] as String?)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (g['phone'] != null)
                    IconButton(
                      tooltip: 'Llamar al guarda',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.call_rounded, color: kOk),
                      onPressed: () => callNumber(g['phone'] as String),
                    ),
                  const Icon(Icons.info_outline_rounded,
                      color: AppColors.muted, size: 18),
                ]),
              ),
          if (widget.canMarkSeen)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: const Size(0, 32)),
                onPressed: () async {
                  final ok = await showSiteCoverPicker(context, s['id'] as String);
                  if (ok) await widget.onChanged?.call();
                },
                icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                label: const Text('Cubrir turno'),
              ),
            ),
          if (punct != null)
            _punctLine(punct,
                canMark: widget.canMarkSeen,
                canArrive: widget.canMarkArrival,
                onChanged: widget.onChanged),
          if (next != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                  'Próximo turno: ${next['name'] ?? 'Guarda'} a las ${_hm(next['starts_at'] as String?)}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
          if (pend > 0 ||
              missing != null ||
              (inside ?? 0) > 0 ||
              pDone + pMiss > 0) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              if (pend > 0)
                Pill('$pend alerta${pend == 1 ? '' : 's'} por atender',
                    red > 0 ? AppColors.danger : kOrange),
              if (missing != null) Pill('Falta $missing', AppColors.danger),
              if (pDone + pMiss > 0)
                Pill('Reportes con foto 24 h: $pDone de ${pDone + pMiss}',
                    pMiss > 0 ? kOrange : kOk),
              if ((inside ?? 0) > 0)
                Pill('$inside visita${inside == 1 ? '' : 's'} dentro',
                    AppColors.navy),
            ]),
          ],
        ]),
      ),
    );
  }
}

// ───────────────────────── Tablero de sitios para el teléfono ─────────────────────────
// Tarjetas pequeñas, dos por fila, del mismo tamaño. Cada sitio toma el color de su problema más
// grave (verde tenue si todo está bien), y debajo van las fotos de los guardas de turno con su anillo.
// Al tocar un sitio, su detalle se abre debajo de la fila ocupando las dos columnas.

enum SiteLevel { ok, yellow, orange, red }

/// Une a cada sitio sus avisos sin respuesta (`sites_attention`): así ninguna tarjeta dice
/// "todo en orden" mientras haya un aviso sin atender, aunque ya haya pasado al administrador.
Future<void> attachAttention(List<Map<String, dynamic>> sites) async {
  try {
    final r = await supabase.rpc('sites_attention');
    final by = <String, Map>{
      for (final x in (r as List)) '${(x as Map)['site_id']}': x,
    };
    for (final s in sites) {
      final a = by['${s['id']}'];
      s['unanswered'] = a == null ? 0 : ((a['unanswered'] as num?) ?? 0).toInt();
      s['unanswered_min'] = a == null ? 0 : ((a['oldest_minutes'] as num?) ?? 0).toInt();
      s['unanswered_escalated'] = a == null ? 0 : ((a['escalated'] as num?) ?? 0).toInt();
    }
  } catch (_) {
    // Sin este dato la tarjeta usa lo que ya tenía.
  }
}

class SiteLevels {
  static SiteLevel of(Map<String, dynamic> s) {
    final red = ((s['pending_red'] as num?) ?? 0).toInt();
    final pend = ((s['pending_alerts'] as num?) ?? 0).toInt();
    final un = ((s['unanswered'] as num?) ?? 0).toInt();
    final posts = ((s['posts'] as num?) ?? 0).toInt();
    final noDuty = (s['on_duty'] as List? ?? const []).isEmpty;
    final ps = (s['punctuality'] as Map?)?['status'];
    final missed = (((s['photo_24h'] as Map?)?['missed'] as num?) ?? 0).toInt();
    if (red > 0 || ps == 'missing') return SiteLevel.red;
    // Un aviso sin respuesta nunca deja el sitio en verde.
    if (un > 0 || pend >= 3 || (posts > 0 && noDuty) || ps == 'late' || ps == 'covered_way') {
      return SiteLevel.orange;
    }
    if (pend > 0 || s['missing_emergency'] != null || missed > 0) {
      return SiteLevel.yellow;
    }
    return SiteLevel.ok;
  }

  /// Lo que dice la tarjeta con palabras (el color nunca es lo único que informa).
  static String label(Map<String, dynamic> s, SiteLevel l) {
    final red = ((s['pending_red'] as num?) ?? 0).toInt();
    final pend = ((s['pending_alerts'] as num?) ?? 0).toInt();
    final posts = ((s['posts'] as num?) ?? 0).toInt();
    final noDuty = (s['on_duty'] as List? ?? const []).isEmpty;
    final ps = (s['punctuality'] as Map?)?['status'];
    final missed = (((s['photo_24h'] as Map?)?['missed'] as num?) ?? 0).toInt();
    final parts = <String>[];
    final un = ((s['unanswered'] as num?) ?? 0).toInt();
    if (un > 0) {
      final esc = ((s['unanswered_escalated'] as num?) ?? 0).toInt();
      final mins = ((s['unanswered_min'] as num?) ?? 0).toInt();
      parts.add('$un aviso${un == 1 ? '' : 's'} sin respuesta (${agoMinutes(mins)})'
          '${esc > 0 ? ' · supervisor sin responder' : ''}');
    }
    switch (l) {
      case SiteLevel.red:
        if (red > 0) {
          parts.add(
              '$red alerta${red == 1 ? '' : 's'} roja${red == 1 ? '' : 's'}');
        }
        if (ps == 'missing') parts.add('Guarda sin iniciar');
        if (posts > 0 && noDuty && red == 0) parts.add('Sin guarda');
      case SiteLevel.orange:
        if (pend >= 3) parts.add('$pend alertas por atender');
        if (posts > 0 && noDuty && ps != 'covered_way') parts.add('Sin guarda de turno');
        if (ps == 'late') parts.add('Guarda llegó tarde');
        if (ps == 'covered_way') parts.add('Alguien va en camino a cubrir');
      case SiteLevel.yellow:
        if (pend > 0) parts.add('$pend alerta${pend == 1 ? '' : 's'}');
        if (s['missing_emergency'] != null) {
          parts.add('Falta ${s['missing_emergency']}');
        }
        if (missed > 0) parts.add('Reportes con foto sin hacer');
      case SiteLevel.ok:
        if (un == 0) parts.add(posts == 0 ? 'Sin puestos configurados' : 'Todo en orden');
    }
    return parts.join(' · ');
  }

  /// (punto, fondo, borde) de cada nivel.
  static (Color, Color, Color) colors(SiteLevel l) => switch (l) {
        SiteLevel.red => (
            AppColors.danger,
            const Color(0x21D62F32),
            const Color(0x73D62F32)
          ),
        SiteLevel.orange => (
            const Color(0xFFE8780C),
            const Color(0x29E8780C),
            const Color(0x73E8780C)
          ),
        SiteLevel.yellow => (
            const Color(0xFFE0B100),
            const Color(0x38F0C828),
            const Color(0x73C8A000)
          ),
        SiteLevel.ok => (
            const Color(0xFF2E9E5B),
            const Color(0x1A2E9E5B),
            const Color(0x592E9E5B)
          ),
      };

  /// Los más graves primero; a igual nivel, el que tiene más problemas; después, por nombre.
  static int compare(Map<String, dynamic> a, Map<String, dynamic> b) {
    final c = of(b).index.compareTo(of(a).index);
    if (c != 0) return c;
    final pa = ((a['pending_alerts'] as num?) ?? 0).toInt();
    final pb = ((b['pending_alerts'] as num?) ?? 0).toInt();
    if (pa != pb) {
      return pb
          .compareTo(pa); // a igual nivel, el que tiene más alertas va primero
    }
    final t = SiteBoardTile.trouble(b).compareTo(SiteBoardTile.trouble(a));
    if (t != 0) return t;
    return ((a['name'] as String?) ?? '')
        .compareTo((b['name'] as String?) ?? '');
  }
}

/// Guardas de turno sin repetir (uno por persona).
List<Map<String, dynamic>> _dutyGuards(Map<String, dynamic> s) {
  final seen = <String>{};
  return [
    for (final x in (s['on_duty'] as List? ?? const []))
      if (seen.add('${(x as Map)['guard_id'] ?? x['name']}'))
        Map<String, dynamic>.from(x),
  ];
}

/// Color del anillo de un guarda: verde en orden, naranja si llegó tarde, rojo si no inició turno.
Color _guardRing(Map<String, dynamic> site, Map<String, dynamic> g) {
  final p = site['punctuality'] as Map?;
  if (p != null && p['name'] == g['name']) {
    if (p['status'] == 'late') return const Color(0xFFE8780C);
    if (p['status'] == 'missing') return AppColors.danger;
  }
  return const Color(0xFF2E9E5B);
}

class SiteStatusCard extends StatelessWidget {
  const SiteStatusCard(
      {super.key,
      required this.site,
      required this.open,
      required this.onTap,
      this.photos = const {}});
  final Map<String, dynamic> site;
  final bool open;
  final VoidCallback onTap;
  final Map<String, String> photos; // id del guarda → foto

  static const double height =
      168; // cabe nombre de 2 líneas + estado de 2 líneas + fotos

  @override
  Widget build(BuildContext context) {
    final level = SiteLevels.of(site);
    final (dot, bg, border) = SiteLevels.colors(level);
    final guards = _dutyGuards(site);
    // Caben 4 lugares: hasta 4 guardas; con más, 3 fotos y un círculo "+N".
    final shown = (guards.length <= 4 ? guards : guards.take(3)).toList();
    final extra = guards.length - shown.length;
    final card = Material(
      color:
          Colors.white.withValues(alpha: 0), // el tinte va en el Ink de abajo
      child: Ink(
        height: height,
        decoration: BoxDecoration(
          color: Color.alphaBlend(
              bg,
              Colors
                  .white), // el tinte sobre blanco: colores limpios, no apagados
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: open ? AppColors.ink : border, width: open ? 2 : 1),
          boxShadow: kCardShadow,
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  if (level == SiteLevel.red)
                    BreathingDot(color: dot)
                  else
                    Container(
                        width: 12,
                        height: 12,
                        decoration:
                            BoxDecoration(color: dot, shape: BoxShape.circle)),
                  const Spacer(),
                  Icon(
                      open
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      size: 22,
                      color: AppColors.muted),
                ]),
                const SizedBox(height: 6),
                Text((site['name'] as String?) ?? 'Sitio',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        height: 1.2)),
                const SizedBox(height: 3),
                Text(SiteLevels.label(site, level),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, height: 1.25, color: AppColors.ink)),
                const Spacer(),
                if (guards.isNotEmpty)
                  SizedBox(
                    height: 40,
                    width: double.infinity,
                    child: Stack(children: [
                      for (var i = 0; i < shown.length; i++)
                        Positioned(
                          left: i * 33.0,
                          child: RingAvatar(
                            name: (shown[i]['name'] as String?) ?? 'Guarda',
                            url: photos['${shown[i]['guard_id']}'],
                            color: _guardRing(site, shown[i]),
                          ),
                        ),
                      if (extra > 0)
                        Positioned(
                          left: shown.length * 33.0,
                          child: Container(
                            width: 40,
                            height: 40,
                            alignment: Alignment.center,
                            decoration: const BoxDecoration(
                                color: Colors.white, shape: BoxShape.circle),
                            child: Text('+$extra',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.muted)),
                          ),
                        ),
                    ]),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return BreathingSurface(active: level == SiteLevel.red, child: card);
  }
}

/// Detalle de un sitio: quién está de turno (con llamada), puntualidad, próximo turno y avisos.
class SiteDetailsPanel extends StatelessWidget {
  const SiteDetailsPanel(
      {super.key,
      required this.site,
      required this.onOpen,
      this.canMarkSeen = false,
      this.canMarkArrival = false,
      this.onChanged});
  final Map<String, dynamic> site;
  final void Function(String siteId) onOpen;
  final bool canMarkSeen;
  final bool canMarkArrival;
  final Future<void> Function()? onChanged;

  @override
  Widget build(BuildContext context) {
    final level = SiteLevels.of(site);
    final (_, _, border) = SiteLevels.colors(level);
    final duty = _dutyGuards(site);
    final posts = ((site['posts'] as num?) ?? 0).toInt();
    final pend = ((site['pending_alerts'] as num?) ?? 0).toInt();
    final red = ((site['pending_red'] as num?) ?? 0).toInt();
    final missing = site['missing_emergency'] as String?;
    final inside = (site['inside'] as num?)?.toInt();
    final next = site['next_shift'] as Map?;
    final punct = site['punctuality'] as Map?;
    final photos = site['photo_24h'] as Map?;
    final pDone = (photos?['done'] as num?)?.toInt() ?? 0;
    final pMiss = (photos?['missed'] as num?)?.toInt() ?? 0;
    final name = (site['name'] as String?) ?? 'Sitio';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
        boxShadow: kCardShadow,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(name,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (posts == 0)
          const Text('Sin puestos configurados.',
              style: TextStyle(color: AppColors.muted))
        else if (duty.isEmpty)
          const Text('Sin guarda de turno registrado',
              style: TextStyle(color: kOrange, fontWeight: FontWeight.w700))
        else
          for (final g in duty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                // Botón que abre las opciones del guarda (llamar, relevo, etc.): se ve como botón.
                Expanded(
                  child: Material(
                    color: const Color(0xFFF1F2F5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: const BorderSide(color: AppColors.line),
                    ),
                    child: InkWell(
                      customBorder: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                      onTap: () =>
                          _SiteBoardTileState._guardSheet(context, g, name, site['id'] as String),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
                        child: Row(children: [
                          RingAvatar(
                              name: (g['name'] as String?) ?? 'Guarda',
                              color: _guardRing(site, g),
                              size: 36),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${g['name'] ?? 'Guarda'}${posts > 1 ? ' · ${g['post'] ?? ''}' : ''}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w600),
                                  ),
                                  Text(
                                    'desde ${_SiteBoardTileState._hm(g['since'] as String?)} · ver opciones',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: AppColors.muted, fontSize: 12.5),
                                  ),
                                ]),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              color: AppColors.ink),
                        ]),
                      ),
                    ),
                  ),
                ),
                if (g['phone'] != null) ...[
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Llamar al guarda',
                    style: IconButton.styleFrom(
                        backgroundColor: AppColors.ink,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(44, 44)),
                    icon: const Icon(Icons.call_rounded, size: 20),
                    onPressed: () => callNumber(g['phone'] as String),
                  ),
                ],
              ]),
            ),
        if (punct != null)
          _SiteBoardTileState._punctLine(punct,
              canMark: canMarkSeen,
              canArrive: canMarkArrival,
              onChanged: onChanged),
        if (next != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
                'Próximo turno: ${next['name'] ?? 'Guarda'} a las ${_SiteBoardTileState._hm(next['starts_at'] as String?)}',
                style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          ),
        if (pend > 0 ||
            missing != null ||
            (inside ?? 0) > 0 ||
            pDone + pMiss > 0) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (pend > 0)
              Pill('$pend alerta${pend == 1 ? '' : 's'} por atender',
                  red > 0 ? AppColors.danger : kOrange),
            if (missing != null) Pill('Falta $missing', AppColors.danger),
            if (pDone + pMiss > 0)
              Pill('Reportes con foto 24 h: $pDone de ${pDone + pMiss}',
                  pMiss > 0 ? kOrange : kOk),
            if ((inside ?? 0) > 0)
              Pill('$inside visita${inside == 1 ? '' : 's'} dentro',
                  AppColors.navy),
          ]),
        ],
        const SizedBox(height: 10),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(46)),
          onPressed: () => onOpen(site['id'] as String),
          child: const Text('Abrir el sitio'),
        ),
      ]),
    );
  }
}

/// Dos tarjetas por fila; el detalle del sitio tocado se abre debajo de su fila, a todo el ancho.
/// Las tarjetas nunca cambian de tamaño ni de lugar.
class SiteGrid extends StatefulWidget {
  const SiteGrid(
      {super.key,
      required this.sites,
      required this.onOpen,
      this.photos = const {},
      this.canMarkSeen = false,
      this.canMarkArrival = false,
      this.onChanged});
  final List<Map<String, dynamic>> sites; // ya ordenados
  final void Function(String siteId) onOpen;
  final Map<String, String> photos;
  final bool canMarkSeen;
  final bool canMarkArrival;
  final Future<void> Function()? onChanged;

  @override
  State<SiteGrid> createState() => _SiteGridState();
}

class _SiteGridState extends State<SiteGrid> {
  String? _open;

  @override
  Widget build(BuildContext context) {
    final sites = widget.sites;
    final rows = <Widget>[];
    Widget card(Map<String, dynamic> s) => SiteStatusCard(
          site: s,
          open: _open == s['id'],
          photos: widget.photos,
          onTap: () => setState(
              () => _open = _open == s['id'] ? null : s['id'] as String),
        );
    for (var i = 0; i < sites.length; i += 2) {
      final a = sites[i];
      final b = i + 1 < sites.length ? sites[i + 1] : null;
      rows.add(Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: card(a)),
        const SizedBox(width: 10),
        Expanded(child: b == null ? const SizedBox.shrink() : card(b)),
      ]));
      for (final s in <Map<String, dynamic>>[a, if (b != null) b]) {
        if (_open == s['id']) {
          rows.add(SiteDetailsPanel(
              site: s,
              onOpen: widget.onOpen,
              canMarkSeen: widget.canMarkSeen,
              canMarkArrival: widget.canMarkArrival,
              onChanged: widget.onChanged));
        }
      }
    }
    return Column(children: [
      for (var i = 0; i < rows.length; i++) ...[
        if (i > 0) const SizedBox(height: 10),
        rows[i]
      ],
    ]);
  }
}


/// Línea de puntualidad del turno.
/// - Llegó tarde: quien puede (supervisor del sitio o administrador) la cierra con "Visto": la tarjeta
///   vuelve a verde y la llegada tarde queda guardada con quién la vio y a qué hora. Monitoreo solo la ve.
/// - No ha iniciado turno: supervisor, administrador y monitoreo pueden "Marcar llegada" con un motivo
///   (por ejemplo, el guarda está en el puesto pero no inició turno en la app). Queda guardado.
class PunctualityLine extends StatefulWidget {
  const PunctualityLine(
      {super.key,
      required this.p,
      this.canMark = false,
      this.canArrive = false,
      this.onChanged});
  final Map p;
  final bool canMark;
  final bool canArrive;
  final Future<void> Function()? onChanged;

  @override
  State<PunctualityLine> createState() => _PunctualityLineState();
}

class _PunctualityLineState extends State<PunctualityLine> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() f, String failMsg) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await f();
      await widget.onChanged?.call();
    } catch (e) {
      if (mounted) {
        toast(context,
            '$e'.contains('ya no está activo') ? 'Ese aviso ya no está activo.' : failMsg);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _seen() async {
    final id = widget.p['shift_id'];
    if (id == null) return;
    await _run(() async {
      await supabase.rpc('mark_late_seen', params: {'p_shift': id});
    }, 'No se pudo marcar como visto. Revise su conexión e intente de nuevo.');
  }

  Future<void> _cover() async {
    final id = widget.p['shift_id'];
    if (id == null) return;
    final done = await showCoverDialog(context,
        shiftId: '$id',
        guardName: (widget.p['name'] as String?) ?? 'el guarda',
        startsAt: DateTime.tryParse('${widget.p['scheduled']}')?.toLocal());
    if (done) await widget.onChanged?.call();
  }

  Future<void> _reviewClock() async {
    final id = widget.p['shift_id'];
    if (id == null) return;
    final done = await showClockReviewDialog(context,
        shiftId: '$id',
        guardName: (widget.p['name'] as String?) ?? 'el guarda',
        phoneAt: DateTime.tryParse('${widget.p['phone_at']}'),
        serverAt: DateTime.tryParse('${widget.p['server_at']}'));
    if (done) await widget.onChanged?.call();
  }

  Future<void> _arrived() async {
    final id = widget.p['shift_id'];
    if (id == null) return;
    final c = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Marcar llegada'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 3,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              hintText:
                  'Motivo. Ej.: el guarda está en el puesto, no inició turno en la app.'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Marcar llegada')),
        ],
      ),
    );
    c.dispose();
    if (reason == null || !mounted) return;
    if (reason.length < 3) {
      toast(context, 'Escriba el motivo (mínimo 3 letras).');
      return;
    }
    await _run(() async {
      await supabase
          .rpc('mark_arrival', params: {'p_shift': id, 'p_reason': reason});
    }, 'No se pudo marcar la llegada. Revise su conexión e intente de nuevo.');
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.p;
    final who = (p['name'] as String?) ?? 'Guarda';
    final at = _SiteBoardTileState._hm(p['scheduled'] as String?);
    final late = (p['late_min'] as num?)?.toInt() ?? 0;
    final seenBy = (p['seen_by'] as String?) ?? 'el supervisor';
    final seenAt = _SiteBoardTileState._hm(p['seen_at'] as String?);
    final started = _SiteBoardTileState._hm(p['started_at'] as String?);
    final via = p['via'] as String?;
    // Cómo se supo que llegó (cuando no fue iniciando turno en la app).
    final how = switch (via) {
      'handover' => ' · recibió el puesto a las $started sin iniciar turno en la app',
      'manual' =>
        ' · llegada marcada por $seenBy a las $seenAt (${p['arrival_reason'] ?? 'sin motivo'})',
      _ => '',
    };
    final (IconData icon, Color color, String text) = switch (p['status']) {
      'on_time' => (
          Icons.schedule_rounded,
          kOk,
          '$who llegó a tiempo (turno de las $at)$how'
        ),
      'late' => (
          Icons.running_with_errors_rounded,
          kOrange,
          '$who llegó $late min tarde (turno de las $at)$how'
        ),
      'late_seen' => (
          Icons.check_circle_outline_rounded,
          AppColors.muted,
          via == 'manual'
              ? '$who (turno de las $at)$how'
              : '$who llegó $late min tarde (turno de las $at) · visto por $seenBy a las $seenAt$how'
        ),
      'missing' => (
          Icons.error_rounded,
          AppColors.danger,
          '$who no ha iniciado su turno de las $at'
        ),
      'closed' => (
          Icons.fact_check_outlined,
          AppColors.muted,
          '$who no llegó al turno de las $at · cerrado como ${p['closed_outcome'] == 'fault' ? 'falta' : 'falta justificada'}${seenBy.isEmpty ? '' : ' por $seenBy'}'
        ),
      'covered_way' => (
          Icons.directions_walk_rounded,
          kOrange,
          'En camino: ${p['covered_by'] ?? 'otra persona'} · salió ${_SiteBoardTileState._hm(p['cover_at'] as String?)}'
              '${(p['covered_by'] != null && p['covered_by'] == p['name']) ? '' : ' (turno de $who, ${at.isEmpty ? '' : 'de las $at'})'}'
        ),
      'covered' => (
          Icons.swap_horiz_rounded,
          kOk,
          p['cover_arrived_at'] != null
              ? 'Cubriendo: ${p['covered_by'] ?? 'otra persona'} · en el sitio desde las ${_SiteBoardTileState._hm(p['cover_arrived_at'] as String?)}'
              : '$who (turno de las $at) · cubierto por ${p['covered_by'] ?? 'otra persona'} desde las ${_SiteBoardTileState._hm(p['covered_from'] as String?)}'
        ),
      'clock' => (
          Icons.watch_later_outlined,
          kOrange,
          '$who inició turno, pero la hora de su teléfono no es confiable (turno de las $at). Falta revisarla.'
        ),
      _ => (
          Icons.hourglass_top_rounded,
          AppColors.muted,
          'Turno de $who a las $at: en tolerancia'
        ),
    };
    final status = p['status'];
    final VoidCallback? action = widget.canMark && status == 'late'
        ? _seen
        : (widget.canMark && status == 'clock'
            ? _reviewClock
            : (widget.canArrive && status == 'missing' ? _arrived : null));
    final label = status == 'late' ? 'Visto' : (status == 'clock' ? 'Revisar hora' : 'Marcar llegada');
    // Cubrir: el guarda no llega, se enfermó o se retiró (no aplica a turnos ya terminados o cerrados).
    final canCover = widget.canMark && canCoverState(p['state'] as String?) && status != 'covered_way';
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (status == 'covered_way')
          CoverArriveButton(shiftId: '${p['shift_id']}', onChanged: widget.onChanged),
        Row(children: [
        Icon(icon, color: color, size: 18),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text,
              style: TextStyle(
                  color: color, fontSize: 13, fontWeight: FontWeight.w600),
              maxLines: 4,
              overflow: TextOverflow.ellipsis),
        ),
        if (action != null) ...[
          const SizedBox(width: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(horizontal: 14)),
            onPressed: _busy ? null : action,
            child: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : Text(label),
          ),
        ],
      ]),
        if (canCover)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: const Size(0, 32)),
              onPressed: _busy ? null : _cover,
              icon: const Icon(Icons.swap_horiz_rounded, size: 18),
              label: const Text('Cubrir turno'),
            ),
          ),
      ]),
    );
  }
}

/// Estado del teléfono del guarda según su último latido: visto hace cuánto, batería, si está en el sitio y
/// qué permiso le falta. Solo informa; todavía no genera alertas.
class _PhoneRow extends StatefulWidget {
  const _PhoneRow({required this.siteId, required this.guardId});
  final String siteId;
  final String? guardId;

  @override
  State<_PhoneRow> createState() => _PhoneRowState();
}

class _PhoneRowState extends State<_PhoneRow> {
  late final Future<Map<String, dynamic>?> _f = _load();

  Future<Map<String, dynamic>?> _load() async {
    try {
      final rows = await supabase.rpc('site_guard_presence', params: {'p_site': widget.siteId});
      for (final r in (rows as List<dynamic>)) {
        final m = Map<String, dynamic>.from(r as Map);
        if (m['guard_id'] == widget.guardId) return m;
      }
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const SizedBox.shrink();
        final p = snap.data;
        String text;
        Color? color;
        if (p == null) {
          text = 'Sin latido del teléfono todavía';
          color = AppColors.muted;
        } else {
          final seen = DateTime.tryParse('${p['seen_at']}')?.toLocal();
          final ago = seen == null ? null : DateTime.now().difference(seen);
          final parts = <String>[
            ago == null ? 'visto hace ?' : (ago.inMinutes < 1 ? 'visto ahora' : 'visto hace ${_SiteBoardTileState._dur(ago)}'),
            if (p['battery'] != null) 'batería ${p['battery']} %${p['charging'] == true ? ' (cargando)' : ''}',
            if (p['inside_site'] == true) 'en el sitio',
            if (p['inside_site'] == false) 'fuera del sitio${p['distance_m'] != null ? ' (a ${p['distance_m']} m)' : ''}',
          ];
          final missing = [for (final m in (p['missing'] as List? ?? const [])) '$m'];
          if (missing.isNotEmpty) parts.add('falta: ${missing.join(', ')}');
          text = parts.join(' · ');
          if (missing.isNotEmpty || p['inside_site'] == false) color = kOrange;
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.smartphone_rounded, color: color ?? AppColors.navy, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Teléfono', style: TextStyle(color: AppColors.muted, fontSize: 13)),
                Text(text, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: color)),
              ]),
            ),
          ]),
        );
      },
    );
  }
}
