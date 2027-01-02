// App del condómino: anunciar visitas y trabajadores, ver quién está dentro de su casa,
// responder si alguien no ha salido, avisos de la administración y (el titular) su familia y obras.
import '../../widgets/phone.dart';
import 'package:flutter/material.dart';

import '../../models/profile.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/app_nav.dart';
import '../../widgets/line_icons.dart';
import '../admin/admin_ui.dart' show Pill, kWarn, toast;
import 'condo_data.dart';
import '../../util/clock.dart';
import '../../util/time_text.dart';

class ResidentHome extends StatefulWidget {
  const ResidentHome({super.key, required this.profile});
  final Profile profile;

  @override
  State<ResidentHome> createState() => _ResidentHomeState();
}

class _ResidentHomeState extends State<ResidentHome> {
  List<Map<String, dynamic>>? _homes;
  String? _unitId;
  Map<String, dynamic>? _act;
  List<Map<String, dynamic>> _notices = const [];
  int _tab = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Map<String, dynamic>? get _home {
    for (final h in _homes ?? const <Map<String, dynamic>>[]) {
      if (h['unit_id'] == _unitId) return h;
    }
    return null;
  }

  Future<void> _load() async {
    try {
      final homes = asList(await supabase.rpc('my_homes'));
      final unit = homes.any((h) => h['unit_id'] == _unitId) ? _unitId : (homes.isEmpty ? null : homes.first['unit_id'] as String);
      final act = unit == null ? null : asMap(await supabase.rpc('my_unit_activity', params: {'p_unit': unit}));
      final notices = asList(await supabase.rpc('my_notices'));
      if (!mounted) return;
      setState(() {
        _homes = homes;
        _unitId = unit;
        _act = act;
        _notices = notices;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = condoError(e));
    }
  }

  int get _unread => _notices.where((n) => n['read'] != true).length;

  @override
  Widget build(BuildContext context) {
    final homes = _homes;
    final home = _home;
    Widget body;
    if (_error != null) {
      body = _page([Text(_error!, style: const TextStyle(color: AppColors.danger))]);
    } else if (homes == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (home == null) {
      body = _page([
        const Text('Su cuenta no está ligada a ninguna casa activa.', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        const Text('Hable con la administración del condominio.'),
      ]);
    } else {
      body = switch (_tab) {
        0 => _homeTab(home),
        1 => _noticesTab(),
        _ => _houseTab(home),
      };
    }
    return Scaffold(
      extendBody: true, // la barra de abajo flota sobre el contenido
      appBar: AppBar(
        title: Text(home == null ? 'Mi condominio' : '${home['unit']} · ${home['condo'] ?? home['site']}'),
        actions: [
          if ((homes?.length ?? 0) > 1)
            PopupMenuButton<String>(
              icon: const Icon(Icons.home_work_rounded),
              onSelected: (v) {
                setState(() => _unitId = v);
                _load();
              },
              itemBuilder: (_) => [
                for (final h in homes!) PopupMenuItem(value: h['unit_id'] as String, child: Text('${h['unit']} · ${h['condo'] ?? h['site']}')),
              ],
            ),
          IconButton(tooltip: 'Cerrar sesión', onPressed: () => supabase.auth.signOut(), icon: const Icon(Icons.logout_rounded)),
        ],
      ),
      body: RefreshIndicator(onRefresh: _load, child: body),
      floatingActionButton: home != null && _tab == 0
          ? FloatingActionButton.extended(
              onPressed: () => _passForm(home),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Anunciar visita'),
            )
          : null,
      bottomNavigationBar: AppNavBar(
        selected: _tab,
        onSelect: (i) => setState(() => _tab = i),
        items: [
          const AppNavItem(id: 0, icon: LineIcons.door, label: 'Visitas'),
          AppNavItem(id: 1, icon: LineIcons.bell, label: 'Avisos', badge: _unread),
          const AppNavItem(id: 2, icon: LineIcons.home, label: 'Mi casa'),
        ],
      ),
    );
  }

  Widget _page(List<Widget> children) => LayoutBuilder(builder: (context, box) {
        final side = ((box.maxWidth - 640) / 2).clamp(14.0, double.infinity);
        return ListView(padding: EdgeInsets.fromLTRB(side, 14, side, 150), children: children);
      });

  // ───────────────────────── Visitas ─────────────────────────

  Widget _homeTab(Map<String, dynamic> home) {
    final act = _act ?? const {};
    final inside = asList(act['inside']);
    final passes = asList(act['passes']);
    final history = asList(act['history']);
    return _page([
      const Text('Dentro de su casa ahora', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      if (inside.isEmpty) const Text('Nadie registrado.', style: TextStyle(color: AppColors.muted)),
      for (final e in inside) _insideTile(e),
      const SizedBox(height: 18),
      const Text('Pases vigentes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
      const Text('El guarda los ve en la garita. Igual revisa el documento al entrar.', style: TextStyle(color: AppColors.muted, fontSize: 13)),
      const SizedBox(height: 6),
      if (passes.isEmpty) const Text('Ninguno. Toque "Anunciar visita".', style: TextStyle(color: AppColors.muted)),
      for (final p in passes)
        Card(
          child: ListTile(
            title: Text('${p['person_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            subtitle: Text([
              passKindLabels[p['kind']] ?? '',
              if (p['valid_from'] == p['valid_to']) fmtDay(p['valid_from']) else '${fmtDay(p['valid_from'])} al ${fmtDay(p['valid_to'])}',
              if (p['kind'] == 'frequent' || p['kind'] == 'worker')
                [for (final d in (p['days'] as List? ?? const [])) weekDays[(d as int) - 1]].join(' '),
              if (p['time_from'] != null) '${fmtTimeText(hhmmOf(p['time_from']))}–${fmtTimeText(hhmmOf(p['time_to']))}',
              if (p['exit_by'] != null) 'sale ${fmtTimeText(hhmmOf(p['exit_by']))}',
              if (p['plate'] != null) '${p['plate']}',
            ].where((x) => x.isNotEmpty).join(' · ')),
            trailing: IconButton(
              tooltip: 'Cancelar pase',
              icon: const Icon(Icons.close_rounded),
              onPressed: () async {
                if (await condoRun(context, () async => supabase.rpc('cancel_visit_pass', params: {'p_id': p['id']}), done: 'Pase cancelado.')) {
                  await _load();
                }
              },
            ),
          ),
        ),
      if (history.isNotEmpty) ...[
        const SizedBox(height: 18),
        const Text('Últimos 30 días', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        for (final h in history.take(20))
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${h['person_name'] ?? 'Visita'}'),
            subtitle: Text('Entró ${fmtLocal(h['entered_at'])}${h['exited_at'] != null ? ' · salió ${fmtLocal(h['exited_at'])}' : ' · dentro'}'),
          ),
      ],
    ]);
  }

  Widget _insideTile(Map<String, dynamic> e) {
    final due = DateTime.tryParse('${e['exit_due_at']}')?.toLocal();
    final late = due != null && due.isBefore(DateTime.now());
    return Card(
      color: late ? const Color(0xFFFFF3E0) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${e['person_name'] ?? 'Visita'}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          Text([
            'Entró ${fmtLocal(e['entered_at'])}',
            if (due != null) (late ? 'DEBÍA SALIR ${fmtLocal(e['exit_due_at'])}' : 'sale ${fmtLocal(e['exit_due_at'])}'),
            if (e['stay_overnight'] == true) 'se queda la noche',
          ].join(' · '), style: TextStyle(color: late ? kWarn : AppColors.muted, fontWeight: late ? FontWeight.w700 : null)),
          if (due != null || e['visit_type'] == 'worker' || e['visit_type'] == 'works')
            Wrap(spacing: 8, children: [
              TextButton(onPressed: () => _stays(e), child: const Text('Se queda más tiempo')),
              TextButton(
                onPressed: () async {
                  await condoRun(context, () async => supabase.rpc('entry_resident_reply', params: {'p_entry': e['id'], 'p_reply': 'left'}),
                      done: 'Avisamos al guarda para que marque la salida.');
                },
                child: const Text('Ya salió'),
              ),
            ]),
        ]),
      ),
    );
  }

  Future<void> _stays(Map<String, dynamic> e) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('¿Hasta cuándo se queda ${e['person_name'] ?? ''}?'),
        children: [
          for (final h in const [1, 2, 4])
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, '$h'), child: Text('$h hora${h == 1 ? '' : 's'} más')),
          SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'night'), child: const Text('Se queda a dormir (lo autorizo yo)')),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final night = choice == 'night';
    final until = night ? null : DateTime.now().add(Duration(hours: int.parse(choice))).toUtc().toIso8601String();
    if (await condoRun(context, () async {
      await supabase.rpc('entry_resident_reply', params: {'p_entry': e['id'], 'p_reply': 'stays', 'p_until': until, 'p_overnight': night});
    }, done: 'Listo. Queda anotado en la bitácora.')) {
      await _load();
    }
  }

  Future<void> _passForm(Map<String, dynamic> home) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PassForm(unitId: home['unit_id'] as String, unit: '${home['unit']}'),
    );
    if (saved == true) await _load();
  }

  // ───────────────────────── Avisos ─────────────────────────

  Widget _noticesTab() {
    return _page([
      if (_notices.isEmpty) const Text('La administración no ha enviado avisos.', style: TextStyle(color: AppColors.muted)),
      for (final n in _notices)
        Card(
          child: ListTile(
            leading: Icon(
              switch (n['kind']) {
                'urgent' => Icons.warning_rounded,
                'outage' => Icons.water_drop_rounded,
                'meeting' => Icons.event_rounded,
                _ => Icons.campaign_rounded,
              },
              color: n['kind'] == 'urgent' ? AppColors.danger : AppColors.navy,
            ),
            title: Text('${n['title']}', style: TextStyle(fontWeight: n['read'] == true ? FontWeight.w500 : FontWeight.w800)),
            subtitle: Text([
              if ((n['body'] as String?)?.isNotEmpty ?? false) '${n['body']}',
              fmtLocal(n['created_at']),
            ].join('\n')),
            isThreeLine: (n['body'] as String?)?.isNotEmpty ?? false,
            trailing: n['read'] == true ? null : const Pill('Nuevo', AppColors.navy),
            onTap: () async {
              if (n['read'] == true) return;
              try {
                await supabase.rpc('mark_notice_read', params: {'p_id': n['id']});
                if (mounted) setState(() => n['read'] = true);
              } catch (_) {}
            },
          ),
        ),
    ]);
  }

  // ───────────────────────── Mi casa ─────────────────────────

  Widget _houseTab(Map<String, dynamic> home) {
    final holder = home['is_holder'] == true;
    final household = asList(home['household']);
    final permits = asList(_act?['permits']);
    return _page([
      Text('${home['unit']}${home['area'] != null ? ' · ${dedupeFirstWord('${home['area']}')}' : ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      Text('${home['condo'] ?? home['site']} · ${holder ? 'Titular' : (relationLabels[home['relation']] ?? '')}',
          style: const TextStyle(color: AppColors.muted)),
      const SizedBox(height: 16),
      if (holder) ...[
        Row(children: [
          const Expanded(child: Text('Quiénes viven aquí', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          Text('${household.length} de ${home['max_accounts']} cuentas', style: const TextStyle(color: AppColors.muted)),
        ]),
        for (final m in household)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(m['is_holder'] == true ? Icons.star_rounded : Icons.person_rounded, color: AppColors.navy),
            title: Text('${m['full_name']}'),
            subtitle: Text(m['activated'] == true
                ? 'Usa la app'
                : (m['invite_expires'] != null ? 'Invitado, aún no entra' : 'Sin invitar')),
            trailing: m['is_holder'] == true
                ? null
                : PopupMenuButton<String>(
                    onSelected: (v) async {
                      if (v == 'invite') await sendInvite(context, m['id'] as String, unit: '${home['unit']}');
                      if (v == 'remove' && await condoRun(context, () async => supabase.rpc('deactivate_unit_member', params: {'p_member': m['id']}),
                          done: 'Dado de baja.')) {
                        await _load();
                      }
                    },
                    itemBuilder: (_) => [
                      if (m['activated'] != true) const PopupMenuItem(value: 'invite', child: Text('Mandar invitación')),
                      const PopupMenuItem(value: 'remove', child: Text('Quitar de la casa')),
                    ],
                  ),
          ),
        if (household.length < ((home['max_accounts'] as num?)?.toInt() ?? 6))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => _addFamily(home),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Agregar a alguien de mi casa'),
            ),
          ),
        const SizedBox(height: 16),
        Row(children: [
          const Expanded(child: Text('Permisos de obra', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
          TextButton.icon(
            onPressed: () async {
              final ok = await showModalBottomSheet<bool>(
                context: context,
                isScrollControlled: true,
                builder: (_) => _WorksForm(unitId: home['unit_id'] as String),
              );
              if (ok == true) await _load();
            },
            icon: const Icon(Icons.construction_rounded),
            label: const Text('Pedir permiso'),
          ),
        ]),
        const Text('Albañiles y contratistas solo entran con un permiso que aprueba la administración.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
      ] else
        const Text('El titular de su casa agrega a la familia y pide permisos de obra.', style: TextStyle(color: AppColors.muted)),
      for (final w in permits)
        Card(
          child: Column(children: [
          ListTile(
            title: Text('${w['description']}'),
            subtitle: Text('${fmtDay(w['starts_on'])} al ${fmtDay(w['ends_on'])} · ${fmtTimeText(hhmmOf(w['time_from']))}–${fmtTimeText(hhmmOf(w['time_to']))}\n'
                '${[for (final x in asList(w['workers'])) x['person_name']].join(', ')}'
                '${w['status'] == 'rejected' ? '\nMotivo: ${(w['review_note'] as String?)?.isNotEmpty == true ? w['review_note'] : 'la administración no dio motivo'}' : ''}'),
            isThreeLine: true,
            trailing: Pill(
                switch (w['status']) { 'approved' => 'Aprobado', 'rejected' => 'Rechazado', _ => 'Por aprobar' },
                switch (w['status']) { 'approved' => kOk, 'rejected' => AppColors.danger, _ => kWarn }),
          ),
          if (w['status'] == 'pending')
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Cancelar el permiso'),
                      content: Text('¿Cancelar "${w['description']}"? Los trabajadores no podrán entrar con él.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
                        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, cancelar')),
                      ],
                    ),
                  );
                  if (ok != true || !mounted) return;
                  try {
                    await supabase.rpc('cancel_works_permit', params: {'p_id': w['id']});
                    await _load();
                  } catch (e) {
                    if (mounted) toast(context, condoError(e));
                  }
                },
                icon: const Icon(Icons.close_rounded),
                label: const Text('Cancelar permiso'),
              ),
            ),
          ]),
        ),
    ]);
  }

  Future<void> _addFamily(Map<String, dynamic> home) async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Agregar a alguien de su casa'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre completo')),
          TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: 'Teléfono (+${PhoneRules.current.dial}) WhatsApp')),
          const SizedBox(height: 8),
          const Text('Para trabajadores (limpieza, jardín) use "Anunciar visita → Trabajador": no necesitan la app.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Agregar')),
        ],
      ),
    );
    final n = name.text, p = phone.text;
    name.dispose();
    phone.dispose();
    if (ok != true || !mounted) return;
    try {
      final id = await supabase.rpc('save_unit_member', params: {
        'p_id': null,
        'p_unit': home['unit_id'],
        'p_data': {'full_name': n, 'phone': PhoneRules.current.store(p), 'relation': 'family'},
      });
      if (!mounted) return;
      await sendInvite(context, id as String, unit: '${home['unit']}');
      await _load();
    } catch (e) {
      if (mounted) toast(context, condoError(e));
    }
  }
}

// ───────────────────────── Formulario de pase ─────────────────────────

class _PassForm extends StatefulWidget {
  const _PassForm({required this.unitId, required this.unit});
  final String unitId;
  final String unit;

  @override
  State<_PassForm> createState() => _PassFormState();
}

class _PassFormState extends State<_PassForm> {
  String _kind = 'visit';
  final _name = TextEditingController();
  final _plate = TextEditingController();
  final _last4 = TextEditingController();
  DateTime _from = DateTime.now();
  DateTime _to = DateTime.now().add(const Duration(days: 30));
  Set<int> _days = {1, 2, 3, 4, 5};
  String? _tf;
  String? _tt;
  bool _busy = false;
  String? _error;

  bool get _multiDay => _kind == 'frequent' || _kind == 'worker';

  @override
  void dispose() {
    for (final c in [_name, _plate, _last4]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().length < 2) {
      setState(() => _error = _kind == 'delivery' ? 'Escriba de dónde viene (ej. Pedidos Ya).' : 'Escriba el nombre.');
      return;
    }
    if (_kind == 'worker' && (_tf == null || _tt == null)) {
      setState(() => _error = 'Indique a qué hora entra y a qué hora debe salir.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await supabase.rpc('save_visit_pass', params: {
        'p_id': null,
        'p_unit': widget.unitId,
        'p_data': {
          'kind': _kind,
          'person_name': _name.text,
          'plate': _plate.text,
          'doc_last4': _last4.text,
          'valid_from': isoDay(_from),
          'valid_to': _multiDay ? isoDay(_to) : isoDay(_from),
          if (_multiDay) 'days': _days.toList()..sort(),
          'time_from': _tf,
          'time_to': _tt,
          if (_kind == 'worker') 'exit_by': _tt,
        },
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = condoError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Anunciar a ${widget.unit}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final k in const ['visit', 'frequent', 'delivery', 'worker'])
                ChoiceChip(label: Text(passKindLabels[k]!), selected: _kind == k, onSelected: (_) => setState(() => _kind = k)),
            ]),
            if (_kind == 'worker')
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text('Si no sale a su hora, le preguntamos a usted y avisamos al guarda.',
                    style: TextStyle(color: AppColors.muted, fontSize: 13)),
              ),
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(labelText: _kind == 'delivery' ? 'De dónde viene (Pedidos Ya, farmacia…)' : 'Nombre completo'),
            ),
            if (_kind != 'delivery')
              TextField(controller: _plate, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Placa (si viene en carro o moto)')),
            if (_kind == 'worker')
              TextField(controller: _last4, keyboardType: TextInputType.number, maxLength: 4, decoration: const InputDecoration(labelText: 'Últimos 4 del DPI (opcional)')),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              DayButton(label: _multiDay ? 'Desde' : 'Día', value: _from, onChanged: (d) => setState(() => _from = d)),
              if (_multiDay) DayButton(label: 'Hasta', value: _to, onChanged: (d) => setState(() => _to = d)),
            ]),
            if (_multiDay) ...[
              const SizedBox(height: 6),
              DaysPicker(days: _days, onChanged: (d) => setState(() => _days = d)),
            ],
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              TimeButton(label: 'Entra', value: _tf, onChanged: (v) => setState(() => _tf = v)),
              TimeButton(label: _kind == 'worker' ? 'Debe salir' : 'Hasta', value: _tt, onChanged: (v) => setState(() => _tt = v)),
            ]),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: AppColors.danger))),
            const SizedBox(height: 12),
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Guardando…' : 'Guardar pase')),
          ]),
        ),
      ),
    );
  }
}

// ───────────────────────── Permiso de obra ─────────────────────────

class _WorksForm extends StatefulWidget {
  const _WorksForm({required this.unitId});
  final String unitId;

  @override
  State<_WorksForm> createState() => _WorksFormState();
}

class _WorksFormState extends State<_WorksForm> {
  final _desc = TextEditingController();
  DateTime _from = DateTime.now().add(const Duration(days: 1));
  DateTime _to = DateTime.now().add(const Duration(days: 8));
  String _tf = '07:00';
  String _tt = '17:00';
  Set<int> _days = {1, 2, 3, 4, 5, 6};
  final List<(TextEditingController, TextEditingController)> _workers = [(TextEditingController(), TextEditingController())];
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _desc.dispose();
    for (final w in _workers) {
      w.$1.dispose();
      w.$2.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final workers = [
      for (final w in _workers)
        if (w.$1.text.trim().isNotEmpty) {'person_name': w.$1.text.trim(), 'doc_last4': w.$2.text.trim()},
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await supabase.rpc('request_works_permit', params: {
        'p_unit': widget.unitId,
        'p_data': {
          'description': _desc.text,
          'starts_on': isoDay(_from),
          'ends_on': isoDay(_to),
          'time_from': _tf,
          'time_to': _tt,
          'days': _days.toList()..sort(),
          'workers': workers,
        },
      });
      if (!mounted) return;
      toast(context, 'Permiso enviado. La administración lo revisa.');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = condoError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Permiso de obra', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const Text('Los trabajadores solo entran en estos días y horas. Si alguno no sale, se avisa al guarda.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            TextField(controller: _desc, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Trabajo (ej. remodelación de cocina)')),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              DayButton(label: 'Desde', value: _from, onChanged: (d) => setState(() => _from = d), lastDays: 180),
              DayButton(label: 'Hasta', value: _to, onChanged: (d) => setState(() => _to = d), lastDays: 360),
            ]),
            const SizedBox(height: 6),
            DaysPicker(days: _days, onChanged: (d) => setState(() => _days = d)),
            Wrap(spacing: 8, runSpacing: 8, children: [
              TimeButton(label: 'Entran', value: _tf, onChanged: (v) => setState(() => _tf = v)),
              TimeButton(label: 'Salen', value: _tt, onChanged: (v) => setState(() => _tt = v)),
            ]),
            const SizedBox(height: 10),
            const Text('Trabajadores', style: TextStyle(fontWeight: FontWeight.w800)),
            for (final w in _workers)
              Row(children: [
                Expanded(flex: 3, child: TextField(controller: w.$1, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre'))),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(controller: w.$2, keyboardType: TextInputType.number, maxLength: 4, decoration: const InputDecoration(labelText: 'Últ. 4 DPI', counterText: '')),
                ),
              ]),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _workers.length >= 40 ? null : () => setState(() => _workers.add((TextEditingController(), TextEditingController()))),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Otro trabajador'),
              ),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger)),
            const SizedBox(height: 8),
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Enviando…' : 'Enviar a la administración')),
          ]),
        ),
      ),
    );
  }
}
