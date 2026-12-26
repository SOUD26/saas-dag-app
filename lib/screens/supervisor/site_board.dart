import 'package:flutter/material.dart';

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/time_text.dart';
import '../../widgets/breathing.dart';
import '../../widgets/load_state.dart';
import '../../widgets/ring_avatar.dart';
import '../admin/admin_ui.dart' show Pill, kOk, toast;
import '../sites/novelties.dart';
import '../sites/site_data.dart' show kOrange;
import 'cover_arrive.dart' show CoverArriveButton;
import 'shift_cover.dart';
import '../../util/clock.dart';
import '../../util/run_once.dart';

/// Tarjeta de estado de un sitio (de `supervisor_overview`): quién está de turno, si llegó a
/// tiempo, próximo turno, alertas, números de emergencia, reportes con foto y visitas dentro.
/// Tocar al guarda abre su detalle (llegada, horas en el puesto, fin de turno, relevo).
/// La usan la pantalla del supervisor y la central de monitoreo.
/// Piezas comunes de las tarjetas de sitio (horas, hoja del guarda, puntualidad).
abstract final class _Board {
  static String _hm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    final t =
        timeOf(d);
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
        timeOf(d);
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
  static void _guardSheet(BuildContext context, Map<String, dynamic> g,
      String siteName, String siteId) {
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
}

// ───────────────────────── Tablero de sitios para el teléfono ─────────────────────────
// Tarjetas pequeñas, dos por fila, del mismo tamaño. Cada sitio toma el color de su problema más
// grave (verde tenue si todo está bien), y debajo van las fotos de los guardas de turno con su anillo.
// Al tocar un sitio, su detalle se abre debajo de la fila ocupando las dos columnas.

/// [unknown]: no se pudo cargar o confirmar. Gris, nunca verde; cualquier problema conocido pesa más.
enum SiteLevel { ok, unknown, yellow, orange, red }

/// Marca de un sitio cuyo dato es viejo o quedó incompleto: puede decir lo malo que ya sabe, pero no "Todo en orden".
const _kUnsure = 'sin_confirmar';

/// La carga falló: lo que se ve de estos sitios deja de darse por bueno hasta la próxima carga completa.
void markUnsure(Iterable<Map<String, dynamic>> sites) {
  for (final s in sites) {
    s[_kUnsure] = true;
  }
}

/// Los sitios con su estado: la única carga que usan supervisor, monitoreo, administrador y la ficha del sitio.
/// Resumen y avisos sin respuesta se piden a la vez. Si falta el resumen, falla; si faltan los avisos, los sitios vienen
/// marcados sin confirmar y [complete] es falso.
Future<({List<Map<String, dynamic>> sites, bool complete})> loadSiteBoard() async {
  final attention = loadAttention();
  final r = await supabase.rpc('supervisor_overview');
  final sites = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
  final by = await attention;
  applyAttention(sites, by);
  return (sites: sites, complete: by != null);
}

/// Une a cada sitio sus avisos sin respuesta (`sites_attention`): así ninguna tarjeta dice
/// "todo en orden" mientras haya un aviso sin atender, aunque ya haya pasado al administrador.
/// Pide los avisos sin respuesta y casos abiertos por sitio. Sale ya, para poder pedirlo a la vez que la lista de
/// sitios. Sin este dato (null) el sitio queda sin confirmar.
Future<Map<String, Map>?> loadAttention() => runOnce(supabase.rpc('sites_attention')).then<Map<String, Map>?>(
    (r) => {for (final x in (r as List)) '${(x as Map)['site_id']}': x},
    onError: (_) => null);

void applyAttention(List<Map<String, dynamic>> sites, Map<String, Map>? by) {
  if (by == null) return markUnsure(sites);
  for (final s in sites) {
    final a = by['${s['id']}'];
    s['unanswered'] = a == null ? 0 : ((a['unanswered'] as num?) ?? 0).toInt();
    s['unanswered_min'] = a == null ? 0 : ((a['oldest_minutes'] as num?) ?? 0).toInt();
    s['unanswered_escalated'] = a == null ? 0 : ((a['escalated'] as num?) ?? 0).toInt();
    // Casos abiertos (aunque la alerta ya no esté activa): el sitio no puede decir "Todo en orden" (#29).
    s['open_cases'] = a == null ? 0 : ((a['open_cases'] as num?) ?? 0).toInt();
    s['held_cases'] = a == null ? 0 : ((a['held'] as num?) ?? 0).toInt();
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
    if (un > 0 ||
        pend >= 3 ||
        (posts > 0 && noDuty) ||
        ps == 'late' ||
        ps == 'covered_way') {
      return SiteLevel.orange;
    }
    final cases = ((s['open_cases'] as num?) ?? 0).toInt();
    if (pend > 0 || s['missing_emergency'] != null || missed > 0 || cases > 0) {
      return SiteLevel.yellow;
    }
    return s[_kUnsure] == true ? SiteLevel.unknown : SiteLevel.ok;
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
      parts.add(
          '$un aviso${un == 1 ? '' : 's'} sin respuesta (${agoMinutes(mins)})'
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
        if (posts > 0 && noDuty && ps != 'covered_way')
          parts.add('Sin guarda de turno');
        if (ps == 'late') parts.add('Guarda llegó tarde');
        if (ps == 'covered_way') parts.add('Alguien va en camino a cubrir');
      case SiteLevel.yellow:
        if (pend > 0) parts.add('$pend alerta${pend == 1 ? '' : 's'}');
        if (s['missing_emergency'] != null) {
          parts.add('Falta ${s['missing_emergency']}');
        }
        if (missed > 0) parts.add('Reportes con foto sin hacer');
        final cases = ((s['open_cases'] as num?) ?? 0).toInt();
        final held = ((s['held_cases'] as num?) ?? 0).toInt();
        if (pend == 0 && cases > 0) {
          parts.add('$cases caso${cases == 1 ? '' : 's'} abierto${cases == 1 ? '' : 's'}'
              '${held > 0 ? ' · $held con el administrador' : ''}');
        }
      case SiteLevel.unknown:
        parts.add('No se pudo actualizar');
      case SiteLevel.ok:
        if (un == 0)
          parts.add(posts == 0 ? 'Sin puestos configurados' : 'Todo en orden');
    }
    return parts.join(' · ');
  }

  /// Debajo del título, en un sitio sin nadie en turno: qué pasa y qué le toca hacer a quien lo lee. El título no
  /// siempre lo dice (con una alerta roja solo cuenta las rojas), así que este renglón nunca se calla.
  static String emptyPost(Map<String, dynamic> s) {
    if (s[_kUnsure] == true) return 'No se pudo confirmar quién está de turno. Vuelva a actualizar.';
    // `punctuality` habla de UN turno (el último que empezó): con varios puestos no dice nada de los demás.
    final status = (s['punctuality'] as Map?)?['status'];
    final several = (((s['posts'] as num?) ?? 0).toInt()) > 1;
    final red = (((s['pending_red'] as num?) ?? 0).toInt()) > 0;
    const empty = 'El sitio está sin guarda ahora.';
    return switch (status) {
      'covered_way' when several => '$empty Alguien va en camino a un puesto: abra el sitio y revise los demás.',
      'covered_way' => '$empty Alguien ya va en camino: si tarda, llámelo.',
      'covered' when several => 'Un puesto figura cubierto, sin guarda de turno propio: abra el sitio y revise los demás.',
      'covered' when red => 'El puesto figura cubierto, pero hay alertas rojas: abra el sitio y revíselas.',
      'covered' => 'El puesto está cubierto, sin guarda de turno propio.',
      _ when several => '$empty Abra el sitio, revise cada puesto y llame a quien debía estar.',
      _ => '$empty Revise sus turnos y llame a quien debía estar.',
    };
  }

  /// Para ordenar: los sitios con problemas primero.
  static int trouble(Map<String, dynamic> s) => _Board.trouble(s);

  /// La palabra de la etiqueta de estado (igual en la lista del admin y la del supervisor).
  static String word(SiteLevel l) => switch (l) {
        SiteLevel.red => 'Actuar ya',
        SiteLevel.orange => 'Revisar hoy',
        SiteLevel.yellow => 'Revisar',
        SiteLevel.unknown => 'Sin actualizar',
        SiteLevel.ok => 'En orden',
      };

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
        SiteLevel.unknown => (
            AppColors.muted,
            AppColors.tile,
            AppColors.line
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
    final t = _Board.trouble(b).compareTo(_Board.trouble(a));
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
  // Verde solo con el dato confirmado.
  return site[_kUnsure] == true ? AppColors.muted : const Color(0xFF2E9E5B);
}

/// Detalle de un sitio: quién está de turno (con llamada), puntualidad, próximo turno y avisos.
class SiteDetailsPanel extends StatelessWidget {
  const SiteDetailsPanel(
      {super.key,
      required this.site,
      required this.onOpen,
      this.canMarkArrival = false,
      this.photos = const {},
      this.noveltyCount = 0,
      this.onNoveltiesChanged,
      this.onChanged});
  final Map<String, dynamic> site;
  final void Function(String siteId) onOpen;
  final bool canMarkArrival;
  final Map<String, String> photos; // id del guarda → foto
  final int? noveltyCount; // novedades del guarda sin abrir (contador discreto, sin aviso); null = no se pudo contar
  final Future<void> Function()? onNoveltiesChanged;
  final Future<void> Function()? onChanged;

  @override
  Widget build(BuildContext context) {
    final level = SiteLevels.of(site);
    final (dot, tint, border) = SiteLevels.colors(level);
    final reason = SiteLevels.label(site, level);
    final duty = _dutyGuards(site);
    final posts = ((site['posts'] as num?) ?? 0).toInt();
    final pend = ((site['pending_alerts'] as num?) ?? 0).toInt();
    final red = ((site['pending_red'] as num?) ?? 0).toInt();
    final missing = site['missing_emergency'] as String?;
    final inside = (site['inside'] as num?)?.toInt();
    final next = site['next_shift'] as Map?;
    final punct = site['punctuality'] as Map?;
    final photo24 = site['photo_24h'] as Map?;
    final pDone = (photo24?['done'] as num?)?.toInt() ?? 0;
    final pMiss = (photo24?['missed'] as num?)?.toInt() ?? 0;
    // Lo que solo decide el encargado del sitio (Visto, revisar la hora, qué novedad ve el cliente). Lo dice la base.
    final mine = site['mine'] == true;
    final name = (site['name'] as String?) ?? 'Sitio';
    // Misma tarjeta que la lista de Sitios del admin: franja de color, nombre, estado con palabras
    // y, debajo, lo que el supervisor hace desde aquí (guardas con llamada, Visto, Llegué, Abrir).
    final card = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
        boxShadow: kCardShadow,
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(height: 5, color: dot),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Text(name,
                    style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        height: 1.25)),
              ),
              if (site['active'] == false) ...[
                const SizedBox(width: 8),
                const Pill('Inactivo', AppColors.muted),
              ],
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                    color: tint, borderRadius: BorderRadius.circular(12)),
                child: Text(SiteLevels.word(level),
                    style: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w800)),
              ),
            ]),
            if (reason.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(reason,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 10),
            if (posts == 0)
              const Text('Para asignar guardas, el administrador debe agregar un puesto en la ficha del sitio.',
                  style: TextStyle(color: AppColors.muted))
            else if (duty.isEmpty)
              Text(SiteLevels.emptyPost(site),
                  style: const TextStyle(color: kOrange, fontWeight: FontWeight.w700))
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
                          onTap: () => _Board._guardSheet(
                              context, g, name, site['id'] as String),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(8, 6, 10, 6),
                            child: Row(children: [
                              RingAvatar(
                                  name: (g['name'] as String?) ?? 'Guarda',
                                  url: photos['${g['guard_id']}'],
                                  color: _guardRing(site, g),
                                  size: 36),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${g['name'] ?? 'Guarda'}${posts > 1 ? ' · ${g['post'] ?? ''}' : ''}',
                                        maxLines:
                                            2, // nombres largos: dos líneas, no cortados
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.w600),
                                      ),
                                      Text(
                                        'desde ${_Board._hm(g['since'] as String?)} · ver opciones',
                                        maxLines:
                                            2, // nombres largos: dos líneas, no cortados
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                            color: AppColors.muted,
                                            fontSize: 12.5),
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
              _Board._punctLine(punct,
                  canMark: mine,
                  canArrive: canMarkArrival,
                  onChanged: onChanged),
            if (next != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                    'Próximo turno: ${next['name'] ?? 'Guarda'} a las ${_Board._hm(next['starts_at'] as String?)}',
                    style:
                        const TextStyle(color: AppColors.muted, fontSize: 13)),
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
                      pMiss > 0 ? kOrange : (LoadScope.of(context) ? kOk : AppColors.muted)),
                if ((inside ?? 0) > 0)
                  Pill('$inside visita${inside == 1 ? '' : 's'} dentro',
                      AppColors.navy),
              ]),
            ],
            const SizedBox(height: 6),
            // Novedades del guarda: nota de bitácora, sin sonido ni aviso. Solo un contador discreto.
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => openNovelties(context,
                  siteId: site['id'] as String,
                  siteName: name,
                  canManage: mine,
                  onChanged: onNoveltiesChanged),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                child: Row(children: [
                  const Icon(Icons.edit_note_rounded, size: 20, color: AppColors.muted),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Novedades del guarda',
                        style: TextStyle(fontWeight: FontWeight.w600, color: AppColors.muted)),
                  ),
                  NoveltyBadge(noveltyCount),
                  const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                ]),
              ),
            ),
            const SizedBox(height: 4),
            FilledButton(
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(46)),
              onPressed: () => onOpen(site['id'] as String),
              child: const Text('Abrir el sitio'),
            ),
          ]),
        ),
      ]),
    );
    return BreathingSurface(active: level == SiteLevel.red, child: card);
  }
}

/// Lista de sitios del supervisor: una tarjeta por sitio, ya abierta (sin tocar para ver el detalle).
/// En teléfono una columna; en pantalla ancha dos o tres, como la lista del admin.
class SiteGrid extends StatefulWidget {
  const SiteGrid(
      {super.key,
      required this.sites,
      required this.onOpen,
      this.photos = const {},
      this.canMarkArrival = false,
      this.onChanged});
  final List<Map<String, dynamic>> sites; // ya ordenados
  final void Function(String siteId) onOpen;
  final Map<String, String> photos;
  final bool canMarkArrival;
  final Future<void> Function()? onChanged;

  @override
  State<SiteGrid> createState() => _SiteGridState();
}

class _SiteGridState extends State<SiteGrid> {
  Map<String, int> _novelties = const {};
  final LoadState _noveltyState = LoadState();

  @override
  void initState() {
    super.initState();
    _loadNovelties();
  }

  @override
  void didUpdateWidget(covariant SiteGrid old) {
    super.didUpdateWidget(old);
    // Cada recarga del tablero (los padres cargan solos) vuelve a contar las novedades.
    if (!identical(old.sites, widget.sites)) _loadNovelties();
  }

  Future<void> _loadNovelties() async {
    try {
      final c = await loadNoveltyCounts();
      if (!mounted) return;
      setState(() {
        _novelties = c;
        _noveltyState.ok();
      });
    } catch (_) {
      if (mounted) setState(_noveltyState.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 960 ? 3 : (c.maxWidth >= 620 ? 2 : 1);
      const gap = 14.0;
      final w = (c.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(spacing: gap, runSpacing: gap, children: [
        // Si falló todo, ya lo dice la franja de la pantalla, y su Reintentar también vuelve a contar.
        if (_noveltyState.failed && LoadScope.of(context))
          StaleStrip.card(since: _noveltyState.at, what: 'novedades del guarda', onRetry: _loadNovelties),
        for (final s in widget.sites)
          SizedBox(
            width: w,
            child: SiteDetailsPanel(
                site: s,
                onOpen: widget.onOpen,
                photos: widget.photos,
                canMarkArrival: widget.canMarkArrival,
                // Lo que ya se veía se conserva; un cero sin confirmar no se da por cierto.
                noveltyCount: _novelties[s['id']] ?? (_noveltyState.failed ? null : 0),
                onNoveltiesChanged: _loadNovelties,
                onChanged: widget.onChanged),
          ),
      ]);
    });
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
        toast(
            context,
            '$e'.contains('ya no está activo')
                ? 'Ese aviso ya no está activo.'
                : failMsg);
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
        inPerson: widget.canMark); // el botón solo sale en los suyos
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
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar')),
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
    final at = _Board._hm(p['scheduled'] as String?);
    final late = (p['late_min'] as num?)?.toInt() ?? 0;
    final seenBy = (p['seen_by'] as String?) ?? 'el supervisor';
    final seenAt = _Board._hm(p['seen_at'] as String?);
    final started = _Board._hm(p['started_at'] as String?);
    final via = p['via'] as String?;
    // Cómo se supo que llegó (cuando no fue iniciando turno en la app).
    final how = switch (via) {
      'handover' =>
        ' · recibió el puesto a las $started sin iniciar turno en la app',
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
          'En camino: ${p['covered_by'] ?? 'otra persona'} · salió ${_Board._hm(p['cover_at'] as String?)}'
              '${(p['covered_by'] != null && p['covered_by'] == p['name']) ? '' : ' (turno de $who, ${at.isEmpty ? '' : 'de las $at'})'}'
        ),
      'covered' => (
          Icons.swap_horiz_rounded,
          kOk,
          p['cover_arrived_at'] != null
              ? 'Cubriendo: ${p['covered_by'] ?? 'otra persona'} · en el sitio desde las ${_Board._hm(p['cover_arrived_at'] as String?)}'
              : '$who (turno de las $at) · cubierto por ${p['covered_by'] ?? 'otra persona'} desde las ${_Board._hm(p['covered_from'] as String?)}'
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
    final label = status == 'late'
        ? 'Visto'
        : (status == 'clock' ? 'Revisar hora' : 'Marcar llegada');
    // Cubrir: solo con una alerta de que a ese puesto le falta gente (lo dice el servidor, contrato de turnos R17).
    final canCover = widget.canMark &&
        p['can_cover'] == true &&
        status != 'covered_way';
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (status == 'covered_way')
          CoverArriveButton(
              shiftId: '${p['shift_id']}', onChanged: widget.onChanged),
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
              style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 32)),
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
  late Future<Map<String, dynamic>?> _f = _load();

  Future<Map<String, dynamic>?> _load() async {
    final rows = await supabase
        .rpc('site_guard_presence', params: {'p_site': widget.siteId});
    for (final r in (rows as List<dynamic>)) {
      final m = Map<String, dynamic>.from(r as Map);
      if (m['guard_id'] == widget.guardId) return m;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done)
          return const SizedBox.shrink();
        if (snap.hasError) {
          return StaleStrip.card(
              since: null, what: 'teléfono', onRetry: () => setState(() => _f = _load()));
        }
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
            ago == null
                ? 'visto hace ?'
                : (ago.inMinutes < 1
                    ? 'visto ahora'
                    : 'visto hace ${_Board._dur(ago)}'),
            if (p['battery'] != null)
              'batería ${p['battery']} %${p['charging'] == true ? ' (cargando)' : ''}',
            if (p['inside_site'] == true) 'en el sitio',
            if (p['inside_site'] == false)
              'fuera del sitio${p['distance_m'] != null ? ' (a ${p['distance_m']} m)' : ''}',
          ];
          final missing = [
            for (final m in (p['missing'] as List? ?? const [])) '$m'
          ];
          if (missing.isNotEmpty) parts.add('falta: ${missing.join(', ')}');
          text = parts.join(' · ');
          if (missing.isNotEmpty || p['inside_site'] == false) color = kOrange;
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.smartphone_rounded,
                color: color ?? AppColors.navy, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Teléfono',
                        style: TextStyle(color: AppColors.muted, fontSize: 13)),
                    Text(text,
                        style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: color)),
                  ]),
            ),
          ]),
        );
      },
    );
  }
}
