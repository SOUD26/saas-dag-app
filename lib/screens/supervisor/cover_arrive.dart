import 'dart:async';

import '../../widgets/load_state.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../panic/panic_ticket.dart';
import '../../place.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show toast;
import '../guard/phone_gate.dart' show PhoneId;

/// Cambia cada vez que esta persona dice que cubre, llega o se va: las franjas se actualizan al momento.
final coverChanged = ValueNotifier<int>(0);

/// El botón "Llegué al sitio" es solo de la app del teléfono (contrato de turnos R17, Isaac 22 dic): después de tocarlo el
/// teléfono es el que dice si la persona sigue ahí, y una página web no puede.
bool get coverButtonHere => NativeAlarm.available;

/// Lo que se dice en vez del botón cuando se mira desde la web.
const coverWebHint =
    'La llegada se marca sola al entrar al sitio, con el GPS encendido. Si el sitio trabaja sin GPS, márquela desde la app del teléfono.';

/// Lo que acompaña al botón en la app.
const coverAppHint = 'Su llegada se marca sola al entrar al sitio, con el GPS encendido; si no, toque el botón.';

/// Pide el permiso de ubicación (si falta). Devuelve si quedó concedido.
Future<bool> askLocationForCover() async {
  try {
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
    return perm != LocationPermission.denied && perm != LocationPermission.deniedForever;
  } catch (e) {
    debugPrint('Cubrir: no se pudo pedir la ubicación ($e)');
    return false;
  }
}

/// La ubicación de ESTE momento. Con el GPS apagado el teléfono devuelve la última que recuerda: esa no prueba dónde está ahora.
Future<Place> placeNow() async {
  final p = await readPlace(limit: const Duration(seconds: 20));
  final at = p.at;
  return at == null || DateTime.now().difference(at) > const Duration(minutes: 2) ? Place.none : p;
}

/// "Llegué al sitio". Manda la ubicación del momento y la llave de este teléfono. El servidor decide: adentro, llegó; lejos o
/// sin ubicación, no, y dice qué hacer. Solo en un sitio marcado sin GPS se acepta sin ubicación, con la llave (contrato de
/// turnos R17). Muestra el resultado y devuelve true si quedó marcada.
Future<bool> coverArrive(BuildContext context, String shiftId) async {
  final place = await askLocationForCover() ? await placeNow() : Place.none;
  try {
    final ticket = await _phoneTicket();
    if (ticket == null) {
      // Sin la llave el servidor no sabría que este teléfono calló: no se marca a medias.
      if (context.mounted) {
        await coverNotArrived(context, 'No se pudo comprobar este teléfono. Revise su conexión y toque otra vez.');
      }
      return false;
    }
    var m = await _send(shiftId, place, ticket);
    // La llave guardada venció o es de otra vez: se pide una nueva y se intenta de nuevo.
    if (m['need_key'] == true) m = await _send(shiftId, place, await _phoneTicket(renew: true));
    if (place.hasFix) unawaited(sendPlaceEvidence('arrival', shiftId, place));
    final ok = m['ok'] == true;
    if (ok) coverChanged.value++;
    if (context.mounted) {
      if (ok) {
        toast(context, m['already'] == true ? 'Su llegada ya estaba marcada.' : 'Llegada marcada. El puesto queda cubierto.');
      } else {
        await coverNotArrived(context, '${m['message'] ?? 'No se pudo marcar la llegada.'}');
      }
    }
    return ok;
  } catch (e) {
    if (context.mounted) {
      toast(
          context,
          e is PostgrestException && e.message.isNotEmpty && !e.message.startsWith('no autorizado')
              ? e.message
              : 'No se pudo marcar la llegada. Revise su conexión e intente de nuevo.');
    }
    return false;
  }
}

/// La llegada no se aceptó: por qué y qué hacer. Se queda en pantalla hasta que la persona la lea.
Future<void> coverNotArrived(BuildContext context, String message) => showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('La llegada no quedó marcada'),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
      ),
    );

Future<Map<String, dynamic>> _send(String shiftId, Place place, String? ticket) async =>
    Map<String, dynamic>.from(await supabase.rpc('shift_cover_arrive', params: {
      'p_shift': shiftId,
      'p_lat': place.lat,
      'p_lng': place.lng,
      'p_accuracy_m': place.accuracyM,
      'p_is_mocked': place.mocked,
      'p_ticket': ticket,
    }) as Map);

Future<String?> _phoneTicket({bool renew = false}) async {
  final uid = supabase.auth.currentUser?.id;
  if (uid == null || !coverButtonHere) return null;
  final saved = renew ? null : await PanicTicket.tokenFor(uid);
  if (saved != null) return saved;
  await PanicTicket.refresh(uid, phoneKey: await PhoneId.get());
  return PanicTicket.tokenFor(uid);
}

/// Una cobertura en camino (una fila de `my_cover_pending`). [onArrive] null = ocupado; en la web no hay botón.
class CoverPendingCard extends StatelessWidget {
  const CoverPendingCard({super.key, required this.item, required this.onArrive, this.button});
  final Map<String, dynamic> item;
  final VoidCallback? onArrive;
  final bool? button; // solo para pruebas; null = según dónde corre la app

  @override
  Widget build(BuildContext context) {
    final it = item;
    final here = button ?? coverButtonHere;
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
              'Llegue antes de las ${fmtWhen(DateTime.parse('${it['deadline']}').toLocal())}. '
              '${here ? coverAppHint : coverWebHint}',
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
          ),
        ]),
        // El tema pone a los botones ancho infinito: va debajo, nunca dentro de un Row.
        if (here) ...[
          const SizedBox(height: 10),
          FilledButton(onPressed: onArrive, child: const Text('Llegué al sitio')),
        ],
      ]),
    );
  }
}

/// "Usted va en camino" y su botón grande "Llegué al sitio", para quien dijo que cubre ese turno (si lo ve otra persona no
/// aparece). Es la acción principal de la ficha del sitio mientras esté "En camino".
class CoverArriveButton extends StatefulWidget {
  const CoverArriveButton({super.key, required this.shiftId, this.onChanged});
  final String shiftId;
  final Future<void> Function()? onChanged;

  @override
  State<CoverArriveButton> createState() => _CoverArriveButtonState();
}

class _CoverArriveButtonState extends State<CoverArriveButton> {
  final LoadState _state = LoadState();
  Map<String, dynamic>? _mine;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('my_cover_pending');
      Map<String, dynamic>? m;
      for (final x in (r as List)) {
        final it = Map<String, dynamic>.from(x as Map);
        if ('${it['shift_id']}' == widget.shiftId) m = it;
      }
      if (mounted) {
        setState(() {
          _mine = m;
          _state.ok();
        });
      }
    } catch (e) {
      debugPrint('En camino: no se pudo preguntar ($e)');
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _arrive() async {
    setState(() => _busy = true);
    final ok = await coverArrive(context, widget.shiftId);
    if (mounted) setState(() => _busy = false);
    if (!ok) return;
    await widget.onChanged?.call();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final it = _mine;
    final strip = StaleStrip.card(since: _state.at, what: 'si usted va en camino', onRetry: _load);
    if (it == null) return _state.failed ? strip : const SizedBox.shrink();
    final dl = DateTime.tryParse('${it['deadline']}')?.toLocal();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_state.failed) ...[strip, const SizedBox(height: 8)],
        Text('Usted va en camino${dl == null ? '' : ' · llegue antes de las ${fmtWhen(dl)}'}',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        const SizedBox(height: 8),
        if (coverButtonHere)
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
            onPressed: _busy ? null : _arrive,
            icon: const Icon(Icons.where_to_vote_rounded),
            label: const Text('Llegué al sitio'),
          )
        else
          const Text(coverWebHint),
      ]),
    );
  }
}
