import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgresChangeEvent, RealtimeChannel;
import 'package:url_launcher/url_launcher.dart';

import '../util/orden.dart';
import '../util/ritmo.dart';
import 'emergency_calls.dart';
import 'panic_alarm_rows.dart';
import 'panic_answer.dart';
import 'panic_lane.dart';
import 'panic_outbox.dart';
import 'panic_page.dart';
import 'panic_route_view.dart';
import 'panic_screens.dart';
import 'panic_track.dart';

import '../alerts/alert_card.dart' show AlertCard;
import '../alerts/web_alarm.dart';
import '../models/profile.dart';
import '../widgets/top_layer.dart';
import '../errors/error_reporter.dart';
import '../place.dart';
import '../push/native_alarm.dart';
import '../push/notice_router.dart';
import '../screens/monitor/beep.dart';
import '../screens/guard/readers.dart' show newId;
import 'panic_arrive_gps.dart';
import 'panic_open_banner.dart';
import '../screens/sites/alert_chat.dart' show AlertChatPage;
import '../screens/sites/case_panel.dart' show closeCaseFlow;
import '../screens/sites/site_location.dart' show LocationButton;
import '../supabase.dart';
import '../theme.dart';
import '../widgets/line_icons.dart';
import '../util/clock.dart';

final _red = PanicTone.red.fill;

/// Enlace entre el botón y la pantalla del guarda: el guarda envía por su propia cola (funciona sin señal).
class PanicContext {
  /// El guarda presionó el pánico. Sale por el carril propio del teléfono (o, sin carril, con la sesión y la cola)
  /// y [progress] se mantiene al día con lo que de verdad pasó. Devuelve false solo si la pantalla del guarda
  /// todavía no existe (no hay con qué enviarlo).
  static Future<bool> Function(String id, Place pos, ValueNotifier<PanicProgress> progress)? guardSend;

  /// "Fue un error": llega al servidor como evento (o queda en la cola). No frena el pánico ya enviado.
  static Future<void> Function(String id)? guardCancel;

  /// Números del sitio y del supervisor para la pantalla de llamadas después del pánico.
  static ({List<EmergencyNumber> local, String? supName, String? supPhone}) Function()? guardInfo;

  /// Quién manda el pánico ahora: la pantalla del guarda o, si el servidor le cerró la sesión, la de entrar.
  static void take({
    required Future<bool> Function(String id, Place pos, ValueNotifier<PanicProgress> progress) send,
    required Future<void> Function(String id) cancel,
    required ({List<EmergencyNumber> local, String? supName, String? supPhone}) Function() info,
  }) {
    guardSend = send;
    guardCancel = cancel;
    guardInfo = info;
  }

  /// La pantalla se cierra. La nueva se arma antes de que la vieja se vaya: si ya la tomó otra, no se le quita.
  static void drop(Future<bool> Function(String id, Place pos, ValueNotifier<PanicProgress> progress) send) {
    if (guardSend != send) return;
    guardSend = null;
    guardCancel = null;
    guardInfo = null;
  }
}

/// Ubicación para el pánico: no hace esperar. Máximo 1.5 s por una lectura fresca; si no, la última conocida.
Future<Place> _quickPosition() => readPlace(limit: const Duration(milliseconds: 1500), quiet: true);

String _hhmm(DateTime d) {
  final l = d.toLocal();
  return timeOf(l);
}

Future<void> _call(String phone) async {
  try {
    await launchUrl(Uri(scheme: 'tel', path: phone));
  } catch (_) {}
}

// ───────────────────────── Botón (se mantiene presionado 2 segundos) ─────────────────────────

class PanicButton extends StatefulWidget {
  const PanicButton({super.key, required this.role, this.size = 52, this.asMenuItem = false});
  final AppRole role;
  final double size;
  /// Se ve como una opción más del menú de abajo (ícono + etiqueta). Mismo gesto: mantener 2 s.
  final bool asMenuItem;

  @override
  State<PanicButton> createState() => _PanicButtonState();
}

class _PanicButtonState extends State<PanicButton> with SingleTickerProviderStateMixin {
  late final AnimationController _hold = AnimationController(vsync: this, duration: const Duration(seconds: 2))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _fired();
      if (s == AnimationStatus.dismissed) _removeCurtain();
    });
  bool _busy = false;
  Offset _origin = Offset.zero;
  bool _focused = false; // con el teclado (Tab): se dibuja un borde para saber que Enter va al SOS
  PhysicalKeyboardKey? _heldKey; // la tecla que está haciendo de dedo

  // Cortina de luz roja: sale del botón y avanza con la presión hasta cubrir toda la pantalla (Isaac, 2026-11-28).
  // Se dibuja DETRÁS del contenido (PanicCurtainLayer), no encima, para no tapar las letras.
  void _showCurtain() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    _origin = box.localToGlobal(box.size.center(Offset.zero));
    _hold.addListener(_pushCurtain);
  }

  void _pushCurtain() {
    final t = Curves.easeOut.transform(_hold.value);
    PanicCurtain.state.value = t <= 0 ? null : CurtainState(_origin, t);
  }

  void _removeCurtain() {
    _hold.removeListener(_pushCurtain);
    PanicCurtain.state.value = null;
  }

  @override
  void dispose() {
    _releaseKey();
    _hold.removeListener(_pushCurtain);
    // El botón se quita a media presión: la luz roja se apaga con él, pero en este mismo cuadro no se puede redibujar.
    if (PanicCurtain.state.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => PanicCurtain.state.value = null);
    _hold.dispose();
    super.dispose();
  }

  void _down() {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    _showCurtain();
    _hold.forward(from: 0);
  }

  void _up() {
    if (_hold.status != AnimationStatus.completed) _hold.reverse();
  }

  // Teclado (web y teclados conectados): mantener Enter o Espacio con el SOS elegido es el mismo gesto que el dedo.
  static final _keys = {LogicalKeyboardKey.enter, LogicalKeyboardKey.numpadEnter, LogicalKeyboardKey.space};

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent || !_keys.contains(e.logicalKey) || _heldKey != null) return KeyEventResult.ignored;
    _heldKey = e.physicalKey;
    FocusManager.instance.addEarlyKeyEventHandler(_whileHeld);
    _down();
    return KeyEventResult.handled;
  }

  /// Mientras la tecla siga abajo es del SOS, aunque ya se haya abierto la ventana de "fue un error": sin esto, el
  /// repetir de la tecla podría apretar un botón de esa ventana sin que nadie lo decida.
  KeyEventResult _whileHeld(KeyEvent e) {
    if (e.physicalKey != _heldKey) return KeyEventResult.ignored;
    if (e is KeyRepeatEvent) return KeyEventResult.handled;
    _releaseKey();
    _up();
    return e is KeyUpEvent ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  void _releaseKey() {
    if (_heldKey == null) return;
    _heldKey = null;
    FocusManager.instance.removeEarlyKeyEventHandler(_whileHeld);
  }

  void _onFocus(bool on) {
    // Se cambió de ventana o de control a media presión: nadie avisará que la tecla se soltó, así que no cuenta.
    if (!on && _heldKey != null) _up();
    if (mounted) setState(() => _focused = on);
  }

  Future<void> _fired() async {
    if (_busy || !mounted) return;
    _busy = true;
    HapticFeedback.heavyImpact();
    try {
      // El pánico sale AL INSTANTE al completar el gesto. Los 5 s que siguen son solo para avisar "fue un error".
      await _send();
    } finally {
      _busy = false;
      if (mounted) _hold.value = 0;
    }
  }

  Future<void> _info(NavigatorState nav, String title, String sub, {bool bad = false}) {
    return showDialog<void>(
      context: nav.context,
      builder: (ctx) => AlertDialog(
        title: Text(title, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: bad ? _red : Colors.green.shade800)),
        content: Text(sub, style: const TextStyle(fontSize: 19)),
        actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido'))],
      ),
    );
  }

  /// Quien ya completó el gesto pidió auxilio: sale aunque el botón se quite de la pantalla mientras se lee la ubicación (la
  /// preparación del teléfono se cierra sola al dar el último permiso). Por eso las ventanas cuelgan del navegador y no del botón.
  Future<void> _send() async {
    final nav = Navigator.of(context, rootNavigator: true);
    final id = newId();
    final pos = await _quickPosition();
    if (widget.role == AppRole.guard) {
      final send = PanicContext.guardSend;
      // La pantalla dice lo que de verdad pasó: "enviando" hasta que el servidor conteste o Android confirme el SMS.
      final progress = ValueNotifier(PanicProgress.start(DateTime.now()));
      final sending = send == null ? Future<bool>.value(false) : send(id, pos, progress); // sale ya: no se espera a nadie
      if (!nav.mounted) return;
      final cancelled = await showDialog<bool>(
            context: nav.context,
            barrierDismissible: false,
            barrierColor: Colors.transparent, // la luz roja de fondo se ve alrededor de la tarjeta
            builder: (_) => _CancelWindowDialog(progress: progress),
          ) ==
          true;
      final started = await sending;
      if (!nav.mounted) return;
      if (!started) {
        await _info(nav, 'No se pudo enviar', 'La app todavía estaba abriendo. Presione otra vez o llame a su supervisor.', bad: true);
        return;
      }
      if (cancelled) {
        await PanicContext.guardCancel?.call(id);
        if (nav.mounted) await _info(nav, 'Anotado: fue un error', progress.value.cancelledText);
        return;
      }
      final info = PanicContext.guardInfo?.call();
      await showEmergencyCalls(
        nav.context,
        queued: !progress.value.received,
        progress: progress,
        local: info?.local ?? const [],
        supervisorName: info?.supName,
        supervisorPhone: info?.supPhone,
        panicId: id,
      );
      return;
    }
    // Supervisor y administrador: SOS en ruta. Va por la persona, no por un sitio: no se pregunta nada.
    try {
      // Nombre de quien envía: del servidor si contesta en 3 s; si no, lo guardado (el botón sirve sin señal).
      final ctx = await PanicOutbox.context();
      // Sale al instante (con cola y, en el teléfono, SMS de respaldo); luego 5 s para marcar "fue un error".
      // La misma pantalla viva del guarda: dice lo que el servidor contestó y lo que Android confirmó, nada más.
      final progress = ValueNotifier(PanicProgress.start(DateTime.now(), onlyWhileOpen: true));
      unawaited(PanicOutbox.send(
        id: id,
        senderName: ctx.name,
        senderPhone: ctx.phone,
        pos: pos,
        progress: progress,
      ));
      if (!nav.mounted) return;
      final cancelled = await showDialog<bool>(
            context: nav.context,
            barrierDismissible: false,
            barrierColor: Colors.transparent,
            builder: (_) => _CancelWindowDialog(progress: progress),
          ) ==
          true;
      if (cancelled) {
        unawaited(PanicOutbox.cancel(id)); // ya: el SMS no debe salir mientras se espera al servidor
        if (nav.mounted) await _info(nav, 'Anotado: fue un error', progress.value.cancelledText);
        return;
      }
      if (!nav.mounted) return;
      await showEmergencyCalls(nav.context, queued: !progress.value.received, progress: progress, panicId: id);
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico');
      if (nav.mounted) await _info(nav, 'No se pudo enviar', 'Revise la señal e intente otra vez. Si es una emergencia, llame.', bad: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Pánico: mantenga presionado 2 segundos',
      child: Focus(
        onKeyEvent: _onKey,
        onFocusChange: _onFocus,
        child: Semantics(
          button: true,
          child: Container(
            foregroundDecoration: _focused && FocusManager.instance.highlightMode == FocusHighlightMode.traditional
                ? BoxDecoration(
                    border: Border.all(color: AppColors.navy, width: 3),
                    borderRadius: BorderRadius.circular(widget.asMenuItem ? 16 : widget.size / 2),
                  )
                : null,
            child: _touchArea(),
          ),
        ),
      ),
    );
  }

  Widget _touchArea() {
    return Listener(
      onPointerDown: (_) => _down(),
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      behavior: HitTestBehavior.opaque,
      child: widget.asMenuItem
          ? Padding(
              // Posiciones de la maqueta: ícono a 17 px del borde de la barra, palabra a 46 y aviso a 62.
              padding: const EdgeInsets.only(top: 17),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  LineIcon(LineIcons.sos, size: 25, color: _red),
                  const SizedBox(height: 4),
                  Text('SOS', maxLines: 1, style: TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w700, color: _red)),
                  // Si no cabe en el ancho de la opción, se encoge en vez de partirse en dos líneas.
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text('mantener 2 s', maxLines: 1, style: TextStyle(fontSize: 10, height: 1.2, fontWeight: FontWeight.w500, color: Colors.grey.shade700)),
                  ),
                ],
              ),
            )
          : AnimatedBuilder(
        animation: _hold,
        builder: (context, _) => SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: widget.size - 8,
                height: widget.size - 8,
                decoration: BoxDecoration(
                  color: _red,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2))],
                ),
                alignment: Alignment.center,
                child: const Text('SOS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              SizedBox(
                width: widget.size,
                height: widget.size,
                child: ExcludeSemantics( // si no, los lectores de pantalla lo anuncian como barra de progreso y no como botón
                  child: CircularProgressIndicator(
                    value: _hold.value,
                    strokeWidth: 4,
                    color: Colors.amber,
                    backgroundColor: Colors.transparent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CurtainState {
  const CurtainState(this.origin, this.t);
  final Offset origin; // en coordenadas de pantalla
  final double t; // 0..1
}

class PanicCurtain {
  static final ValueNotifier<CurtainState?> state = ValueNotifier(null);
}

/// Fondo de luz roja del pánico. Va como primera capa del cuerpo de la pantalla, debajo de las tarjetas y las letras.
class PanicCurtainLayer extends StatelessWidget {
  const PanicCurtainLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: ValueListenableBuilder<CurtainState?>(
          valueListenable: PanicCurtain.state,
          builder: (ctx, st, _) {
            if (st == null) return const SizedBox.shrink();
            final box = ctx.findRenderObject() as RenderBox?;
            final origin = box != null && box.hasSize ? box.globalToLocal(st.origin) : st.origin;
            return CustomPaint(painter: _CurtainPainter(origin: origin, t: st.t));
          },
        ),
      ),
    );
  }
}

class _CurtainPainter extends CustomPainter {
  _CurtainPainter({required this.origin, required this.t});
  final Offset origin;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0) return;
    // Distancia a la esquina más lejana: ahí termina de cubrir la pantalla.
    final far = [Offset.zero, Offset(size.width, 0), Offset(0, size.height), Offset(size.width, size.height)]
        .map((c) => (c - origin).distance)
        .reduce((a, b) => a > b ? a : b);
    final r = far * 1.1 * t;
    final shader = RadialGradient(
      colors: [_red.withValues(alpha: 0.62), _red.withValues(alpha: 0.5), _red.withValues(alpha: 0)],
      stops: const [0, 0.78, 1],
    ).createShader(Rect.fromCircle(center: origin, radius: r));
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _CurtainPainter old) => old.t != t || old.origin != origin;
}

/// 5 segundos para arrepentirse antes de enviar.
/// Ventana de 5 s DESPUÉS de enviado el pánico: "fue un error". Devuelve true si lo cancelan.
/// La cancelación no frena el pánico ya enviado: llega como un aviso más para que otro lo confirme.
class _CancelWindowDialog extends StatefulWidget {
  const _CancelWindowDialog({required this.progress});

  /// Cómo va el envío: el título no dice "recibido" hasta que el servidor contesta.
  final ValueListenable<PanicProgress> progress;

  @override
  State<_CancelWindowDialog> createState() => _CancelWindowDialogState();
}

class _CancelWindowDialogState extends State<_CancelWindowDialog> {
  int _left = 5;
  Timer? _t;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_left <= 1) {
        t.cancel();
        Navigator.of(context).pop(false);
      } else {
        setState(() => _left--);
      }
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: _red,
      insetPadding: const EdgeInsets.all(18),
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ValueListenableBuilder<PanicProgress>(
              valueListenable: widget.progress,
              builder: (_, p, child) => Text(p.title,
                  key: const ValueKey('panic-progress-title'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 10),
            Text('$_left',
                textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 72, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text('¿Fue un error? El pánico sale igual; se anotará que usted dice que fue un error.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: _red, minimumSize: const Size.fromHeight(64)),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('FUE UN ERROR', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Quien lo recibe: supervisor y administrador ─────────────────────────

/// Envuelve la pantalla del supervisor y del administrador: escucha los pánicos de su sitio/empresa,
/// muestra la alerta a pantalla completa con sonido y vibración, y ofrece el botón SOS.
class PanicHost extends StatefulWidget {
  const PanicHost({super.key, required this.profile, required this.child, this.showButton = true, this.testOpen, this.testMinimized = const {}});
  final Profile profile;
  final Widget child;
  final bool showButton;

  /// Solo para pruebas de diseño: pánicos ya cargados (sin servidor, sin sirena) dibujados dentro del propio widget.
  @visibleForTesting
  final List<Map<String, dynamic>>? testOpen;
  @visibleForTesting
  final Set<String> testMinimized;

  /// La hora. Las pruebas la mueven con su reloj.
  @visibleForTesting
  static DateTime Function() time = DateTime.now;

  @override
  State<PanicHost> createState() => _PanicHostState();
}

class _PanicHostState extends State<PanicHost> with WidgetsBindingObserver {
  List<Map<String, dynamic>> _open = [];
  bool _hadOpen = false; // hubo pánicos abiertos: al quedar vacío hay que apagar también la sirena y la pantalla roja nativas
  bool _loaded = false;
  final Map<String, Map<String, dynamic>> _mine = {};
  // Compañeros del sitio que dijeron "Voy" por pánico (no frena nada: solo informa). Por id de pánico.
  final Map<String, List<Map<String, dynamic>>> _peers = {};
  final Set<String> _arrived = {};
  // "Ayuda en camino" que la persona redujo con OCULTAR: queda como pastilla naranja hasta marcar la llegada.
  final Set<String> _mineHidden = {};
  bool _arriving = false;
  // Todos los pánicos abiertos de la empresa (atendidos o no): la franja roja fija de arriba.
  List<Map<String, dynamic>> _banner = [];
  // Respuesta a un botón de la pantalla de alarma. Va dentro de ella: un SnackBar queda tapado.
  ({String id, String text})? _notice;
  Timer? _alarm;
  Timer? _reshowT;
  DateTime? _firstSeen;
  // Pánicos reducidos a una pastilla roja ("Ver caso / Más opciones"): la pantalla grande no encierra a nadie.
  // Si siguen sin atender, la pantalla grande vuelve sola a los 2 min. Atender o cerrar los saca de aquí.
  final Map<String, DateTime> _minimized = {};
  static const _reshowAfter = Duration(minutes: 2);

  /// Pánicos abiertos que se muestran en pantalla grande (los reducidos no).
  List<Map<String, dynamic>> get _full => [for (final e in _open) if (!_minimized.containsKey(e['id'])) e];
  RealtimeChannel? _channel;

  /// Lo que esta persona tenía a la vista y ya no viene en la lectura: mientras se pregunta qué pasó, y después, hasta que
  /// toque ENTENDIDO, si hay algo que decirle. Por id de pánico.
  final Map<String, _LeftPanic> _left = {};
  List<_LeftPanic> _toRead({required bool big}) => [for (final x in _left.values) if (x.speaks && x.big == big) x];

  /// La pantalla grande: primero lo que suena, después lo que falta por leer, después a quién se va a ayudar.
  ({Map<String, dynamic> e, _LeftPanic? left, bool mine})? get _current {
    if (_full.isNotEmpty) return (e: _full.first, left: null, mine: false);
    for (final x in _toRead(big: true)) {
      return (e: x.row, left: x, mine: false);
    }
    for (final m in _mine.entries) {
      if (!_mineHidden.contains(m.key)) return (e: m.value, left: null, mine: true);
    }
    return null;
  }

  String? _shown; // lo último que se le dijo a Android

  /// Android baja a la barra el aviso del pánico que la app ya enseña en grande.
  void _tellShown() {
    if (widget.testOpen != null) return;
    final id = _current?.e['id'] as String?;
    if (id == _shown) return;
    _shown = id;
    unawaited(NativeAlarm.panicShown(id));
  }

  @override
  void initState() {
    super.initState();
    if (widget.testOpen != null) {
      _open = List.of(widget.testOpen!);
      for (final id in widget.testMinimized) {
        _minimized[id] = PanicHost.time();
      }
      return;
    }
    TopLayer.attach(this, _layer);
    WidgetsBinding.instance.addObserver(this);
    NoticeRouter.instance.start();
    // En la web, la página pregunta al servidor qué le toca sonar; si llega algo de un pánico, se lee la base ya
    // (con la pestaña en segundo plano el navegador frena el sondeo de 20 s).
    if (_listensOnWeb) {
      WebAlarm.instance.start();
      WebAlarm.instance.panicSignal.addListener(_onWebPanic);
      WebAlarm.instance.state.addListener(_onWebSound);
    }
    unawaited(_list.start());
    if (widget.profile.role != AppRole.monitoreo) {
      unawaited(PanicOutbox.resume());
      // Su propio SOS en ruta sigue abierto: su posición se sigue mandando (también tras recargar la página).
      unawaited(PanicTrack.resume(widget.profile.id));
      _freshContacts(force: true);
    }
    _reshowT = Timer.periodic(const Duration(seconds: 5), (_) => _reshowDue());
    try {
      _channel = supabase
          .channel('panic-${widget.profile.id}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'panic_events',
            filter: companyFilter(widget.profile.companyId),
            callback: (_) => _list.notice(),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'panic_responders',
            filter: companyFilter(widget.profile.companyId),
            callback: (_) => _peersList.notice(),
          )
          .subscribe();
    } catch (_) {
      // Si no hay conexión en vivo, el sondeo cada 20 segundos lo cubre.
    }
  }

  bool get _listensOnWeb =>
      kIsWeb &&
      const {AppRole.companyAdmin, AppRole.supervisor, AppRole.monitoreo}.contains(widget.profile.role);

  void _onWebPanic() => _list.notice();

  /// El navegador acaba de dejar sonar (primer toque en la página): si hay un pánico abierto, la sirena arranca ya.
  void _onWebSound() {
    if (mounted && WebAlarm.instance.state.value.sound) _syncAlarm();
  }

  /// Con señal, guarda los teléfonos de respaldo de cada sitio para poder mandar SMS si después no hay.
  void _freshContacts({bool force = false}) => unawaited(PanicOutbox.keepFresh(widget.profile.id, force: force));

  /// El supervisor y el administrador también presionan SOS: su lista de números no puede quedarse con la de cuando
  /// abrieron la app.
  bool get _ownContacts =>
      NativeAlarm.available && const {AppRole.supervisor, AppRole.companyAdmin}.contains(widget.profile.role);

  @override
  void dispose() {
    if (widget.testOpen == null) {
      TopLayer.detach(this);
      // Igual que detach: se llama desde dispose(), no se puede redibujar en este mismo cuadro.
      WidgetsBinding.instance.addPostFrameCallback((_) => TopLayer.topInset.value = 0);
      WidgetsBinding.instance.removeObserver(this);
      if (_listensOnWeb) {
        WebAlarm.instance.panicSignal.removeListener(_onWebPanic);
        WebAlarm.instance.state.removeListener(_onWebSound);
        WebAlarm.instance.stop();
      }
    }
    for (final x in _all) {
      x.dispose();
    }
    if (_shown != null) unawaited(NativeAlarm.panicShown(null));
    PanicTrack.stopAsking();
    _reshowT?.cancel();
    _alarm?.cancel();
    sirenStop();
    try {
      final c = _channel;
      if (c != null) supabase.removeChannel(c);
    } catch (_) {}
    super.dispose();
  }

  static String? get _me => supabase.auth.currentUser?.id;
  static List<Map<String, dynamic>> _maps(Object? rows) => List<Map<String, dynamic>>.from(rows as List);

  // ─── Qué se lee, y qué hace sonar ───
  //
  // UNA pregunta, urgente: los pánicos sin cerrar que esta persona puede ver. De la misma respuesta salen lo que suena, lo que
  // atiende ([panicParts]) y la franja, en ese orden: primero la sirena. Lo que acompaña (si le toca, quién dijo "Voy", teléfonos,
  // qué pasó con uno que ya no viene) son lecturas aparte: si se cuelgan, no detienen nada.

  /// "Sin cerrar" se decide aquí y en ningún otro lado. Lo que nadie atiende viene siempre delante: uno viejo que el servidor
  /// reabre no queda detrás de los casos que la empresa no ha cerrado.
  Future<List<Map<String, dynamic>>> _askOpen(int most) async => _maps(await supabase
      .from('panic_events')
      .select('*, sites(name, lat, lng)') // toda la fila: sigue sirviendo si la base aún no tiene una columna nueva
      .isFilter('closed_at', null)
      .primeroLoPendiente('attended_at', desempate: 'created_at')
      .limit(most));

  /// Cuántos trae cada vuelta: lo que pesa no crece con lo que la empresa deja sin cerrar.
  static const _page = 100;

  /// Sin señal se queda lo que había, y sigue sonando.
  late final _list = Ritmo.urgent(
    () async {
      final knows = {..._taken}; // sale después de contestarlos: lo que diga de ellos ya es lo nuevo
      return (knows: knows, rows: await _askOpen(_page));
    },
    every: Every.panics,
    got: (r) {
      _first = r.rows;
      _more = r.rows.length == _page && r.rows.last['attended_at'] == null; // hasta el último está sin atender: puede haber más
      _beyond = [if (_more) for (final e in _beyond) if (!r.knows.contains(e['id'])) e];
      _taken.removeAll(r.knows);
      _sort();
      // Si acaba de contestar uno, lo que venía en camino salió antes y lo haría sonar otra vez.
      if (_more) r.knows.isEmpty ? _moreList.notice() : unawaited(_moreList.renew());
      if (_unsure.isNotEmpty) _turnMine.notice();
      final acted = _acted;
      _acted = false;
      acted ? unawaited(_peersList.now()) : _peersList.notice();
      return true;
    },
    onBeat: () {
      if (_ownContacts) _freshContacts();
    },
  );

  /// Los que no cupieron en [_list]. Sale solo si los primeros están todos sin atender, y no los detiene: ya sonaron.
  late final _moreList = Ritmo.urgent(
    () => _askOpen(kMaxRows),
    every: Every.panics,
    clock: false, // sale con cada respuesta de la lista
    got: (rows) {
      if (!_more) return true; // ya caben todos en la primera
      _beyond = rows;
      _sort();
      if (_unsure.isNotEmpty) _turnMine.notice();
      _morePeers();
      return true;
    },
  );

  List<Map<String, dynamic>> _first = const [], _beyond = const [];
  bool _more = false;

  /// Los que nadie atiende.
  List<Map<String, dynamic>> _rows = const [];

  /// Reparte la respuesta. La sirena va primero: un error en lo que sigue ya no la calla ni la atrasa.
  void _sort() {
    final ids = {for (final e in _first) e['id']};
    final all = [..._first, for (final e in _beyond) if (!ids.contains(e['id'])) e];
    // Uno recién contestado aquí: esta respuesta salió antes, así que de ese no dice nada.
    final told = {for (final e in all) if (!_taken.contains(e['id'])) e['id'] as String: e};
    final parts = panicParts(told.values, me: _me, now: PanicHost.time());
    _rows = parts.waiting;
    _decide(told: told);
    _keepMine(parts.mine, told);
    _follow();
    if (_hasBanner) setState(() => _banner = PanicOpenBanner.sortForBanner(all));
  }

  /// ¿Le toca a esta persona lo que [_unsure] no puede saber? Al administrador, si está cubriendo monitoreo (le suena en la primera
  /// ola, como a cualquier operador). Al supervisor, el SOS de un guarda que no está de turno, si el servidor lo dice.
  /// Devuelve por cuáles preguntó y cuáles le tocan.
  late final _turnMine = Ritmo.urgent(
    () async {
      final about = _asking = _unsure;
      if (_isAdmin) {
        final open = await supabase.from('monitor_shifts').select('id').eq('user_id', _me ?? '').isFilter('ended_at', null).limit(1);
        return (about: about, mine: open.isEmpty ? const <String>{} : about);
      }
      final ids = {for (final id in await supabase.rpc('panic_off_duty_mine') as List) '$id'};
      return (about: about, mine: about.intersection(ids));
    },
    every: Every.panics,
    clock: false, // sale con cada respuesta de la lista
    got: (r) {
      _toldMine
        ..removeAll(r.about)
        ..addAll(r.mine);
      _answered.addAll(r.about);
      _decide();
      _follow();
      _morePeers();
      return true;
    },
    // Sin respuesta no se sabe. Lo que ya sonaba sigue. Al supervisor se le muestra (de más, nunca de menos); el administrador
    // cuenta como administrador.
    failed: (_, __) {
      if (_isAdmin) return;
      _toldMine.addAll(_asking);
      _decide();
      _follow();
    },
  );
  Set<String> _asking = const {};

  /// Los que le tocan por esa pregunta. Uno que ya suena sale de aquí solo con una respuesta que lo diga.
  final Set<String> _toldMine = {};

  /// Por cuáles ya contestó alguna vez. De los demás todavía no se sabe: el teléfono puede estar sonando por uno de ellos.
  final Set<String> _answered = {};

  bool get _isAdmin => widget.profile.role == AppRole.companyAdmin;

  /// Orden de aviso (Isaac): primero el supervisor del sitio; la administración solo si nadie lo atendió en 2 min o si el sitio no
  /// tiene supervisor (el servidor marca escalated_at). El propio no es alarma para esta persona.
  /// [sure]: solo lo que le toca sin preguntar nada más.
  List<Map<String, dynamic>> _alarms({required bool sure}) => panicAlarmRows(
        [for (final e in _rows) if (!_taken.contains(e['id'])) e],
        me: _me,
        adminWave: sure && _isAdmin,
        offDutyMine: sure && widget.profile.role == AppRole.supervisor ? const {} : null,
      );

  /// Los que solo le tocan si [_turnMine] lo dice.
  Set<String> get _unsure {
    final sure = {for (final e in _alarms(sure: true)) e['id']};
    return {for (final e in _alarms(sure: false)) if (!sure.contains(e['id'])) e['id'] as String};
  }

  /// Qué suena y qué se ve, con lo que se sabe ahora. [told]: los pánicos de la respuesta que acaba de llegar.
  void _decide({Map<String, Map<String, dynamic>> told = const {}}) {
    final before = _open;
    final big = {for (final e in _full) e['id']}; // lo que tenía en la pantalla grande
    final unsure = _unsure;
    _toldMine.retainAll(unsure);
    _answered.retainAll(unsure);
    setState(() => _open = [
          for (final e in _alarms(sure: false))
            if (!unsure.contains(e['id']) || _toldMine.contains(e['id'])) e,
        ]);
    // Si nadie marcó "Llegué al sitio" a tiempo, el servidor lo reabre: vuelve a sonar para todos.
    for (final e in _open) {
      _mine.remove(e['id']);
      _arrived.remove(e['id']);
      _mineHidden.remove(e['id']);
      _left.remove(e['id']);
    }
    _syncAlarm();
    // Estaba a la vista y ya no suena: la misma respuesta dice por qué. Si ya no viene, hay que preguntarlo.
    for (final e in before) {
      final id = e['id'] as String;
      if (_open.any((x) => x['id'] == id)) continue;
      final x = _left[id] = _LeftPanic(e, _answers[id], big: big.contains(id));
      if (_answers[id] != PanicStep.sending) _answers.remove(id);
      if (told[id] case final now?) setState(() => _leave(id, x, now, byMe: false));
    }
  }

  /// Lo que hace falta preguntar después de repartir.
  void _follow() {
    _whatHappened();
    _askNums();
  }

  /// "Ayuda en camino" vive en el servidor, no solo en la memoria de la app: si quien atendió sale de la app (o
  /// el teléfono la cierra), al volver la pantalla naranja regresa con su "LLEGUÉ AL SITIO". A monitoreo, que atiende a
  /// distancia y no marca llegada, le vuelve reducida a la pastilla. Si deja de venir, sigue a la vista hasta saber por qué.
  void _keepMine(List<Map<String, dynamic>> rows, Map<String, Map<String, dynamic>> told) {
    final ids = {for (final e in rows) e['id']};
    setState(() {
      rows.forEach(_takeMine);
      for (final m in [..._mine.entries]) {
        if (ids.contains(m.key) || _taken.contains(m.key) || _left.containsKey(m.key)) continue;
        final x = _left[m.key] = _LeftPanic(m.value, PanicStep.done, big: !_mineHidden.contains(m.key));
        if (told[m.key] case final now?) _leave(m.key, x, now, byMe: false);
      }
    });
    _mineHidden.removeWhere((id) => !_mine.containsKey(id));
  }

  /// La fila [e], que esta persona atiende.
  void _takeMine(Map<String, dynamic> e) {
    final id = e['id'] as String;
    // La ayuda ya llegó: solo sigue en pantalla para quien acaba de marcarlo, hasta que lo oculte.
    if (e['help_arrived_at'] != null && !(_arrived.contains(id) && _mine.containsKey(id))) {
      _mine.remove(id);
      return;
    }
    if (_remote && !_mine.containsKey(id)) _mineHidden.add(id);
    _mine[id] = e;
  }

  /// Un pánico que estaba a la vista dejó de venir: se lee su fila y [PanicAnswer.after] dice qué queda. Si no se pudo leer,
  /// no se dice nada y se pregunta otra vez. A quien lee "ahora lo atiende otro" se le sigue diciendo lo que pase.
  void _whatHappened() {
    if (_asksLeft.isEmpty) {
      _leftList.pause();
    } else if (_leftList.beating) {
      _leftList.notice();
    } else {
      unawaited(_leftList.start());
    }
  }

  Set<String> get _asksLeft => {for (final x in _left.entries) if (x.value.step != PanicStep.closed) x.key};

  late final Ritmo<({Map<String, _LeftPanic> about, Map<String, Map<String, dynamic>> rows, Set<String> byMe})> _leftList = Ritmo(
    () async {
      final about = {for (final id in _asksLeft) id: _left[id]!};
      if (about.isEmpty) return (about: about, rows: const <String, Map<String, dynamic>>{}, byMe: const <String>{});
      final rows = _maps(await supabase.from('panic_events').select('*, sites(name, lat, lng)').inFilter('id', about.keys.toList()));
      final shut = [for (final e in rows) if (e['closed_at'] != null) e['id'] as String];
      final mine = shut.isEmpty
          ? const <Map<String, dynamic>>[]
          : _maps(await supabase
              .from('alerts')
              .select('source_id')
              .eq('source', 'panic')
              .inFilter('source_id', shut)
              .eq('resolved_by', _me ?? ''));
      return (about: about, rows: {for (final e in rows) e['id'] as String: e}, byMe: {for (final a in mine) '${a['source_id']}'});
    },
    every: Every.untilKnown,
    got: (r) {
      setState(() {
        for (final x in r.about.entries) {
          if (identical(_left[x.key], x.value)) _leave(x.key, x.value, r.rows[x.key], byMe: r.byMe.contains(x.key));
        }
      });
      if (_asksLeft.isEmpty) _leftList.pause();
      _morePeers();
      return true;
    },
  );

  /// La fila [e] traducida a lo que pasó, y a lo que queda a la vista. Sin fila: ya no es de esta persona.
  void _leave(String id, _LeftPanic x, Map<String, dynamic>? e, {required bool byMe}) {
    void drop() {
      _left.remove(id);
      _mine.remove(id);
      _mineHidden.remove(id);
    }

    if (e == null) return drop();
    final PanicFact what;
    if (e['closed_at'] != null) {
      if (byMe) return drop(); // no se le dice lo que acaba de hacer
      what = PanicFact.closed;
    } else if (e['attended_at'] == null) {
      what = PanicFact.rings;
    } else if (e['attended_by'] == _me) {
      // Quedó, desde aquí o desde otro teléfono: su pantalla es "ayuda en camino", hasta que deja de ser reciente.
      _left.remove(id);
      panicIsFresh(e, PanicHost.time()) ? _takeMine(e) : _mine.remove(id);
      return;
    } else {
      what = PanicFact.other;
    }
    final left = PanicAnswer.after(x.step, what);
    switch (left) {
      case PanicLeft.keeps: // sigue avisando: lo dirá la respuesta del servidor
        _left.remove(id);
      case PanicLeft.fresh || PanicLeft.goes: // si vuelve a sonarle, lo trae [_list]
        drop();
      case PanicLeft.other || PanicLeft.closed:
        x
          ..was = x.was || x.step == PanicStep.done
          ..step = left == PanicLeft.other ? PanicStep.other : PanicStep.closed
          ..row = e;
        _mine.remove(id);
        _mineHidden.remove(id);
    }
  }

  PanicEye get _eye => _remote ? PanicEye.remote : PanicEye.goes;

  /// La fila de la tabla de lo que ya no es suyo: se cerró, o lo tiene otro.
  PanicScreen _leftRow(_LeftPanic x) => PanicScreens.of(
      x.step == PanicStep.closed
          ? (x.row['help_arrived_at'] != null && x.row['attended_by'] == _me && !_remote ? 'cerrado_llego' : PanicStep.closed.key)
          : !x.sure
              ? 'no_se_sabe'
              : x.was
                  ? 'ahora_otro'
                  : PanicStep.other.key,
      _eye,
      name: x.row['attended_name'] as String? ?? '',
      at: x.closedAt);

  /// La de un pánico que sigue abierto: suena, o esta persona lo atiende.
  PanicScreen _openRow(Map<String, dynamic> e, bool mine) =>
      PanicScreens.of(!mine ? 'suena' : (_arrived.contains(e['id']) ? 'llego' : PanicStep.done.key), _eye);

  Set<String> get _peersOf => {for (final e in _open) e['id'] as String, ..._mine.keys};
  Set<String> _peersAsked = const {};

  /// Apareció otro pánico en pantalla después de preguntar.
  void _morePeers() {
    if (!_peersAsked.containsAll(_peersOf)) _peersList.notice();
  }

  /// Quién dijo "Voy" en los pánicos que se están mostrando.
  late final _peersList = Ritmo(
    () async {
      _peersAsked = _peersOf;
      if (_peersAsked.isEmpty) return const <Map<String, dynamic>>[];
      return _maps(await supabase
          .from('panic_responders')
          .select('event_id, user_name, responded_at')
          .inFilter('event_id', _peersAsked.toList())
          .primeroLoMasViejo('responded_at', desempate: 'user_name')
          .limit(kMaxRows));
    },
    every: Every.panics,
    clock: false,
    got: (rows) {
      if (rows.isEmpty && _peers.isEmpty) return true;
      setState(() {
        _peers.clear();
        for (final r in rows) {
          (_peers[r['event_id'] as String] ??= []).add(r);
        }
      });
      return true;
    },
  );

  List<Ritmo<Object?>> get _all => [_list, _moreList, _turnMine, _peersList, _numsList, _leftList];

  bool _acted = false; // quién dijo "Voy" tampoco espera su turno

  /// La persona hizo algo (atendió, cerró, volvió de un caso): se pone al día ya. Termina cuando contestó la lista.
  Future<void> _load() {
    _acted = true;
    return _list.now();
  }

  /// Monitoreo atiende a distancia: nunca va al sitio, no tiene hora de llegada ni la marca.
  bool get _remote => widget.profile.role == AppRole.monitoreo;

  bool get _hasBanner =>
      const {AppRole.companyAdmin, AppRole.supervisor, AppRole.monitoreo}.contains(widget.profile.role);

  /// "Abrir" de la franja: lleva al caso del pánico. No atiende ni cierra nada.
  Future<void> _openBannerCase(Map<String, dynamic> e) async {
    final id = await _alertIdFor(e['id'] as String);
    if (!mounted) return;
    if (id == null) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('No se pudo abrir el caso: no hubo respuesta. Toque de nuevo.')));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AlertChatPage(alertId: id, title: 'PÁNICO', site: PanicRouteView(e).place, onChanged: _load),
    ));
    if (mounted) await _load();
  }

  /// Al volver a abrir la app (con el mismo usuario en 2 teléfonos, el otro pudo cerrar el caso mientras este
  /// estaba dormido) se lee la base ANTES de mostrar nada: una alarma vieja no debe quedar en pantalla.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    unawaited(_load());
    if (_ownContacts) _freshContacts(force: true);
  }

  bool _reshowing = false; // ya se está preguntando

  /// Los reducidos que llevan 2 min sin atender vuelven a la pantalla grande, si el pánico sigue abierto.
  Future<void> _reshowDue() async {
    if (_reshowing || _minimized.isEmpty || !mounted) return;
    final now = PanicHost.time();
    final due = [for (final en in _minimized.entries) if (now.difference(en.value) >= _reshowAfter) en.key];
    if (due.isEmpty) return;
    _reshowing = true;
    await _list.now(); // quita los cerrados o atendidos por otro teléfono antes de volver a sonar; si no se pudo saber, vuelve
    _reshowing = false;
    if (!mounted) return;
    final still = [for (final id in due) if (_open.any((e) => e['id'] == id)) id];
    if (still.isEmpty) return;
    setState(() => still.forEach(_minimized.remove));
    _syncAlarm();
  }

  void _minimize(Map<String, dynamic> e) {
    final id = e['id'] as String;
    setState(() {
      _minimized[id] = PanicHost.time();
      if (PanicAnswer.after(_answers[id], PanicFact.hushed) != PanicLeft.goes) return;
      _answers.remove(id);
      if (_notice?.id == id) _notice = null;
    });
    unawaited(NativeAlarm.stopAll()); // calla también la sirena nativa; vuelve con la pantalla grande
    _syncAlarm();
  }

  void _restore(String id) {
    setState(() => _minimized.remove(id));
    _syncAlarm();
  }

  Future<String?> _alertIdFor(String eventId) async => (await _alertOf(eventId))?['id'] as String?;

  /// La alerta de ese pánico y lo que la base dice de ella a quien mira.
  Future<Map<String, dynamic>?> _alertOf(String eventId) async {
    try {
      return await supabase.from('alerts').select('id, alert_card').eq('source', 'panic').eq('source_id', eventId).limit(1).maybeSingle();
    } catch (_) {
      return null;
    }
  }

  /// "Ver caso / Más opciones": la alarma se reduce a la pastilla roja y se abre el caso. No se cierra nada.
  Future<void> _openCase(Map<String, dynamic> e) async {
    final id = await _alertIdFor(e['id'] as String);
    _minimize(e);
    if (!mounted) return;
    if (id == null) {
      _say(e, 'No se pudo abrir el caso. Revise la señal; la alarma quedó reducida arriba.');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AlertChatPage(alertId: id, title: 'PÁNICO', site: PanicRouteView(e).place, onChanged: _load),
    ));
    if (mounted) await _load();
  }

  /// El guarda marcó "fue un error": quien lo recibe lo confirma llamando y cierra el caso con su nota.
  Future<void> _falseAlarm(Map<String, dynamic> e) async {
    final alert = await _alertOf(e['id'] as String);
    if (alert == null) {
      if (mounted) _say(e, 'No se pudo abrir el cierre. Revise la señal e intente de nuevo.');
      return;
    }
    if (!mounted) return;
    // El cierre abre un cuadro de diálogo: la alarma se reduce un momento para que se vea y se pueda escribir.
    _minimize(e);
    final ok = await closeCaseFlow(context, alert['id'] as String,
        hasGuard: e['sender_role'] == 'guard',
        rule: AlertCard.parse(alert['alert_card']).fault,
        title: 'Falsa alarma confirmada',
        initialOutcome: 'justified',
        reasonLabel: 'Nota (obligatoria): con quién habló y por qué es falsa alarma');
    if (!mounted) return;
    if (!ok) _restore(e['id'] as String); // no se cerró: la alarma vuelve completa
    await _load();
  }

  void _syncAlarm() {
    _minimized.removeWhere((id, _) => !_open.any((e) => e['id'] == id)); // atendido o cerrado: ya no hay qué reducir
    if (_full.isEmpty) {
      _alarm?.cancel();
      _alarm = null;
      _firstSeen = null;
      sirenStop();
      // Si el pánico se cerró (otro lo atendió o el administrador cerró el caso) la sirena y la notificación del
      // teléfono también se apagan solas, sin recargar la app.
      if (_open.isEmpty) {
        if (!_answered.containsAll(_unsure)) return; // puede tocarle uno: hasta saberlo, el teléfono sigue como está
        if (_hadOpen || !_loaded) unawaited(NativeAlarm.stopAll());
        _hadOpen = false;
      }
      _loaded = true;
      return;
    }
    if (!_hadOpen) FocusManager.instance.primaryFocus?.unfocus(); // un teclado abierto taparía los botones
    _hadOpen = true;
    _loaded = true;
    _firstSeen ??= DateTime.now();
    sirenStart();
    if (_alarm != null) return;
    void beep() {
      SystemSound.play(SystemSoundType.alert);
      HapticFeedback.vibrate();
    }

    beep();
    _alarm = Timer.periodic(const Duration(seconds: 2), (t) {
      if (_full.isEmpty) return;
      beep();
      // Después de 2 minutos sin atender, más insistente.
      final waited = DateTime.now().difference(_firstSeen ?? DateTime.now());
      if (waited.inMinutes >= 2) {
        Future<void>.delayed(const Duration(seconds: 1), beep);
      }
    });
  }

  /// Los que ya contestó la base, por sitio. Un sitio que no está aquí es "todavía no se sabe", nunca "no tiene".
  final Map<String, List<EmergencyNumber>> _siteNums = {};

  Set<String> get _numsMissing => {
        for (final e in [..._open, ..._mine.values])
          if (e['site_id'] is String && !_siteNums.containsKey(e['site_id'])) e['site_id'] as String,
      };

  /// Los números de emergencia de los sitios que están en pantalla: se piden hasta que contesten, y ya.
  late final _numsList = Ritmo(
    () async {
      final sites = _numsMissing;
      if (sites.isEmpty) return (sites: sites, rows: const <Map<String, dynamic>>[]);
      final rows = await supabase
          .from('site_emergency_numbers')
          .select('site_id, kind, label, phone')
          .inFilter('site_id', sites.toList())
          .eq('active', true)
          .ordenDeLaEmpresa(desempate: 'id')
          .limit(kMaxRows);
      return (sites: sites, rows: _maps(rows));
    },
    every: Every.untilKnown,
    got: (r) {
      if (r.sites.isNotEmpty) {
        setState(() {
          for (final id in r.sites) {
            _siteNums[id] = [for (final x in r.rows) if (x['site_id'] == id) EmergencyNumber.fromMap(x)];
          }
        });
      }
      _askNums();
      return true;
    },
  );

  void _askNums() {
    if (widget.testOpen != null) return;
    if (_numsMissing.isEmpty) {
      _numsList.pause();
    } else if (_numsList.beating) {
      _numsList.notice();
    } else {
      unawaited(_numsList.start());
    }
  }

  /// Avisa dentro de la pantalla de alarma de [e]; el SnackBar queda para cuando esa pantalla ya se cerró.
  void _say(Map<String, dynamic> e, String text) {
    if (!mounted) return;
    setState(() => _notice = (id: e['id'] as String, text: text));
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));
  }

  /// En qué va la respuesta a cada pánico que esta persona tocó atender. Qué se calla y qué se dice: [PanicAnswer].
  final Map<String, PanicStep> _answers = {};

  /// Contestados aquí ("VOY" o "LLEGUÉ", y el servidor aceptó). Lo que diga de ellos una lista que salió antes no cuenta: tarde lo
  /// que tarde, y falle lo que falle.
  final Set<String> _taken = {};

  /// Avisa primero y calla después: la sirena sigue hasta que el servidor conteste.
  Future<void> _attend(Map<String, dynamic> e) async {
    final id = e['id'] as String;
    if (_answers[id] == PanicStep.sending) return;
    String words(PanicStep s) => PanicScreens.of(s.key, _eye, site: e['site_id'] != null).text;
    setState(() {
      _answers[id] = PanicStep.sending;
      _notice = (id: id, text: words(PanicStep.sending));
    });
    final r = await PanicAnswer.insist(() async => await supabase.rpc('attend_panic', params: {'p_id': id}) as bool);
    // Primero se calla, aunque la pantalla ya se haya cerrado: el servidor contestó, y lo que sigue es solo el texto.
    if (r.answer != null) unawaited(NativeAlarm.stopAll());
    if (!mounted) return;
    if (_left[id]?.step == PanicStep.closed) {
      _answers.remove(id); // se cerró mientras avisaba: ya se le dijo, y esta respuesta es de antes
      return;
    }
    if (r.answer == null) {
      if (_open.any((x) => x['id'] == id)) {
        _answers[id] = r.step;
      } else {
        _answers.remove(id);
      }
      _say(e, words(r.step));
      return;
    }
    // Deja de ser alarma aquí, aunque la siguiente lectura de la base falle.
    setState(() {
      _answers.remove(id);
      _notice = null;
      if (r.answer == true) {
        _mine[id] = e;
        _left.remove(id);
      } else {
        // Ya no es suyo: [_whatHappened] trae quién lo tiene o a qué hora se cerró.
        _left[id] = _LeftPanic(e, PanicStep.other, big: true);
      }
      _open.removeWhere((x) => x['id'] == id);
    });
    _taken.add(id);
    _syncAlarm();
    if (r.answer == false) _whatHappened();
    await _load();
  }

  /// "Llegué" del pánico: GPS dentro del sitio o, en el SOS en ruta, junto a la posición más reciente de la persona
  /// (lo mide el servidor: `panic_arrive`). Si nadie lo marca en 10 min, vuelve a sonar.
  /// Nunca se queda "leyendo": cada espera tiene tope y el motivo exacto sale en la pantalla.
  Future<void> _arrive(Map<String, dynamic> e) async {
    setState(() {
      _arriving = true;
      _notice = null;
    });
    try {
      final gps = await readArrivalGps();
      final place = gps.place;
      final r = await supabase
          .rpc('panic_arrive', params: {'p_id': e['id'], 'p_lat': place.lat, 'p_lng': place.lng}).timeout(const Duration(seconds: 15));
      if (place.hasFix) unawaited(sendPlaceEvidence('arrival', e['id'] as String, place));
      final m = Map<String, dynamic>.from(r as Map);
      if (m['closed'] == true) await _load(); // ya se cerró: la pantalla se va sola
      if (m['ok'] == true) {
        _arrived.add(e['id'] as String);
        _taken.add(e['id'] as String); // la respuesta que venía en camino todavía no trae la llegada
        unawaited(_load());
      } else {
        // Sin lectura, el motivo del teléfono (permiso, GPS apagado) es más útil que el genérico del servidor.
        _say(e, gps.problem ?? '${m['message'] ?? 'No se pudo marcar la llegada.'}');
      }
    } catch (err) {
      _say(e, panicActionError(err, 'La llegada NO quedó marcada: no hubo respuesta. Toque de nuevo.'));
    } finally {
      if (mounted) setState(() => _arriving = false);
    }
  }

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    TopLayer.changed(); // la alarma se dibuja fuera de este widget
    _tellShown();
  }

  @override
  Widget build(BuildContext context) => widget.testOpen == null
      ? widget.child
      : Stack(fit: StackFit.expand, children: [widget.child, _layer(context)]);

  /// La alarma a pantalla completa. Va en [TopLayer], encima de cualquier pantalla abierta.
  Widget _layer(BuildContext context) {
    final mineHidden = [for (final e in _mine.entries) if (_mineHidden.contains(e.key)) e.value];
    final current = _current;
    final reduced = [for (final e in _open) if (_minimized.containsKey(e['id'])) e];
    final toRead = _toRead(big: false);
    // La franja va cuando no está la pantalla grande (que ya lo dice todo). Las pantallas se bajan su alto.
    final banner = current == null && _banner.isNotEmpty;
    final pillTop = 6 + (banner ? PanicOpenBanner.height : 0.0);
    final inset = banner ? PanicOpenBanner.height : 0.0;
    if (TopLayer.topInset.value != inset) {
      WidgetsBinding.instance.addPostFrameCallback((_) => TopLayer.topInset.value = inset);
    }
    return Stack(
      children: [
        // El botón ya no flota en la esquina (Isaac, 2026-11-28): solo el guarda lo tiene, en su barra
        // de menú y arriba en las pantallas que se abren encima. A supervisor y administrador les sigue
        // llegando la alarma de abajo igual que antes.
        if (current != null)
          Positioned.fill(
            child: Material(
              color: (current.left != null ? _leftRow(current.left!) : _openRow(current.e, current.mine)).tone.fill,
              child: SafeArea(child: current.left != null ? _leftView(current.left!) : _alertView(current.e, current.mine)),
            ),
          ),
        if (banner)
          Positioned(top: 0, left: 0, right: 0, child: PanicOpenBanner(rows: _banner, me: _me, onOpen: _openBannerCase)),
        // Una sola pastilla arriba, al centro (no tapa los botones de las esquinas). Primero el pánico reducido, que sigue sin
        // atender; después lo que falta por leer; después "ayuda en camino" oculta. Al tocarla vuelve, o se da por leída.
        if (current == null && reduced.isNotEmpty)
          _pill(pillTop, PanicTone.red, Icons.warning_rounded, 'PÁNICO ACTIVO${reduced.length > 1 ? ' (${reduced.length})' : ''} · VOLVER',
              () => _restore(reduced.first['id'] as String))
        else if (current == null && toRead.isNotEmpty)
          _pill(pillTop, _leftRow(toRead.first).tone, Icons.info_rounded, _pillWords(toRead.first), () => _understood(toRead.first))
        else if (current == null && mineHidden.isNotEmpty)
          _pill(
              pillTop,
              _openRow(mineHidden.first, true).tone,
              _remote ? Icons.support_agent_rounded : Icons.directions_run_rounded,
              _remote ? 'PÁNICO · ${_openRow(mineHidden.first, true).title} · VER' : '${_openRow(mineHidden.first, true).title} · MARCAR LLEGADA',
              () => setState(() => _mineHidden.remove(mineHidden.first['id']))),
      ],
    );
  }

  Widget _pill(double top, PanicTone tone, IconData icon, String text, VoidCallback onTap) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: top),
              child: Material(
                color: tone.fill,
                elevation: 6,
                borderRadius: BorderRadius.circular(22),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, color: tone.letter, size: 20),
                      const SizedBox(width: 6),
                      Flexible(child: Text(text, style: TextStyle(color: tone.letter, fontWeight: FontWeight.w700, fontSize: 14))),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  void _understood(_LeftPanic x) {
    setState(() => _left.remove(x.row['id']));
    _whatHappened();
  }

  /// Si lo tiene otro, el texto: trae quién y qué le toca hacer a quien iba.
  String _pillWords(_LeftPanic x) {
    final row = _leftRow(x);
    return '${x.step == PanicStep.other && x.sure ? row.text : row.title} · ${x.whoWhere} · ${row.app.label}';
  }

  static Widget _big(String t, double s, Color ink, {FontWeight w = FontWeight.w700}) =>
      Text(t, textAlign: TextAlign.center, style: TextStyle(color: ink, fontSize: s, fontWeight: w));

  /// [onTap] nulo solo mientras se avisa: arriba se lee por qué.
  Widget _btn(PanicTone tone, String label, VoidCallback? onTap, {bool solid = true}) {
    final wide = PanicPage.wide(context);
    return Padding(
      padding: EdgeInsets.only(top: wide ? 8 : 12),
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: solid ? Colors.white : tone.onSoft,
          foregroundColor: solid ? tone.onWhite : Colors.white,
          disabledBackgroundColor: tone.onSoft,
          disabledForegroundColor: Colors.white70,
          minimumSize: Size.fromHeight(wide ? 52 : 66),
        ),
        onPressed: onTap,
        child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: wide ? 18 : 22, fontWeight: FontWeight.w700)),
      ),
    );
  }

  /// Se cerró, o ahora lo atiende otro: queda hasta que la persona diga que lo leyó.
  Widget _leftView(_LeftPanic x) {
    final row = _leftRow(x);
    final ink = row.tone.letter;
    final wide = PanicPage.wide(context);
    return PanicPage(
      tone: row.tone,
      told: [
        _big(row.title, wide ? 26 : 34, ink),
        const SizedBox(height: 10),
        _big(x.whoWhere, 22, ink),
        if (row.text.isNotEmpty) ...[const SizedBox(height: 14), _big(row.text, wide ? 18 : 22, ink)],
      ],
      buttons: [const SizedBox(height: 10), _btn(row.tone, row.app.label, () => _understood(x))],
    );
  }

  Widget _alertView(Map<String, dynamic> e, bool mine) {
    // Por sitio (guarda) o por la persona (SOS en ruta): qué dice y adónde se va lo decide PanicRouteView.
    final view = PanicRouteView(e);
    final name = view.name;
    final phone = e['sender_phone'] as String?;
    final target = view.target;
    final targetLabel = view.targetLabel;
    final at = DateTime.tryParse(e['happened_at'] as String? ?? '');
    final more = _open.length > 1 ? _open.length - 1 : 0;
    final wide = PanicPage.wide(context);
    final row = _openRow(e, mine);
    final ink = row.tone.letter;
    Widget big(String t, double s, {FontWeight w = FontWeight.w700}) => _big(t, s, ink, w: w);
    Widget btn(String label, VoidCallback? onTap, {bool solid = true}) => _btn(row.tone, label, onTap, solid: solid);
    final step = _answers[e['id']];
    // Un botón que calla lleva debajo qué hace y qué no hace.
    List<Widget> hush(String label, VoidCallback onTap, {bool main = false}) => [
          btn(label, onTap, solid: false),
          Padding(padding: const EdgeInsets.only(top: 4), child: big(main ? PanicScreens.hushes(web: kIsWeb) : PanicScreens.alsoHushes(web: kIsWeb), wide ? 13 : 15, w: FontWeight.w600)),
        ];
    return PanicPage(
      tone: row.tone,
      told: [
        if (!wide) Icon(Icons.warning_rounded, color: ink, size: 60),
        big(mine ? row.title : view.heading,
            wide ? 26 : (view.route && !mine ? 32 : 40)),
        if (!wide) const SizedBox(height: 10),
        big(name, wide ? 22 : 30),
        big(view.place, wide ? 18 : 24, w: FontWeight.w700),
        if (at != null) big(_panicWhen(e, at), wide ? 15 : 20, w: FontWeight.w600),
        if (mine && !_arrived.contains(e['id']))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: big(
                _remote
                    ? 'A distancia: llame ${view.route ? 'a ${view.firstName}' : 'al guarda'} y mande ayuda. A los 10 min el pánico vuelve a sonar ${view.ringsAgain}. Ahí el supervisor puede avisar que va.'
                    : view.arriveHelp,
                15, w: FontWeight.w600),
          ),
        if (_lateWhy(e) != null) ...[
          const SizedBox(height: 6),
          big(_lateWhy(e)!, 17, w: FontWeight.w800),
        ],
        if (e['guard_cancel_at'] != null) ...[
          const SizedBox(height: 8),
          big('Quien lo envió marcó "fue un error". Confirme llamándolo antes de bajar la guardia.', 17, w: FontWeight.w800),
        ],
        if ((_peers[e['id']] ?? const []).isNotEmpty) ...[
          const SizedBox(height: 8),
          big(
            'Compañeros en camino: ${[for (final p in _peers[e['id']]!) '${p['user_name']} (${_hhmm(DateTime.tryParse('${p['responded_at']}') ?? DateTime.now())})'].join(', ')}',
            18,
            w: FontWeight.w800,
          ),
          big('Esto no detiene el aviso: sigue su curso.', 14, w: FontWeight.w600),
        ],
        // Dos pánicos (aunque sean de la misma persona) nunca se ven iguales: "Pánico 1 de 2" y la hora del otro (#7/M8).
        if (more > 0) ...[
          const SizedBox(height: 8),
          big('Pánico ${_open.indexWhere((x) => x['id'] == e['id']) + 1} de ${_open.length}', 22),
          for (final o in _open)
            if (o['id'] != e['id'] && o['sender_id'] != null && o['sender_id'] == e['sender_id'])
              big('$name envió otro a las ${_hhmm(DateTime.tryParse('${o['happened_at']}') ?? DateTime.now())}', 17, w: FontWeight.w700),
        ],
        if (_notice != null && _notice!.id == e['id'])
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: EdgeInsets.all(wide ? 9 : 14),
            decoration: BoxDecoration(color: const Color(0xFFFFF3C4), borderRadius: BorderRadius.circular(14)),
            child: Text(_notice!.text,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black, fontSize: wide ? 16 : 20, fontWeight: FontWeight.w800)),
          ),
        if (!mine && step != PanicStep.sending)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: big(PanicScreens.ringing(_eye, web: kIsWeb), wide ? 14 : 16, w: FontWeight.w600)),
      ],
      buttons: [
        // Si quien lo envió marcó "fue un error": primero confirmar llamándolo y cerrar como falsa alarma.
        if (!mine && e['guard_cancel_at'] != null) ...hush('LLAMÉ Y ES FALSA ALARMA', () => _falseAlarm(e)),
        if (!mine && step == PanicStep.sending) btn('AVISANDO…', null),
        if (!mine && (step?.again ?? false)) btn('REINTENTAR', () => _attend(e)),
        if (!mine && step == null)
          btn(
            e['guard_cancel_at'] != null
                ? 'SIGUE EN PELIGRO · ${widget.profile.role == AppRole.monitoreo ? 'ATENDIENDO' : 'VOY EN CAMINO'}'
                : (widget.profile.role == AppRole.monitoreo ? 'ATENDIENDO' : 'VOY EN CAMINO'),
            () => _attend(e),
            solid: e['guard_cancel_at'] == null,
          ),
        // No atiende ni cierra: vuelve a los 2 minutos si nadie atiende.
        if (!mine) ...hush(PanicScreens.hush(web: kIsWeb), () => _minimize(e), main: true),
        if (mine && !_arrived.contains(e['id']) && !_remote)
          btn(_arriving ? 'LEYENDO GPS…' : view.arriveButton, () {
            if (!_arriving) _arrive(e);
          }),
        if (phone != null && phone.isNotEmpty) btn('LLAMAR A ${name.split(' ').first.toUpperCase()}', () => _call(phone), solid: mine),
        if (targetLabel != null) ...[
          const SizedBox(height: 14),
          big(targetLabel, 16, w: FontWeight.w700),
        ],
        if (target != null) ...[
          const SizedBox(height: 6),
          LocationButton(lat: target.lat, lng: target.lng, big: true, onTone: row.tone.onWhite),
        ],
        for (final n in _siteNums[e['site_id']] ?? const <EmergencyNumber>[]) btn('${n.label.toUpperCase()} · ${n.phone}', () => callNumber(n.phone), solid: false),
        if (!mine) ...hush('VER CASO Y MÁS OPCIONES', () => _openCase(e)), // no cierra ni atiende nada
        // No cierra el caso. Sin llegada marcada queda como pastilla naranja (no se pierde el "Llegué al sitio").
        if (mine)
          btn(row.app.label, () => setState(() {
                final id = e['id'] as String;
                if (_arrived.contains(id)) {
                  _mine.remove(id);
                } else {
                  _mineHidden.add(id);
                }
              }), solid: false),
      ],
    );
  }
}

/// Un pánico que estaba a la vista y dejó de venir en la lectura.
class _LeftPanic {
  _LeftPanic(this.row, this.step, {required this.big});
  Map<String, dynamic> row;

  /// Lo que tenía esta persona; cuando se sabe qué pasó, [PanicStep.other] o [PanicStep.closed].
  PanicStep? step;

  /// Lo tenía en la pantalla grande. Si no, en la pastilla.
  final bool big;

  /// Iba, o lo atendía, cuando lo tomó otro.
  bool was = false;

  /// Hay algo que leer.
  bool get speaks => step == PanicStep.other || step == PanicStep.closed;

  /// Se leyó quién lo tiene. El servidor, a quien toca atender tarde, solo le contesta que ya no es suyo.
  bool get sure => row['attended_at'] != null;
  String get closedAt {
    final at = DateTime.tryParse('${row['closed_at'] ?? ''}');
    return at == null ? '' : _hhmm(at);
  }

  String get whoWhere {
    final v = PanicRouteView(row);
    return '${v.name} · ${v.place}';
  }
}

/// Hora del pánico y, si llegó con atraso, "hace N min" bien visible (la hora sola engaña: 12:25 visto a las 12:40).
String _panicWhen(Map<String, dynamic> e, DateTime at) {
  final arrived = DateTime.tryParse('${e['created_at'] ?? ''}');
  final late = arrived != null && arrived.difference(at).inMinutes >= 2;
  if (!late) return _hhmm(at);
  final ago = DateTime.now().difference(at).inMinutes;
  return 'Presionado a las ${_hhmm(at)} · HACE $ago MIN';
}

/// Por qué llegó tarde, con la causa real que anotó el servidor (antes decía siempre "al volver la señal").
String? _lateWhy(Map<String, dynamic> e) => switch (e['late_reason']) {
      'sesion_cerrada' => 'Llegó sin sesión: el teléfono tenía la sesión cerrada (clave cambiada).',
      'atraso' => 'Llegó con atraso: el teléfono no pudo enviarlo a tiempo (sin señal o sin conexión).',
      _ => e['offline'] == true ? 'Llegó con atraso: el teléfono no pudo enviarlo a tiempo.' : null,
    };
