import 'package:flutter/material.dart';

import '../../entry_qr/entry_qr.dart';
import '../../entry_qr/entry_scan.dart';
import '../../notebook/note_ui.dart';
import '../../place.dart';
import '../supervisor/cover_arrive.dart' show coverButtonHere;
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'my_entry.dart' show CallPerson;
import 'readers.dart' show newId;

/// Llegó y no puede recibir: mientras la puerta dice que no, le avisa a su supervisor que está en el sitio y se lo dice al guarda. Si
/// toca avisar, y a quién, lo decide el servidor (`guard_no_entry`); el teléfono solo manda dónde está y a qué hora. Sin señal, sale al volver.
class NoEntryNotice extends StatefulWidget {
  const NoEntryNotice({super.key, required this.session, required this.siteId, required this.tries});
  final GuardSession session;
  final String siteId;

  /// Sube cada vez que toca "Revisar otra vez": pudo haber llegado después de abrir la app.
  final int tries;

  @override
  State<NoEntryNotice> createState() => _NoEntryNoticeState();
}

class _NoEntryNoticeState extends State<NoEntryNotice> with WidgetsBindingObserver {
  String? _id; // el último aviso que mandó
  bool _busy = false;

  GuardStore get _store => widget.session.store;
  /// A quién se le avisó, dicho por el servidor. Vacío: no se avisó a nadie.
  String? get _told => (_id == null ? null : _store.book.endOf(_id!)?.result as Map?)?['told'] as String?;
  bool get _waiting => _id != null && _store.book.isPending(_id!);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _byGps();
  }

  @override
  void didUpdateWidget(NoEntryNotice old) {
    super.didUpdateWidget(old);
    if (old.siteId != widget.siteId) _id = null;
    if (old.siteId != widget.siteId || old.tries != widget.tries) _byGps();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _told == null) _byGps();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Con GPS sale solo, sin tocar nada. Desde su casa no se manda.
  Future<void> _byGps() async {
    if (_busy || _waiting) return;
    _busy = true;
    try {
      final site = widget.session.site, here = await readPlace(quiet: true);
      if (!mounted || !insideByGps(here, lat: (site?['lat'] as num?)?.toDouble(), lng: (site?['lng'] as num?)?.toDouble(), radiusM: site?['radius_m'] as num?)) return;
      await _send(newId(), here);
    } finally {
      _busy = false;
    }
  }

  /// Donde se marca con QR, escanea el de la entrada. Una foto no prueba que está ahí.
  Future<void> _byQr() async {
    final id = newId(), proof = await askEntry(context, siteId: widget.siteId, id: id);
    if (proof == null || !mounted) return;
    if (proof.code == null) {
      await showDone(context,
          title: 'No se pudo avisar', sub: 'Sin leer el QR de la entrada no se puede avisar que usted está aquí. Llame a su supervisor.', color: gOrange, icon: Icons.qr_code_2_rounded);
      return;
    }
    await _send(id, Place.none, entry: proof.toJson(id, now: Place.none, last: await lastKnownPlace()));
  }

  Future<void> _send(String id, Place here, {Map<String, dynamic>? entry}) async {
    final s = widget.session;
    final n = await saving(
        context,
        () => s.note(id: id, kind: 'no_entry', label: 'Aviso de que llegó', site: widget.siteId, data: {
              'p_client_id': id,
              'p_site_id': widget.siteId,
              'p_lat': here.lat,
              'p_lng': here.lng,
              'p_accuracy_m': here.accuracyM,
              if (entry != null) 'p_entry': entry,
            }));
    if (n == null) return;
    _id = id;
    await s.sent(n);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final site = widget.session.site;
    final to = widget.session.supervisors.isNotEmpty
        ? 'a su supervisor'
        : CallPerson.of(site).any((c) => c.role == 'Monitoreo') ? 'a monitoreo' : 'a la administración';
    final line = _told ?? (_waiting ? 'No hay señal. Cuando la señal vuelva, la app le avisa sola $to que usted está aquí.' : null);
    if (line != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Text(line, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, color: gGreen, fontWeight: FontWeight.w700)),
      );
    }
    if (EntryQr.hashFor(widget.siteId) == null || !coverButtonHere) return const SizedBox.shrink();
    return GuardButton(icon: Icons.qr_code_scanner_rounded, label: 'Avisar que ya llegué', sub: 'Escanee el QR de la entrada', color: gNavy, onTap: _byQr);
  }
}
