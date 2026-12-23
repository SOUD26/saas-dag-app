import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show setEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../entry_qr/entry_outbox.dart' show EntryOutbox;
import '../../errors/error_reporter.dart';
import '../../phone_clock.dart';
import '../../supabase.dart';
import '../../theme.dart';

/// "No puedo llegar" (Isaac, 23 dic): quien va en camino a cubrir un puesto avisa que no llega. El servidor
/// (`cover_cant_arrive`) devuelve la alerta a rojo al instante, con el motivo, sin esperar a que venza su hora, y la
/// persona deja de estar "en camino". No es una falta: queda en el caso para que la administración decida.
///
/// El aviso se guarda en el teléfono ANTES de enviarse: sin señal queda esperando, la pantalla lo dice y sale solo al
/// volver ([CantArriveOutbox.flush], desde las mismas franjas que mandan las llegadas). Repetirlo no hace nada en el servidor.

/// Motivos, en un toque. La llave es la que entiende el servidor.
const cantArriveReasons = <String, String>{
  'averia': 'Accidente o avería',
  'emergencia': 'Emergencia',
  'otro': 'Otro motivo',
};

const cantArriveLabel = 'No puedo llegar';

/// Lo que se dice en vez del botón mientras el aviso espera señal.
const cantArriveWaitingHint =
    'Sin señal: su aviso de que no puede llegar está guardado y sale solo al volver la señal. Si puede, avise también por teléfono.';

/// Cómo quedó un aviso: lo recibió el servidor, espera señal o el servidor dijo que no ([message] dice por qué).
enum CantArriveState { sent, waiting, refused }

typedef CantArriveResult = ({CantArriveState state, String? message});

/// Avisos de "no puedo llegar" que esperan señal. Uno por turno de cobertura.
class CantArriveOutbox {
  CantArriveOutbox._();

  /// Turnos cuyo aviso espera señal.
  static final ValueNotifier<Set<String>> waiting = ValueNotifier(const {});

  static Future<void> _last = Future.value();

  /// Solo para pruebas: cada prueba corre con su propio reloj, y una espera heredada de la anterior no termina nunca.
  @visibleForTesting
  static void resetForTest() {
    _last = Future.value();
    waiting.value = const {};
  }

  static String? get _key => switch (supabase.auth.currentUser?.id) { final uid? => 'cant_arrive_outbox_$uid', _ => null };

  static Future<List<Map<String, dynamic>>> _read(String key) async => [
        for (final x in jsonDecode((await SharedPreferences.getInstance()).getString(key) ?? '[]') as List)
          Map<String, dynamic>.from(x as Map),
      ];

  static Future<void> _write(String key, List<Map<String, dynamic>> l) async {
    await (await SharedPreferences.getInstance()).setString(key, jsonEncode(l));
    final now = {for (final x in l) '${x['shift_id']}'};
    if (!setEquals(now, waiting.value)) waiting.value = now;
  }

  /// Uno a la vez: el toque de la persona y el envío de lo que esperaba no se pisan.
  static Future<T> _turn<T>(Future<T> Function() job) async {
    final before = _last;
    final gate = Completer<void>();
    _last = gate.future;
    await before;
    try {
      return await job();
    } finally {
      gate.complete();
    }
  }

  /// Guarda el aviso y lo intenta enviar ya.
  static Future<CantArriveResult> add({required String shiftId, required String reason, String? note}) => _turn(() async {
        final key = _key;
        if (key == null) throw StateError('sin sesión');
        final item = <String, dynamic>{
          'shift_id': shiftId,
          'reason': reason,
          'note': note,
          'at': DateTime.now().toUtc().toIso8601String(),
          'clock': await PhoneClock.stamp(),
        };
        await _write(key, [for (final x in await _read(key)) if (x['shift_id'] != shiftId) x, item]);
        return _send(key, item);
      });

  /// Manda lo que espera. Devuelve los que el servidor rechazó, para decírselo a la persona.
  static Future<List<CantArriveResult>> flush() => _turn(() async {
        final key = _key;
        if (key == null) return const [];
        final l = await _read(key);
        await _write(key, l); // al abrir la app, [waiting] se llena desde lo guardado
        final tell = <CantArriveResult>[];
        for (final item in l) {
          final r = await _send(key, item);
          if (r.state == CantArriveState.refused) tell.add(r);
        }
        return tell;
      });

  static Future<CantArriveResult> _send(String key, Map<String, dynamic> item) async {
    try {
      await supabase.rpc('cover_cant_arrive', params: {
        'p_shift': item['shift_id'],
        'p_reason': item['reason'],
        'p_note': item['note'],
        'p_happened_at': item['at'],
        // Con esto el servidor sabe a qué hora fue aunque el reloj del teléfono esté mal (misma regla que una llegada).
        'p_clock': await PhoneClock.toSend((item['clock'] as Map?)?.cast<String, dynamic>()),
      }).timeout(const Duration(seconds: 20));
      await _drop(key, item);
      return (state: CantArriveState.sent, message: null);
    } catch (e) {
      if (!EntryOutbox.isFinal(e)) {
        ErrorReporter.reportUnlessOffline(e, StackTrace.current, area: 'no-puedo-llegar');
        return (state: CantArriveState.waiting, message: null);
      }
      await _drop(key, item);
      return (state: CantArriveState.refused, message: (e as PostgrestException).message);
    }
  }

  static Future<void> _drop(String key, Map<String, dynamic> item) async =>
      _write(key, [for (final x in await _read(key)) if (x['shift_id'] != item['shift_id']) x]);
}

/// Pregunta el motivo y avisa. Devuelve true si el aviso quedó enviado o guardado para salir al volver la señal.
/// Lo que pasó se dice en una ventana que se queda hasta que la persona la lea.
Future<bool> askCantArrive(BuildContext context, {required String shiftId, String? siteName}) async {
  var reason = 'averia';
  var note = '';
  String? error;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: const Text('¿No puede llegar?'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
                'La alerta de ${siteName ?? 'ese puesto'} vuelve a rojo ahora mismo para que manden a otra persona. '
                'Usted deja de ir.',
                style: const TextStyle(color: AppColors.muted)),
            const SizedBox(height: 4),
            for (final e in cantArriveReasons.entries)
              RadioListTile<String>(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: e.key,
                groupValue: reason,
                onChanged: (v) => setS(() => reason = v ?? reason),
                title: Text(e.value),
              ),
            TextField(
              maxLength: 200,
              minLines: 1,
              maxLines: 3,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(hintText: reason == 'otro' ? '¿Qué pasó?' : '¿Qué pasó? (opcional)'),
              onChanged: (v) => note = v,
            ),
            if (error != null)
              Text(error!, key: const Key('cant-arrive-error'), style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Sí voy a llegar')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44), backgroundColor: AppColors.danger),
            onPressed: () {
              if (reason == 'otro' && note.trim().length < 3) {
                setS(() => error = 'Escriba qué pasó (mínimo 3 letras).');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Avisar que no llego'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return false;
  // Sin señal no falla: queda guardado (waiting). Si ni siquiera se pudo guardar en el teléfono, el error sigue su camino.
  final r = await CantArriveOutbox.add(shiftId: shiftId, reason: reason, note: note.trim().isEmpty ? null : note.trim());
  if (!context.mounted) return r.state != CantArriveState.refused;
  switch (r.state) {
    case CantArriveState.sent:
      await _tell(context, 'Avisado', 'La alerta volvió a rojo y ya saben que usted no llega. Van a mandar a otra persona.');
    case CantArriveState.waiting:
      await _tell(context, 'Guardado, sin señal', cantArriveWaitingHint);
    case CantArriveState.refused:
      await _tell(context, 'El aviso no se registró', r.message ?? 'El servidor no lo aceptó.');
  }
  return r.state != CantArriveState.refused;
}

Future<void> _tell(BuildContext context, String title, String message) => showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
      ),
    );

/// El botón "No puedo llegar" de quien va en camino. Mientras su aviso espera señal, lo dice en vez del botón.
/// Es una acción secundaria (botón de texto), siempre debajo de la de llegar: nunca tapa ni compite con el SOS.
class CantArriveButton extends StatelessWidget {
  const CantArriveButton({super.key, required this.shiftId, this.siteName, this.onDone});
  final String shiftId;
  final String? siteName;
  final FutureOr<void> Function()? onDone;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Set<String>>(
        valueListenable: CantArriveOutbox.waiting,
        builder: (_, w, __) => w.contains(shiftId)
            ? const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(cantArriveWaitingHint, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
              )
            : Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44), foregroundColor: AppColors.danger),
                  onPressed: () async {
                    if (await askCantArrive(context, shiftId: shiftId, siteName: siteName)) await onDone?.call();
                  },
                  icon: const Icon(Icons.report_gmailerrorred_rounded, size: 19),
                  label: const Text(cantArriveLabel),
                ),
              ),
      );
}
