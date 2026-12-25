import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../alerts/alert_about.dart';
import '../../alerts/alert_card.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/alert_live.dart';
import '../../panic/panic_alarm_rows.dart' show panicIsOwn;
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart' show agoFrom;
import '../admin/admin_ui.dart' show toast, kOk;
import 'alert_attend.dart';
import 'call_confirm.dart';
import 'alert_cover.dart';
import 'case_panel.dart';
import '../supervisor/cover_arrive.dart' show CoverArriveAction, coverArrive, coverButtonHere, coverHintFor;
import 'site_data.dart' show kOrange, kYellow;
import 'site_location.dart' show LocationButton, SiteLocationButton;
import '../../util/clock.dart';
import '../../util/run_once.dart';

/// Conversación de una alerta de un guarda, como un chat. La misma pantalla la usan el supervisor,
/// la administración y monitoreo (y es el mismo modelo que ve el guarda): burbujas grandes por
/// persona con su rol, los mensajes nuevos marcados, escribir abajo con respuestas rápidas y
/// "Marcar resuelta".

class _Role {
  const _Role(this.label, this.color, this.bg);
  final String label;
  final Color color;
  final Color bg;
}

const _roles = {
  'supervisor': _Role('Supervisor', Color(0xFF1555A8), Color(0xFFE3F2FD)),
  'staff': _Role('Supervisión', Color(0xFF1555A8), Color(0xFFE3F2FD)),
  'admin': _Role('Administración', Color(0xFF6A1B9A), Color(0xFFF3E5F5)),
  'monitor': _Role('Monitoreo', Color(0xFF00695C), Color(0xFFE0F2F1)),
  'guard': _Role('Guarda', Color(0xFF8A5A00), Color(0xFFFFF3E0)),
  'system': _Role('Sistema', Color(0xFF455A64), Color(0xFFECEFF1)),
};

const _quick = {
  'ack': 'Entendido',
  'on_way': 'Voy en camino',
  'calling': 'Lo llamo ahora',
  'help': 'Envío apoyo',
};

String chatTime(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final t = timeOf(d);
  if (d.year == now.year && d.month == now.month && d.day == now.day) return 'hoy $t';
  return '${two(d.day)}/${two(d.month)} $t';
}

/// Una burbuja del chat. [isNew] = mensaje que la persona aún no había leído; [mine] = lo escribió ella.
Widget alertChatBubble(BuildContext context, Map<String, dynamic> m,
    {required bool last, required bool isNew, required bool mine, PhotoLink? photo}) {
  final role = (m['author_role'] as String?) ?? 'staff';
  final info = _roles[role] ?? _roles['staff']!;
  final label = mine ? 'Yo · ${info.label}' : '${info.label}${m['author_name'] != null ? ' · ${m['author_name']}' : ''}';
  if (m['kind'] == 'resolved') {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFC8E6C9),
        borderRadius: BorderRadius.circular(16),
        border: last ? Border.all(color: kOk, width: 3) : null,
      ),
      child: Row(children: [
        const Icon(Icons.check_circle_rounded, color: kOk, size: 26),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            '${m['body']}\n$label · ${chatTime(m['created_at'] as String?)}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
      ]),
    );
  }
  return Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.85),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: info.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: info.color, width: (last || isNew) ? 3 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(label, style: TextStyle(color: info.color, fontWeight: FontWeight.w800, fontSize: 14)),
          ),
          if (isNew) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.danger, borderRadius: BorderRadius.circular(10)),
              child: const Text('NUEVO',
                  style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
          ],
        ]),
        const SizedBox(height: 4),
        Text(m['body'] as String? ?? '', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        if (m['kind'] == 'photo_done' && photo != null) ...[
          const SizedBox(height: 8),
          _photoThumb(context, photo),
        ],
        const SizedBox(height: 4),
        Text(chatTime(m['created_at'] as String?), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      ]),
    ),
  );
}

/// La foto que mandó el guarda para un pedido de foto: enlace firmado o la razón de por qué no se ve.
class PhotoLink {
  const PhotoLink({this.url, this.note});
  final String? url;
  final String? note;
}

/// Busca la foto de un pedido de foto (alerta con source = 'photo'). La foto vive en el depósito
/// `photo_reports` y su ruta está en photo_tasks (no en alerts.photo_path, que es de las fotos de
/// incidente): por eso antes el expediente decía "Foto enviada" y no la mostraba.
Future<PhotoLink?> loadRequestPhoto(Map<String, dynamic>? a) async {
  if (a == null || a['source'] != 'photo' || a['source_id'] == null) return null;
  final id = a['source_id'] as String;
  // Ruta con la que el guarda la sube (empresa/sitio/pedido.jpg). Monitoreo y cliente no leen photo_tasks,
  // pero el depósito sí les deja ver la foto que ellos pidieron.
  var path = '${a['company_id']}/${a['site_id']}/$id.jpg';
  try {
    final t = await supabase.from('photo_tasks').select('photo_path, photo_deleted_at').eq('id', id).maybeSingle();
    if (t != null) {
      if (t['photo_deleted_at'] != null) return const PhotoLink(note: 'La foto ya se borró por el tiempo de guardado.');
      final pp = t['photo_path'] as String?;
      if (pp == null) return const PhotoLink(note: 'La foto todavía no llega al servidor.');
      path = pp;
    }
  } catch (_) {
    // Sin esa consulta se prueba con la ruta de siempre: si tampoco abre, abajo se dice.
  }
  try {
    final url = await supabase.storage.from('photo_reports').createSignedUrl(path, 3600);
    return PhotoLink(url: url);
  } catch (_) {
    return const PhotoLink(note: 'No se pudo cargar la foto ahora. Vuelva a abrir el caso.');
  }
}

Widget _photoThumb(BuildContext context, PhotoLink p) {
  final url = p.url;
  if (url == null) return Text(p.note ?? 'Sin foto.', style: const TextStyle(color: AppColors.muted, fontSize: 15));
  return GestureDetector(
    onTap: () => showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(12),
        child: Stack(children: [
          InteractiveViewer(child: Image.network(url, fit: BoxFit.contain)),
          Positioned(
            top: 4,
            right: 4,
            child: IconButton.filled(
                tooltip: 'Cerrar', onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close_rounded)),
          ),
        ]),
      ),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(url,
            height: 220,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) =>
                const Text('No se pudo cargar la foto.', style: TextStyle(color: AppColors.muted))),
      ),
      const SizedBox(height: 4),
      const Text('Toque la foto para verla grande', style: TextStyle(color: AppColors.muted, fontSize: 13)),
    ]),
  );
}

/// Alguien respondió algo ("Entendido", un mensaje) pero nadie se ha comprometido con hora: la alerta sigue subiendo.
const kSeenNotTaken = 'Vista, sin tomar';

Widget alertStatusPill(Map<String, dynamic>? alert, {AlertReturn? back}) {
  final state = alert?['case_state'] as String?;
  final resolved = state == 'closed' || (state == null && alert?['resolved_at'] != null);
  // Lo dice el servidor: ni una nota del sistema ni lo que escribe quien pidió auxilio cuentan como respuesta.
  // Responder no es comprometerse: quien se compromete con hora sale antes, por attend_state o cover_state.
  final seen = alert?['first_response_at'] != null;
  final cover = alert?['cover_state'] as String?;
  final (String, Color) s = resolved
      ? (alert?['case_outcome'] == 'fault' ? ('Cerrada · Falta', AppColors.danger) : ('Cerrada', kOk))
      : back?.hold == true
      ? ('Volvió sola', AppColors.muted)
      : cover == 'en_camino'
      ? ('En camino', kYellow)
      : cover == 'cubierto'
      ? ('Cubierto', kOk)
      : cover == 'tarde'
      ? ('No llegó a la hora', AppColors.danger)
      : alert?['attend_state'] == 'en_camino'
      ? ('En camino', kYellow)
      : alert?['attend_state'] == 'a_distancia'
      ? ('Lo atienden a distancia', kYellow)
      : alert?['attend_state'] == 'en_sitio'
      ? ('En el sitio', kYellow)
      : alert?['attend_state'] == 'tomada'
      ? ('Tomada', kYellow)
      : alert?['attend_state'] == 'tarde'
      ? ('Volvió a rojo', AppColors.danger)
      : state == 'escalated'
          ? ('Escalada', kOrange)
          : alert?['review_pending'] == true
              ? ('Por revisar', kOrange)
              : seen
              ? (kSeenNotTaken, kOrange)
              : ('Sin atender', AppColors.danger);
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: s.$2.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
    child: Text(s.$1, style: TextStyle(color: s.$2, fontWeight: FontWeight.w800, fontSize: 13)),
  );
}

String _hmLocal(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return '';
  return timeOf(d);
}

/// Tarjeta "quién va a cubrir y cuándo llega" de una alerta con cobertura. Con [onArrive], quien cubre
/// ve el botón "Llegué al sitio" (solo en la app del teléfono; la llegada también se marca sola).
Widget alertCoverCard(Map<String, dynamic>? a, {VoidCallback? onArrive, bool busy = false}) {
  final st = a?['cover_state'] as String?;
  if (st == null || a?['resolved_at'] != null) return const SizedBox.shrink();
  final name = (a?['cover_name'] as String?) ?? 'Alguien';
  final eta = _hmLocal(a?['cover_eta'] as String?);
  final (IconData, Color, String) v = st == 'cubierto'
      ? (Icons.verified_rounded, kOk, 'Cubierto: $name ya está en el sitio. La emergencia está resuelta; el administrador decide el resultado del caso.')
      : st == 'tarde'
          ? (Icons.warning_amber_rounded, AppColors.danger,
              '$name dijo que iba a cubrir y no ha llegado al sitio${eta.isEmpty ? '' : ' a las $eta'}. El puesto puede estar sin guarda.')
          : (Icons.directions_walk_rounded, kYellow, '$name va en camino a cubrir el puesto${eta.isEmpty ? '' : ' · llega a las $eta'}.');
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: v.$2.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: v.$2),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(v.$1, color: v.$2),
        const SizedBox(width: 10),
        Expanded(child: Text(v.$3, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
      ]),
      if (onArrive != null && st != 'cubierto') ...[
        const SizedBox(height: 10),
        if (coverButtonHere)
          CoverArriveAction(
            shiftId: '${a?['cover_shift']}',
            siteId: a?['site_id'] as String?,
            builder: (label, _) => FilledButton(onPressed: busy ? null : onArrive, child: Text(label)),
          )
        else
          Text(coverHintFor(a?['site_id'] as String?)),
      ],
    ]),
  );
}

/// Abre la conversación completa de una alerta (pantalla propia, con el teclado abajo).
Future<void> openAlertChat(BuildContext context, String alertId, {String? title, String? site, VoidCallback? onChanged}) {
  return Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => AlertChatPage(alertId: alertId, title: title, site: site, onChanged: onChanged),
  ));
}

/// Se conversa y la cierra una persona (guarda, o el SOS de quien sea): regla en `alert_about.dart`.
bool _aboutPerson(Map<String, dynamic>? a) => a != null && alertAboutPerson(guardId: a['guard_id'], source: a['source']);

/// Vista corta (solo lectura) de la conversación, para el historial y la hoja del administrador.
/// Con [canAct] muestra el botón que abre la conversación completa para responder.
class AlertChat extends StatefulWidget {
  const AlertChat({super.key, required this.alertId, this.canAct = false, this.onChanged, this.title, this.site});
  final String alertId;
  final bool canAct;
  final VoidCallback? onChanged;
  final String? title;
  final String? site;

  @override
  State<AlertChat> createState() => _AlertChatState();
}

class _AlertChatState extends State<AlertChat> {

  PhotoLink? _photo; // foto del pedido de foto (si la alerta es un pedido y el guarda ya la mandó)
  bool _photoAsked = false;

  void _askPhoto() {
    if (_photoAsked || !_msgs.any((m) => m['kind'] == 'photo_done')) return;
    _photoAsked = true;
    loadRequestPhoto(_alert).then((p) {
      if (!mounted) return;
      // Sin enlace (sin señal o aún subiendo): se vuelve a intentar en la próxima recarga.
      if (p?.url == null) _photoAsked = false;
      setState(() => _photo = p);
    });
  }
  Map<String, dynamic>? _alert;
  List<Map<String, dynamic>> _msgs = [];
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final a = await supabase
          .from('alerts')
          .select('id, title, guard_id, first_response_at, resolved_at, resolved_name, resolved_note, case_note, case_state, case_outcome, review_pending, company_id, site_id, post_id, source, source_id, cover_state, cover_name, cover_eta, cover_by, cover_shift, $attendColumns')
          .eq('id', widget.alertId)
          .maybeSingle();
      final rows = await supabase
          .from('alert_messages')
          .select('author_id, author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at', ascending: false)
          .limit(kHistoryRows);
      if (!mounted) return;
      setState(() {
        _alert = a == null ? null : Map<String, dynamic>.from(a);
        _msgs = [for (final r in rows.reversed) Map<String, dynamic>.from(r)];
        _state.ok();
      });
      _askPhoto();
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LoadGate.card(load: _state, what: 'conversación', onRetry: _load, builder: _body);
  }

  Widget _body(BuildContext context) {
    final me = supabase.auth.currentUser?.id;
    final resolved = _alert?['resolved_at'] != null;
    final unread = AlertLive.instance.unreadOf(widget.alertId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(children: [
          const Icon(Icons.forum_rounded, color: AppColors.navy, size: 20),
          const SizedBox(width: 6),
          const Expanded(child: Text('Conversación', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          alertStatusPill(_alert),
        ]),
        const SizedBox(height: 8),
        alertCoverCard(_alert),
        attendCard(_alert),
        if (_msgs.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: NoneText('Todavía nadie ha respondido esta alerta.'),
          ),
        for (var i = 0; i < _msgs.length; i++)
          alertChatBubble(context, _msgs[i],
              last: i == _msgs.length - 1, isNew: false, mine: me != null && _msgs[i]['author_id'] == me, photo: _photo),
        if (widget.canAct && _aboutPerson(_alert)) ...[
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
                minimumSize: const Size(0, 50), backgroundColor: unread > 0 ? AppColors.danger : null),
            onPressed: () async {
              await openAlertChat(context, widget.alertId, title: widget.title, site: widget.site, onChanged: widget.onChanged);
              if (mounted) _load();
            },
            icon: Icon(resolved ? Icons.forum_rounded : Icons.reply_rounded),
            label: Text(unread > 0
                ? 'Abrir y responder ($unread nuevo${unread == 1 ? '' : 's'})'
                : (resolved ? 'Abrir conversación' : 'Responder')),
          ),
        ],
      ],
    );
  }
}

/// Pantalla completa de la conversación: se actualiza sola cuando llega un mensaje.
class AlertChatPage extends StatefulWidget {
  const AlertChatPage({super.key, required this.alertId, this.title, this.site, this.onChanged});
  final String alertId;
  final String? title;
  final String? site;
  final VoidCallback? onChanged;

  @override
  State<AlertChatPage> createState() => _AlertChatPageState();
}

class _AlertChatPageState extends State<AlertChatPage> {

  PhotoLink? _photo; // foto del pedido de foto (si la alerta es un pedido y el guarda ya la mandó)
  bool _photoAsked = false;

  void _askPhoto() {
    if (_photoAsked || !_msgs.any((m) => m['kind'] == 'photo_done')) return;
    _photoAsked = true;
    loadRequestPhoto(_alert).then((p) {
      if (!mounted) return;
      // Sin enlace (sin señal o aún subiendo): se vuelve a intentar en la próxima recarga.
      if (p?.url == null) _photoAsked = false;
      setState(() => _photo = p);
    });
  }
  Map<String, dynamic>? _alert;
  Map<String, dynamic>? _loc; // última ubicación, batería y teléfono del guarda de la alerta
  bool _locAsked = false;
  final LoadState _locState = LoadState();
  final LoadState _senderState = LoadState();
  bool? _ownPanic; // ¿este pánico lo envió quien mira? null = todavía no se sabe (no se ofrecen respuestas rápidas)
  AlertReturn? _return; // la causa terminó sola: duración y respuesta (lo carga el expediente)
  List<Map<String, dynamic>> _msgs = [];
  final LoadState _state = LoadState();
  bool _busy = false;
  DateTime? _cut; // lo leído antes de abrir: lo posterior de otros se marca NUEVO
  bool _cutSet = false;
  RealtimeChannel? _channel;
  Timer? _poll;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  String _role = 'other';

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _load());
    try {
      _channel = supabase
          .channel('alert-chat-${widget.alertId}-${DateTime.now().microsecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'alert_messages',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'alert_id', value: widget.alertId),
            callback: (_) => _load(),
          )
          .subscribe();
    } catch (_) {
      // El sondeo cada 10 segundos lo cubre.
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final me = supabase.auth.currentUser?.id;
      // Hasta dónde leí, la alerta y sus mensajes se piden a la vez (antes, uno tras otro).
      final readF = _cutSet || me == null
          ? null
          : runOnce(supabase
              .from('alert_staff_reads')
              .select('read_at')
              .eq('alert_id', widget.alertId)
              .eq('user_id', me)
              .maybeSingle());
      final aF = runOnce(supabase
          .from('alerts')
          .select('id, title, guard_id, first_response_at, resolved_at, resolved_name, resolved_note, case_note, case_state, case_outcome, review_pending, company_id, site_id, post_id, source, source_id, cover_state, cover_name, cover_eta, cover_by, cover_shift, $attendColumns, sites(name), alert_card')
          .eq('id', widget.alertId)
          .maybeSingle());
      final rowsF = runOnce(supabase
          .from('alert_messages')
          .select('author_id, author_name, author_role, kind, body, created_at')
          .eq('alert_id', widget.alertId)
          .order('created_at', ascending: false)
          .limit(kHistoryRows));
      final roleF = currentCaseRole();
      await Future.wait<Object?>([if (readF != null) readF, aF, rowsF, roleF]);
      final role = await roleF;
      if (readF != null) {
        _cut = DateTime.tryParse(((await readF)?['read_at'] as String?) ?? '');
        _cutSet = true;
      }
      final a = await aF;
      final rows = await rowsF;
      if (!mounted) return;
      if (!_locAsked && a?['guard_id'] != null) {
        _locAsked = true;
        unawaited(_loadGuardLocation());
      }
      if (_ownPanic == null && a?['source'] == 'panic' && a?['guard_id'] == null) unawaited(_loadPanicSender(a!['source_id']));
      final grew = rows.length != _msgs.length;
      setState(() {
        _role = role;
        _alert = a == null ? null : Map<String, dynamic>.from(a);
        _msgs = [for (final r in rows.reversed) Map<String, dynamic>.from(r)];
        _state.ok();
      });
      _askPhoto();
      if (grew) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_scroll.hasClients) _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        });
      }
      // La conversación está abierta: queda leída para esta persona.
      try {
        await supabase.rpc('alert_mark_seen', params: {'p_alert_id': widget.alertId});
        AlertLive.instance.refresh();
        // Pedido de foto: verla cierra el caso ("Foto recibida y vista"). Se muestra al momento, sin
        // esperar la próxima recarga, para no dejar botones ni una etiqueta vieja en un caso ya cerrado (#39/#40).
        if (a?['source'] == 'photo' && a?['case_state'] != 'closed') {
          final again = await supabase
              .from('alerts')
              .select('id, title, guard_id, first_response_at, resolved_at, resolved_name, resolved_note, case_note, case_state, case_outcome, review_pending, company_id, site_id, post_id, source, source_id, cover_state, cover_name, cover_eta, cover_by, cover_shift, $attendColumns, sites(name), alert_card')
              .eq('id', widget.alertId)
              .maybeSingle();
          if (mounted && again != null) setState(() => _alert = Map<String, dynamic>.from(again));
        }
      } catch (_) {}
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  /// Quien pide auxilio no es su propia ayuda: el servidor le rechaza "Entendido" y demás, así que no se le ofrecen.
  Future<void> _loadPanicSender(Object? eventId) async {
    if (eventId == null) return;
    try {
      final e = await supabase.from('panic_events').select('sender_id').eq('id', eventId).maybeSingle();
      if (!mounted) return;
      setState(() {
        if (e != null) _ownPanic = panicIsOwn(e, supabase.auth.currentUser?.id);
        _senderState.ok();
      });
    } catch (_) {
      if (mounted) setState(_senderState.fail); // la próxima recarga vuelve a preguntar; escribir sí se puede
    }
  }

  /// Respuestas rápidas que se ofrecen. El SOS sin guarda solo lleva "Entendido": las demás prometen algo que por aquí
  /// no pasa (ir en camino se marca en la alarma, que es la que calla la sirena y le avisa a quien pidió ayuda).
  Iterable<MapEntry<String, String>> _quickFor(Map<String, dynamic>? a) {
    if (a?['guard_id'] != null) return _quick.entries;
    return _ownPanic == false ? _quick.entries.where((e) => e.key == 'ack') : const [];
  }

  Future<void> _loadGuardLocation() async {
    try {
      final r = await supabase.rpc('alert_guard_location', params: {'p_alert_id': widget.alertId});
      if (!mounted) return;
      setState(() {
        if (r is List && r.isNotEmpty) _loc = Map<String, dynamic>.from(r.first as Map);
        _locState.ok();
      });
    } on PostgrestException catch (e) {
      // Quien no atiende esta alerta no ve la ubicación: no le falta nada.
      if (mounted && e.code != '42501') setState(_locState.fail);
    } catch (_) {
      if (mounted) setState(_locState.fail);
    }
  }

  Future<void> _callGuard(String phone) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      if (mounted) toast(context, 'Llame al $phone');
    }
  }

  Future<void> _alertArrive() async {
    setState(() => _busy = true);
    try {
      await alertArrive(context, widget.alertId);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
    widget.onChanged?.call();
  }

  /// "Hablé con él: está en el puesto": en "Sin señales" pregunta por qué no reporta y cuánto se espera.
  Future<void> _callConfirm() async {
    if (!alertAsksCallReason(_alert)) return _respond('call_ok');
    final r = await askCallReason(context);
    if (r != null && mounted) await _respond(r.kind, note: r.note, eta: r.eta);
  }

  Future<void> _respond(String kind, {String? note, DateTime? eta}) async {
    // "Voy en camino" es un compromiso: siempre lleva hora. Sin hora no frena nada.
    if (kind == 'on_way' && _role != 'monitor' && _alert?['cover_state'] == null) {
      eta = await askArrivalEta(context, presence: alertNeedsPresence(_alert));
      if (eta == null) return;
    }
    setState(() => _busy = true);
    try {
      await supabase.rpc('alert_respond', params: {
        'p_alert_id': widget.alertId,
        'p_kind': kind,
        'p_note': note,
        if (eta != null) 'p_eta': eta.toUtc().toIso8601String(),
      });
      _text.clear();
      // Que nadie crea que con esto ya la atendió: solo un compromiso con hora la frena.
      if (mounted && (const ['ack', 'calling', 'help'].contains(kind) || (kind == 'on_way' && _role == 'monitor'))) {
        toast(context, 'Queda anotado. La alerta sigue sonando a los demás y sigue subiendo hasta que alguien se comprometa con hora.');
      }
      await _load();
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) toast(context, 'No se envió: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _arrive(String shiftId) async {
    setState(() => _busy = true);
    try {
      await coverArrive(context, shiftId, siteId: _alert?['site_id'] as String?);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
    widget.onChanged?.call();
  }

  /// "Voy a cubrir": el mismo flujo de cubrir turno (en camino, hora estimada y llegada que se marca sola).
  Future<void> _cover() async {
    final a = _alert;
    if (a == null || a['site_id'] is! String) return;
    setState(() => _busy = true);
    try {
      final ok = await coverFromAlert(context, a);
      if (ok) {
        await _load();
        widget.onChanged?.call();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changed() {
    _load();
    widget.onChanged?.call();
  }

  static String _closeNote(Map<String, dynamic>? a) =>
      ((a?['case_note'] as String?) ?? (a?['resolved_note'] as String?) ?? '').trim();

  bool _isNew(Map<String, dynamic> m, String? me) {
    if (m['author_id'] == me) return false;
    // Caso cerrado: nada queda "NUEVO" (#39).
    if (_alert?['case_state'] == 'closed' || _alert?['resolved_at'] != null) return false;
    final at = DateTime.tryParse((m['created_at'] as String?) ?? '');
    if (at == null) return false;
    return _cut == null || at.isAfter(_cut!);
  }

  @override
  Widget build(BuildContext context) {
    final a = _alert;
    final site = widget.site ?? (a?['sites'] as Map?)?['name'] as String?;
    final title = widget.title ?? (a == null ? 'Alerta' : AlertCard.parse(a['alert_card']).title((a['title'] as String?) ?? 'Alerta'));
    final resolved = a?['case_state'] == 'closed' || a?['resolved_at'] != null;
    final me = supabase.auth.currentUser?.id;
    Widget body(BuildContext context) {
      final firstNew = _msgs.indexWhere((m) => _isNew(m, me));
      return ListView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        children: [
          Text(_return == null ? title : '$title · ${_return!.duration}',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.2)),
          const SizedBox(height: 6),
          Align(alignment: Alignment.centerLeft, child: alertStatusPill(a, back: _return)),
          // Lo primero que se lee: si lo que dijo el guarda coincide con lo que registró el teléfono.
          if (_return != null) AlertReturnCard(info: _return!),
          const SizedBox(height: 12),
          if (_senderState.failed) ...[
            StaleStrip.card(since: _senderState.at, what: 'quién envió este SOS', onRetry: () => _loadPanicSender(a?['source_id'])),
            const SizedBox(height: 8),
          ],
          if (_locState.failed) ...[
            StaleStrip.card(since: _locState.at, what: 'teléfono y ubicación del guarda', onRetry: _loadGuardLocation),
            const SizedBox(height: 8),
          ],
          if (_loc?['phone'] is String && (_loc!['phone'] as String).isNotEmpty) ...[
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: () => _callGuard(_loc!['phone'] as String),
              icon: const Icon(Icons.phone_rounded),
              label: Text('Llamar al guarda · ${_loc?['guard_name'] ?? ''}'.trim()),
            ),
            const SizedBox(height: 8),
          ],
          // La última ubicación del guarda solo dice algo mientras la alerta sigue abierta; si no, la del sitio.
          if (!resolved && a?['source'] == 'presence' && _loc?['lat'] is num && _loc?['lng'] is num) ...[
            LocationButton(lat: (_loc!['lat'] as num).toDouble(), lng: (_loc!['lng'] as num).toDouble()),
            const SizedBox(height: 4),
            Text(
                'Última del guarda${_loc?['beat_at'] is String ? ' · ${agoFrom(DateTime.tryParse(_loc!['beat_at'] as String))}' : ''}'
                '${_loc?['battery_pct'] is num ? ' · batería ${_loc!['battery_pct']}%' : ''}',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppColors.muted)),
          ] else if (a?['site_id'] is String)
            SiteLocationButton(siteId: a!['site_id'] as String),
          const SizedBox(height: 8),
          alertCoverCard(a,
              busy: _busy,
              onArrive: a?['cover_by'] != null && a?['cover_by'] == me && a?['cover_shift'] is String
                  ? () => _arrive(a!['cover_shift'] as String)
                  : null),
          attendCard(a,
              busy: _busy,
              onArrive: _role != 'monitor' && a?['cover_state'] == null && alertNeedsPresence(a) ? _alertArrive : null),
          CasePanel(
              // Se recarga si el caso cambia de estado (p. ej. se cerró solo al ver la foto).
              key: ValueKey('${widget.alertId}:${a?['case_state']}'),
              alertId: widget.alertId,
              onReturn: (r, _, __) {
                if (mounted) setState(() => _return = r);
              },
              onChanged: _changed),
          if (_msgs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: NoneText('Todavía nadie ha respondido esta alerta.'),
            ),
          for (var i = 0; i < _msgs.length; i++) ...[
            if (i == firstNew)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(child: Divider(color: AppColors.danger)),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text('Mensajes nuevos',
                        style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w800, fontSize: 13)),
                  ),
                  Expanded(child: Divider(color: AppColors.danger)),
                ]),
              ),
            alertChatBubble(context, _msgs[i],
                last: i == _msgs.length - 1, isNew: _isNew(_msgs[i], me), mine: me != null && _msgs[i]['author_id'] == me, photo: _photo),
          ],
          if (resolved)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                  'Este caso está cerrado'
                  '${a?['resolved_name'] is String ? ' por ${a!['resolved_name']}' : ''}'
                  '${_closeNote(a).isEmpty ? '' : ': ${_closeNote(a)}'}. '
                  'Un caso cerrado solo se cambia reabriéndolo desde administración.',
                  style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600)),
            ),
        ],
      );
    }
    final canWrite = _state.at != null && _aboutPerson(a) && !resolved;
    // "Voy a cubrir" sale según la alerta, tenga o no guarda con quien conversar.
    final canCover = _state.at != null && alertOffersCover(a, _role);
    // Con alguien en camino no se ofrece cubrir: solo cambiar a quien va (pide confirmar con el nombre).
    final canReplace = _state.at != null && alertOffersReplace(a, _role);
    return Scaffold(
      appBar: AppBar(title: Text(site ?? (a?['source'] == 'panic' && a?['site_id'] == null ? 'En ruta' : 'Conversación'))),
      body: SafeArea(
        child: Column(children: [
          Expanded(child: LoadGate(load: _state, onRetry: _load, builder: body)),
          if ((canCover || canReplace) && !canWrite)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2DED3))),
              ),
              child: canCover
                  ? AlertCoverButton(wide: true, role: _role, onPressed: _busy ? null : _cover)
                  : AlertReplaceButton(wide: true, onPressed: _busy ? null : _cover),
            ),
          if (canWrite)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: Color(0xFFE2DED3))),
              ),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    if (canCover)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: AlertCoverButton(role: _role, onPressed: _busy ? null : _cover),
                      ),
                    if (canReplace)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: AlertReplaceButton(onPressed: _busy ? null : _cover),
                      ),
                    if (_role != 'monitor' && a?['cover_state'] == null && !alertNeedsCover(a) && alertNeedsPresence(a) && a?['attend_state'] == null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          avatar: const Icon(Icons.my_location_rounded, size: 18),
                          label: const Text('Llegué al sitio', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          onPressed: _busy ? null : _alertArrive,
                        ),
                      ),
                    if (alertCanCallConfirm(a))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          key: const Key('alert-call-ok'),
                          avatar: const Icon(Icons.phone_in_talk_rounded, size: 18),
                          label: const Text('Hablé con él: está en el puesto', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          onPressed: _busy ? null : _callConfirm,
                        ),
                      ),
                    for (final e in _quickFor(a))
                      if (e.key != 'on_way' || (!alertNeedsCover(a) && _role != 'monitor'))
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ActionChip(
                          label: Text(e.value, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                          onPressed: _busy ? null : () => _respond(e.key),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 300,
                      buildCounter: (_, {required currentLength, required isFocused, maxLength}) => null,
                      style: const TextStyle(fontSize: 17),
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(hintText: a?['guard_id'] == null ? 'Escribir en el caso…' : 'Escribirle al guarda…'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    style: IconButton.styleFrom(minimumSize: const Size(52, 52)),
                    tooltip: 'Enviar',
                    onPressed: _busy
                        ? null
                        : () {
                            final t = _text.text.trim();
                            if (t.isNotEmpty) _respond('text', note: t);
                          },
                    icon: const Icon(Icons.send_rounded),
                  ),
                ]),
              ]),
            ),
        ]),
      ),
    );
  }
}
