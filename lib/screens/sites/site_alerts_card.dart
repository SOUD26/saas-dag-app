import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/alert_about.dart';
import '../../alerts/alert_card.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/alert_engine.dart';
import '../../alerts/alert_live.dart';
import '../../push/native_alarm.dart' show NativeAlarm;
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/breathing.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import 'alert_attend.dart';
import 'alert_chat.dart';
import 'alert_cover.dart';
import '../supervisor/site_board.dart' show SiteLevel;
import '../supervisor/shift_cover.dart' show CoverWait, showCoverWait;
import 'alert_history.dart';
import 'case_panel.dart' show alertRole, faultLabel;
import 'post_state.dart';
import 'site_data.dart' show sevColor;
import '../../util/clock.dart';
import '../../util/ritmo.dart';

// Alertas rojas y naranjas de un sitio (o de todos los sitios del usuario).
// - "Por atender": sin respuesta y sin revisar (7 días). Arriba, compactas; al tocar se abren
//   las acciones.
// - "Atendidas": respondidas o cerradas en las últimas 48 h, plegadas.
// Responder NO borra ni cierra la alerta para el administrador: sigue en su bandeja hasta que él
// la revisa. Las alertas de condición (p. ej. "Sitio sin números de emergencia") se cierran solas
// cuando se corrige el problema.

String _hm(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  return d == null ? '' : fmtNear(d);
}

const _respLabel = {
  'ack': 'Entendido',
  'calling': 'Lo llamo ahora',
  'help': 'Envío apoyo / aviso a la PNC',
  'on_way': 'Voy en camino',
  'text': 'Mensaje',
};

/// Texto cuando no hay nada "por atender". "Todo atendido" solo si de verdad no queda nada abierto:
/// lo que está en manos del administrador o por decidir sigue abierto y se dice. Tampoco si un puesto sigue solo (alguien cerró su
/// alerta), o si no se sabe cómo están ([posts] nulo).
String emptyPendingText(
    {required int held, required int decide, int back = 0, int going = 0, int ringing = 0, required List<PostState>? posts, bool manySites = false}) {
  if (ringing > 0) return ringing == 1 ? 'Hay 1 roja que nadie atiende todavía.' : 'Hay $ringing rojas que nadie atiende todavía.';
  final open = held + decide + back + going;
  if (open == 0) {
    return posts == null ? 'No hay alertas abiertas. $kPostsUnread' : noAlertsButAlone(posts, manySites: manySites) ?? kAllAttended;
  }
  return open == 1
      ? 'Nada por atender por usted, pero 1 sigue abierta.'
      : 'Nada por atender por usted, pero $open siguen abiertas.';
}

const kAllAttended = 'Todo atendido.';
const kRingingTitle = 'Sin atender, también la tiene el administrador';
const kRingingHint = 'Nadie la atiende y la alarma sigue sonando. Si está cerca, puede atenderla usted.';

/// Partes de la tarjeta.
enum _Part { pending, ringing, back, going, decide, held, maybe, done }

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
    this.posts,
    this.postsWaiting = false,
    @visibleForTesting this.testRows,
  });

  /// Solo para pruebas de diseño: filas ya cargadas, sin servidor.
  final List<Map<String, dynamic>>? testRows;

  /// Administrador: lo que le pasaron cuenta como suyo (pendiente). Supervisor y monitoreo lo ven aparte,
  /// como "En manos del administrador", y no lo cuentan como por atender.
  final bool includeEscalated;

  /// Cómo están los puestos de los mismos sitios, de la pantalla que la muestra. Nulo: no se sabe, y no se dice "Todo atendido".
  final List<PostState>? posts;

  /// Los puestos todavía no llegan por primera vez.
  final bool postsWaiting;
  final String? siteId;
  final String title;
  final void Function(String siteId)? onOpenSite;
  final VoidCallback? onChanged;

  /// Su nombre propio, el del sitio: si aparece o desaparece algo a su lado, Flutter no la toma por otra ni bota lo que ya mostraba.
  /// Solo empieza de cero si cambia el sitio.
  @override
  Key get key => super.key ?? ValueKey(('alertas', siteId));

  @override
  State<SiteAlertsCard> createState() => SiteAlertsCardState();
}

class SiteAlertsCardState extends State<SiteAlertsCard> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true; // fuera de la vista también conserva sus alertas

  List<Map<String, dynamic>> _rows = [];
  final LoadState _load = LoadState();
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
      _load.ok();
      return;
    }
    AlertLive.instance.start();
    AlertLive.instance.follow(_list);
    AlertLive.instance.unread.addListener(_onUnread);
    reload();
  }

  @override
  void didUpdateWidget(covariant SiteAlertsCard old) {
    super.didUpdateWidget(old);
    if (old.siteId == widget.siteId || widget.testRows != null) return;
    // La misma tarjeta (con el nombre que le puso la pantalla) pasó a otro sitio.
    _rows = [];
    _load.reset();
    _list.renew();
  }

  @override
  void dispose() {
    if (widget.testRows == null) {
      AlertLive.instance.unfollow(_list);
      AlertLive.instance.unread.removeListener(_onUnread);
      AlertLive.instance.stop();
    }
    _list.dispose();
    super.dispose();
  }

  void _onUnread() {
    if (mounted) setState(_order);
  }

  /// Primero las que tienen mensaje nuevo; luego las rojas; dentro, la más nueva arriba.
  void _order() => _rows.sort((a, b) {
        final ua = AlertLive.instance.unreadOf(a['id'] as String) > 0 ? 0 : 1;
        final ub = AlertLive.instance.unreadOf(b['id'] as String) > 0 ? 0 : 1;
        if (ua != ub) return ua.compareTo(ub);
        final s = (_level(a) == 'red' ? 0 : 1)
            .compareTo(_level(b) == 'red' ? 0 : 1);
        return s != 0
            ? s
            : (b['created_at'] as String).compareTo(a['created_at'] as String);
      });

  /// En qué parte de la tarjeta va: una sola, siempre. Con el motor nuevo lo contesta el servidor (`alert_card.group`); lo
  /// que ya está con el administrador va aparte para quien no es administrador: sigue abierto, pero ya no es suyo.
  _Part _part(Map<String, dynamic> a) {
    if (!widget.includeEscalated && a['reviewed_at'] == null && a['case_state'] == 'escalated') {
      return a['alert_motor_estado'] != null && _card(a).rings ? _Part.ringing : _Part.held;
    }
    if (a['alert_motor_estado'] == null) return _partOff(a);
    return switch (_card(a).serverGroup) {
      AlertGroup.actNow || AlertGroup.today => _Part.pending,
      AlertGroup.toDecide => _Part.decide,
      AlertGroup.inProgress => _Part.going,
      AlertGroup.backAlone => _Part.back,
      AlertGroup.whenPossible => _Part.maybe,
      null => _Part.done,
    };
  }

  /// Motor apagado: la regla de siempre. Por atender = sin respuesta, solo con un mensaje escrito (preguntar no es
  /// resolver), o con una contestación del guarda más nueva que la última respuesta.
  static _Part _partOff(Map<String, dynamic> a) {
    if (a['reviewed_at'] != null) return _Part.done;
    final state = a['case_state'];
    if (a['severity'] == 'yellow' && state != 'closed' && state != 'escalated' && attendSummary(a) == null) {
      return _Part.maybe;
    }
    if (state == 'escalated') return _Part.pending;
    // La app cerró sola el aviso (el guarda llegó) y falta decidir si fue falta o justificarla.
    if (a['review_pending'] == true && a['resolved_at'] != null && state == 'open') return _Part.decide;
    // Alerta de una persona (un guarda, o el SOS de quien sea): solo el cierre con resultado la saca de aquí; las respuestas rápidas la dejan en atención.
    if (_aboutPerson(a)) return state == 'closed' ? _Part.done : _Part.pending;
    // Le sigue sonando a alguien: "Entendido" solo calla el teléfono de quien lo toca.
    if (_card(a).unattended == true) return _Part.pending;
    final kind = a['response_kind'];
    if (kind == null || kind == 'text') return _Part.pending;
    final reply = DateTime.tryParse(a['guard_reply_at'] as String? ?? '');
    final at = DateTime.tryParse(a['response_at'] as String? ?? '');
    return reply != null && (at == null || reply.isAfter(at)) ? _Part.pending : _Part.done;
  }

  /// Alerta sobre una persona: se conversa y la cierra alguien. Si no, es una condición del sitio.
  static bool _aboutPerson(Map<String, dynamic> a) => alertAboutPerson(guardId: a['guard_id'], source: a['source']);

  bool _pending(Map<String, dynamic> a) => _part(a) == _Part.pending;

  /// Grupo, color y puesto según el servidor: la misma respuesta que ven administrador y monitoreo.
  static AlertCard _card(Map<String, dynamic> a) => AlertCard.parse(a['alert_card']);
  /// Lo que ya tiene el administrador, para quien no lo es: gris y quieto, salvo la roja que le sigue sonando, que va aparte
  /// y en rojo ([_Part.ringing], contrato v2 §5 y §9). Con el motor apagado, el color de siempre.
  bool _notMine(Map<String, dynamic> a) => _part(a) == _Part.held && a['alert_motor_estado'] != null;

  Color _color(Map<String, dynamic> a) => _notMine(a) ? AppColors.muted : sevColor(_level(a));

  static String _level(Map<String, dynamic> a) => _card(a).level((a['severity'] as String?) ?? 'yellow');
  static String _title(Map<String, dynamic> a) => _card(a).title((a['title'] as String?) ?? '');

  static String _since(Map<String, dynamic> a) => _card(a).sinceText(DateTime.tryParse('${a['created_at']}'));

  static AlertReturn? _ret(Map<String, dynamic> a) => AlertReturn.parse(a['alert_return_card']);

  int get pendingCount => _rows.where(_pending).length;

  late final _list = Ritmo(
    _ask,
    every: Every.notices,
    gap: Every.notices,
    clock: false,
    got: (list) {
      setState(() {
        _rows = list;
        _order();
        _load.ok();
      });
      return true;
    },
    failed: (_, __) => setState(_load.fail),
  );

  /// Pide la lista ya; si una venía en camino, sale otra al terminar. Termina cuando se pintó.
  Future<void> reload() => _list.now();

  Future<List<Map<String, dynamic>>> _ask() async {
    final engine = await AlertEngine.load();
    final since = DateTime.now().toUtc().subtract(const Duration(days: 7)).toIso8601String();
    var q = supabase
        .from('alerts')
        .select(
            'id, site_id, post_id, guard_id, source, severity, title, detail, created_at, response_kind, response_name, '
            'response_note, response_at, guard_reply_at, resolved_at, resolved_name, resolved_note, reviewed_at, review_note, '
            'case_state, case_outcome, fault_type, review_pending, suggested_fault, escalated_auto, escalated_at, closed_name, closed_role, cover_shift, $attendColumns, sites(name), alert_card, alert_view_role'
            '${engine ? ', alert_motor_estado, alert_return_card' : ''}');
    // Motor nuevo: lo abierto cuenta hasta cerrarse (sin ventana de 7 días; contrato v2 §9).
    q = engine
        ? q.or('and(or($attendOrFilter),created_at.gte.$since),case_state.in.(open,escalated)')
        : q.or(attendOrFilter).gte('created_at', since);
    if (widget.siteId != null) q = q.eq('site_id', widget.siteId!);
    final rows = await q.primeroLoMasNuevo('created_at').limit(80);
    final cut = DateTime.now().subtract(const Duration(hours: 48));
    return <Map<String, dynamic>>[
      for (final r in rows)
        if (_part(r) != _Part.done ||
            r['case_state'] == 'escalated' ||
            (DateTime.tryParse(r['created_at'] as String? ?? '')
                    ?.isAfter(cut) ??
                false))
          Map<String, dynamic>.from(r),
    ];
  }

  Future<void> _respond(Map<String, dynamic> a, String kind, {String? note}) async {
    final id = a['id'] as String;
    setState(() => _busy.add(id));
    try {
      final r = await supabase.rpc('alert_respond',
          params: {'p_alert_id': id, 'p_kind': kind, 'p_note': note});
      if (mounted) toast(context, (r is Map ? r['message'] as String? : null) ?? 'Queda anotado que usted la vio.');
      await reload();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted)
        toast(context,
            'No se envió: ${e is PostgrestException ? e.message : 'revise su conexión'}');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  /// Detalle y acciones en una hoja que sube desde abajo: la lista queda corta.
  Future<void> _open(Map<String, dynamic> a) async {
    // La fila llegó sin el hecho (la app la tenía de antes de actualizar): se vuelve a pedir antes de ofrecer nada.
    if (alertNeedsCover(a) == null && widget.testRows == null) {
      await reload();
      if (!mounted) return;
      a = _rows.firstWhere((r) => r['id'] == a['id'], orElse: () => a);
    }
    NativeAlarm.seen(a['id'] as String);
    final red = _level(a) == 'red' && !_notMine(a);
    final color = _color(a);
    final site = (a['sites'] as Map?)?['name'] as String?;
    final siteId = a['site_id'] as String?;
    final resp = a['response_kind'] as String?;
    final role = alertRole(a);
    final person = _aboutPerson(a);
    final take = AlertTake.of(a);
    if (person) {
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
                  [if (site != null) site, _since(a)]
                      .join(' · '),
                  style: const TextStyle(color: AppColors.muted)),
              if (_card(a).quiet case final quiet?) Text(quiet, style: const TextStyle(fontWeight: FontWeight.w700)),
              if ((a['detail'] as String?)?.isNotEmpty == true) ...[
                const SizedBox(height: 10),
                Text(a['detail'] as String,
                    style: const TextStyle(fontSize: 15)),
              ],
              if (!person && resp != null) ...[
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
              if (person) ...[
                AlertChat(
                  alertId: a['id'] as String,
                  canAct: true,
                  onChanged: () {
                    reload();
                    widget.onChanged?.call();
                  },
                ),
              ] else ...[
                attendCard(a, onWait: () => Navigator.pop(ctx, 'wait')),
                if (switch (alertNeedsCover(a)) {
                      true => alertPostHint(a),
                      false => 'Esta alerta es del sitio, no de un guarda: se cierra sola cuando se corrige.',
                      null => 'Esta alerta es del sitio, no de un guarda.',
                    }
                    case final hint?) ...[
                  Text(hint, style: const TextStyle(color: AppColors.muted)),
                  const SizedBox(height: 10),
                ],
                // Puesto sin guarda (p. ej. quien lo cubría tocó "Me voy"): se resuelve poniendo a alguien, igual que en la conversación.
                if (alertOffersCover(a, role))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AlertCoverButton(wide: true, role: role, onPressed: () => Navigator.pop(ctx, 'cover')),
                  ),
                // Ya va alguien en camino: no se ofrece cubrir, solo cambiar a quien va (pide confirmar con el nombre).
                if (alertOffersReplace(a, role))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: AlertReplaceButton(wide: true, onPressed: () => Navigator.pop(ctx, 'cover')),
                  ),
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
                // Monitoreo atiende a distancia: no va en persona.
                if (role != 'monitor' && alertNeedsPresence(a) && alertNeedsCover(a) == false && !(take?.covering ?? false) && !const {TakePhase.onSite, TakePhase.covered}.contains(take?.phase)) ...[
                  if (take?.phase != TakePhase.going)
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
                if (resp == null || take?.phase == TakePhase.late)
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
    if (action == 'cover' || action == 'wait') {
      final w = take?.who;
      final waited = action == 'wait' && w?.id != null && a['cover_shift'] is String
          ? await showCoverWait(context,
              shiftId: a['cover_shift'] as String, userId: w!.id!, name: w.name, until: w.until, asked: w.asked, moved: w.moved, deciding: true)
          : CoverWait.other;
      if (waited == CoverWait.none || !mounted) return;
      final ok = waited == CoverWait.saved || await coverFromAlert(context, a);
      if (ok) {
        await reload();
        widget.onChanged?.call();
      }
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
        final r = await supabase.rpc('alert_respond', params: {
          'p_alert_id': id,
          'p_kind': 'on_way',
          'p_eta': eta.toUtc().toIso8601String(),
        });
        if (mounted) toast(context, (r is Map ? r['message'] as String? : null) ?? 'En camino. Marque "Llegué al sitio" al llegar.');
        await reload();
        widget.onChanged?.call();
      } catch (e) {
        if (mounted) toast(context, 'No se envió: ${e is PostgrestException ? e.message : 'revise su conexión'}');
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
    final red = _level(a) == 'red' && !_notMine(a);
    final take = attendSummary(a);
    final sender = alertCoverSender(a);
    final ret = _ret(a);
    final back = _card(a).serverGroup == AlertGroup.backAlone;
    final color = done || back ? AppColors.muted : _color(a);
    final id = a['id'] as String;
    final site = (a['sites'] as Map?)?['name'] as String?;
    final sub = [
      if (widget.siteId == null && site != null) site,
      _since(a),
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
                              : take != null
                                  ? '$sub · $take${sender == null ? '' : ' · lo mandó $sender'}'
                              : a['case_state'] == 'escalated'
                                  ? '$sub · ${a['escalated_auto'] == true && ret?.needsPerson != true ? 'Con el administrador' : 'Pasada al administrador'} desde ${_hm(a['escalated_at'] as String?)}'
                                  : a['review_pending'] == true
                                      ? '$sub · Por revisar: ${faultLabel(a['suggested_fault'] as String?)}'
                              : done && resp != null
                                  ? '$sub · ${_respLabel[resp] ?? resp} (${a['response_name'] ?? ''})'
                                  : done
                                      ? '$sub · Cerrada'
                                      : (unread > 0
                                          ? '$sub · ${a['guard_id'] != null ? 'El guarda respondió' : 'Mensaje nuevo'}'
                                          : (a['guard_id'] != null && resp != null ? '$sub · En atención' : sub)),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.muted, fontSize: 13),
                        ),
                        if (!done && _card(a).quiet != null)
                          Text(_card(a).quiet!, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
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
    super.build(context);
    List<Map<String, dynamic>> of(_Part p) => [for (final a in _rows) if (_part(a) == p) a];
    final pending = of(_Part.pending), ringing = of(_Part.ringing), held = of(_Part.held), decide = of(_Part.decide), maybe = of(_Part.maybe);
    final going = of(_Part.going), back = of(_Part.back), done = of(_Part.done);
    final empty = emptyPendingText(
        held: held.length, decide: decide.length, back: back.length, going: going.length, ringing: ringing.length,
        posts: widget.posts, manySites: widget.siteId == null);
    final nothingOpen = ringing.isEmpty && held.isEmpty && decide.isEmpty && back.isEmpty && going.isEmpty;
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
            if (_load.failed) ...[
              StaleStrip.card(since: _load.at, onRetry: reload),
              const SizedBox(height: 8),
            ],
            if (_load.waiting || pending.isEmpty && nothingOpen && _load.good && widget.postsWaiting)
              const LinearProgressIndicator()
            else if (pending.isEmpty) ...[
              // Sin una carga buena no se dice "nada por atender": no se sabe.
              if (_load.good) Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  // Nunca "todo atendido" si queda algo abierto, aunque ya esté en manos del administrador.
                  Icon(
                      empty == kAllAttended
                          ? Icons.verified_rounded
                          : Icons.info_outline_rounded,
                      color: ringing.isNotEmpty
                          ? AppColors.danger
                          : decide.isNotEmpty
                          ? _color(decide.first)
                          : held.any((a) => !_notMine(a)) || nothingOpen && worstOf(widget.posts ?? const []) == SiteLevel.red
                              ? AppColors.danger
                              : empty == kAllAttended
                                  ? kOk
                                  : AppColors.muted),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(empty,
                          style: const TextStyle(fontWeight: FontWeight.w600))),
                ]),
              ),
            ] else ...[
              for (final a in _visible(pending)) _tile(a, done: false),
              if (pending.length > _visible(pending).length || _showAll)
                _moreButton(pending),
            ],
            if (ringing.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('$kRingingTitle (${ringing.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.danger)),
              const SizedBox(height: 2),
              const Text(kRingingHint, style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final a in ringing) _tile(a, done: false),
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
