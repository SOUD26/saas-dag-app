import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import '../../util/run_once.dart';
import '../../util/saves.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel, smallBtn, smallOutline;
import '../admin/shift_form.dart' show ShiftSeed, showSeededShiftDialog;
import '../guard/readers.dart' show fmtPlate;
import '../supervisor/shift_cover.dart' show serverSays;
import 'alert_chat.dart' show openAlertChat;

/// "Registros por revisar" (docs/disenos/aplicar-lo-que-no-entro.md): lo que alguien anotó sin internet y la base no aceptó. Es una sola
/// pantalla para el supervisor y la administración. Quién ve, aplica o descarta, y qué hay que corregir, lo contesta el servidor: aquí solo se pinta.

/// Uno de la lista (`notes_to_review`).
class ReviewNote {
  ReviewNote(this.row);
  final Map<String, dynamic> row;

  String get id => row['id'] as String;
  String get kind => '${row['kind']}';
  String get person => (row['person'] as String?) ?? 'Sin nombre';
  String get firstName => person.split(' ').first;
  String? get siteId => row['site_id'] as String?;
  String? get site => row['site'] as String?;
  bool get canApply => row['can_apply'] == true;
  bool get canLeave => row['can_leave'] == true;
  bool get canLoadShift => row['can_load_shift'] == true;
  bool get sure => row['sure'] == true;
  bool get resolved => row['resolved_at'] != null;
  bool get applied => row['applied'] == true;
  bool get unassigned => row['unassigned'] == true;
  String? get caseId => row['case_id'] as String?;
  Map get data => (row['data'] as Map?) ?? const {};

  static DateTime? _at(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
  DateTime get said => _at(row['said_at'])!;
  DateTime get at => (sure ? _at(row['at']) : null) ?? said;

  /// El puesto en que lo deja al entrar, y el que deja libre.
  String? get takes => kind == 'rotate' || kind == 'handover' && data['kind'] == 'reception' ? data['post'] as String? : null;
  String? get frees => kind == 'handover' && data['kind'] == 'delivery' ? data['post'] as String? : null;

  /// Lo de una misma persona en un mismo sitio va junto.
  String get group => '${row['company_id']} ${row['person_id']} $siteId';

  String get what {
    final post = data['post'] as String?, who = data['name'] as String?, plate = data['plate'] as String?;
    final visit = [if ((plate ?? '').isNotEmpty) fmtPlate(plate), if ((who ?? '').isNotEmpty) who].join(', ');
    String of(String what, String? detail) => (detail ?? '').isEmpty ? what : '$what de $detail';
    return switch (kind) {
      'verification' => data['kind'] == 'shift_start' ? 'Inicio de turno' : 'Verificación',
      'handover' => of(data['kind'] == 'delivery' ? 'Entrega' : 'Recepción', post),
      'rotate' => post == null ? 'Cambio de puesto' : 'Cambio al puesto $post',
      'entry' || 'gate_entry' => of('Ingreso', visit),
      'exit' || 'gate_exit' => of('Salida', visit),
      'log' => 'Novedad',
      'incident' => 'Informe de incidente',
      'evidence' => 'Ubicación de un registro',
      'patrol_scan' => 'Punto de ronda',
      'report_cannot' => 'No pudo tomar una foto',
      'alert_reply' => 'Respuesta al supervisor',
      'fault_reply' => 'Su versión de una falta',
      'return_answer' => 'Respuesta a "¿Qué pasó?"',
      'consequence_answer' => 'Respuesta a una consecuencia',
      'clock_jump' => 'Cambio de la hora del teléfono',
      'photo' || 'gate_photo' => 'Foto del documento de una visita',
      'log_photo' => 'Foto de una novedad',
      'verif_photo' => 'Foto del inicio de turno',
      'report' => 'Foto pedida',
      'patrol_photo' => 'Foto de ronda',
      'cover_arrive' => 'Llegada a cubrir',
      'cover_cant' => 'Aviso de que no puede llegar a cubrir',
      'cover_delay' => 'Aviso de que se atrasa',
      'cover_photo' => 'Foto de la llegada a cubrir',
      'cover_off_close' => 'Cerrar el aviso "Ya no vaya"',
      'no_entry' => 'Aviso de que llegó y no pudo recibir',
      _ => 'Registro',
    };
  }

  /// "Lo aplicó Sahir a las 6:40 PM." o "Josselyn lo dejó sin aplicar a las 6:40 PM: motivo."
  String get howItEnded {
    final when = fmtAt(_at(row['resolved_at'])!), by = (row['resolved_by'] as String?) ?? 'la administración';
    if (!applied) return '$by lo dejó sin aplicar $when. Motivo: ${row['resolved_why']}';
    final before = row['resolved_why'] as String?; // si antes lo habían dejado sin aplicar: quién, cuándo y por qué
    return '${row['resolved_same'] == true ? 'Lo aplicó $by, la misma persona que lo anotó, $when.' : 'Lo aplicó $by $when.'}${before == null ? '' : ' $before'}';
  }
}

Future<List<ReviewNote>> loadReviewNotes({String? siteId, String? shiftId, String? companyId, bool done = false}) async {
  final r = await runOnce(supabase.rpc('notes_to_review', params: {'p_site': siteId, 'p_shift': shiftId, 'p_done': done, 'p_company': companyId}));
  return [for (final x in (r as List? ?? const [])) ReviewNote(Map<String, dynamic>.from(x as Map))];
}

/// Por qué se dejó de aplicar antes de terminar.
enum ApplyStop {
  offline('Se cortó la conexión.', 'Toque Aplicar otra vez.'),
  busy('El sistema está ocupado.', 'Toque Aplicar en un minuto.'),
  silent('El sistema no contestó.', 'Toque Aplicar otra vez.');

  const ApplyStop(this.why, this.next);
  final String why, next;
}

/// Lo que pasó al tocar "Aplicar", y cómo se le cuenta a la persona.
class ApplyResult {
  int total = 0, entered = 0;
  final List<String> said = []; // lo que contestó el servidor de los que no entraron
  final List<String> already = []; // otra persona se adelantó
  ApplyStop? stop;
  String? stillAt; // se cortó con el cambio adentro y sin su entrega: sale en un puesto que ya dejó

  String text(String who) {
    final left = total - entered - already.length;
    final got = entered == 0 ? '' : ' ${entered == 1 ? 'Entró 1' : 'Entraron $entered'}; ${left == 1 ? 'el que falta sigue' : 'los demás siguen'} en la lista.';
    final s = stop;
    if (s != null && stillAt != null) return '${s.why} Falta aplicar su entrega de $stillAt. Hasta entonces $who sale en ese puesto, aunque ya se fue. ${s.next}';
    if (s != null) {
      return entered == 0
          ? '${s.why} No se perdió nada: ${total == 1 ? 'el registro sigue' : 'los registros siguen'} en la lista. ${s.next}'
          : '${s.why}$got ${s.next}';
    }
    if (left == 0 && entered == 0) return already.last;
    if (left == 0) return total == 1 ? 'Listo. El registro de $who ya está guardado.' : 'Listo. Los $total registros de $who ya están guardados.';
    if (entered == 0) return '${left == 1 ? 'Todavía no puede entrar' : 'Todavía no pueden entrar'}. ${said.first}';
    return '${entered == 1 ? 'Entró 1' : 'Entraron $entered'} de $total. ${left == 1 ? 'El que falta sigue en la lista con su motivo.' : 'Los que faltan siguen en la lista con su motivo.'}';
  }
}

/// Los aplica de uno en uno, en el orden en que se hicieron: la entrega necesita que antes entre la recepción. Uno que no entra no frena a los demás.
/// Sin lugar o sin respuesta, repite ese mismo hasta 3 veces; repetir no duplica, lo frena el servidor.
Future<ApplyResult> applyNotes(List<ReviewNote> notes, {void Function(int done)? onStep}) async {
  final out = ApplyResult()..total = notes.length;
  String? at; // el puesto en que lo dejó lo que ya entró
  ApplyResult cut(ApplyStop stop, int i) => out
    ..stop = stop
    ..stillAt = at != null && notes.skip(i).any((n) => n.frees == at) ? at : null;
  for (final (i, n) in notes.indexed) {
    onStep?.call(i);
    for (var retry = 0;; retry++) {
      var wait = 5;
      ApplyStop stop;
      try {
        final r = (await runOnce(supabase.rpc('note_apply', params: {'p_id': n.id}))) as Map;
        if (r['answer'] != 'otra_vez') {
          switch (r['answer']) {
            case 'aplicada':
              out.entered++;
              at = n.takes ?? (n.frees == at ? null : at);
            case 'ya':
              out.already.add('${r['message']}');
            default:
              out.said.add('${r['message']}');
          }
          break;
        }
        wait = (r['wait_s'] as num?)?.toInt() ?? wait;
        stop = ApplyStop.busy;
      } on PostgrestException catch (e) {
        // Ya no le toca (le quitaron el sitio): no se arregla repitiendo.
        if (e.code == '42501') {
          out.said.add(e.message);
          break;
        }
        stop = ApplyStop.silent;
      } catch (_) {
        stop = ApplyStop.offline;
      }
      if (retry == 3) return cut(stop, i);
      await Future<void>.delayed(Duration(seconds: wait));
    }
  }
  return out;
}

Future<void> openNotesReview(BuildContext context, {String? siteId, String? siteName, String? companyId}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => NotesReviewPage(siteId: siteId, siteName: siteName, companyId: companyId)));

/// La fila del inicio, solo si hay alguno. El número se pide al abrir el inicio y al volver de la lista, nunca en la recarga de cada pocos segundos.
class NotesReviewRow extends StatefulWidget {
  const NotesReviewRow({super.key, this.companyId});
  final String? companyId;

  @override
  State<NotesReviewRow> createState() => _NotesReviewRowState();
}

class _NotesReviewRowState extends State<NotesReviewRow> {
  final LoadState _state = LoadState();
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final n = await runOnce(supabase.rpc('notes_review_count', params: {'p_company': widget.companyId}));
      if (mounted) setState(() => [_n = (n as num?)?.toInt() ?? 0, _state.ok()]);
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_state.failed) {
      return Padding(padding: const EdgeInsets.only(bottom: 12), child: StaleStrip.card(since: _state.at, what: 'registros por revisar', onRetry: _load));
    }
    if (_n == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Panel(
        onTap: () async {
          await openNotesReview(context, companyId: widget.companyId);
          if (mounted) await _load();
        },
        child: Row(children: [
          const Icon(Icons.fact_check_outlined, color: AppColors.navy),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Registros por revisar: $_n', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const Text('Se anotaron sin internet y el sistema no los aceptó', style: TextStyle(fontSize: 14, color: AppColors.muted)),
            ]),
          ),
          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
        ]),
      ),
    );
  }
}

/// En el aviso "No se guardó": lleva a la lista de ese sitio, solo si ahí hay algo de esa persona.
class NotesReviewButton extends StatefulWidget {
  const NotesReviewButton({super.key, required this.alert, required this.onDone});
  final Map<String, dynamic> alert;
  final Future<void> Function() onDone;

  static bool on(Map<String, dynamic>? a) => a?['kind'] == 'registro_no_guardado' && a?['site_id'] is String;

  @override
  State<NotesReviewButton> createState() => _NotesReviewButtonState();
}

class _NotesReviewButtonState extends State<NotesReviewButton> {
  final LoadState _state = LoadState();
  bool _any = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await loadReviewNotes(siteId: widget.alert['site_id'] as String);
      if (mounted) setState(() => [_any = r.any((n) => n.row['person_id'] == widget.alert['guard_id']), _state.ok()]);
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_state.failed) {
      return Padding(padding: const EdgeInsets.only(bottom: 8), child: StaleStrip.card(since: _state.at, what: 'registros por revisar', onRetry: _load));
    }
    if (!_any) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FilledButton.icon(
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        onPressed: () async {
          await openNotesReview(context, siteId: widget.alert['site_id'] as String, siteName: (widget.alert['sites'] as Map?)?['name'] as String?);
          await _load();
          await widget.onDone();
        },
        icon: const Icon(Icons.fact_check_outlined),
        label: const Text('Ver y aplicar'),
      ),
    );
  }
}

/// En el detalle del turno: que se inició sin tenerlo asignado y quién lo aplicó. Quién la ve lo decide el servidor.
class ShiftUnassignedMark extends StatefulWidget {
  const ShiftUnassignedMark({super.key, required this.shiftId});
  final String shiftId;

  @override
  State<ShiftUnassignedMark> createState() => _ShiftUnassignedMarkState();
}

class _ShiftUnassignedMarkState extends State<ShiftUnassignedMark> {
  final LoadState _state = LoadState();
  List<ReviewNote> _notes = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await loadReviewNotes(shiftId: widget.shiftId);
      if (mounted) setState(() => [_notes = [for (final n in r) if (n.unassigned && n.kind == 'verification') n], _state.ok()]);
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) => _state.failed
      ? StaleStrip.card(since: _state.at, what: 'inicio sin asignación', onRetry: _load)
      : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final n in _notes)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('Inicio sin asignación. ${n.resolved ? n.howItEnded : 'Está en "Registros por revisar".'}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
        ]);
}

class NotesReviewPage extends StatefulWidget {
  const NotesReviewPage({super.key, this.siteId, this.siteName, this.companyId});
  final String? siteId, siteName, companyId;

  @override
  State<NotesReviewPage> createState() => _NotesReviewPageState();
}

class _NotesReviewPageState extends State<NotesReviewPage> {
  final LoadState _state = LoadState();
  List<ReviewNote> _notes = const [];
  bool _done = false; // "Resueltos"
  String? _busy; // el grupo que se está aplicando
  int _step = 0;
  String? _said;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final done = _done;
    try {
      final r = await loadReviewNotes(siteId: widget.siteId, companyId: widget.companyId, done: done);
      if (mounted && done == _done) setState(() => [_notes = r, _state.ok()]);
    } catch (_) {
      if (mounted && done == _done) setState(_state.fail);
    }
  }

  void _show(bool done) {
    setState(() {
      _done = done;
      _said = null;
      _notes = const [];
      _state.reset();
    });
    _load();
  }

  Future<void> _apply(String group, List<ReviewNote> notes) async {
    final who = notes.first.firstName, n = notes.length;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(n == 1 ? 'Aplicar el registro' : 'Aplicar los $n registros'),
        content: Text('${n == 1 ? 'Va a entrar 1 registro' : 'Van a entrar $n registros'} a nombre de $who, con su hora. '
            'Va a quedar anotado que ${n == 1 ? 'lo' : 'los'} aplicó usted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          FilledButton(style: smallBtn(), onPressed: () => Navigator.pop(ctx, true), child: const Text('Aplicar')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => [_busy = group, _step = 0, _said = null]);
    // Un solo aviso al panel, al terminar.
    final r = await Saves.group(() => applyNotes(notes, onStep: (i) {
          if (mounted) setState(() => _step = i);
        }));
    if (!mounted) return;
    setState(() => [_busy = null, _said = r.text(who)]);
    await _load();
  }

  Future<void> _leave(ReviewNote n) async {
    final said = await showDialog<String>(context: context, builder: (_) => _LeaveDialog(note: n));
    if (said == null || !mounted) return;
    setState(() => _said = said);
    await _load();
  }

  Future<void> _loadShift(ReviewNote n) async {
    await showSeededShiftDialog(
        context,
        ShiftSeed(companyId: '${n.row['company_id']}', guardId: '${n.row['person_id']}', guard: n.person, siteId: n.siteId!, site: n.site ?? 'Sitio', at: n.at),
        _load);
  }

  @override
  Widget build(BuildContext context) {
    final groups = <String, List<ReviewNote>>{};
    for (final n in _notes) {
      groups.putIfAbsent(n.group, () => []).add(n);
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.siteName == null ? 'Registros por revisar' : 'Por revisar en ${widget.siteName}')),
      body: LayoutBuilder(builder: (context, c) {
        final side = ((c.maxWidth - 720) / 2).clamp(16.0, double.infinity);
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(side, 16, side, 48),
            children: [
              SegmentedButton<bool>(
                segments: const [ButtonSegment(value: false, label: Text('Por revisar')), ButtonSegment(value: true, label: Text('Resueltos'))],
                selected: {_done},
                showSelectedIcon: false,
                onSelectionChanged: _busy != null ? null : (s) => _show(s.first),
              ),
              const SizedBox(height: 12),
              if (!_done) const Text('Corrija la causa y toque Aplicar. Entran con la hora en que se hicieron.', style: TextStyle(color: AppColors.muted)),
              if (_said != null) ...[
                const SizedBox(height: 12),
                Panel(child: Text(_said!, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
              ],
              const SizedBox(height: 12),
              LoadGate.card(
                load: _state,
                onRetry: _load,
                builder: (_) => groups.isEmpty
                    ? (_state.good ? EmptyState(Icons.fact_check_outlined, _done ? 'Todavía no hay registros resueltos.' : 'No hay registros por revisar.') : const SizedBox.shrink())
                    : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final g in groups.entries) _group(g.key, g.value)]),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _group(String key, List<ReviewNote> notes) {
    final first = notes.first, times = [for (final n in notes) n.at]..sort();
    final can = [for (final n in notes) if (n.canApply && !n.resolved) n];
    final hours = times.first == times.last ? fmtAt(times.first) : 'de ${fmtSpan(times.first, times.last, day: fmtDayName(times.first) != null)}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${first.firstName} ${first.site == null ? 'sin sitio' : 'en ${first.site}'}. ${notes.length} registro${notes.length == 1 ? '' : 's'}, $hours',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          for (final n in notes) ...[const Divider(height: 24), _note(n)],
          if (!_done && can.isNotEmpty) ...[
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _busy != null ? null : () => _apply(key, can),
              child: Text(_busy == key ? 'Aplicando ${_step + 1} de ${can.length}…' : (can.length == 1 ? 'Aplicar' : 'Aplicar los ${can.length}')),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _note(ReviewNote n) {
    const small = TextStyle(fontSize: 14, color: AppColors.muted);
    Widget line(String s, [TextStyle style = small]) => Padding(padding: const EdgeInsets.only(top: 4), child: Text(s, style: style));
    final why = n.row['why'] as String?, fix = n.row['fix'] as String?, text = n.data['text'] as String?, by = n.row['delivered_by'] as String?;
    final arrived = ReviewNote._at(n.row['arrived_at']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${n.what}, ${fmtWhen(n.at)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      if ((text ?? '').isNotEmpty) line('"$text"', const TextStyle(fontSize: 15)),
      if (n.row['has_photo'] == true) line('Con foto.'),
      if (!n.sure) line('Su teléfono marcaba ${fmtAt(n.said).replaceFirst('a las', 'las')}, sin comprobar.${arrived == null ? '' : ' Llegó al sistema ${fmtAt(arrived)}.'}'),
      if (by != null) line('Lo entregó $by desde el mismo teléfono.'),
      if (n.resolved) ...[
        if (n.unassigned) line('Inicio sin asignación.', const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
        line(n.howItEnded, const TextStyle(fontSize: 15)),
      ],
      if (!n.applied && why != null) line('No entró. $why', const TextStyle(fontSize: 15)),
      if (!n.applied && fix != null) line(fix, const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
      Wrap(spacing: 10, runSpacing: 4, children: [
        if (n.canLoadShift && n.siteId != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(style: smallOutline(), onPressed: _busy != null ? null : () => _loadShift(n), child: const Text('Cargar su turno')),
          ),
        if (n.canLeave)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: TextButton(onPressed: _busy != null ? null : () => _leave(n), child: const Text('Dejarlo sin aplicar')),
          ),
        if (n.resolved && n.canApply)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(style: smallOutline(), onPressed: _busy != null ? null : () => _apply(n.id, [n]), child: Text(_busy == n.id ? 'Aplicando…' : 'Aplicar')),
          ),
        if (n.caseId != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(style: smallOutline(), onPressed: () => openAlertChat(context, n.caseId!, onChanged: _load), child: const Text('Ver el caso')),
          ),
      ]),
    ]);
  }
}

/// Pide el motivo y lo manda. Devuelve lo que se le dice a la persona, o nada si canceló.
class _LeaveDialog extends StatefulWidget {
  const _LeaveDialog({required this.note});
  final ReviewNote note;

  @override
  State<_LeaveDialog> createState() => _LeaveDialogState();
}

class _LeaveDialogState extends State<_LeaveDialog> {
  final _why = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _why.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => [_busy = true, _error = null]);
    try {
      final r = (await runOnce(supabase.rpc('note_leave', params: {'p_id': widget.note.id, 'p_why': _why.text}))) as Map;
      if (mounted) Navigator.pop(context, r['answer'] == 'ya' ? '${r['message']}' : 'Quedó sin aplicar. Está en Resueltos, con su motivo.');
    } catch (e) {
      if (mounted) setState(() => [_busy = false, _error = serverSays(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.')]);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Dejarlo sin aplicar'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('No va a contar como hecho. Queda guardado con su motivo y lo puede aplicar después.'),
            const SizedBox(height: 12),
            TextField(controller: _why, maxLength: 300, maxLines: null, decoration: InputDecoration(labelText: 'Por qué no se aplica', errorText: _error, errorMaxLines: 3)),
          ]),
        ),
        actions: [
          TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancelar')),
          FilledButton(style: smallBtn(), onPressed: _busy ? null : _send, child: const Text('Dejar sin aplicar')),
        ],
      );
}
