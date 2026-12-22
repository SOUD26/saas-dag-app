import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart';
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import '../gate/gate_link_page.dart';
import 'site_data.dart' show kOrange;
import '../../util/clock.dart';

// Modo garita (plan en `plan-garita`). Dos formas de vincular la computadora/tablet de la garita:
// 1) en el mismo equipo: el supervisor (presente en el sitio) o el admin entra con su cuenta y toca
//    "Usar este equipo como garita"; su sesión se cierra y el equipo queda como garita;
// 2) a distancia: QR o código de 10 min.
// Los porteros (nombre + PIN) los maneja el admin; el supervisor los ve.

const _webUrl = 'https://saas-dag.pages.dev/';

String _ago(String? iso) {
  final d = DateTime.tryParse(iso ?? '')?.toLocal();
  if (d == null) return 'nunca';
  final m = DateTime.now().difference(d).inMinutes;
  if (m < 2) return 'ahora';
  return agoMinutes(m);
}

String _err(Object e) => e is PostgrestException ? e.message : 'Revisa tu conexión.';

class GateSiteCard extends StatefulWidget {
  const GateSiteCard({super.key, required this.siteId, required this.asAdmin});
  final String siteId;
  final bool asAdmin;

  @override
  State<GateSiteCard> createState() => _GateSiteCardState();
}

class _GateSiteCardState extends State<GateSiteCard> {
  List<Map<String, dynamic>> _keepers = [];
  List<Map<String, dynamic>> _devices = [];
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final k = await supabase.rpc('gatekeepers_list', params: {'p_site_id': widget.siteId});
      final d = await supabase.rpc('gate_devices_list', params: {'p_site_id': widget.siteId});
      if (!mounted) return;
      setState(() {
        _keepers = [for (final r in (k as List)) Map<String, dynamic>.from(r as Map)];
        _devices = [for (final r in (d as List)) Map<String, dynamic>.from(r as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _keeperForm([Map<String, dynamic>? k]) async {
    final name = TextEditingController(text: k?['full_name'] as String? ?? '');
    final pin = TextEditingController();
    var active = (k?['active'] as bool?) ?? true;
    final isNew = k == null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(isNew ? 'Nuevo portero' : 'Editar portero'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(labelText: 'Nombre completo'),
                  onChanged: (_) => set(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pin,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: isNew ? 'PIN de 4 números' : 'PIN nuevo (vacío = no cambia)',
                    helperText: 'Dígaselo solo a él. No use 1234 ni 0000.',
                  ),
                  onChanged: (_) => set(() {}),
                ),
                if (!isNew)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Activo'),
                    value: active,
                    onChanged: (v) => set(() => active = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: name.text.trim().length < 2 || (isNew ? pin.text.length != 4 : pin.text.isNotEmpty && pin.text.length != 4)
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await supabase.rpc('gatekeeper_save', params: {
        'p_site_id': widget.siteId,
        'p_id': k?['id'],
        'p_full_name': name.text.trim(),
        'p_pin': pin.text.isEmpty ? null : pin.text,
        'p_active': active,
      });
      if (mounted) toast(context, 'Portero guardado');
      await _load();
    } catch (e) {
      if (mounted) toast(context, 'No se guardó: ${_err(e)}');
    }
  }

  Future<String?> _askLabel(String action) async {
    final label = TextEditingController(text: _devices.where((d) => d['active'] == true).isEmpty ? 'Garita principal' : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(action),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: label,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nombre (p. ej. Garita principal, Garita trasera)'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Seguir')),
        ],
      ),
    );
    if (ok != true) return null;
    return label.text.trim().isEmpty ? 'Garita' : label.text.trim();
  }

  /// Este mismo navegador queda como la garita del sitio (se cierra la sesión actual).
  Future<void> _linkHere() async {
    final label = await _askLabel('Usar este equipo como garita');
    if (label == null || !mounted) return;
    try {
      final res = await supabase.rpc('gate_link_create', params: {'p_site_id': widget.siteId, 'p_label': label});
      final code = (res as Map)['code'] as String;
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (ctx) => GateLinkPage(code: code, onCancel: () => Navigator.of(ctx).pop()),
      ));
    } catch (e) {
      if (mounted) toast(context, 'No se pudo: ${_err(e)}');
    }
  }

  Future<void> _link() async {
    final label = TextEditingController(text: _devices.where((d) => d['active'] == true).isEmpty ? 'Garita principal' : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Vincular garita'),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: label,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Nombre (p. ej. Garita principal, Garita trasera)'),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Generar código')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Map<String, dynamic> r;
    try {
      final res = await supabase.rpc('gate_link_create',
          params: {'p_site_id': widget.siteId, 'p_label': label.text.trim().isEmpty ? 'Garita' : label.text.trim()});
      r = Map<String, dynamic>.from(res as Map);
    } catch (e) {
      if (mounted) toast(context, 'No se generó: ${_err(e)}');
      return;
    }
    if (!mounted) return;
    final code = r['code'] as String;
    final exp = DateTime.tryParse(r['expires_at'] as String? ?? '')?.toLocal();
    final url = '$_webUrl?garita=$code';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Código de la garita'),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('En la computadora o tablet de la garita: escanee el QR, o abra saas-dag.pages.dev, '
                  'toque "Es la computadora de la garita" y escriba el código.'),
              const SizedBox(height: 12),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: QrImageView(data: url, size: 220),
              ),
              const SizedBox(height: 10),
              SelectableText('${code.substring(0, 4)} ${code.substring(4)}',
                  style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w700, letterSpacing: 4)),
              if (exp != null)
                Text('Vence a las ${timeOf(exp)} · un solo uso',
                    style: const TextStyle(color: AppColors.muted)),
            ],
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Listo'))],
      ),
    );
    await _load();
  }

  Future<void> _revoke(Map<String, dynamic> d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Desvincular "${d['label']}"?'),
        content: const Text('Ese dispositivo deja de registrar al instante. Para volver a usarlo hay que vincularlo de nuevo.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Desvincular'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await supabase.rpc('gate_device_revoke', params: {'p_device_id': d['id']});
      if (mounted) toast(context, 'Garita desvinculada');
      await _load();
    } catch (e) {
      if (mounted) toast(context, 'No se desvinculó: ${_err(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = _devices.where((d) => d['active'] == true).toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Garita', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text('Computadora o tablet del sitio que registra visitas sin guarda DAG. El portero entra con su PIN.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (kIsWeb)
                FilledButton.icon(
                  onPressed: _linkHere,
                  icon: const Icon(Icons.desktop_windows_rounded),
                  label: const Text('Usar este equipo como garita'),
                ),
              OutlinedButton.icon(
                onPressed: _link,
                icon: const Icon(Icons.qr_code_2_rounded),
                label: const Text('Vincular otro equipo (QR)'),
              ),
            ]),
            const SizedBox(height: 10),
            if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
            if (_state.waiting)
              const LinearProgressIndicator()
            else ...[
              if (active.isEmpty && _state.good) const Text('Ninguna garita vinculada.', style: TextStyle(color: AppColors.muted)),
              for (final d in active)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.desktop_windows_rounded),
                  title: Text(d['label'] as String? ?? 'Garita'),
                  subtitle: Text([
                    'Conectada ${_ago(d['last_seen_at'] as String?)}',
                    if (d['gatekeeper_name'] != null) 'de turno: ${d['gatekeeper_name']}',
                  ].join(' · ')),
                  trailing: widget.asAdmin
                      ? TextButton(onPressed: () => _revoke(d), child: const Text('Desvincular'))
                      : null,
                ),
              const Divider(),
              Row(children: [
                const Expanded(child: Text('Porteros', style: TextStyle(fontWeight: FontWeight.w800))),
                if (widget.asAdmin)
                  TextButton.icon(onPressed: _keeperForm, icon: const Icon(Icons.person_add_alt_rounded), label: const Text('Agregar')),
              ]),
              if (_keepers.isEmpty && _state.good) const Text('Sin porteros. Agregue al menos uno.', style: TextStyle(color: AppColors.muted)),
              for (final k in _keepers)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(k['full_name'] as String? ?? ''),
                  subtitle: Text('Último turno: ${_ago(k['last_started_at'] as String?)}'),
                  trailing: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (k['locked'] == true) const Pill('Bloqueado', kOrange),
                    if (k['active'] != true) const Pill('Inactivo', AppColors.muted) else const Pill('Activo', kOk),
                    if (widget.asAdmin)
                      IconButton(tooltip: 'Editar', onPressed: () => _keeperForm(k), icon: const Icon(Icons.edit_rounded)),
                  ]),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
