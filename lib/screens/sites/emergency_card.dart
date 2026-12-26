import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../panic/emergency_calls.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, toast;
import '../../util/server_error.dart';

// Números de emergencia del sitio: PNC más cercana, bomberos, hospital, encargado del cliente.
// Los carga el admin o el supervisor del sitio (save_site_emergency); los ve el guarda y aparecen
// en la pantalla de llamadas después del pánico y en la alarma del supervisor.

class SiteEmergencyCard extends StatefulWidget {
  const SiteEmergencyCard({super.key, required this.siteId});
  final String siteId;

  @override
  State<SiteEmergencyCard> createState() => _SiteEmergencyCardState();
}

class _Row {
  _Row(this.kind, String label, String phone)
      : label = TextEditingController(text: label),
        phone = TextEditingController(text: phone);
  String kind;
  final TextEditingController label;
  final TextEditingController phone;
  String? error;

  String get digits {
    final raw = phone.text.replaceAll(RegExp(r'[^0-9+]'), '');
    return raw.isEmpty ? '' : raw[0] + raw.substring(1).replaceAll('+', '');
  }
}

/// Teléfono: solo dígitos, espacios, guiones y un "+" al inicio.
final _phoneChars = FilteringTextInputFormatter.allow(RegExp(r'[0-9+\- ]'));

class _SiteEmergencyCardState extends State<SiteEmergencyCard> {
  List<EmergencyNumber> _nums = [];
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await supabase
          .from('site_emergency_numbers')
          .select('kind, label, phone')
          .eq('site_id', widget.siteId)
          .eq('active', true)
          .ordenDeLaEmpresa(desempate: 'id').limit(kMaxRows);
      if (!mounted) return;
      setState(() {
        _nums = [for (final r in rows) EmergencyNumber.fromMap(r)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  List<String> get _missing => [
        if (!_nums.any((n) => n.kind == 'police')) 'Policía',
        if (!_nums.any((n) => n.kind == 'fire')) 'Bomberos',
      ];

  Future<void> _edit() async {
    final rows = [for (final n in _nums) _Row(n.kind, n.label, n.phone)];
    for (final k in const ['police', 'fire']) {
      if (!rows.any((r) => r.kind == k)) {
        rows.add(_Row(k, k == 'police' ? 'PNC subestación más cercana' : 'Bomberos del municipio', ''));
      }
    }
    if (_nums.isEmpty) {
      rows.addAll([
        _Row('medical', 'Hospital más cercano', ''),
        _Row('client', 'Encargado del cliente', ''),
      ]);
    }
    rows.sort((a, b) => _order(a.kind).compareTo(_order(b.kind)));

    // Revisa en el teléfono antes de enviar: el error queda en la fila, no en un aviso suelto.
    bool valid() {
      var ok = true;
      for (final r in rows) {
        final d = r.digits;
        r.error = null;
        if (d.isEmpty) {
          if (r.kind == 'police' || r.kind == 'fire') {
            r.error = 'Obligatorio';
            ok = false;
          }
        } else if (d.replaceAll('+', '').length < 3) {
          r.error = 'Muy corto';
          ok = false;
        } else if (d.replaceAll('+', '').length > 15) {
          r.error = 'Un solo número (para otro, "Agregar otro")';
          ok = false;
        }
      }
      return ok;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Números de emergencia del sitio'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Los del lugar. Policía y Bomberos son obligatorios. Un número por fila; '
                      'los nacionales (110, 122, 123 y 125) ya salen siempre. Deje vacío un número para quitarlo.',
                      style: TextStyle(color: AppColors.muted)),
                  const SizedBox(height: 12),
                  for (final r in rows)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                      decoration: BoxDecoration(
                        border: Border.all(color: r.error == null ? AppColors.muted.withValues(alpha: 0.3) : AppColors.danger),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        DropdownButton<String>(
                          value: r.kind,
                          isExpanded: true,
                          underline: const SizedBox.shrink(),
                          items: [
                            for (final k in const ['police', 'fire', 'medical', 'client', 'other'])
                              DropdownMenuItem(
                                value: k,
                                child: Text(k == 'police' || k == 'fire' ? '${emergencyKindLabel(k)} (obligatorio)' : emergencyKindLabel(k)),
                              ),
                          ],
                          onChanged: (v) => set(() => r.kind = v ?? 'other'),
                        ),
                        TextField(
                          controller: r.label,
                          maxLength: 80,
                          decoration: const InputDecoration(labelText: 'Nombre (ej. PNC Zona 3)', counterText: ''),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: r.phone,
                          keyboardType: TextInputType.phone,
                          inputFormatters: [_phoneChars, LengthLimitingTextInputFormatter(20)],
                          onChanged: (_) {
                            if (r.error != null) set(() => r.error = null);
                          },
                          decoration: InputDecoration(labelText: 'Teléfono', hintText: '7761 1234', errorText: r.error),
                        ),
                      ]),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: rows.length >= 20 ? null : () => set(() => rows.add(_Row('other', '', ''))),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Agregar otro'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () {
                if (valid()) {
                  Navigator.pop(ctx, true);
                } else {
                  set(() {});
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final items = [
      for (final r in rows)
        if (r.digits.isNotEmpty)
          {
            'kind': r.kind,
            'label': r.label.text.trim().length < 2 ? emergencyKindLabel(r.kind) : r.label.text.trim(),
            'phone': r.digits,
          },
    ];
    try {
      await supabase.rpc('save_site_emergency', params: {'p_site_id': widget.siteId, 'p_items': items});
      if (mounted) toast(context, 'Números guardados');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó: revise su conexión.');
    }
  }

  static int _order(String k) => const ['police', 'fire', 'medical', 'client', 'other'].indexOf(k);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(child: Text('Números de emergencia', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
              // Sin los números de hoy no se edita: guardar borraría los que ya tiene el sitio.
              TextButton.icon(onPressed: _state.good ? _edit : null, icon: const Icon(Icons.edit_rounded), label: const Text('Editar')),
            ]),
            const Text('Salen al guarda después del pánico y en la alarma del supervisor.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
            if (_state.waiting)
              const LinearProgressIndicator()
            else ...[
              if (_missing.isNotEmpty && _state.good)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('Falta: ${_missing.join(' y ')} (obligatorio; mientras falte hay alerta roja).',
                      style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
                ),
              for (final n in _nums)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(n.icon, color: AppColors.navy),
                  title: Text(n.label),
                  subtitle: Text(n.phone),
                  trailing: IconButton(tooltip: 'Llamar', onPressed: () => callNumber(n.phone), icon: const Icon(Icons.call_rounded)),
                ),
            ],
            const SizedBox(height: 4),
            Text('Nacionales: ${nationalEmergency.map((n) => '${n.label} ${n.phone}').join(' · ')}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
