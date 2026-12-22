import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/alert_card.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/alert_engine.dart';
import '../../alerts/alert_live.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/breathing.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import 'alert_attend.dart';
import 'alert_chat.dart';
import 'alert_history.dart';
import 'case_panel.dart' show faultLabel;
import 'site_data.dart' show sevColor;
import '../../util/clock.dart';

// Alertas rojas y naranjas de un sitio (o de todos los sitios del usuario).
// - "Por atender": sin respuesta y sin revisar (7 días). Arriba, compactas; al tocar se abren
//   las acciones.
// - "Atendidas": respondidas o cerradas en las últimas 48 h, plegadas.
// Responder NO borra ni cierra la alerta para el administrador: sigue en su bandeja hasta que él
// la revisa. Las alertas de condición (p. ej. "Sitio sin números de emergencia") se cierran solas
// cuando se corrige el problema.

String _hm(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  final t =
      timeOf(d);
  if (d.year == now.year && d.month == now.month && d.day == now.day)
    return 'hoy $t';
  final y = now.subtract(const Duration(days: 1));
  if (d.year == y.year && d.month == y.month && d.day == y.day)
    return 'ayer $t';
  return '${d.day}/${d.month} $t';
}

const _respLabel = {
  'ack': 'Entendido',
  'calling': 'Lo llamo ahora',
  'help': 'Envío apoyo / aviso a la PNC',
  'on_way': 'Voy en camino',
  'text': 'Mensaje',
};

/// Texto cuando no hay nada "por atender". "Todo atendido" solo si de verdad no queda nada abierto:
/// lo que está en manos del administrador o por decidir sigue abierto y se dice.
String emptyPendingText({required int held, required int decide, int back = 0, int going = 0}) {
  final open = held + decide + back + going;
  if (open == 0) return 'Todo atendido.';
  return open == 1
      ? 'Nada por atender por ti, pero 1 sigue abierta.'
      : 'Nada por atender por ti, pero $open siguen abiertas.';
}

class SiteAlertsCard extends StatefulWidget {
  /// [siteId] null = todos los sitios que ve el usuario (pantalla del supervisor o monitoreo).
  /// [onOpenSite] abre la ficha del sitio (para alertas que se resuelven ahí, como los números
  /// de emergencia). [onChanged] avisa a la pantalla de arriba que algo se respondió.
  const SiteAlertsCard({
    super.key,
    this.siteId,
    this.title = 'Alertas recientes',
    this.onOpenSite,
    this.onChanged,
    this.includeEscalated = false,
    @visibleForTesting this.testRows,
  });

  /// Solo para pruebas de diseño: filas ya cargadas, sin servidor.
  final List<Map<String, dynamic>>? testRows;

  /// Administrador: lo que le pasaron cuenta como suyo (pendiente). Supervisor y monitoreo lo ven aparte,
  /// como "En manos del administrador", y no lo cuentan como por atender.
  final bool includeEscalated;
  final String? siteId;
  final String title;
  final void Function(String siteId)? onOpenSite;
  final VoidCallback? onChanged;

  @override
  State<SiteAlertsCard> createState() => SiteAlertsCardState();
}

class SiteAlertsCardState extends State<SiteAlertsCard> {
  List<Map<String, dynamic>> _rows = [];
  bool _loaded = false;
  bool _showDone = false;
  bool _showMaybe = false;
  bool _showAll =
      false; // por defecto se ven pocas por atender (todas las rojas primero)
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    if (widget.testRows != null) {
      _rows = widget.testRows!;
      _loaded = true;
      return;
    }
    AlertLive.instance.start();
    AlertLive.instance.tick.addListener(reload);
    AlertLive.instance.unread.addListener(_onUnread);
    reload();
  }

  @override
  void dispose() {
    if (widget.testRows == null) {
      AlertLive.instance.tick.removeListener(reload);
      AlertLive.instance.unread.removeListener(_onUnread);
      AlertLive.instance.stop();
    }
    super.dispose();
  }

  void _onUnread() {
    if (mounted) setState(() {});
  }

  /// Por atender: sin respuesta, solo con un mensaje escrito (preguntar no es resolver),
  /// o con una contestación del guarda más nueva que la última respuesta.
  bool _pending(Map<String, dynamic> a) {
    // Motor nuevo (interruptor de la empresa): el estado lo da el servidor; mismo número que las demás pantallas.
    final motor = a['alert_motor_estado'] as String?;
    if (motor != null) {
      if (motor != 'nueva' && motor != 'tomada_vencida') return false;
      return a['case_state'] != 'escalated' || widget.includeEscalated;
    }
    if (a['reviewed_at'] != null) return false;
    if (_whenPossible(a)) return false;
    if (a['case_state'] == 'escalated') return widget.includeEscalated;
    // Alerta de un guarda: solo el cierre con resultado la saca de aquí; las respuestas rápidas la dejan en atención.
    if (a['guard_id'] != null) {
      // El guarda ya llegó y solo falta decidir si fue falta: sale de "por atender" (va en "Por decidir falta").
      if (_toDecide(a)) return false;
      return a['case_state'] != 'closed';
    }
    final kind = a['response_kind'];
    if (kind == null || kind == 'text') return true;
    final reply = DateTime.tryParse(a['guard_reply_at'] as String? ?? '');
    final at = DateTime.tryParse(a['response_at'] as String? ?? '');
    return reply != null && (at == null || reply.isAfter(at));
  }

  /// Amarillas abiertas ("revisar cuando se pueda"): se ven, pero no cuentan como por atender.
  static bool _whenPossible(Map<String, dynamic> a) => a['alert_motor_estado'] != null
      ? a['alert_motor_estado'] == 'cuando_se_pueda'
      : a['severity'] == 'yellow' &&
      a['reviewed_at'] == null &&
      a['case_state'] != 'closed' &&
      a['case_state'] != 'escalated' &&
      a['cover_state'] == null &&
      a['attend_state'] == null;

  /// Alerta sobre una persona (el guarda): se le responde. Sin guarda = condición del sitio.
  static bool _aboutGuard(Map<String, dynamic> a) => a['guard_id'] != null;

  /// La app cerró sola el aviso (el guarda llegó) y falta decidir si fue falta o justificarla.
  /// Las que ya tiene el administrador van en su propio grupo ([_held]).
  bool _toDecide(Map<String, dynamic> a) => a['alert_motor_estado'] != null
      ? _card(a).serverGroup == AlertGroup.toDecide && !_held(a)
      : a['review_pending'] == true &&
      a['resolved_at'] != null &&
      a['reviewed_at'] == null &&
      a['case_state'] == 'open';

  /// Pasadas al administrador (para quien no es administrador): siguen abiertas, pero ya no son suyas.
  bool _held(Map<String, dynamic> a) =>
      !widget.includeEscalated &&
      a['reviewed_at'] == null &&
      a['case_state'] == 'escalated';

  /// Motor nuevo: alguien ya la tomó ("Voy a cubrir", "Asigné a…") o está en el sitio.
  /// Se ve abierta con quién va y a qué hora llega, pero no suma al número (contrato v2).
  bool _inProgress(Map<String, dynamic> a) => _card(a).serverGroup == AlertGroup.inProgress && !_held(a);

  /// La señal volvió sola y falta que el guarda conteste: se ve gris, no suma y no es "atendida".
  static bool _backAlone(Map<String, dynamic> a) => a['alert_motor_estado'] == 'volvio_sola';

  /// Grupo, color y puesto según el servidor: la misma respuesta que ven administrador y monitoreo.
  static AlertCard _card(Map<String, dynamic> a) => AlertCard.parse(a['alert_card']);
  static String _level(Map<String, dynamic> a) => _card(a).level((a['severity'] as String?) ?? 'yellow');
  static String _title(Map<String, dynamic> a) => _card(a).title((a['title'] as String?) ?? '');

  static AlertReturn? _ret(Map<String, dynamic> a) => AlertReturn.parse(a['alert_return_card']);

  int get pendingCount => _rows.where(_pending).length;

  Future<void> reload() async {
    try {
      final engine = await AlertEngine.load();
      final since = DateTime.now().toUtc().subtract(const Duration(days: 7)).toIso8601String();
      var q = supabase
          .from('alerts')
          .select(
              'id, site_id, guard_id, source, severity, title, detail, created_at, response_kind, response_name, '
              'response_note, response_at, guard_reply_at, resolved_at, resolved_name, resolved_note, reviewed_at, review_note, '
              'case_state, case_outcome, fault_type, review_pending, suggested_fault, escalated_auto, escalated_at, closed_name, closed_role, cover_state, cover_name, cover_eta, $attendColumns, sites(name), alert_card'
              '${engine ? ', alert_motor_estado, alert_return_card' : ''}');
      // Motor nuevo: lo abierto cuenta hasta cerrarse (sin ventana de 7 días; contrato v2 §9).
      q = engine
          ? q.or('and(or($attendOrFilter),created_at.gte.$since),case_state.in.(open,escalated)')
          : q.or(attendOrFilter).gte('created_at', since);
      if (widget.siteId != null) q = q.eq('site_id', widget.siteId!);
      final rows = await q.order('created_at', ascending: false).limit(80);
      final cut = DateTime.now().subtract(const Duration(hours: 48));
      final list = <Map<String, dynamic>>[
        for (final r in rows)
          if (_pending(r) ||
              _whenPossible(r) ||
              _toDecide(r) ||
              _inProgress(r) ||
              _backAlone(r) ||
              r['case_state'] == 'escalated' ||
              (DateTime.tryParse(r['created_at'] as String? ?? '')
                      ?.isAfter(cut) ??
                  false))
            Map<String, dynamic>.from(r),
      ];
      // Rojas primero, luego naranjas; dentro, la más nueva arriba.
      list.sort((a, b) {
        final ua = AlertLive.instance.unreadOf(a['id'] as String) > 0 ? 0 : 1;
        final ub = AlertLive.instance.unreadOf(b['id'] as String) > 0 ? 0 : 1;
        if (ua != ub) return ua.compareTo(ub);
        final s = (_level(a) == 'red' ? 0 : 1)
            .compareTo(_level(b) == 'red' ? 0 : 1);
        return s != 0
            ? s
            : (b['created_at'] as String).compareTo(a['created_at'] as String);
      });
      if (!mounted) return;
      setState(() {
        _rows = list;
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _respond(Map<String, dynamic> a, String kind, {String? note}) async {
    final id = a['id'] as String;
    setState(() => _busy.add(id));
    try {
      await supabase.rpc('alert_respond',
          params: {'p_alert_id': id, 'p_kind': kind, 'p_note': note});
      if (mounted)
        toast(context,
            _aboutGuard(a) ? 'Se avisó al guarda' : 'Marcada como atendida');
      await reload();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted)
        toast(context,
            'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// Detalle y acciones en una hoja que sube desde abajo: la lista queda corta.
  Future<void> _open(Map<String, dynamic> a) async {
    final red = _level(a) == 'red';
    final color = sevColor(_level(a));
    final site = (a['sites'] as Map?)?['name'] as String?;
    final siteId = a['site_id'] as String?;
    final resp = a['response_kind'] as String?;
    final guard = _aboutGuard(a);
    if (guard) {
      await openAlertChat(context, a['id'] as String, title: _title(a), site: site, onChanged: widget.onChanged);
      if (mounted) await reload();
      widget.onChanged?.call();
      return;
    }
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Icon(red ? Icons.error_rounded : Icons.warning_rounded,
                    color: color),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(_title(a),
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w800))),
              ]),
              const SizedBox(height: 4),
              Text(
                  [if (site != null) site, _hm(a['created_at'] as String?)]
                      .join(' · '),
                  style: const TextStyle(color: AppColors.muted)),
              if ((a['detail'] as String?)?.isNotEmpty == true) ...[
                const SizedBox(height: 10),
                Text(a['detail'] as String,
                    style: const TextStyle(fontSize: 15)),
              ],
              if (!guard && resp != null) ...[
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerLeft, child: _respPill(a)),
              ],
              if (a['reviewed_at'] != null) ...[
                const SizedBox(height: 6),
                Text(
                    'Cerrada${a['review_note'] != null ? ': ${a['review_note']}' : ''}',
                    style: const TextStyle(
                        color: kOk, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 16),
              if (guard) ...[
                AlertChat(
                  alertId: a['id'] as String,
                  canAct: true,
                  onChanged: () {
                    reload();
                    widget.onChanged?.call();
                  },
                ),
              ] else ...[
                const Text(
                    'Esta alerta es del sitio, no de un guarda: se cierra sola cuando se corrige.',
                    style: TextStyle(color: AppColors.muted)),
                const SizedBox(height: 10),
                if (siteId != null &&
                    widget.onOpenSite != null &&
                    widget.siteId == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'open_site'),
                      icon: const Icon(Icons.build_circle_rounded),
                      label: const Text('Ir al sitio a corregirlo'),
                    ),
                  ),
                attendCard(a),
                if (alertNeedsPresence(a) && !alertNeedsCover(a) && a['cover_state'] == null && a['attend_state'] != 'en_sitio') ...[
                  if (a['attend_state'] == null || a['attend_state'] == 'tarde' || a['attend_state'] == 'tomada')
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(ctx, 'on_way'),
                        icon: const Icon(Icons.directions_walk_rounded),
                        label: const Text('Voy en camino'),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, 'arrive'),
                      icon: const Icon(Icons.my_location_rounded),
                      label: const Text('Llegué al sitio'),
                    ),
                  ),
                ],
                if (resp == null || a['attend_state'] == 'tarde')
                  OutlinedButton(
                    onPressed: () => Navigator.pop(ctx, 'ack'),
                    child: const Text('Entendido, ya lo veo'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'open_site') {
      if (siteId != null) widget.onOpenSite?.call(siteId);
      return;
    }
    if (action == 'arrive') {
      final ok = await alertArrive(context, a['id'] as String);
      if (ok) {
        await reload();
        widget.onChanged?.call();
      }
      return;
    }
    if (action == 'on_way') {
      final eta = await askArrivalEta(context);
      if (eta == null || !mounted) return;
      final id = a['id'] as String;
      setState(() => _busy.add(id));
      try {
        await supabase.rpc('alert_respond', params: {
          'p_alert_id': id,
          'p_kind': 'on_way',
          'p_eta': eta.toUtc().toIso8601String(),
        });
        if (mounted) toast(context, 'En camino. Marque "Llegué al sitio" al llegar.');
        await reload();
        widget.onChanged?.call();
      } catch (e) {
        if (mounted) toast(context, 'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
      } finally {
        if (mounted) setState(() => _busy.remove(id));
      }
      return;
    }
    await _respond(a, action);
  }

  Widget _respPill(Map<String, dynamic> a) {
    final resp = a['response_kind'] as String;
    return Pill(
      '${_respLabel[resp] ?? resp}${a['response_note'] != null ? ': ${a['response_note']}' : ''}'
      ' · ${a['response_name'] ?? ''} ${_hm(a['response_at'] as String?)}',
      kOk,
    );
  }

  Widget _tile(Map<String, dynamic> a, {required bool done}) {
    final red = _level(a) == 'red';
    final cover = a['cover_state'] as String?;
    final ret = _ret(a);
    final back = _backAlone(a);
    final color = done || back ? AppColors.muted : sevColor(_level(a));
    final id = a['id'] as String;
    final site = (a['sites'] as Map?)?['name'] as String?;
    final sub = [
      if (widget.siteId == null && site != null) site,
      _hm(a['created_at'] as String?),
    ].join(' · ');
    final resp = a['response_kind'] as String?;
    final unread = done ? 0 : AlertLive.instance.unreadOf(id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      // Alerta roja pendiente: respira por dentro de su tarjeta.
      child: BreathingSurface(
        active: red && !done && !back,
        radius: 12,
        child: Material(
          color: color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: _busy.contains(id) ? null : () => _open(a),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border(left: BorderSide(color: color, width: 4)),
              ),
              child: Row(children: [
                Icon(
                    done
                        ? Icons.check_circle_rounded
                        : back
                            ? Icons.hourglass_top_rounded
                            : (red ? Icons.error_rounded : Icons.warning_rounded),
                    color: done ? kOk : color,
                    size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${_title(a)}${ret == null ? '' : ' · ${ret.duration}'}',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w800)),
                        if (ret != null) ReturnVerdictLine(ret),
                        Text(
                          a['case_state'] == 'closed'
                              ? '$sub · ${closedLabel(a['case_outcome'] as String?, a['closed_role'] as String?, fault: 'Falta: ${faultLabel(a['fault_type'] as String?)}')}${a['closed_role'] == 'system' ? '' : ' (${a['closed_name'] ?? ''})'}'
                              : back
                                  ? '$sub · ${ret == null || ret.spanShort.isEmpty ? 'volvió sola' : ret.spanShort}'
                              : cover == 'en_camino'
                                  ? '$sub · En camino: ${a['cover_name'] ?? ''}${_hm(a['cover_eta'] as String?).isEmpty ? '' : ' · llega ${_hm(a['cover_eta'] as String?)}'}'
                              : cover == 'cubierto'
                                  ? '$sub · Cubierto: ${a['cover_name'] ?? ''} · lo decide el administrador'
                              : cover == 'tarde'
                                  ? '$sub · No llegó a la hora: ${a['cover_name'] ?? ''}'
                              : attendSummary(a) != null
                                  ? '$sub · ${attendSummary(a)}'
                              : a['case_state'] == 'escalated'
                                  ? '$sub · ${a['escalated_auto'] == true && ret?.needsPerson != true ? 'Nadie la atendió, pasó al administrador' : 'Pasada al administrador'} desde ${_hm(a['escalated_at'] as String?)}'
                                  : a['review_pending'] == true
                                      ? '$sub · Por revisar: ${faultLabel(a['suggested_fault'] as String?)}'
                              : done && resp != null
                                  ? '$sub · ${_respLabel[resp] ?? resp} (${a['response_name'] ?? ''})'
                                  : done
                                      ? '$sub · Cerrada'
                                      : (unread > 0
                                          ? '$sub · El guarda respondió'
                                          : (a['guard_id'] != null && resp != null ? '$sub · En atención' : sub)),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.muted, fontSize: 13),
                        ),
                      ]),
                ),
                if (unread > 0)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(12)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 14),
                      const SizedBox(width: 4),
                      Text(unread == 1 ? 'Nuevo' : '$unread nuevos',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
                    ]),
                  ),
                if (_busy.contains(id))
                  const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                else
                  const Icon(Icons.chevron_right_rounded,
                      color: AppColors.muted),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Las rojas se ven siempre todas; hasta completar 3 se suman las siguientes (ya vienen por gravedad).
  List<Map<String, dynamic>> _visible(List<Map<String, dynamic>> pending) {
    if (_showAll) return pending;
    final reds = pending.where((a) => _level(a) == 'red').length;
    final n = reds > 3 ? reds : 3;
    return pending.take(n).toList();
  }

  Widget _moreButton(List<Map<String, dynamic>> pending) {
    final hidden = pending.skip(_visible(pending).length).toList();
    final r = hidden.where((a) => _level(a) == 'red').length;
    final o = hidden.length - r;
    final what = [
      if (r > 0) '$r roja${r == 1 ? '' : 's'}',
      if (o > 0) '$o naranja${o == 1 ? '' : 's'}',
    ].join(' y ');
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
        onPressed: () => setState(() => _showAll = !_showAll),
        icon: Icon(
            _showAll ? Icons.expand_less_rounded : Icons.expand_more_rounded),
        label: Text(_showAll
            ? 'Ver menos'
            : 'Ver las ${hidden.length} restantes ($what)'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _rows.where(_pending).toList();
    final held = _rows.where(_held).toList();
    final decide = _rows.where(_toDecide).toList();
    final maybe = _rows.where(_whenPossible).toList();
    final going = _rows.where(_inProgress).toList();
    final back = _rows.where((r) => _backAlone(r) && !_held(r)).toList();
    final done = _rows.where((r) => !_backAlone(r) && !_pending(r) && !_held(r) && !_toDecide(r) && !_whenPossible(r) && !_inProgress(r)).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: Text(widget.title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800))),
              IconButton(
                  tooltip: 'Actualizar',
                  onPressed: reload,
                  icon: const Icon(Icons.refresh_rounded)),
            ]),
            // Las etiquetas van debajo del título: en 360 px el título no se parte letra por letra (#43).
            if (pending.isNotEmpty)
              Wrap(spacing: 6, runSpacing: 4, children: [
                Pill('${pending.length} por atender', AppColors.danger),
                if (pending.any((a) => AlertLive.instance.unreadOf(a['id'] as String) > 0))
                  Pill(
                      '${pending.where((a) => AlertLive.instance.unreadOf(a['id'] as String) > 0).length} con mensaje nuevo',
                      AppColors.danger),
              ]),
            const SizedBox(height: 4),
            if (!_loaded)
              const LinearProgressIndicator()
            else if (pending.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  // Nunca "todo atendido" si queda algo abierto, aunque ya esté en manos del administrador.
                  Icon(
                      held.isEmpty && decide.isEmpty && back.isEmpty && going.isEmpty
                          ? Icons.verified_rounded
                          : Icons.info_outline_rounded,
                      color: held.isEmpty && decide.isEmpty
                          ? (back.isEmpty && going.isEmpty ? kOk : AppColors.muted)
                          : AppColors.danger),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(emptyPendingText(held: held.length, decide: decide.length, back: back.length, going: going.length),
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                ]),
              )
            else ...[
              for (final a in _visible(pending)) _tile(a, done: false),
              if (pending.length > _visible(pending).length || _showAll)
                _moreButton(pending),
            ],
            if (back.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('$kBackAloneTitle (${back.length})',
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.muted)),
              const SizedBox(height: 2),
              const Text(kBackAloneHint, style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final a in back) _tile(a, done: false),
            ],
            if (going.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('$kInProgressTitle (${going.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
              const SizedBox(height: 2),
              const Text(kInProgressHint,
                  style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final a in going) _tile(a, done: false),
            ],
            if (decide.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('$kDecideTitle (${decide.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
              const SizedBox(height: 2),
              const Text(kDecideHint,
                  style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final a in decide) _tile(a, done: false),
            ],
            if (held.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('En manos del administrador (${held.length})',
                  style: const TextStyle(
                      fontWeight: FontWeight.w800, color: AppColors.muted)),
              const SizedBox(height: 2),
              const Text(
                  'Ya las pasaron a administración: no cuentan como por atender, pero siguen abiertas hasta que las cierre.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final a in held) _tile(a, done: false),
            ],
            if (maybe.isNotEmpty) ...[
              TextButton.icon(
                style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
                onPressed: () => setState(() => _showMaybe = !_showMaybe),
                icon: Icon(_showMaybe ? Icons.expand_less_rounded : Icons.expand_more_rounded),
                label: Text('Para revisar cuando pueda (${maybe.length})'),
              ),
              if (_showMaybe) ...[
                const Text(
                    'Avisos menores. Los de ubicación imprecisa se cierran solos a las 24 horas; los demás siguen aquí hasta que alguien los revise.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                const SizedBox(height: 6),
                for (final a in maybe) _tile(a, done: false),
              ],
            ],
            if (done.isNotEmpty)
              TextButton.icon(
                style: TextButton.styleFrom(
                    alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
                onPressed: () => setState(() => _showDone = !_showDone),
                icon: Icon(_showDone
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded),
                label: Text('Atendidas en 48 h (${done.length})'),
              ),
            if (_showDone)
              for (final a in done) _tile(a, done: true),
            TextButton.icon(
              style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => AlertHistoryPage(siteId: widget.siteId, title: widget.title))),
              icon: const Icon(Icons.history_rounded),
              label: const Text('Historial de casos y conversaciones'),
            ),
          ],
        ),
      ),
    );
  }
}
