import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';

import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../widgets/phone.dart';
import '../../widgets/app_sheet.dart';
import '../sites/guard_assign.dart' show editGuardSites;
import 'admin_data.dart';
import 'admin_sheets.dart';
import 'admin_ui.dart';
import 'staff_file.dart' show DocAlert;
import 'staff_form.dart';
import 'supervisor_file_page.dart';

const _roleOrder = ['guard', 'supervisor', 'monitoreo', 'company_admin', 'client', 'resident'];

const _rolePlural = <String, String>{
  'guard': 'Guardas',
  'supervisor': 'Supervisores',
  'monitoreo': 'Monitoreo',
  'company_admin': 'Administradores',
  'client': 'Clientes',
  'resident': 'Usuarios',
};

IconData _roleIcon(String role) {
  switch (role) {
    case 'guard':
      return Icons.badge_rounded;
    case 'supervisor':
      return Icons.visibility_rounded;
    case 'monitoreo':
      return Icons.monitor_heart_rounded;
    case 'company_admin':
      return Icons.admin_panel_settings_rounded;
    case 'client':
      return Icons.apartment_rounded;
    default:
      return Icons.person_rounded;
  }
}

// ───────────────────────── Pestaña Personal ─────────────────────────

class PersonnelView extends StatefulWidget {
  const PersonnelView({super.key, required this.d, required this.reload});
  final AdminData d;
  final Reload reload;

  @override
  State<PersonnelView> createState() => _PersonnelViewState();
}

class _PersonnelViewState extends State<PersonnelView> {
  String _role = 'guard';

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final people = d.staff.where((x) => x.role == _role).toList();
    final today = d.verifiedTodayGuards;
    final repeat = d.repeatGuards;

    return AdminPage(
      onRefresh: widget.reload,
      children: [
        SectionHead(
          'Personal (${d.staff.length})',
          trailing: FilledButton.icon(
            style: smallBtn(),
            onPressed: () {
              final cid = d.companyId;
              if (cid == null) {
                toast(context, 'Esta cuenta no tiene empresa asignada.');
                return;
              }
              showNewUserDialog(context, d, cid, widget.reload);
            },
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: const Text('Nuevo usuario'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final r in _roleOrder)
                ChoiceChip(
                  label: Text(
                      '${_rolePlural[r]} (${d.staff.where((x) => x.role == r).length})'),
                  selected: _role == r,
                  onSelected: (_) => setState(() => _role = r),
                ),
            ],
          ),
        ),
        if (people.isEmpty)
          EmptyState(
            _roleIcon(_role),
            'Aún no hay ${_rolePlural[_role]!.toLowerCase()}. Crea el primero con "Nuevo usuario".',
          )
        else
          for (final x in people)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Panel(
                onTap: () {
                  final g = d.guard(x.id);
                  if (x.role == 'guard' && g != null) {
                    showGuardSheet(context, d, g, widget.reload);
                  } else {
                    showAccessSheet(context, d, x, widget.reload);
                  }
                },
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                child: Row(
                  children: [
                    PersonAvatar(url: d.avatarUrls[x.id], icon: _roleIcon(x.role)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(x.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(
                            x.role == 'guard'
                                ? '${(d.assign[x.id] ?? const <String>{}).length} sitios · ${d.flagCount(x.id)} alertas en 7 días'
                                : x.role == 'supervisor'
                                    ? '${(d.supAssign[x.id] ?? const <String>{}).isNotEmpty ? '${d.supAssign[x.id]!.length} sitios' : d.fresh(AdminPart.supervisors) ? 'Sin sitios asignados' : 'Sitios: $kNoData'} · ${x.login ?? ''}'
                                    : (x.login ?? roleLabels[x.role] ?? x.role),
                            style: const TextStyle(color: AppColors.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (x.active && d.alertsOf(x.id).isNotEmpty) ...[
                      _DocBadge(alerts: d.alertsOf(x.id)),
                      const SizedBox(width: 6),
                    ],
                    if (x.active && x.role == 'supervisor') ...[
                      TextButton(
                        onPressed: () => openSupervisorFile(context, x.id, name: x.name),
                        child: const Text('Desempeño'),
                      ),
                    ],
                    if (!x.active)
                      const Pill('Inactivo', AppColors.muted)
                    else if (x.role == 'guard' && repeat.contains(x.id))
                      const Pill('Reincidente', AppColors.danger)
                    else if (x.role == 'guard' && today.contains(x.id))
                      const Pill('Verificado hoy', kOk)
                    else if (x.role == 'guard')
                      const Pill('Sin verificar hoy', kWarn),
                  ],
                ),
              ),
            ),
      ],
    );
  }
}

// ───────────────────────── Accesos de una persona ─────────────────────────

Future<void> showAccessSheet(
  BuildContext context,
  AdminData d,
  AStaff s,
  Reload reload,
) {
  return showAppSheet<void>(context, builder: (_) => _AccessBody(d: d, s: s, reload: reload));
}

class _AccessBody extends StatefulWidget {
  const _AccessBody({required this.d, required this.s, required this.reload});
  final AdminData d;
  final AStaff s;
  final Reload reload;

  @override
  State<_AccessBody> createState() => _AccessBodyState();
}

class _AccessBodyState extends State<_AccessBody> {
  late bool _active = widget.s.active;
  late final Set<String> _perms = {...(widget.d.userPerms[widget.s.id] ?? const <String>{})};
  bool _busy = false;
  late Set<String> _supSites = {...(widget.d.supAssign[widget.s.id] ?? const <String>{})};
  late Set<String> _guardSites = {...(widget.d.assign[widget.s.id] ?? const <String>{})};

  /// Los sitios que supervisa: vienen con el panel; si ahí no se renovaron, se piden aquí con Reintentar.
  late final LoadState _supState = () {
    final at = widget.d.partAt(AdminPart.supervisors);
    final s = LoadState();
    if (at != null) s.ok(now: at);
    if (!widget.d.fresh(AdminPart.supervisors)) s.fail();
    return s;
  }();

  Future<void> _loadSupSites() async {
    try {
      final rows =
          await supabase.from('supervisor_sites').select('site_id').eq('supervisor_id', widget.s.id).limit(kMaxRows);
      if (!mounted) return;
      setState(() {
        _supSites = {for (final r in rows) r['site_id'] as String};
        _supState.ok();
      });
    } catch (_) {
      if (mounted) setState(_supState.fail);
    }
  }

  /// El admin elige los sitios que ve este supervisor (alertas, pánico, relevos, bitácora).
  Future<void> _pickSites() async {
    final d = widget.d;
    final options = d.sites
        .where((x) => (x.active && x.status == 'approved') || _supSites.contains(x.id))
        .toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    if (options.isEmpty) {
      toast(context, 'La empresa aún no tiene sitios aprobados.');
      return;
    }
    final sel = {..._supSites};
    final res = await showDialog<Set<String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Sitios que supervisa'),
          content: SizedBox(
            width: 480,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Le llegan las alertas, el pánico y los relevos de estos sitios, y puede ver su bitácora, '
                    'consignas y números de emergencia.',
                    style: TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                ),
                for (final x in options)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: sel.contains(x.id),
                    title: Text(x.name),
                    subtitle: Text([
                      if (!x.active || x.status != 'approved') 'Inactivo o sin aprobar',
                      '${d.guardsAt(x.id).length} guardas',
                      '${d.supAssign.entries.where((e) => e.key != widget.s.id && e.value.contains(x.id)).length} otros supervisores',
                    ].join(' · ')),
                    onChanged: (v) => set(() => v == true ? sel.add(x.id) : sel.remove(x.id)),
                  ),
              ],
            ),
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
      await supabase.rpc('set_supervisor_sites', params: {'p_supervisor': widget.s.id, 'p_site_ids': res.toList()});
      if (!mounted) return;
      setState(() => _supSites = res);
      toast(context, res.isEmpty ? 'Ya no supervisa ningún sitio.' : 'Supervisa ${res.length} sitio${res.length == 1 ? '' : 's'}.');
      await widget.reload();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.code == '42501' ? 'No tienes permiso para hacer esto.' : e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se guardó. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _isSelf => widget.s.id == widget.d.myId;

  /// Un administrador de empresa no toca a otros administradores; el súper admin sí.
  bool get _canManage =>
      !_isSelf && (widget.d.isSuper || widget.s.role != 'company_admin');

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      await widget.reload();
    } on UserCreateError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar el cambio.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Si es un guarda con puesto recibido y sin entregar: «Sitio · Puesto» de cada uno. null = no se pudo consultar (el
  /// cambio de clave no depende de esto, pero la ventana lo dice).
  Future<List<String>?> _dutyPosts() async {
    if (widget.s.role != 'guard') return const [];
    try {
      final rows = await supabase.rpc('guard_duty_for_admin', params: {'p_user': widget.s.id}) as List;
      return [for (final r in rows) '${(r as Map)['site_name']} · ${r['post_name']}'];
    } catch (_) {
      return null;
    }
  }

  /// Antes de desactivar: qué va a pasar. Si es un guarda en turno, se dice dónde (el servidor cierra su turno y
  /// abre «Puesto sin guarda» si el puesto queda sin nadie).
  Future<bool> _confirmDeactivate() async {
    final duty = await _dutyPosts();
    if (!mounted) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('¿Desactivar a ${widget.s.name}?'),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (duty == null || duty.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDECEC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.danger),
                  ),
                  child: Text(
                    '${_dutyText(duty)} Al desactivarlo se cierra su turno y, si nadie '
                    'más tiene el puesto, su supervisor recibe en el acto la alerta roja «Puesto sin guarda».',
                    style: const TextStyle(fontWeight: FontWeight.w700, height: 1.35),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              const Text('Se cierra su sesión en todos sus teléfonos y no podrá volver a entrar. Su historial se conserva.'),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(
            style: smallBtn().copyWith(backgroundColor: const WidgetStatePropertyAll(AppColors.danger)),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Desactivar'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _password() async {
    final duty = await _dutyPosts();
    if (!mounted) return;
    final pw = await showDialog<String>(
      context: context,
      builder: (_) => _PasswordDialog(duty: duty),
    );
    if (pw == null || !mounted) return;
    await _run(() async {
      await resetUserPassword(widget.s.id, pw);
      if (mounted) toast(context, 'Contraseña cambiada.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    final s = widget.s;
    final cid = d.companyId;
    final applicable = d.perms.where((p) => p.grantableTo.contains(s.role)).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            PersonAvatar(url: d.avatarUrls[s.id], icon: _roleIcon(s.role), radius: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Text(s.name,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            Pill(roleLabels[s.role] ?? s.role, AppColors.navy),
          ],
        ),
        if (s.login != null) ...[
          const SizedBox(height: 4),
          Text(s.login!, style: const TextStyle(color: AppColors.muted)),
        ],
        if (s.phone != null) ...[
          const SizedBox(height: 2),
          Text('Tel. ${PhoneRules.current.show(s.phone)}', style: const TextStyle(color: AppColors.muted)),
        ],
        if (cid != null) ...[
          const SizedBox(height: 12),
          FilledButton.icon(
            style: smallBtn(),
            onPressed: () {
              final nav = Navigator.of(context);
              nav.pop();
              nav.push(MaterialPageRoute<void>(
                builder: (_) => StaffFormPage(d: d, companyId: cid, reload: widget.reload, person: s),
              ));
            },
            icon: const Icon(Icons.badge_outlined),
            label: Text(s.role == 'client' || s.role == 'resident' ? 'Datos y teléfono' : 'Ficha y documentos'),
          ),
        ],
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Cuenta activa'),
          subtitle: Text(_active
              ? 'Puede entrar a la app.'
              : 'No puede entrar. Su historial se conserva.'),
          value: _active,
          onChanged: (_busy || !_canManage)
              ? null
              : (v) async {
                  if (!v && !await _confirmDeactivate()) return;
                  await _run(() async {
                    await setUserActive(s.id, v);
                    if (mounted) setState(() => _active = v);
                  });
                },
        ),
        if (s.role == 'guard') ...[
          const Divider(),
          Row(
            children: [
              const Expanded(child: Text('Sitios y puesto', style: TextStyle(fontWeight: FontWeight.w700))),
              TextButton.icon(
                onPressed: (_busy || cid == null)
                    ? null
                    : () async {
                        final opts = [
                          for (final x in d.sites)
                            if ((x.active && x.status == 'approved') || _guardSites.contains(x.id))
                              (x.id, x.name),
                        ]..sort((a, b) => a.$2.compareTo(b.$2));
                        final res = await editGuardSites(context, guardId: s.id, sites: opts);
                        if (res == null || !mounted) return;
                        setState(() => _guardSites = res);
                        await widget.reload();
                      },
                icon: const Icon(Icons.edit_location_alt_rounded),
                label: const Text('Asignar'),
              ),
            ],
          ),
          if (_guardSites.isEmpty)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: NoneText(
                'Ninguno. Sin sitio no puede iniciar turno ni aparece en Turnos.',
                style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final id in _guardSites) Chip(label: Text(d.siteName(id)))],
              ),
            ),
        ],
        if (s.role == 'supervisor') ...[
          const Divider(),
          Row(
            children: [
              const Expanded(child: Text('Sitios que supervisa', style: TextStyle(fontWeight: FontWeight.w700))),
              TextButton.icon(
                // Sin saber qué sitios tiene hoy, guardar le quitaría los que ya tenía: la franja dice por qué se apaga.
                onPressed: (_busy || !_canManage || cid == null || !_supState.good) ? null : _pickSites,
                icon: const Icon(Icons.edit_location_alt_rounded),
                label: const Text('Asignar'),
              ),
            ],
          ),
          LoadGate.card(
            load: _supState,
            what: 'sitios que supervisa',
            onRetry: _loadSupSites,
            builder: (_) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _supSites.isNotEmpty
                  ? Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final id in _supSites) Chip(label: Text(d.siteName(id)))],
                    )
                  : _supState.good
                      ? const NoneText(
                'Ninguno. Sin sitios no le llegan alertas ni pánicos, y su pantalla sale vacía.',
                          style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
                        )
                      : const SizedBox.shrink(),
            ),
          ),
        ],
        const Divider(),
        const Text('Funciones extra', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        if (applicable.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Este rol no tiene funciones extra para otorgar.',
              style: TextStyle(color: AppColors.muted),
            ),
          )
        else
          for (final p in applicable)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(p.label),
              subtitle: Text('${p.module} · ${p.description}'),
              value: _perms.contains(p.key),
              onChanged: (_busy || !_canManage || cid == null)
                  ? null
                  : (v) => _run(() async {
                        if (v) {
                          await grantPermission(s.id, p.key, cid);
                        } else {
                          await revokePermission(s.id, p.key);
                        }
                        if (mounted) {
                          setState(() => v ? _perms.add(p.key) : _perms.remove(p.key));
                        }
                      }),
            ),
        const Divider(),
        OutlinedButton.icon(
          style: smallOutline(),
          onPressed: (_busy || !_canManage) ? null : _password,
          icon: const Icon(Icons.key_rounded),
          label: const Text('Cambiar contraseña'),
        ),
        if (!_canManage)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _isSelf
                  ? 'Esta es tu propia cuenta: no puedes cambiar tus accesos aquí.'
                  : 'Solo el súper administrador puede cambiar los accesos de un administrador.',
              style: const TextStyle(color: AppColors.muted, fontSize: 13),
            ),
          ),
      ],
    );
  }
}

String _dutyText(List<String>? duty) => duty == null
    ? 'La consulta falló y no sabemos si está en turno. Si lo está:'
    : 'Este guarda está en turno en ${duty.join(' y ')}.';

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.duty});

  /// Puestos donde el guarda está en turno ahora («Sitio · Puesto»); vacío si no está en turno, null si no se pudo saber.
  final List<String>? duty;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _pw = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Nueva contraseña'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.duty == null || widget.duty!.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF4E0),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE8A33D)),
                ),
                child: Text(
                  '${_dutyText(widget.duty)} Al cambiar la clave su teléfono le pedirá '
                  'entrar de nuevo (el turno no se cierra) y su supervisor recibirá un aviso para confirmar quién cubre.',
                  style: const TextStyle(fontWeight: FontWeight.w600, height: 1.35),
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _pw,
              autofocus: true,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Contraseña',
                helperText: 'Mínimo 8 caracteres. Entrégasela a la persona.',
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: smallBtn(),
          onPressed: () {
            if (_pw.text.length < 8) {
              setState(() => _error = 'Mínimo 8 caracteres.');
              return;
            }
            Navigator.of(context).pop(_pw.text);
          },
          child: const Text('Cambiar'),
        ),
      ],
    );
  }
}

/// Ícono de documentos en la lista de personal: rojo si hay vencidos o faltantes, ámbar si solo por vencer.
class _DocBadge extends StatelessWidget {
  const _DocBadge({required this.alerts});
  final List<DocAlert> alerts;

  @override
  Widget build(BuildContext context) {
    final urgent = alerts.any((a) => a.urgent);
    return Tooltip(
      message: urgent ? 'Documentos vencidos o faltantes' : 'Documentos por vencer',
      child: Icon(
        Icons.assignment_late_rounded,
        size: 22,
        color: urgent ? AppColors.danger : kWarn,
      ),
    );
  }
}
