import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;

import '../../supabase.dart';
import '../guard/guard_ui.dart';

/// Vincula este navegador como la garita de un sitio con el código que genera el administrador
/// (QR o 8 letras; vale 10 min y un solo uso). No hay usuario ni contraseña.
class GateLinkPage extends StatefulWidget {
  const GateLinkPage({super.key, this.code, this.onCancel});
  final String? code;
  final VoidCallback? onCancel;

  @override
  State<GateLinkPage> createState() => _GateLinkPageState();
}

class _GateLinkPageState extends State<GateLinkPage> {
  late final _code = TextEditingController(text: widget.code ?? '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  String get _clean => _code.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  Future<void> _link() async {
    final current = supabase.auth.currentUser;
    if (current != null) {
      final ok = await askYesNo(context, '¿Usar este navegador como garita?',
          sub: 'Se cerrará la sesión de ${current.email ?? 'la cuenta actual'} en este navegador.',
          yes: 'Sí, vincular', no: 'No', color: gNavy);
      if (!ok) return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await supabase.functions.invoke('gate-link', body: {'code': _clean});
      final d = res.data;
      final token = d is Map ? d['refresh_token'] as String? : null;
      if (token == null) throw const FormatException();
      if (current != null) await supabase.auth.signOut();
      await supabase.auth.setSession(token);
      // AuthGate abre la garita al cambiar la sesión; se cierran las pantallas abiertas encima.
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } on FunctionException catch (e) {
      final det = e.details;
      setState(() => _error = det is Map && det['error'] is String ? det['error'] as String : 'No se pudo vincular.');
    } catch (_) {
      setState(() => _error = 'No se pudo vincular. Revise la conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GuardPage(
      title: 'Vincular garita',
      showPanic: false,
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          GuardMainButton(
            label: 'Vincular',
            color: gGreen,
            busy: _busy,
            onTap: _clean.length == 8 && !_busy ? _link : null,
          ),
          if (widget.onCancel != null)
            TextButton(
              onPressed: _busy ? null : widget.onCancel,
              child: const Text('Volver', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            ),
        ],
      ),
      children: [
        const GuardTitle('Código de la garita',
            sub: 'El administrador lo genera en la ficha del sitio → Garita → Vincular. Vale 10 minutos.'),
        TextField(
          controller: _code,
          autofocus: widget.code == null,
          textCapitalization: TextCapitalization.characters,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w900, letterSpacing: 6),
          decoration: const InputDecoration(hintText: 'ABCD2345'),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _clean.length == 8 ? _link() : null,
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          GuardCard(
            color: const Color(0xFFFDECEA),
            border: gRed,
            child: Text(_error!, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: gRed)),
          ),
        ],
      ],
    );
  }
}
