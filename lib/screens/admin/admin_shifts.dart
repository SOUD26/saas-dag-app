import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/fault_person.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
import 'shift_entry_scans.dart';
import 'shift_day.dart';
import 'shift_face_photo.dart';
import '../sites/close_duty.dart' show ShiftClosureSection;
import '../supervisor/shift_cover.dart';
import 'coverage_page.dart';
import '../../util/clock.dart';

String shiftStatusLabel(AShift x) {
  switch (x.status) {
    case 'a_tiempo':
      return 'A tiempo';
    case 'tarde':
      return 'Tarde ${x.lateMinutes ?? 0} min';
    case 'programado':
      return 'Programado';
    case 'por_iniciar':
      return 'Por iniciar';
    case 'sin_llegada':
      return 'Sin llegada';
    case 'ausente':
      return 'Ausente';
    case 'falta':
      return 'Falta';
    case 'falta_justificada':
      return 'Falta justificada';
    case 'cubierto_camino':
      return 'Cubierto, en camino';
    case 'cubierto':
      return x.coverArrivedAt != null ? 'Cubierto, en el sitio' : 'Cubierto';
    case 'reloj_revisar':
      return 'Hora por revisar';
    case 'cancelado':
      return 'Cancelado';
    default:
      return x.status;
  }
}

Color shiftStatusColor(String status) {
  switch (status) {
    case 'a_tiempo':
      return kOk;
    case 'tarde':
      return kWarn;
    case 'sin_llegada':
    case 'ausente':
      return AppColors.danger;
    case 'por_iniciar':
      return AppColors.navy;
    case 'reloj_revisar':
      return kWarn;
    case 'cubierto_camino':
      return kWarn;
    case 'cubierto':
      return kOk;
    case 'falta':
      return AppColors.danger;
    default:
      return AppColors.muted;
  }
}

String _hours(AShift x) => '${fmtTime(x.startsAt)}–${fmtTime(x.endsAt)}';

const _weekdays = ['lun', 'mar', 'mié', 'jue', 'vie', 'sáb', 'dom'];

String _dayTitle(DateTime t) {
  final l = gtLocal(t);
  return '${_weekdays[l.weekday - 1]} ${fmtDay(t)}';
}

/// "jue 24/12 18:00 → vie 25/12 06:00".
String _daysAndHours(AShift x) =>
    '${_dayTitle(x.startsAt)} ${fmtTime(x.startsAt)} → ${_dayTitle(x.endsAt)} ${fmtTime(x.endsAt)}';

// ───────────────────────── Pestaña Turnos ─────────────────────────

class ShiftsView extends StatefulWidget {
  const ShiftsView({super.key, required this.d, required this.reload});
  final AdminData d;
  final Reload reload;

  @override
  State<ShiftsView> createState() => _ShiftsViewState();
}

/// Une lo que trajo el panel con lo que se pidió aparte, sin repetir un turno: si la medianoche pasó entre una carga y
/// la otra, el mismo turno viene en las dos (vale la fila más nueva, la de [later]).
List<AShift> _joined(List<AShift> first, List<AShift> later) =>
    {for (final x in [...first, ...later]) x.id: x}.values.toList();

class _ShiftsViewState extends State<ShiftsView> {
  bool _upcoming = true;

  /// Turnos de días pasados: no vienen con el panel, se piden al abrir "Historial".
  List<AShift> _history = const [];
  final LoadState _histState = LoadState();
  bool _histAsked = false;
  int _histReq = 0;

  Future<void> _loadHistory() async {
    _histAsked = true;
    final req = ++_histReq;
    try {
      final h = await loadPastShifts(companyId: widget.d.companyId);
      if (!mounted || req != _histReq) return;
      setState(() {
        _history = h;
        _histState.ok();
      });
    } catch (_) {
      if (mounted && req == _histReq) setState(_histState.fail);
    }
  }

  @override
  void didUpdateWidget(ShiftsView old) {
    super.didUpdateWidget(old);
    // El panel se recargó (p. ej. tras cubrir un turno o cerrar una ausencia): el historial también.
    if (old.d.companyId != widget.d.companyId) {
      _history = const [];
      _histState.reset();
    }
    if (!identical(old.d, widget.d) && _histAsked) _loadHistory();
  }

  Future<void> _reload() async {
    final before = widget.d;
    await widget.reload();
    // Si el panel no trajo datos nuevos, didUpdateWidget no la vuelve a pedir.
    if (mounted && _histAsked && identical(before, widget.d)) await _loadHistory();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    if (_upcoming) return _page(context, d.shifts, good: d.fresh(AdminPart.shifts));
    return _page(
      context,
      _joined(d.shifts, _history),
      good: d.fresh(AdminPart.shifts) && _histState.good,
      history: true,
    );
  }

  Widget _page(BuildContext context, List<AShift> all, {required bool good, bool history = false}) {
    final d = widget.d;
    final day = ShiftDay.today();
    final list = all
        // Los cancelados y los de días pasados van en "Historial" (no se borra nada).
        .where((x) => (day.isFromToday(x) && !x.cancelled) == _upcoming)
        .toList()
      ..sort((a, b) => _upcoming
          ? a.startsAt.compareTo(b.startsAt)
          : b.startsAt.compareTo(a.startsAt));

    final children = <Widget>[
      SectionHead(
        'Turnos',
        trailing: FilledButton.icon(
          style: smallBtn(),
          onPressed: () {
            final cid = d.companyId;
            if (cid == null) {
              toast(context, 'Esta cuenta no tiene empresa asignada.');
              return;
            }
            showShiftDialog(context, d, cid, widget.reload);
          },
          icon: const Icon(Icons.add_rounded),
          label: const Text('Nuevo turno'),
        ),
      ),
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          spacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Hoy y próximos'),
              selected: _upcoming,
              onSelected: (_) => setState(() => _upcoming = true),
            ),
            ChoiceChip(
              label: const Text('Historial'),
              selected: !_upcoming,
              onSelected: (_) => setState(() {
                _upcoming = false;
                if (!_histAsked) _loadHistory();
              }),
            ),
            ActionChip(
              avatar: const Icon(Icons.people_alt_rounded, size: 18),
              label: const Text('Relevos cubiertos'),
              onPressed: () => openCoveragePage(context, d),
            ),
          ],
        ),
      ),
    ];

    // Los de hoy vienen con el panel, que ya dice arriba si son viejos. Los de días pasados se piden aparte.
    if (history && _histState.failed) {
      children.add(StaleStrip.card(since: _histState.at, what: 'historial', onRetry: _loadHistory));
      children.add(const SizedBox(height: 10));
    }
    if (history && _histState.waiting) {
      children.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (list.isEmpty) {
      children.add(EmptyState(
        Icons.event_note_outlined,
        _upcoming
            ? 'No hay turnos programados. Cree el primero con "Nuevo turno".'
            : 'Aún no hay turnos en el historial.',
      ));
    } else {
      String? lastDay;
      for (final x in list) {
        final earlier = _upcoming && day.startedEarlier(x);
        final title = earlier ? 'Empezaron antes de hoy' : _dayTitle(x.startsAt);
        if (title != lastDay) {
          lastDay = title;
          children.add(Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Text(title,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: AppColors.navy)),
          ));
        }
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ShiftTile(d: d, x: x, reload: _reload, bothDays: earlier),
        ));
      }
      if (_upcoming && d.moreShifts) {
        children.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
              'Hay más turnos cargados. Aquí ve los más próximos; los más lejanos aparecen al acercarse su fecha.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ));
      }
      if (history && _history.length >= kShiftHistoryLimit) {
        children.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Se muestran los $kShiftHistoryLimit turnos más recientes de los últimos $kShiftHistoryDays días.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ));
      }
    }

    return LoadScope(
      good: good && LoadScope.of(context),
      child: AdminPage(onRefresh: _reload, children: children),
    );
  }
}

class ShiftTile extends StatelessWidget {
  const ShiftTile({
    super.key,
    required this.d,
    required this.x,
    required this.reload,
    this.showGuard = true,
    this.bothDays = false,
  });
  final AdminData d;
  final AShift x;
  final Reload reload;
  final bool showGuard;

  /// Dice el día en que empezó y el día en que termina (turno que viene de un día anterior).
  final bool bothDays;

  @override
  Widget build(BuildContext context) {
    return Panel(
      onTap: () => showShiftSheet(context, d, x, reload),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(
            fmtTimeIsNight(x.startsAt) ? Icons.nights_stay_rounded : Icons.wb_sunny_rounded,
            color: AppColors.navy,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  showGuard ? d.guardName(x.guardId) : d.siteName(x.siteId),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  showGuard
                      ? '${bothDays ? _daysAndHours(x) : _hours(x)} · ${d.siteName(x.siteId)}${x.doubleShift ? ' · Turno doble' : ''}'
                      : '${_dayTitle(x.startsAt)} · ${_hours(x)}${x.doubleShift ? ' · Turno doble' : ''}',
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
              ],
            ),
          ),
          Pill(shiftStatusLabel(x), shiftStatusColor(x.status)),
        ],
      ),
    );
  }
}

/// Turno nocturno = empieza entre las 18:00 y las 05:59 (hora de Guatemala).
bool fmtTimeIsNight(DateTime t) {
  final h = gtLocal(t).hour;
  return h >= 18 || h < 6;
}

// ───────────────────────── Bitácora del guarda ─────────────────────────

class ShiftLogSection extends StatefulWidget {
  const ShiftLogSection({super.key, required this.d, required this.guardId});
  final AdminData d;
  final String guardId;

  @override
  State<ShiftLogSection> createState() => _ShiftLogSectionState();
}

class _ShiftLogSectionState extends State<ShiftLogSection> {
  /// Turnos de días pasados de este guarda: no vienen con el panel, se piden al abrir su ficha.
  List<AShift> _history = const [];
  final LoadState _state = LoadState();

  /// Los de hoy vienen con el panel; si ahí no se renovaron, se piden aquí con Reintentar.
  late List<AShift> _today = widget.d.shiftsOf(widget.guardId);
  late final LoadState _todayState = () {
    final at = widget.d.partAt(AdminPart.shifts);
    final s = LoadState();
    if (at != null) s.ok(now: at);
    if (!widget.d.fresh(AdminPart.shifts)) s.fail();
    return s;
  }();

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Si falló el panel entero, los de hoy tampoco son buenos aunque su parte diga que sí.
    if (!_asked && !LoadScope.of(context)) _todayState.fail();
    _asked = true;
  }

  Future<void> _loadToday() async {
    try {
      final t = await loadShiftsFromToday(companyId: widget.d.companyId, guardId: widget.guardId);
      if (!mounted) return;
      setState(() {
        _today = [for (final r in t) AShift.fromRow(r)];
        _todayState.ok();
      });
    } catch (_) {
      if (mounted) setState(_todayState.fail);
    }
  }

  Future<void> _load() async {
    try {
      final h = await loadPastShifts(companyId: widget.d.companyId, guardId: widget.guardId);
      if (!mounted) return;
      setState(() {
        _history = h;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    const title = Text('Bitácora de turnos ($kShiftHistoryDays días)', style: TextStyle(fontWeight: FontWeight.w700));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      title,
      const SizedBox(height: 8),
      if (_todayState.failed)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: StaleStrip.card(since: _todayState.at, what: 'turno de hoy', onRetry: _loadToday),
        ),
      LoadGate.card(load: _state, onRetry: _load, builder: (context) => _body(context, _history)),
    ]);
  }

  Widget _body(BuildContext context, List<AShift> history) {
    final d = widget.d;
    final now = DateTime.now().toUtc();
    // Los de hoy vienen con el panel; los de días pasados, de la consulta de arriba. Solo los que ya empezaron.
    final past = _joined(_today, history)
        .where((x) => !x.cancelled && x.startsAt.isBefore(now))
        .toList()
      ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
    final onTime = past.where((x) => x.status == 'a_tiempo').length;
    final late = past.where((x) => x.status == 'tarde').length;
    final absent = past.where((x) => x.status == 'ausente').length;
    final lateMin = past
        .where((x) => x.status == 'tarde')
        .fold<int>(0, (a, x) => a + (x.lateMinutes ?? 0));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (past.isEmpty)
          LoadScope(good: _state.good && _todayState.good, child: const NoneText('Sin turnos registrados.'))
        else ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Pill('${past.length} turnos', AppColors.navy),
              Pill('$onTime a tiempo', kOk),
              Pill('$late tarde${late > 0 ? ' ($lateMin min)' : ''}', kWarn),
              Pill('$absent ausente${absent == 1 ? '' : 's'}', AppColors.danger),
            ],
          ),
          const SizedBox(height: 8),
          for (final x in past.take(10))
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(
                x.status == 'a_tiempo'
                    ? Icons.check_circle_rounded
                    : Icons.schedule_rounded,
                color: shiftStatusColor(x.status),
              ),
              title: Text('${_dayTitle(x.startsAt)} · ${_hours(x)}'),
              subtitle: Text(
                '${d.siteName(x.siteId)}'
                '${x.arrivedAt != null ? ' · llegó ${fmtTime(x.arrivedAt!)}' : ''}${x.doubleShift ? ' · Turno doble' : ''}',
              ),
              trailing: Pill(shiftStatusLabel(x), shiftStatusColor(x.status)),
              onTap: () => showShiftSheet(context, d, x, () async {}),
            ),
        ],
      ],
    );
  }
}

// ───────────────────────── Detalle de un turno ─────────────────────────

Future<void> showShiftSheet(
  BuildContext context,
  AdminData d,
  AShift x,
  Reload reload,
) {
  Widget row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 110,
              child: Text(k, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
            ),
            Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
          ],
        ),
      );

  return showAppSheet<void>(
    context,
    builder: (sheetCtx) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(d.guardName(x.guardId),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                ),
                Pill(shiftStatusLabel(x), shiftStatusColor(x.status)),
              ],
            ),
            const SizedBox(height: 12),
            row('Sitio', d.siteName(x.siteId)),
            row('Día', _dayTitle(x.startsAt)),
            row('Horario', _hours(x)),
            row('Tolerancia', '${x.grace} min'),
            row('Llegada', x.arrivedAt == null ? 'Sin registro' : fmtTime(x.arrivedAt!)),
            if (x.arrivedAt != null && (x.lateMinutes ?? 0) > 0)
              row('Diferencia', '${x.lateMinutes} min después de la hora'),
            if (x.assignedAt != null) row('Turno asignado', 'A las ${fmtTime(x.assignedAt!)}. Antes era de ${x.assignedFrom ?? 'otro guarda'}.'),
            if (x.doubleShift) row('Turno doble', 'Venía del turno anterior en el mismo puesto'),
            row('Alertas', '${x.flags}'),
            if (x.notes != null && x.notes!.isNotEmpty) row('Notas', x.notes!),
            if (x.status == 'cubierto' || x.status == 'cubierto_camino') ...[
              row('Cubierto por', x.coveredBy ?? 'Sin nombre'),
              row('Estado', x.status == 'cubierto_camino'
                  ? 'En camino: aún no llega al sitio'
                  : (x.coverArrivedAt != null ? 'En el sitio desde ${fmtTime(x.coverArrivedAt!)} (${x.coverNoGps ? 'sitio sin GPS, lo marcó en la app' : 'GPS dentro del sitio'})' : 'Cubierto')),
              if (x.coveredFrom != null) row('Desde', fmtTime(x.coveredFrom!)),
              if (x.coverNote != null && x.coverNote!.isNotEmpty) row('Motivo', x.coverNote!),
            ],
            ShiftEntryScans(shiftId: x.id), // también si no contó: por ejemplo, llegó y ya cubría otro
            if (x.arrivedAt != null) ShiftFacePhoto(shiftId: x.id),
            const SizedBox(height: 16),
            if (x.arrivedAt != null && !x.cancelled)
              ShiftClosureSection(
                shiftId: x.id,
                siteId: x.siteId,
                guardId: x.guardId,
                guardName: d.guardName(x.guardId),
                onClosed: reload,
              ),
            if (x.status == 'reloj_revisar') ...[
              FilledButton.icon(
                style: smallBtn(),
                onPressed: () async {
                  final done = await showClockReviewDialog(sheetCtx,
                      shiftId: x.id, guardName: d.guardName(x.guardId), phoneAt: x.arrivedAt);
                  if (done) {
                    await reload();
                    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                  }
                },
                icon: const Icon(Icons.watch_later_outlined),
                label: const Text('Revisar la hora de llegada'),
              ),
              const SizedBox(height: 10),
            ],
            if (x.status == 'ausente' || x.status == 'sin_llegada') ...[
              FilledButton.icon(
                style: smallBtn(),
                onPressed: () async {
                  final done = await _closeAbsence(sheetCtx, x, x.absenceOf ?? (x.assignedAt == null ? d.guardName(x.guardId) : 'quien lo tenía antes'));
                  if (done == true) {
                    await reload();
                    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                  }
                },
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Cerrar ausencia (justificada o falta)'),
              ),
              const SizedBox(height: 10),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    style: smallOutline(),
                    onPressed: () async {
                      Navigator.of(sheetCtx).pop();
                      final cid = d.companyId;
                      if (cid == null) return;
                      await showShiftDialog(context, d, cid, reload, existing: x);
                    },
                    child: const Text('Editar'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    style: smallBtn(),
                    onPressed: () async {
                      try {
                        await updateShift(x.id, {'cancelled': !x.cancelled});
                        await reload();
                        if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                      } on ShiftError catch (e) {
                        if (sheetCtx.mounted) toast(sheetCtx, e.message);
                      } catch (_) {
                        if (sheetCtx.mounted) toast(sheetCtx, 'No se pudo guardar el cambio.');
                      }
                    },
                    child: Text(x.cancelled ? 'Reactivar turno' : 'Cancelar turno'),
                  ),
                ),
              ],
            ),
          ],
        ),
  );
}

/// Decide la ausencia de un turno: justificada o falta, con nota. El servidor busca su caso (o lo abre) y contesta qué quedó.
/// Devuelve true si el turno cambió y hay que volver a cargar.
Future<bool?> _closeAbsence(BuildContext context, AShift x, String name) async {
  final r = await showDialog<({String outcome, String note})>(context: context, builder: (_) => _AbsenceDialog(name));
  if (r == null) return null;
  try {
    final said = await supabase.rpc('close_shift_absence', params: {'p_shift': x.id, 'p_outcome': r.outcome, 'p_note': r.note});
    if (context.mounted) toast(context, (said is Map ? said['message'] as String? : null) ?? 'Ausencia cerrada. Quedó en su caso.');
    return true;
  } catch (e) {
    // 22023 lo escribe el servidor para la persona: por qué no había nada que cerrar. Lo demás es la conexión o un fallo.
    final why = e is PostgrestException && e.code == '22023' ? e.message : 'No se pudo cerrar la ausencia. Revise su conexión e intente de nuevo.';
    if (context.mounted) toast(context, why);
    return null;
  }
}

class _AbsenceDialog extends StatefulWidget {
  const _AbsenceDialog(this.name);

  /// De quién es la ausencia.
  final String name;

  @override
  State<_AbsenceDialog> createState() => _AbsenceDialogState();
}

class _AbsenceDialogState extends State<_AbsenceDialog> {
  final _note = TextEditingController();
  String? _outcome, _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final note = _note.text.trim();
    if (_outcome == null) return setState(() => _error = 'Elija un resultado.');
    if (note.length < 3) return setState(() => _error = 'Escriba la nota: por qué se cierra así.');
    Navigator.pop(context, (outcome: _outcome!, note: note));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('Ausencia de ${widget.name}'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FaultChoice(
              outcome: _outcome,
              name: widget.name,
              justifiedHint: 'Había una razón (enfermedad, permiso, cambio de turno…).',
              onChanged: (v) => setState(() {
                _outcome = v;
                _error = null;
              }),
            ),
            TextField(
              controller: _note,
              maxLines: 3,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nota (obligatoria)'),
            ),
            if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(onPressed: _save, child: const Text('Cerrar ausencia')),
        ],
      );
}

// ───────────────────────── Crear / editar turno ─────────────────────────

Future<void> showShiftDialog(
  BuildContext context,
  AdminData d,
  String companyId,
  Reload reload, {
  AShift? existing,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ShiftDialog(
      d: d,
      companyId: companyId,
      reload: reload,
      existing: existing,
    ),
  );
}

class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog({
    required this.d,
    required this.companyId,
    required this.reload,
    this.existing,
  });
  final AdminData d;
  final String companyId;
  final Reload reload;
  final AShift? existing;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  String? _guardId;
  String? _siteId;
  late DateTime _date; // día local de Guatemala (año, mes, día)
  TimeOfDay _start = const TimeOfDay(hour: 6, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 18, minute: 0);
  int _days = 1;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final x = widget.existing;
    final now = gtLocal(DateTime.now());
    _date = DateTime(now.year, now.month, now.day);
    if (x != null) {
      final s = gtLocal(x.startsAt);
      final e = gtLocal(x.endsAt);
      _guardId = x.guardId;
      _siteId = x.siteId;
      _date = DateTime(s.year, s.month, s.day);
      _start = TimeOfDay(hour: s.hour, minute: s.minute);
      _end = TimeOfDay(hour: e.hour, minute: e.minute);
    }
  }

  String _t(TimeOfDay t) => Clock.hm(t.hour, t.minute);

  Future<void> _pickDate() async {
    final p = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(_date.year - 1),
      lastDate: DateTime(_date.year + 2),
    );
    if (p != null) setState(() => _date = DateTime(p.year, p.month, p.day));
  }

  Future<void> _pickTime(bool start) async {
    final p = await showTimePicker(
      context: context,
      initialTime: start ? _start : _end,
    );
    if (p != null) setState(() => start ? _start = p : _end = p);
  }

  Future<void> _save() async {
    if (_guardId == null || _siteId == null) {
      setState(() => _error = 'Elija el guarda y el sitio.');
      return;
    }
    final startMin = _start.hour * 60 + _start.minute;
    var dur = (_end.hour * 60 + _end.minute) - startMin;
    if (dur <= 0) dur += 24 * 60; // termina al día siguiente (turno nocturno)

    final rows = <Map<String, dynamic>>[];
    final n = widget.existing == null ? _days : 1;
    for (var i = 0; i < n; i++) {
      final day = DateTime(_date.year, _date.month, _date.day + i);
      final s = gtToUtc(day.year, day.month, day.day, _start.hour, _start.minute);
      rows.add({
        'company_id': widget.companyId,
        'site_id': _siteId,
        'guard_id': _guardId,
        'starts_at': s.toIso8601String(),
        'ends_at': s.add(Duration(minutes: dur)).toIso8601String(),
      });
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final x = widget.existing;
      if (x == null) {
        await insertShifts(rows);
      } else {
        await updateShift(x.id, {
          'site_id': _siteId,
          'guard_id': _guardId,
          'starts_at': rows.first['starts_at'],
          'ends_at': rows.first['ends_at'],
        });
      }
      await widget.reload();
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, x == null ? 'Turno guardado.' : 'Turno actualizado.');
    } on ShiftError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'No se pudo guardar el turno.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final guards = widget.d.guards.where((g) => g.active || g.id == _guardId).toList();
    final sites = widget.d.sites.where((s) => s.active || s.id == _siteId).toList();
    final editing = widget.existing != null;
    final dateText =
        '${_date.day.toString().padLeft(2, '0')}/${_date.month.toString().padLeft(2, '0')}/${_date.year}';
    return AlertDialog(
      title: Text(editing ? 'Editar turno' : 'Nuevo turno'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<String>(
                value: _guardId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Guarda'),
                items: [
                  for (final g in guards)
                    DropdownMenuItem(value: g.id, child: Text(g.name)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _guardId = v),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: _siteId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Sitio'),
                items: [
                  for (final s in sites)
                    DropdownMenuItem(value: s.id, child: Text(s.name)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _siteId = v),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: smallOutline(),
                onPressed: _busy ? null : _pickDate,
                icon: const Icon(Icons.calendar_today_rounded, size: 18),
                label: Text(editing ? 'Día: $dateText' : 'Desde el día: $dateText'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: smallOutline(),
                      onPressed: _busy ? null : () => _pickTime(true),
                      child: Text('Entra ${_t(_start)}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      style: smallOutline(),
                      onPressed: _busy ? null : () => _pickTime(false),
                      child: Text('Sale ${_t(_end)}'),
                    ),
                  ),
                ],
              ),
              if (!editing) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<int>(
                  value: _days,
                  decoration: const InputDecoration(
                    labelText: 'Repetir',
                    helperText: 'Se crea el mismo turno en días seguidos',
                  ),
                  items: [
                    for (final n in const [1, 2, 3, 4, 5, 6, 7, 14, 28])
                      DropdownMenuItem(
                        value: n,
                        child: Text(n == 1 ? 'Solo ese día' : '$n días seguidos'),
                      ),
                  ],
                  onChanged: _busy ? null : (v) => setState(() => _days = v ?? 1),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: AppColors.danger)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          style: smallBtn(),
          onPressed: _busy ? null : _save,
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
