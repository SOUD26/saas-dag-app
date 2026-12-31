import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart' show timeOf;
import '../admin/admin_ui.dart' show toast;
import 'post_state.dart';

/// Cambiar de puesto a un guarda que está de turno, o intercambiarlo con otro (reglas base 1 y 3). Quién puede, si se puede y qué
/// pasa lo decide el servidor (`post_move`); aquí se escoge, se confirma y se lee la respuesta.

/// El turno que se le puede cambiar a este guarda de `on_duty`, o null si no tiene turno o quien mira no puede.
String? movableShift(Map<dynamic, dynamic> g) {
  final shift = (g['duty'] as Map?)?['shift'] as Map?;
  return shift?['can_move'] == true ? shift!['id'] as String? : null;
}

/// El puesto de su turno. No siempre es el que tiene: quizá ya lo cambiaron y todavía no se ha pasado.
Object? _postOfShift(Map<dynamic, dynamic> g) => ((g['duty'] as Map?)?['shift'] as Map?)?['post_id'] ?? g['post_id'];

/// Los puestos a los que se puede pasar: todos los del sitio menos el de su turno.
List<PostState> postsToMove(Map<dynamic, dynamic> g, List<PostState>? posts) => [
      for (final p in posts ?? const <PostState>[])
        if (p.id != _postOfShift(g)) p
    ];

/// Ya lo cambiaron y sigue en el puesto de antes: a cuál tiene que pasarse. Null si no.
String? movingTo(Map<dynamic, dynamic> g, List<PostState>? posts) {
  final to = _postOfShift(g);
  if (to == g['post_id']) return null;
  return [for (final p in posts ?? const <PostState>[]) if (p.id == to) p.name].firstOrNull;
}

/// Lo que pasa si sigue, antes de confirmar.
String moveNotice({required String guard, required String from, required PostState to}) {
  final there = to.people.map((p) => p.name).join(' y ');
  if (there.isNotEmpty) {
    return '${to.name} lo tiene $there. Si es su turno, en el siguiente paso puede intercambiarlos. '
        'Si no, $guard pasa de $from a ${to.name} y lo releva cuando lo reciba.';
  }
  return '$guard pasa de $from a ${to.name}. Al cambiarlo verá hasta qué hora tiene para recibirlo: si no, ${to.name} va a sonar. '
      '$from queda sin guarda cuando salga y también suena si nadie lo recibe.';
}

/// Lo que se dice al terminar. [r]: la respuesta de `post_move`.
String moveResult(Map<dynamic, dynamic> r, {required String guard, required String to}) {
  final rings = DateTime.tryParse('${r['rings_at'] ?? ''}')?.toLocal();
  return [
    r['how'] == 'swapped' ? 'Listo. A los dos les llegó el aviso.' : 'Listo. A $guard le llegó el aviso.',
    if (rings != null) 'Si a las ${timeOf(rings)} no ha recibido $to, va a sonar.',
  ].join(' ');
}

/// El camino completo. Devuelve true si algo cambió y hay que volver a cargar la pantalla.
Future<bool> moveGuard(BuildContext context, Map<dynamic, dynamic> g, List<PostState>? posts) async {
  final shift = movableShift(g);
  final options = postsToMove(g, posts);
  if (shift == null || options.isEmpty) return false;
  final guard = (g['name'] as String?) ?? 'El guarda';
  final from = movingTo(g, posts) ?? (g['post'] as String?) ?? 'su puesto';
  while (context.mounted) {
    final to = options.length == 1 ? options.first : await _pick(context, guard, options);
    if (to == null || !context.mounted) return false;
    final go = await _ask(context, '¿Pasar a $guard a ${to.name}?', moveNotice(guard: guard, from: from, to: to), yes: 'Cambiar', no: 'No cambiar');
    if (!go) return false;
    try {
      var move = await _move(shift, to.id, swap: false);
      if (move.taken case final taken?) {
        if (!context.mounted) return false;
        final swap = await _ask(context, '${to.name} es de otro guarda', taken, yes: 'Intercambiar', no: options.length == 1 ? 'No cambiar' : 'Escoger otro');
        if (!swap) {
          if (options.length == 1) return false;
          continue;
        }
        move = await _move(shift, to.id, swap: true);
      }
      if (context.mounted) toast(context, moveResult(move.reply, guard: guard, to: to.name));
      return true;
    } on PostgrestException catch (e) {
      // Lo que el servidor explica se lee tal cual, y con tiempo: dice qué hacer.
      if (context.mounted) {
        await _tell(context, 'No se cambió', const {'22023', '42501'}.contains(e.code) ? e.message : 'El sistema no lo pudo guardar. Vuelva a intentar.');
      }
      return e.code == '22023';
    } catch (_) {
      if (context.mounted) await _tell(context, 'No se sabe si se cambió', 'Se cortó la conexión. Revise en qué puesto sale $guard antes de repetirlo.');
      return true;
    }
  }
  return false;
}

/// [reply]: lo que contestó el servidor. [taken]: el puesto es de otro guarda (PM001) y esto le explica a la persona qué cambia si los intercambia.
Future<({Map reply, String? taken})> _move(String shift, String post, {required bool swap}) async {
  try {
    final reply = await supabase.rpc('post_move', params: {'p_shift': shift, 'p_post': post, 'p_swap': swap}) as Map;
    return (reply: reply, taken: null);
  } on PostgrestException catch (e) {
    if (swap || e.code != 'PM001') rethrow;
    return (reply: const {}, taken: e.message);
  }
}

Future<PostState?> _pick(BuildContext context, String guard, List<PostState> options) => showDialog<PostState>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text('¿A qué puesto pasa $guard?'),
        children: [
          for (final p in options)
            SimpleDialogOption(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
              onPressed: () => Navigator.pop(ctx, p),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                Text(p.text(), style: const TextStyle(color: AppColors.muted, fontSize: 13.5)),
              ]),
            ),
        ],
      ),
    );

Future<bool> _ask(BuildContext context, String title, String text, {required String yes, required String no}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 400, child: Text(text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(no)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(yes)),
        ],
      ),
    ) ??
    false;

Future<void> _tell(BuildContext context, String title, String text) => showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 400, child: Text(text)),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Entendido'))],
      ),
    );
