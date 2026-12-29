import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/alert_card.dart';
import '../../alerts/alert_return.dart';
import '../../alerts/case_watch.dart';
import '../../alerts/fault_person.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show toast, kOk;
import 'alert_chat.dart' show chatTime;
import 'case_rings.dart';
import 'phone_grant_box.dart';
import 'site_data.dart' show kOrange;
import '../../util/run_once.dart';

/// Expediente de una alerta: estado del caso, resultado, registro de cambios y las acciones que
/// le tocan a cada rol (cerrar con resultado, pasar al administrador, reabrir, cambiar resultado).
/// Es la misma pieza en todas las entradas: la conversación del supervisor, de monitoreo y del
/// administrador, y la hoja de la bandeja del administrador.

const faultTypes = <String, String>{
  'late': 'Llegada tarde',
  'unauthorized_break': 'Descanso no autorizado',
  'photo_missing': 'Foto no tomada',
  'round_missed': 'Ronda no hecha',
  'off_site': 'Fuera del sitio',
  'absent': 'Ausencia (no llegó al puesto)',
  'not_received': 'No recibió el puesto',
  'other': 'Otro',
};

String faultLabel(String? t) => faultTypes[t] ?? (t ?? '');

/// Consecuencias de una falta cerrada. Solo son registro: los descuentos al salario son del futuro
/// módulo de planilla.
const consequenceKinds = <String, String>{
  'none': 'Ninguna',
  'verbal': 'Llamada de atención verbal',
  'written': 'Amonestación escrita',
  'damage': 'Daño a equipo registrado',
  'other': 'Otra',
};

String consequenceLabel(String? k) => consequenceKinds[k] ?? (k ?? '');

String consequenceStateLabel(String? s) {
  switch (s) {
    case 'notified':
      return 'Notificada al guarda, falta su firma';
    case 'signed':
      return 'Firmada por el guarda';
    case 'disagreed':
      return 'El guarda no está de acuerdo';
    case 'no_action':
      return 'Sin consecuencia';
    default:
      return 'Por decidir';
  }
}

Color consequenceStateColor(String? s) {
  switch (s) {
    case 'signed':
      return kOk;
    case 'disagreed':
      return AppColors.danger;
    case 'no_action':
      return AppColors.muted;
    default:
      return kOrange;
  }
}

String caseNoLabel(Object? n) => n == null ? '' : 'Caso #$n';

String roleLabel(String? r) {
  switch (r) {
    case 'supervisor':
      return 'Supervisor';
    case 'monitor':
      return 'Monitoreo';
    case 'admin':
      return 'Administración';
    case 'guard':
      return 'Guarda';
    case 'system':
      return 'Sistema';
    case 'staff':
      return 'Supervisión';
    default:
      return 'Anterior';
  }
}

/// Con qué papel actúa quien mira en ESTA alerta: 'admin' | 'supervisor' | 'monitor' | otro. Lo contesta la base
/// (`public.alert_view_role`, un dato más de la alerta) con la misma función con que decide al responder, pasar o cerrar.
/// No se deduce del rol de la cuenta: quien cubre monitoreo es supervisor en sus sitios y monitoreo en los demás.
String alertRole(Map<String, dynamic>? a) => (a?['alert_view_role'] as String?) ?? 'other';

String _err(Object e) => e is PostgrestException ? e.message : 'revise su conexión';

/// Por qué no se abrió el caso. 22023 lo escribe el servidor para la persona: qué pasó y qué hacer. Lo demás es un texto técnico.
String _openCaseError(Object e) => e is PostgrestException && e.code == '22023' ? e.message : 'No se pudo abrir el caso. Intente de nuevo.';

class _CloseResult {
  _CloseResult(this.outcome, this.fault, this.note, this.who, this.seen);
  final String outcome; // justified | fault
  final String? fault;
  final String note;

  /// De quién es la falta que se vio en el cuadro. El servidor no la guarda si ya es de otra persona.
  final ({String id, String name})? who;

  /// La posible falta que el cuadro mostraba, o `none` si decía que nadie faltó. No es lo que se eligió: el servidor la
  /// compara con la de ese momento, y si ya es otra no guarda.
  final String? seen;
}

/// Cuadro para decidir un caso: qué pasó según los registros, el resultado y la nota. Devuelve null si se cancela.
///
/// Pregunta al abrirse de quién es la posible falta, para no decidir con lo que la pantalla traía de antes. No marca
/// ningún resultado, salvo [picked]: el que la persona ya eligió con el botón que abrió el cuadro.
class _CloseDialog extends StatefulWidget {
  const _CloseDialog({required this.alertId, required this.title, this.closed = false, this.reasonLabel, this.picked, this.fault, this.warning});
  final String alertId;
  final String title;

  /// El caso ya está cerrado y se corrige su resultado.
  final bool closed;
  final String? reasonLabel, picked, fault, warning;

  @override
  State<_CloseDialog> createState() => _CloseDialogState();
}

class _CloseDialogState extends State<_CloseDialog> {
  final _note = TextEditingController();
  FaultPerson? _person;
  bool _asking = true, _failed = false;
  late String? _outcome = widget.picked;
  late String? _fault = widget.fault;
  String? _error;

  ({String id, String name})? get _who => _person?.who(closed: widget.closed);

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _ask() async {
    setState(() => _asking = true);
    FaultPerson? p;
    var failed = false;
    try {
      p = await FaultPerson.load(widget.alertId);
    } catch (_) {
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _asking = false;
      _failed = failed;
      if (failed) return;
      _person = p;
      _fault = p?.fault ?? _fault;
    });
  }

  void _save() {
    String? error;
    if (_outcome == null) {
      error = 'Elija un resultado.';
    } else if (_outcome == 'fault' && _fault == null) {
      error = 'Elija el tipo de falta.';
    } else if (_note.text.trim().length < 3) {
      error = 'Escriba la nota.';
    }
    if (error != null) return setState(() => _error = error);
    final fault = _outcome == 'fault';
    Navigator.pop(context, _CloseResult(_outcome!, fault ? _fault : null, _note.text.trim(), fault ? _who : null,
        fault ? _person?.fault ?? 'none' : null));
  }

  @override
  Widget build(BuildContext context) {
    final p = _person;
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (widget.warning != null)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(10)),
              child: Text(widget.warning!, style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          if (_failed) ...[
            const Text('No se pudo saber de quién es la posible falta. Puede cerrarlo como justificada; para registrar una falta, revise la señal y toque Reintentar.',
                style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: _asking ? null : _ask, child: Text(_asking ? 'Buscando…' : 'Reintentar')),
            ),
          ] else if (p != null)
            FaultWhy(p),
          FaultChoice(
            outcome: _outcome,
            name: _who?.name,
            blocked: _asking
                ? 'Buscando de quién es la posible falta…'
                : _failed
                    ? 'No disponible hasta saber de quién es.'
                    : null,
            onChanged: (v) => setState(() {
              _outcome = v;
              _error = null;
            }),
          ),
          if (_outcome == 'fault')
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 4),
              child: DropdownButtonFormField<String>(
                initialValue: _fault,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Tipo de falta'),
                items: [for (final e in faultTypes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => _fault = v),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _note,
            maxLines: 3,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: widget.reasonLabel ?? 'Nota (obligatoria): qué pasó y por qué se cierra así'),
          ),
          if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        FilledButton(onPressed: _save, child: const Text('Guardar')),
      ],
    );
  }
}

/// Hoja para escribir un motivo. Devuelve null si se cancela.
Future<String?> _reasonDialog(BuildContext context, String title, String label) {
  final c = TextEditingController();
  String? error;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: c,
            autofocus: true,
            maxLines: 3,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: label),
          ),
          if (error != null) Text(error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (c.text.trim().length < 3) return setS(() => error = 'Escriba el motivo.');
              Navigator.pop(ctx, c.text.trim());
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  ).whenComplete(c.dispose);
}

Future<bool> _call(BuildContext context, String fn, Map<String, dynamic> params, String ok) async {
  try {
    await supabase.rpc(fn, params: params);
    if (context.mounted) toast(context, ok);
    return true;
  } catch (e) {
    // El servidor ya lo dice entero cuando la falta cambió de persona.
    final why = _err(e);
    if (context.mounted) toast(context, why.startsWith('No se guardó') ? why : 'No se guardó: $why');
    return false;
  }
}

/// Cerrar el caso con resultado. Devuelve true si quedó cerrado.
Future<bool> closeCaseFlow(BuildContext context, String alertId,
    {String title = 'Cerrar el caso', String? picked, String? reasonLabel, String? warning}) async {
  final r = await showDialog<_CloseResult>(
      context: context,
      builder: (_) => _CloseDialog(alertId: alertId, title: title, picked: picked, reasonLabel: reasonLabel, warning: warning));
  if (r == null || !context.mounted) return false;
  return _call(context, 'case_close',
      {'p_alert_id': alertId, 'p_outcome': r.outcome, 'p_fault_type': r.fault, 'p_note': r.note, 'p_guard_id': r.who?.id, 'p_seen_fault': r.seen},
      r.who == null ? 'Caso cerrado como justificado.' : 'Falta registrada en el historial de ${r.who!.name}. Ya le avisamos.');
}

Future<bool> escalateCaseFlow(BuildContext context, String alertId) async {
  final note = await _reasonDialog(context, 'Pasar al administrador', 'Nota para el administrador (obligatoria)');
  if (note == null || !context.mounted) return false;
  return _call(context, 'case_escalate', {'p_alert_id': alertId, 'p_note': note}, 'Pasó al administrador. Ya le avisamos.');
}

Future<bool> reopenCaseFlow(BuildContext context, String alertId) async {
  final reason = await _reasonDialog(context, 'Reabrir el caso', 'Por qué lo reabre (queda registrado)');
  if (reason == null || !context.mounted) return false;
  return _call(context, 'case_reopen', {'p_alert_id': alertId, 'p_reason': reason}, 'Caso reabierto. Queda registrado.');
}

Future<bool> changeCaseFlow(BuildContext context, String alertId, {String? fault}) async {
  final r = await showDialog<_CloseResult>(
      context: context,
      builder: (_) => _CloseDialog(
          alertId: alertId,
          title: 'Cambiar el resultado',
          closed: true,
          reasonLabel: 'Por qué lo cambia (obligatorio, queda registrado)',
          fault: fault));
  if (r == null || !context.mounted) return false;
  return _call(
      context,
      'case_change',
      {
        'p_alert_id': alertId,
        'p_outcome': r.outcome,
        'p_fault_type': r.fault,
        'p_note': null,
        'p_reason': r.note,
        'p_guard_id': r.who?.id,
        'p_seen_fault': r.seen,
      },
      'Resultado cambiado. Queda registrado quién y por qué.');
}

class _ConsResult {
  _ConsResult(this.kind, this.note, this.desc, this.amount, this.minutes);
  final String kind;
  final String note;
  final String? desc;
  final num? amount;
  final int? minutes;
}

Future<_ConsResult?> _consDialog(BuildContext context, {String? initialKind, String title = 'Consecuencia del caso'}) {
  final note = TextEditingController();
  final desc = TextEditingController();
  final amount = TextEditingController();
  final minutes = TextEditingController();
  String? kind = initialKind;
  String? error;
  return showDialog<_ConsResult>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Solo se registra. El guarda la verá en su app y la firmará o dejará su versión. '
                'No descuenta nada del salario.',
                style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 6),
            for (final e in consequenceKinds.entries)
              RadioListTile<String>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: e.key,
                groupValue: kind,
                onChanged: (v) => setS(() => kind = v),
                title: Text(e.value, style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            if (kind == 'damage') ...[
              TextField(
                controller: desc,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Qué equipo y qué daño'),
              ),
              TextField(
                controller: amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Monto estimado (solo registro)'),
              ),
            ],
            if (kind != null && kind != 'none')
              TextField(
                controller: minutes,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Minutos que faltó (opcional, para la planilla futura)'),
              ),
            const SizedBox(height: 8),
            TextField(
              controller: note,
              maxLines: 3,
              maxLength: 400,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Nota (obligatoria): por qué esta consecuencia'),
            ),
            if (error != null) Text(error!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(
            onPressed: () {
              if (kind == null) return setS(() => error = 'Elija la consecuencia.');
              if (note.text.trim().length < 3) return setS(() => error = 'Escriba la nota.');
              num? amt;
              if (kind == 'damage') {
                if (desc.text.trim().length < 3) return setS(() => error = 'Describa el equipo y el daño.');
                amt = num.tryParse(amount.text.trim().replaceAll(',', '.'));
                if (amt == null || amt < 0) return setS(() => error = 'Escriba el monto estimado.');
              }
              final mins = minutes.text.trim().isEmpty ? null : int.tryParse(minutes.text.trim());
              if (minutes.text.trim().isNotEmpty && (mins == null || mins < 0)) {
                return setS(() => error = 'Los minutos deben ser un número.');
              }
              Navigator.pop(ctx, _ConsResult(kind!, note.text.trim(), kind == 'damage' ? desc.text.trim() : null, amt, kind == 'none' ? null : mins));
            },
            child: const Text('Guardar'),
          ),
        ],
      ),
    ),
  ).whenComplete(() {
    note.dispose();
    desc.dispose();
    amount.dispose();
    minutes.dispose();
  });
}

Future<bool> consequenceFlow(BuildContext context, String alertId, {String? initialKind, bool change = false}) async {
  final r = await _consDialog(context, initialKind: initialKind, title: change ? 'Cambiar la consecuencia' : 'Consecuencia del caso');
  if (r == null || !context.mounted) return false;
  return _call(
      context,
      'case_consequence_set',
      {
        'p_alert_id': alertId,
        'p_kind': r.kind,
        'p_note': r.note,
        'p_damage_description': r.desc,
        'p_damage_amount': r.amount,
        'p_missing_minutes': r.minutes,
      },
      r.kind == 'none' ? 'Registrado: sin consecuencia.' : 'Consecuencia registrada. Ya le avisamos al guarda.');
}

class CasePanel extends StatefulWidget {
  const CasePanel({super.key, required this.alertId, this.onChanged, this.onReturn});
  final String alertId;

  /// La causa terminó sola (o ya no): quien muestra el título pone la duración, la etiqueta y el veredicto
  /// ([AlertReturnCard]) arriba de todo, antes del expediente.
  ///
  /// `card` es el grupo, color y puesto de ahora: la ficha se abre con lo que tenía la lista y se pone al día con esto.
  final void Function(AlertReturn? back, String caseState, AlertCard card)? onReturn;
  final VoidCallback? onChanged;

  @override
  State<CasePanel> createState() => _CasePanelState();
}

class _CasePanelState extends State<CasePanel> {
  Map<String, dynamic>? _a;
  List<Map<String, dynamic>> _events = [];
  Map<String, dynamic>? _cons;
  List<Map<String, dynamic>> _consEvents = [];
  List<Map<String, dynamic>> _rings = [];
  Map<String, dynamic>? _sms;
  AlertReturn? _return;
  bool _actNow = false; // en pausa: las acciones se abren a mano
  FaultPerson? _person;
  String? _guardName;
  String? _photoUrl;
  String _role = 'other';
  bool _busy = false;

  bool get _seesCons => _role == 'admin' || _role == 'supervisor';
  bool get _seesRings => _seesCons || _role == 'monitor';

  // Lo que se pide aparte. Cada parte conserva lo último que se vio y su hora: si falla, no se vuelve "no hay", y se repite sola.

  /// A quién se avisó cada vez que sonó: lo ve quien atiende (el servidor decide por la alerta).
  late final CasePart _ringsPart = CasePart(
    stamped: true,
    about: () => _seesRings ? 'avisos' : null,
    ask: () async {
      final v = await supabase.rpc('alert_rings', params: {'p_alert': widget.alertId}) as List?;
      return PartAnswer(() => _rings = [for (final e in v ?? const []) Map<String, dynamic>.from(e as Map)]);
    },
  );

  /// Pánico: a cuántos se les confirmó el SMS que mandó el teléfono (lo dice el teléfono; null = no mandó).
  late final CasePart _smsPart = CasePart(
    stamped: true,
    about: () => _seesRings && _a?['source'] == 'panic' ? _a!['source_id'] : null,
    ask: () async {
      final v = await supabase
          .from('panic_events')
          .select('sms_total, sms_confirmed, sms_sending, sms_missing, sms_unknown, sms_told_at')
          .eq('id', _a!['source_id'] as Object)
          .maybeSingle();
      return PartAnswer(() => _sms = v);
    },
  );

  /// Alerta de presencia: si la causa terminó sola, cuánto duró y qué dijeron el guarda y su teléfono.
  late final CasePart _returnPart = CasePart(
    stamped: true,
    about: () => _a?['source'] == 'presence' ? 'volvió' : null,
    ask: () async {
      final v = await AlertReturn.load(widget.alertId);
      return PartAnswer(() => _return = v);
    },
  );

  late final CasePart _consPart = CasePart(
    stamped: true,
    about: () => _seesCons ? 'consecuencia' : null,
    ask: () async {
      final cF = runOnce(supabase
          .from('case_consequences')
          .select('kind, note, state, damage_description, damage_amount, missing_minutes, guard_comment, decided_name, decided_role, decided_at, answered_at')
          .eq('alert_id', widget.alertId)
          .neq('state', 'void')
          .maybeSingle());
      final eF = runOnce(supabase
          .from('case_consequence_events')
          .select('kind, actor_name, actor_role, consequence_kind, damage_amount, note, created_at')
          .eq('alert_id', widget.alertId)
          .primeroLoMasNuevo('created_at')
          .limit(kHistoryRows));
      await Future.wait<Object?>([cF, eF]);
      final c = await cF, e = await eF;
      return PartAnswer(() {
        _cons = c;
        _consEvents = [for (final x in e.reversed) Map<String, dynamic>.from(x)];
      });
    },
  );

  /// De quién es la posible falta y por qué: solo a quien puede decidir el caso (`private.case_can_act`).
  late final CasePart _faultPart = CasePart(
    stamped: true,
    about: () => _seesRings && (_a?['review_pending'] == true || _a?['case_outcome'] == 'fault') ? 'falta' : null,
    ask: () async {
      final v = await FaultPerson.load(widget.alertId);
      return PartAnswer(() => _person = v);
    },
  );

  /// El nombre lo da una función del servidor, y solo a quien ya puede ver la alerta (monitoreo no abre perfiles).
  late final CasePart _namePart = CasePart(
    about: () => _a?['guard_id'],
    ask: () async {
      final v = await supabase.rpc('alert_guard_name', params: {'p_alert': widget.alertId}) as String?;
      return PartAnswer(() => _guardName = v);
    },
  );

  late final CasePart _photoPart = CasePart(
    about: () => _a?['photo_path'],
    renew: kPhotoLinkRenew,
    ask: () async {
      final v = await supabase.storage
          .from('incident_photos')
          .createSignedUrl(_a!['photo_path'] as String, kPhotoLinkLife.inSeconds)
          .timeout(kPhotoLinkWait);
      return PartAnswer(() => _photoUrl = v);
    },
  );

  late final CaseView _case = CaseView(widget.alertId,
      load: _load, parts: [_returnPart, _ringsPart, _smsPart, _consPart, _faultPart, _namePart, _photoPart], setState: (paint) {
    if (!mounted) return;
    setState(paint);
    // Lo de arriba (título, duración y veredicto) lo pinta quien muestra el expediente.
    final a = _a;
    if (_case.state.at != null && _returnPart.known) {
      widget.onReturn?.call(_return, (a?['case_state'] as String?) ?? 'open', AlertCard.parse(a?['alert_card']));
    }
  });

  @override
  void initState() {
    super.initState();
    _case.open();
  }

  @override
  void dispose() {
    _case.close();
    super.dispose();
  }

  /// La alerta (que dice con qué papel la mira) y la historia del caso, a la vez.
  Future<Paint> _load() async {
    final aF = runOnce(supabase
        .from('alerts')
        .select('id, guard_id, fault_guard_id, case_state, case_outcome, fault_type, case_note, closed_at, closed_name, closed_role, '
            'escalated_at, escalated_name, escalated_auto, suggested_fault, review_pending, attend_state, changed_at, changed_name, '
            'change_reason, reopen_count, alert_admin_only, alert_own_panic, resolved_at, source, source_id, title, detail, created_at, photo_path, case_no, alert_card, alert_view_role')
        .eq('id', widget.alertId)
        .maybeSingle());
    final evF = runOnce(supabase
        .from('alert_case_events')
        .select('kind, actor_name, actor_role, outcome, fault_type, prev_outcome, prev_fault_type, note, created_at')
        .eq('alert_id', widget.alertId)
        .primeroLoMasNuevo('created_at')
        .limit(kHistoryRows));
    await Future.wait<Object?>([aF, evF]);
    final a = await aF, ev = await evF;
    return () {
      // Si el caso cambió de estado, lo que se abrió "sin esperar al guarda" ya no aplica.
      if (_a?['case_state'] != a?['case_state']) _actNow = false;
      _role = alertRole(a);
      _a = a == null ? null : Map<String, dynamic>.from(a);
      _events = [for (final e in ev) Map<String, dynamic>.from(e)];
      if (!_seesRings) _rings = [];
      if (!_seesCons) {
        _cons = null;
        _consEvents = [];
      }
    };
  }

  /// "Reintentar" del aviso que junta varias partes: solo pide las que faltan.
  Widget _partStrip(List<CasePart> parts, String what) {
    final failed = parts.where((p) => p.state.failed).toList();
    return StaleStrip.card(since: failed.first.state.at, what: what, onRetry: () => _case.retry(failed));
  }

  Future<void> _act(Future<bool> Function() f) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await f();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) return;
    await CaseView.acted(widget.alertId);
    widget.onChanged?.call();
  }

  Future<bool> _openCase(BuildContext context) async {
    try {
      // El servidor dice qué pasó: "Se abrió el caso #12." o, si otra persona llegó antes, quién lo abrió y a qué hora.
      final r = (await supabase.rpc('alert_case_open', params: {'p_alert': widget.alertId})) as Map;
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(r['message'] as String), duration: const Duration(seconds: 6)));
      }
      return true;
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_openCaseError(e)), duration: const Duration(seconds: 6)));
      }
      return false;
    }
  }

  String _outcomeText(String? o, String? f) => closedLabel(o, null, fault: 'Falta: ${faultLabel(f)}');

  String _eventText(Map<String, dynamic> e) {
    final who = '${roleLabel(e['actor_role'] as String?)}${e['actor_name'] != null && e['actor_role'] != 'system' ? ' ${e['actor_name']}' : ''}';
    final note = (e['note'] as String?)?.isNotEmpty == true ? ' · "${e['note']}"' : '';
    switch (e['kind']) {
      case 'closed':
        if (e['actor_role'] == 'system' && e['outcome'] != 'fault') return 'Sistema: se cerró sola$note';
        return '$who cerró: ${_outcomeText(e['outcome'] as String?, e['fault_type'] as String?)}$note';
      case 'escalated':
        return '$who lo pasó al administrador$note';
      case 'auto_escalated':
        return 'Sistema: pasó sola a administración$note';
      case 'reopened':
        return '$who reabrió el caso (estaba: ${_outcomeText(e['prev_outcome'] as String?, e['prev_fault_type'] as String?)})$note';
      case 'changed':
        return '$who cambió ${_outcomeText(e['prev_outcome'] as String?, e['prev_fault_type'] as String?)} → ${_outcomeText(e['outcome'] as String?, e['fault_type'] as String?)}$note';
      case 'auto_closed':
        return 'Sistema: cerrado solo$note';
      case 'peer_coming':
        return 'Compañero ${e['actor_name'] ?? ''} dijo "Voy" (va en camino)';
    }
    return '$who$note';
  }

  /// Lo que reportó el guarda (o el detalle de la alerta): siempre arriba del caso, para cualquier rol.
  Widget _report(Map<String, dynamic> a) {
    // Si la señal volvió, el detalle ya lo dice (mejor) el veredicto de arriba: no se repite.
    final detail = _return != null ? '' : (a['detail'] as String?)?.trim() ?? '';
    final hasPhoto = a['photo_path'] != null;
    if (detail.isEmpty && !hasPhoto) return const SizedBox.shrink();
    final byGuard = _guardName != null && (a['source'] == 'other' || a['source'] == 'panic');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFD0D5DD))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(byGuard ? 'Lo que reportó $_guardName' : 'Detalle de la alerta',
            style: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w800, fontSize: 13)),
        const SizedBox(height: 4),
        if (detail.isNotEmpty) Text(detail, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        if (hasPhoto) ...[
          const SizedBox(height: 8),
          if (_photoUrl != null)
            GestureDetector(
              onTap: () => showDialog<void>(
                context: context,
                builder: (ctx) => Dialog(
                  insetPadding: const EdgeInsets.all(12),
                  child: Stack(children: [
                    InteractiveViewer(child: Image.network(_photoUrl!, fit: BoxFit.contain)),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton.filled(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close_rounded)),
                    ),
                  ]),
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.network(_photoUrl!,
                    height: 200,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Text('No se pudo cargar la foto.', style: TextStyle(color: AppColors.muted))),
              ),
            )
          else
            Text(_photoPart.state.failed ? 'Foto adjunta: no se pudo cargar. Se vuelve a intentar solo.' : 'Foto adjunta: cargando…',
                style: const TextStyle(color: AppColors.muted)),
        ],
        const SizedBox(height: 4),
        Text(AlertCard.parse(a['alert_card']).sinceText(DateTime.tryParse('${a['created_at']}')), style: const TextStyle(color: AppColors.muted, fontSize: 13)),
      ]),
    );
  }

  Widget _consequence(Map<String, dynamic> a) {
    final c = _cons;
    final isAdmin = _role == 'admin';
    final st = c?['state'] as String?;
    // Sin saber qué se decidió, no se dice "por decidir" ni se ofrece decidir otra vez.
    final sure = _consPart.state.good && _case.state.good;
    final col = c == null && !sure ? AppColors.muted : consequenceStateColor(st);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: col)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Consecuencia · ${c != null ? consequenceStateLabel(st) : sure ? 'Por decidir' : kNoData}',
            style: TextStyle(color: col, fontWeight: FontWeight.w700, fontSize: 15)),
        if (_consPart.state.failed)
          Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: _partStrip([_consPart], 'consecuencia')),
        if (c == null && sure)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Falta decidir qué pasa con esta falta: llamada verbal, amonestación escrita, daño registrado u otra.',
                style: TextStyle(fontSize: 13)),
          )
        else if (c != null) ...[
          const SizedBox(height: 4),
          Text(consequenceLabel(c['kind'] as String?), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if ((c['damage_description'] as String?)?.isNotEmpty == true)
            Text('Equipo: ${c['damage_description']} · monto estimado ${c['damage_amount']} (solo registro)'),
          if (c['missing_minutes'] != null) Text('Minutos que faltó: ${c['missing_minutes']}'),
          Text('"${c['note']}"'),
          Text('${roleLabel(c['decided_role'] as String?)} ${c['decided_name'] ?? ''} · ${chatTime(c['decided_at'] as String?)}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          if (st == 'signed') Text('Firmada ${chatTime(c['answered_at'] as String?)}', style: const TextStyle(color: kOk, fontWeight: FontWeight.w700)),
          if (st == 'disagreed')
            Text('Versión del guarda: "${c['guard_comment'] ?? ''}"', style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
        ],
        if (sure && (c == null || isAdmin)) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 46), backgroundColor: c == null ? kOrange : null),
            onPressed: _busy
                ? null
                : () => _act(() => consequenceFlow(context, widget.alertId, initialKind: c?['kind'] as String?, change: c != null)),
            icon: const Icon(Icons.rule_rounded),
            label: Text(c == null ? 'Registrar la consecuencia' : 'Cambiar la consecuencia'),
          ),
        ],
        if (_consEvents.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              [
                for (final e in _consEvents)
                  '${chatTime(e['created_at'] as String?)} · ${switch (e['kind']) {
                    'decided' => '${roleLabel(e['actor_role'] as String?)} ${e['actor_name'] ?? ''} decidió: ${consequenceLabel(e['consequence_kind'] as String?)}',
                    'changed' => '${roleLabel(e['actor_role'] as String?)} ${e['actor_name'] ?? ''} cambió a: ${consequenceLabel(e['consequence_kind'] as String?)}',
                    'signed' => 'El guarda firmó',
                    'disagreed' => 'El guarda dejó su desacuerdo',
                    _ => 'Anulada: ${e['note'] ?? ''}',
                  }}',
              ].join('\n'),
              style: const TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _a;
    // En una alerta de presencia, "¿Qué pasó?" decide el título y los botones: se espera a saberlo para no ofrecer unos y quitarlos.
    if (a == null || !_returnPart.known) {
      // Sin expediente no se esconde el fallo: parecería que la alerta no tiene caso.
      return _case.state.failed
          ? Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: StaleStrip.card(since: _case.state.at, what: 'expediente', onRetry: _case.reload))
          : const SizedBox.shrink();
    }
    final state = (a['case_state'] as String?) ?? 'open';
    final faulty = a['fault_guard_id'] != null; // hay una persona con la falta: puede llevar consecuencia
    final suggested = a['suggested_fault'] as String?;
    // Falta una decisión: abierto, o ya en manos del administrador y con el puesto cubierto (lo urgente terminó).
    final pending = a['review_pending'] == true &&
        (state == 'open' || (state == 'escalated' && a['attend_state'] == 'cumplido'));
    final isAdmin = _role == 'admin';
    final canAct = _role == 'admin' || _role == 'supervisor' || _role == 'monitor';
    final auto = a['escalated_auto'] == true;
    final fault = a['case_outcome'] == 'fault';

    // Subió porque el resultado lo decide una persona, no porque nadie la atendiera.
    final forPerson = _return?.needsPerson == true;

    final (String, Color, IconData) st = switch (state) {
      'closed' => ('Cerrado · ${closedLabel(a['case_outcome'] as String?, a['closed_role'] as String?)}', fault ? AppColors.danger : kOk, fault ? Icons.gavel_rounded : Icons.check_circle_rounded),
      'escalated' => (auto && !forPerson ? 'Con el administrador' : 'Pasado al administrador', kOrange, Icons.north_east_rounded),
      _ when _return?.hold == true => ('Volvió sola', AppColors.muted, Icons.restore_rounded),
      _ => (pending ? 'Por revisar' : 'Abierto', pending ? kOrange : AppColors.navy, pending ? Icons.fact_check_rounded : Icons.folder_open_rounded),
    };

    final waiting = canAct && state == 'open' && _return?.hold == true;
    final acts = !waiting || _actNow;
    // Qué queda solo para el administrador lo dice la base (private.case_admin_only), la misma regla con que rechaza el cierre.
    final card = AlertCard.parse(a['alert_card']);
    final adminOnly = a['alert_admin_only'] == true;
    final byHand = _return?.byHand == true;
    // Quien envió el pánico no cierra su caso: lo dice la base (private.panic_own_alert), la misma regla con que lo rechaza.
    final ownPanic = a['alert_own_panic'] == true;
    final canClose = canAct && acts && state != 'closed' && (isAdmin || !adminOnly) && !ownPanic;
    final canEscalate = acts && state == 'open' && (_role == 'supervisor' || _role == 'monitor');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_case.state.failed)
          ...[StaleStrip.card(since: _case.state.at, onRetry: _case.reload), const SizedBox(height: 8)]
        else
          for (final (parts, what) in [([_ringsPart], 'a quién se avisó'), ([_smsPart, _returnPart, _namePart], 'detalle del aviso'), ([_faultPart], 'de quién es la posible falta')])
            if (parts.any((p) => p.state.failed)) ...[_partStrip(parts, what), const SizedBox(height: 8)],
        _report(a),
        Row(children: [
          Icon(st.$3, color: st.$2),
          const SizedBox(width: 8),
          Expanded(child: Text('Expediente${a['case_no'] != null ? ' #${a['case_no']}' : ''} · ${st.$1}', style: TextStyle(color: st.$2, fontWeight: FontWeight.w700, fontSize: 16))),
        ]),
        if (state != 'closed' && card.quiet != null) ...[
          const SizedBox(height: 4),
          Text(card.quiet!, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
        if (pending) ...[
          const SizedBox(height: 6),
          if (_person != null)
            FaultWhy(_person!)
          else if (suggested != null)
            Text('Posible falta: ${faultLabel(suggested)}. Falta confirmarla o justificarla.',
                style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
        if (state == 'escalated') ...[
          const SizedBox(height: 4),
          Text(
              auto && forPerson
                  ? 'Pasó al administrador ${chatTime(a['escalated_at'] as String?)} porque ${byHand ? 'el teléfono se cortó a mano.' : 'el resultado lo decide una persona.'}'
                  : auto
                  ? '${chatTime(a['escalated_at'] as String?)} · ${card.passed ?? 'Pasó sola a administración.'}'
                  : 'Lo pasó ${a['escalated_name'] ?? 'el supervisor'} · ${chatTime(a['escalated_at'] as String?)}.',
              style: const TextStyle(fontSize: 14)),
        ],
        // Se dice al abrirlo, no solo al intentar cerrarlo. El motivo lo escribe el servidor.
        if (state != 'closed' && acts && adminOnly && !isAdmin && canAct) ...[
          const SizedBox(height: 4),
          Text(card.adminOnly ?? 'Este caso solo lo cierra el administrador.', style: const TextStyle(fontSize: 14)),
        ],
        if (state != 'closed' && ownPanic && canAct) ...[
          const SizedBox(height: 4),
          const Text('Este pánico lo envió usted: el caso lo cierra otra persona.', style: TextStyle(fontSize: 14)),
        ],
        if (state == 'closed') ...[
          const SizedBox(height: 4),
          Text('${roleLabel(a['closed_role'] as String?)}${a['closed_name'] != null && a['closed_role'] != 'system' ? ' ${a['closed_name']}' : ''} · ${chatTime(a['closed_at'] as String?)}',
              style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          if (fault)
            Text('Falta${_person?.recordedName == null ? '' : ' de ${_person!.recordedName}'}: ${faultLabel(a['fault_type'] as String?)}',
                style: const TextStyle(fontWeight: FontWeight.w800)),
          if (fault && isAdmin && _person?.changed != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(_person!.changed!, style: const TextStyle(color: kOrange, fontWeight: FontWeight.w700)),
            ),
          if ((a['case_note'] as String?)?.isNotEmpty == true)
            Padding(padding: const EdgeInsets.only(top: 2), child: Text('"${a['case_note']}"', style: const TextStyle(fontSize: 15))),
          if (a['changed_at'] != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  'Corregido por ${a['changed_name'] ?? 'Administración'} · ${chatTime(a['changed_at'] as String?)} · Motivo: ${a['change_reason'] ?? ''}',
                  style: const TextStyle(color: kOrange, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
        ],
        if (state == 'closed' && fault && faulty && (isAdmin || _role == 'supervisor')) _consequence(a),
        CasePanicSms(panic: _sms),
        if (isAdmin && state != 'closed' && card.phoneGrant == true)
          PhoneGrantBox(alertId: widget.alertId, onDone: () => _act(() async => true)),
        // En pausa: se espera al guarda. Quien quiera resolverla ya, abre las acciones.
        if (waiting && !_actNow)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => setState(() => _actNow = true),
              child: const Text('Resolverla sin esperar al guarda'),
            ),
          ),
        // Paso 3 del motor nuevo: un aviso suelto no tiene número; se vuelve caso a mano.
        if (canAct && acts && state != 'closed' && a['case_no'] == null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: _busy ? null : () => _act(() => _openCase(context)),
            icon: const Icon(Icons.create_new_folder_rounded),
            label: const Text('Abrir caso (darle número)'),
          ),
        ],
        if (canClose || canEscalate || (state == 'closed' && isAdmin)) const SizedBox(height: 8),
        if (canClose)
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48), backgroundColor: pending ? kOrange : null),
            onPressed: _busy
                ? null
                : () => _act(() => closeCaseFlow(context, widget.alertId, warning: card.closeWarning)),
            icon: const Icon(Icons.task_alt_rounded),
            label: Text(pending ? 'Confirmar falta o justificar' : 'Cerrar el caso con resultado'),
          ),
        if (canEscalate) ...[
          const SizedBox(height: 6),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
            onPressed: _busy ? null : () => _act(() => escalateCaseFlow(context, widget.alertId)),
            icon: const Icon(Icons.north_east_rounded),
            label: const Text('Pasar al administrador'),
          ),
        ],
        if (state == 'closed' && isAdmin) ...[
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                onPressed: _busy ? null : () => _act(() => reopenCaseFlow(context, widget.alertId)),
                icon: const Icon(Icons.undo_rounded),
                label: const Text('Reabrir'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
                onPressed: _busy
                    ? null
                    : () => _act(() => changeCaseFlow(context, widget.alertId, fault: a['fault_type'] as String?)),
                icon: const Icon(Icons.edit_note_rounded),
                label: const Text('Cambiar resultado'),
              ),
            ),
          ]),
        ],
        // Primero lo que hay que hacer; después, a quién le sonó y qué ha pasado.
        Material(type: MaterialType.transparency, child: CaseRings(rings: _rings)),
        if (_events.isNotEmpty)
          Material(
            type: MaterialType.transparency,
            child: Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: EdgeInsets.zero,
              dense: true,
              title: Text('Registro del caso (${_events.length})', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              children: [
                for (final e in _events)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('${chatTime(e['created_at'] as String?)} · ${_eventText(e)}', style: const TextStyle(fontSize: 13)),
                    ),
                  ),
              ],
            ),
            ),
          ),
        if ((a['reopen_count'] as num? ?? 0) > 0)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Reabierto ${a['reopen_count']} ${(a['reopen_count'] as num) == 1 ? 'vez' : 'veces'} por administración',
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          ),
      ]),
    );
  }
}
