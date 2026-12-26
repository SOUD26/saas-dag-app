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
import '../screens/guard/phone_gate.dart' show PhoneId;
import '../supabase.dart';
import '../theme.dart';
import 'firebase_options.dart';
import 'native_alarm.dart';
import 'push_status.dart';
import '../widgets/sign_out.dart';

bool get _isAndroid => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Puerta para guarda, supervisor y administrador en Android: sin estos permisos la alarma de pánico puede
/// no sonar, así que no se pasa de aquí hasta tenerlos. La excepción es "No molestar" (hay teléfonos que no
/// dejan darlo, p. ej. en apps duales): se puede continuar y el administrador queda avisado.
/// Con lo obligatorio completo, registra el teléfono para recibir las alertas con la app cerrada.
class PushGate extends StatefulWidget {
  const PushGate({super.key, required this.child, this.needsLocation = false, this.needsAlways = false, this.sos = false, this.locationOptional = false});

  final Widget child;

  /// Guarda y supervisor: también se pide el permiso de ubicación (el GPS apagado se avisa dentro de la app,
  /// no aquí: esta pantalla nunca debe esconder el botón de pánico).
  final bool needsLocation;

  /// Guarda: además, ubicación "todo el tiempo". Sin ella, el servicio de turno que Android revive solo (después
  /// de cerrar la app) manda el latido sin posición. No bloquea la entrada, pero el teléfono no queda "preparado".
  final bool needsAlways;

  /// Supervisor y administrador (los que tienen SOS en ruta): se les piden ubicación y SMS como a cualquiera con
  /// botón de pánico, y además ubicación "todo el tiempo" para que, tras un SOS, su posición siga saliendo aunque
  /// Android cierre la app. Esta última no bloquea la entrada. Los textos dicen para qué es en su caso.
  final bool sos;

  /// Administrador: la ubicación se le pide pero puede entrar sin darla (si no entra, tampoco oye el pánico de sus
  /// guardas). Dentro ve un aviso fijo de que su SOS saldría sin ubicación.
  final bool locationOptional;

  @override
  State<PushGate> createState() => _PushGateState();
}

class _PushGateState extends State<PushGate> with WidgetsBindingObserver {
  bool? _notif;
  bool? _battery;
  bool? _dnd;
  bool? _fullScreen;
  bool? _overlay;
  bool? _sms;
  GpsState _gps = GpsState.ok;
  bool _gpsCleared = false; // una vez completo, quitar el permiso después se avisa en la app, no aquí
  bool _autostartOk = false;
  bool _autostartAuto = false; // el teléfono deja leer "Inicio automático": el ✅ sale solo al volver
  bool? _bgLocation;
  String _maker = '';
  bool _registering = false;
  static bool _dndSkipped = false; // "Continuar de todos modos": vale hasta cerrar la app
  bool? _dndReported;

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
  bool _miuiOk = false;
  StreamSubscription<String>? _refreshSub;

  // SMS (respaldo del pánico sin internet): solo guarda y supervisor; no bloquea la entrada.
  bool get _smsOk => !widget.needsLocation || _sms == true || _dndSkipped;
  // Ubicación "todo el tiempo": solo el guarda; no bloquea la entrada.
  bool get _bgOk => !(widget.needsAlways || widget.sos) || _bgLocation == true || _dndSkipped;
  bool get _gpsOk => !widget.needsLocation || _gpsCleared || _gpsPermitted;
  bool get _allOk =>
      _requiredOk && (_dnd == true || _dndSkipped) && _smsOk && _bgOk && (_gpsOk || _dndSkipped) && (_miuiDone || _miuiSkipped);
  static bool _miuiSkipped = false;

  /// Vuelve a mostrar la preparación del teléfono (lo pide "Iniciar turno" si falta lo de Xiaomi).
  static final reopen = ValueNotifier<int>(0);
  void _onReopen() {
    _miuiSkipped = false;
    // "Preparar ahora" (antes de pedir el registro del teléfono): se vuelve a mostrar también lo que se saltó.
    if (widget.needsAlways) _dndSkipped = false;
    _check();
  }

  // La franja "este teléfono todavía no recibe avisos" pide registrar otra vez (sin volver a la preparación).
  void _onRetryRegister() {
    if (_requiredOk) unawaited(_register());
  }

  bool get _requiredOk =>
      _notif == true &&
      _battery == true &&
      _fullScreen == true &&
      _overlay == true &&
      (widget.locationOptional || _gpsOk) &&
      (!_needsAutostart || _autostartOk);

  // Xiaomi: "Otros permisos" se puede dejar para después al entrar (nunca bloquea pánico ni el inicio
  // de sesión), pero SÍ bloquea "Iniciar turno" (ver ensureAlarmReady).
  bool get _miuiDone => !_isMiui || _miuiOk;

  bool get _gpsPermitted => _gps == GpsState.ok || _gps == GpsState.serviceOff;

  @override
  void initState() {
    super.initState();
    if (!_isAndroid) return;
    WidgetsBinding.instance.addObserver(this);
    reopen.addListener(_onReopen);
    PushStatus.retryRegister.addListener(_onRetryRegister);
    _check();
  }

  @override
  void dispose() {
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
    final sms = widget.needsLocation ? await Permission.sms.isGranted : true;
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
    final gps = widget.needsLocation ? await readGpsState() : GpsState.ok;
    if (!mounted) return;
    setState(() {
      _notif = notif;
      _battery = battery;
      _dnd = dnd;
      _fullScreen = full;
      _overlay = overlay;
      _sms = sms;
      _maker = maker;
      _autostartOk = autostart;
      _autostartAuto = autostartAuto;
      _bgLocation = bgLocation;
      _miuiOk = miuiOk;
      _gps = gps;
    });
    if (_allOk && widget.needsLocation && _gpsPermitted) _gpsCleared = true;
    // Se registra en CADA regreso a la app, no solo la primera vez: la ficha de avisos puede haberse apagado en el
    // servidor con la app abierta (sesión cerrada desde otro lado, limpieza de fichas) y el registro es idempotente.
    if (_requiredOk) unawaited(_register());
    // Se avisa al administrador solo cuando alguien entra sin el permiso (no mientras lo está dando).
    if (_requiredOk && (dnd || _dndSkipped)) unawaited(_reportDnd(dnd));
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

  Future<void> _continueWithoutDnd() async {
    setState(() {
      _dndSkipped = true;
      _miuiSkipped = true;
    });
    await _check();
  }

  // Un toque: pide el permiso; si el teléfono ya no lo pregunta (o lo negaron antes),
  // abre directamente los ajustes donde se activa.
  Future<void> _ask(Permission p) async {
    final status = await p.request();
    if (!status.isGranted && p != Permission.accessNotificationPolicy) {
      await openAppSettings();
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

  @override
  Widget build(BuildContext context) {
    if (!_isAndroid) return widget.child;
    if (_notif == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.navy)),
      );
    }
    if (_allOk) {
      // Entró sin dar la ubicación (solo el administrador puede): lo ve siempre, y un toque lleva a darla.
      if (widget.locationOptional && !_gpsOk) {
        return NoLocationNotice(
          onTap: () async {
            await fixGps(_gps);
            await _check();
          },
          child: widget.child,
        );
      }
      return widget.child;
    }

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const SizedBox(height: 12),
            const Icon(Icons.notifications_active, size: 56, color: AppColors.danger),
            const SizedBox(height: 12),
            const Text(
              'Preparar este teléfono',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 8),
            const Text(
              'Si alguien presiona el botón de pánico, la alarma debe sonar aunque la app esté cerrada '
              'o el teléfono bloqueado. Para eso hacen falta estos permisos.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.muted, fontSize: 16, height: 1.35),
            ),
            const SizedBox(height: 20),
            _Step(
              ok: _notif == true,
              title: '1. Notificaciones',
              body: 'Para que llegue el aviso de pánico.',
              action: 'Activar notificaciones',
              onTap: () => _ask(Permission.notification),
            ),
            _Step(
              ok: _battery == true,
              title: '2. Batería sin restricción',
              body: 'Para que el teléfono no duerma la app y siga recibiendo avisos.',
              action: 'Quitar restricción de batería',
              onTap: () => _ask(Permission.ignoreBatteryOptimizations),
            ),
            _Step(
              ok: _dnd == true,
              title: '3. Acceso a "No molestar"',
              body: 'Para que la alarma suene aunque el teléfono esté en silencio. '
                  'El botón abre la lista: toque SaaS-DAG y active el interruptor.',
              action: 'Ir a No molestar y activar SaaS-DAG',
              onTap: () => _ask(Permission.accessNotificationPolicy),
            ),
            if (_requiredOk && (_dnd != true || !_smsOk || !_bgOk || !_gpsOk || !_miuiDone)) ...[
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                onPressed: _continueWithoutDnd,
                child: const Text('Continuar de todos modos'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 14),
                child: Text(
                  'Puede entrar sin lo que falta. Sin "No molestar" la alarma podría no sonar y sin SMS no hay '
                  'respaldo si se cae el internet. Su administrador recibirá un aviso.'
                  '${!_gpsOk ? ' Sin ubicación, su SOS saldría sin decir dónde está.' : ''}'
                  '${widget.needsAlways && _bgLocation != true ? ' Sin ubicación "todo el tiempo" este teléfono no se puede registrar para el sitio.' : ''}'
                  '${!_miuiDone ? ' En este teléfono no podrá iniciar turno hasta completar "Otros permisos" y la prueba de la alarma.' : ''}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35),
                ),
              ),
            ],
            _Step(
              ok: _fullScreen == true,
              title: '4. Alarma en pantalla completa',
              body: 'Para que la pantalla roja se encienda sola con el teléfono bloqueado. '
                  'Active el interruptor de SaaS-DAG.',
              action: 'Permitir pantalla completa',
              onTap: () async {
                await NativeAlarm.openFullScreenSettings();
              },
            ),
            _Step(
              ok: _overlay == true,
              title: '5. Mostrar sobre otras apps',
              body: 'Para que la pantalla roja de pánico se abra sola encima de todo, '
                  'incluso con el teléfono bloqueado. Active el interruptor de SaaS-DAG.',
              action: 'Permitir mostrar encima',
              onTap: () async {
                await NativeAlarm.openOverlaySettings();
              },
            ),
            if (widget.needsLocation)
              _Step(
                ok: _gpsPermitted,
                title: '6. Ubicación (GPS)',
                body: widget.sos
                    ? 'Para que, si usted aprieta SOS, quienes van a ayudarle sepan dónde está. Sin este permiso su SOS sale sin ubicación. '
                        'Elija "Permitir" cuando el teléfono pregunte.'
                    : 'Para que su supervisor sepa que llegó al sitio y que sigue en el puesto. '
                        'Elija "Permitir" cuando el teléfono pregunte.',
                action: _gps.action.isEmpty ? 'Dar permiso' : _gps.action,
                onTap: () async {
                  await fixGps(_gps);
                  await _check();
                },
              ),
            if ((widget.needsAlways || widget.sos) && _gpsPermitted)
              _Step(
                ok: _bgLocation == true,
                title: 'Ubicación todo el tiempo',
                body: widget.sos
                    ? 'Para que, después de un SOS, su ubicación siga llegando a quien va a ayudarle aunque la app se cierre sola o el teléfono se reinicie. '
                        'En la pantalla que se abre elija "Permitir todo el tiempo". '
                        'Sin este permiso, si la app se cierra, su ubicación deja de salir hasta que la vuelva a abrir. Fuera de un SOS no se envía nada.'
                    : 'Para que el teléfono siga avisando dónde está durante el turno aunque la app se cierre sola. '
                        'En la pantalla que se abre elija "Permitir todo el tiempo". '
                        'Fuera del turno no se envía nada.',
                action: 'Permitir todo el tiempo',
                onTap: () => _ask(Permission.locationAlways),
              ),
            if (widget.needsLocation)
              _Step(
                ok: _sms == true,
                title: 'SMS (respaldo del pánico)',
                body: widget.sos
                    ? 'Si se cae el internet, el teléfono manda su SOS por mensaje de texto a supervisores, monitoreo y administración. '
                        'Sin este permiso, sin internet su SOS no sale. Elija "Permitir" cuando el teléfono pregunte. Necesita saldo o plan de mensajes.'
                    : 'Si se cae el internet, el teléfono manda un mensaje de texto a su supervisor con el aviso de pánico. '
                        'Elija "Permitir" cuando el teléfono pregunte. Necesita saldo o plan de mensajes.',
                action: 'Permitir mensajes SMS',
                onTap: () => _ask(Permission.sms),
              ),
            if (_needsAutostart)
              _Step(
                ok: _autostartOk,
                title: '7. Inicio automático',
                body: 'Este teléfono cierra apps para "ahorrar". Busque SaaS-DAG y active '
                    '"Inicio automático". En la lista de apps recientes, mantenga presionada SaaS-DAG '
                    'y toque el candado.',
                action: 'Abrir inicio automático',
                onTap: () async {
                  await NativeAlarm.openAutostart();
                  // Si el teléfono deja leerlo, no se pregunta: al volver se revisa solo y sale el ✅.
                  if (!mounted || _autostartAuto) return;
                  final done = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('¿Ya lo activó?'),
                      content: const Text('Confirme solo si activó "Inicio automático" para SaaS-DAG.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Todavía no')),
                        FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Sí, ya lo activé')),
                      ],
                    ),
                  );
                  if (done == true) {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('autostart_ok', true);
                    await _check();
                  }
                },
              ),
            if (_isMiui)
              _Step(
                ok: _miuiOk,
                title: '8. Otros permisos (Xiaomi)',
                body: 'Sin esto la sirena suena pero la pantalla roja NO se abre con el teléfono bloqueado. '
                    'Toque el botón, entre a "Otros permisos" y deje en "Permitir": "Mostrar en pantalla de bloqueo", '
                    '"Abrir ventanas nuevas mientras se ejecuta en segundo plano" y "Mostrar ventanas emergentes".',
                action: 'Abrir Otros permisos',
                onTap: _openMiui,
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
        ),
      ),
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

/// Aviso fijo arriba de la app para quien entró sin permiso de ubicación (el administrador): su SOS saldría sin
/// decir dónde está. Un toque lleva a dar el permiso.
class NoLocationNotice extends StatelessWidget {
  const NoLocationNotice({super.key, required this.child, required this.onTap});
  final Widget child;
  final VoidCallback onTap;

  static const text = 'Sin permiso de ubicación: su SOS saldría sin decir dónde está. Toque aquí para darlo.';

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: AppColors.orange,
          child: InkWell(
            onTap: onTap,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.location_off_rounded, color: Colors.white, size: 22),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(text, style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700, height: 1.25)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: child)),
      ],
    );
  }
}
