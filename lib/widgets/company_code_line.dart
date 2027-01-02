import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../supabase.dart';
import '../theme.dart';
import 'load_state.dart';

/// Código de empresa que el guarda escribe para entrar a la app (columna `companies.code`, 6 caracteres, no cambia).
/// Lo ven el administrador y el supervisor en su inicio (Isaac, 2026-12-18): antes solo estaba en la ficha del súper admin.
/// Si ya se conoce (viene con la ficha de quien entró) se pasa en [code]; si no, se lee con [companyId]
/// (el súper admin mirando una empresa).
class CompanyCodeLine extends StatefulWidget {
  const CompanyCodeLine({super.key, this.code, this.companyId, @visibleForTesting this.skipLoad = false});
  final String? code;
  final String? companyId;
  final bool skipLoad;

  @override
  State<CompanyCodeLine> createState() => _CompanyCodeLineState();
}

class _CompanyCodeLineState extends State<CompanyCodeLine> {
  String? _code;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _code = widget.code;
    if (_code == null && widget.companyId != null && !widget.skipLoad) _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.from('companies').select('code').eq('id', widget.companyId!).maybeSingle();
      if (!mounted) return;
      setState(() {
        _code = r?['code'] as String?;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    final code = _code;
    if (_state.failed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: StaleStrip.card(since: _state.at, what: 'código de empresa', onRetry: _load),
      );
    }
    if (code == null || code.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(children: [
        const Icon(Icons.badge_outlined, size: 20, color: AppColors.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              const TextSpan(text: 'Código de empresa para los guardas: '),
              TextSpan(text: code, style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1.5)),
            ]),
            style: const TextStyle(fontSize: 15, color: AppColors.muted),
          ),
        ),
        IconButton(
          tooltip: 'Copiar código',
          icon: const Icon(Icons.copy_rounded, size: 20),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: code));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Código copiado')));
            }
          },
        ),
      ]),
    );
  }
}
