import '../errors/error_reporter.dart';
import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show TargetPlatform, debugPrint, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_version.dart' show appRun;
import '../gps_status.dart';
import '../models/profile.dart';
import '../panic/emergency_calls.dart' show callNumber, showNationalNumbers;
import '../panic/panic.dart' show PanicButton, PanicContext;
import '../screens/guard/phone_gate.dart' show PhoneId;
import '../supabase.dart';
import '../theme.dart';
import 'firebase_options.dart';
import 'native_alarm.dart';
import 'phone_setup.dart';
import 'push_status.dart';
import '../widgets/sign_out.dart';

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Puerta de todos los roles que oyen el pánico, en Android. Lee los permisos del teléfono y dibuja lo que contesta [PhoneSetup]: la app,
/// la app con una franja, o "Preparar este teléfono" ENCIMA de la app. Nunca quita la app de abajo: ahí viven el turno, el latido y el
/// SOS. Con lo que [PhoneSetup.registers] diga, registra el teléfono para recibir las alertas con la app cerrada.
class PushGate extends StatefulWidget {
  const PushGate({super.key, required this.profile, required this.child});

  final Profile profile;
  final Widget child;

  @override
  State<PushGate> createState() => _PushGateState();
}

class _PushGateState extends State<PushGate> with WidgetsBindingObserver {
  /// null = todavía no se ha leído el teléfono.
  Set<SetupItem>? _missing;
  bool _prepared = false;
  bool _asked = false;
  GpsState _gps = GpsState.ok;
  bool _autostartAuto = false; // el teléfono deja leer "Inicio automático": el ✅ sale solo al volver
  String _maker = '';
  bool _registering = false;
  static bool _skipped = false; // "Continuar de todos modos": vale hasta cerrar la app
  bool? _dndReported;

  AppRole get _role => widget.profile.role;
  bool get _isGuard => _role == AppRole.guard;
  PhoneSetup get _setup =>
      PhoneSetup(role: _role, missing: _missing ?? const {}, prepared: _prepared, skipped: _skipped, asked: _asked);
  bool _has(SetupItem i) => !(_missing ?? const {}).contains(i);

  // Fabricantes que cierran apps con sus "limpiadores" si no se les da inicio automático.
  static const _strictMakers = [
    'xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo', 'realme', 'vivo', 'iqoo', 'oneplus', 'asus', 'tecno',
    'infinix', 'itel', 'meizu', 'zte', 'nubia',
  ];
  bool get _needsAutostart => _strictMakers.any(_maker.contains);

  // Xiaomi/Redmi/Poco (MIUI/HyperOS) tienen permisos propios ("Otros permisos") sin los cuales la
  // sirena suena pero la pantalla roja no se abre con el teléfono bloqueado (falla #1 de las pruebas).
  static const _miuiMakers = ['xiaomi', 'redmi', 'poco'];
  bool get _isMiui => _miuiMakers.any(_maker.contains);
  StreamSubscription<String>? _refreshSub;

  /// Vuelve a mostrar la preparación del teléfono (lo pide "Iniciar turno" si falta lo de Xiaomi).
  static final reopen = ValueNotifier<int>(0);
  void _onReopen() {
    _asked = true;
    _check();
  }

  /// "Volver" y "Continuar de todos modos": a la app, sin lo que falte.
  void _leave() {
    _skipped = true;
    _asked = false;
    _check();
  }

  // La franja "este teléfono todavía no recibe avisos" pide registrar otra vez (sin volver a la preparación).
  void _onRetryRegister() {
    if (_missing != null && _setup.registers) unawaited(_register());
  }

  @override
  void initState() {
    super.initState();
    if (!_isAndroid) return;
    SetupCover.set(this, true); // hasta saber qué falta, la app no abre nada por su cuenta
    WidgetsBinding.instance.addObserver(this);
    reopen.addListener(_onReopen);
    PushStatus.retryRegister.addListener(_onRetryRegister);
    _check();
  }

  @override
  void dispose() {
    SetupCover.leave(this);
    WidgetsBinding.instance.removeObserver(this);
    reopen.removeListener(_onReopen);
    PushStatus.retryRegister.removeListener(_onRetryRegister);
    _refreshSub?.cancel();
    super.dispose();
  }

  // Al volver de los ajustes del teléfono se revisa de nuevo.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final notif = await Permission.notification.isGranted;
    final battery = await Permission.ignoreBatteryOptimizations.isGranted;
    final dnd = await Permission.accessNotificationPolicy.isGranted;
    final full = await NativeAlarm.canFullScreen();
    final overlay = await NativeAlarm.canOverlay();
    final sms = PhoneSetup.hasSos(_role) ? await Permission.sms.isGranted : true;
    final maker = await NativeAlarm.manufacturer();
    final prefs = await SharedPreferences.getInstance();
    // Android lee la lista de preparación (la misma del latido). Si el teléfono dice cómo está "Inicio automático"
    // (Xiaomi), vale eso; si no, lo que se confirmó a mano.
    final ready = await NativeAlarm.phoneReady();
    final autostart = ready?['autostart'] is bool ? ready!['autostart'] as bool : (prefs.getBool('autostart_ok') ?? false);
    final autostartAuto = ready?['autostart_auto'] == true;
    final bgLocation = ready?['bg_location'] is bool ? ready!['bg_location'] as bool : true;
    final miui = await NativeAlarm.miuiPerms();
    // Si el teléfono dice que ambos están permitidos, listo; si no lo dice (null), vale la confirmación a mano.
    final miuiOk = miui.lock == false || miui.bg == false
        ? false
        : (miui.lock == true && miui.bg == true) || (prefs.getBool('miui_perms_ok') ?? false);
    final gps = PhoneSetup.hasSos(_role) ? await readGpsState() : GpsState.ok;
    final needsAutostart = _strictMakers.any(maker.contains);
    final has = {
      SetupItem.notifications: notif,
      SetupItem.battery: battery,
      SetupItem.fullScreen: full,
      SetupItem.overlay: overlay,
      SetupItem.autostart: !needsAutostart || autostart,
      // El GPS apagado se avisa dentro de la app: aquí solo cuenta el permiso.
      SetupItem.location: gps == GpsState.ok || gps == GpsState.serviceOff,
      SetupItem.dnd: dnd,
      SetupItem.sms: sms,
      SetupItem.alwaysLocation: bgLocation,
      // Xiaomi: se puede dejar para después al entrar, pero SÍ bloquea "Iniciar turno" (ver ensureAlarmReady).
      SetupItem.xiaomi: !_miuiMakers.any(maker.contains) || miuiOk,
    };
    if (!mounted) return;
    setState(() {
      _missing = {for (final i in PhoneSetup.asks(_role)) if (has[i] != true) i};
      _maker = maker;
      _autostartAuto = autostartAuto;
      _gps = gps;
      if (_missing!.isEmpty) _asked = false; // la pidió para completar el teléfono, y ya está
      _prepared = PreparedMark.read(prefs, widget.profile.id) || _setup.requiredDone;
    });
    final setup = _setup;
    SetupCover.set(this, setup.view == SetupView.prepare);
    if (setup.requiredDone) unawaited(PreparedMark.set(prefs, widget.profile.id));
    // Se registra en CADA regreso a la app, no solo la primera vez: la ficha de avisos puede haberse apagado en el
    // servidor con la app abierta (sesión cerrada desde otro lado, limpieza de fichas) y el registro es idempotente.
    if (setup.registers) unawaited(_register());
    // Se avisa al administrador solo cuando alguien entra sin el permiso (no mientras lo está dando).
    if (setup.requiredDone && (dnd || _skipped)) unawaited(_reportDnd(dnd));
  }

  Future<void> _reportDnd(bool granted) async {
    if (_dndReported == granted) return;
    _dndReported = granted;
    try {
      await supabase.rpc('report_phone_setup', params: {'p_dnd': granted});
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'push-permisos');
      _dndReported = null; // se reintenta al volver a la app
    }
  }

  // Un toque: pide el permiso; si el teléfono ya no lo pregunta (o lo negaron antes),
  // abre directamente los ajustes donde se activa.
  Future<void> _ask(Permission p) async {
    final status = await p.request();
    if (!status.isGranted && p != Permission.accessNotificationPolicy) {
      p == Permission.notification ? await NativeAlarm.openNotificationSettings() : await openAppSettings();
    }
    await _check();
  }

  Future<bool?> _confirm(String title, String body, String yes) => showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(body, style: const TextStyle(fontSize: 16)),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Todavía no')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(yes)),
          ],
        ),
      );

  Future<void> _openMiui() async {
    await NativeAlarm.openMiuiPerms();
    if (!mounted) return;
    final done = await _confirm(
      '¿Ya los activó?',
      'Confirme solo si en "Otros permisos" de SaaS-DAG quedaron en "Permitir": '
          '"Mostrar en pantalla de bloqueo" y "Abrir ventanas nuevas mientras se ejecuta en segundo plano".',
      'Sí, ya los activé',
    );
    if (done == true) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('miui_perms_ok', true);
      await _check();
    }
  }

  Future<void> _register() async {
    if (_registering) return; // ya hay un registro en curso: no se lanza otro encima
    _registering = true;
    PushStatus.registering.value = true;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: firebaseAndroidOptions);
      }
      final messaging = FirebaseMessaging.instance;
      final token = await messaging.getToken();
      if (token != null) await _send(token);
      // Una sola escucha del cambio de ficha, aunque se registre muchas veces.
      _refreshSub ??= messaging.onTokenRefresh.listen(_send);
    } catch (e, st) {
      // No se esconde: la franja de avisos lee del servidor y dice "todavía NO recibe"; se reintenta al volver.
      ErrorReporter.reportUnlessOffline(e, st, area: 'push');
      debugPrint('Push: no se pudo registrar el teléfono: $e');
    } finally {
      _registering = false;
      PushStatus.registering.value = false;
      PushStatus.changed.value++; // la franja vuelve a leer del servidor: muestra lo que quedó de verdad
    }
  }

  /// Deja ESTE teléfono como el que recibe los avisos de quien tiene la sesión abierta. El servidor ata la ficha
  /// a la sesión (se apaga sola al cerrarla) y a la identidad del teléfono (una ficha por teléfono).
  Future<void> _send(String token) async {
    try {
      final label = await NativeAlarm.deviceLabel();
      await supabase.rpc('register_device_token', params: {
        'p_token': token,
        'p_platform': 'android',
        'p_device_id': await PhoneId.get(),
        'p_device_label': label.isEmpty ? null : label,
        'p_app_version': appRun.isEmpty ? null : appRun,
      });
      PushStatus.changed.value++;
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'push-token');
      debugPrint('Push: registro del token falló: $e');
    }
  }

  /// Abre lo que activa cada permiso. La usan la página y la franja.
  Future<void> _fix(SetupItem item) async {
    switch (item) {
      case SetupItem.notifications:
        await _ask(Permission.notification);
      case SetupItem.battery:
        await _ask(Permission.ignoreBatteryOptimizations);
      case SetupItem.dnd:
        await _ask(Permission.accessNotificationPolicy);
      case SetupItem.fullScreen:
        await NativeAlarm.openFullScreenSettings();
      case SetupItem.overlay:
        await NativeAlarm.openOverlaySettings();
      case SetupItem.location:
        await fixGps(_gps);
        await _check();
      case SetupItem.alwaysLocation:
        await _ask(Permission.locationAlways);
      case SetupItem.sms:
        await _ask(Permission.sms);
      case SetupItem.autostart:
        await _openAutostart();
      case SetupItem.xiaomi:
        await _openMiui();
    }
  }

  Future<void> _openAutostart() async {
    await NativeAlarm.openAutostart();
    // Si el teléfono deja leerlo, no se pregunta: al volver se revisa solo y sale el ✅.
    if (!mounted || _autostartAuto) return;
    final done = await _confirm('¿Ya lo activó?', 'Confirme solo si activó "Inicio automático" para SaaS-DAG.', 'Sí, ya lo activé');
    if (done == true) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('autostart_ok', true);
      await _check();
    }
  }

  /// El teléfono del supervisor lo sabe la pantalla del guarda, que está debajo. Si todavía no, los números del país.
  Future<void> _callSupervisor() async {
    final phone = PanicContext.guardInfo?.call().supPhone ?? '';
    phone.trim().isEmpty ? await showNationalNumbers(context) : await callNumber(phone);
  }

  @override
  Widget build(BuildContext context) {
    if (!_isAndroid) return widget.child;
    final setup = _setup;
    final known = _missing != null;
    final covered = known && setup.view == SetupView.prepare;
    final warns = known ? setup.warns : null;
    final strip = warns != null
        ? SetupStrip(text: warns.lost, onFix: () => _fix(warns), onCall: _callSupervisor)
        : known && setup.warnsNoLocation
            ? NoLocationNotice(onTap: () => _fix(SetupItem.location))
            : null;
    // La app va siempre en el mismo lugar del árbol: si cambiara de sitio se armaría de nuevo y el guarda perdería su turno en pantalla.
    return Stack(
      fit: StackFit.expand,
      children: [
        Column(
          children: [
            strip ?? const SizedBox.shrink(),
            Expanded(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: strip != null,
                child: ExcludeSemantics(excluding: covered, child: ExcludeFocus(excluding: covered, child: widget.child)),
              ),
            ),
          ],
        ),
        if (covered) _page(setup),
      ],
    );
  }

  Widget _page(PhoneSetup setup) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Preparar este teléfono', maxLines: 2, style: TextStyle(fontSize: 19, height: 1.15, fontWeight: FontWeight.w800)),
        actions: [
          if (setup.canGoBack) TextButton(onPressed: _leave, child: const Text('Volver')),
          if (PhoneSetup.hasSos(_role)) Padding(padding: const EdgeInsets.only(right: 8), child: PanicButton(role: _role, size: 48)),
        ],
      ),
      body: SafeArea(
        child: Column(children: [
          if (_isGuard)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52), textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                onPressed: _callSupervisor,
                icon: const Icon(Icons.phone_rounded),
                label: const Text('Llamar a mi supervisor'),
              ),
            ),
          Expanded(child: _steps(setup)),
        ]),
      ),
    );
  }

  Widget _steps(PhoneSetup setup) {
    return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Icon(Icons.notifications_active, size: 56, color: AppColors.danger),
            const SizedBox(height: 12),
            const Text(
              'Si alguien presiona el botón de pánico, la alarma debe sonar aunque la app esté cerrada '
              'o el teléfono bloqueado. Para eso hacen falta estos permisos.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 16, height: 1.35),
            ),
            const SizedBox(height: 20),
            _Step(
              ok: _has(SetupItem.notifications),
              title: '1. Notificaciones',
              body: 'Para que llegue el aviso de pánico.',
              action: 'Activar notificaciones',
              onTap: () => _fix(SetupItem.notifications),
            ),
            _Step(
              ok: _has(SetupItem.battery),
              title: '2. Batería sin restricción',
              body: 'Para que el teléfono no duerma la app y siga recibiendo avisos.',
              action: 'Quitar restricción de batería',
              onTap: () => _fix(SetupItem.battery),
            ),
            _Step(
              ok: _has(SetupItem.dnd),
              title: '3. Acceso a "No molestar"',
              body: 'Para que la alarma suene aunque el teléfono esté en silencio. '
                  'El botón abre la lista: toque SaaS-DAG y active el interruptor.',
              action: 'Ir a No molestar y activar SaaS-DAG',
              onTap: () => _fix(SetupItem.dnd),
            ),
            if (setup.canContinue) ...[
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                onPressed: _leave,
                child: const Text('Continuar de todos modos'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
                child: Text(
                  'Puede entrar sin lo que falta. Sin "No molestar" la alarma podría no sonar y sin SMS no hay '
                  'respaldo si se cae el internet. Su administrador recibirá un aviso.'
                  '${!_has(SetupItem.location) ? ' Sin ubicación, su SOS saldría sin decir dónde está.' : ''}'
                  '${_isGuard && !_has(SetupItem.alwaysLocation) ? ' Sin ubicación "todo el tiempo" este teléfono no se puede registrar para el sitio.' : ''}'
                  '${!_has(SetupItem.xiaomi) ? ' En este teléfono no podrá iniciar turno hasta completar "Otros permisos" y la prueba de la alarma.' : ''}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35),
                ),
              ),
            ],
            _Step(
              ok: _has(SetupItem.fullScreen),
              title: '4. Alarma en pantalla completa',
              body: 'Para que la pantalla roja se encienda sola con el teléfono bloqueado. '
                  'Active el interruptor de SaaS-DAG.',
              action: 'Permitir pantalla completa',
              onTap: () => _fix(SetupItem.fullScreen),
            ),
            _Step(
              ok: _has(SetupItem.overlay),
              title: '5. Mostrar sobre otras apps',
              body: 'Para que la pantalla roja de pánico se abra sola encima de todo, '
                  'incluso con el teléfono bloqueado. Active el interruptor de SaaS-DAG.',
              action: 'Permitir mostrar encima',
              onTap: () => _fix(SetupItem.overlay),
            ),
            if (PhoneSetup.hasSos(_role))
              _Step(
                ok: _has(SetupItem.location),
                title: '6. Ubicación (GPS)',
                body: !_isGuard
                    ? 'Para que, si usted aprieta SOS, quienes van a ayudarle sepan dónde está. Sin este permiso su SOS sale sin ubicación. '
                        'Elija "Permitir" cuando el teléfono pregunte.'
                    : 'Para que su supervisor sepa que llegó al sitio y que sigue en el puesto. '
                        'Elija "Permitir" cuando el teléfono pregunte.',
                action: _gps.action.isEmpty ? 'Dar permiso' : _gps.action,
                onTap: () => _fix(SetupItem.location),
              ),
            if (PhoneSetup.hasSos(_role) && _has(SetupItem.location))
              _Step(
                ok: _has(SetupItem.alwaysLocation),
                title: 'Ubicación todo el tiempo',
                body: !_isGuard
                    ? 'Para que, después de un SOS, su ubicación siga llegando a quien va a ayudarle aunque la app se cierre sola o el teléfono se reinicie. '
                        'En la pantalla que se abre elija "Permitir todo el tiempo". '
                        'Sin este permiso, si la app se cierra, su ubicación deja de salir hasta que la vuelva a abrir. Fuera de un SOS no se envía nada.'
                    : 'Para que el teléfono siga avisando dónde está durante el turno aunque la app se cierre sola. '
                        'En la pantalla que se abre elija "Permitir todo el tiempo". '
                        'Fuera del turno no se envía nada.',
                action: 'Permitir todo el tiempo',
                onTap: () => _fix(SetupItem.alwaysLocation),
              ),
            if (PhoneSetup.hasSos(_role))
              _Step(
                ok: _has(SetupItem.sms),
                title: 'SMS (respaldo del pánico)',
                body: !_isGuard
                    ? 'Si se cae el internet, el teléfono manda su SOS por mensaje de texto a supervisores, monitoreo y administración. '
                        'Sin este permiso, sin internet su SOS no sale. Elija "Permitir" cuando el teléfono pregunte. Necesita saldo o plan de mensajes.'
                    : 'Si se cae el internet, el teléfono manda un mensaje de texto a su supervisor con el aviso de pánico. '
                        'Elija "Permitir" cuando el teléfono pregunte. Necesita saldo o plan de mensajes.',
                action: 'Permitir mensajes SMS',
                onTap: () => _fix(SetupItem.sms),
              ),
            if (_needsAutostart)
              _Step(
                ok: _has(SetupItem.autostart),
                title: '7. Inicio automático',
                body: 'Este teléfono cierra apps para "ahorrar". Busque SaaS-DAG y active '
                    '"Inicio automático". En la lista de apps recientes, mantenga presionada SaaS-DAG '
                    'y toque el candado.',
                action: 'Abrir inicio automático',
                onTap: () => _fix(SetupItem.autostart),
              ),
            if (_isMiui)
              _Step(
                ok: _has(SetupItem.xiaomi),
                title: '8. Otros permisos (Xiaomi)',
                body: 'Sin esto la sirena suena pero la pantalla roja NO se abre con el teléfono bloqueado. '
                    'Toque el botón, entre a "Otros permisos" y deje en "Permitir": "Mostrar en pantalla de bloqueo", '
                    '"Abrir ventanas nuevas mientras se ejecuta en segundo plano" y "Mostrar ventanas emergentes".',
                action: 'Abrir Otros permisos',
                onTap: () => _fix(SetupItem.xiaomi),
              ),
            const SizedBox(height: 8),
            const Text(
              'Importante: nunca use "Forzar detención" en esta app. Android la bloquea por completo '
              'y no llega ninguna alarma hasta que la vuelva a abrir.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.danger, fontSize: 15, fontWeight: FontWeight.w700, height: 1.35),
            ),
            const SizedBox(height: 12),
            TextButton(
              onPressed: () => confirmSignOut(context),
              child: const Text('Cerrar sesión'),
            ),
          ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.ok,
    required this.title,
    required this.body,
    required this.action,
    required this.onTap,
  });

  final bool ok;
  final String title;
  final String body;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(ok ? Icons.check_circle : Icons.error_outline,
                    color: ok ? Colors.green : AppColors.danger, size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(title,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.ink)),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(body, style: const TextStyle(color: AppColors.ink, fontSize: 16, height: 1.35)),
            if (!ok) ...[
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
                onPressed: onTap,
                icon: const Icon(Icons.settings),
                label: Text(action),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Vuelve a mostrar "Preparar este teléfono" con todo lo que falte (lo pide el registro del teléfono del sitio).
void reopenPhoneSetup() => _PushGateState.reopen.value++;

/// Antes de "Iniciar turno" o recibir puesto: en Xiaomi/Redmi/Poco exige "Otros permisos"
/// (sin eso el pánico suena pero la pantalla roja no se enciende). Nunca se usa para pánico ni login.
Future<bool> ensureAlarmReady(BuildContext context) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;
  final maker = await NativeAlarm.manufacturer();
  if (!['xiaomi', 'redmi', 'poco'].any(maker.contains)) return true;
  final prefs = await SharedPreferences.getInstance();
  final miui = await NativeAlarm.miuiPerms();
  final permsOk = miui.lock == false || miui.bg == false
      ? false
      : (miui.lock == true && miui.bg == true) || (prefs.getBool('miui_perms_ok') ?? false);
  if (permsOk) return true;
  if (!context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Falta preparar el teléfono'),
      content: const Text(
          'Antes de iniciar turno active "Otros permisos" (1 minuto). '
          'Sin eso, si alguien presiona pánico, su teléfono podría sonar sin abrir la pantalla roja.',
          style: TextStyle(fontSize: 16)),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ahora no')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Preparar ahora')),
      ],
    ),
  );
  if (go == true) _PushGateState.reopen.value++;
  return false;
}

/// Franja fija arriba de la app del guarda que ya tenía el teléfono listo y perdió un permiso: qué falta, arreglarlo y llamar.
class SetupStrip extends StatelessWidget {
  const SetupStrip({super.key, required this.text, required this.onFix, required this.onCall});
  final String text;
  final VoidCallback onFix;
  final VoidCallback onCall;

  @override
  Widget build(BuildContext context) {
    final style = OutlinedButton.styleFrom(
      // Con fondo propio: el del tema es blanco y la letra también.
      backgroundColor: AppColors.ink,
      foregroundColor: Colors.white,
      side: const BorderSide(color: Colors.white),
      minimumSize: const Size(0, 48),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
    );
    return Material(
      color: AppColors.orange,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(text, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700, height: 1.25)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(
                  style: FilledButton.styleFrom(
                      backgroundColor: Colors.white, foregroundColor: AppColors.ink, minimumSize: const Size(0, 48), textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  onPressed: onFix,
                  child: const Text('ARREGLAR'),
                ),
                OutlinedButton(style: style, onPressed: onCall, child: const Text('LLAMAR A MI SUPERVISOR')),
              ]),
            ],
          ),
        ),
      ),
    );
  }
}

/// Franja fija para quien entró sin permiso de ubicación (el administrador): su SOS saldría sin decir dónde está. Un toque lleva a
/// dar el permiso.
class NoLocationNotice extends StatelessWidget {
  const NoLocationNotice({super.key, required this.onTap});
  final VoidCallback onTap;

  static const text = 'Sin permiso de ubicación: su SOS saldría sin decir dónde está. Toque aquí para darlo.';

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.orange,
      child: InkWell(
        onTap: onTap,
        child: const SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.location_off_rounded, color: Colors.white, size: 22),
                SizedBox(width: 10),
                Expanded(
                  child: Text(text, style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
