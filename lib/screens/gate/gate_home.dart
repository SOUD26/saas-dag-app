import 'package:flutter/material.dart';

import '../../notebook/note_ui.dart';
import '../../notebook/notebook.dart';
import '../../notebook/notebook_card.dart';
import '../../supabase.dart';
import '../guard/guard_entry.dart';
import '../guard/guard_store.dart';
import '../guard/guard_ui.dart';
import '../guard/readers.dart' show fmtPlate;
import 'gate_session.dart';
import 'webcam.dart';

/// Pantalla de la garita: el portero elige su nombre y pone su PIN; luego registra ingresos y salidas.
/// Sin GPS ni cara (decisión de Isaac): el control es el PIN y el teléfono vinculado al sitio.
class GateHome extends StatefulWidget {
  const GateHome({super.key});

  @override
  State<GateHome> createState() => _GateHomeState();
}

class _GateHomeState extends State<GateHome> {
  GateSession? _g;
  int _insideCount = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    final g = await GateSession.open();
    g.addListener(_changed);
    if (!mounted) return;
    setState(() => _g = g);
    await g.refresh();
    g.start();
    await _countInside();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _g?.removeListener(_changed);
    _g?.dispose();
    super.dispose();
  }

  Future<void> _countInside() async {
    final g = _g;
    if (g == null) return;
    final l = await g.refreshInside();
    if (mounted) setState(() => _insideCount = l.length);
  }

  Future<void> _pickKeeper(Map<String, dynamic> k) async {
    final g = _g!;
    final pin = await _askPin(context, k['name'] as String? ?? '');
    if (pin == null || !mounted) return;
    final err = await g.startKeeper(k['id'] as String, pin);
    if (!mounted) return;
    if (err != null) {
      await showDone(context, title: 'No entró', sub: err, color: gRed, icon: Icons.lock_rounded);
    }
  }

  Future<void> _endKeeper() async {
    final ok = await askYesNo(context, '¿Terminar su jornada?',
        sub: 'El siguiente portero elige su nombre y pone su PIN.', yes: 'Sí, terminar', no: 'No', color: gNavy);
    if (ok) await _g?.endKeeper();
  }

  Future<void> _entry() async {
    final g = _g!;
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => GuardEntryPage(backend: GateEntryBackend(g))));
    await _countInside();
  }

  Future<void> _inside() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _GateInsidePage(g: _g!)));
    await _countInside();
  }

  Future<void> _unlink() async {
    final ok = await askYesNo(context, '¿Cerrar la garita en este navegador?',
        sub: 'Para volver a usarla aquí, el administrador debe generar otro código.', yes: 'Sí, cerrar', no: 'No', color: gRed);
    if (ok) await supabase.auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final g = _g;
    if (g == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: gNavy)));
    }
    if (g.revoked) {
      return GuardPage(title: 'Garita', showPanic: false, children: [
        const GuardTitle('Garita desvinculada', sub: 'El administrador quitó el acceso de este dispositivo.'),
        GuardButton(icon: Icons.logout_rounded, label: 'Cerrar', color: gNavy, onTap: () => supabase.auth.signOut()),
      ]);
    }
    if (g.ctx == null) {
      return GuardPage(title: 'Garita', showPanic: false, children: [
        const GuardTitle('Sin señal', sub: 'La garita necesita internet la primera vez.'),
        GuardButton(icon: Icons.refresh_rounded, label: 'Reintentar', color: gNavy, onTap: g.refresh),
      ]);
    }
    final keeper = g.keeper;
    final offline = !g.online
        ? const GuardCard(
            color: Color(0xFFFFF3E0),
            border: gOrange,
            child: Text('Sin señal: lo que registre se enviará solo.', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          )
        : null;
    final saved = NotebookCard(store: g.store, online: g.online, gate: true);

    if (keeper == null) {
      final ks = g.keepers;
      return GuardPage(
        title: 'Garita · ${g.siteName}',
        showPanic: false,
        actions: [_menu(g)],
        children: [
          const GuardTitle('¿Quién está de turno?', sub: 'Toque su nombre y ponga su PIN.'),
          if (offline != null) offline,
          if (ks.isEmpty)
            const GuardCard(
              child: Text('No hay porteros. El administrador debe agregarlos en la ficha del sitio.',
                  style: TextStyle(fontSize: 19)),
            ),
          for (final k in ks)
            GuardButton(
              icon: Icons.person_rounded,
              label: k['name'] as String? ?? '',
              color: gBlue,
              onTap: () => _pickKeeper(k),
            ),
          saved,
        ],
      );
    }

    return GuardPage(
      title: 'Garita · ${g.siteName}',
      showPanic: false,
      actions: [_menu(g)],
      children: [
        GuardTitle(keeper['gatekeeper_name'] as String? ?? 'Portero',
            sub: 'De turno desde ${_since(keeper['started_at'])}'),
        if (offline != null) offline,
        GuardButton(icon: Icons.login_rounded, label: 'Ingreso', color: gGreen, onTap: _entry, height: 110),
        GuardButton(
          icon: Icons.logout_rounded,
          label: 'Salida',
          sub: 'Dentro ahora: $_insideCount',
          color: gNavy,
          onTap: _inside,
        ),
        saved,
        const SizedBox(height: 12),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 60)),
          onPressed: _endKeeper,
          icon: const Icon(Icons.swap_horiz_rounded),
          label: const Text('Cambiar de portero / terminar jornada', style: TextStyle(fontSize: 18)),
        ),
      ],
    );
  }

  Widget _menu(GateSession g) => PopupMenuButton<String>(
        icon: const Icon(Icons.more_vert_rounded, size: 30),
        onSelected: (v) async {
          if (v == 'cams') {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => _CamerasPage(g: g)));
          } else if (v == 'refresh') {
            await g.refresh();
            await _countInside();
          } else if (v == 'unlink') {
            await _unlink();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'refresh', child: Text('Actualizar', style: TextStyle(fontSize: 18))),
          if (webcamSupported) const PopupMenuItem(value: 'cams', child: Text('Cámaras', style: TextStyle(fontSize: 18))),
          const PopupMenuItem(value: 'unlink', child: Text('Cerrar la garita aquí', style: TextStyle(fontSize: 18))),
        ],
      );

  String _since(Object? at) {
    final d = DateTime.tryParse(at as String? ?? '')?.toLocal();
    return d == null ? '—' : dayHhmm(d);
  }
}

/// PIN de 4 números con teclado grande.
Future<String?> _askPin(BuildContext context, String name) {
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      var pin = '';
      return StatefulBuilder(builder: (ctx, set) {
        Widget key(String d) => Padding(
              padding: const EdgeInsets.all(5),
              child: SizedBox(
                width: 78,
                height: 66,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: gNavy),
                  onPressed: () {
                    if (d == '⌫') {
                      if (pin.isNotEmpty) set(() => pin = pin.substring(0, pin.length - 1));
                      return;
                    }
                    if (pin.length >= 4) return;
                    set(() => pin += d);
                    if (pin.length == 4) Navigator.pop(ctx, pin);
                  },
                  child: Text(d, style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                ),
              ),
            );
        return AlertDialog(
          title: Text(name, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(pin.isEmpty ? 'Ponga su PIN' : '●' * pin.length,
                  style: const TextStyle(fontSize: 32, letterSpacing: 10, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              for (final row in const [
                ['1', '2', '3'],
                ['4', '5', '6'],
                ['7', '8', '9'],
                ['', '0', '⌫'],
              ])
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [for (final d in row) d.isEmpty ? const SizedBox(width: 88) : key(d)],
                ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar', style: TextStyle(fontSize: 18))),
          ],
        );
      });
    },
  );
}

/// Quién está dentro. Un toque en "Salió".
class _GateInsidePage extends StatefulWidget {
  const _GateInsidePage({required this.g});
  final GateSession g;

  @override
  State<_GateInsidePage> createState() => _GateInsidePageState();
}

class _GateInsidePageState extends State<_GateInsidePage> {
  List<InsideEntry> _list = [];
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _list = widget.g.store.inside(widget.g.siteId ?? '');
    _refresh();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final l = await widget.g.refreshInside();
    if (mounted) setState(() => _list = l);
  }

  String _title(InsideEntry e) =>
      e.plate != null && e.plate!.isNotEmpty ? fmtPlate(e.plate) : (e.personName ?? 'Persona');

  Future<void> _exit(InsideEntry e) async {
    final ok = await askYesNo(context, '¿Salió ${_title(e)}?', yes: 'Sí, salió', no: 'No', color: gNavy);
    if (!ok || !mounted) return;
    final now = DateTime.now();
    final r = await saving(context, () async => (await widget.g.exit(e, _title(e)),));
    if (!mounted || r == null) return;
    if (r.$1 == null) {
      return showDone(context, title: 'No hay portero de turno', sub: 'Toque su nombre en el inicio, ponga su PIN y marque la salida otra vez.', color: gOrange, icon: Icons.info_rounded);
    }
    final (note, state) = r.$1!;
    setState(() => _list.removeWhere((x) => x.id == e.id));
    if (state == NoteState.refused || state == NoteState.review) return showSent(context, widget.g.store.book, note, state, title: '', gate: true);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Salida guardada ${hhmm(now)} · ${_title(e)}', style: const TextStyle(fontSize: 18)),
      backgroundColor: gGreen,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final q = _q.text.trim().toUpperCase().replaceAll('-', '');
    final shown = q.isEmpty
        ? _list
        : _list
            .where((e) =>
                (e.plate ?? '').toUpperCase().contains(q) ||
                (e.personName ?? '').toUpperCase().contains(q) ||
                (e.destination ?? '').toUpperCase().contains(q))
            .toList();
    return GuardPage(
      title: 'Dentro ahora (${_list.length})',
      showPanic: false,
      actions: [IconButton(tooltip: 'Actualizar', onPressed: _refresh, icon: const Icon(Icons.refresh_rounded, size: 30))],
      children: [
        if (_list.length > 5) ...[
          TextField(
            controller: _q,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(fontSize: 21),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search_rounded), hintText: 'Buscar placa, nombre o casa'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
        ],
        if (_list.isEmpty)
          const GuardCard(child: Text('No hay nadie dentro.', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w700))),
        for (final e in shown)
          GuardCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  Icon(
                    e.kind == 'pedestrian'
                        ? Icons.directions_walk_rounded
                        : (e.kind == 'motorcycle' ? Icons.two_wheeler_rounded : Icons.directions_car_rounded),
                    size: 34,
                    color: gNavy,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(_title(e), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, letterSpacing: 1)),
                  ),
                  if (!e.synced) const Icon(Icons.cloud_off_rounded, color: gAmber, size: 26),
                ]),
                if (e.plate != null && e.personName != null) Text(e.personName!, style: const TextStyle(fontSize: 19)),
                Text(
                  [
                    if (e.companyName != null && e.companyName!.isNotEmpty) e.companyName!,
                    if (e.destination != null && e.destination!.isNotEmpty) 'va a ${e.destination}',
                    if (e.docLast4 != null) 'doc. ****${e.docLast4}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 17, color: gSoft),
                ),
                Text('Entró ${dayHhmm(e.enteredAt)} · ${sinceText(e.enteredAt)}', style: const TextStyle(fontSize: 17, color: gSoft)),
                const SizedBox(height: 10),
                GuardMainButton(label: 'Salió', color: gNavy, onTap: () => _exit(e)),
              ],
            ),
          ),
      ],
    );
  }
}

/// Qué cámara usa la garita para la placa y para el documento (webcam USB o la del dispositivo).
class _CamerasPage extends StatefulWidget {
  const _CamerasPage({required this.g});
  final GateSession g;

  @override
  State<_CamerasPage> createState() => _CamerasPageState();
}

class _CamerasPageState extends State<_CamerasPage> {
  List<CameraInfo>? _cams;

  @override
  void initState() {
    super.initState();
    listCameras().then((l) {
      if (mounted) setState(() => _cams = l);
    });
  }

  Widget _picker(String purpose, String title) {
    final cams = _cams ?? const [];
    final cur = widget.g.camFor(purpose);
    Widget option(String id, String label) {
      final sel = cur == id;
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: sel ? gBlue : Colors.white,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () async {
              await widget.g.setCam(purpose, id);
              setState(() {});
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: sel ? gBlue : const Color(0xFFD0D5DD), width: 2),
              ),
              child: Text(label,
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: sel ? Colors.white : gInk)),
            ),
          ),
        ),
      );
    }

    return GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          option('', 'Elegir foto o cámara del dispositivo'),
          for (final c in cams) option(c.id, c.label),
          if (cur.isNotEmpty)
            TextButton.icon(
              onPressed: () => captureWebcam(context, cur, 'Prueba · $title'),
              icon: const Icon(Icons.visibility_rounded),
              label: const Text('Probar', style: TextStyle(fontSize: 18)),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GuardPage(
      title: 'Cámaras',
      showPanic: false,
      children: [
        const GuardTitle('Cámaras de la garita',
            sub: 'Conecte las cámaras USB (la del poste con su extensor) y elija cuál toma cada foto.'),
        if (_cams == null)
          const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(color: gNavy)))
        else ...[
          _picker('plate', 'Placa'),
          _picker('doc', 'Licencia o DPI (poste)'),
        ],
      ],
    );
  }
}
