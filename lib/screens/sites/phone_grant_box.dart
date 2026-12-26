import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show toast;
import '../../util/server_error.dart';

/// Dentro del expediente de la alerta "Registro no aceptado: ... teléfono no registrado": el administrador (o el
/// súper admin) decide ahí mismo si el guarda puede iniciar turno con ese teléfono: una sola vez, varias veces
/// (2 a 5, vence en 48 h), para siempre (aprueba el teléfono que el guarda pidió) o rechazar. Cierra la alerta con nota
/// y queda en la bitácora. Datos: `phone_grant_info`, `phone_grant_decide`. Pánico, entrada y cierre de sesión nunca se bloquean.
class PhoneGrantBox extends StatefulWidget {
  const PhoneGrantBox({super.key, required this.alertId, this.onDone, @visibleForTesting this.initialInfo});
  final String alertId;
  final VoidCallback? onDone;

  /// Solo para pruebas de diseño: evita leer del servidor.
  final Map<String, dynamic>? initialInfo;

  @override
  State<PhoneGrantBox> createState() => _PhoneGrantBoxState();
}

class _PhoneGrantBoxState extends State<PhoneGrantBox> {
  Map<String, dynamic>? _info;
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _info = widget.initialInfo;
    if (_info == null) _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('phone_grant_info', params: {'p_alert': widget.alertId});
      if (!mounted) return;
      setState(() {
        _info = Map<String, dynamic>.from(r as Map);
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _decide(String mode, {int uses = 1, String? note}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('phone_grant_decide', params: {'p_alert': widget.alertId, 'p_mode': mode, 'p_uses': uses, 'p_note': note});
      if (!mounted) return;
      toast(
          context,
          switch (mode) {
            'permanent' => 'Teléfono aprobado para siempre. La alerta quedó cerrada.',
            'reject' => 'Teléfono rechazado. La alerta quedó cerrada.',
            _ => uses == 1 ? 'Aprobado una sola vez. La alerta quedó cerrada.' : 'Aprobado $uses veces. La alerta quedó cerrada.',
          });
      widget.onDone?.call();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a su administrador.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _several() async {
    var n = 2;
    final picked = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('¿Cuántas veces?'),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Cada vez que el guarda inicia turno gasta una. Al acabarse, vuelve a pedir. Vence en 48 horas.'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              for (final v in [2, 3, 4, 5])
                ChoiceChip(label: Text('$v veces'), selected: n == v, onSelected: (_) => setS(() => n = v)),
            ]),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, n), child: const Text('Aprobar')),
          ],
        ),
      ),
    );
    if (picked != null) await _decide('uses', uses: picked);
  }

  Future<void> _reject() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Rechazar este teléfono?'),
        content: const Text('El guarda no podrá iniciar turno con ese teléfono y la alerta se cierra. Queda en la bitácora.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rechazar')),
        ],
      ),
    );
    if (ok == true) await _decide('reject');
  }

  @override
  Widget build(BuildContext context) {
    final i = _info;
    if (_state.failed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: StaleStrip.card(since: _state.at, what: 'permiso del teléfono', onRetry: _load),
      );
    }
    if (i == null || i['applies'] != true) return const SizedBox.shrink();
    final name = (i['guard_name'] as String?) ?? 'El guarda';
    final canForever = i['has_pending_phone'] == true;
    const small = ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 46)));
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warn.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warn),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          const Icon(Icons.phone_android_rounded, color: AppColors.warn),
          const SizedBox(width: 8),
          Expanded(
              child: Text('$name no pudo entrar al puesto: su teléfono no está registrado',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
        ]),
        const SizedBox(height: 6),
        const Text('¿Le das permiso? Al aprobar, esta alerta se cierra y queda anotado quién lo aprobó.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 8),
        FilledButton.icon(
          style: small,
          onPressed: _busy ? null : () => _decide('uses', uses: 1),
          icon: const Icon(Icons.check_rounded),
          label: const Text('Aprobar, una sola vez'),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          style: small,
          onPressed: _busy ? null : _several,
          icon: const Icon(Icons.repeat_rounded),
          label: const Text('Aprobar varias veces'),
        ),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          style: small,
          onPressed: _busy || !canForever ? null : () => _decide('permanent'),
          icon: const Icon(Icons.verified_rounded),
          label: const Text('Aprobar este teléfono para siempre'),
        ),
        if (!canForever)
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Text('Para siempre: el guarda debe tocar "Pedir registro" en su teléfono primero.',
                style: TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: _busy ? null : _reject,
          icon: const Icon(Icons.block_rounded, color: AppColors.danger),
          label: const Text('Rechazar', style: TextStyle(color: AppColors.danger)),
        ),
      ]),
    );
  }
}
