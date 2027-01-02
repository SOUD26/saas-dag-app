import 'dart:async';

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../alerts/web_alarm.dart';
import '../alerts/web_alarm_banner.dart';
import '../errors/error_reporter.dart';
import '../supabase.dart';
import '../theme.dart';

/// Lo que el servidor sabe de los avisos de quien tiene la sesión abierta (`my_push_status`).
/// Regla (un teléfono = un usuario): una ficha de avisos vive mientras viva la sesión que la registró.
class PushStatusInfo {
  const PushStatusInfo({required this.here, required this.phones});

  /// ESTE equipo (esta sesión) recibe los avisos con la app cerrada.
  final bool here;

  /// Nombres de los teléfonos donde sí le suenan ("Xiaomi Redmi Note 12"); el de aquí incluido.
  final List<String> phones;

  static PushStatusInfo fromJson(Map<dynamic, dynamic> j) => PushStatusInfo(
        here: j['here'] == true,
        phones: [
          for (final p in (j['phones'] as List? ?? const []))
            ((p as Map)['label'] as String?)?.trim().isNotEmpty == true ? (p['label'] as String).trim() : 'un teléfono',
        ],
      );
}

class PushStatus {
  /// Sube cuando el teléfono termina de registrarse: la franja vuelve a preguntar.
  static final changed = ValueNotifier<int>(0);

  /// El teléfono se está registrando ahora mismo: la franja espera el resultado en vez de decir "no recibe".
  static final registering = ValueNotifier<bool>(false);

  /// La franja pide a la puerta de permisos (`PushGate`) que registre el teléfono otra vez.
  static final retryRegister = ValueNotifier<int>(0);

  static Future<PushStatusInfo> load() async =>
      PushStatusInfo.fromJson(await supabase.rpc('my_push_status') as Map);
}

enum _Test { idle, sending, sent, waiting, failed }

/// Franja de cada rol (guarda, supervisor, administración, monitoreo): dice si ESTE equipo recibe sus avisos.
/// Nunca calla un fallo: si no se pudo preguntar, lo dice y ofrece reintentar.
class PushStatusBanner extends StatefulWidget {
  const PushStatusBanner({super.key, @visibleForTesting this.testInfo, @visibleForTesting this.testFailed = false, @visibleForTesting this.testAndroid, @visibleForTesting this.testWeb});

  @visibleForTesting
  final PushStatusInfo? testInfo;
  @visibleForTesting
  final bool testFailed;
  @visibleForTesting
  final bool? testAndroid;

  /// Solo para pruebas de diseño: estado del navegador (la franja de la web).
  @visibleForTesting
  final WebAlarmState? testWeb;

  /// Su nombre propio: lo que aparezca a su lado no la hace empezar de cero.
  @override
  Key get key => super.key ?? const ValueKey('avisos de este equipo');

  @override
  State<PushStatusBanner> createState() => _PushStatusBannerState();
}

class _PushStatusBannerState extends State<PushStatusBanner> with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  PushStatusInfo? _info;
  bool _failed = false;
  _Test _test = _Test.idle;
  String? _testError;

  bool get _android => widget.testAndroid ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.android);
  bool get _isTest => widget.testInfo != null || widget.testFailed;

  @override
  void initState() {
    super.initState();
    _info = widget.testInfo;
    _failed = widget.testFailed;
    if (_isTest) return;
    WidgetsBinding.instance.addObserver(this);
    PushStatus.changed.addListener(_load);
    PushStatus.registering.addListener(_onRegistering);
    _load();
  }

  @override
  void dispose() {
    if (!_isTest) {
      WidgetsBinding.instance.removeObserver(this);
      PushStatus.changed.removeListener(_load);
      PushStatus.registering.removeListener(_onRegistering);
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _load() async {
    try {
      final info = await PushStatus.load();
      if (!mounted) return;
      setState(() {
        _info = info;
        _failed = false;
      });
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'push-estado');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _onRegistering() {
    if (!mounted) return;
    setState(() {});
    if (!PushStatus.registering.value) _load(); // terminó (bien o mal): se pregunta el resultado al servidor
  }

  void _retry() {
    if (_android) PushStatus.retryRegister.value++;
    _load();
  }

  /// Manda un aviso de prueba a este teléfono y dice la verdad de lo que pasó: "enviado" solo cuando el servicio
  /// de avisos lo aceptó. Pregunta el resultado cada 2 s, hasta 20 s.
  Future<void> _sendTest() async {
    setState(() {
      _test = _Test.sending;
      _testError = null;
    });
    try {
      final id = await supabase.rpc('push_test_self') as String;
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(seconds: 2));
        final r = await supabase.rpc('push_test_result', params: {'p_id': id}) as Map?;
        final state = r?['state'];
        if (state == 'sent') {
          if (mounted) setState(() => _test = _Test.sent);
          return;
        }
        if (state == 'failed') {
          if (mounted) {
            setState(() {
              _test = _Test.failed;
              _testError = r?['error'] as String?;
            });
          }
          return;
        }
      }
      if (mounted) setState(() => _test = _Test.waiting);
    } on PostgrestException catch (e) {
      // El servidor dice el motivo en español (p. ej. "Este equipo no está registrado para recibir avisos.").
      if (mounted) {
        setState(() {
          _test = _Test.failed;
          _testError = e.message;
        });
      }
      unawaited(_load());
    } catch (e, st) {
      ErrorReporter.reportUnlessOffline(e, st, area: 'push-prueba');
      if (mounted) {
        setState(() {
          _test = _Test.failed;
          _testError = 'no se pudo hablar con el servidor';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final info = _info;
    if (info == null) {
      if (!_failed) return const SizedBox.shrink(); // primera carga en curso
      return _box(
        tone: AppColors.warn,
        icon: Icons.help_outline_rounded,
        title: 'No se pudo comprobar si este equipo recibe avisos',
        body: 'Revise la conexión y vuelva a intentar.',
        action: 'Reintentar',
        onAction: _retry,
      );
    }
    if (info.here) return _okLine();
    if (_android && !_isTest && PushStatus.registering.value) return const SizedBox.shrink();
    if (_android) {
      return _box(
        tone: AppColors.danger,
        icon: Icons.notifications_off_rounded,
        title: 'Este teléfono todavía NO recibe sus avisos',
        body: 'Las alarmas no le van a sonar aquí con la app cerrada. Toque Reintentar; '
            'si sigue igual, revise la señal de internet.',
        action: 'Reintentar',
        onAction: _retry,
      );
    }
    // En un navegador la franja dice si ESTA página suena y qué falta para que suene.
    final webState = widget.testWeb ?? WebAlarm.instance.state.value;
    if (webState.supported) return WebAlarmBanner(phones: info.phones, testState: widget.testWeb);
    if (info.phones.isNotEmpty) {
      return _box(
        tone: AppColors.muted,
        icon: Icons.smartphone_rounded,
        title: 'Sus avisos suenan en ${_list(info.phones)}',
        body: 'En este navegador solo los ve con la página abierta.',
      );
    }
    return _box(
      tone: AppColors.danger,
      icon: Icons.notifications_off_rounded,
      title: 'Usted NO recibe avisos con sonido',
      body: 'No tiene ningún teléfono registrado: si hay un pánico o una alarma y esta página está cerrada, '
          'no se va a enterar. Instale la app en un teléfono y entre con su usuario.',
    );
  }

  static String _list(List<String> phones) =>
      phones.length == 1 ? 'su teléfono (${phones.first})' : 'sus ${phones.length} teléfonos (${phones.join(', ')})';

  Widget _okLine() {
    final (String text, Color color) = switch (_test) {
      _Test.idle => ('Este teléfono recibe sus avisos.', AppColors.ink),
      _Test.sending => ('Enviando aviso de prueba…', AppColors.ink),
      _Test.sent => ('Aviso de prueba enviado. Debe sonar en este teléfono en unos segundos.', AppColors.ink),
      _Test.waiting => ('El aviso de prueba sigue en camino. Si no suena en un minuto, revise la señal.', AppColors.warn),
      _Test.failed => ('No se pudo enviar el aviso de prueba${_testError == null ? '' : ': $_testError'}.', AppColors.danger),
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(children: [
        Icon(_test == _Test.failed ? Icons.error_outline_rounded : Icons.notifications_active_outlined, color: color),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color))),
        TextButton(
          onPressed: _test == _Test.sending ? null : _sendTest,
          child: const Text('Probar aviso'),
        ),
      ]),
    );
  }

  Widget _box({
    required Color tone,
    required IconData icon,
    required String title,
    required String body,
    String? action,
    VoidCallback? onAction,
  }) {
    final alert = tone != AppColors.muted;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: alert ? tone.withValues(alpha: 0.08) : AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: alert ? tone : AppColors.line, width: alert ? 2 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: tone),
          const SizedBox(width: 10),
          Expanded(
            child: Text(title,
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: alert ? tone : AppColors.ink)),
          ),
        ]),
        const SizedBox(height: 4),
        Text(body, style: const TextStyle(fontSize: 15, height: 1.3, color: AppColors.ink)),
        if (action != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: onAction,
              child: Text(action),
            ),
          ),
        ],
      ]),
    );
  }
}
