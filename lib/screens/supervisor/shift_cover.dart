import '../../place.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show toast;
import '../../util/clock.dart';

/// Mensaje en español de un error del servidor (las funciones del turno ya explican en claro).
String _msg(Object e, String fallback) =>
    e is PostgrestException && e.message.isNotEmpty && !e.message.startsWith('no autorizado') ? e.message : fallback;

String _hm(DateTime d) {
  final l = d.toLocal();
  return timeOf(l);
}

/// ¿Se puede cubrir un turno en este estado? (lo mismo que valida el servidor)
bool canCoverState(String? state) =>
    const {
      'programado', 'esperando', 'sin_llegada', 'ausente', 'en_puesto', 'tarde', 'tarde_visto', 'reloj_revisar',
      'cubierto_camino'
    }.contains(state);

/// "Cubrir turno": el guarda avisó que no llega, se enfermó o se retiró, o el sitio quedó sin guarda.
/// Quien cubre queda "en camino" y debe marcar "Llegué al sitio" con GPS dentro del radio del sitio.
/// Con [shiftId] se cubre ese turno. Sin [shiftId] pero con [siteId] el sitio no tiene turno que cubrir:
/// se crea un turno de cobertura (hasta la hora que se elija) para el puesto [postId]. Con [postName] se dice qué puesto
/// se cubre. Devuelve true si se guardó.
Future<bool> showCoverDialog(BuildContext context,
    {String? shiftId, String? siteId, String? postId, String? postName, required String guardName, DateTime? startsAt}) async {
  assert(shiftId != null || siteId != null);
  final open = shiftId == null;
  List<Map<String, dynamic>> guards = const [];
  String myRole = 'supervisor';
  int arrivalMinutes = 45;
  try {
    final r = open
        ? await supabase.rpc('site_cover_candidates', params: {'p_site': siteId})
        : await supabase.rpc('shift_cover_candidates', params: {'p_shift': shiftId});
    guards = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
    final me = await supabase.from('profiles').select('role').eq('id', supabase.auth.currentUser!.id).maybeSingle();
    myRole = (me?['role'] as String?) ?? 'supervisor';
    final m = await supabase.rpc('cover_arrival_minutes');
    if (m is num) arrivalMinutes = m.toInt();
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo cargar la lista de guardas. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  final yo = myRole == 'company_admin' ? 'Yo (administrador)' : 'Yo (supervisor)';
  final isSuper = myRole == 'super_admin';
  // El súper administrador no cubre en persona: tiene que elegir a un guarda.
  String? who = isSuper && guards.isNotEmpty ? guards.first['id'] as String? : null; // null = yo
  // Turno que aún no empieza: se cubre por adelantado y la hora "desde" es su inicio.
  final advance = !open && startsAt != null && startsAt.isAfter(DateTime.now());
  var from = advance ? startsAt : DateTime.now();
  var until = DateTime.now().add(const Duration(hours: 8));
  final note = TextEditingController();
  // Hora estimada de llegada: minutos desde ahora (no aplica al turno que aún no empieza).
  final etaOptions = [for (final m in const [10, 15, 20, 30, 45]) if (m <= arrivalMinutes) m];
  if (etaOptions.isEmpty) etaOptions.add(arrivalMinutes);
  var etaMin = etaOptions.contains(15) ? 15 : etaOptions.first;
  final assigned = [for (final g in guards) if (g['assigned'] == true) g];
  final others = [for (final g in guards) if (g['assigned'] != true) g];
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        Widget option(String? id, String label) => RadioListTile<String?>(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: id,
              groupValue: who,
              onChanged: (v) => setS(() => who = v),
              title: Text(label),
            );
        Widget head(String s) => Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Text(s, style: const TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w700)),
            );
        return AlertDialog(
          title: Text(postName != null ? 'Cubrir $postName' : (open ? 'Cubrir el sitio sin guarda' : 'Cubrir turno')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(open ? '${postName == null ? 'El sitio' : 'El puesto'} no tiene turno que cubrir. ¿Quién lo cubre?' : 'Turno de $guardName. ¿Quién lo cubre?',
                  style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 4),
              if (!isSuper) option(null, yo),
              if (assigned.isNotEmpty) head('GUARDAS DE ESTE SITIO'),
              for (final g in assigned) option(g['id'] as String, g['name'] as String? ?? 'Guarda'),
              if (others.isNotEmpty) head('OTROS GUARDAS DE LA EMPRESA'),
              for (final g in others) option(g['id'] as String, g['name'] as String? ?? 'Guarda'),
              if (guards.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(bottom: 6),
                  child: Text('No hay otros guardas activos en la empresa.',
                      style: TextStyle(color: AppColors.muted, fontSize: 13)),
                ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                    child: Text(
                        open
                            ? 'Cubre desde ahora hasta las ${_hm(until)}'
                            : (advance ? 'Cubre desde que empieza el turno (${_hm(from)})' : 'Cubre desde las ${_hm(from)}'),
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                if (open)
                  TextButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(until));
                      if (t == null) return;
                      final n = DateTime.now();
                      var d = DateTime(n.year, n.month, n.day, t.hour, t.minute);
                      if (!d.isAfter(n)) d = d.add(const Duration(days: 1));
                      setS(() => until = d);
                    },
                    child: const Text('Cambiar hora'),
                  )
                else if (!advance)
                  TextButton(
                    onPressed: () async {
                      final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(from.toLocal()));
                      if (t == null) return;
                      final n = DateTime.now();
                      var d = DateTime(n.year, n.month, n.day, t.hour, t.minute);
                      if (d.isAfter(n.add(const Duration(minutes: 15)))) d = d.subtract(const Duration(days: 1));
                      setS(() => from = d);
                    },
                    child: const Text('Cambiar hora'),
                  ),
              ]),
              if (!advance) ...[
                const SizedBox(height: 4),
                const Text('¿En cuántos minutos llega al sitio?', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final m in etaOptions)
                    ChoiceChip(
                      label: Text('$m min'),
                      selected: etaMin == m,
                      onSelected: (_) => setS(() => etaMin = m),
                    ),
                ]),
                const SizedBox(height: 4),
                Text('Llega a las ${_hm(DateTime.now().add(Duration(minutes: etaMin)))}',
                    style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: note,
                maxLines: 2,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                    hintText: open ? 'Motivo. Ej.: nadie llegó al puesto.' : 'Motivo. Ej.: el guarda avisó que está enfermo.'),
              ),
              Text(
                  'Quedará "en camino" hasta que quien cubre marque "Llegué al sitio" con el GPS dentro del sitio. '
                  'Si no llega a la hora estimada, la alerta vuelve a rojo y se avisa al administrador.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () async {
                if (note.text.trim().length < 3) {
                  toast(ctx, 'Escriba el motivo (mínimo 3 letras).');
                  return;
                }
                final eta = advance ? null : DateTime.now().add(Duration(minutes: etaMin)).toUtc().toIso8601String();
                try {
                  if (open) {
                    await supabase.rpc('site_cover_open', params: {
                      'p_site': siteId,
                      'p_covered_by': who,
                      'p_until': until.toUtc().toIso8601String(),
                      'p_note': note.text.trim(),
                      'p_eta': eta,
                      'p_post': postId,
                    });
                  } else {
                    await supabase.rpc('shift_cover', params: {
                      'p_shift': shiftId,
                      'p_covered_by': who,
                      'p_from': advance ? null : from.toUtc().toIso8601String(),
                      'p_note': note.text.trim(),
                      'p_eta': eta,
                    });
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) toast(ctx, _msg(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    ),
  );
  note.dispose();
  return ok == true;
}

/// Cambia cada vez que esta persona llega a cubrir o se va: la franja "Está cubriendo…" se actualiza al momento.
final coverChanged = ValueNotifier<int>(0);

/// "Llegué al sitio": lee el GPS y lo manda al servidor, que acepta solo si está dentro del radio del sitio.
/// Muestra el resultado (aceptado o por qué no). Devuelve true si quedó marcada la llegada.
Future<bool> coverArrive(BuildContext context, String shiftId) async {
  double? lat;
  double? lng;
  var place = Place.none;
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    final allowed = perm != LocationPermission.denied && perm != LocationPermission.deniedForever;
    if (allowed && await Geolocator.isLocationServiceEnabled()) {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 20)),
      );
      lat = p.latitude;
      lng = p.longitude;
      place = Place.fromPosition(p);
    }
  } catch (_) {
    // Sin GPS: el servidor lo rechaza y lo anota.
  }
  try {
    final r = await supabase.rpc('shift_cover_arrive', params: {'p_shift': shiftId, 'p_lat': lat, 'p_lng': lng});
    if (place.hasFix) unawaited(sendPlaceEvidence('arrival', shiftId, place));
    final m = Map<String, dynamic>.from(r as Map);
    if (m['ok'] == true) coverChanged.value++;
    if (!context.mounted) return m['ok'] == true;
    if (m['ok'] == true) {
      toast(context, m['already'] == true ? 'Su llegada ya estaba marcada.' : 'Llegada marcada. El puesto queda cubierto.');
      return true;
    }
    toast(context, '${m['message'] ?? 'No se pudo marcar la llegada.'}');
    return false;
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo marcar la llegada. Revise su conexión e intente de nuevo.'));
    return false;
  }
}

/// Desde cuándo se puede marcar "Llegué al sitio" si todavía es temprano; null = ya se puede. La regla (2 h antes del turno)
/// es del servidor: llega como `arrive_from` y es él quien acepta o no la llegada.
DateTime? coverTooEarly(Map<String, dynamic> cover, {DateTime? now}) {
  final from = DateTime.tryParse('${cover['arrive_from']}')?.toLocal();
  return from != null && from.isAfter(now ?? DateTime.now()) ? from : null;
}

/// Aviso fijo arriba para quien dijo que cubría y todavía no marcó "Llegué al sitio"
/// (supervisor y administrador; el guarda lo ve en su propio inicio). Se actualiza solo.
class CoverPendingBanner extends StatefulWidget {
  const CoverPendingBanner({super.key, this.onChanged});
  final Future<void> Function()? onChanged;

  @override
  State<CoverPendingBanner> createState() => _CoverPendingBannerState();
}

class _CoverPendingBannerState extends State<CoverPendingBanner> {
  List<Map<String, dynamic>> _items = const [];
  Timer? _t;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _t = Timer.periodic(const Duration(seconds: 45), (_) => _load());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('my_cover_pending');
      final l = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
      if (mounted) setState(() => _items = l);
    } catch (_) {
      // Sin señal: se queda lo que había.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return const SizedBox.shrink();
    return Column(children: [
      for (final it in _items) CoverPendingCard(item: it, onArrive: _busy ? null : () => _arrive(it)),
    ]);
  }

  Future<void> _arrive(Map<String, dynamic> it) async {
    setState(() => _busy = true);
    final ok = await coverArrive(context, '${it['shift_id']}');
    if (mounted) setState(() => _busy = false);
    if (ok) {
      await _load();
      await widget.onChanged?.call();
    }
  }
}

/// Una cobertura sin llegada (una fila de `my_cover_pending`).
class CoverPendingCard extends StatelessWidget {
  const CoverPendingCard({super.key, required this.item, required this.onArrive});
  final Map<String, dynamic> item;
  final VoidCallback? onArrive;

  @override
  Widget build(BuildContext context) {
    final it = item;
    final early = coverTooEarly(it);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4E5),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8780C)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.directions_walk_rounded, color: Color(0xFFE8780C)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Va a cubrir ${it['site_name']}${it['for_name'] == null ? '' : ' (turno de ${it['for_name']})'}. '
              '${early != null ? 'Todavía no empieza: podrá marcar su llegada desde las ${fmtWhen(early)}.' : 'Marque su llegada al estar en el sitio antes de las ${fmtWhen(DateTime.parse('${it['deadline']}').toLocal())}.'}',
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        // El tema pone a los botones ancho infinito: va debajo, nunca dentro de un Row.
        FilledButton(onPressed: early != null ? null : onArrive, child: const Text('Llegué al sitio')),
      ]),
    );
  }
}

/// "Hora por revisar": el teléfono del guarda cambió de hora (o traía una hora imposible), así que la llegada
/// no recibió puntualidad automática. Quien revisa elige qué hora vale. Devuelve true si se guardó.
Future<bool> showClockReviewDialog(BuildContext context,
    {required String shiftId, required String guardName, DateTime? phoneAt, DateTime? serverAt}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      Future<void> pick(String decision) async {
        try {
          await supabase.rpc('shift_clock_review', params: {'p_shift': shiftId, 'p_decision': decision});
          if (ctx.mounted) Navigator.pop(ctx, true);
        } catch (e) {
          if (ctx.mounted) toast(ctx, _msg(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
        }
      }

      return AlertDialog(
        title: const Text('Hora por revisar'),
        content: Text(
            'El teléfono de $guardName cambió de hora o traía una hora imposible, por eso no se calculó si llegó a tiempo. '
            '¿Qué hora vale?'
            '${phoneAt != null ? '\n\nHora del teléfono: ${_hm(phoneAt)}' : ''}'
            '${serverAt != null ? '\nHora en que llegó al servidor: ${_hm(serverAt)}' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          OutlinedButton(onPressed: () => pick('adjust'), child: const Text('Usar la del servidor')),
          FilledButton(onPressed: () => pick('accept'), child: const Text('Aceptar la del teléfono')),
        ],
      );
    },
  );
  return ok == true;
}

/// Botón-atajo "Cubrir turno": busca los turnos que se pueden cubrir ahora (en el puesto, por llegar, sin llegada…) y abre
/// el mismo diálogo. Se cubre un PUESTO: desde una alerta llega en [postId] y solo se ofrece ese; desde la ficha del sitio
/// se elige. Devuelve true si se guardó.
Future<bool> showSiteCoverPicker(BuildContext context, String siteId, {String? postId}) async {
  List<Map<String, dynamic>> shifts;
  List<Map<String, dynamic>> posts;
  try {
    final r = await supabase.rpc('site_cover_shifts', params: {'p_site': siteId});
    shifts = [for (final x in (r as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
    posts = await supabase
        .from('site_posts')
        .select('id, name')
        .eq('site_id', siteId)
        .eq('active', true)
        .order('sort_order')
        .limit(kMaxRows);
  } catch (e) {
    if (context.mounted) toast(context, _msg(e, 'No se pudo cargar los turnos. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  if (postId != null) {
    posts = [for (final p in posts) if (p['id'] == postId) p];
    shifts = [for (final s in shifts) if (s['post_id'] == postId) s];
  }
  final several = posts.length > 1; // hay que decir a cuál va
  Future<bool> openCover(Map<String, dynamic>? post) => showCoverDialog(context,
      siteId: siteId, postId: post?['id'] as String? ?? postId, postName: post?['name'] as String?, guardName: 'el sitio');

  Map<String, dynamic>? pick;
  if (!several && shifts.isEmpty) {
    return openCover(posts.isEmpty ? null : posts.first);
  } else if (!several && shifts.length == 1) {
    pick = shifts.first;
  } else {
    pick = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
              child: Text(shifts.isEmpty ? '¿Qué puesto cubre?' : '¿Qué turno cubre?',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          for (final s in shifts)
            ListTile(
              title: Text('Turno de ${s['guard'] ?? 'guarda'}'),
              subtitle: Text(
                  '${several ? '${s['post'] ?? 'Sin puesto asignado'} · ' : ''}'
                  '${_hm(DateTime.parse('${s['starts_at']}'))} a ${_hm(DateTime.parse('${s['ends_at']}'))}'
                  '${s['state'] == 'cubierto_camino' ? ' · ya hay alguien en camino' : ''}'),
              onTap: () => Navigator.pop(ctx, s),
            ),
          for (final p in posts.isEmpty ? <Map<String, dynamic>>[{}] : posts)
            ListTile(
              leading: const Icon(Icons.add_circle_outline_rounded),
              title: Text(p.isEmpty ? 'Otro caso: el sitio está sin guarda' : '${p['name']} está sin guarda'),
              subtitle: const Text('Crea un turno de cobertura y elige quién cubre'),
              onTap: () => Navigator.pop(ctx, {'open': true, 'cover_post': p.isEmpty ? null : p}),
            ),
        ]),
      ),
    );
  }
  if (pick == null || !context.mounted) return false;
  if (pick['open'] == true) return openCover(pick['cover_post'] as Map<String, dynamic>?);
  return showCoverDialog(context,
      shiftId: '${pick['shift_id']}',
      postName: posts.isEmpty ? null : pick['post'] as String?,
      guardName: (pick['guard'] as String?) ?? 'el guarda',
      startsAt: DateTime.tryParse('${pick['starts_at']}')?.toLocal());
}

/// Botón grande "Llegué al sitio" para quien dijo que cubre ese turno (si lo ve otra persona no aparece).
/// Es la acción principal de la ficha del sitio mientras esté "En camino".
class CoverArriveButton extends StatefulWidget {
  const CoverArriveButton({super.key, required this.shiftId, this.onChanged});
  final String shiftId;
  final Future<void> Function()? onChanged;

  @override
  State<CoverArriveButton> createState() => _CoverArriveButtonState();
}

class _CoverArriveButtonState extends State<CoverArriveButton> {
  Map<String, dynamic>? _mine;
  bool _busy = false;
  Timer? _opens; // cuando llega la hora en que ya se puede marcar

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _opens?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('my_cover_pending');
      Map<String, dynamic>? m;
      for (final x in (r as List)) {
        final it = Map<String, dynamic>.from(x as Map);
        if ('${it['shift_id']}' == widget.shiftId) m = it;
      }
      if (!mounted) return;
      setState(() => _mine = m);
      _opens?.cancel();
      final early = m == null ? null : coverTooEarly(m);
      if (early != null) _opens = Timer(early.difference(DateTime.now()) + const Duration(seconds: 1), () => setState(() {}));
    } catch (_) {
      // Sin señal: no se muestra el botón.
    }
  }

  @override
  Widget build(BuildContext context) {
    final it = _mine;
    if (it == null) return const SizedBox.shrink();
    final dl = DateTime.tryParse('${it['deadline']}')?.toLocal();
    final early = coverTooEarly(it);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            early != null
                ? 'Usted cubre este turno. Podrá marcar su llegada desde las ${fmtWhen(early)}'
                : 'Usted va en camino${dl == null ? '' : ' · llegue antes de las ${fmtWhen(dl)}'}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
          onPressed: _busy || early != null
              ? null
              : () async {
                  setState(() => _busy = true);
                  final ok = await coverArrive(context, widget.shiftId);
                  if (mounted) setState(() => _busy = false);
                  if (ok) {
                    await widget.onChanged?.call();
                    await _load();
                  }
                },
          icon: const Icon(Icons.where_to_vote_rounded),
          label: const Text('Llegué al sitio'),
        ),
      ]),
    );
  }
}
