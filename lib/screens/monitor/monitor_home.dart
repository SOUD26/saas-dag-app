import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:flutter/services.dart';

import '../../alerts/alert_live.dart';
import '../../alerts/unread_banner.dart';
import '../../push/push_status.dart';
import '../../models/profile.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, kOk, toast;
import '../sites/site_alerts_card.dart';
import 'beep.dart';
import 'monitor_relief.dart';
import '../sites/site_open.dart';
import '../admin/supervisors_status_card.dart';
import '../supervisor/site_board.dart';
import 'wake.dart';
import '../../util/clock.dart';
import '../../util/run_once.dart';
import '../../util/ritmo.dart';
import '../../widgets/load_state.dart';
import '../../widgets/sign_out.dart';

/// Central de monitoreo (plan en `plan-monitoreo`): turno con señal de vida y de presencia,
/// alertas de todos los sitios de la empresa y relevo por código.
/// También la usa un supervisor que cubre monitoreo con un código ([covering]).
class MonitorHome extends StatefulWidget {
  const MonitorHome(
      {super.key,
      required this.profile,
      this.covering = false,
      this.asAdmin = false});
  final Profile profile;
  final bool covering;

  /// El administrador cubre con su propio usuario: al salir de esta pantalla se cierra el turno.
  final bool asAdmin;

  @override
  State<MonitorHome> createState() => _MonitorHomeState();
}

class _MonitorHomeState extends State<MonitorHome> {
  Map<String, dynamic>? _status;
  bool _onDuty = false;
  DateTime? _since;
  bool _busy = false;
  bool _offline = false;
  MonitorRelief? _over; // quien cubría con un código y ya no: por qué, dicho por la base

  // Presencia: si no hay actividad durante [presencia - 1] minutos se pide confirmar (60 s).
  bool _lost = false;
  bool _prompt = false;
  int _promptLeft = 60;
  DateTime _lastActive = DateTime.now();
  bool _activeSinceBeat = true;

  Timer? _beat;
  Timer? _watch;
  Timer? _refresh;
  List<Map<String, dynamic>>? _sites;
  final LoadState _state = LoadState(); // estado de monitoreo y mi turno
  final LoadState _sitesState = LoadState();

  /// Estado de monitoreo y mi turno. Las alertas se actualizan solas (AlertLive).
  late final _statusList = Ritmo(
    _askStatus,
    every: Every.notices,
    gap: Every.notices,
    clock: false,
    got: _gotStatus,
    failed: (_, __) => setState(_state.fail),
  );

  /// Estado de cada sitio (de turno, puntualidad, relevo, alertas). Sin datos de visitas.
  late final _sitesList = Ritmo(
    loadSiteBoard,
    every: Every.notices,
    gap: Every.notices,
    clock: false,
    got: (b) {
      final list = b.sites
        ..removeWhere((x) => x['status'] != 'approved')
        ..sort(SiteLevels.compare); // mismo orden que el supervisor: lo más grave arriba
      setState(() {
        _sites = list;
        b.complete ? _sitesState.ok() : _sitesState.fail();
      });
      return b.complete;
    },
    // Sin la lista, el tablero de alertas sigue funcionando; el fallo se dice en la sección de sitios.
    failed: (_, __) => setState(() {
      _sitesState.fail();
      markUnsure(_sites ?? const []);
    }),
  );

  /// Al día ya: al abrir, "Reintentar" o por algo que hizo la propia persona.
  Future<void> _load() => _statusList.now();
  /// Empezó o terminó el turno: lo que venía en camino todavía dice lo de antes.
  Future<void> _dutyChanged() => _statusList.renew();
  Future<void> _loadSites() => _sitesList.now();

  int get _presMin => (_status?['presence_minutes'] as num?)?.toInt() ?? 20;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
    _load();
    _loadSites();
    // Los avisos en vivo (cambio de una alerta) refrescan el tablero; el reloj de un minuto cubre
    // los cambios que solo dependen de la hora (llegadas tarde, fin de turno).
    AlertLive.instance.start();
    AlertLive.instance.follow(_sitesList);
    _refresh = Timer.periodic(const Duration(seconds: 60), (_) {
      _statusList.notice();
      _sitesList.notice();
      if (_beat != null) keepAwake();
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    AlertLive.instance.unfollow(_sitesList);
    AlertLive.instance.stop();
    _statusList.dispose();
    _sitesList.dispose();
    _beat?.cancel();
    _watch?.cancel();
    _refresh?.cancel();
    sirenStop();
    if (widget.asAdmin && _onDuty) {
      supabase.rpc('monitor_end').then((_) {}, onError: (_) {});
    }
    super.dispose();
  }

  bool _onKey(KeyEvent e) {
    _touch();
    return false;
  }

  void _touch() {
    if (_prompt || _lost) return;
    _lastActive = DateTime.now();
    _activeSinceBeat = true;
  }

  /// Quien cubre con un código pregunta primero si su relevo sigue vigente. Si la pregunta falla (sin conexión), falla la carga como
  /// siempre: no se da por terminado.
  Future<({MonitorRelief? relief, Map<String, dynamic>? status, Map<String, dynamic>? open})> _askStatus() async {
    final relief = widget.covering ? await MonitorRelief.load() : null;
    final me = supabase.auth.currentUser?.id;
    if (me == null || relief?.active == false) return (relief: relief, status: null, open: null);
    // El estado de monitoreo y mi turno abierto se piden a la vez.
    final sF = runOnce(supabase.rpc('monitor_status'));
    final openF = runOnce(supabase
        .from('monitor_shifts')
        .select('id, started_at')
        .eq('user_id', me)
        .isFilter('ended_at', null)
        .maybeSingle());
    await Future.wait<Object?>([sF, openF]);
    return (relief: relief, status: Map<String, dynamic>.from(await sF as Map), open: await openF);
  }

  /// Si el relevo ya no está vigente, se detiene todo y se dice por qué.
  bool _stopIfOver(MonitorRelief r) {
    if (r.active) {
      // Volvió a cubrir con otro código mientras esta pantalla seguía abierta.
      if (_over != null) setState(() => _over = null);
      return false;
    }
    _stopTimers();
    setState(() {
      _over = r;
      _onDuty = false;
      _offline = false;
    });
    return true;
  }

  Future<bool> _reliefOver() async {
    final r = await MonitorRelief.load();
    return !mounted || _stopIfOver(r);
  }

  bool _gotStatus(({MonitorRelief? relief, Map<String, dynamic>? status, Map<String, dynamic>? open}) r) {
    final relief = r.relief;
    if (relief != null && _stopIfOver(relief)) return true;
    if (r.status == null) return true;
    setState(() {
      _status = r.status;
      _state.ok();
      _onDuty = r.open != null;
      _since = DateTime.tryParse((r.open?['started_at'] as String?) ?? '')?.toLocal();
    });
    _onDuty ? _startTimers() : _stopTimers();
    return true;
  }

  void _openSite(String id) => openSite(context,
      siteId: id, known: _sites, asAdmin: widget.asAdmin, covering: widget.covering, reload: _loadSites);

  void _startTimers() {
    keepAwake();
    _beat ??= Timer.periodic(const Duration(seconds: 45), (_) => _sendBeat());
    _watch ??= Timer.periodic(const Duration(seconds: 1), (_) => _tickWatch());
  }

  void _stopTimers() {
    releaseAwake();
    _beat?.cancel();
    _beat = null;
    _watch?.cancel();
    _watch = null;
    if (_prompt || _lost) {
      sirenStop();
      if (mounted) {
        setState(() {
          _prompt = false;
          _lost = false;
        });
      }
    }
  }

  void _tickWatch() {
    if (!_onDuty || _lost || !mounted) return;
    if (_prompt) {
      _promptLeft -= 1;
      if (_promptLeft % 2 == 0) SystemSound.play(SystemSoundType.alert);
      if (_promptLeft <= 0) {
        _missed();
      } else {
        setState(() {});
      }
      return;
    }
    final idle = DateTime.now().difference(_lastActive);
    if (idle >= Duration(minutes: _presMin - 1)) {
      setState(() {
        _prompt = true;
        _promptLeft = 60;
      });
      sirenStart();
    }
  }

  void _confirmPresence() {
    sirenStop();
    sirenUnlock();
    setState(() {
      _prompt = false;
      _lastActive = DateTime.now();
      _activeSinceBeat = true;
    });
    _sendBeat();
  }

  void _missed() {
    sirenStop();
    setState(() {
      _prompt = false;
      _lost = true;
    });
    _sendBeat(missed: true);
  }

  void _backToDuty() {
    sirenUnlock();
    setState(() {
      _lost = false;
      _lastActive = DateTime.now();
      _activeSinceBeat = true;
    });
    _sendBeat();
  }

  Future<void> _sendBeat({bool missed = false}) async {
    if (!_onDuty) return;
    final present = _activeSinceBeat && !_lost && !_prompt && !missed;
    _activeSinceBeat = false;
    try {
      final r = await supabase.rpc('monitor_beat',
          params: {'p_present': present, 'p_missed': missed});
      if (!mounted) return;
      if (r is Map && r['on_duty'] == false) {
        if (widget.covering && await _reliefOver()) return;
        if (!mounted) return;
        _stopTimers();
        setState(() => _onDuty = false);
        toast(context, 'Su turno ya no está activo.');
        await _dutyChanged();
        return;
      }
      if (_offline) setState(() => _offline = false);
    } catch (_) {
      // La base también rechaza el latido de quien ya no cubre: eso no es falta de conexión.
      if (widget.covering) {
        // Si tampoco se pudo preguntar es la conexión, y se dice abajo.
        final over = await loadPart(_reliefOver());
        if (over.or(false)) return;
      }
      if (mounted && !_offline) setState(() => _offline = true);
    }
  }

  String _err(Object e) =>
      e is PostgrestException ? e.message : 'Revise su conexión.';

  Future<void> _start() async {
    sirenUnlock(); // el navegador deja sonar solo después de un toque
    setState(() => _busy = true);
    try {
      await supabase.rpc('monitor_start');
      _lost = false;
      _prompt = false;
      _lastActive = DateTime.now();
      _activeSinceBeat = true;
      await _dutyChanged();
    } catch (e) {
      if (mounted) toast(context, 'No se pudo iniciar el turno. ${_err(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Cerrar sesión no termina el turno. El aviso "Sin monitoreo" sale si nadie más queda de turno, se termine o no
  /// (`private.monitor_gap_tick`), y solo en las empresas que exigen monitoreo: el texto dice eso y nada más.
  Future<void> _signOut() async {
    if (!_onDuty) return confirmSignOut(context);
    final alarm = _status?['required'] == true
        ? ' De las dos formas, si nadie más queda de turno, la administración recibirá un aviso en unos minutos.'
        : '';
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('Su turno de monitoreo sigue abierto'),
        content: Text('"Terminar turno y salir" cierra su turno ahora. "Salir sin terminar" lo deja abierto en el '
            'registro, aunque usted deja de contar como de turno en unos minutos.$alarm\n\n$kSignOutBody'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Seguir de turno')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'out'), child: const Text('Salir sin terminar')),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(ctx, 'end'),
              child: const Text('Terminar turno y salir')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'end') {
      setState(() => _busy = true);
      try {
        await supabase.rpc('monitor_end');
        _stopTimers();
      } catch (e) {
        if (mounted) toast(context, 'No se pudo terminar el turno y su sesión sigue abierta. ${_err(e)}');
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    await supabase.auth.signOut();
  }

  Future<void> _end() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Terminar el turno de monitoreo?'),
        content: Text(widget.asAdmin
            ? 'Si nadie más está de turno, a los 5 minutos queda la alerta naranja "Sin monitoreo" con un aviso a la administración.'
            : 'Si nadie más está de turno, la administración recibirá un aviso a los 5 minutos.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Seguir de turno')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Terminar')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('monitor_end');
      _stopTimers();
      if (widget.asAdmin) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      await _dutyChanged();
    } catch (e) {
      if (mounted) toast(context, 'No se pudo terminar. ${_err(e)}');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _endCover() async {
    if (await endMonitorRelief(context) && mounted) Navigator.of(context).pop();
  }

  Future<void> _makeCode() async {
    try {
      final r = await supabase
          .rpc('monitor_code_create', params: {'p_cover_hours': 12});
      final code = (r as Map)['code'] as String;
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Código de relevo'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: SelectableText(code,
                    style: const TextStyle(
                        fontSize: 40,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 4)),
              ),
              const SizedBox(height: 12),
              const Text(
                'Dáselo al supervisor que va a cubrir. Sirve una sola vez y vale 12 horas para usarlo; '
                'el relevo dura 12 horas desde que lo escriba. Quedará registrado que usted lo generó.',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              child: const Text('Copiar'),
            ),
            FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Listo')),
          ],
        ),
      );
    } catch (e) {
      if (mounted) toast(context, 'No se pudo generar el código. ${_err(e)}');
    }
  }



  Widget _dutyCard() {
    final st = _status;
    final onDuty = [
      for (final o in (st?['on_duty'] as List?) ?? const [])
        if (o is Map) (o['name'] as String?) ?? '—',
    ];
    // Quien tiene su turno abierto aquí cuenta como de turno aunque el servidor tarde en reflejarlo.
    if (_onDuty && !onDuty.contains(widget.profile.fullName)) {
      onDuty.insert(0, widget.profile.fullName);
    }
    final required = st?['required'] == true;
    final nobody = onDuty.isEmpty;
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                  _onDuty ? Icons.verified_user_rounded : Icons.shield_outlined,
                  color: _onDuty ? kOk : AppColors.muted,
                  size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  _onDuty
                      ? _since == null ? 'Está de turno' : 'Está de turno ${fmtSince(_since!)}'
                      : 'No está de turno',
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w800),
                ),
              ),
              if (_onDuty)
                Pill(_offline ? 'Sin conexión' : 'Conectado',
                    _offline ? AppColors.danger : kOk),
            ],
          ),
          const SizedBox(height: 10),
          if (!_onDuty) ...[
            const Text(
              'Al iniciar turno, esta pantalla debe quedar abierta y visible. '
              'Mientras esté abierta manda su señal sola, y le pedirá confirmar que sigue ahí si no la toca. '
              'En una computadora, desactive el reposo del equipo y deje el sonido activado.',
              style: TextStyle(color: AppColors.muted),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(54)),
              onPressed: _busy ? null : _start,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Iniciar turno de monitoreo',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            ),
          ] else ...[
            if (_offline)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Sin conexión con el servidor. Si dura más de 2 minutos deja de contar como de turno.',
                  style: TextStyle(
                      color: AppColors.danger, fontWeight: FontWeight.w700),
                ),
              ),
            LayoutBuilder(builder: (context, box) {
              final code = OutlinedButton.icon(
                onPressed: _busy ? null : _makeCode,
                icon: const Icon(Icons.vpn_key_rounded),
                label: const Text('Código de relevo'),
              );
              final end = OutlinedButton.icon(
                onPressed: _busy ? null : _end,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Terminar turno'),
              );
              // En teléfono angosto cada botón ocupa su fila completa: así el texto se lee entero.
              if (box.maxWidth < 440) {
                return Column(children: [code, const SizedBox(height: 10), end]);
              }
              return Row(children: [
                Expanded(child: code),
                const SizedBox(width: 10),
                Expanded(child: end),
              ]);
            }),
          ],
          const SizedBox(height: 12),
          Text(
            nobody
                ? 'De turno ahora: nadie'
                : 'De turno ahora: ${onDuty.join(', ')}',
            style: TextStyle(
              color: nobody && required ? AppColors.danger : AppColors.muted,
              fontWeight:
                  nobody && required ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
          if (required && nobody)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                  'Esta empresa exige monitoreo: sin nadie de turno se avisa a la administración.',
                  style: TextStyle(color: AppColors.danger)),
            ),
        ],
      ),
    );
  }

  Widget _lostBanner() => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: AppColors.danger,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('No confirmó su presencia',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                const Text(
                    'Dejó de contar como de turno. Vuelva para que el monitoreo siga cubierto.',
                    style: TextStyle(color: Colors.white)),
                const SizedBox(height: 10),
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: AppColors.danger),
                  onPressed: _backToDuty,
                  child: const Text('Volver al turno',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _promptOverlay() => Positioned.fill(
        child: Material(
          color: const Color(0xFFB36B00),
          child: SafeArea(
            child: PresencePrompt(secondsLeft: _promptLeft, onConfirm: _confirmPresence),
          ),
        ),
      );

  Widget _overNotice(MonitorRelief r) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Panel(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.support_agent_rounded, size: 44, color: AppColors.muted),
                const SizedBox(height: 12),
                Text(r.overText, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Volver a mis sitios'),
                ),
              ]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final body = _over != null
        ? _overNotice(_over!)
        : _status == null
        ? FirstLoad(load: _state, onRetry: _load)
        : LayoutBuilder(
            builder: (context, c) {
              final side =
                  ((c.maxWidth - 900) / 2).clamp(16.0, double.infinity);
              return ListView(
                padding: EdgeInsets.fromLTRB(side, 16, side, 32),
                children: [
                  Text('Hola, ${widget.profile.firstName}',
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 12),
                  if (_lost) _lostBanner(),
                  if (_state.failed) ...[
                    StaleStrip.card(since: _state.at, what: 'quién está de turno en monitoreo', onRetry: _load),
                    const SizedBox(height: 12),
                  ],
                  _dutyCard(),
                  const SizedBox(height: 16),
                  const UnreadAlertsBanner(),
                  // Quien cubre monitoreo (administrador o supervisor) ya ve la suya en su propia pantalla.
                  if (!widget.asAdmin && !widget.covering) const PushStatusBanner(),
                  SiteAlertsCard(title: 'Alertas de todos los sitios'),
                  const SupervisorsStatusCard(),
                  const SizedBox(height: 16),
                  if (_sitesState.failed) ...[
                    StaleStrip.card(since: _sitesState.at, what: 'sitios', onRetry: _loadSites),
                    const SizedBox(height: 12),
                  ],
                  if (_sites != null) ...[
                    Text('Sitios (${_sites!.length})',
                        style: const TextStyle(
                            fontWeight: FontWeight.w800, fontSize: 16)),
                    const SizedBox(height: 4),
                    if (widget.covering) ...[
                      const Text(
                          'Mientras cubre ve todos los sitios de la empresa. Al terminar el relevo vuelve a ver solo los suyos.',
                          style: TextStyle(color: AppColors.muted, fontSize: 13)),
                      const SizedBox(height: 4),
                    ],
                    const Text(
                        'Primero los que tienen algo: alertas, guarda que no ha llegado o sin guarda de turno.',
                        style: TextStyle(color: AppColors.muted, fontSize: 13)),
                    const SizedBox(height: 8),
                    if (_sites!.isEmpty)
                      LoadScope(good: _sitesState.good, child: const NoneText('No hay sitios activos.'))
                    else
                      LoadScope(
                        good: _sitesState.good,
                        child: SiteGrid(
                            sites: _sites!,
                            onOpen: _openSite,
                            canMarkArrival: true,
                            onChanged: _loadSites),
                      ),
                  ],
                ],
              );
            },
          );

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _touch(),
      onPointerMove: (_) => _touch(),
      onPointerSignal: (_) => _touch(),
      child: Scaffold(
        appBar: AppBar(
          // En un teléfono angosto comparte la barra con "Terminar relevo": se achica en vez de cortarse.
          title: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(widget.covering || widget.asAdmin ? 'Cubriendo monitoreo' : 'Monitoreo'),
          ),
          actions: [
            if (widget.covering && _over == null)
              TextButton(
                onPressed: _endCover,
                child: const Text('Terminar relevo',
                    style: TextStyle(color: Colors.white)),
              )
            else if (!widget.asAdmin && !widget.covering)
              IconButton(
                tooltip: 'Cerrar sesión',
                icon: const Icon(Icons.logout_rounded),
                onPressed: _signOut,
              ),
          ],
        ),
        body: Stack(children: [body, if (_prompt) _promptOverlay()]),
      ),
    );
  }
}

/// "¿Sigue ahí?" a pantalla completa. El botón va fijo abajo y nunca se sale: en una ventana baja lo que se encoge
/// o se desplaza es el texto.
class PresencePrompt extends StatelessWidget {
  const PresencePrompt({super.key, required this.secondsLeft, required this.onConfirm});
  final int secondsLeft;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final low = box.maxHeight < 420;
        return Padding(
          padding: EdgeInsets.all(low ? 12 : 24),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Flexible(
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  if (!low) ...[
                    const Icon(Icons.notifications_active_rounded, color: Colors.white, size: 84),
                    const SizedBox(height: 12),
                  ],
                  Text('¿Sigue ahí?',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white, fontSize: low ? 26 : 38, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text('Confirme en $secondsLeft s o dejará de contar como de turno.',
                      textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: low ? 16 : 20)),
                ]),
              ),
            ),
            SizedBox(height: low ? 10 : 24),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFFB36B00),
                minimumSize: Size(260, low ? 56 : 72),
              ),
              onPressed: onConfirm,
              child: const Text('SIGO AQUÍ', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            ),
          ]),
        );
      });
}
