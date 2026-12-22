// Administración del condominio: estructura (fases/torres), casas, condóminos con invitación,
// permisos de obra y avisos. La usan la cuenta del cliente (administración del condominio),
// el administrador de la empresa de seguridad y el súper admin.
import '../../widgets/phone.dart';
import 'package:flutter/material.dart';

import '../../modules.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart';
import '../admin/admin_ui.dart' show Panel, Pill, kWarn, toast;
import '../sites/photo_request.dart' show openMyPhotoRequests;
import 'client_novelties.dart';
import 'client_patrol.dart';
import 'client_visits.dart';
import 'condo_data.dart';
import '../../util/clock.dart';

/// [showVisits]: solo la cuenta del cliente ve el historial de visitas de su sitio (el administrador de la empresa ya lo tiene en su panel).
Future<void> openResidents(BuildContext context,
    {required String siteId, required String siteName, bool showVisits = false, bool showPhotos = false}) async {
  if (!AppModules.on('condominos')) {
    toast(context, 'Su empresa no tiene activo el módulo de condominios.');
    return;
  }
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ResidentsPage(siteId: siteId, siteName: siteName, showVisits: showVisits, showPhotos: showPhotos)));
}

class ResidentsPage extends StatelessWidget {
  const ResidentsPage(
      {super.key, required this.siteId, required this.siteName, this.showVisits = false, this.showPhotos = false});
  final String siteId;
  final String siteName;
  final bool showVisits;
  final bool showPhotos; // cuenta del cliente: pedir foto al guarda y ver las que pidió

  @override
  Widget build(BuildContext context) {
    // "Visitas" solo si la empresa tiene el módulo de control de visitas.
    final visits = showVisits && AppModules.on('ingresos');
    // "Novedades": solo la cuenta del cliente, y solo lo que supervisor/administrador marcaron visible.
    final news = showVisits;
    // "Rondas": solo la cuenta del cliente; resumen o detalle según lo que eligió el administrador del sitio.
    final rounds = showVisits && AppModules.on('rondas');
    return DefaultTabController(
      length: 3 + (visits ? 1 : 0) + (news ? 1 : 0) + (rounds ? 1 : 0),
      child: Scaffold(
        appBar: AppBar(
          title: Text(siteName),
          actions: [
            if (showPhotos && AppModules.on('fotos'))
              IconButton(
                tooltip: 'Fotos del guarda',
                onPressed: () => openMyPhotoRequests(context, siteId: siteId, siteName: siteName),
                icon: const Icon(Icons.add_a_photo_outlined),
              ),
          ],
          bottom: TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: AppColors.navy,
            unselectedLabelColor: AppColors.muted,
            indicatorColor: AppColors.navy,
            tabs: [
              const Tab(text: 'Casas'),
              const Tab(text: 'Obras'),
              const Tab(text: 'Avisos'),
              if (visits) const Tab(text: 'Visitas'),
              if (news) const Tab(text: 'Novedades'),
              if (rounds) const Tab(text: 'Rondas'),
            ],
          ),
        ),
        body: TabBarView(children: [
          _HousesTab(siteId: siteId),
          _WorksTab(siteId: siteId),
          _NoticesTab(siteId: siteId),
          if (visits) ClientVisitsTab(siteId: siteId),
          if (news) ClientNoveltiesTab(siteId: siteId),
          if (rounds) ClientPatrolTab(siteId: siteId),
        ]),
      ),
    );
  }
}

Widget _centered(List<Widget> children, {required Future<void> Function() onRefresh, required LoadState load}) {
  final list = LayoutBuilder(builder: (context, box) {
    final side = ((box.maxWidth - 760) / 2).clamp(12.0, double.infinity);
    return ListView(padding: EdgeInsets.fromLTRB(side, 12, side, 32), children: children);
  });
  return LoadGate(load: load, onRetry: onRefresh, builder: (_) => RefreshIndicator(onRefresh: onRefresh, child: list));
}

// ───────────────────────── Casas ─────────────────────────

class _HousesTab extends StatefulWidget {
  const _HousesTab({required this.siteId});
  final String siteId;

  @override
  State<_HousesTab> createState() => _HousesTabState();
}

class _HousesTabState extends State<_HousesTab> {
  Map<String, dynamic>? _d;
  final LoadState _state = LoadState();
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = asMap(await supabase.rpc('residents_overview', params: {'p_site': widget.siteId}));
      if (mounted) {
        setState(() {
          _d = r;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  List<Map<String, dynamic>> get _areas => asList(_d?['areas']);
  List<Map<String, dynamic>> get _units => asList(_d?['units']);

  String _areaPath(String? id) {
    final parts = <String>[];
    var cur = id;
    var guard = 0;
    while (cur != null && guard++ < 4) {
      final a = _areas.firstWhere((x) => x['id'] == cur, orElse: () => const {});
      if (a.isEmpty) break;
      parts.insert(0, '${a['kind']} ${a['name']}');
      cur = a['parent_id'] as String?;
    }
    return parts.join(' › ');
  }

  /// Niveles en orden de árbol (padre, hijos…).
  List<Map<String, dynamic>> get _tree {
    final out = <Map<String, dynamic>>[];
    void walk(String? parent, int depth) {
      for (final a in _areas.where((x) => x['parent_id'] == parent)) {
        out.add({...a, '_depth': depth});
        walk(a['id'] as String, depth + 1);
      }
    }

    walk(null, 0);
    return out;
  }

  Future<void> _editArea({Map<String, dynamic>? area}) async {
    final kinds = ['Fase', 'Torre', 'Etapa', 'Bloque', 'Manzana', 'Sector', 'Piso', 'Nivel'];
    var kind = (area?['kind'] as String?) ?? 'Fase';
    final name = TextEditingController(text: (area?['name'] as String?) ?? '');
    String? parent = area?['parent_id'] as String?;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(area == null ? 'Agregar nivel' : 'Editar nivel'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Ejemplos: Fase A, Torre 2, Piso 3. Hasta 3 niveles (Fase → Torre → Piso).',
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: kinds.contains(kind) ? kind : 'Fase',
                decoration: const InputDecoration(labelText: 'Tipo'),
                items: [for (final k in kinds) DropdownMenuItem(value: k, child: Text(k))],
                onChanged: (v) => set(() => kind = v ?? 'Fase'),
              ),
              TextField(
                controller: name,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(labelText: 'Nombre', hintText: 'A, 2, Norte…'),
              ),
              DropdownButtonFormField<String?>(
                // ignore: deprecated_member_use
                value: parent,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Dentro de'),
                items: [
                  const DropdownMenuItem<String?>(value: null, child: Text('Nada (nivel principal)')),
                  for (final a in _tree)
                    if (a['id'] != area?['id'])
                      DropdownMenuItem<String?>(value: a['id'] as String, child: Text(_areaPath(a['id'] as String))),
                ],
                onChanged: (v) => set(() => parent = v),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    final saved = await condoRun(context, () async {
      await supabase.rpc('save_site_area', params: {
        'p_id': area?['id'],
        'p_site': widget.siteId,
        'p_parent': parent,
        'p_kind': kind,
        'p_name': name.text,
        'p_sort': _areas.length,
      });
    }, done: 'Nivel guardado.');
    name.dispose();
    if (saved) await _load();
  }

  Future<void> _removeArea(Map<String, dynamic> a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Quitar ${a['kind']} ${a['name']}'),
        content: const Text('Sus casas no se borran: quedan "sin nivel" y puede moverlas después.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Quitar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (await condoRun(context, () async => supabase.rpc('remove_site_area', params: {'p_id': a['id']}), done: 'Nivel quitado.')) {
      await _load();
    }
  }

  /// Casas de un nivel: generador por bloques + lista editable (una por línea).
  Future<void> _editUnits(Map<String, dynamic> a) async {
    final current = _units.where((u) => u['area_id'] == a['id']).map((u) => u['label'] as String).toList();
    final list = TextEditingController(text: current.join('\n'));
    final prefix = TextEditingController(text: '${a['name']}-');
    final from = TextEditingController(text: '1');
    final to = TextEditingController(text: '20');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.all(16),
        title: Text('Casas de ${a['kind']} ${a['name']}'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Generar en bloque', style: TextStyle(fontWeight: FontWeight.w700)),
              Row(children: [
                Expanded(child: TextField(controller: prefix, decoration: const InputDecoration(labelText: 'Prefijo'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: from, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Desde'))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: to, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Hasta'))),
              ]),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    final f = int.tryParse(from.text) ?? 1;
                    final t = int.tryParse(to.text) ?? f;
                    if (t < f || t - f > 999) return;
                    final have = list.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
                    for (var i = f; i <= t; i++) {
                      final l = '${prefix.text.trim()}$i';
                      if (!have.contains(l)) have.add(l);
                    }
                    list.text = have.join('\n');
                  },
                  icon: const Icon(Icons.playlist_add_rounded),
                  label: const Text('Agregar a la lista'),
                ),
              ),
              TextField(
                controller: list,
                minLines: 6,
                maxLines: 14,
                textCapitalization: TextCapitalization.characters,
                decoration: const InputDecoration(
                  labelText: 'Casas (una por línea)',
                  helperText: 'La etiqueta es única en todo el condominio: use la letra de la fase (A-12).',
                ),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar casas')),
        ],
      ),
    );
    final labels = list.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    for (final c in [list, prefix, from, to]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    if (await condoRun(context, () async => supabase.rpc('save_area_units', params: {'p_area': a['id'], 'p_labels': labels}),
        done: (labels.length == 1 ? '1 casa guardada.' : '${labels.length} casas guardadas.'))) {
      await _load();
    }
  }

  /// Carga masiva de titulares: "A-12, Ana Pérez, 55551234, propietario" (una por línea).
  Future<void> _bulk() async {
    final t = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cargar lista de dueños'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Una casa por línea: casa, nombre, teléfono, propietario o inquilino. '
                'Puede pegar desde Excel (columnas separadas por tabulador o coma).',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 8),
            TextField(
              controller: t,
              minLines: 6,
              maxLines: 14,
              decoration: const InputDecoration(hintText: 'A-12, Ana Pérez, 55551234, propietario'),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Cargar')),
        ],
      ),
    );
    final lines = t.text.split('\n').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    t.dispose();
    if (ok != true || !mounted) return;
    var done = 0;
    final errors = <String>[];
    for (final line in lines) {
      final cols = line.split(RegExp(r'\t|,|;')).map((x) => x.trim()).toList();
      if (cols.length < 2) {
        errors.add('$line: faltan datos');
        continue;
      }
      final unit = _units.firstWhere((u) => (u['label'] as String).toLowerCase() == cols[0].toLowerCase(), orElse: () => const {});
      if (unit.isEmpty) {
        errors.add('${cols[0]}: no existe esa casa');
        continue;
      }
      final rel = cols.length > 3 && cols[3].toLowerCase().startsWith('inq') ? 'tenant' : 'owner';
      try {
        await supabase.rpc('save_unit_member', params: {
          'p_id': null,
          'p_unit': unit['id'],
          'p_data': {'full_name': cols[1], 'phone': cols.length > 2 ? PhoneRules.current.store(cols[2]) : null, 'relation': rel, 'is_holder': true},
        });
        done++;
      } catch (e) {
        errors.add('${cols[0]}: ${condoError(e)}');
      }
    }
    await _load();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$done titulares cargados'),
        content: Text(errors.isEmpty
            ? 'Ahora mande la invitación a cada uno desde su casa.'
            : 'No se cargaron:\n${errors.take(20).join('\n')}'),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido'))],
      ),
    );
  }

  Future<void> _openUnit(Map<String, dynamic> u) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _UnitSheet(siteId: widget.siteId, unit: u, path: _areaPath(u['area_id'] as String?)),
    );
    await _load();
  }

  Widget _unitTile(Map<String, dynamic> u) {
    final members = asList(u['members']);
    final holder = members.firstWhere((m) => m['is_holder'] == true, orElse: () => const {});
    final active = members.where((m) => m['profile_id'] != null).length;
    final invited = members.where((m) => m['profile_id'] == null && m['invite_expires'] != null).length;
    final (String status, Color color) = holder.isEmpty
        ? ('Sin titular', kWarn)
        : active > 0
            ? ('$active con app', kOk)
            : invited > 0
                ? ('Invitado', AppColors.navy)
                : ('Sin invitar', kWarn);
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      title: Text('${u['label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(holder.isEmpty ? (occupancyLabels[u['occupancy']] ?? '') : '${holder['full_name']}'),
      trailing: Pill(status, color),
      onTap: () => _openUnit(u),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    if (d == null) return FirstLoad(load: _state, onRetry: _load);
    final site = asMap(d['site']);
    final q = _q.text.trim().toLowerCase();
    bool match(Map<String, dynamic> u) =>
        q.isEmpty ||
        (u['label'] as String).toLowerCase().contains(q) ||
        asList(u['members']).any((m) => '${m['full_name']}'.toLowerCase().contains(q));
    final noArea = _units.where((u) => u['area_id'] == null && match(u)).toList();
    final total = _units.length;
    final withApp = _units.where((u) => asList(u['members']).any((m) => m['profile_id'] != null)).length;
    return _centered(onRefresh: _load, load: _state, [
      if (site['client_id'] == null)
        const Panel(
          child: Text(
            'Este sitio no tiene cliente asignado: no se pueden mandar invitaciones. '
            'Asígnelo en Clientes → ficha del cliente → Sitios del cliente.',
            style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
          ),
        ),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text('${casasText(total)} · $withApp con la app', style: const TextStyle(color: AppColors.muted)),
      ),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(onPressed: () => _editArea(), icon: const Icon(Icons.add_rounded), label: const Text('Agregar fase o torre')),
        OutlinedButton.icon(onPressed: _units.isEmpty ? null : _bulk, icon: const Icon(Icons.upload_rounded), label: const Text('Cargar lista de dueños')),
      ]),
      const SizedBox(height: 10),
      if (total > 12)
        TextField(
          controller: _q,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Buscar casa o persona'),
          onChanged: (_) => setState(() {}),
        ),
      if (_areas.isEmpty && total == 0)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Text('Empiece por la estructura: agregue la primera fase o torre y luego sus casas.',
              style: TextStyle(color: AppColors.muted)),
        ),
      for (final a in _tree) ...[
        const SizedBox(height: 10),
        Panel(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              SizedBox(width: 16.0 * (a['_depth'] as int)),
              Expanded(
                child: Text(areaTitle(a['kind'], a['name']), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
              Text(casasText(_units.where((u) => u['area_id'] == a['id']).length), style: const TextStyle(color: AppColors.muted)),
              PopupMenuButton<String>(
                onSelected: (v) {
                  if (v == 'units') _editUnits(a);
                  if (v == 'edit') _editArea(area: a);
                  if (v == 'remove') _removeArea(a);
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'units', child: Text('Casas de este nivel')),
                  PopupMenuItem(value: 'edit', child: Text('Renombrar o mover')),
                  PopupMenuItem(value: 'remove', child: Text('Quitar nivel')),
                ],
              ),
            ]),
            for (final u in _units.where((u) => u['area_id'] == a['id'] && match(u))) _unitTile(u),
            if (!_units.any((u) => u['area_id'] == a['id']))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(onPressed: () => _editUnits(a), icon: const Icon(Icons.add_home_rounded), label: const Text('Agregar casas')),
              ),
          ]),
        ),
      ],
      if (noArea.isNotEmpty) ...[
        const SizedBox(height: 10),
        Panel(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Sin nivel', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            for (final u in noArea) _unitTile(u),
          ]),
        ),
      ],
    ]);
  }
}

class _UnitSheet extends StatefulWidget {
  const _UnitSheet({required this.siteId, required this.unit, required this.path});
  final String siteId;
  final Map<String, dynamic> unit;
  final String path;

  @override
  State<_UnitSheet> createState() => _UnitSheetState();
}

class _UnitSheetState extends State<_UnitSheet> {
  final LoadState _state = LoadState()..ok(); // la casa llega ya cargada desde la lista
  late Map<String, dynamic> _u = widget.unit;
  late String _occ = (_u['occupancy'] as String?) ?? 'unknown';
  late int _max = (_u['max_accounts'] as num?)?.toInt() ?? 6;

  Future<void> _refresh() async {
    try {
      final all = await supabase.rpc('residents_overview', params: {'p_site': widget.siteId});
      final u = asList(asMap(all)['units']).firstWhere((x) => x['id'] == _u['id'], orElse: () => _u);
      if (mounted) {
        setState(() {
          _u = u;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _member({Map<String, dynamic>? m}) async {
    final name = TextEditingController(text: (m?['full_name'] as String?) ?? '');
    final phone = TextEditingController(text: PhoneRules.current.edit(m?['phone'] as String?));
    var rel = (m?['relation'] as String?) ?? (asList(_u['members']).isEmpty ? 'owner' : 'family');
    var holder = (m?['is_holder'] as bool?) ?? asList(_u['members']).every((x) => x['is_holder'] != true);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(m == null ? 'Agregar persona a ${_u['label']}' : 'Editar persona'),
          content: SizedBox(
            width: 420,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Nombre completo *')),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(labelText: 'Teléfono (+${PhoneRules.current.dial}) para mandar la invitación'),
              ),
              DropdownButtonFormField<String>(
                // ignore: deprecated_member_use
                value: rel,
                decoration: const InputDecoration(labelText: 'Es'),
                items: [for (final e in relationLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => set(() => rel = v ?? 'family'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Titular de la casa'),
                subtitle: const Text('Invita a su familia y pide permisos de obra. Uno por casa.'),
                value: holder,
                onChanged: (v) => set(() => holder = v),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok == true && mounted) {
      final saved = await condoRun(context, () async {
        await supabase.rpc('save_unit_member', params: {
          'p_id': m?['id'],
          'p_unit': _u['id'],
          'p_data': {'full_name': name.text, 'phone': PhoneRules.current.store(phone.text), 'relation': rel, 'is_holder': holder},
        });
      }, done: 'Guardado.');
      if (saved) await _refresh();
    }
    name.dispose();
    phone.dispose();
  }

  Future<void> _remove(Map<String, dynamic> m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Dar de baja a ${m['full_name']}'),
        content: const Text('Ya no podrá entrar a la app ni anunciar visitas. Su historial se conserva.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Dar de baja')),
        ],
      ),
    );
    if (ok == true && mounted) {
      if (await condoRun(context, () async => supabase.rpc('deactivate_unit_member', params: {'p_member': m['id']}), done: 'Dado de baja.')) {
        await _refresh();
      }
    }
  }

  Future<void> _moveOut() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Mudanza de ${_u['label']}'),
        content: const Text('Se dan de baja todas las personas de esta casa y queda vacía. Sus pases dejan de servir.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirmar mudanza')),
        ],
      ),
    );
    if (ok == true && mounted) {
      if (await condoRun(context, () async => supabase.rpc('unit_move_out', params: {'p_unit': _u['id']}), done: 'Casa vacía.')) {
        setState(() => _occ = 'empty');
        await _refresh();
      }
    }
  }

  Future<void> _saveSettings() async {
    await condoRun(context, () async {
      await supabase.rpc('set_unit_settings', params: {'p_unit': _u['id'], 'p_occupancy': _occ, 'p_max_accounts': _max});
    }, done: 'Guardado.');
  }

  @override
  Widget build(BuildContext context) {
    final members = asList(_u['members']);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${_u['label']}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            if (widget.path.isNotEmpty) Text(widget.path, style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 10),
            if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _refresh),
            if (members.isEmpty)
              const Text('Nadie todavía. Agregue al titular y mándele la invitación.', style: TextStyle(color: kWarn)),
            for (final m in members)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(m['is_holder'] == true ? Icons.star_rounded : Icons.person_rounded, color: AppColors.navy),
                title: Text('${m['full_name']}'),
                subtitle: Text([
                  relationLabels[m['relation']] ?? '',
                  if (m['is_holder'] == true) 'Titular',
                  if (((m['phone'] as String?) ?? '').isNotEmpty) PhoneRules.current.show(m['phone'] as String?),
                  if (m['profile_id'] != null)
                    'Usa la app'
                  else if (m['invite_expires'] != null)
                    'Invitado (vence ${fmtLocal(m['invite_expires'])})'
                  else
                    'Sin invitar',
                ].join(' · ')),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) {
                    if (v == 'invite') sendInvite(context, m['id'] as String, unit: '${_u['label']}').then((_) => _refresh());
                    if (v == 'edit') _member(m: m);
                    if (v == 'remove') _remove(m);
                  },
                  itemBuilder: (_) => [
                    if (m['profile_id'] == null)
                      PopupMenuItem(value: 'invite', child: Text(m['invite_expires'] == null ? 'Mandar invitación' : 'Mandar otra invitación')),
                    const PopupMenuItem(value: 'edit', child: Text('Editar')),
                    const PopupMenuItem(value: 'remove', child: Text('Dar de baja')),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(onPressed: () => _member(), icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Agregar persona')),
            ),
            const Divider(),
            DropdownButtonFormField<String>(
              // ignore: deprecated_member_use
              value: _occ,
              decoration: const InputDecoration(labelText: 'Ocupación'),
              items: [for (final e in occupancyLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => _occ = v ?? 'unknown'),
            ),
            Row(children: [
              const Expanded(child: Text('Cuentas máximas en esta casa')),
              IconButton(onPressed: _max > 1 ? () => setState(() => _max--) : null, icon: const Icon(Icons.remove_rounded)),
              Text('$_max', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              IconButton(onPressed: _max < 20 ? () => setState(() => _max++) : null, icon: const Icon(Icons.add_rounded)),
            ]),
            Row(children: [
              OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _saveSettings,
                  child: const Text('Guardar ocupación')),
              const Spacer(),
              if (members.isNotEmpty)
                TextButton(onPressed: _moveOut, child: const Text('Mudanza', style: TextStyle(color: AppColors.danger))),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ───────────────────────── Obras ─────────────────────────

class _WorksTab extends StatefulWidget {
  const _WorksTab({required this.siteId});
  final String siteId;

  @override
  State<_WorksTab> createState() => _WorksTabState();
}

class _WorksTabState extends State<_WorksTab> {
  final LoadState _state = LoadState();
  final LoadState _curfewState = LoadState();
  List<Map<String, dynamic>>? _rows;
  String? _curfew;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asList(await supabase.rpc('site_works_permits', params: {'p_site': widget.siteId}));
      final c = await loadPart(supabase.from('sites').select('workers_curfew').eq('id', widget.siteId).maybeSingle());
      if (mounted) {
        setState(() {
          _rows = r;
          if (c.ok) _curfew = hhmmOf(c.or(null)?['workers_curfew']);
          c.mark(_curfewState);
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _review(Map<String, dynamic> w, bool approve) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approve ? 'Aprobar obra de ${w['unit']}' : 'Rechazar obra de ${w['unit']}'),
        content: TextField(controller: note, decoration: InputDecoration(labelText: approve ? 'Nota (opcional)' : 'Motivo')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(approve ? 'Aprobar' : 'Rechazar')),
        ],
      ),
    );
    final n = note.text;
    note.dispose();
    if (ok != true || !mounted) return;
    if (await condoRun(context, () async {
      await supabase.rpc('review_works_permit', params: {'p_id': w['id'], 'p_approve': approve, 'p_note': n});
    }, done: approve ? 'Obra aprobada: los trabajadores aparecen al guarda en sus días.' : 'Obra rechazada.')) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null) return FirstLoad(load: _state, onRetry: _load);
    return _centered(onRefresh: _load, load: _state, [
      Panel(
        child: LoadGate.card(load: _curfewState, onRetry: _load, builder: (_) => EditLock(child: Row(children: [
          const Expanded(
            child: Text('Hora de cierre para trabajadores\nDespués de esta hora, todo trabajador que siga dentro es alerta roja.',
                style: TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 8),
          TimeButton(
            label: 'Cierre',
            value: _curfew,
            onChanged: (v) async {
              if (await condoRun(context, () async => supabase.rpc('set_workers_curfew', params: {'p_site': widget.siteId, 'p_time': v}),
                  done: 'Hora de cierre guardada.')) {
                setState(() => _curfew = v);
              }
            },
          ),
        ]))),
      ),
      const SizedBox(height: 12),
      if (rows.isEmpty)
        const NoneText('No hay permisos de obra. Los pide el titular de la casa desde su app.'),
      for (final w in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('${w['unit']} · ${w['description']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                Pill(
                  {'pending': 'Por aprobar', 'approved': 'Aprobada', 'rejected': 'Rechazada'}[w['status']] ?? '',
                  w['status'] == 'pending' ? kWarn : (w['status'] == 'approved' ? kOk : AppColors.muted),
                ),
              ]),
              Text('${fmtDay(w['starts_on'])} al ${fmtDay(w['ends_on'])} · ${fmtTimeText(hhmmOf(w['time_from']))} a ${fmtTimeText(hhmmOf(w['time_to']))}'
                  ' · ${[for (final d in (w['days'] as List? ?? const [])) weekDays[(d as int) - 1]].join(' ')}'),
              if (w['requested_by'] != null) Text('Pidió: ${w['requested_by']}', style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 4),
              Text('Trabajadores: ${[for (final x in asList(w['workers'])) '${x['person_name']}${x['doc_last4'] != null ? ' (····${x['doc_last4']})' : ''}'].join(', ')}'),
              if (w['review_note'] != null) Text('Nota: ${w['review_note']}', style: const TextStyle(color: AppColors.muted)),
              if (w['status'] == 'pending' || w['status'] == 'approved')
                Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                  TextButton(onPressed: () => _review(w, false), child: Text(w['status'] == 'approved' ? 'Revocar' : 'Rechazar')),
                  if (w['status'] == 'pending')
                    FilledButton(
                        style: FilledButton.styleFrom(
                            minimumSize: const Size(110, 44),
                            backgroundColor: AppColors.navy,
                            foregroundColor: Colors.white),
                        onPressed: () => _review(w, true),
                        child: const Text('Aprobar')),
                ]),
            ]),
          ),
        ),
    ]);
  }
}

// ───────────────────────── Avisos ─────────────────────────

class _NoticesTab extends StatefulWidget {
  const _NoticesTab({required this.siteId});
  final String siteId;

  @override
  State<_NoticesTab> createState() => _NoticesTabState();
}

class _NoticesTabState extends State<_NoticesTab> {
  final LoadState _state = LoadState();
  List<Map<String, dynamic>>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asList(await supabase.rpc('site_notices_admin', params: {'p_site': widget.siteId}));
      if (mounted) {
        setState(() {
          _rows = r;
          _state.ok();
        });
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _new() async {
    Map<String, dynamic> ov;
    try {
      ov = asMap(await supabase.rpc('residents_overview', params: {'p_site': widget.siteId}));
    } catch (e) {
      if (mounted) toast(context, condoError(e));
      return;
    }
    if (!mounted) return;
    final areas = asList(ov['areas']);
    final units = asList(ov['units']);
    final title = TextEditingController();
    final body = TextEditingController();
    var kind = 'info';
    var audience = 'all';
    final selAreas = <String>{};
    final selUnits = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.all(16),
          title: const Text('Nuevo aviso'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                DropdownButtonFormField<String>(
                  // ignore: deprecated_member_use
                  value: kind,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [for (final e in noticeKindLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => set(() => kind = v ?? 'info'),
                ),
                TextField(controller: title, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Título *')),
                TextField(
                  controller: body,
                  minLines: 3,
                  maxLines: 8,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(labelText: 'Mensaje'),
                ),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'all', label: Text('Todos')),
                    ButtonSegment(value: 'areas', label: Text('Fases/torres')),
                    ButtonSegment(value: 'units', label: Text('Casas')),
                  ],
                  selected: {audience},
                  onSelectionChanged: (v) => set(() => audience = v.first),
                ),
                if (audience == 'areas')
                  Wrap(spacing: 6, children: [
                    for (final a in areas)
                      FilterChip(
                        label: Text('${a['kind']} ${a['name']}'),
                        selected: selAreas.contains(a['id']),
                        onSelected: (on) => set(() => on ? selAreas.add(a['id'] as String) : selAreas.remove(a['id'])),
                      ),
                  ]),
                if (audience == 'units')
                  Wrap(spacing: 6, children: [
                    for (final u in units.take(300))
                      FilterChip(
                        label: Text('${u['label']}'),
                        selected: selUnits.contains(u['id']),
                        onSelected: (on) => set(() => on ? selUnits.add(u['id'] as String) : selUnits.remove(u['id'])),
                      ),
                  ]),
                if (kind == 'urgent')
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Urgente suena distinto en el teléfono. Úselo solo para emergencias.',
                        style: TextStyle(color: AppColors.danger, fontSize: 13)),
                  ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enviar')),
          ],
        ),
      ),
    );
    final data = {
      'kind': kind,
      'title': title.text,
      'body': body.text,
      'audience': audience,
      'area_ids': selAreas.toList(),
      'unit_ids': selUnits.toList(),
    };
    title.dispose();
    body.dispose();
    if (ok != true || !mounted) return;
    try {
      final r = asMap(await supabase.rpc('publish_notice', params: {'p_site': widget.siteId, 'p_data': data}));
      if (mounted) toast(context, 'Aviso enviado a ${r['people']} personas.');
      await _load();
    } catch (e) {
      if (mounted) toast(context, condoError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null) return FirstLoad(load: _state, onRetry: _load);
    return _centered(onRefresh: _load, load: _state, [
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(onPressed: _new, icon: const Icon(Icons.campaign_rounded), label: const Text('Nuevo aviso')),
      ),
      const SizedBox(height: 10),
      if (rows.isEmpty) const NoneText('Aún no hay avisos.'),
      for (final n in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text('${n['title']}', style: const TextStyle(fontWeight: FontWeight.w800))),
                Pill(noticeKindLabels[n['kind']] ?? '', n['kind'] == 'urgent' ? AppColors.danger : AppColors.navy),
              ]),
              if ((n['body'] as String?)?.isNotEmpty ?? false) Text('${n['body']}'),
              const SizedBox(height: 4),
              Text(
                '${fmtLocal(n['created_at'])} · ${n['by'] ?? ''} · leído por ${n['units_read']} de ${casasText((n['units_total'] as num?) ?? 0)}'
                '${n['active'] == true ? '' : ' · retirado'}',
                style: const TextStyle(color: AppColors.muted, fontSize: 13),
              ),
              if (n['active'] == true)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () async {
                      if (await condoRun(context, () async => supabase.rpc('retract_notice', params: {'p_id': n['id']}), done: 'Aviso retirado.')) {
                        await _load();
                      }
                    },
                    child: const Text('Retirar'),
                  ),
                ),
            ]),
          ),
        ),
    ]);
  }
}
