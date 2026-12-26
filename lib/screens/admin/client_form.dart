// Ficha del cliente (condominio, residencial, ofibodega…): datos completos, sus sitios y sus cuentas.
// Se guarda con save_client y los sitios con set_client_sites (solo admin de la empresa o súper admin).
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../../widgets/phone.dart';
import '../../widgets/date_field.dart';
import '../../modules.dart';
import '../super/super_data.dart' show nitLooksValid;
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
import 'staff_file.dart';
import 'staff_form.dart';
import '../condo/residents_page.dart' show openResidents;
import '../../util/server_error.dart';

const clientTypes = <String, String>{
  'condominium': 'Condominio',
  'residential': 'Residencial',
  'office_warehouse': 'Ofibodega',
  'office': 'Oficina',
  'retail': 'Comercio',
  'industrial': 'Industria',
  'other': 'Otro',
};

Future<void> openClientForm(BuildContext context, {required AdminData d, required String companyId, required Reload reload, String? clientId}) {
  return Navigator.of(context).push<void>(MaterialPageRoute(
    builder: (_) => ClientFormPage(d: d, companyId: companyId, reload: reload, clientId: clientId),
  ));
}

class ClientFormPage extends StatefulWidget {
  const ClientFormPage({super.key, required this.d, required this.companyId, required this.reload, this.clientId});
  final AdminData d;
  final String companyId;
  final Reload reload;
  final String? clientId;

  @override
  State<ClientFormPage> createState() => _ClientFormPageState();
}

class _ClientFormPageState extends State<ClientFormPage> {
  late String? _id = widget.clientId;
  final _state = LoadState();
  bool _busy = false;
  String? _error;
  String? _type;
  bool _active = true;

  /// Sus sitios (id → nombre). Se leen con la ficha y no del panel: guardar reemplaza la lista entera, y con una vieja
  /// quedarían sin cliente los que otra persona le acaba de dar.
  Map<String, String> _sites = const {};
  final _f = <String, TextEditingController>{
    for (final k in const [
      'name', 'legal_name', 'nit', 'address', 'department', 'municipality',
      'contact_name', 'contact_role', 'contact_phone', 'contact_email', 'contract_start', 'contract_end',
    ])
      k: TextEditingController(),
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _f.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_id == null) {
      setState(_state.ok);
      return;
    }
    try {
      final r = await supabase.from('clients').select().eq('id', _id!).single();
      final sites = await supabase.from('sites').select('id, name').eq('client_id', _id!).alfabetico('name').limit(kMaxRows);
      for (final k in _f.keys) {
        final v = r[k];
        if (k.startsWith('contract_')) {
          final d = parseIsoDate(v);
          _f[k]!.text = d == null ? '' : fmtDate(d);
        } else if (k == 'contact_phone') {
          _f[k]!.text = PhoneRules.current.edit(v as String?);
        } else {
          _f[k]!.text = (v as String?) ?? '';
        }
      }
      _sites = {for (final s in sites) s['id'] as String: s['name'] as String};
      _type = r['client_type'] as String?;
      _active = (r['active'] as bool?) ?? true;
      if (mounted) setState(_state.ok);
    } catch (_) {
      // Sin la ficha no se muestra el formulario: guardar vacío borraría lo que ya tiene el cliente.
      if (mounted) setState(_state.fail);
    }
  }

  String? _t(String k) {
    if (k == 'contact_phone') return PhoneRules.current.store(_f[k]!.text);
    final v = _f[k]!.text.trim();
    return v.isEmpty ? null : v;
  }

  String? _iso(String k) {
    final d = parseDmy(_f[k]!.text);
    return d == null ? null : isoDate(d);
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_t('name') == null) {
      setState(() => _error = 'Escriba el nombre del cliente.');
      return;
    }
    for (final k in const ['contract_start', 'contract_end']) {
      if (_t(k) != null && _iso(k) == null) {
        setState(() => _error = 'Revise las fechas del contrato (dd/mm/aaaa).');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final id = await supabase.rpc('save_client', params: {
        'p_id': _id,
        'p_data': {
          'company_id': widget.companyId,
          for (final k in _f.keys)
            if (!k.startsWith('contract_')) k: _t(k),
          'contract_start': _iso('contract_start'),
          'contract_end': _iso('contract_end'),
          'client_type': _type,
          'active': _active,
        },
      });
      final isNew = _id == null;
      _id = id as String;
      await widget.reload();
      if (!mounted) return;
      toast(context, isNew ? 'Cliente creado. Ahora puede asignarle sus sitios.' : 'Cambios guardados.');
    } on PostgrestException catch (e) {
      if (mounted) setState(() => _error = serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) setState(() => _error = 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickSites() async {
    final d = widget.d;
    // (sitio, nombre, cliente que lo tiene hoy si es otro)
    final options = [
      for (final e in _sites.entries) (e.key, e.value, null),
      for (final s in d.sites)
        if (s.active && !_sites.containsKey(s.id)) (s.id, s.name, s.clientId == _id ? null : s.clientId),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    if (options.isEmpty) {
      toast(context, 'La empresa aún no tiene sitios. Créelos en la pestaña Sitios.');
      return;
    }
    final sel = {..._sites.keys};
    final res = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Sitios del cliente'),
          content: SizedBox(
            width: 460,
            child: ListView(shrinkWrap: true, children: [
              for (final (id, name, owner) in options)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: sel.contains(id),
                  title: Text(name),
                  subtitle: owner != null
                      ? Text('Hoy es de ${d.clientName(owner)}: pasará a este cliente')
                      : null,
                  onChanged: (v) => set(() => v == true ? sel.add(id) : sel.remove(id)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (res == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('set_client_sites', params: {'p_client': _id, 'p_sites': res.toList()});
      if (!mounted) return;
      setState(() => _sites = {for (final (id, name, _) in options) if (res.contains(id)) id: name});
      toast(context, 'Sitios del cliente guardados.');
      await widget.reload();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se guardó. Intente de nuevo; si sigue igual, avise a quien le creó la cuenta.'));
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _text(String k, String label, {TextInputType? kb, String? hint, String? helper}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: _f[k],
          enabled: !_busy,
          keyboardType: kb,
          textCapitalization: kb == null ? TextCapitalization.sentences : TextCapitalization.none,
          onChanged: k == 'nit' ? (_) => setState(() {}) : null,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            helperText: helper,
            helperStyle: const TextStyle(color: kWarn),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final nit = _f['nit']!.text.trim();
    final accounts = _id == null ? const <AStaff>[] : d.staff.where((p) => p.clientId == _id).toList();
    return Scaffold(
      appBar: AppBar(
        title: Text(_id == null ? 'Nuevo cliente' : (_f['name']!.text.isEmpty ? 'Cliente' : _f['name']!.text)),
      ),
      body: LoadGate(
          load: _state,
          onRetry: _load,
          builder: (_) => LayoutBuilder(builder: (context, box) {
              final side = ((box.maxWidth - 720) / 2).clamp(16.0, double.infinity);
              return ListView(
                padding: EdgeInsets.fromLTRB(side, 16, side, 32),
                children: [
                  FormCard(
                    title: 'Datos del cliente',
                    subtitle: 'Solo el nombre es obligatorio; lo demás puede completarlo después.',
                    children: [
                      _text('name', 'Nombre *', hint: 'Condominio Xelagardens'),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: DropdownButtonFormField<String>(
                          // ignore: deprecated_member_use
                          value: _type,
                          isExpanded: true,
                          decoration: const InputDecoration(labelText: 'Tipo de cliente'),
                          items: [
                            for (final e in clientTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                          ],
                          onChanged: _busy ? null : (v) => setState(() => _type = v),
                        ),
                      ),
                      _text('legal_name', 'Razón social'),
                      _text('nit', 'NIT',
                          hint: '1234567-8',
                          helper: nit.length >= 2 && !nitLooksValid(nit) ? 'Revise el NIT: el dígito verificador no cuadra.' : null),
                      _text('address', 'Dirección'),
                      // Uno debajo del otro: a 360 px "Departamento" se cortaba (#49).
                      _text('department', 'Departamento'),
                      _text('municipality', 'Municipio'),
                    ],
                  ),
                  FormCard(
                    title: 'Contacto principal',
                    subtitle: 'Quien firma o administra (p. ej. el administrador del condominio).',
                    children: [
                      _text('contact_name', 'Nombre'),
                      _text('contact_role', 'Cargo', hint: 'Administrador'),
                      Row(children: [
                        Expanded(child: _text('contact_phone', 'Teléfono (+${PhoneRules.current.dial})', kb: TextInputType.phone)),
                        const SizedBox(width: 12),
                        Expanded(child: _text('contact_email', 'Correo', kb: TextInputType.emailAddress)),
                      ]),
                    ],
                  ),
                  FormCard(
                    title: 'Contrato',
                    children: [
                      Row(children: [
                        Expanded(child: DateField(controller: _f['contract_start']!, label: 'Inicio', enabled: !_busy)),
                        const SizedBox(width: 12),
                        Expanded(child: DateField(controller: _f['contract_end']!, label: 'Fin', enabled: !_busy)),
                      ]),
                      if (_id != null)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Cliente activo'),
                          value: _active,
                          onChanged: _busy ? null : (v) => setState(() => _active = v),
                        ),
                    ],
                  ),
                  if (_id == null)
                    const Text('Guarde el cliente para asignarle sitios y crear sus cuentas.',
                        style: TextStyle(color: AppColors.muted))
                  else ...[
                    FormCard(
                      title: 'Sitios del cliente',
                      children: [
                        Row(children: [
                          Expanded(
                            child: _sites.isEmpty
                                ? const NoneText('Ninguno todavía.', style: TextStyle(color: kWarn, fontWeight: FontWeight.w600))
                                : Text('${_sites.length} sitio${_sites.length == 1 ? '' : 's'}',
                                    style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600)),
                          ),
                          TextButton.icon(
                            onPressed: _busy ? null : _pickSites,
                            icon: const Icon(Icons.edit_location_alt_rounded),
                            label: const Text('Asignar'),
                          ),
                        ]),
                        Wrap(spacing: 6, runSpacing: 6, children: [
                          for (final name in _sites.values) Chip(label: Text(name)),
                        ]),
                      ],
                    ),
                    FormCard(
                      title: 'Cuentas del cliente',
                      subtitle: 'Personas del cliente que entran a la app (administrador del condominio, condóminos).',
                      children: [
                        if (accounts.isEmpty)
                          const NoneText('Ninguna todavía.')
                        else
                          for (final p in accounts)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(p.role == 'client' ? Icons.apartment_rounded : Icons.person_rounded,
                                  color: AppColors.navy),
                              title: Text(p.name),
                              subtitle: Text('${roleLabels[p.role] ?? p.role}${p.active ? '' : ' · inactiva'}'),
                            ),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(MaterialPageRoute<void>(
                                      builder: (_) => StaffFormPage(
                                        d: d,
                                        companyId: widget.companyId,
                                        reload: widget.reload,
                                        initialRole: 'client',
                                        initialClientId: _id,
                                      ),
                                    )),
                            icon: const Icon(Icons.person_add_alt_1_rounded),
                            label: const Text('Nueva cuenta de administrador'),
                          ),
                        ]),
                        // Un condómino siempre queda ligado a su casa: se agrega desde el sitio, no aquí (#48).
                        const SizedBox(height: 12),
                        const Text(
                          'Los condóminos se agregan desde su casa: abra el sitio, en "Condóminos" toque "Abrir", elija la casa '
                          'y toque "Agregar persona". Así quedan ligados a su casa y les llega la invitación por SMS.',
                          style: TextStyle(color: AppColors.muted),
                        ),
                        if (AppModules.on('condominos'))
                          for (final MapEntry(key: id, value: name) in _sites.entries)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                                onPressed: _busy ? null : () => openResidents(context, siteId: id, siteName: name),
                                icon: const Icon(Icons.house_rounded),
                                label: Text('Casas de $name'),
                              ),
                            ),
                      ],
                    ),
                  ],
                ],
              );
            })),
      bottomNavigationBar: !_state.good ? null : SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(_error!, style: const TextStyle(color: AppColors.danger)),
                ),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                onPressed: _busy ? null : _save,
                child: _busy
                    ? const SizedBox(
                        width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Text(_id == null ? 'Crear cliente' : 'Guardar cambios'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
