import 'package:flutter/material.dart';

import '../theme.dart';
import 'web_alarm.dart';

/// Franja de la web (administración, supervisor, monitoreo): dice si ESTE navegador suena con una alarma y qué
/// falta para que suene. Nunca calla: sin sonido ni permiso, lo dice en rojo con el botón para activarlo.
class WebAlarmBanner extends StatefulWidget {
  const WebAlarmBanner({super.key, required this.phones, this.testState});

  /// Teléfonos donde a esta persona sí le suenan los avisos (vacío: ninguno).
  final List<String> phones;

  @visibleForTesting
  final WebAlarmState? testState;

  @override
  State<WebAlarmBanner> createState() => _WebAlarmBannerState();
}

class _WebAlarmBannerState extends State<WebAlarmBanner> {
  String? _tested;

  @override
  void initState() {
    super.initState();
    if (widget.testState == null) WebAlarm.instance.state.addListener(_changed);
  }

  @override
  void dispose() {
    if (widget.testState == null) WebAlarm.instance.state.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _enable() async {
    await WebAlarm.instance.enable();
    if (mounted) setState(() => _tested = null);
  }

  void _test() {
    final ok = WebAlarm.instance.test();
    setState(() => _tested = ok
        ? 'Sonó la alarma de prueba. Si no la oyó, suba el volumen de esta computadora.'
        : 'No pudo sonar: el navegador todavía tiene el sonido bloqueado.');
  }

  String get _closed => widget.phones.isEmpty
      ? 'Con esta página cerrada no se entera: instale la app en un teléfono y entre con su usuario.'
      : 'Con esta página cerrada le suenan en ${widget.phones.length == 1 ? 'su teléfono (${widget.phones.first})' : 'sus ${widget.phones.length} teléfonos'}.';

  @override
  Widget build(BuildContext context) {
    final s = widget.testState ?? WebAlarm.instance.state.value;
    if (s.failing) {
      return _box(
        tone: AppColors.danger,
        icon: Icons.cloud_off_rounded,
        title: 'Esta página no logra preguntar por sus alarmas',
        body: 'Si hay un pánico o una alarma ahora, aquí no va a sonar. Revise la conexión a internet.',
      );
    }
    if (!s.sound && !s.notifOn) {
      return _box(
        tone: AppColors.danger,
        icon: Icons.notifications_off_rounded,
        solid: true,
        title: 'Este navegador todavía NO suena',
        body: 'Un pánico o una alarma roja no le va a sonar aquí hasta que lo active. $_closed',
        action: 'Activar sonido y avisos',
        onAction: _enable,
      );
    }
    if (!s.sound) {
      return _box(
        tone: AppColors.warn,
        solid: true,
        icon: Icons.volume_off_rounded,
        title: 'Sin sonido: una alarma ahora no se oye',
        body: 'El navegador lo pide cada vez que se abre la página. Toque el botón y queda activado.',
        action: 'Activar sonido',
        onAction: _enable,
      );
    }
    if (s.notif == 'default') {
      return _box(
        tone: AppColors.warn,
        icon: Icons.notifications_none_rounded,
        title: 'Falta permitir las notificaciones',
        body: 'El sonido ya funciona con esta página abierta. Permita las notificaciones para ver el aviso '
            'aunque esté mirando otra pestaña.',
        action: 'Permitir notificaciones',
        onAction: _enable,
      );
    }
    if (!s.notifOn) {
      return _box(
        tone: AppColors.warn,
        icon: Icons.notifications_paused_rounded,
        title: 'Las notificaciones están bloqueadas en este navegador',
        body: 'El sonido sí funciona con esta página abierta. Para ver también el aviso: toque el candado junto a '
            'la dirección de la página, Notificaciones, Permitir. ${_tested ?? ''}',
        action: 'Probar sonido',
        onAction: _test,
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Row(children: [
        const Icon(Icons.notifications_active_outlined, color: AppColors.ink),
        const SizedBox(width: 10),
        Expanded(
          child: Text(_tested ?? 'Este navegador suena con pánicos y alarmas rojas mientras la página esté abierta. $_closed',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
        ),
        TextButton(onPressed: _test, child: const Text('Probar sonido')),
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
    bool solid = false, // sin sonido: franja llena, para que no pase por un aviso más
  }) {
    final ink = solid ? Colors.white : AppColors.ink;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: solid ? tone : tone.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: tone, width: 2),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: solid ? Colors.white : tone, size: solid ? 28 : 24),
          const SizedBox(width: 10),
          Expanded(child: Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: solid ? Colors.white : tone))),
        ]),
        const SizedBox(height: 4),
        Text(body, style: TextStyle(fontSize: 15, height: 1.3, color: ink)),
        if (action != null) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: solid
                ? FilledButton.icon(
                    style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 52), backgroundColor: Colors.white, foregroundColor: tone),
                    onPressed: onAction,
                    icon: const Icon(Icons.volume_up_rounded),
                    label: Text(action),
                  )
                : OutlinedButton(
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
