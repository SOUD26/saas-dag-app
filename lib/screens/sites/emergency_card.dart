import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../panic/emergency_calls.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, toast;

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
}

class _SiteEmergencyCardState extends State<SiteEmergencyCard> {
  List<EmergencyNumber> _nums = [];
  bool _loaded = false;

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
          .order('sort_order');
      if (!mounted) return;
      setState(() {
        _nums = [for (final r in rows) EmergencyNumber.fromMap(r)];
        _loaded = true;
      });
    } catch (_) {
      if (mounted) setState(() => _loaded = true);
    }
  }

  Future<void> _edit() async {
    final rows = [for (final n in _nums) _Row(n.kind, n.label, n.phone)];
    if (rows.isEmpty) {
      rows.addAll([
        _Row('police', 'PNC subestación más cercana', ''),
        _Row('fire', 'Bomberos del municipio', ''),
        _Row('medical', 'Hospital más cercano', ''),
        _Row('client', 'Encargado del cliente', ''),
      ]);
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Números de emergencia del sitio'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Los del lugar (no los nacionales: 110, 122, 123 y 125 ya salen siempre). '
                      'Deje vacío el número para quitarlo.', style: TextStyle(color: AppColors.muted)),
                  const SizedBox(height: 10),
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Row(children: [
                        DropdownButton<String>(
                          value: r.kind,
                          items: [
                            for (final k in const ['police', 'fire', 'medical', 'client', 'other'])
                              DropdownMenuItem(value: k, child: Text(emergencyKindLabel(k))),
                          ],
                          onChanged: (v) => set(() => r.kind = v ?? 'other'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(flex: 3, child: TextField(controller: r.label, decoration: const InputDecoration(labelText: 'Nombre'))),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: r.phone,
                            keyboardType: TextInputType.phone,
                            decoration: const InputDecoration(labelText: 'Teléfono'),
                          ),
                        ),
                      ]),
                    ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => set(() => rows.add(_Row('other', '', ''))),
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
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final items = [
      for (final r in rows)
        if (r.phone.text.replaceAll(RegExp(r'[^0-9+]'), '').length >= 3)
          {'kind': r.kind, 'label': r.label.text.trim().isEmpty ? emergencyKindLabel(r.kind) : r.label.text.trim(), 'phone': r.phone.text},
    ];
    try {
      await supabase.rpc('save_site_emergency', params: {'p_site_id': widget.siteId, 'p_items': items});
      if (mounted) toast(context, 'Números guardados');
      await _load();
    } catch (e) {
      if (mounted) toast(context, 'No se guardó: ${e is PostgrestException ? e.message : 'revisa tu conexión'}');
    }
  }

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
              TextButton.icon(onPressed: _edit, icon: const Icon(Icons.edit_rounded), label: const Text('Editar')),
            ]),
            const Text('Salen al guarda después del pánico y en la alarma del supervisor.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            if (!_loaded)
              const LinearProgressIndicator()
            else if (_nums.isEmpty)
              const Text('Sin números del lugar. Agregue al menos la PNC más cercana.',
                  style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600))
            else
              for (final n in _nums)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(n.icon, color: AppColors.navy),
                  title: Text(n.label),
                  subtitle: Text(n.phone),
                  trailing: IconButton(tooltip: 'Llamar', onPressed: () => callNumber(n.phone), icon: const Icon(Icons.call_rounded)),
                ),
            const SizedBox(height: 4),
            Text('Nacionales: ${nationalEmergency.map((n) => '${n.label} ${n.phone}').join(' · ')}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}
