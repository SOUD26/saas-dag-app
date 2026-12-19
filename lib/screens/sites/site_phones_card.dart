import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, toast;
import 'site_data.dart' show siteDbError;

// Teléfonos personales POR SITIO (Isaac, 2026-12-15). Solo administrador y súper admin.
// - Heredar: el sitio hace lo que diga el interruptor "Solo teléfonos de la empresa" (que ahora es el valor por defecto).
// - Permitir personales: en este sitio se puede iniciar turno con cualquier teléfono.
// - Solo registrados: en este sitio solo inician turno los teléfonos aprobados por el administrador.
// Solo afecta el INICIO DE TURNO. El pánico, el cierre de sesión y el ingreso a la app nunca se bloquean.
// Lo decide el servidor (site_phones_policy / set_site_phones_policy, queda en la bitácora de la empresa).

const _options = [
  ('inherit', 'Heredar de la empresa', 'Hace lo mismo que el interruptor general de teléfonos de la empresa.'),
  ('allow', 'Permitir teléfonos personales', 'Los guardas pueden iniciar turno aquí con su propio teléfono.'),
  ('registered_only', 'Solo teléfonos registrados', 'Solo inician turno aquí los teléfonos que usted aprobó.'),
];

class SitePhonesCard extends StatefulWidget {
  const SitePhonesCard({super.key, required this.siteId, this.testData});
  final String siteId;

  /// Solo para pruebas de pantalla: {policy, company_required, effective}.
  @visibleForTesting
  final Map<String, dynamic>? testData;

  @override
  State<SitePhonesCard> createState() => _SitePhonesCardState();
}

class _SitePhonesCardState extends State<SitePhonesCard> {
  Map<String, dynamic>? _d;
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.testData != null) {
      setState(() => _d = widget.testData);
      return;
    }
    try {
      final r = await supabase.rpc('site_phones_policy', params: {'p_site': widget.siteId});
      if (mounted) {
        setState(() {
          _d = Map<String, dynamic>.from(r as Map);
          _failed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _set(String policy) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_site_phones_policy', params: {'p_site': widget.siteId, 'p_policy': policy});
      if (mounted) toast(context, 'Guardado. Queda anotado quién lo cambió.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, siteDbError(e));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final policy = (d?['policy'] as String?) ?? 'inherit';
    final companyOn = d?['company_required'] == true;
    final effective = d?['effective'] == true;
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.phonelink_lock_outlined, color: AppColors.navy),
          const SizedBox(width: 8),
          const Expanded(child: Text('Teléfonos personales', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 4),
        const Text('Solo cambia quién puede INICIAR TURNO en este sitio. El pánico y el ingreso a la app nunca se bloquean.',
            style: TextStyle(fontSize: 13, color: AppColors.muted)),
        if (_failed)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('No se pudo cargar. Revisa tu conexión.', style: TextStyle(color: AppColors.muted)),
          )
        else if (d == null)
          const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator())
        else ...[
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: policy,
            onChanged: (v) {
              if (!_busy && v != null && v != policy) _set(v);
            },
            child: Column(children: [
              for (final o in _options)
                RadioListTile<String>(
                  value: o.$1,
                  enabled: !_busy,
                  contentPadding: EdgeInsets.zero,
                  title: Text(o.$2, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                      o.$1 == 'inherit'
                          ? '${o.$3} Hoy la empresa ${companyOn ? 'exige teléfonos registrados' : 'permite teléfonos personales'}.'
                          : o.$3,
                      style: const TextStyle(fontSize: 13)),
                ),
            ]),
          ),
          Text(
              effective
                  ? 'En este sitio hoy: solo teléfonos registrados.'
                  : 'En este sitio hoy: se permiten teléfonos personales.',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ]),
    );
  }
}
