import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/app_sheet.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';
import 'admin_parts.dart' show asksAgain;
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
import 'shift_entry_scans.dart';
import 'shift_day.dart';
import 'shift_face_photo.dart';
import 'shift_form.dart';
import '../sites/close_duty.dart' show ShiftClosureSection;
import '../sites/notes_review.dart' show ShiftUnassignedMark;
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

/// "6:00 AM–6:00 PM", o los dos días si no termina el mismo día: "jue 24/12 6:00 PM → vie 25/12 6:00 AM".
String _hours(AShift x) {
  final from = gtLocal(x.startsAt), to = gtLocal(x.endsAt);
  return from.day == to.day && from.month == to.month
      ? '${fmtTime(x.startsAt)}–${fmtTime(x.endsAt)}'
      : fmtSpan(from, to, join: ' → ');
}

String _dayTitle(DateTime t) => fmtDayShort(gtLocal(t));

/// Lo mismo en una fila que no va debajo de su día.
String _dayAndHours(AShift x) {
  final h = _hours(x);
  return h.contains('→') ? h : '${_dayTitle(x.startsAt)} · $h';
}

// ───────────────────────── Pestaña Turnos ─────────────────────────

class ShiftsView extends StatefulWidget {
  const ShiftsView({super.key, required this.d, required this.reload, required this.refreshAll});
  final AdminData d;
  final Reload reload, refreshAll;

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
    // Con lo guardado en un turno (cubrir, cerrar una ausencia) el historial también cambia.
    if (old.d.companyId != widget.d.companyId) {
      _history = const [];
      _histState.reset();
    }
    if (_histAsked && asksAgain(AdminPart.history, old.d, widget.d, failed: _histState.failed)) _loadHistory();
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
          child: ShiftTile(d: d, x: x, reload: widget.reload),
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
      child: AdminPage(onRefresh: widget.refreshAll, children: children),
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
  });
  final AdminData d;
  final AShift x;
  final Reload reload;
  final bool showGuard;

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
                      ? '${_hours(x)} · ${d.siteName(x.siteId)}${x.doubleShift ? ' · Turno doble' : ''}'
                      : '${_dayAndHours(x)}${x.doubleShift ? ' · Turno doble' : ''}',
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
              title: Text(_dayAndHours(x)),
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
            row('Puesto', x.postName ?? 'Sin puesto'),
            if (x.moved) row('Cambio', 'Cambió de puesto a media jornada'),
            row('Día', _dayTitle(x.startsAt)),
            row('Horario', _hours(x)),
            row('Tolerancia', '${x.grace} min'),
            row('Llegada', x.arrivedAt == null ? 'Sin registro' : fmtTime(x.arrivedAt!)),
            if (x.arrivedAt != null && (x.lateMinutes ?? 0) > 0)
              row('Diferencia', '${x.lateMinutes} min después de la hora'),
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
            ShiftUnassignedMark(shiftId: x.id),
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
                  final done = await _closeAbsence(sheetCtx, x);
                  if (done == true) {
                    await reload();
                    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                  }
                },
                icon: const Icon(Icons.fact_check_outlined),
                label: const Text('Cerrar falta (justificada o no)'),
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
                      if (!x.cancelled && !await _confirmCancel(sheetCtx, d, x)) return;
                      try {
                        await updateShift(x, {'cancelled': !x.cancelled});
                        await reload();
                        if (!sheetCtx.mounted) return;
                        toast(sheetCtx, x.cancelled ? 'Turno reactivado.' : 'Turno cancelado. Queda en el historial.');
                        Navigator.of(sheetCtx).pop();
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

/// Cierra la falta de un turno ausente: justificada o falta del guarda, con nota. Cierra el aviso
/// "no ha iniciado su turno" y queda en el historial del guarda.
/// Un toque no cancela un turno: primero se dice de quién es, cuándo y qué pasa si sigue.
Future<bool> _confirmCancel(BuildContext context, AdminData d, AShift x) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Cancelar este turno?'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${d.guardName(x.guardId)} · ${d.siteName(x.siteId)}${x.postName == null ? '' : ', ${x.postName}'}\n${_dayTitle(x.startsAt)}, ${_hours(x)}',
              style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          const Text('Si sigue, a esta persona ya no se le espera en ese horario. Si el puesto necesita guarda, cargue el turno de otra persona.\n\n'
              'Queda en el historial y se puede reactivar.'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No, dejarlo')),
          FilledButton(style: smallBtn(), onPressed: () => Navigator.pop(ctx, true), child: const Text('Sí, cancelar')),
        ],
      ),
    ) ??
    false;

Future<bool?> _closeAbsence(BuildContext context, AShift x) async {
  var outcome = 'justified';
  final note = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('Cerrar falta del turno'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: 'justified',
            groupValue: outcome,
            onChanged: (v) => setS(() => outcome = v!),
            title: const Text('Justificada'),
            subtitle: const Text('Había una razón (enfermedad, permiso, cambio de turno…).'),
          ),
          RadioListTile<String>(
            contentPadding: EdgeInsets.zero,
            value: 'fault',
            groupValue: outcome,
            onChanged: (v) => setS(() => outcome = v!),
            title: const Text('Falta del guarda'),
            subtitle: const Text('Queda en su historial de faltas.'),
          ),
          TextField(
            controller: note,
            maxLines: 3,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Nota (obligatoria)'),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (note.text.trim().length < 3) {
                toast(ctx, 'Escriba la nota: por qué se cierra así.');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Cerrar falta'),
          ),
        ],
      ),
    ),
  );
  final text = note.text.trim();
  note.dispose();
  if (ok != true) return null;
  try {
    await supabase.rpc('close_shift_absence',
        params: {'p_shift': x.id, 'p_outcome': outcome, 'p_note': text});
    if (context.mounted) toast(context, outcome == 'fault' ? 'Falta registrada en el historial del guarda.' : 'Justificada: no queda como falta del guarda.');
    return true;
  } catch (_) {
    if (context.mounted) toast(context, 'No se pudo cerrar la falta. Revise su conexión.');
    return null;
  }
}
