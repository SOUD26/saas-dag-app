import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../alerts/alert_card.dart' show alertToNext;
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show toast;
import '../../util/clock.dart';
import 'cover_arrive.dart' show askLocationForCover, coverChanged;
import 'cover_cant_arrive.dart' show tellCover;
import 'cover_delay.dart' show coverDelayOptions;

/// Mensaje en español de un error del servidor (las funciones del turno ya explican en claro).
String serverSays(Object e, String fallback) =>
    e is PostgrestException && e.message.isNotEmpty && !e.message.startsWith('no autorizado') ? e.message : fallback;

String _hm(DateTime d) {
  final l = d.toLocal();
  return timeOf(l);
}

/// "Cubrir turno": una alerta dice que a ese puesto le falta gente AHORA (contrato de turnos R17; lo decide el servidor,
/// `private.cover_allowed`). Va quien lo abre o el guarda que elija; queda "en camino" y la llegada se marca sola al entrar
/// al sitio (cover_arrive.dart).
/// Con [shiftId] se cubre ese turno. Sin [shiftId] pero con [siteId] el sitio no tiene turno que cubrir:
/// se crea un turno de cobertura (hasta la hora que se elija) para el puesto [postId]. Con [postName] se dice qué puesto
/// se cubre. Devuelve true si se guardó.
/// [inPerson] = el sitio es de los suyos y puede ir él mismo (se ofrece "Yo"). Lo dice la base: `sender` de
/// `site_cover_options` o `mine` de la lista de sitios. Quien mira el sitio como monitoreo solo manda a un guarda.
/// [replace] = "Cambiar a quien va": ya hay alguien en camino a ese puesto y quien lo abre confirmó que lo reemplaza.
/// Si mientras la ventana está abierta otra persona mandó a alguien, el servidor lo dice al guardar (código CV001) y aquí
/// se pregunta lo mismo, con el nombre: nadie reemplaza a otro sin enterarse.
/// [fixedUntil] = mandar a alguien a ese puesto cae en el turno de un guarda que otra persona ya iba a cubrir (lo dice el
/// servidor, `covers_until`): la cobertura dura lo que ese turno, así que se muestra esa hora y no se ofrece elegir otra.
/// [guardId] = el guarda que sale ya escogido (el que llegó y no puede recibir).
/// [onWay] = quien va ahora (`on_way`): si su hora ya se cambió una vez y la persona nueva llega más tarde, se avisa antes de guardar.
Future<bool> showCoverDialog(BuildContext context,
    {String? shiftId,
    String? siteId,
    String? postId,
    String? postName,
    required String guardName,
    required bool inPerson,
    bool replace = false,
    Map<String, dynamic>? onWay,
    String? guardId,
    DateTime? fixedUntil}) async {
  assert(shiftId != null || siteId != null);
  final open = shiftId == null;
  List<Map<String, dynamic>> guards = const [];
  var canGo = inPerson;
  int arrivalMinutes = 45;
  try {
    final r = open
        ? await supabase.rpc('site_cover_candidates', params: {'p_site': siteId})
        : await supabase.rpc('shift_cover_candidates', params: {'p_shift': shiftId});
    guards = [for (final x in (r as List)) Map<String, dynamic>.from(x as Map)];
    if (inPerson) {
      // El súper administrador no es de ninguna empresa y no cubre en persona: es lo mismo que mira la base al guardar.
      final me = await supabase.from('profiles').select('company_id').eq('id', supabase.auth.currentUser!.id).maybeSingle();
      canGo = me?['company_id'] != null;
    }
    final m = await supabase.rpc('cover_arrival_minutes');
    if (m is num) arrivalMinutes = m.toInt();
  } catch (e) {
    if (context.mounted) toast(context, serverSays(e, 'No se pudo cargar la lista de guardas. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  String? who = guards.any((g) => g['id'] == guardId) ? guardId : (!canGo && guards.isNotEmpty ? guards.first['id'] as String? : null); // null = yo
  var from = DateTime.now();
  var until = DateTime.now().add(const Duration(hours: 8));
  // El motivo vive en una variable y no en un controlador: la ventana sigue dibujándose unos instantes mientras se cierra,
  // y un controlador ya liberado en ese momento rompe la pantalla.
  var note = '';
  // Por qué no se guardó. Se muestra dentro de la ventana, fija encima de los botones: un aviso de la pantalla de fondo
  // queda tapado por esta misma ventana y la persona no sabía qué había pasado (22 dic, fallas-pantalla-pr199-206, punto 7).
  String? error;
  // Hora estimada de llegada: minutos desde ahora.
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
          title: Text(replace
              ? 'Cambiar a quien va'
              : postName != null ? 'Cubrir $postName' : (open ? 'Cubrir el sitio sin guarda' : 'Cubrir turno')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
           Flexible(
            child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(open ? '${postName == null ? 'El sitio' : 'El puesto'} no tiene turno que cubrir. ¿Quién lo cubre?' : 'Turno de $guardName. ¿Quién lo cubre?',
                  style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 4),
              if (canGo) option(null, 'Yo'),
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
                            ? fixedUntil != null
                                ? 'Cubre desde ahora hasta las ${_hm(fixedUntil)}, cuando termina el turno que se estaba cubriendo'
                                : 'Cubre desde ahora hasta las ${_hm(until)}'
                            : 'Cubre desde las ${_hm(from)}',
                        style: const TextStyle(fontWeight: FontWeight.w700))),
                if (open && fixedUntil != null)
                  const SizedBox.shrink()
                else if (open)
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
                else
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
              TextField(
                onChanged: (v) => note = v,
                maxLines: 2,
                maxLength: 300,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                    hintText: open ? 'Motivo. Ej.: nadie llegó al puesto.' : 'Motivo. Ej.: el guarda avisó que está enfermo.'),
              ),
              Text(
                  'Quedará "en camino". La llegada se marca sola cuando el teléfono de quien cubre entra al sitio: por eso su '
                  'teléfono usa la ubicación mientras va, y debe tenerla encendida. En un sitio sin GPS la marca en la app: '
                  'con el QR de la entrada o, si no hay QR, con el botón "Llegué al sitio". '
                  'Si a la hora estimada no llegó, la alerta vuelve a sonar y sube al siguiente.',
                  style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          )),
            if (error != null) CoverSaveError(error!),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
              onPressed: () async {
                if (note.trim().length < 3) {
                  setS(() => error = 'Escriba el motivo (mínimo 3 letras).');
                  return;
                }
                if (!canGo && who == null) {
                  setS(() => error = 'Elija a un guarda: usted no cubre en persona.');
                  return;
                }
                setS(() => error = null);
                final etaAt = DateTime.now().add(Duration(minutes: etaMin));
                final name = who == null ? 'Usted' : [for (final g in guards) if (g['id'] == who) '${g['name'] ?? 'Esa persona'}'].firstOrNull ?? 'Esa persona';
                if (replace && !await _confirmLater(ctx, onWay, name: name, me: who == null, eta: etaAt)) return;
                final eta = etaAt.toUtc().toIso8601String();
                Future<void> save(bool rep) => open
                    ? supabase.rpc('site_cover_open', params: {
                        'p_site': siteId,
                        'p_covered_by': who,
                        'p_until': until.toUtc().toIso8601String(),
                        'p_note': note.trim(),
                        'p_eta': eta,
                        'p_post': postId,
                        'p_replace': rep,
                      })
                    : supabase.rpc('shift_cover', params: {
                        'p_shift': shiftId,
                        'p_covered_by': who,
                        'p_from': from.toUtc().toIso8601String(),
                        'p_note': note.trim(),
                        'p_eta': eta,
                        'p_replace': rep,
                      });
                try {
                  try {
                    await save(replace);
                  } on PostgrestException catch (e) {
                    // Alguien más ya va en camino a ese puesto. Si quien guarda puede cambiarlo, se le pregunta con el nombre.
                    if (!coverSomeoneOnWay(e) || e.hint != 'replace' || !ctx.mounted) rethrow;
                    if (!await confirmReplaceOnWay(ctx, e.message)) {
                      if (ctx.mounted) setS(() => error = e.message);
                      return;
                    }
                    await save(true);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) setS(() => error = serverSays(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
                }
              },
              child: const Text('Guardar'),
            ),
          ],
        );
      },
    ),
  );
  if (ok == true && who == null) {
    // Va quien lo abrió: su teléfono necesita la ubicación para marcar la llegada solo.
    await askLocationForCover();
    coverChanged.value++;
  }
  return ok == true;
}

/// ¿El servidor rechazó "cubrir" porque ya va alguien en camino a ese puesto? (`private.shift_cover_do`, código CV001;
/// `hint` = 'replace' si quien pregunta puede cambiarlo, 'no' si no.)
bool coverSomeoneOnWay(Object e) => e is PostgrestException && e.code == 'CV001';

/// "Pedro ya va en camino. ¿Quiere reemplazarlo?" [who] = la frase que dice quién va. Devuelve true solo si confirma.
Future<bool> confirmReplaceOnWay(BuildContext context, String who) async => await _askChange(context, who) == _Change.replace;

enum _Change { replace, wait }

/// Con [wait] (el nombre) se ofrece además esperar a esa misma persona a otra hora. Devuelve null si que siga como va.
Future<_Change?> _askChange(BuildContext context, String who, {String? wait}) => showDialog<_Change>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Cambiar a quien va'),
        content: Text('$who ¿Quiere reemplazarlo?\n\nA esa persona se le avisa que ya no vaya.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('No, que siga')),
          if (wait != null)
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(d, _Change.wait),
              child: Text('Esperar a $wait a otra hora'),
            ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.pop(d, _Change.replace),
            child: const Text('Sí, reemplazarlo'),
          ),
        ],
      ),
    );

/// La hora de quien iba ya se cambió una vez y la persona nueva llega más tarde: se puede, pero le suena a quien decide. Se dice antes.
Future<bool> _confirmLater(BuildContext context, Map<String, dynamic>? onWay, {required String name, required bool me, required DateTime eta}) async {
  final until = DateTime.tryParse('${onWay?['until']}');
  if (onWay?['moved'] != true || until == null || !eta.isAfter(until)) return true;
  return await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Llega más tarde'),
          content: Text('$name llega más tarde que ${onWay!['name'] ?? 'quien va'} y la hora ya se cambió una vez. '
              '${me ? 'Puede ir' : 'Puede mandarla'}, y le va a sonar ${alertToNext(onWay['next'] as String?)} para que decida si la espera.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Elegir otra hora o persona')),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => Navigator.pop(d, true),
              child: Text(me ? 'Ir de todos modos' : 'Mandarla'),
            ),
          ],
        ),
      ) ==
      true;
}

/// Qué pasó con "Esperar a [persona]": se guardó, prefirió mandar a otra persona, o nada.
enum CoverWait { saved, other, none }

/// "Esperar a [persona]" a otra hora: se vuelve a mandar a la misma persona con la hora nueva (`shift_cover`). Qué pasa con la alerta lo
/// decide el servidor. [deciding] = la alerta ya sonó y a quien mira le toca decidir; si no, es quien manda gente corriéndole la hora: la
/// primera vez se acepta callada y desde la segunda ([moved]) le suena a [next], y se dice antes de guardar.
Future<CoverWait> showCoverWait(BuildContext context,
    {required String shiftId, required String userId, required String name, DateTime? until, DateTime? asked, bool moved = false, bool deciding = false, bool other = true, String? next}) async {
  final int max;
  try {
    max = (await supabase.rpc('cover_arrival_minutes') as num).toInt();
  } catch (e) {
    if (context.mounted) toast(context, serverSays(e, 'No se pudo cargar hasta qué hora se puede esperar. Revise su conexión.'));
    return CoverWait.none;
  }
  if (!context.mounted) return CoverWait.none;
  final now = DateTime.now();
  final last = now.add(Duration(minutes: max));
  final options = {
    if (asked != null && asked.isAfter(now) && !asked.isAfter(last)) asked,
    ...coverDelayOptions(now: now, until: until ?? now, maxMinutes: max),
  }.toList()..sort();
  if (options.isEmpty) {
    await tellCover(context, 'Todavía no puede cambiar su hora',
        'A $name se le espera a las ${_hm(until!)} y se puede pedir hasta $max minutos desde ahora. Vuelva a intentarlo en unos minutos o mande a otra persona.');
    return CoverWait.none;
  }
  var eta = asked != null && options.contains(asked) ? asked : null;
  var note = '';
  String? error;
  var busy = false;
  final r = await showDialog<CoverWait>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text('Esperar a $name'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                deciding
                    ? '¿Hasta qué hora lo espera? Si a esa hora no llegó, la alerta vuelve a sonar.'
                    : moved
                        ? 'La hora de $name ya se cambió una vez. Si la cambia otra vez, le va a sonar ${alertToNext(next)}, que decide si se le espera o va otra persona.'
                        : 'La hora se puede cambiar una sola vez. Si a esa hora no llegó, la alerta vuelve a sonar y sube ${alertToNext(next)}.',
                style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final o in options)
                ChoiceChip(label: Text(o == asked ? '${_hm(o)} (la que pidió)' : _hm(o)), selected: eta == o, onSelected: (_) => setS(() => eta = o)),
            ]),
            const SizedBox(height: 8),
            TextField(
              maxLength: 200,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(hintText: 'Motivo. Ej.: llamó y ya viene cerca.'),
              onChanged: (v) => note = v,
            ),
            if (error != null) CoverSaveError(error!),
          ]),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx, CoverWait.none), child: const Text('Cancelar')),
          // Sin él donde la misma pantalla ya tiene cómo mandar a alguien.
          if (other) OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: busy ? null : () => Navigator.pop(ctx, CoverWait.other),
            child: const Text('Mandar a otra persona'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: busy
                ? null
                : () async {
                    final missing = eta == null ? 'Elija hasta qué hora.' : note.trim().length < 3 ? 'Escriba el motivo (mínimo 3 letras).' : null;
                    if (missing != null) return setS(() => error = missing);
                    setS(() {
                      error = null;
                      busy = true;
                    });
                    try {
                      await supabase.rpc('shift_cover', params: {
                        'p_shift': shiftId, 'p_covered_by': userId, 'p_from': null, 'p_note': note.trim(),
                        'p_eta': eta!.toUtc().toIso8601String(), 'p_replace': false,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, CoverWait.saved);
                    } catch (e) {
                      if (ctx.mounted) {
                        setS(() {
                          busy = false;
                          error = serverSays(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.');
                        });
                      }
                    }
                  },
            child: Text(moved && !deciding ? 'Avisar' : 'Esperar'),
          ),
        ],
      ),
    ),
  );
  if (r == CoverWait.saved && context.mounted) {
    toast(context, moved && !deciding
        ? 'Listo: le suena ${alertToNext(next)}, que decide si se espera a $name.'
        : 'Listo: se espera a $name hasta las ${_hm(eta!)}. Ya se le avisó.');
  }
  return r ?? CoverWait.none;
}

/// Quién va en camino a un turno o puesto de `site_cover_options` (`on_way`), o null.
Map<String, dynamic>? coverOnWay(Map<String, dynamic>? entry) =>
    entry?['on_way'] is Map ? Map<String, dynamic>.from(entry!['on_way'] as Map) : null;

/// Qué se decidió con quien ya va: no va nadie y se cubre, reemplazarlo, esperarlo a otra hora (ya quedó guardado), o dejarlo así.
enum _OnWay { nobody, replace, waited, leave }

/// Con alguien en camino a [entry]: pregunta si lo reemplaza o lo espera a otra hora, o dice por qué no puede.
Future<_OnWay> _askIfOnWay(BuildContext context, Map<String, dynamic>? entry) async {
  final o = coverOnWay(entry);
  if (o == null) return _OnWay.nobody;
  final name = (o['name'] as String?) ?? 'Alguien';
  if (o['can_replace'] != true) {
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('$name ya va en camino'),
        content: Text('${o['sent_name'] == null ? '' : 'Lo mandó ${o['sent_name']}. '}'
            'Solo el supervisor del sitio o la administración pueden cambiarlo.'),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
      ),
    );
    return _OnWay.leave;
  }
  // Quien va cambia su propia hora con "Me atraso".
  final canWait = o['shift_id'] != null && o['user_id'] != null && o['mine'] != true;
  switch (await _askChange(context, '$name ya va en camino.', wait: canWait ? name : null)) {
    case null:
      return _OnWay.leave;
    case _Change.replace:
      return _OnWay.replace;
    case _Change.wait:
      if (!context.mounted) return _OnWay.leave;
      final w = await showCoverWait(context,
          shiftId: '${o['shift_id']}', userId: '${o['user_id']}', name: name, moved: o['moved'] == true, next: o['next'] as String?,
          until: DateTime.tryParse('${o['until']}')?.toLocal());
      return switch (w) { CoverWait.saved => _OnWay.waited, CoverWait.other => _OnWay.replace, CoverWait.none => _OnWay.leave };
  }
}

/// El motivo por el que "cubrir" no se guardó, dentro de la ventana y a la vista.
class CoverSaveError extends StatelessWidget {
  const CoverSaveError(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        container: true,
        child: Container(
          margin: const EdgeInsets.only(top: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.red.withValues(alpha: 0.08),
            border: Border.all(color: AppColors.red),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.error_outline_rounded, color: AppColors.red, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.w600))),
          ]),
        ),
      );
}

/// "Hora por revisar": el teléfono del guarda cambió de hora (o traía una hora imposible), así que la llegada
/// no recibió puntualidad automática. Quien revisa elige qué hora vale. Devuelve true si se guardó.
Future<bool> showClockReviewDialog(BuildContext context,
    {required String shiftId, required String guardName, DateTime? phoneAt, DateTime? serverAt}) async {
  // La hora del teléfono no se pudo comprobar y ya quedó la del servidor (`private.note_hour`): no hay dos horas entre las que elegir.
  final one = phoneAt != null && serverAt != null && phoneAt.difference(serverAt).inSeconds.abs() < 60;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      Future<void> pick(String decision) async {
        try {
          await supabase.rpc('shift_clock_review', params: {'p_shift': shiftId, 'p_decision': decision});
          if (ctx.mounted) Navigator.pop(ctx, true);
        } catch (e) {
          if (ctx.mounted) toast(ctx, serverSays(e, 'No se pudo guardar. Revise su conexión e intente de nuevo.'));
        }
      }

      return AlertDialog(
        title: const Text('Hora por revisar'),
        content: Text(
            'El teléfono de $guardName cambió de hora o traía una hora imposible, por eso no se calculó si llegó a tiempo. '
            '${one ? 'Quedó la hora en que llegó su aviso.' : '¿Qué hora vale?'}'
            '${phoneAt != null && !one ? '\n\nHora del teléfono: ${_hm(phoneAt)}' : ''}'
            '${serverAt != null ? '\nHora en que llegó al servidor: ${_hm(serverAt)}' : ''}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          if (one)
            FilledButton(onPressed: () => pick('adjust'), child: const Text('Dejar esa hora'))
          else ...[
            OutlinedButton(onPressed: () => pick('adjust'), child: const Text('Usar la del servidor')),
            FilledButton(onPressed: () => pick('accept'), child: const Text('Aceptar la del teléfono')),
          ],
        ],
      );
    },
  );
  return ok == true;
}

/// Botón-atajo "Cubrir turno": busca los turnos que se pueden cubrir ahora (en el puesto, por llegar, sin llegada…) y abre
/// el mismo diálogo. Se cubre un PUESTO: desde una alerta llega en [postId] y solo se ofrece ese; desde la ficha del sitio
/// se elige. Con [guardId] sale ya escogido ese guarda. Devuelve true si se guardó.
Future<bool> showSiteCoverPicker(BuildContext context, String siteId, {String? postId, String? guardId}) async {
  List<Map<String, dynamic>> shifts;
  List<Map<String, dynamic>> posts;
  bool mine;
  try {
    (:shifts, :posts, :mine) = await _coverOptions(siteId);
  } catch (e) {
    if (context.mounted) toast(context, serverSays(e, 'No se pudo cargar los turnos. Revise su conexión.'));
    return false;
  }
  if (!context.mounted) return false;
  if (postId != null) {
    posts = [for (final p in posts) if (p['id'] == postId) p];
    shifts = [for (final s in shifts) if (s['post_id'] == postId) s];
  }
  if (posts.isEmpty && shifts.isEmpty) {
    toast(context, 'Ahí no hay ninguna alerta de puesto sin guarda: no hay nada que cubrir.');
    return false;
  }
  final several = posts.length > 1; // hay que decir a cuál va
  Future<bool> openCover(Map<String, dynamic>? post) async {
    final way = await _askIfOnWay(context, post);
    if (way == _OnWay.waited) return true;
    if (way == _OnWay.leave || !context.mounted) return false;
    final ok = await showCoverDialog(context,
        siteId: siteId,
        postId: post?['id'] as String? ?? postId,
        postName: post?['name'] as String?,
        guardName: 'el sitio',
        inPerson: mine,
        replace: way == _OnWay.replace,
        onWay: coverOnWay(post),
        guardId: guardId,
        fixedUntil: DateTime.tryParse(post?['covers_until'] as String? ?? '')?.toLocal());
    if (ok && context.mounted) await _tellSent(context, siteId, postId: post?['id'] as String? ?? postId, name: post?['name'] as String?);
    return ok;
  }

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
                  '${fmtSpan(DateTime.parse('${s['starts_at']}').toLocal(), DateTime.parse('${s['ends_at']}').toLocal())}'
                  '${coverOnWay(s) == null ? '' : ' · ${coverOnWay(s)!['name'] ?? 'alguien'} ya va en camino'}'),
              onTap: () => Navigator.pop(ctx, s),
            ),
          for (final p in posts)
            ListTile(
              leading: const Icon(Icons.add_circle_outline_rounded),
              title: Text(p['name'] == null ? 'El sitio está sin guarda' : '${p['name']} está sin guarda'),
              subtitle: Text(coverOnWay(p) == null
                  ? 'Crea un turno de cobertura y elige quién cubre'
                  : '${coverOnWay(p)!['name'] ?? 'Alguien'} ya va en camino'),
              onTap: () => Navigator.pop(ctx, {'open': true, 'cover_post': p}),
            ),
        ]),
      ),
    );
  }
  if (pick == null || !context.mounted) return false;
  if (pick['open'] == true) return openCover(pick['cover_post'] as Map<String, dynamic>?);
  final way = await _askIfOnWay(context, pick);
  if (way == _OnWay.waited) return true;
  if (way == _OnWay.leave || !context.mounted) return false;
  final ok = await showCoverDialog(context,
      shiftId: '${pick['shift_id']}',
      postName: posts.isEmpty ? null : pick['post'] as String?,
      guardName: (pick['guard'] as String?) ?? 'el guarda',
      inPerson: mine,
      replace: way == _OnWay.replace,
      onWay: coverOnWay(pick),
      guardId: guardId);
  if (ok && context.mounted) await _tellSent(context, siteId, postId: pick['post_id'] as String?, name: pick['post'] as String?);
  return ok;
}

/// Quedó guardado: hasta qué hora se espera a quien va y qué pasa si no llega. Lo contesta el servidor, que es quien lo decidió.
Future<void> _tellSent(BuildContext context, String siteId, {String? postId, String? name}) async {
  // Si esta lectura falla, el envío ya quedó guardado: solo no se puede decir la hora.
  final o = (await loadPart(_coverOptions(siteId).then((r) => [
            for (final p in r.posts) if (p['id'] == postId) coverOnWay(p),
            for (final s in r.shifts) if (s['post_id'] == postId) coverOnWay(s),
          ].nonNulls.firstOrNull)))
      .or(null);
  if (!context.mounted) return;
  final until = DateTime.tryParse('${o?['until']}');
  toast(context, o == null || until == null
      ? 'Quedó guardado. En la alerta se ve quién va y hasta qué hora se le espera.'
      : 'Se espera a ${o['name'] ?? 'quien va'} en ${name ?? 'el sitio'} hasta las ${_hm(until)}. Si a esa hora no llegó, la alerta vuelve y le suena ${alertToNext(o['next'] as String?)}.');
}

/// ¿Hay ahora un puesto de ese sitio que pide guarda? Es lo mismo que mira la ventana de cubrir al abrirse.
Future<bool> siteAsksForGuard(String siteId) async {
  final o = await _coverOptions(siteId);
  return o.posts.isNotEmpty || o.shifts.isNotEmpty;
}

/// Qué se puede cubrir ahora en el sitio: turnos y puestos con una alerta de que les falta gente. [mine]: el sitio es de
/// los suyos (lo contesta la base); si no, lo mira como monitoreo.
Future<({List<Map<String, dynamic>> shifts, List<Map<String, dynamic>> posts, bool mine})> _coverOptions(String siteId) async {
  final r = Map<String, dynamic>.from(await supabase.rpc('site_cover_options', params: {'p_site': siteId}) as Map);
  List<Map<String, dynamic>> list(String k) => [for (final x in (r[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
  return (shifts: list('shifts'), posts: list('posts'), mine: r['sender'] == 'manager');
}

/// Nombre de la acción secundaria que sale en vez de "cubrir" cuando ya va alguien en camino a ese puesto.
const coverReplaceLabel = 'Cambiar a quien va';

/// "Cubrir turno" en la ficha del sitio. Solo aparece si hay una alerta de puesto sin guarda; se vuelve a preguntar cada vez
/// que la ficha se recarga ([tick] cambia).
class SiteCoverButton extends StatefulWidget {
  const SiteCoverButton({super.key, required this.siteId, required this.tick});
  final String siteId;
  final Object? tick;

  @override
  State<SiteCoverButton> createState() => _SiteCoverButtonState();
}

class _SiteCoverButtonState extends State<SiteCoverButton> {
  bool _show = false;
  // Todo lo que se puede cubrir ya tiene a alguien en camino: no se ofrece cubrir, solo cambiar a quien va.
  bool _onWay = false;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(SiteCoverButton old) {
    super.didUpdateWidget(old);
    if (old.tick != widget.tick || old.siteId != widget.siteId) _load();
  }

  Future<void> _load() async {
    try {
      final o = await _coverOptions(widget.siteId);
      if (!mounted) return;
      setState(() {
        final all = [...o.shifts, ...o.posts];
        _onWay = all.isNotEmpty && all.every((x) => coverOnWay(x) != null);
        // Con alguien en camino el botón sale solo para quien puede cambiarlo.
        _show = all.isNotEmpty && (!_onWay || all.any((x) => coverOnWay(x)?['can_replace'] == true));
        _state.ok();
      });
    } catch (_) {
      // Sin botón y sin decir nada parecería que no falta nadie.
      if (mounted) setState(_state.fail);
    }
  }

  @override
  Widget build(BuildContext context) => _state.failed && !_show
      ? StaleStrip.card(since: _state.at, what: 'si falta cubrir un puesto', onRetry: _load)
      : !_show
      ? const SizedBox.shrink()
      : OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () async {
            await showSiteCoverPicker(context, widget.siteId);
          },
          icon: Icon(_onWay ? Icons.published_with_changes_rounded : Icons.swap_horiz_rounded, size: 19),
          label: Text(_onWay ? coverReplaceLabel : 'Cubrir turno'),
        );
}
