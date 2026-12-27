import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../entry_qr/entry_outbox.dart';
import '../../entry_qr/entry_qr.dart';
import '../../entry_qr/entry_scan.dart';
import '../../place.dart';
import '../../push/native_alarm.dart';
import '../../supabase.dart';
import '../../util/clock.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show toast;
import '../guard/readers.dart' show newId;
import 'cover_cant_arrive.dart';
import 'cover_delay.dart';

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

/// Lo que acompaña a la franja "Va a cubrir": según el sitio (con QR en la entrada o no) y según se mire desde la app o la web.
String coverHintFor(String? siteId, {bool? button}) => EntryQr.hashFor(siteId) != null
    ? '$entryScanHint${button ?? coverButtonHere ? '' : ' Se escanea desde la app del teléfono.'}'
    : (button ?? coverButtonHere ? coverAppHint : coverWebHint);

/// El botón de llegada con el nombre que toca. Si la llegada ya se escaneó y espera señal, lo dice en vez del botón.
class CoverArriveAction extends StatelessWidget {
  const CoverArriveAction({super.key, required this.shiftId, required this.siteId, required this.builder});
  final String shiftId;
  final String? siteId;
  final Widget Function(String label, IconData icon) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([EntryQr.sites, EntryOutbox.waiting]),
        builder: (_, __) => EntryOutbox.waiting.value.contains(shiftId)
            ? const Text(coverWaitingHint, style: TextStyle(fontWeight: FontWeight.w700))
            : EntryQr.hashFor(siteId) != null
                ? builder(entryScanLabel, Icons.qr_code_scanner_rounded)
                : builder('Llegué al sitio', Icons.where_to_vote_rounded),
      );
}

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
/// sin ubicación, no, y dice qué hacer. En un sitio marcado sin GPS se acepta sin ubicación, con la llave (contrato de turnos
/// R17) y, si tiene QR en la entrada, escaneándolo (R18): el servidor contesta `need_qr`; sin internet se usa lo último que se
/// supo del sitio y la llegada espera en el teléfono. Muestra el resultado y devuelve true si quedó marcada o guardada.
Future<bool> coverArrive(BuildContext context, String shiftId, {required String? siteId}) async {
  final place = await askLocationForCover() ? await placeNow() : Place.none;
  if (place.hasFix) unawaited(sendPlaceEvidence('arrival', shiftId, place));
  try {
    Map<String, dynamic> m;
    try {
      m = await sendCoverArrival(shiftId, place, const {'ask': true});
    } catch (e) {
      // Sin red o con el servidor caído, en un sitio con QR se escanea igual y la llegada espera en el teléfono.
      if (EntryOutbox.isFinal(e) || EntryQr.hashFor(siteId) == null) rethrow;
      m = const {'need_qr': true};
    }
    if (m['need_qr'] == true && siteId != null) {
      if (m['h'] != null) EntryQr.know(siteId, '${m['h']}');
      return context.mounted ? await _arriveWithQr(context, shiftId, siteId, place) : false;
    }
    final ok = m['ok'] == true;
    if (ok) coverChanged.value++;
    if (context.mounted) {
      if (ok) {
        toast(context, m['already'] == true ? 'Su llegada ya estaba marcada.' : _arrived);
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

const _arrived = 'Llegada marcada. El puesto queda cubierto.';

/// Lo que se dice mientras una llegada escaneada sin internet espera en el teléfono.
const coverWaitingHint = 'Su llegada está guardada en este teléfono con su hora: se envía sola al volver la señal, con la app abierta.';

Future<bool> _arriveWithQr(BuildContext context, String shiftId, String siteId, Place place) async {
  final id = newId();
  final proof = await askEntry(context, siteId: siteId, id: id);
  if (proof == null) return false;
  final r = await EntryOutbox.add(
      id: id, shiftId: shiftId, place: place, photo: proof.photo, entry: proof.toJson(id, now: place, last: await lastKnownPlace()));
  coverChanged.value++;
  if (context.mounted) {
    switch (r.state) {
      case EntryState.sent:
        toast(context, _arrived);
      case EntryState.waiting:
        toast(context, coverWaitingHint);
      case EntryState.late || EntryState.refused:
        await _tell(context, r);
    }
  }
  return r.state == EntryState.sent || r.state == EntryState.waiting;
}

Future<void> _tell(BuildContext context, EntryResult r) => coverNotArrived(context, r.message ?? 'No se pudo marcar la llegada.',
    title: r.state == EntryState.late ? 'Su llegada no cuenta como cobertura' : 'La llegada no quedó marcada');

/// Manda las llegadas que esperaban señal y dice las que no quedaron como llegada.
Future<void> flushCoverArrivals(BuildContext context) async {
  final before = EntryOutbox.waiting.value;
  final noticesBefore = CoverOutbox.waiting.value;
  final tell = await EntryOutbox.flush();
  // Lo que dijo quien va ("no puedo llegar", "me atraso") y esperaba señal sale por el mismo camino.
  final notices = await CoverOutbox.flush();
  if (!setEquals(before, EntryOutbox.waiting.value) || !setEquals(noticesBefore, CoverOutbox.waiting.value)) coverChanged.value++;
  for (final r in notices) {
    if (!context.mounted) return;
    await tellCover(context, r.state == CoverNoticeState.refused ? '${r.kind.label} no se registró' : 'Su aviso ya salió',
        r.message ?? 'El servidor no lo aceptó.');
  }
  for (final r in tell) {
    if (context.mounted) await _tell(context, r);
  }
}

/// La llegada no se aceptó: por qué y qué hacer. Se queda en pantalla hasta que la persona la lea.
Future<void> coverNotArrived(BuildContext context, String message, {String title = 'La llegada no quedó marcada'}) => showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Entendido'))],
      ),
    );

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
    final siteId = it['site_id'] as String?;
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
            child: ValueListenableBuilder(
              valueListenable: EntryQr.sites,
              builder: (_, __, ___) => Text(
                'Va a cubrir ${it['site_name']}${it['for_name'] == null ? '' : ' (turno de ${it['for_name']})'}. '
                'Llegue antes de las ${fmtWhen(DateTime.parse('${it['deadline']}').toLocal())}. '
                '${coverHintFor(siteId, button: here)}',
                maxLines: 6,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          ),
        ]),
        // El tema pone a los botones ancho infinito: va debajo, nunca dentro de un Row.
        if (here) ...[
          const SizedBox(height: 10),
          CoverArriveAction(
            shiftId: '${it['shift_id']}',
            siteId: siteId,
            builder: (label, _) => FilledButton(onPressed: onArrive, child: Text(label)),
          ),
        ],
        // Quien va en camino y se atrasa o no puede llegar lo dice aquí (también desde la web).
        CoverDelayButton(item: it, onDone: () => coverChanged.value++),
        CantArriveButton(shiftId: '${it['shift_id']}', siteName: it['site_name'] as String?, onDone: () => coverChanged.value++),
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
      if ((r as List).isNotEmpty) unawaited(EntryQr.load());
      Map<String, dynamic>? m;
      for (final x in r) {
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
    final ok = await coverArrive(context, widget.shiftId, siteId: _mine?['site_id'] as String?);
    if (mounted) setState(() => _busy = false);
    if (!ok) return;
    await widget.onChanged?.call();
    await _load();
  }

  /// Avisó que se atrasa o que no llega.
  Future<void> _told() async {
    coverChanged.value++;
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
          CoverArriveAction(
            shiftId: widget.shiftId,
            siteId: it['site_id'] as String?,
            builder: (label, icon) => FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: _busy ? null : _arrive,
              icon: Icon(icon),
              label: Text(label),
            ),
          )
        else
          Text(coverHintFor(it['site_id'] as String?)),
        CoverDelayButton(item: it, onDone: _told),
        CantArriveButton(shiftId: widget.shiftId, siteName: it['site_name'] as String?, onDone: _told),
      ]),
    );
  }
}
