import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/app_sheet.dart';
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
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

// ───────────────────────── Pestaña Turnos ─────────────────────────

class ShiftsView extends StatefulWidget {
  const ShiftsView({super.key, required this.d, required this.reload});
  final AdminData d;
  final Reload reload;

  @override
  State<ShiftsView> createState() => _ShiftsViewState();
}

/// "Hoy y próximos" solo lleva lo que sigue en pie: turnos de hoy en adelante que NO se cancelaron.
/// Los cancelados y los de días pasados van en "Historial" (no se borra nada). Antes los cancelados de hoy
/// llenaban la lista y el turno que importa quedaba al fondo, fuera de la vista.
bool shiftIsUpcoming(AShift x, DateTime todayStart) => !x.cancelled && !x.startsAt.isBefore(todayStart);

class _ShiftsViewState extends State<ShiftsView> {
  bool _upcoming = true;

  /// Turnos de días pasados: no vienen con el panel, se piden al abrir "Historial".
  Future<List<AShift>>? _history;

  void _loadHistory() {
    _history = loadShiftLog(before: todayStartUtc(), companyId: widget.d.companyId);
  }

  @override
  void didUpdateWidget(ShiftsView old) {
    super.didUpdateWidget(old);
    // El panel se recargó (p. ej. tras cubrir un turno o cerrar una ausencia): el historial también.
    if (!identical(old.d, widget.d) && _history != null) _loadHistory();
  }

  Future<void> _reload() async {
    await widget.reload();
    if (mounted && _history != null) setState(_loadHistory);
  }

  @override
  Widget build(BuildContext context) {
    if (_upcoming) return _page(context, widget.d.shifts, failed: widget.d.shiftsFailed);
    return FutureBuilder<List<AShift>>(
      future: _history,
      builder: (context, snap) => _page(
        context,
        [...widget.d.shifts, ...?snap.data],
        failed: widget.d.shiftsFailed || snap.hasError,
        loading: snap.connectionState != ConnectionState.done,
        capped: (snap.data?.length ?? 0) >= kShiftHistoryLimit,
      ),
    );
  }

  Widget _page(BuildContext context, List<AShift> all, {required bool failed, bool loading = false, bool capped = false}) {
    final d = widget.d;
    final t0 = todayStartUtc();
    final list = all
        .where((x) => shiftIsUpcoming(x, t0) == _upcoming)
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
                if (_history == null) _loadHistory();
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

    if (failed) {
      children.add(ShiftsFailedNotice(onRetry: _reload));
    } else if (loading) {
      children.add(const Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (list.isEmpty) {
      children.add(EmptyState(
        Icons.event_note_outlined,
        _upcoming
            ? 'No hay turnos programados. Crea el primero con "Nuevo turno".'
            : 'Aún no hay turnos en el historial.',
      ));
    } else {
      String? lastDay;
      for (final x in list) {
        final day = _dayTitle(x.startsAt);
        if (day != lastDay) {
          lastDay = day;
          children.add(Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 6),
            child: Text(day,
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: AppColors.navy)),
          ));
        }
        children.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ShiftTile(d: d, x: x, reload: _reload),
        ));
      }
      if (capped) {
        children.add(const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text('Se muestran los $kShiftHistoryLimit turnos más recientes de los últimos $kShiftHistoryDays días.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
        ));
      }
    }

    return AdminPage(onRefresh: _reload, children: children);
  }
}

/// Aviso cuando la lista de turnos no cargó (el resto del panel sí). Nunca se muestra
/// "No hay turnos" en ese caso: sería falso.
class ShiftsFailedNotice extends StatelessWidget {
  const ShiftsFailedNotice({super.key, required this.onRetry});
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFF2B866)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.cloud_off_rounded, color: Color(0xFFB26A00)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'La lista de turnos no cargó. Las alertas y el resto del panel sí están al día.',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(0, 44))),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Volver a cargar'),
                ),
              ],
            ),
          ),
        ],
      ),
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
  late Future<List<AShift>> _history = _load();

  Future<List<AShift>> _load() =>
      loadShiftLog(before: todayStartUtc(), companyId: widget.d.companyId, guardId: widget.guardId);

  @override
  Widget build(BuildContext context) {
    const title = Text('Bitácora de turnos ($kShiftHistoryDays días)', style: TextStyle(fontWeight: FontWeight.w700));
    return FutureBuilder<List<AShift>>(
      future: _history,
      builder: (context, snap) {
        if (snap.hasError || widget.d.shiftsFailed) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              const SizedBox(height: 8),
              ShiftsFailedNotice(onRetry: () async => setState(() => _history = _load())),
            ],
          );
        }
        if (snap.connectionState != ConnectionState.done) {
          return const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              title,
              SizedBox(height: 8),
              Text('Cargando…', style: TextStyle(color: AppColors.muted)),
            ],
          );
        }
        return _body(context, title, snap.data ?? const []);
      },
    );
  }

  Widget _body(BuildContext context, Widget title, List<AShift> history) {
    final d = widget.d;
    final now = DateTime.now().toUtc();
    // Los de hoy vienen con el panel; los de días pasados, de la consulta de arriba.
    final past = [...d.shiftsOf(widget.guardId), ...history]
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
        title,
        const SizedBox(height: 8),
        if (past.isEmpty)
          const Text('Sin turnos registrados.',
              style: TextStyle(color: AppColors.muted))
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
            if (x.doubleShift) row('Turno doble', 'Venía del turno anterior en el mismo puesto'),
            row('Alertas', '${x.flags}'),
            if (x.notes != null && x.notes!.isNotEmpty) row('Notas', x.notes!),
            if (x.status == 'cubierto' || x.status == 'cubierto_camino') ...[
              row('Cubierto por', x.coveredBy ?? 'Sin nombre'),
              row('Estado', x.status == 'cubierto_camino'
                  ? 'En camino: aún no marca "Llegué al sitio"'
                  : (x.coverArrivedAt != null ? 'En el sitio desde ${fmtTime(x.coverArrivedAt!)} (GPS dentro del sitio)' : 'Cubierto')),
              if (x.coveredFrom != null) row('Desde', fmtTime(x.coveredFrom!)),
              if (x.coverNote != null && x.coverNote!.isNotEmpty) row('Motivo', x.coverNote!),
            ],
            if (x.arrivedAt != null) ShiftFacePhoto(shiftId: x.id),
            const SizedBox(height: 16),
            if (x.arrivedAt != null && !x.cancelled)
              ShiftClosureSection(
                shiftId: x.id,
                siteId: x.siteId,
                guardId: x.guardId,
                guardName: d.guardName(x.guardId),
                startsAt: x.startsAt,
                endsAt: x.endsAt,
                doubleShift: x.doubleShift,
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
            if (!x.cancelled &&
                x.endsAt.isAfter(DateTime.now().toUtc()) &&
                const {'programado', 'por_iniciar', 'sin_llegada', 'ausente', 'a_tiempo', 'tarde', 'reloj_revisar', 'cubierto_camino'}.contains(x.status)) ...[
              OutlinedButton.icon(
                style: smallOutline(),
                onPressed: () async {
                  final done = await showCoverDialog(sheetCtx,
                      shiftId: x.id, guardName: d.guardName(x.guardId), startsAt: x.startsAt.toLocal());
                  if (done) {
                    await reload();
                    if (sheetCtx.mounted) Navigator.of(sheetCtx).pop();
                  }
                },
                icon: const Icon(Icons.swap_horiz_rounded),
                label: const Text('Cubrir turno'),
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

/// Cierra la falta de un turno ausente: justificada o falta del guarda, con nota. Cierra el aviso
/// "no ha iniciado su turno" y queda en el historial del guarda.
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
                toast(ctx, 'Escribe la nota: por qué se cierra así.');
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
    if (context.mounted) toast(context, 'Falta cerrada. Quedó en el historial.');
    return true;
  } catch (_) {
    if (context.mounted) toast(context, 'No se pudo cerrar la falta. Revisa tu conexión.');
    return null;
  }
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
      setState(() => _error = 'Elige el guarda y el sitio.');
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
                    helperText: 'Crea el mismo turno en días seguidos',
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
