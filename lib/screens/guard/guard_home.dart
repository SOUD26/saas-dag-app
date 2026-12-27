import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:url_launcher/url_launcher.dart';

import '../../app_version.dart';
import '../../entry_qr/entry_qr.dart';
import '../../entry_qr/entry_scan.dart';
import '../../panic/panic_ticket.dart';
import '../../models/profile.dart';
import '../../panic/emergency_calls.dart';
import '../../errors/error_reporter.dart';
import '../../panic/panic.dart';
import '../../panic/panic_lane.dart';
import '../../panic/panic_voy.dart';
import '../../phone_clock.dart';
import '../../place.dart';
import '../../push/native_alarm.dart' show NativeAlarm;
import '../../push/notice_router.dart';
import '../../push/push.dart' show ensureAlarmReady;
import '../../push/push_status.dart';
import '../../panic/panic_sms.dart';
import '../../supabase.dart';
import '../../widgets/phone.dart';
import 'guard_alert_chat.dart';
import 'guard_faults_page.dart';
import 'duty_phone.dart';
import 'guard_checklist.dart';
import 'guard_entry.dart';
import 'guard_incident.dart';
import 'guard_inside.dart';
import 'guard_log.dart';
import 'guard_nav.dart';
import 'guard_progress.dart';
import 'guard_relief.dart';
import '../../modules.dart';
import 'guard_patrol.dart';
import 'guard_reports.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import '../../gps_status.dart';
import 'guard_beat.dart';
import 'track_notice.dart';
import 'files.dart' show keepPhoto;
import 'guard_ui.dart';
import 'pending_report_banner.dart';
import 'que_paso.dart';
import 'phone_gate.dart';
import '../../widgets/sign_out.dart';
import 'stay_on_post.dart' show StayOnPostCard;
import 'readers.dart' show newId;
import '../supervisor/cover_cant_arrive.dart' show CantArriveButton;
import '../supervisor/cover_delay.dart' show CoverDelayButton;
import '../supervisor/cover_off_card.dart' show CoverOffCard;
import '../supervisor/cover_arrive.dart' show CoverArriveAction, coverArrive, coverButtonHere, coverHintFor, flushCoverArrivals;

/// Pantalla del guarda. Funciona sin señal: lo que hace se guarda en el teléfono y se envía solo.
class GuardHome extends StatefulWidget {
  const GuardHome({super.key, required this.profile});
  final Profile profile;

  @override
  State<GuardHome> createState() => _GuardHomeState();
}

class _GuardHomeState extends State<GuardHome> with WidgetsBindingObserver {
  GuardSession? _s;
  bool _loading = true;
  bool _allThreads = false;
  bool _closing = false;
  bool _coverBusy = false;
  Timer? _timer;
  StreamSubscription<dynamic>? _gpsWatch;
  GuardBeat? _beat;
  int _tab = 0; // 0 Inicio, 1 Dentro, 2 Bitácora, 3 Supervisor
  String? _photoUrl;
  String? _photoFor;
  GpsState _gps = GpsState.ok; // estado real de la ubicación del teléfono (se revisa cada vuelta y al volver a la app)
  bool _dutyOn = false; // el servicio de "turno activo" de Android está encendido

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PanicContext.guardSend = _sendPanic;
    PanicContext.guardCancel = _cancelPanic;
    PanicContext.guardInfo = _panicInfo;
    NoticeRouter.instance.start();
    NoticeRouter.instance.pending.addListener(_openCaseNotice);
    NoticeRouter.instance.pending.addListener(_openFaultNotice);
    NoticeRouter.instance.pending.addListener(_voyNotice);
    NoticeRouter.instance.pending.addListener(_returnNotice);
    unawaited(PanicVoy.resume());
    unawaited(_voyNotice());
    _open();
    // SMS de respaldo del pánico: se pide el permiso una vez (solo en el APK).
    if (NativeAlarm.available) Permission.sms.request();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NoticeRouter.instance.pending.removeListener(_openCaseNotice);
    NoticeRouter.instance.pending.removeListener(_openFaultNotice);
    NoticeRouter.instance.pending.removeListener(_voyNotice);
    NoticeRouter.instance.pending.removeListener(_returnNotice);
    DutyPhone.otherSince.removeListener(_changed);
    PanicContext.guardSend = null;
    PanicContext.guardCancel = null;
    PanicContext.guardInfo = null;
    _timer?.cancel();
    for (final t in _panicFollow.values) {
      t.cancel();
    }
    _gpsWatch?.cancel();
    if (_dutyOn) NativeAlarm.dutyStop();
    // Sale este guarda: el servicio de turno no se queda con su llave (teléfono compartido de garita).
    unawaited(NativeAlarm.beatConfig());
    _s?.removeListener(_changed);
    _s?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _s?.refresh();
      _freshContacts(force: true);
      _refreshGps();
      unawaited(_recoverPanics());
      unawaited(_openCaseNotice());
      unawaited(_openFaultNotice());
      unawaited(_voyNotice());
      unawaited(NativeAlarm.clearNotices()); // sus tarjetas ya están a la vista: la barra no debe seguir mostrando avisos viejos
    }
  }

  /// Lee la ubicación del teléfono ya (no espera al latido de 5 min): el aviso aparece y se quita solo.
  Future<void> _refreshGps() async {
    final g = await readGpsState();
    if (!mounted) return;
    if (g != _gps) {
      final wasOk = _gps.isOk;
      setState(() => _gps = g);
      // Cambió de bueno a malo o de malo a bueno: el servidor se entera ya (alerta al instante / se quita al instante).
      if (wasOk != g.isOk) unawaited(_beat?.locationChanged(ok: g.isOk) ?? Future<void>.value());
    }
  }

  /// Pánico: se intenta enviar de una vez (no espera su turno en la cola); si no hay señal, queda en la cola.
  ({List<EmergencyNumber> local, String? supName, String? supPhone}) _panicInfo() {
    final s = _s;
    final sup = s == null || s.supervisors.isEmpty ? null : s.supervisors.first;
    return (
      local: [for (final n in (s?.site?['emergency'] as List?) ?? const []) if (n is Map) EmergencyNumber.fromMap(n)],
      supName: sup?['name'] as String?,
      supPhone: sup?['phone'] as String?,
    );
  }

  /// SMS de respaldo cuando NO hay carril propio (web, o teléfono que todavía no tiene llave): lo manda la pantalla.
  /// Con carril, el SMS lo manda el servicio de Android (a los 12 s, o ya si no hay internet) y confirma que salió.
  /// Va a toda la cadena (`panic_lane_info`: supervisores, monitoreo, compañeros y administración).
  Future<void> _panicBackup(String id, bool queued, Place pos, DateTime start, ValueNotifier<PanicProgress> progress) async {
    final s = _s;
    if (s == null || !NativeAlarm.available) return;
    if (queued) {
      // 15 s contados desde que se presionó, no desde que falló el primer intento.
      final wait = const Duration(seconds: 15) - DateTime.now().difference(start);
      if (!wait.isNegative) await Future<void>.delayed(wait);
      if (!s.store.outbox.any((o) => o.id == id)) queued = false; // ya salió: se espera la atención
    }
    if (!queued) {
      while (DateTime.now().difference(start) < const Duration(minutes: 2)) {
        await Future<void>.delayed(const Duration(seconds: 20));
        try {
          final r = await supabase.from('panic_events').select('attended_at').eq('id', id).maybeSingle();
          if (r != null && r['attended_at'] != null) return; // ya lo atendieron
        } catch (_) {
          // sin señal: sigue esperando hasta los 2 min
        }
      }
    }
    final info = await PanicLane.remembered(widget.profile.id);
    final numbers = <String>{
      for (final c in (info['contacts'] as List?) ?? const [])
        if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
    }.toList();
    if (numbers.isEmpty) return;
    final me = s.ctx?['guard'] as Map?;
    final place = pos.hasFix ? pos : await rememberedPlace();
    String text(bool queued) => panicSmsText(
          name: (me?['name'] as String?) ?? widget.profile.fullName,
          site: panicGuardPlace(chosen: s.site?['name'] as String?, info: info),
          start: start,
          queued: queued,
          pos: place,
          now: DateTime.now(),
          phone: me?['phone'] as String?,
        );
    if (_cancelledPanics.contains(id)) return; // el guarda dijo que fue un error: no se manda SMS de respaldo
    final started = await PanicLane.startSms(id: id, pressedAt: start, numbers: numbers, text: text(queued), textReceived: text(false));
    if (!started) return;
    if (!queued) await PanicLane.markSent(id);
    await PanicLane.followSms(id, start,
        onSms: (p) => progress.value = progress.value.withSmsOf(p), received: () => progress.value.received || !s.store.outbox.any((o) => o.id == id));
  }

  /// Pánico del guarda. Sale por el CARRIL PROPIO del teléfono (servicio de Android con la llave del teléfono):
  /// no espera en la cola de registros, no necesita sesión ni sitio elegido, y sigue aunque la app se cierre.
  /// Sin carril (web, o teléfono que aún no tiene llave) sale con la sesión y, si falla, queda en la cola,
  /// donde va primero. [progress] dice en pantalla lo que de verdad pasó.
  Future<bool> _sendPanic(String id, Place pos, ValueNotifier<PanicProgress> progress) async {
    final s = _s;
    if (s == null) return false; // la pantalla del guarda aún no terminó de abrir
    final uid = widget.profile.id;
    final info = await PanicLane.remembered(uid);
    // Sin sitio elegido el pánico sale igual: el servidor lo pone en el sitio del guarda (`panic_site_for`).
    final siteId = (s.site?['site_id'] ?? info['site_id']) as String?;
    final siteName = panicGuardPlace(chosen: s.site?['name'] as String?, info: info);
    final start = progress.value.pressedAt;
    final params = <String, dynamic>{
      'p_id': id,
      'p_site_id': siteId,
      'p_post_id': s.dutyPost?['id'],
      'p_lat': pos.lat,
      'p_lng': pos.lng,
      'p_happened_at': start.toUtc().toIso8601String(),
    };
    if (siteId != null) unawaited(s.store.enqueueEvidence('panic', id, siteId, pos, start));
    final me = s.ctx?['guard'] as Map?;
    final onLane = await PanicLane.fire(
      uid: uid,
      id: id,
      siteId: siteId,
      postId: s.dutyPost?['id'] as String?,
      pos: pos,
      senderName: (me?['name'] as String?) ?? widget.profile.fullName,
      senderPhone: me?['phone'] as String?,
      siteName: siteName,
      noSession: supabase.auth.currentSession == null,
    );
    if (onLane) {
      _panicFollow[id]?.cancel();
      _panicFollow[id] = PanicLane.follow(
        id,
        progress,
        onReceived: () => unawaited(s.refresh()), // aparece la tarjeta "Llenar el parte"
        // La llave del teléfono ya no vale: lo manda la app con la sesión (el SMS lo sigue llevando el carril).
        onKeyBad: () {
          unawaited(PanicLane.watchAttended(id, start, () async {
            final r = await supabase
                .from('panic_events')
                .select('attended_at, closed_at')
                .eq('id', id)
                .maybeSingle()
                .timeout(const Duration(seconds: 8));
            return r != null && (r['attended_at'] != null || r['closed_at'] != null);
          }));
          return _sendPanicBySession(s, id, params, pos, progress, backup: false);
        },
      );
      // Pasado el tiempo en que algo puede cambiar, se deja de preguntar.
      Timer(const Duration(minutes: 15), () => _panicFollow.remove(id)?.cancel());
      return true;
    }
    progress.value = progress.value.copyWith(onlyWhileOpen: true); // sin carril, lo intenta la app
    await _sendPanicBySession(s, id, params, pos, progress, backup: true);
    return true;
  }

  final Map<String, Timer> _panicFollow = {};

  /// Pánicos que el carril no pudo mandar porque el servidor rechazó su llave, quizá con la app cerrada: los manda
  /// la app con la sesión. Sin esto quedaban sin dueño: el carril ya no insistía y nadie más sabía de ellos.
  Future<void> _recoverPanics() async {
    final s = _s;
    if (s == null || _recovering) return;
    _recovering = true;
    try {
      await PanicLane.recover(
        widget.profile.id,
        handled: (id) => _panicFollow.containsKey(id) || s.store.outbox.any((o) => o.id == id),
        send: (params, at) => _sendPanicBySession(s, params['p_id'] as String, params, const Place(),
            ValueNotifier(PanicProgress(pressedAt: at)), backup: false), // el SMS ya lo llevó el carril
      );
    } finally {
      _recovering = false;
    }
  }

  bool _recovering = false;

  /// Envío con la sesión de la app. Si no sale, queda en la cola del guarda (donde el pánico va primero).
  Future<void> _sendPanicBySession(GuardSession s, String id, Map<String, dynamic> params, Place pos,
      ValueNotifier<PanicProgress> progress, {required bool backup}) async {
    final start = progress.value.pressedAt;
    try {
      await supabase.rpc('trigger_panic', params: params).timeout(const Duration(seconds: 8));
      progress.value = progress.value.copyWith(receivedAt: DateTime.now());
      unawaited(PanicLane.markSent(id));
      unawaited(s.refresh()); // aparece la tarjeta "Llenar el parte"
      if (backup) unawaited(_panicBackup(id, false, pos, start, progress));
    } on PostgrestException catch (e, st) {
      ErrorReporter.report(e, st, area: 'panico-guarda');
      if (panicRefusedForever(e.code)) {
        // Rechazo definitivo del servidor: se le dice al guarda con el motivo real, no "revise la señal".
        unawaited(PanicLane.markRefused(id, e.message));
        progress.value = progress.value.copyWith(refused: true, serverMessage: e.message);
        return;
      }
      await _queuePanic(s, id, params, pos, progress, backup: backup);
    } catch (e, st) {
      // Sin señal: el pánico nunca se descarta. Queda en la cola y sale el SMS de respaldo.
      ErrorReporter.reportUnlessOffline(e, st, area: 'panico-guarda');
      await _queuePanic(s, id, params, pos, progress, backup: backup);
    }
  }

  Future<void> _queuePanic(GuardSession s, String id, Map<String, dynamic> params, Place pos, ValueNotifier<PanicProgress> progress,
      {required bool backup}) async {
    final start = progress.value.pressedAt;
    await s.enqueue(GuardOp(id: id, kind: 'panic', label: 'Pánico', at: start, params: params));
    unawaited(s.sync());
    if (backup) unawaited(_panicBackup(id, true, pos, start, progress));
  }

  /// "Fue un error": llega como evento. Si el pánico aún no llegó al servidor, el aviso va detrás de él.
  Future<void> _cancelPanic(String id) async {
    final s = _s;
    if (s == null) return;
    _cancelledPanics.add(id);
    unawaited(PanicLane.cancel(id)); // el carril sigue mandando el pánico, pero ya no manda el SMS
    try {
      await supabase.rpc('panic_guard_cancel', params: {'p_id': id}).timeout(const Duration(seconds: 8));
      return;
    } catch (_) {
      // Sin señal, o el pánico todavía no está en el servidor: la nota queda en la cola y se reintenta.
    }
    await s.enqueue(GuardOp(id: newId(), kind: 'panic_cancel', label: 'Pánico: fue un error', at: DateTime.now(), params: {'p_id': id}));
    unawaited(s.sync());
  }

  final Set<String> _cancelledPanics = {};

  Future<void> _claimPhone() async {
    try {
      await DutyPhone.claim(widget.profile.id);
    } catch (e) {
      // Sin señal: el latido (cada 3 min) y "Reintentar" vuelven a preguntar; nunca bloquea por falta de respuesta.
      debugPrint('El puesto manda: sin respuesta del servidor ($e)');
    }
  }

  void _changed() {
    if (mounted) setState(() {});
    _syncDutyService();
  }

  /// A qué sitio y a quién va el SMS del pánico: se renueva solo cuando la lista está vieja (`FreshContacts`).
  void _freshContacts({bool force = false}) {
    final s = _s;
    if (s == null) return;
    unawaited(PanicLane.keepFresh(widget.profile.id, siteId: s.site?['site_id'] as String?, force: force));
  }

  /// Mientras está de turno, Android muestra "Turno activo en Sitio X" y no duerme la app (solo APK).
  void _syncDutyService() {
    final s = _s;
    if (s == null || !NativeAlarm.available) return;
    final on = s.reports; // de turno, o en camino a cubrir
    if (on == _dutyOn) return;
    _dutyOn = on;
    if (on) {
      _freshContacts(force: true); // empezó el turno: quién es su supervisor y sus compañeros pudo cambiar
      unawaited(_beat?.start() ?? Future<void>.value());
    } else {
      NativeAlarm.dutyStop();
    }
  }

  /// Pide que Android deje la app sin límite de batería (si no lo ha hecho). A lo más una vez cada 3 días.
  Future<void> _askBattery() async {
    if (!NativeAlarm.available || !mounted) return;
    try {
      if (await NativeAlarm.batteryOk()) return;
      final prefs = await SharedPreferences.getInstance();
      final key = 'battery_asked:${widget.profile.id}';
      final last = DateTime.tryParse(prefs.getString(key) ?? '');
      if (last != null && DateTime.now().difference(last).inDays < 3) return;
      await prefs.setString(key, DateTime.now().toIso8601String());
      if (!mounted) return;
      final go = await askYesNo(context, 'Deje trabajar a la app con la pantalla apagada',
          sub: 'Para que el pánico y el envío de sus registros no se corten, el teléfono debe dejar esta app sin '
              'límite de batería. Toque "Permitir" y acepte en la pantalla que se abre.',
          yes: 'Permitir',
          no: 'Ahora no');
      if (go) await NativeAlarm.requestBattery();
    } catch (_) {
      // Si el teléfono no deja preguntarlo, el turno sigue normal.
    }
  }

  Future<void> _open() async {
    final store = await GuardStore.open(widget.profile.id);
    final s = GuardSession(store, widget.profile)..addListener(_changed);
    if (!mounted) return;
    _beat = GuardBeat(s);
    setState(() => _s = s);
    await s.refresh();
    if (!mounted) return;
    setState(() => _loading = false);
    // Llave de pánico sin sesión: si después le cambian la clave, el pánico sigue saliendo.
    // El carril propio del pánico recibe esa llave y guarda, con señal, a qué sitio y a quién va el SMS.
    unawaited(PhoneId.get()
        .then((k) => PanicTicket.refresh(widget.profile.id, phoneKey: k))
        .then((_) => PanicLane.configure(widget.profile.id)));
    _freshContacts(force: true);
    unawaited(PanicLane.resume());
    unawaited(PanicLane.resumeSms()); // los SMS de un pánico que mandó la app sin llave
    unawaited(_recoverPanics());
    // El puesto manda: ¿este teléfono es el del turno? (sin turno gana este y las otras sesiones se cierran).
    DutyPhone.otherSince.addListener(_changed);
    unawaited(_claimPhone());
    _syncDutyService();
    // Fuera de turno no debe quedar ninguna notificación fija de "Turno activo" de una sesión anterior.
    if (!s.reports) unawaited(NativeAlarm.dutyStop());
    unawaited(_refreshGps());
    // El interruptor de ubicación del teléfono avisa al momento (no hay que esperar la vuelta de 45 s).
    try {
      _gpsWatch = Geolocator.getServiceStatusStream().listen((_) => _refreshGps(), onError: (_) {});
    } catch (_) {}
    await _askBeatNotice();
    unawaited(_askTrackNotice());
    unawaited(_openCaseNotice());
    unawaited(_openFaultNotice());
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _tick());
  }

  /// "Voy" tocado en la alarma de pánico de un compañero: se registra YA (no espera a ninguna pantalla) y se muestra a quién va.
  bool _voying = false;
  Future<void> _voyNotice() async {
    final m = NoticeRouter.instance.pending.value;
    if (!mounted || _voying || m == null || !NoticeRouter.isPanicVoy(m)) return;
    _voying = true;
    try {
      NoticeRouter.instance.take(NoticeRouter.isPanicVoy);
      Map<String, dynamic> info = {};
      try {
        info = Map<String, dynamic>.from(jsonDecode(m['info'] ?? '{}') as Map);
      } catch (_) {}
      final r = await PanicVoy.say(m['event_id']!);
      if (!mounted) return;
      await PanicVoy.showConfirmation(context, result: r, info: info);
    } finally {
      _voying = false;
    }
  }

  /// Se tocó el aviso "¿Qué pasó?": se va a Inicio, donde la pregunta se abre sola (ReturnQuestionBanner).
  void _returnNotice() {
    if (NoticeRouter.instance.take(NoticeRouter.isReturnQuestion) != null && mounted) setState(() => _tab = 0);
  }

  /// Se tocó un aviso de caso (cierre, respuesta): se abre esa conversación. Nunca encima de un ingreso o salida
  /// en curso: si hay otra pantalla encima, el aviso espera y se atiende al volver al inicio.
  bool _caseOpening = false;
  Future<void> _openCaseNotice() async {
    final s = _s;
    final m = NoticeRouter.instance.pending.value;
    if (s == null || !mounted || _caseOpening || m == null || !NoticeRouter.isCase(m)) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _caseOpening = true;
    try {
      NoticeRouter.instance.take(NoticeRouter.isCase);
      await s.refresh();
      if (!mounted) return;
      Map<String, dynamic>? t;
      for (final x in s.alertThreads) {
        if (x['alert_id'] == m['alert_id']) t = x;
      }
      if (t == null) {
        await showDone(context,
            title: 'Ese caso ya no está disponible', sub: 'Quedó cerrado hace tiempo.', color: gNavy);
        return;
      }
      setState(() => _tab = 0);
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GuardAlertChatPage(session: s, thread: t!)));
      _changed();
    } finally {
      _caseOpening = false;
    }
  }

  /// Se tocó el aviso de una falta suya: se abre "Mis faltas" en esa falta. La página la busca y, si no carga, lo dice y deja
  /// reintentar. Igual que el de un caso, espera si hay un ingreso o una salida en curso.
  Future<void> _openFaultNotice() async {
    final s = _s;
    final m = NoticeRouter.instance.pending.value;
    if (s == null || !mounted || _caseOpening || m == null || !NoticeRouter.isFault(m)) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _caseOpening = true;
    try {
      NoticeRouter.instance.take(NoticeRouter.isFault);
      setState(() => _tab = 0);
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GuardFaultsPage(session: s, alertId: m['alert_id'])));
      _changed();
    } finally {
      _caseOpening = false;
    }
  }

  /// Aviso (una sola vez por guarda): qué manda el teléfono durante el turno. Hasta que lo vea no se manda ningún latido.
  Future<void> _askBeatNotice() async {
    final beat = _beat;
    if (beat == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    final key = 'beat_notice:${widget.profile.id}';
    if (prefs.getBool(key) != true) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => guardFrame(
          ctx,
          AlertDialog(
            title: const Text('Su teléfono avisa durante el turno'),
            content: const Text(
                'Mientras tenga el turno iniciado, este teléfono avisa cada 3 minutos: su ubicación aproximada, '
                'la batería y si falta algún permiso. Lo ven su supervisor y la administración de su empresa.\n\n'
                'Fuera del turno no se envía nada.'),
            actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido'))],
          ),
        ),
      );
      await prefs.setBool(key, true);
    }
    beat.enabled = true;
  }

  final _trackNotice = TrackNotice();
  Future<void> _askTrackNotice() async {
    final beat = _beat;
    if (beat == null || !mounted || _voying) return;
    if (await _trackNotice.ask(context, guard: widget.profile.id, asked: beat.trackNotice)) beat.trackNotice = 0;
  }

  Future<void> _tick() async {
    final s = _s;
    if (s == null) return;
    final last = s.lastRefresh;
    if (last == null || s.coverOnWay != null || DateTime.now().difference(last).inMinutes >= 10) {
      await s.refresh();
    } else {
      await s.sync();
    }
    if (mounted) await flushCoverArrivals(context);
    _freshContacts();
    await _beat?.tick();
    unawaited(_askTrackNotice());
    await _refreshGps();
    _changed();
    if (_closing && s.pending == 0) await _signOut();
  }

  Future<void> _signOut() async {
    _timer?.cancel();
    await supabase.auth.signOut();
  }

  // ───────────────────────── Iniciar turno ─────────────────────────

  Future<Place> _locate() async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => guardFrame(
        ctx,
        const Dialog(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: gNavy),
                SizedBox(height: 18),
                Text('Buscando su ubicación…', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                SizedBox(height: 8),
                Text('Puede tardar hasta 20 segundos. No cierre la aplicación.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: gSoft)),
              ],
            ),
          ),
        ),
      ),
    );
    var here = Place.none;
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      final allowed = perm != LocationPermission.denied && perm != LocationPermission.deniedForever;
      if (allowed && await Geolocator.isLocationServiceEnabled()) {
        final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
        );
        here = Place.fromPosition(p);
      }
    } catch (_) {
      // Sin GPS: el servidor lo marca como alerta "sin GPS".
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    return here;
  }

  /// Elegir puesto: cada uno dice cuántos guardas lleva y quién está (si hay señal). Un puesto completo se puede
  /// recibir igual (el saliente pudo irse sin entregar), pero se avisa antes a quién deja sin puesto.
  Future<Map<String, dynamic>?> _choosePost(List<Map<String, dynamic>> posts, {String? exclude}) async {
    final s = _s;
    final occ = <String, Map<String, dynamic>>{};
    try {
      final rows = await supabase.rpc('post_occupancy', params: {'p_site': s?.siteId}).timeout(const Duration(seconds: 6));
      for (final r in rows as List<dynamic>) {
        final m = Map<String, dynamic>.from(r as Map);
        occ[m['post_id'] as String] = m;
      }
    } catch (_) {
      // Sin señal: se elige sin ver quién está.
    }
    if (!mounted) return null;
    final me = supabase.auth.currentUser?.id;
    List<Map<String, dynamic>> others(Map<String, dynamic>? o) => [
          for (final g in (o?['guards'] as List<dynamic>? ?? const []))
            if ((g as Map)['guard_id'] != me) Map<String, dynamic>.from(g),
        ];
    String? occText(Map<String, dynamic>? o) {
      if (o == null) return null;
      final cupo = (o['cupo'] as num?)?.toInt() ?? 1;
      final all = [for (final g in (o['guards'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(g as Map)];
      final names = all.map((g) => (g['guard_id'] == me ? 'usted' : '${g['name'] ?? 'Guarda'}')).join(', ');
      if (all.isEmpty) return 'Libre · lleva $cupo ${cupo == 1 ? 'guarda' : 'guardas'}';
      if (all.length < cupo) return '${all.length} de $cupo · $names';
      return 'Completo · $names';
    }

    final list = [for (final p in posts) if (p['id'] != exclude) p];
    if (list.isEmpty) return null;
    Map<String, dynamic>? chosen;
    if (list.length == 1 && exclude == null) {
      chosen = list.first;
    } else {
      chosen = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (ctx) => guardFrame(
          ctx,
          Dialog(
            insetPadding: const EdgeInsets.all(18),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  GuardTitle(exclude == null ? '¿En qué puesto está?' : '¿A qué puesto se cambia?'),
                  for (final p in list)
                    GuardButton(
                      icon: Icons.shield_rounded,
                      label: p['name'] as String? ?? 'Puesto',
                      sub: occText(occ[p['id']]),
                      color: gNavy,
                      height: 76,
                      onTap: () => Navigator.of(ctx).pop(p),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (chosen == null || !mounted) return null;
    final o = occ[chosen['id']];
    final there = others(o);
    final cupo = (o?['cupo'] as num?)?.toInt() ?? 1;
    if (o != null && there.length >= cupo) {
      final oldest = there.first; // la lista viene por hora de llegada: el que lleva más tiempo va primero
      final who = there.map((g) => '${g['name'] ?? 'Otro guarda'}').join(', ');
      final ok = await askYesNo(context, '${chosen['name']} está completo',
          sub: '$who ya ${there.length == 1 ? 'lo tiene' : 'lo tienen'}. Lo correcto es que primero se lo entreguen. '
              'Si lo recibe igual, ${oldest['name'] ?? 'el otro guarda'} queda sin puesto y su supervisor recibe un aviso.',
          yes: 'Recibirlo igual',
          no: 'Elegir otro',
          color: gRed);
      if (!ok) return null;
    }
    return chosen;
  }

  /// Sin ubicación no se inicia el turno (decisión de Isaac, 2026-12-05): se explica qué falta y el botón lo arregla.
  Future<bool> _ensureGps() async {
    var g = await readGpsState();
    if (g.isOk) return true;
    if (!mounted) return false;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        AlertDialog(
          title: Text(g.title),
          content: const Text('Para iniciar el turno el teléfono debe tener la ubicación (GPS) activa: con ella su supervisor '
              'sabe que usted llegó y que sigue en el puesto.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ahora no')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(g.action)),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return false;
    g = await fixGps(g);
    if (mounted) setState(() => _gps = g);
    if (g.isOk) return true;
    if (mounted) {
      await showDone(context,
          title: 'Falta la ubicación', sub: 'Cuando la active, vuelva aquí y toque "Iniciar turno".', color: gOrange, icon: Icons.location_off_rounded);
    }
    return false;
  }

  /// Inicio de turno estricto y sin ubicación: se puede iniciar con una selfie en el puesto (turno "sin ubicación":
  /// el supervisor recibe aviso y el turno se confirma con la primera ubicación del teléfono). Sin interruptor: como siempre.
  /// Devuelve (seguir, conSelfie).
  /// En un sitio sin GPS con QR en la entrada no se exige: la llegada la prueba el QR (R18); quien sigue en el puesto ([stay]) ya
  /// entró, y le basta su foto.
  Future<({bool go, bool selfie})> _gpsOrSelfie(GuardSession s, {bool stay = false}) async {
    final g = await readGpsState();
    if (g.isOk) return (go: true, selfie: false);
    if (EntryQr.hashFor(s.siteId) != null) return (go: true, selfie: stay);
    if (!s.strictStart) return (go: await _ensureGps(), selfie: false);
    if (!mounted) return (go: false, selfie: false);
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        AlertDialog(
          title: Text(g.title),
          content: const Text('Lo mejor es activar la ubicación (GPS). Si está en un lugar sin señal de GPS, puede iniciar con una '
              'selfie en el puesto: su supervisor recibe un aviso y el turno se confirma cuando el teléfono mande su ubicación '
              'dentro del puesto (donde la ubicación es obligatoria, si tarda demasiado el aviso pasa a rojo).'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop('no'), child: const Text('Ahora no')),
            TextButton(onPressed: () => Navigator.of(ctx).pop('selfie'), child: const Text('Iniciar con selfie')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop('gps'), child: Text(g.action)),
          ],
        ),
      ),
    );
    if (choice == 'selfie') return (go: true, selfie: true);
    if (choice == 'gps') return (go: await _ensureGps(), selfie: false);
    return (go: false, selfie: false);
  }

  /// Selfie en el puesto: solo cámara (frontal), comprimida. Se guarda en el teléfono hasta que se pueda enviar.
  /// Cancelar la foto detiene todo. Si la cámara falla y la foto era [optional] (hay GPS), se sigue sin ella: una cámara
  /// dañada nunca bloquea el turno.
  Future<({bool go, String? path})> _takeSelfie(String id, {bool optional = false}) async {
    try {
      final x = await ImagePicker().pickImage(
          source: ImageSource.camera, maxWidth: 1280, imageQuality: 60, preferredCameraDevice: CameraDevice.front);
      if (x == null) return (go: false, path: null);
      return (go: true, path: await keepPhoto(x.path, 'inicio_$id'));
    } on Exception {
      if (optional) return (go: true, path: null);
      if (mounted) {
        await showDone(context,
            title: 'No se pudo abrir la cámara', sub: 'Sin ubicación y sin selfie no se puede iniciar el turno.', color: gRed, icon: Icons.no_photography_rounded);
      }
      return (go: false, path: null);
    }
  }

  /// Registra el inicio de turno (GPS, y selfie si falta el GPS). Con [stay] es el segundo turno de quien ya tiene el puesto:
  /// siempre pide la foto de la cara. Devuelve si quedó registrado o esperando señal.
  Future<bool> _registerStart(GuardSession s, String siteId, {required bool withSelfie, bool stay = false}) async {
    // Si la empresa exige teléfonos registrados, este debe estarlo (solo el inicio de turno).
    if (!await ensurePhoneAllowed(context, siteId: siteId)) return false;
    if (!mounted) return false;
    final id = newId();
    String? selfie;
    final companyId = (s.ctx?['company'] as Map?)?['id'] as String?;
    if (withSelfie || stay) {
      if (companyId == null) return false;
      final shot = await _takeSelfie(id, optional: !withSelfie);
      if (!shot.go || !mounted) return false;
      selfie = shot.path;
    }
    var pos = Place.none;
    if (!withSelfie) pos = await _locate();
    if (!mounted) return false;
    final site = s.site;
    EntryProof? proof;
    Map<String, dynamic>? entry;
    final qrSite = EntryQr.hashFor(siteId) != null;
    final byQr = !stay && qrSite;
    final outside = !insideByGps(pos,
        lat: (site?['lat'] as num?)?.toDouble(), lng: (site?['lng'] as num?)?.toDouble(), radiusM: site?['radius_m'] as num?);
    if (byQr && outside) {
      // Sitio sin GPS con QR en la entrada (contrato de turnos R18): reemplaza la selfie.
      if (!coverButtonHere) {
        await showDone(context,
            title: 'Inicie turno desde la app', sub: 'En este sitio se escanea el QR de la entrada, y eso solo se hace en la app del teléfono.',
            color: gOrange, icon: Icons.qr_code_2_rounded);
        return false;
      }
      proof = await askEntry(context, siteId: siteId, id: id);
      if (proof == null || !mounted) return false;
      selfie = proof.photo;
      if (selfie != null && companyId == null) return false;
      entry = proof.toJson(id, now: pos, last: await lastKnownPlace());
      if (!mounted) return false;
    } else if (stay && qrSite && outside) {
      // "Sigo en el puesto" sin una ubicación que lo pruebe: la prueba es su foto, así que aquí no puede faltar.
      if (selfie == null) {
        await showDone(context,
            title: 'No se pudo abrir la cámara',
            sub: 'Sin ubicación y sin foto no se puede confirmar que sigue en el puesto. Llame a su supervisor: usted todavía tiene el puesto.',
            color: gRed,
            icon: Icons.no_photography_rounded);
        return false;
      }
      entry = stayEntry(now: pos, last: await lastKnownPlace());
      if (!mounted) return false;
    } else if (!qrSite && s.strictStart && pos.weak) {
      // Estricto: sin posición, o con una precisión peor que 100 m, se trata como "sin GPS" y va por la selfie.
      if (selfie == null) {
        if (companyId == null) return false;
        final shot = await _takeSelfie(id);
        if (!shot.go || !mounted) return false;
        selfie = shot.path;
      }
      pos = Place.none;
    }
    await s.enqueue(GuardOp(
      id: id,
      kind: 'verification',
      label: stay ? 'Sigo en el puesto' : 'Inicio de turno',
      at: DateTime.now(),
      params: {
        'p_client_id': id,
        'p_site_id': siteId,
        'p_device_id': null,
        'p_kind': 'shift_start',
        'p_method': 'password_fallback',
        'p_face_score': null,
        'p_matched_guard_id': null,
        'p_lat': pos.lat,
        'p_lng': pos.lng,
        'p_accuracy_m': pos.accuracyM,
        'p_fallback_reason': 'reconocimiento facial no instalado',
        'p_photo_path': selfie == null ? null : '$companyId/$siteId/$id.jpg',
        'p_happened_at': DateTime.now().toUtc().toIso8601String(),
        'p_phone_key': await PhoneId.get(),
        '_clock': await PhoneClock.stamp(goodAt: s.store.serverSeenAt),
        if (entry != null) 'p_entry': entry,
      },
    ));
    if (selfie != null) {
      // Va después del inicio (la cola envía en orden): sube la foto a la ruta que el servidor ya anotó.
      await s.enqueue(GuardOp(
        id: newId(),
        kind: 'verif_photo',
        label: stay ? 'Foto de "Sigo en el puesto"' : (proof != null ? 'Foto de la entrada' : 'Selfie de inicio de turno'),
        at: DateTime.now(),
        params: {
          'local_path': selfie,
          'path': '$companyId/$siteId/$id.jpg',
          'p_verification_id': id,
        },
      ));
    }
    await s.sync();
    if (!mounted) return false;
    // Si el servidor lo rechazó NO se sigue como si nada: se le dice al guarda y ya quedó avisado su supervisor.
    final refusedOp = [...s.store.rejected, ...s.store.held].where((o) => o.id == id).toList();
    if (refusedOp.isNotEmpty) {
      final why = refusedOp.first.error ?? '';
      if (why.contains('teléfono no registrado')) {
        await showDone(context,
            title: 'Este teléfono no puede iniciar turno aquí',
            sub: 'Este sitio solo acepta teléfonos registrados. Su administrador ya fue avisado. '
                'Pida el registro de este teléfono. El botón de pánico sigue funcionando.',
            color: gRed,
            icon: Icons.phonelink_lock_rounded);
        if (mounted) await ensurePhoneAllowed(context, siteId: siteId);
        return false;
      }
      final fix = why.contains('fuera del perímetro') ? '' : ' Para iniciar, escanee el QR de la entrada de este sitio.';
      await showDone(context,
          title: 'El inicio de turno no se aceptó',
          sub: s.strictStart
              ? '$why\nSu supervisor ya fue avisado. ${byQr ? fix.trim() : 'Para iniciar debe estar en el puesto con la ubicación activa (o con selfie si no hay GPS).'}'
              : '$why\nSu supervisor ya fue avisado.${byQr ? fix : (stay ? '' : ' Puede seguir y recibir su puesto.')}',
          color: gOrange,
          icon: Icons.error_rounded);
      if (!mounted) return false;
      if (s.strictStart || stay || byQr) return false;
    } else if (s.store.results[id] != null) {
      // Solo lo que el servidor YA aceptó evita repetir la llegada durante 2 horas. Lo que quedó esperando señal
      // no cuenta: si después el servidor lo rechaza (teléfono no registrado), no debe abrir un hueco de 2 h.
      await s.store.markVerified(siteId);
    }
    return true;
  }

  bool _stayBusy = false;

  /// "Sigo en el puesto": un toque y la foto. El puesto ya es suyo, así que no se vuelve a recibir.
  Future<void> _confirmStay() async {
    final s = _s;
    final siteId = s?.siteId;
    if (s == null || siteId == null || _stayBusy) return;
    setState(() => _stayBusy = true);
    try {
      final gate = await _gpsOrSelfie(s, stay: true);
      if (!gate.go || !mounted) return;
      if (!await _registerStart(s, siteId, withSelfie: gate.selfie, stay: true) || !mounted) return;
      _changed();
      await showDone(context,
          title: 'Listo, sigue en el puesto',
          sub: s.online ? 'Quedó registrado su segundo turno.' : 'No hay señal: se envía solo cuando vuelva.');
    } finally {
      if (mounted) setState(() => _stayBusy = false);
    }
  }

  Future<void> _startShift() async {
    final s = _s;
    final site = s?.site;
    if (s == null || site == null) return;
    if (s.online) await EntryQr.load(); // ¿acaban de crear o cambiar el QR de la entrada?
    if (!mounted) return;
    final gate = await _gpsOrSelfie(s);
    if (!gate.go) return;
    final withSelfie = gate.selfie;
    // Xiaomi/Redmi/Poco: sin "Otros permisos" y la prueba de alarma no se inicia turno (#1). Solo aquí.
    if (!mounted || !await ensureAlarmReady(context) || !mounted) return;
    s.startLost = false;
    final posts = s.posts;
    if (posts.isEmpty) {
      await showDone(context,
          title: 'Este sitio no tiene puestos', sub: 'Llame a su supervisor.', color: gOrange, icon: Icons.info_rounded);
      return;
    }
    final post = await _choosePost(posts.length > 1 ? posts : [s.myPost ?? posts.first]);
    if (post == null || !mounted) return;
    final siteId = site['site_id'] as String;

    // 1. Llegada con GPS (sin cara mientras no exista el reconocimiento facial).
    if (!s.store.recentlyVerified(siteId) && !await _registerStart(s, siteId, withSelfie: withSelfie)) return;
    if (!mounted) return;

    // 2. Consignas del puesto.
    var ordersSeen = false;
    final orders = ((post['orders'] as String?) ?? '').trim();
    if (orders.isNotEmpty) {
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => _OrdersPage(postName: post['name'] as String? ?? 'Puesto', orders: orders)),
      );
      if (ok != true || !mounted) return;
      ordersSeen = true;
    }

    // 3. Recibir el puesto.
    final received = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => GuardChecklistPage(session: s, post: post, kind: 'reception', ordersSeen: ordersSeen),
      ),
    );
    if (received == true) {
      _changed();
      await _askBattery();
    }
  }

  // ───────────────────────── Entregar y salir ─────────────────────────

  /// Un caso abierto con su supervisor: si hay mensaje nuevo se nota (borde y letrero), si no, discreto.
  Widget _threadCard(GuardSession s, Map<String, dynamic> t) {
    final unread = t['unread'] == true;
    final msgs = (t['messages'] as List?) ?? const [];
    final last = msgs.isEmpty ? null : Map<String, dynamic>.from(msgs.last as Map);
    final who = last == null ? '' : (last['role'] == 'guard' ? 'Yo' : (last['name'] ?? 'Su supervisor')).toString();
    return GuardCard(
      color: unread ? const Color(0xFFFFF3C4) : Colors.white,
      border: unread ? gOrange : gBlue,
      child: InkWell(
        onTap: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => GuardAlertChatPage(session: s, thread: t)));
          _changed();
        },
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (unread)
            const Text('● MENSAJE NUEVO', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: gOrange)),
          Text(t['title'] as String? ?? 'Alerta', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          if (last != null)
            Text('$who: ${last['body']}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 18, fontWeight: unread ? FontWeight.w800 : FontWeight.w500, color: gSoft)),
          const Text('Toque para ver y responder', style: TextStyle(fontSize: 16, color: gBlue, fontWeight: FontWeight.w700)),
        ]),
      ),
    );
  }

  /// Un solo caso: su tarjeta. Varios: una tarjeta con el contador que se abre para ver todos.
  List<Widget> _messages(GuardSession s) {
    final list = s.openThreads;
    if (list.isEmpty) return const [];
    if (list.length == 1) return [_threadCard(s, list.first)];
    final unread = list.where((t) => t['unread'] == true).length;
    return [
      GuardCard(
        color: unread > 0 ? const Color(0xFFFFF3C4) : Colors.white,
        border: unread > 0 ? gOrange : gBlue,
        child: InkWell(
          onTap: () => setState(() => _allThreads = !_allThreads),
          child: Row(children: [
            Icon(Icons.forum_rounded, color: unread > 0 ? gOrange : gBlue, size: 30),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${list.length} mensajes de su supervisor',
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                Text(unread > 0 ? '$unread sin leer' : 'Todos leídos',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: unread > 0 ? gOrange : gSoft)),
              ]),
            ),
            Icon(_allThreads ? Icons.expand_less_rounded : Icons.expand_more_rounded, color: gSoft),
          ]),
        ),
      ),
      if (_allThreads) for (final t in list) _threadCard(s, t),
      const SizedBox(height: 4),
    ];
  }

  /// "Qué sigue" estando de turno: faltando 30 min o menos (o ya pasada la hora), entregar el puesto.
  /// Mientras tanto, una línea tranquila con la hora de salida; las fotos y rondas aparecen abajo cuando tocan.
  List<Widget> _nextWhenOnDuty(GuardSession s) {
    // Turno doble: ya empezó el segundo, o el primero está por terminar y él mismo sigue: no se le pide entregar.
    final now = DateTime.now();
    final stay = s.stay;
    if (stay != null && stay.startsAt.difference(now) <= const Duration(minutes: 30)) {
      return [StayOnPostCard(shift: stay, now: now, busy: _stayBusy, onConfirm: _confirmStay)];
    }
    final sh = s.shift ?? s.covering;
    final end = sh == null ? null : DateTime.tryParse('${sh['ends_at']}')?.toLocal();
    final start = sh == null ? null : DateTime.tryParse('${sh['starts_at'] ?? sh['since']}')?.toLocal();
    if (end == null || start == null || start.isAfter(DateTime.now())) return const [];
    final left = end.difference(DateTime.now());
    if (left <= const Duration(minutes: 30)) {
      return [
        GuardMainButton(label: 'Entregar el puesto', color: gNavy, onTap: _deliver),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
          child: Text('Su turno termina a las ${hhmm(end)}. Llame a su relevo y entregue el puesto.',
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, color: gSoft)),
        ),
      ];
    }
    // "En su puesto" solo si el servidor lo confirma (contrato de turnos, R2); si no, solo la hora de salida.
    final ok = s.dutyConfirmed;
    return [
      GuardCard(
        child: Row(children: [
          Icon(ok ? Icons.verified_user_rounded : Icons.schedule_rounded, color: ok ? gGreen : gSoft, size: 28),
          const SizedBox(width: 10),
          Expanded(
            child: Text('${ok ? 'En su puesto · su' : 'Su'} turno termina a las ${hhmm(end)}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
        ]),
      ),
    ];
  }

  /// Cambiar de puesto dentro del mismo sitio sin cerrar el turno: entrega lo del puesto viejo, recibe lo del
  /// nuevo y se manda en un solo registro (sirve sin señal). El turno, el latido y las alertas siguen igual.
  Future<void> _rotate() async {
    final s = _s;
    final from = s?.dutyPost;
    if (s == null || from == null) return;
    final to = await _choosePost(s.posts, exclude: from['id'] as String);
    if (to == null || !mounted) return;
    var ordersSeen = false;
    final orders = ((to['orders'] as String?) ?? '').trim();
    if (orders.isNotEmpty) {
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => _OrdersPage(postName: to['name'] as String? ?? 'Puesto', orders: orders)),
      );
      if (ok != true || !mounted) return;
      ordersSeen = true;
    }
    final give = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => GuardChecklistPage(session: s, post: from, kind: 'delivery', collect: true)),
    );
    if (give is! List || !mounted) return;
    final take = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(
          builder: (_) => GuardChecklistPage(session: s, post: to, kind: 'reception', ordersSeen: ordersSeen, collect: true)),
    );
    if (take is! List || !mounted) return;
    final id = newId();
    await s.rotate(GuardOp(
      id: id,
      kind: 'rotate',
      label: 'Cambio de puesto · ${from['name']} → ${to['name']}',
      at: DateTime.now(),
      params: {
        'p_client_id': id,
        'p_from_post': from['id'],
        'p_from_items': give,
        'p_to_post': to['id'],
        'p_to_items': take,
        'p_orders_seen': ordersSeen,
        'p_shift_id': s.shift?['id'],
        'p_lat': null,
        'p_lng': null,
        'p_happened_at': DateTime.now().toUtc().toIso8601String(),
        '_clock': await PhoneClock.stamp(goodAt: s.store.serverSeenAt),
      },
    ));
    if (!mounted) return;
    _changed();
    final stuck = s.store.rejected.any((o) => o.id == id) || s.store.held.any((o) => o.id == id);
    final res = s.store.results[id];
    final sev = res is Map
        ? ((res['reception'] as Map?)?['severity'] ?? (res['delivery'] as Map?)?['severity']) as String?
        : null;
    if (stuck) {
      await showDone(context,
          title: 'No se aceptó el cambio',
          sub: s.dutyPost == null
              ? 'Ya no tiene ${from['name']} y tampoco tiene ${to['name']}. Avise a su supervisor.'
              : 'Todavía no tiene ${to['name']}: su puesto sigue siendo ${s.dutyPost!['name']}. Avise a su supervisor.',
          color: gRed,
          icon: Icons.error_rounded);
    } else if (res == null) {
      await showDone(context,
          title: 'Cambio guardado en el teléfono',
          sub: '${s.online ? 'El servidor no lo pudo guardar todavía' : 'No hay señal'}. '
              '${s.unconfirmedMove == null ? '' : '${s.unconfirmedMove!.text}. '}'
              'Se envía solo; en Inicio verá cuándo queda confirmado.',
          color: gAmber,
          icon: Icons.cloud_off_rounded);
    } else if (sev != null) {
      await showDone(context,
          title: 'Ahora está en ${to['name']}, con novedades',
          sub: 'Se avisó al supervisor. Su turno sigue.',
          color: sev == 'red' ? gRed : gOrange,
          icon: Icons.report_rounded);
    } else {
      await showDone(context, title: 'Ahora está en ${to['name']}', sub: 'Entregó ${from['name']}. Su turno sigue.');
    }
  }

  Future<void> _deliver() async {
    final s = _s;
    final post = s?.dutyPost;
    if (s == null || post == null) return;
    // Entregar antes de la hora de salida deja el puesto solo: se pide confirmar y se avisa al supervisor.
    final now = DateTime.now();
    for (final raw in (s.ctx?['shifts'] as List<dynamic>? ?? const [])) {
      final sh = Map<String, dynamic>.from(raw as Map);
      if (sh['site_id'] != s.siteId) continue;
      final st = DateTime.tryParse(sh['starts_at'] as String? ?? '');
      final en = DateTime.tryParse(sh['ends_at'] as String? ?? '');
      if (st == null || en == null || st.isAfter(now) || !en.isAfter(now.add(const Duration(minutes: 15)))) continue;
      final go = await askYesNo(context, 'Su turno termina a las ${hhmm(en.toLocal())}',
          sub: 'Si entrega ahora, el puesto queda sin guarda y su supervisor recibe un aviso. ¿Entregar de todos modos?',
          yes: 'Entregar', no: 'Seguir en el puesto', color: gRed);
      if (!go || !mounted) return;
      break;
    }
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => GuardChecklistPage(session: s, post: post, kind: 'delivery')),
    );
    if (ok != true || !mounted) return;
    await s.store.setDuty(null);
    _changed();
    if (!mounted) return;
    final close = await askYesNo(context, '¿Terminó su turno?',
        sub: 'Cierre sesión para que el siguiente guarda entre con su usuario.',
        yes: 'Sí, cerrar sesión',
        no: 'No, sigo aquí');
    if (close) await _closeSession();
  }

  Future<void> _closeSession() async {
    final s = _s;
    if (s == null) return;
    if (s.onDuty) {
      final deliver = await askYesNo(context, 'Todavía tiene el puesto',
          sub: 'Antes de salir, entregue el puesto.', yes: 'Entregar el puesto', no: 'Cancelar', color: gRed);
      if (deliver) await _deliver();
      return;
    }
    await s.sync();
    if (!mounted) return;
    if (s.pending == 0) {
      // Confirmar antes de salir (#M27): un toque sin querer no debe cerrar la sesión.
      final out = await askYesNo(context, '¿Cerrar sesión?',
          sub: 'Para volver a entrar necesitará su usuario y contraseña.', yes: 'Cerrar sesión', no: 'Cancelar', color: gSoft);
      if (out && mounted) await _signOut();
      return;
    }
    final wait = await askYesNo(context, 'Hay ${s.pending} registros sin enviar',
        sub: 'Se envían solos cuando haya señal, pero solo con su usuario. Lo mejor es esperar con la app abierta.',
        yes: 'Esperar la señal',
        no: 'Salir igual',
        color: gAmber);
    if (wait) {
      setState(() => _closing = true);
    } else {
      await _signOut();
    }
  }

  Future<void> _call(String phone) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      if (mounted) await showDone(context, title: 'Llame al $phone', color: gNavy, icon: Icons.phone_rounded);
    }
  }

  Future<void> _photo(String? path) async {
    if (path == null || path == _photoFor) return;
    _photoFor = path;
    try {
      final url = await supabase.storage.from('avatars').createSignedUrl(path, 3600);
      if (mounted) setState(() => _photoUrl = url);
    } catch (_) {
      _photoFor = null; // se reintenta cuando haya señal
    }
  }

  // ───────────────────────── Pantalla ─────────────────────────

  Widget _simple(String title, String sub, {List<Widget> extra = const [], Future<void> Function()? onRetry}) {
    return GuardPage(
      title: 'Guarda',
      children: [
        GuardTitle(title, sub: sub),
        ...extra,
        GuardButton(icon: Icons.refresh_rounded, label: 'Reintentar', color: gNavy, onTap: onRetry ?? () => _s?.refresh()),
        GuardButton(icon: Icons.logout_rounded, label: 'Cerrar sesión', color: gSoft, onTap: () => confirmSignOut(context)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null || (_loading && s.ctx == null)) {
      return guardFrame(context, const Scaffold(body: Center(child: CircularProgressIndicator(color: gNavy))));
    }
    if (s.ctx == null) {
      return _simple('Necesita señal', 'La primera vez el teléfono debe tener internet para bajar sus datos. Después funciona sin señal.', extra: [
        // Sin datos todavía no hay a quién avisar por la app: la llamada sí funciona.
        for (final n in nationalEmergency)
          GuardButton(icon: n.icon, label: 'Llamar: ${n.label} · ${n.phone}', color: gRed, onTap: () => callNumber(n.phone)),
      ]);
    }
    final other = DutyPhone.otherSince.value;
    if (other != null) {
      // El pánico sigue en la página (GuardPage lo muestra); cerrar sesión también.
      return _simple(
          'Está de turno en otro teléfono',
          'Su turno está en otro teléfono desde las ${hhmm(other)}. Desde este no puede trabajar el turno. '
              'Entregue el puesto en ese teléfono o pida a su supervisor que lo pase. Si es una emergencia, el pánico funciona aquí.',
          onRetry: _claimPhone);
    }
    if (s.sites.isEmpty) {
      return _simple('No tiene sitio asignado',
          'Llame a su supervisor para que lo asignen a un sitio. Si es una emergencia, el pánico funciona aquí.');
    }
    final site = s.site;
    if (site == null) {
      return GuardPage(
        title: 'Elija su sitio',
        children: [
          GuardTitle('¿Dónde está hoy?', sub: 'Hola, ${widget.profile.firstName}'),
          for (final x in s.sites)
            GuardButton(
              icon: Icons.place_rounded,
              label: x['name'] as String? ?? 'Sitio',
              sub: x['address'] as String?,
              color: gNavy,
              onTap: () => s.chooseSite(x['site_id'] as String),
            ),
        ],
      );
    }
    if (_closing) {
      return GuardPage(
        title: 'Cerrando sesión',
        children: [
          GuardTitle('Esperando señal…',
              sub: 'Faltan ${s.pending} registros por enviar. Deje la app abierta: cuando haya señal se envían y se cierra la sesión sola.'),
          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(color: gNavy))),
          GuardButton(icon: Icons.sync_rounded, label: 'Intentar ahora', color: gNavy, onTap: _tick),
          GuardButton(icon: Icons.logout_rounded, label: 'Salir igual', color: gSoft, onTap: _signOut),
        ],
      );
    }

    final duty = s.dutyPost;
    final state = s.dutyState;
    final shift = s.shift;
    final sup = s.supervisors.isEmpty ? null : s.supervisors.first;
    if (sup != null && s.online) _photo(sup['avatar_path'] as String?);
    final inside = s.visitorControl ? s.store.inside(site['site_id'] as String).length : 0;
    // El avance de tareas empieza en cero con cada turno.
    if (duty == null) WidgetsBinding.instance.addPostFrameCallback((_) => GuardProgress.reset());
    final orders = ((duty?['orders'] as String?) ?? '').trim();
    final phone = sup?['phone'] as String?;
    final cov = s.covering;
    final covSince = cov == null ? null : DateTime.tryParse('${cov['since']}')?.toLocal();
    final coverText = cov == null || covSince == null
        ? null
        : '${cov['for_name'] == null ? 'Cubriendo el puesto sin guarda' : 'Cubriendo a ${cov['for_name']}'} desde las ${hhmm(covSince)}';
    final coverWaiting = cov != null && cov['needs_arrival'] == true && cov['arrived_at'] == null;
    final shiftText = coverText != null
        ? coverText
        : duty != null
        ? switch (state) {
            DutyState.confirmed => 'En turno${s.store.dutySince != null ? ' desde las ${hhmm(s.store.dutySince!)}' : ''}',
            DutyState.unconfirmed =>
              'En turno · sin confirmar${s.store.contextAt != null ? ' desde las ${hhmm(s.store.contextAt!)}' : ''} (sin señal)',
            _ => s.unconfirmedMove?.text ?? 'Pendiente de enviar · el servidor aún no confirma su turno',
          }
        : (shift != null
            ? 'Su turno: ${hhmm(DateTime.parse(shift['starts_at'] as String))} a ${hhmm(DateTime.parse(shift['ends_at'] as String))}'
            : 'Turno sin iniciar');

    final home = GuardPage(
      title: 'Inicio',
      showHeader: false,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Hola,', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: gSoft)),
                    Text(widget.profile.firstName, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.1)),
                    const SizedBox(height: 4),
                    Text('${site['name'] ?? 'Sitio'}${duty != null ? ' · ${duty['name']}' : ''}',
                        style: const TextStyle(fontSize: 15, color: gSoft)),
                    Text(shiftText, style: const TextStyle(fontSize: 15, color: gSoft)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GuardChip(
                  text: duty == null
                      ? 'Sin iniciar'
                      : switch (state) {
                          DutyState.confirmed => 'En turno',
                          DutyState.unconfirmed => 'Sin confirmar',
                          _ => 'Pendiente',
                        },
                  on: duty != null && state == DutyState.confirmed),
            ],
          ),
        ),
        _syncCard(s),
        if (duty != null && s.store.recoveredAt != null) _recoveredCard(s),
        CoverOffCard(tick: s.store.contextAt, supervisorPhone: phone, onCall: _call, padding: const EdgeInsets.only(bottom: 14)),
        if (coverWaiting)
          GuardCard(
            color: const Color(0xFFFFF4E5),
            border: const Color(0xFFE8780C),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                  'Va a cubrir ${cov['site_name'] ?? 'el sitio'}. '
                  '${coverHintFor(cov['site_id'] as String?)}',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              if (coverButtonHere) ...[
                const SizedBox(height: 12),
                CoverArriveAction(
                  shiftId: '${cov['shift_id']}',
                  siteId: cov['site_id'] as String?,
                  builder: (label, icon) => GuardButton(
                    icon: icon,
                    label: label,
                    color: gNavy,
                    height: 68,
                    onTap: _coverBusy
                        ? null
                        : () async {
                            setState(() => _coverBusy = true);
                            final ok = await coverArrive(context, '${cov['shift_id']}', siteId: cov['site_id'] as String?);
                            if (mounted) setState(() => _coverBusy = false);
                            if (ok) await s.refresh();
                          },
                  ),
                ),
              ],
              // Se atrasa o no puede llegar: lo avisa aquí (sin señal, sale al volver).
              CoverDelayButton(item: cov, guard: true, onDone: s.refresh),
              CantArriveButton(shiftId: '${cov['shift_id']}', siteName: cov['site_name'] as String?, onDone: s.refresh),
            ]),
          ),
        // Ubicación del teléfono: cada caso pide una acción distinta (GPS apagado / permiso por dar / permiso bloqueado).
        if (duty != null && !_gps.isOk)
          GuardAlertBanner(
            level: GuardAlertLevel.orange,
            icon: _gps == GpsState.serviceOff ? Icons.location_off_rounded : Icons.location_disabled_rounded,
            title: _gps.title,
            sub: _gps.how,
            onTap: () async {
              final g = await fixGps(_gps);
              if (mounted) setState(() => _gps = g);
            },
          ),
        // Falta otro permiso del teléfono (avisos, batería): se le dice qué activar (el supervisor lo ve en el tablero).
        if (duty != null && (_beat?.missing.isNotEmpty ?? false))
          GuardAlertBanner(
            level: GuardAlertLevel.orange,
            icon: Icons.settings_rounded,
            title: 'Falta activar en el teléfono',
            sub: 'Falta: ${_beat!.missing.join(', ')}. Toque aquí y active el permiso para que su supervisor sepa que está bien.',
            onTap: () async {
              await openAppSettings();
            },
          ),
        // Ya no tiene el puesto (lo cerró la administración, otro guarda lo recibió, lo liberó el sistema): se le dice por qué.
        if (duty == null && s.dutyEnded != null) DutyEndedBanner(ended: s.dutyEnded!),
        // "Iniciar turno" siempre arriba: antes de los mensajes.
        if (duty == null) ...[
          EntryQrNotice(siteId: s.siteId),
          GuardMainButton(label: DutyEndedBanner.canTakeAnother(s.dutyEnded) ? 'Recibir otro puesto' : 'Iniciar turno', onTap: _startShift),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 12),
            child: Text(
                s.staleReception
                    ? 'Toque el botón para empezar su turno de hoy.'
                    : 'Recibir el puesto y revisar el equipo',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16, color: gSoft)),
          ),
        ],
        ReturnQuestionBanner(session: s),
        PendingReportBanner(
          reports: s.pendingReports,
          onTap: (panicId) async {
            await Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => GuardIncidentPage(session: s, panicId: panicId)));
            _changed();
          },
        ),
        // Qué sigue: con el turno por terminar, la acción principal es entregar el puesto.
        if (duty != null) ..._nextWhenOnDuty(s),
        // Los mensajes juntos en una sola tarjeta con su contador.
        ..._messages(s),
        if (duty != null) ShiftProgressBar(
            reports: [for (final r in s.pendingReports) '${r['panic_id']}'],
            docs: s.docs.length,
            unsent: s.pending + s.heldCount + s.rejectedCount),
        if (duty != null) ReliefBanner(siteId: site['site_id'] as String),
        if (duty != null && AppModules.on('fotos')) PhotoTasksPanel(session: s, siteId: site['site_id'] as String),
        if (duty != null && AppModules.on('rondas')) PatrolPanel(session: s, siteId: site['site_id'] as String),
        if (duty != null && s.visitorControl)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: GuardGoButton(
                    label: 'Ingreso',
                    icon: Icons.arrow_forward_rounded,
                    onTap: () async {
                      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => GuardEntryPage(session: s)));
                      _changed();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GuardGoButton(
                    label: 'Salida',
                    icon: Icons.arrow_back_rounded,
                    onTap: () async {
                      await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => GuardInsidePage(session: s)));
                      _changed();
                    },
                  ),
                ),
              ],
            ),
          ),
        GuardListCard(rows: [
          GuardRow(icon: Icons.edit_note_rounded, label: 'Novedad', sub: 'Anotar en la bitácora', onTap: () => setState(() => _tab = 2)),
          if (duty != null && orders.isNotEmpty)
            GuardRow(
              icon: Icons.shield_outlined,
              label: 'Consignas',
              sub: 'Instrucciones del puesto',
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => _OrdersPage(postName: duty['name'] as String? ?? 'Puesto', orders: orders, readOnly: true)),
              ),
            ),
          if (phone != null && phone.isNotEmpty) GuardRow(icon: Icons.phone_rounded, label: 'Llamar a mi supervisor', onTap: () => _call(phone)),
          if (duty != null && s.posts.length > 1)
            GuardRow(icon: Icons.swap_horiz_rounded, label: 'Cambiar de puesto', sub: 'Dentro de este sitio, sin cerrar el turno', onTap: _rotate),
          if (duty != null) GuardRow(icon: Icons.swap_vert_rounded, label: 'Entregar puesto', sub: 'Al terminar su turno', onTap: _deliver),
        ]),
        if (s.faults.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GuardFaultsPage(session: s))),
              icon: Icon(Icons.gavel_rounded, color: s.activeFaults > 0 ? gRed : gSoft),
              label: Text('Mis faltas (${s.activeFaults})${s.toSign > 0 ? ' · ${s.toSign} por firmar' : ''}',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: s.activeFaults > 0 || s.toSign > 0 ? gRed : gSoft)),
            ),
          ),
        if (s.closedThreads.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => GuardClosedCasesPage(session: s))),
              child: const Text('Casos anteriores', style: TextStyle(fontSize: 16, color: gSoft)),
            ),
          ),
        // Sin señal (p. ej. al abrir fuera de turno) no se pueden bajar casos ni faltas: se dice, no desaparecen sin más (#M29).
        if (s.onlineKnown && !s.online && s.faults.isEmpty && s.closedThreads.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: Text('Sin señal: sus conversaciones y faltas aparecen cuando vuelva la señal.',
                style: TextStyle(fontSize: 16, color: gSoft)),
          ),
        if (s.sites.length > 1 && duty == null)
          TextButton(
            onPressed: () => s.store.setSiteId(null).then((_) => _changed()),
            child: const Text('Cambiar de sitio', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          ),
      ],
    );

    final supervisorTab = GuardPage(
      title: 'Supervisor',
      children: [
        if (sup != null)
          _supervisorCard(sup)
        else
          const GuardCard(child: Text('No tiene supervisor asignado.', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
        for (final d in s.docs)
          GuardAlertBanner(
            level: GuardAlertLevel.orange,
            icon: Icons.description_rounded,
            title: '${d['name']}: ${d['status'] == 'missing' ? 'falta entregarlo' : (d['status'] == 'expired' ? 'vencido' : 'vence pronto')}',
            sub: 'Avise a su supervisor.',
          ),
        const SizedBox(height: 8),
        const PushStatusBanner(),
        GuardButton(icon: Icons.logout_rounded, label: 'Cerrar sesión', color: gSoft, onTap: _closeSession),
        const AppVersionText(),
      ],
    );

    final pages = <Widget>[
      home,
      s.visitorControl
          ? GuardInsidePage(session: s)
          : const GuardPage(title: 'Dentro', children: [
              GuardCard(child: Text('Este sitio no tiene control de visitas.', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
            ]),
      GuardLogPage(session: s),
      supervisorTab,
    ];
    return guardFrame(
      context,
      // "Atrás" en otra pestaña vuelve a Inicio en vez de cerrar la app (#19/M15).
      PopScope(
        canPop: _tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _tab != 0) setState(() => _tab = 0);
        },
        child: Scaffold(
          backgroundColor: gBg,
          extendBody: true,
          body: GuardNavScope(child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab])),
          bottomNavigationBar: GuardNavBar(tab: _tab, onTab: (i) => setState(() => _tab = i), inside: inside, visits: s.visitorControl, docs: s.docs.length),
        ),
      ),
    );
  }

  /// El turno se recuperó del servidor (el teléfono lo había perdido): lo anotado sin señal antes pudo no llegar.
  Widget _recoveredCard(GuardSession s) {
    final since = s.store.dutySince;
    return GuardCard(
      color: const Color(0xFFFFF4E5),
      border: gAmber,
      child: InkWell(
        onTap: () => s.store.setRecovered(null).then((_) => _changed()),
        child: Text(
            'Su turno se recuperó del servidor${since != null ? ' (recibió el puesto a las ${hhmm(since)})' : ''}. '
            'Si anotó algo sin señal antes de que el teléfono se reiniciara, pudo no llegar: avise a su supervisor. '
            'Toque aquí para quitar este aviso.',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: gAmber)),
      ),
    );
  }

  Widget _syncCard(GuardSession s) {
    final pending = s.pending;
    final bad = s.rejectedCount;
    final held = s.heldCount;
    if (s.startLost) {
      return GuardCard(
        color: const Color(0xFFFDECEA),
        border: gRed,
        child: const Text(
            'Su inicio de turno no quedó registrado en el servidor. Toque "Iniciar turno" otra vez. '
            'Mientras tanto no está contado como de turno.',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gRed)),
      );
    }
    if (held > 0) {
      return GuardCard(
        color: const Color(0xFFFDECEA),
        border: gRed,
        child: InkWell(
          onTap: _showHeld,
          child: Text(
              '${held == 1 ? '1 registro retenido' : '$held registros retenidos'}: no se aceptan todavía. '
              'Quedan guardados y se vuelven a intentar. Toque aquí y avise a su supervisor.',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gRed)),
        ),
      );
    }
    if (bad > 0) {
      return GuardCard(
        color: const Color(0xFFFDECEA),
        border: gRed,
        child: InkWell(
          onTap: _showRejected,
          child: Text('${bad == 1 ? '1 registro no se aceptó' : '$bad registros no se aceptaron'}. Toque aquí para ver cuál. Su supervisor ya recibe el aviso.',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gRed)),
        ),
      );
    }
    final failing = s.store.failing;
    if (failing.isNotEmpty) {
      final told = failing.every((o) => o.reported);
      return GuardCard(
        color: told ? const Color(0xFFFDECEA) : const Color(0xFFFFF4E5),
        border: told ? gRed : gAmber,
        child: InkWell(
          onTap: () => s.sync(),
          child: Row(
            children: [
              Icon(Icons.sync_problem_rounded, color: told ? gRed : gAmber, size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${failing.length == 1 ? '1 registro no se ha podido guardar: ${failing.first.label}' : '${failing.length} registros no se han podido guardar'}. '
                  'No es la señal, es una falla del sistema. Se sigue intentando solo. '
                  '${told ? 'Su supervisor ya fue avisado.' : 'Si sigue así 10 minutos, se le avisa a su supervisor.'}',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: told ? gRed : gAmber),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (pending > 0) {
      return GuardCard(
        color: const Color(0xFFFFF4E5),
        border: gAmber,
        child: InkWell(
          onTap: () => s.sync(),
          child: Row(
            children: [
              const Icon(Icons.cloud_off_rounded, color: gAmber, size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  pending == 1 ? '1 registro por enviar. Se envía solo cuando haya señal.' : '$pending registros por enviar. Se envían solos cuando haya señal.',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gAmber),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return GuardCard(
      color: const Color(0xFFE8F5E9),
      border: gGreen,
      child: Row(
        children: [
          Icon(!s.onlineKnown ? Icons.cloud_sync_rounded : (s.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded), color: gGreen, size: 30),
          const SizedBox(width: 10),
          Expanded(
            child: Text(!s.onlineKnown ? 'Revisando la conexión…' : (s.online ? 'Todo enviado' : 'Sin señal · nada pendiente'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gGreen)),
          ),
        ],
      ),
    );
  }

  /// Retenidos: no hay botón para borrarlos; salen solos cuando el servidor los acepte.
  Future<void> _showHeld() async {
    final s = _s;
    if (s == null) return;
    final list = s.store.held;
    await showDialog<void>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        AlertDialog(
          title: const Text('Retenidos', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text('${dayHhmm(o.at)} · ${o.label}\n${o.error ?? ''}', style: const TextStyle(fontSize: 17)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                s.sync();
              },
              child: const Text('Reintentar ahora', style: TextStyle(fontSize: 17)),
            ),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar', style: TextStyle(fontSize: 17))),
          ],
        ),
      ),
    );
  }

  Future<void> _showRejected() async {
    final s = _s;
    if (s == null) return;
    final list = s.store.rejected;
    await showDialog<void>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        AlertDialog(
          title: const Text('No se aceptaron', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                        '${dayHhmm(o.at)} · ${o.label}\n${o.error ?? ''}\n'
                        '${o.reported ? 'Ya quedó avisado a su supervisor y a su administrador.' : 'Avisando a su supervisor (necesita señal)…'}',
                        style: const TextStyle(fontSize: 17)),
                  ),
              ],
            ),
          ),
          actions: [
            // Nunca se borra en silencio: solo se quita de esta pantalla lo que ya quedó guardado y avisado en el servidor.
            TextButton(
              onPressed: list.every((o) => o.reported)
                  ? () async {
                      await s.store.clearReported();
                      if (ctx.mounted) Navigator.of(ctx).pop();
                      _changed();
                    }
                  : null,
              child: Text(list.every((o) => o.reported) ? 'Ya está avisado, quitar de mi pantalla' : 'Se podrá quitar cuando se avise',
                  style: const TextStyle(fontSize: 17)),
            ),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar', style: TextStyle(fontSize: 17))),
          ],
        ),
      ),
    );
  }

  Widget _supervisorCard(Map<String, dynamic> sup) {
    final name = sup['name'] as String? ?? 'Supervisor';
    final phone = sup['phone'] as String?;
    final initials = name.trim().isEmpty
        ? '?'
        : name.trim().split(RegExp(r'\s+')).take(2).map((w) => w[0].toUpperCase()).join();
    return GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 40,
                backgroundColor: gNavy,
                foregroundImage: _photoUrl != null ? NetworkImage(_photoUrl!) : null,
                child: Text(initials, style: const TextStyle(fontSize: 26, color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Su supervisor', style: TextStyle(fontSize: 17, color: gSoft)),
                    Text(name, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
                    if (phone != null && phone.isNotEmpty) Text(PhoneRules.current.show(phone), style: const TextStyle(fontSize: 19)),
                  ],
                ),
              ),
            ],
          ),
          if (phone != null && phone.isNotEmpty) ...[
            const SizedBox(height: 12),
            GuardMainButton(label: 'Llamar a mi supervisor', color: gGreen, onTap: () => _call(phone)),
          ],
        ],
      ),
    );
  }
}

/// Consignas del puesto: el guarda las lee y las acepta antes de recibir.
class _OrdersPage extends StatelessWidget {
  const _OrdersPage({required this.postName, required this.orders, this.readOnly = false});
  final String postName;
  final String orders;
  final bool readOnly; // solo para releerlas: se cierra sin "las cumpliré"

  @override
  Widget build(BuildContext context) {
    return GuardPage(
      title: 'Consignas',
      bottom: GuardMainButton(
          label: readOnly ? 'Cerrar' : 'Entendido, las cumpliré', onTap: () => Navigator.of(context).pop(true)),
      children: [
        GuardTitle('Consignas de $postName', sub: readOnly ? 'Instrucciones de su puesto.' : 'Léalas antes de recibir el puesto.'),
        GuardCard(child: Text(orders, style: const TextStyle(fontSize: 21, height: 1.45))),
      ],
    );
  }
}
