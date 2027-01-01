import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';
import 'admin_data.dart';
import 'admin_sheets.dart' show Reload;
import 'admin_ui.dart';
import 'shift_day.dart';

/// Las horas que se van a cargar: la primera entrada, la primera salida y cómo se repite. Van en hora de Guatemala.
/// Si un turno cabe o no lo decide la base (`private.shift_fits`); aquí solo se arma y se cuenta.
class ShiftPlan {
  const ShiftPlan(this.from, this.to, {this.every = 1, this.times = 1});
  final DateTime from, to;
  final int every; // cada cuántos días
  final int times; // cuántas veces

  Duration get lasts => to.difference(from);

  /// A qué hora sale: la primera vez que llega esa hora después de entrar (7 PM a 11 PM son 4 horas, no 28). Con [keepDay] se
  /// respeta el día que ya tiene la salida: lo escogió la persona, o el turno dura más de un día.
  static DateTime exitAt(DateTime from, DateTime to, int hour, int minute, {required bool keepDay}) {
    final day = keepDay ? to : from;
    final t = DateTime.utc(day.year, day.month, day.day, hour, minute);
    return t.isAfter(from) ? t : t.add(const Duration(days: 1));
  }

  /// Hasta 24 horas se repite al día siguiente; uno largo trabaja y libra lo mismo (7 y 7).
  static int proposedEvery(Duration lasts) =>
      lasts <= const Duration(hours: 24) ? 1 : 2 * (lasts.inMinutes / Duration.minutesPerDay).ceil();

  /// Se pisaría consigo mismo: vuelve a empezar antes de haber terminado.
  bool get overlapsItself => times > 1 && Duration(days: every) < lasts;

  List<(DateTime, DateTime)> get all => [
        for (var i = 0; i < times; i++) (from.add(Duration(days: every * i)), to.add(Duration(days: every * i))),
      ];

  /// "Trabaja 12 horas" o "Trabaja 7 días seguidos (168 horas)".
  String get total {
    if (lasts <= Duration.zero) return 'La salida tiene que ser después de la entrada';
    final d = lasts.inDays, h = lasts.inHours % 24, m = lasts.inMinutes % 60;
    String n(int v, String one) => '$v ${v == 1 ? one : '${one}s'}';
    final parts = [if (d > 0) n(d, 'día'), if (h > 0) n(h, 'hora'), if (m > 0) n(m, 'minuto')];
    final text = parts.length == 1 ? parts.first : '${parts.sublist(0, parts.length - 1).join(', ')} y ${parts.last}';
    return d == 0 ? 'Trabaja $text' : 'Trabaja $text ${d == 1 && parts.length == 1 ? 'seguido' : 'seguidos'} (${lasts.inHours} horas)';
  }

  bool get long => lasts >= const Duration(hours: 24);

  String get summary {
    final first = fmtSpan(from, to, day: true, join: ' → ');
    if (times == 1) return first;
    final last = all.last.$2;
    return '$times turnos. El primero: $first. El último termina ${fmtDayShort(last)} ${timeOf(last)}';
  }
}

Future<void> showShiftDialog(
  BuildContext context,
  AdminData d,
  String companyId,
  Reload reload, {
  AShift? existing,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _ShiftDialog(d: d, companyId: companyId, reload: reload, existing: existing),
  );
}

/// Un turno nuevo con el guarda, el sitio y el día ya puestos: el que le faltaba a algo que no pudo entrar.
class ShiftSeed {
  const ShiftSeed({required this.companyId, required this.guardId, required this.guard, required this.siteId, required this.site, required this.at});
  final String companyId, guardId, guard, siteId, site;
  final DateTime at; // a qué hora lo anotó

  /// La hora en punto más cercana, en hora de Guatemala. La persona la puede cambiar.
  DateTime get from {
    final t = gtLocal(at).add(const Duration(minutes: 30));
    return DateTime.utc(t.year, t.month, t.day, t.hour);
  }
}

Future<void> showSeededShiftDialog(BuildContext context, ShiftSeed seed, Reload reload) =>
    showDialog<void>(context: context, builder: (_) => _ShiftDialog(companyId: seed.companyId, reload: reload, seed: seed));

class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog({this.d, required this.companyId, required this.reload, this.existing, this.seed}) : assert(d != null || seed != null);
  final AdminData? d;
  final ShiftSeed? seed; // con él, el guarda y el sitio ya no se escogen
  final String companyId;
  final Reload reload;
  final AShift? existing;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  String? _guardId;
  String? _siteId;
  String? _postId;
  List<(String, String)> _posts = const [];
  Map<String, String> _fixed = const {}; // guarda → su puesto fijo en este sitio
  final LoadState _postsState = LoadState();
  late DateTime _from, _to; // hora de Guatemala
  int _times = 1;
  int? _every; // nulo = lo que se propone
  bool _exitDay = false; // el día de salida lo escogió la persona
  bool _busy = false;
  String? _error;

  /// Ya cambió de puesto a media jornada: lo trabajado no se toca y solo queda la hora de salida (la base también lo exige).
  bool get _onlyEnd => widget.existing?.moved ?? false;

  ShiftPlan get _plan => ShiftPlan(_from, _to, every: _every ?? ShiftPlan.proposedEvery(_to.difference(_from)), times: _times);

  @override
  void initState() {
    super.initState();
    final x = widget.existing, seed = widget.seed;
    if (seed != null) {
      _guardId = seed.guardId;
      _siteId = seed.siteId;
      _from = seed.from;
      _to = _from.add(const Duration(hours: 12));
      _loadPosts();
    } else if (x != null) {
      _guardId = x.guardId;
      _siteId = x.siteId;
      _from = gtLocal(x.startsAt);
      _to = gtLocal(x.endsAt);
      _loadPosts();
    } else {
      final now = gtLocal(DateTime.now());
      _from = DateTime.utc(now.year, now.month, now.day, 6);
      _to = _from.add(const Duration(hours: 12));
    }
  }

  Future<void> _loadPosts() async {
    final site = _siteId;
    if (site == null) return;
    try {
      final p = await supabase.from('site_posts').select('id, name').eq('site_id', site).eq('active', true)
          .ordenDeLaEmpresa(desempate: 'name').limit(kMaxRows);
      final a = await supabase.from('guard_sites').select('guard_id, post_id').eq('site_id', site).eq('active', true).limit(kMaxRows);
      if (!mounted || site != _siteId) return;
      setState(() {
        _posts = [for (final x in p) (x['id'] as String, x['name'] as String)];
        _fixed = {for (final x in a) if (x['post_id'] != null) x['guard_id'] as String: x['post_id'] as String};
        _postsState.ok();
        _proposePost();
      });
    } catch (_) {
      if (mounted && site == _siteId) setState(_postsState.fail);
    }
  }

  /// El del turno que se cambia, el fijo del guarda en ese sitio o el único que hay. Siempre se puede escoger otro.
  void _proposePost() {
    final x = widget.existing;
    final options = [
      if (x != null && x.siteId == _siteId) x.postId,
      _fixed[_guardId],
      if (_posts.length == 1) _posts.first.$1,
    ];
    _postId = options.whereType<String>().where((id) => _posts.any((p) => p.$1 == id)).firstOrNull;
  }

  void _pickSite(String? v) {
    _edit(() {
      _siteId = v;
      _postId = null;
      _posts = const [];
      _fixed = const {};
      _postsState.reset();
    });
    _loadPosts();
  }

  Future<void> _pickDay(bool start) async {
    final at = start ? _from : _to;
    // La salida, desde el día de entrada; una fecha muy lejana la frena la base con su mensaje.
    final p = await showDatePicker(
      context: context,
      initialDate: DateTime(at.year, at.month, at.day),
      firstDate: start ? DateTime(at.year - 1) : DateTime(_from.year, _from.month, _from.day),
      lastDate: DateTime(at.year + 2),
    );
    if (p == null) return;
    _edit(() {
      if (!start) _exitDay = true;
      _set(start, DateTime.utc(p.year, p.month, p.day, at.hour, at.minute));
    });
  }

  Future<void> _pickTime(bool start) async {
    final at = start ? _from : _to;
    final p = await showTimePicker(context: context, initialTime: TimeOfDay(hour: at.hour, minute: at.minute));
    if (p == null) return;
    _edit(() => _set(
        start,
        start
            ? DateTime.utc(at.year, at.month, at.day, p.hour, p.minute)
            : ShiftPlan.exitAt(_from, _to, p.hour, p.minute, keepDay: _exitDay || _to.difference(_from) > const Duration(hours: 24))));
  }

  /// Cambiar un dato quita el rechazo anterior: ya no habla de lo que está en pantalla.
  void _edit(VoidCallback change) => setState(() {
        _error = null;
        change();
      });

  /// Al mover la entrada, la salida se mueve igual: el turno sigue durando lo mismo (12 horas mientras no se cambie).
  void _set(bool start, DateTime t) {
    if (start) {
      _to = t.add(_to.difference(_from));
      _from = t;
    } else {
      _to = t;
    }
  }

  Future<void> _save() async {
    if (_guardId == null || _siteId == null) {
      setState(() => _error = 'Elija el guarda y el sitio.');
      return;
    }
    final plan = _plan;
    if (plan.overlapsItself) {
      setState(() => _error = 'Cada turno empezaría antes de que termine el anterior. Repítalo cada '
          '${(plan.lasts.inMinutes / Duration.minutesPerDay).ceil()} días o más.');
      return;
    }
    final rows = <Map<String, dynamic>>[
      for (final (from, to) in plan.all)
        {
          'site_id': _siteId,
          'post_id': _postId,
          'guard_id': _guardId,
          'starts_at': gtToUtc(from.year, from.month, from.day, from.hour, from.minute).toIso8601String(),
          'ends_at': gtToUtc(to.year, to.month, to.day, to.hour, to.minute).toIso8601String(),
        },
    ];
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final x = widget.existing;
      if (x == null) {
        await insertShifts([for (final r in rows) {'company_id': widget.companyId, ...r}]);
      } else {
        await updateShift(x, _onlyEnd ? {'ends_at': rows.first['ends_at']} : rows.first);
      }
      await widget.reload();
      if (!mounted) return;
      Navigator.of(context).pop();
      toast(context, x != null ? 'Turno actualizado.' : (rows.length == 1 ? 'Turno guardado.' : '${rows.length} turnos guardados.'));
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
        _error = 'No se pudo guardar el turno. Revise su conexión e intente de nuevo.';
      });
    }
  }

  Widget _moment(bool start) {
    final at = start ? _from : _to;
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: OutlinedButton(
            style: smallOutline(),
            onPressed: _busy || start && _onlyEnd ? null : () => _pickDay(start),
            child: Text('${start ? 'Entra' : 'Sale'}: ${fmtDayShort(at)}'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: OutlinedButton(
            style: smallOutline(),
            onPressed: _busy || start && _onlyEnd ? null : () => _pickTime(start),
            child: Text(timeOf(at)),
          ),
        ),
      ],
    );
  }

  Widget _post() {
    if (_postsState.failed) {
      return StaleStrip.card(since: _postsState.at, what: 'puestos', onRetry: _loadPosts);
    }
    return DropdownButtonFormField<String>(
      key: ValueKey('puesto $_siteId $_postId ${_posts.length}'),
      initialValue: _postId,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: 'Puesto',
        helperText: _siteId == null
            ? 'Elija primero el sitio'
            : (_postsState.waiting ? 'Buscando los puestos del sitio' : (_posts.isEmpty ? 'Este sitio todavía no tiene puestos' : null)),
      ),
      items: [for (final p in _posts) DropdownMenuItem(value: p.$1, child: Text(p.$2))],
      onChanged: _busy || _onlyEnd || _posts.isEmpty ? null : (v) => _edit(() => _postId = v),
    );
  }

  Widget _repeat(ShiftPlan plan) {
    final days = {for (var i = 1; i <= 14; i++) i, 21, 28, 30, plan.every, ShiftPlan.proposedEvery(plan.lasts)}.where((n) => n > 0).toList()..sort();
    return Column(
      children: [
        DropdownButtonFormField<int>(
          initialValue: _times,
          decoration: const InputDecoration(labelText: 'Cuántas veces'),
          items: [
            for (final n in const [1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 21, 28])
              DropdownMenuItem(value: n, child: Text(n == 1 ? 'Una sola vez' : '$n veces')),
          ],
          onChanged: _busy ? null : (v) => _edit(() => _times = v ?? 1),
        ),
        if (_times > 1) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            key: ValueKey('cada ${plan.every}'),
            initialValue: plan.every,
            decoration: const InputDecoration(labelText: 'Cada cuántos días'),
            items: [for (final n in days) DropdownMenuItem(value: n, child: Text(n == 1 ? 'Cada día' : 'Cada $n días'))],
            onChanged: _busy ? null : (v) => _edit(() => _every = v),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final seed = widget.seed;
    final guards = [
      if (seed != null) (seed.guardId, seed.guard) else for (final g in widget.d!.guards) if (g.active || g.id == _guardId) (g.id, g.name),
    ];
    final sites = [
      if (seed != null) (seed.siteId, seed.site) else for (final s in widget.d!.sites) if (s.active || s.id == _siteId) (s.id, s.name),
    ];
    final fixed = _busy || _onlyEnd || seed != null;
    final editing = widget.existing != null;
    final plan = _plan;
    final warn = plan.long || plan.lasts <= Duration.zero || plan.lasts > ShiftDay.maxShift;
    return AlertDialog(
      title: Text(editing ? 'Editar turno' : 'Nuevo turno'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_onlyEnd) ...[
                const Text('Este turno ya cambió de puesto a media jornada: aquí solo se cambia la hora de salida, o se cancela lo que falta.',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 14),
              ],
              DropdownButtonFormField<String>(
                initialValue: _guardId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Guarda'),
                items: [for (final g in guards) DropdownMenuItem(value: g.$1, child: Text(g.$2))],
                onChanged: fixed
                    ? null
                    : (v) => _edit(() {
                          _guardId = v;
                          _proposePost();
                        }),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _siteId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Sitio'),
                items: [for (final s in sites) DropdownMenuItem(value: s.$1, child: Text(s.$2))],
                onChanged: fixed ? null : _pickSite,
              ),
              const SizedBox(height: 12),
              _post(),
              const SizedBox(height: 12),
              _moment(true),
              const SizedBox(height: 8),
              _moment(false),
              const SizedBox(height: 8),
              Text(
                plan.total,
                style: TextStyle(
                  fontWeight: warn ? FontWeight.w800 : FontWeight.w600,
                  color: warn ? kWarn : AppColors.muted,
                ),
              ),
              if (!editing) ...[const SizedBox(height: 12), _repeat(plan)],
              const SizedBox(height: 12),
              Text(plan.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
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
