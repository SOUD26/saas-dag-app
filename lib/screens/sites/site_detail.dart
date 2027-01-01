import '../../alerts/alert_live.dart';
import '../../alerts/live_page.dart';
import '../../util/ritmo.dart';
import '../../util/orden.dart';
import '../../widgets/phone.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../alerts/coalesced_loader.dart';
import '../../modules.dart';
import '../../supabase.dart';
import '../../panic/emergency_calls.dart' show callNumber;
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/hora_sin_comprobar.dart';
import '../../util/ritmo.dart' show Marks;
import '../../util/run_once.dart';
import '../../util/saves.dart';
import '../../widgets/breathing.dart';
import '../../widgets/ring_avatar.dart';
import '../admin/admin_data.dart' show AdminData;
import '../admin/admin_ui.dart' show Panel, Pill, toast, kOk;
import '../admin/staff_file.dart' show fmtDate;
import '../condo/residents_page.dart' show openResidents;
import '../supervisor/shift_cover.dart' show SiteCoverButton;
import '../supervisor/site_board.dart' show PunctualityLine, SiteLevel, SiteLevels, kNoLongerHere, loadSiteBoard, markUnsure;
import 'post_move.dart';
import 'post_state.dart';
import 'emergency_card.dart';
import 'gate_card.dart';
import 'guard_assign.dart';
import 'novelties.dart';
import 'site_alert_steps_card.dart';
import 'site_entry_qr_card.dart';
import 'site_phones_card.dart';
import 'alert_history.dart';
import 'alert_timings_card.dart';
import 'close_duty.dart';
import 'cover_patrol.dart';
import 'patrol.dart';
import 'photo_reports.dart';
import 'photo_request.dart' show openPhotoRequest;
import 'relief_card.dart';
import 'site_alerts_card.dart';
import 'site_data.dart';
import 'site_form.dart';
import 'site_location.dart';
import 'site_parts.dart';
import 'site_survey_page.dart';
import 'site_supervisors_card.dart';
import 'visit_history.dart';
import 'visitor_photos.dart';
import '../guard/readers.dart' show fmtPlate;
import '../../util/clock.dart';

/// Ficha del sitio. El administrador aprueba, devuelve, edita y activa/desactiva.
/// El supervisor ve sus sitios y edita sus propuestas mientras no estén aprobadas.
Future<void> openSiteDetail(
  BuildContext context, {
  required String siteId,
  required bool asAdmin,
  AdminData? d,
  Future<void> Function()? reload,
}) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => SiteDetailPage(
          siteId: siteId, asAdmin: asAdmin, d: d, reload: reload),
    ),
  );
}

class SiteDetailPage extends StatefulWidget {
  const SiteDetailPage(
      {super.key,
      required this.siteId,
      required this.asAdmin,
      this.d,
      this.reload});
  final String siteId;
  final bool asAdmin;
  final AdminData? d;
  final Future<void> Function()? reload;

  @override
  State<SiteDetailPage> createState() => _SiteDetailPageState();
}

class _SiteDetailPageState extends State<SiteDetailPage> with LivePage<SiteDetailPage> {
  @override
  Duration get liveGap => Every.notices;

  @override
  bool liveMark(LiveWhy why) {
    // Lo que falló no se repite con cada aviso: vuelve en la vuelta del minuto (`Marks`, igual que el panel).
    _marks.mark({...sitePartsOfLive(why), if (why == LiveWhy.minute) ..._marks.pending});
    return true;
  }

  @override
  Future<bool> liveLoad() => _marks.bring(_loads.load);

  SiteFull? _s;
  List<ImplType> _types = [];
  final LoadState _state = LoadState();
  bool _busy = false;
  // null = todavía no cargó o no se pudo: no es lo mismo que "no hay".
  List<Map<String, dynamic>>? _inside;
  List<Map<String, dynamic>>? _entries;
  List<Map<String, dynamic>>? _log;
  Map<String, dynamic>?
      _ov; // resumen del sitio (supervisor_overview): turno, alertas, fotos
  final ValueNotifier<int> _tick = ValueNotifier<int>(0);
  List<Map<String, dynamic>> _alertsOff = const []; // alertas de presencia apagadas en este sitio
  /// "Guarda sin ubicación" apagada: la llegada se puede marcar con el QR de la entrada.
  bool get _withoutGps => _alertsOff.any((a) => a['kind'] == 'gps');
  int _tab = 0; // pestaña de la ficha: 0 Hoy, 1 Personal y puestos, 2 Registros, 3 Configuración

  /// Las pantallas de detalle (Puestos, Editar…) se redibujan con los mismos datos de la ficha.
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _tick.value++;
  }

  final Marks<SitePart> _marks = Marks();
  final Map<SitePart, DateTime> _at = {}; // a qué hora salió la pregunta que contestó cada parte
  late final _loads = CoalescedLoader(_loadParts);

  @override
  void dispose() {
    Saves.unlisten(_saved);
    _loads.dispose();
    _tick.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    Saves.listen(_saved);
    _refreshAll();
  }

  /// Todo: al abrir, "Reintentar" o deslizar.
  Future<void> _refreshAll() {
    _marks.mark(kWholeSite);
    return _marks.bring(_loads.load);
  }

  /// Un guardado de esta persona, desde cualquier tarjeta: se vuelve a pedir solo lo que tocó.
  void _saved(Set<String> names) {
    final parts = sitePartsOfSaves(names);
    if (parts.isEmpty) return;
    _marks.mark({...parts, ..._marks.pending});
    unawaited(_marks.bring(_loads.load));
  }

  /// La ficha y la pantalla de atrás se ponen al día a la vez. Lo de la ficha ya lo pidió el aviso del guardado: se espera esa carga.
  Future<void> _afterChange() =>
      Future.wait<void>([widget.reload?.call() ?? Future<void>.value(), _marks.bring(_loads.load)]);

  Future<bool> _loadParts(LoadTurn turn) async {
    final trip = _marks.leave();
    final asked = trip.parts;
    if (asked.isEmpty) return _state.good;
    final now = DateTime.now();
    final failed = <SitePart>{};
    final before = _s;

    var s = before;
    if (asked.contains(SitePart.data) || s == null) {
      final r = await loadPart<SiteFull?>(loadSiteFull(widget.siteId));
      s = r.or(before);
      if (!r.ok) failed.add(SitePart.data);
    }
    if (!turn.current) return true;
    if (s == null) {
      // La primera carga: sin la ficha no hay nada que mostrar.
      _marks.back(trip, failed: asked);
      setState(_state.fail);
      return false;
    }

    // Lo demás depende de la ficha (aprobado, control de visitas) y sale todo a la vez. Si un dato falla, la ficha se muestra igual
    // con lo último que tenía y lo dice arriba.
    final site = s;
    List<Map<String, dynamic>> rows(dynamic r) =>
        [for (final x in (r as List<dynamic>)) Map<String, dynamic>.from(x as Map)];
    const none = <Map<String, dynamic>>[];
    // Si se acaba de encender el control de visitas, o de aprobar, lo que no se había pedido se pide ahora.
    final visits = asked.contains(SitePart.visits) || (site.visitorControl && !(before?.visitorControl ?? false));
    Future<PartResult<List<Map<String, dynamic>>>> optional(bool wanted, Future<dynamic> Function() ask,
            {List<String>? late}) =>
        loadPart(!wanted ? Future.value(none) : runOnce(ask()).then((r) => late == null ? rows(r) : withHourDoubts(rows(r), late: late)));
    final typesF = asked.contains(SitePart.types) ? loadPart(loadImplTypes(companyId: site.companyId)) : null;
    final insideF = !visits
        ? null
        : optional(site.approved && site.visitorControl,
            () => supabase.rpc('site_inside', params: {'p_site_id': widget.siteId}));
    final entriesF = !visits
        ? null
        : optional(
            site.approved && site.visitorControl,
            () => supabase
                .from('access_entries')
                .select('id, kind, plate, person_name, doc_kind, doc_number, visitor_company_text, '
                    'visitor_companies(name), destination, status, entered_at, exited_at, entry_offline, exit_offline, doc_photo_path')
                .eq('site_id', widget.siteId)
                .primeroLoMasNuevo('entered_at')
                .limit(30),
            late: const ['entry_offline', 'exit_offline']);
    final logF = !asked.contains(SitePart.log)
        ? null
        : optional(
            site.approved,
            () => supabase
                .from('site_log')
                .select('id, category, body, happened_at, offline, author_id, author_name, author_label, '
                    // Tres personas ligan una anotación (quien la escribió, quien la mostró al cliente, quien la volvió
                    // incidente): hay que decir cuál. Sin decirlo el servidor no entrega nada.
                    'author:profiles!site_log_author_id_fkey(full_name)')
                .eq('site_id', widget.siteId)
                .primeroLoMasNuevo('created_at') // lo que llega tarde se ve arriba, con la hora en que pasó
                .limit(20),
            late: const ['offline']);
    // El mismo estado que la tarjeta de la lista: resumen y avisos sin respuesta.
    final boardF = !asked.contains(SitePart.board)
        ? null
        : loadPart(site.approved ? loadSiteBoard() : Future.value((sites: none, complete: true)));
    final offF = !asked.contains(SitePart.off)
        ? null
        : optional(site.approved && site.id != null, () => supabase.rpc('site_alerts_off', params: {'p_site': widget.siteId}));
    final types = await typesF;
    final inside = await insideF;
    final entries = await entriesF;
    final log = await logF;
    final board = await boardF;
    final off = await offF;
    if (!turn.current) return true;

    if (types?.ok == false) failed.add(SitePart.types);
    if (inside?.ok == false || entries?.ok == false) failed.add(SitePart.visits);
    if (log?.ok == false) failed.add(SitePart.log);
    if (off?.ok == false) failed.add(SitePart.off);
    final b = board?.or((sites: none, complete: false));
    if (b?.complete == false) failed.add(SitePart.board);
    _marks.back((parts: {...asked, if (visits) SitePart.visits}, at: trip.at), failed: failed);
    for (final p in {...asked, if (visits) SitePart.visits}) {
      if (!failed.contains(p)) _at[p] = now;
    }
    setState(() {
      _s = site;
      _types = types?.or(_types) ?? _types;
      if (inside?.ok ?? false) _inside = inside!.or(none);
      if (entries?.ok ?? false) _entries = entries!.or(none);
      if (log?.ok ?? false) _log = log!.or(none);
      _alertsOff = off?.or(_alertsOff) ?? _alertsOff;
      if (board != null && board.ok) {
        _ov = null;
        for (final m in b!.sites) {
          if (m['id'] == widget.siteId) _ov = m;
        }
      } else if (board != null || failed.contains(SitePart.data)) {
        markUnsure([if (_ov != null) _ov!]);
      }
      // La hora que se dice es la de lo más viejo que se está viendo.
      final old = [for (final p in _marks.pending) _at[p]];
      if (old.isEmpty) {
        _state.ok(now: now);
      } else {
        if (!old.contains(null)) _state.ok(now: old.nonNulls.reduce((a, b) => a.isBefore(b) ? a : b));
        _state.fail();
      }
    });
    return _state.good;
  }

  ImplType? _type(String id) {
    for (final t in _types) {
      if (t.id == id) return t;
    }
    return null;
  }

  bool get _mine =>
      _s?.proposedBy != null && _s?.proposedBy == supabase.auth.currentUser?.id;

  bool get _canEdit {
    final s = _s;
    if (s == null) return false;
    return widget.asAdmin || (_mine && !s.approved);
  }

  Future<void> _edit() async {
    final s = _s;
    if (s == null) return;
    final saved = await openSiteForm(
      context,
      asAdmin: widget.asAdmin,
      siteId: s.id,
      companyId: s.companyId,
      guards: widget.d?.guards ?? const [],
    );
    if (saved == true) await _afterChange();
  }

  Future<void> _run(Future<void> Function() job, String done) async {
    setState(() => _busy = true);
    try {
      await job();
      if (!mounted) return;
      toast(context, done);
      await _afterChange();
    } on SiteError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo completar. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _approve() async {
    final s = _s;
    if (s == null || s.id == null) return;
    final assigned = s.posts.fold<int>(0, (n, p) => n + p.guards.length);
    String? clientId = s.clientId;
    String? newName;

    if (s.clientId == null) {
      List<(String, String)> clients = const [];
      try {
        clients = await loadClientOptions(s.companyId);
      } catch (_) {
        // Sin la lista parecería que la empresa no tiene clientes y se crearía uno repetido.
        if (mounted) toast(context, 'No se pudo cargar la lista de clientes. Revise su conexión e intente de nuevo.');
        return;
      }
      if (!mounted) return;
      final hasProposal = s.proposedClientName.trim().isNotEmpty;
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text('¿De qué cliente es este sitio?'),
          children: [
            if (hasProposal)
              SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop('__new__'),
                child: Text('Crear el cliente «${s.proposedClientName.trim()}»',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            for (final c in clients)
              SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop(c.$1),
                child: Text(c.$2),
              ),
            if (!hasProposal)
              SimpleDialogOption(
                onPressed: () => Navigator.of(ctx).pop('__none__'),
                child: const Text('Sin cliente por ahora'),
              ),
          ],
        ),
      );
      if (choice == null || !mounted) return;
      if (choice == '__new__') {
        newName = s.proposedClientName.trim();
      } else if (choice != '__none__') {
        clientId = choice;
      }
    }

    if (assigned == 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Aún no hay guardas asignados'),
          content: const Text(
              'Sin guardas asignados nadie podrá iniciar turno en este sitio. Puede asignarlos con "Editar" antes o después de aprobar.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Aprobar igual')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _run(
      () => approveSite(s.id!, clientId: clientId, newClientName: newName),
      'Sitio aprobado y activo.',
    );
  }

  Future<void> _return() async {
    final s = _s;
    if (s == null || s.id == null) return;
    final ctl = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Devolver al supervisor'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
              hintText: '¿Qué debe corregir o completar?'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(ctl.text.trim()),
              child: const Text('Devolver')),
        ],
      ),
    );
    ctl.dispose();
    if (note == null || note.isEmpty) return;
    await _run(() => returnSite(s.id!, note),
        'Devuelto al supervisor con sus observaciones.');
  }

  Future<void> _toggleActive() async {
    final s = _s;
    if (s == null || s.id == null) return;
    if (s.active) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Desactivar el sitio?'),
          content: const Text(
              'Nadie podrá iniciar turno ni hacer relevo aquí. Su historial se conserva.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancelar')),
            FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Desactivar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _run(() => setSiteActive(s.id!, !s.active),
        s.active ? 'Sitio desactivado.' : 'Sitio activado.');
  }

  // ───────────────────────── Pantalla ─────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = _s;
    return Scaffold(
      appBar: AppBar(
        title: Text(s?.name ?? 'Sitio'),
        actions: [
          if (_canEdit && !(s?.approved ?? false))
            IconButton(
                tooltip: 'Editar',
                onPressed: _busy ? null : _edit,
                icon: const Icon(Icons.edit_rounded)),
        ],
      ),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [AppColors.bg, AppColors.bgBottom]),
        ),
        child: s == null
            ? FirstLoad(load: _state, onRetry: _refreshAll)
            : LoadScope(good: _state.good, child: LayoutBuilder(
                builder: (context, c) {
                  final side =
                      ((c.maxWidth - 760) / 2).clamp(16.0, double.infinity);
                  return RefreshIndicator(
                    onRefresh: _refreshAll,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(side, 16, side, 32),
                      children: [..._stale(), ..._body(s)],
                    ),
                  );
                },
              )),
      ),
      bottomNavigationBar: s == null ? null : _actions(s),
    );
  }

  /// Franja de "No se pudo actualizar", arriba de la ficha y de cada pantalla de detalle.
  List<Widget> _stale() => [
        if (_state.failed) ...[
          StaleStrip.card(since: _state.at, onRetry: _refreshAll),
          const SizedBox(height: 12),
        ],
      ];

  Widget? _actions(SiteFull s) {
    if (s.approved)
      return null; // en un sitio aprobado, todo esto vive en "Editar"
    final buttons = <Widget>[];
    if (widget.asAdmin) {
      if (s.status == 'pending') {
        buttons.addAll([
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: _busy ? null : _return,
              child: const Text('Devolver'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: _busy ? null : _approve,
              child: const Text('Aprobar'),
            ),
          ),
        ]);
      } else if (s.approved) {
        buttons.addAll([
          Expanded(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: _busy ? null : _toggleActive,
              child: Text(s.active ? 'Desactivar' : 'Activar'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
              onPressed: _busy ? null : _edit,
              child: const Text('Editar y asignar guardas'),
            ),
          ),
        ]);
      }
    } else if (_canEdit) {
      buttons.add(
        Expanded(
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
            onPressed: _busy ? null : _edit,
            child: Text(s.status == 'pending'
                ? 'Editar propuesta'
                : 'Completar y enviar'),
          ),
        ),
      );
    }
    if (buttons.isEmpty) return null;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Row(children: buttons),
      ),
    );
  }

  List<String>? _units; // unidades del sitio (se cargan al abrir la tarjeta)
  final LoadState _unitsState = LoadState();
  bool _unitsAsked = false;

  Future<void> _loadUnits(String siteId) async {
    final r = await loadPart(loadSiteUnits(siteId));
    if (!mounted) return;
    setState(() {
      if (r.ok) _units = r.or(const []);
      r.mark(_unitsState);
    });
  }

  Widget _modeCard(SiteFull s) {
    if (!_unitsAsked && s.siteMode == 'residential' && s.id != null) {
      _unitsAsked = true;
      unawaited(_loadUnits(s.id!));
    }
    Future<void> setMode(String m) async {
      final old = s.siteMode;
      setState(() => s.siteMode = m);
      try {
        await setSiteMode(s.id!, m);
      } catch (_) {
        if (!mounted) return;
        setState(() => s.siteMode = old);
        toast(context, 'No se pudo guardar. Revise su conexión.');
      }
    }

    final res = s.siteMode == 'residential';
    final n = _units?.length;
    return _card('Tipo de sitio', [
      Wrap(spacing: 8, runSpacing: 8, children: [
        ChoiceChip(
          label: const Text('Bodega u oficina'),
          selected: !res,
          onSelected: res ? (_) => setMode('commercial') : null,
        ),
        ChoiceChip(
          label: const Text('Condominio, residencial o edificio'),
          selected: res,
          onSelected: res ? null : (_) => setMode('residential'),
        ),
      ]),
      const SizedBox(height: 6),
      Text(
        res
            ? 'El guarda elige el tipo de visita y la casa o apartamento de una lista.'
            : 'El guarda anota de qué empresa viene la visita.',
        style: const TextStyle(color: AppColors.muted, fontSize: 13),
      ),
      if (res) ...[
        const SizedBox(height: 10),
        if (_unitsState.failed)
          StaleStrip.card(since: _unitsState.at, what: 'casas', onRetry: () => _loadUnits(s.id!)),
        Row(children: [
          Expanded(
              child: Text(
                  n == null ? (_unitsState.failed ? 'Casas: $kNoData' : 'Cargando casas…') : (n == 1 ? '1 casa / apartamento' : '$n casas / apartamentos'))),
          FilledButton.tonal(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: _unitsState.good ? () => _editUnits(s) : null,
            child: const Text('Editar lista'),
          ),
        ]),
        if (n == 0)
          const Text('Sin lista, el guarda escribe la casa a mano.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
      ],
    ]);
  }

  /// Editor de unidades: generador por bloques (prefijo + rango) y lista editable, una por línea.
  Future<void> _editUnits(SiteFull s) async {
    final text = TextEditingController(text: (_units ?? const []).join('\n'));
    final prefix = TextEditingController();
    final from = TextEditingController(text: '1');
    final to = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          int count() =>
              text.text.split('\n').where((l) => l.trim().isNotEmpty).length;
          void generate() {
            final a = int.tryParse(from.text.trim());
            final b = int.tryParse(to.text.trim());
            if (a == null || b == null || b < a || b - a > 999) return;
            final p = prefix.text;
            final gen = [for (var i = a; i <= b; i++) '$p$i'];
            final cur = text.text.trim();
            text.text = [if (cur.isNotEmpty) cur, ...gen].join('\n');
            set(() {});
          }

          return AlertDialog(
            title: const Text('Casas, apartamentos o locales'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                        'Agregar un bloque (ej. fase A del 1 al 80 → A-1 … A-80):',
                        style: TextStyle(color: AppColors.muted, fontSize: 13)),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: prefix,
                          decoration: const InputDecoration(
                              labelText: 'Antes del número',
                              hintText: 'A-  ·  Torre 1 Apto '),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: from,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Desde'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: to,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Hasta'),
                        ),
                      ),
                    ]),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                          onPressed: generate,
                          icon: const Icon(Icons.add),
                          label: const Text('Agregar bloque')),
                    ),
                    const Divider(),
                    Text('Lista (una por línea): ${count()}',
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: text,
                      minLines: 8,
                      maxLines: 14,
                      decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          hintText: 'A-1\nA-2\nB-1\n…'),
                      onChanged: (_) => set(() {}),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                        'Puede corregir o borrar líneas. Las que quite dejan de salirle al guarda; '
                        'los ingresos viejos las conservan.',
                        style: TextStyle(color: AppColors.muted, fontSize: 12)),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancelar')),
              FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Guardar')),
            ],
          );
        },
      ),
    );
    if (saved != true || !mounted) return;
    final labels = text.text
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    try {
      final n = await saveSiteUnits(s.id!, labels);
      final fresh = await loadSiteUnits(s.id!);
      if (!mounted) return;
      setState(() {
        _units = fresh;
        _unitsState.ok();
      });
      toast(context, (n == 1 ? 'Guardada 1 casa / apartamento' : 'Guardadas $n casas / apartamentos'));
    } catch (_) {
      if (mounted)
        toast(context, 'No se pudo guardar la lista. Revise su conexión.');
    }
  }

  /// Cómo entra la gente por este punto de acceso: el guarda ya no elige si es carro, moto o persona.
  Widget _entryModeCard(SiteFull s) => _card('Cómo entra la gente', [
        const Text(
            'Solo vehículos: el guarda abre directo en la foto de la placa. Solo peatones: directo en el documento. '
            'Mixta: una sola foto, y si trae placa es vehículo (moto o carro según la placa); si no, es a pie.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in entryModes.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: s.entryMode == e.key,
                onSelected: _busy || s.entryMode == e.key
                    ? null
                    : (_) async {
                        final old = s.entryMode;
                        setState(() => s.entryMode = e.key);
                        try {
                          await setEntryMode(s.id!, e.key);
                          if (mounted) toast(context, 'Guardado: ${e.value}');
                        } catch (_) {
                          if (!mounted) return;
                          setState(() => s.entryMode = old);
                          toast(context, 'No se pudo guardar. Revise su conexión.');
                        }
                      },
              ),
          ],
        ),
      ]);

  /// El cliente decide qué documento acepta para entrar en carro o moto; el admin lo configura.
  Widget _docRuleCard(SiteFull s) =>
      _card('Documento para entrar en carro o moto', [
        const Text(
            'Lo decide el cliente. El guarda solo verá la opción permitida.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in vehicleDocRules.entries)
              ChoiceChip(
                label: Text(e.value),
                selected: s.vehicleDocRule == e.key,
                onSelected: _busy || s.vehicleDocRule == e.key
                    ? null
                    : (_) async {
                        final old = s.vehicleDocRule;
                        setState(() => s.vehicleDocRule = e.key);
                        try {
                          await setVehicleDocRule(s.id!, e.key);
                          if (mounted) toast(context, 'Guardado: ${e.value}');
                        } catch (_) {
                          if (!mounted) return;
                          setState(() => s.vehicleDocRule = old);
                          toast(context,
                              'No se pudo guardar. Revise su conexión.');
                        }
                      },
              ),
          ],
        ),
        const SizedBox(height: 4),
        const Text('A pie siempre se acepta DPI o licencia.',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
      ]);

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 120,
                child: Text(k,
                    style:
                        const TextStyle(color: AppColors.muted, fontSize: 13))),
            Expanded(
                child: Text(v,
                    style: const TextStyle(fontWeight: FontWeight.w600))),
          ],
        ),
      );

  Widget _card(String title, List<Widget> children, {Widget? trailing}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                  if (trailing != null) trailing,
                ],
              ),
              const SizedBox(height: 8),
              ...children,
            ],
          ),
        ),
      );

  String _clientText(SiteFull s) {
    if (s.clientId != null) {
      final d = widget.d;
      if (d != null) return d.clientName(s.clientId);
      return 'Asignado';
    }
    if (s.proposedClientName.trim().isNotEmpty)
      return '${s.proposedClientName.trim()} (nuevo, se crea al aprobar)';
    return 'Sin cliente';
  }

  List<Widget> _body(SiteFull s) {
    if (s.approved) return _hub(s);
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          Pill(siteStatusLabel(s.status), siteStatusColor(s.status)),
          if (s.approved && !s.active) const Pill('Inactivo', AppColors.muted),
        ],
      ),
      const SizedBox(height: 12),
      SiteLocationCard(lat: s.lat, lng: s.lng, address: s.address, canEdit: _canEdit, name: s.name, radius: s.radius),
      if (s.status == 'returned' && (s.reviewNote ?? '').isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Text('Devuelto: ${s.reviewNote}',
              style: const TextStyle(
                  color: AppColors.danger, fontWeight: FontWeight.w600)),
        ),
      if (widget.asAdmin && s.status == 'pending')
        const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: Text(
            'Propuesta del supervisor. Revísela, asigne guardas con "Editar" si quiere, y apruébela o devuélvala.',
            style: TextStyle(color: AppColors.muted),
          ),
        ),
      if (s.approved && s.id != null) ReliefSiteCard(siteId: s.id!),
      if (s.approved && s.id != null) SiteAlertsCard(siteId: s.id!, includeEscalated: widget.asAdmin),
      if (s.approved && s.id != null) NoveltiesCard(siteId: s.id!, canManage: true),
      if (s.approved && s.id != null && widget.asAdmin) SiteEntryQrCard(key: ValueKey('qr-entrada-$_withoutGps'), siteId: s.id!, siteName: s.name),
      if (s.approved && s.id != null && widget.asAdmin) SitePhonesCard(siteId: s.id!),
      if (s.approved && s.id != null)
        SiteSupervisorsCard(
            siteId: s.id!, companyId: s.companyId, asAdmin: widget.asAdmin),
      if (s.approved && s.id != null && widget.asAdmin && s.companyId != null)
        SiteGuardsCard(siteId: s.id!, companyId: s.companyId!),
      if (s.approved && s.id != null) SiteEmergencyCard(siteId: s.id!),
      if (s.approved && s.id != null && widget.asAdmin) _condoCard(s),
      _datosCard(s),
      for (final p in s.posts) _postCard(p),
      if (s.visitorControl && widget.asAdmin) _modeCard(s),
      if (s.visitorControl && widget.asAdmin) _entryModeCard(s),
      if (s.visitorControl && widget.asAdmin) _docRuleCard(s),
      if (s.approved && s.visitorControl && s.id != null)
        GateSiteCard(siteId: s.id!, asAdmin: widget.asAdmin),
      if (s.approved && s.visitorControl) _entriesCard(s),
      if (s.approved && s.id != null && AppModules.on('fotos'))
        PhotoReportsSiteCard(
            siteId: s.id!, contacts: s.contacts, asAdmin: widget.asAdmin),
      if (s.approved && s.id != null && AppModules.on('rondas'))
        PatrolSiteCard(siteId: s.id!, siteName: s.name, asAdmin: widget.asAdmin),
      if (s.approved) _logCard(),
      _contactsCard(s),
      _surveyCard(s),
    ];
  }

  Widget _condoCard(SiteFull s) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Panel(
          child: Row(children: [
            const Icon(Icons.home_work_rounded, color: AppColors.navy),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                  'Condóminos\nFases, casas, invitaciones, obras y avisos.',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () =>
                  openResidents(context, siteId: s.id!, siteName: s.name),
              child: const Text('Abrir'),
            ),
          ]),
        ),
      );

  Widget _datosCard(SiteFull s) => _card('Datos', [
        _row('Cliente', _clientText(s)),
        if (s.address.trim().isNotEmpty) _row('Dirección', s.address),
        _row('Perímetro', '${s.radius} m'),
        if (s.lat != null && s.lng != null)
          _row('Ubicación',
              '${s.lat!.toStringAsFixed(5)}, ${s.lng!.toStringAsFixed(5)}'),
        _row('El cliente pide rondas',
            s.roundsRequired ? 'Sí · ${_every(s.roundsEvery)}' : 'No'),
        _row('Control de visitas', s.visitorControl ? 'Sí' : 'No'),
        if (s.visitorControl && !widget.asAdmin)
          _row('Para entrar en carro o moto',
              vehicleDocRules[s.vehicleDocRule] ?? 'DPI o licencia'),
        _row('Bitácora', 'Siempre activa'),
      ]);

  /// Pantalla "Puestos": arriba dice qué falta y qué hacer; el administrador asigna ahí mismo.
  List<Widget> _postsScreen(SiteFull s) {
    final short = [
      for (final p in s.posts)
        if (p.guards.length < p.guardsRequired) p,
    ];
    final alone = [
      for (final p in _states ?? const <PostState>[])
        if (p.alone) p,
    ];
    return [
      if (short.isNotEmpty || alone.isNotEmpty)
        _card('Qué falta', [
          for (final p in short)
            Text('${p.name}: ${_missingGuards(p)} por asignar.',
                style: const TextStyle(fontWeight: FontWeight.w700)),
          if (short.isNotEmpty)
            Text(widget.asAdmin
                ? 'Toque «Asignar», aquí abajo, y elija el guarda y su puesto.'
                : 'Pídale al administrador que lo asigne.'),
          if (alone.isNotEmpty) const SizedBox(height: 4),
          for (final p in alone) PostStateLine(p),
        ]),
      if (short.isNotEmpty && widget.asAdmin && s.id != null && s.companyId != null)
        SiteGuardsCard(siteId: s.id!, companyId: s.companyId!),
      for (final p in s.posts) _postCard(p),
    ];
  }

  String _missingGuards(EditPost p) {
    final n = p.guardsRequired - p.guards.length;
    return n == 1 ? 'falta 1 guarda' : 'faltan $n guardas';
  }

  Widget _postCard(EditPost p) {
    final d = widget.d;
    return _card(
      p.name,
      [
        _row('Horario', scheduleText(p)),
        _row(
          'Guardas',
          d == null
              ? '${p.guardsRequired} requeridos'
              : '${p.guards.length} de ${p.guardsRequired} asignados'
                  '${p.guards.isEmpty ? '' : ': ${p.guards.map(d.guardName).join(', ')}'}',
        ),
        if (p.orders.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          const Text('Consignas',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
          Text(p.orders),
        ],
        const SizedBox(height: 8),
        Text('Implementos (${p.implements.length})',
            style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        if (p.implements.isEmpty)
          const NoneText('Sin implementos registrados.')
        else
          for (final i in p.implements) _implLine(i),
      ],
      trailing: d != null && p.guards.length < p.guardsRequired
          ? Pill(
              p.guardsRequired - p.guards.length == 1 ? 'Falta 1' : 'Faltan ${p.guardsRequired - p.guards.length}', kOrange)
          : null,
    );
  }

  Widget _contactsCard(SiteFull s) =>
      _card('Administradores y contactos del cliente', [
        if (s.contacts.isEmpty)
          const NoneText('Sin contactos registrados.'),
        for (final c in s.contacts)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${c.name}${c.jobTitle.trim().isEmpty ? '' : ' · ${c.jobTitle}'}${c.isAdmin ? ' · administrador' : ''}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (c.phone.isNotEmpty || c.email.isNotEmpty)
                  Text([PhoneRules.current.show(c.phone), c.email]
                      .where((x) => x.isNotEmpty)
                      .join(' · ')),
                Text(
                  c.trainedAt == null
                      ? 'Capacitación pendiente'
                      : 'Capacitado el ${fmtDate(c.trainedAt!)}',
                  style: TextStyle(
                      color: c.trainedAt == null ? kOrange : AppColors.muted,
                      fontSize: 13),
                ),
              ],
            ),
          ),
      ]);

  Widget _surveyCard(SiteFull s) {
    final answered = [
      for (final q in surveyQuestions)
        if (surveyValueText(s.survey[q.key]).trim().isNotEmpty)
          (q.label, surveyValueText(s.survey[q.key])),
    ];
    return _card(
      'Levantamiento de seguridad',
      [
        if (answered.isEmpty)
          const Text('Aún sin responder. Tóquelo arriba en "Responder".',
              style: TextStyle(color: AppColors.muted))
        else
          for (final a in answered) _row(a.$1, a.$2),
      ],
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text('${answered.length} de ${surveyQuestions.length}',
            style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        if (s.id != null)
          TextButton.icon(
            onPressed: () async {
              await openSiteSurvey(context,
                  siteId: s.id!, siteName: s.name, survey: s.survey);
            },
            icon: const Icon(Icons.edit_note_rounded),
            label: Text(answered.isEmpty ? 'Responder' : 'Editar'),
          ),
      ]),
    );
  }

  // ───────────────── Ficha de un sitio aprobado: Ahora, Revisar y Editar ─────────────────

  Future<void> _sub(String title, List<Widget> Function(SiteFull s) build) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [AppColors.bg, AppColors.bgBottom]),
            ),
            child: ValueListenableBuilder<int>(
              valueListenable: _tick,
              builder: (context, _, __) => LoadScope(good: _state.good, child: LayoutBuilder(
                builder: (context, c) {
                  final side =
                      ((c.maxWidth - 760) / 2).clamp(16.0, double.infinity);
                  final s = _s;
                  return ListView(
                    padding: EdgeInsets.fromLTRB(side, 16, side, 32),
                    children: s == null ? const [] : [..._stale(), ...build(s)],
                  );
                },
              )),
            ),
          ),
        ),
      ),
    );
  }

  /// Cómo está cada puesto, según la base. Nulo si no se pudo leer.
  List<PostState>? get _states => _ov == null ? null : postsOf(_ov!);

  List<Map<String, dynamic>> get _duty => [
        for (final x in (_ov?['on_duty'] as List? ?? const []))
          Map<String, dynamic>.from(x as Map),
      ];

  Widget _hubRow({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    String? small,
    SiteLevel? level,
    String? tag,
  }) {
    final tint = level == null ? Colors.white : SiteLevels.colors(level).$2;
    return Material(
      color: tint,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: level == null ? const Color(0xFFF1F2F5) : Colors.white,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, size: 20, color: AppColors.ink),
              ),
              const SizedBox(width: 12),
              Expanded(
                // Una etiqueta larga (varios puestos por su nombre) baja al renglón siguiente en vez de salirse.
                child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 4, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15.5)),
                  if (tag != null && level != null) Pill(tag, SiteLevels.colors(level).$1),
                ]),
              ),
              if (small != null && tag == null)
                Flexible(
                  child: Text(small,
                      textAlign: TextAlign.right,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppColors.muted, fontSize: 13.5)),
                ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded,
                  size: 20, color: Color(0xFF9AA0AB)),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _group(List<Widget> rows) => Panel(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              const Divider(height: 1, thickness: 1, color: AppColors.line),
            rows[i],
          ],
        ]),
      );

  Widget _caption(String text, {List<Widget> extra = const []}) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Row(children: [
          Text(text.toUpperCase(),
              style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8)),
          for (final w in extra) ...[const SizedBox(width: 5), w],
        ]),
      );

  List<Widget> _hub(SiteFull s) {
    final o = _ov;
    final level = o == null ? SiteLevel.unknown : SiteLevels.of(o);
    final lc = SiteLevels.colors(level);
    final states = _states ?? const <PostState>[];
    final worst = worstOf(states);
    final short = s.posts.fold<int>(
        0,
        (n, p) =>
            n +
            (p.guards.length < p.guardsRequired
                ? p.guardsRequired - p.guards.length
                : 0));
    final photos = o?['photo_24h'] as Map?;
    final missed = ((photos?['missed'] as num?) ?? 0).toInt();
    final done = ((photos?['done'] as num?) ?? 0).toInt();

    // Filas de "Revisar" y su nivel (cada fila con problema cuenta uno en su color).
    SiteLevel? postsLevel;
    String? postsTag;
    // Son dos cosas distintas: faltan guardas por asignar, o el puesto está solo ahora.
    if (short > 0 || worst.index > SiteLevel.unknown.index) {
      postsLevel = worst.index > SiteLevel.yellow.index ? worst : SiteLevel.yellow;
      postsTag = [
        if (aloneShort(states) case final a?) a,
        if (short > 0) short == 1 ? 'Falta asignar 1 guarda' : 'Faltan asignar $short guardas',
      ].join(' · ');
    }
    final photoLevel = missed > 0 ? SiteLevel.yellow : null;
    final peopleRows = <Widget>[
      _hubRow(
        icon: Icons.domain_rounded,
        title: 'Puestos',
        small: '${s.posts.length}',
        level: postsLevel,
        tag: postsTag,
        onTap: () => _sub('Puestos', _postsScreen),
      ),
      _hubRow(
        icon: Icons.groups_outlined,
        title: 'Supervisores, guardas y contactos',
        onTap: () => _sub(
            'Personas',
            (s) => [
                  if (s.id != null)
                    SiteSupervisorsCard(
                        siteId: s.id!,
                        companyId: s.companyId,
                        asAdmin: widget.asAdmin),
                  if (s.id != null && widget.asAdmin && s.companyId != null)
                    SiteGuardsCard(siteId: s.id!, companyId: s.companyId!),
                  _contactsCard(s),
                ]),
      ),
    ];
    final recordRows = <Widget>[
      if (s.id != null && AppModules.on('fotos'))
        _hubRow(
          icon: Icons.photo_camera_outlined,
          title: 'Reportes con foto',
          small: o == null
              ? null
              : (photos?['enabled'] == false ? 'Apagado (opcional)' : '$done hechos hoy'),
          level: photoLevel,
          tag: missed > 0 ? '$missed sin hacer' : null,
          onTap: () => _sub(
              'Reportes con foto',
              (s) => [
                    PhotoReportsSiteCard(
                        siteId: s.id!,
                        contacts: s.contacts,
                        asAdmin: widget.asAdmin)
                  ]),
        ),
      if (s.visitorControl)
        _hubRow(
          icon: Icons.login_rounded,
          title: 'Visitas',
          small: _insideText,
          onTap: () => _sub('Visitas', (s) => [_entriesCard(s)]),
        ),
      _hubRow(
        icon: Icons.menu_book_outlined,
        title: 'Bitácora',
        small: (_log ?? const []).isEmpty
            ? null
            : 'última ${_hm(_lastLog(_log!))}',
        onTap: () => _sub('Bitácora', (s) => [_logCard()]),
      ),
      if (s.id != null && s.approved)
        _hubRow(
          icon: Icons.edit_note_rounded,
          title: 'Novedades del guarda',
          small: 'Notas sin alarma · el cliente solo ve las que marque',
          onTap: () => _sub('Novedades del guarda', (s) => [NoveltiesCard(siteId: s.id!, canManage: true)]),
        ),
      if (s.id != null && AppModules.on('rondas'))
        _hubRow(
          icon: Icons.qr_code_scanner_rounded,
          title: 'Rondas',
          small: 'Puntos con foto o QR, horario y lo que ve el cliente',
          onTap: () => _sub('Rondas',
              (s) => [PatrolSiteCard(siteId: s.id!, siteName: s.name, asAdmin: widget.asAdmin)]),
        ),
    ];
    final missingEmergency = o?['missing_emergency'] as String?;
    final answered = surveyQuestions
        .where((q) => surveyValueText(s.survey[q.key]).trim().isNotEmpty)
        .length;
    final configRows = <Widget>[
      if (_canEdit)
        _hubRow(
          icon: Icons.edit_note_rounded,
          title: widget.asAdmin
              ? 'Datos del sitio y asignar guardas'
              : 'Completar o editar propuesta',
          onTap: _busy ? () {} : _edit,
        ),
      if (s.id != null)
        _hubRow(
          icon: Icons.phone_in_talk_outlined,
          title: 'Números de emergencia',
          level: missingEmergency != null ? SiteLevel.yellow : null,
          tag: missingEmergency != null ? 'Falta $missingEmergency' : null,
          onTap: () => _sub('Números de emergencia',
              (s) => [SiteEmergencyCard(siteId: s.id!)]),
        ),
      if (s.id != null && widget.asAdmin)
        _hubRow(
          icon: Icons.timer_outlined,
          title: 'Tiempos de alertas',
          small: _alertsOff.isEmpty || !_state.good ? 'GPS, fuera del puesto, sin señales, alerta cerrada' : '${_alertsOff.length} apagada${_alertsOff.length == 1 ? '' : 's'}',
          onTap: () => _sub('Tiempos de alertas',
              (s) => [SiteAlertTimingsCard(siteId: s.id!)]),
        ),
      if (s.id != null && widget.asAdmin)
        _hubRow(
          icon: Icons.stairs_outlined,
          title: siteAlertStepsTitle,
          small: 'Minutos para el supervisor, monitoreo y la administración',
          onTap: () => _sub(siteAlertStepsTitle, (s) => [SiteAlertStepsCard(siteId: s.id!)]),
        ),
      if (s.approved && s.id != null && widget.asAdmin && _withoutGps)
        _hubRow(
          icon: Icons.qr_code_2_rounded,
          title: 'QR de la entrada',
          small: 'Para marcar la llegada donde no hay GPS',
          onTap: () => _sub('QR de la entrada', (s) => [SiteEntryQrCard(siteId: s.id!, siteName: s.name)]),
        ),
      if (s.id != null && widget.asAdmin)
        _hubRow(
          icon: Icons.phonelink_lock_outlined,
          title: 'Teléfonos personales',
          small: 'Heredar de la empresa, permitir o solo registrados',
          onTap: () => _sub('Teléfonos personales', (s) => [SitePhonesCard(siteId: s.id!)]),
        ),
      if (s.id != null && (s.visitorControl || widget.asAdmin))
        _hubRow(
          icon: Icons.sensor_door_outlined,
          title: s.visitorControl && widget.asAdmin
              ? 'Garita y condóminos'
              : (s.visitorControl ? 'Garita' : 'Condóminos'),
          onTap: () => _sub(
              'Garita y condóminos',
              (s) => [
                    if (s.visitorControl)
                      GateSiteCard(siteId: s.id!, asAdmin: widget.asAdmin),
                    if (widget.asAdmin) _condoCard(s),
                  ]),
        ),
      _hubRow(
        icon: Icons.tune_rounded,
        title: 'Datos y reglas de ingreso',
        onTap: () => _sub(
            'Datos y reglas de ingreso',
            (s) => [
                  _datosCard(s),
                  if (s.visitorControl && widget.asAdmin) _modeCard(s),
                  if (s.visitorControl && widget.asAdmin) _entryModeCard(s),
                  if (s.visitorControl && widget.asAdmin) _docRuleCard(s),
                ]),
      ),
      _hubRow(
        icon: Icons.fact_check_outlined,
        title: 'Levantamiento de seguridad',
        small: '$answered de ${surveyQuestions.length}',
        onTap: () => _sub('Levantamiento de seguridad', (s) => [_surveyCard(s)]),
      ),
      if (widget.asAdmin)
        _hubRow(
          icon: s.active
              ? Icons.pause_circle_outline_rounded
              : Icons.play_circle_outline_rounded,
          title: s.active ? 'Desactivar el sitio' : 'Activar el sitio',
          onTap: _busy ? () {} : _toggleActive,
        ),
    ];
    // Punto de color en la pestaña si algo de su grupo pide atención.
    final tabLevels = <SiteLevel?>[
      null,
      postsLevel,
      photoLevel,
      missingEmergency != null ? SiteLevel.yellow : null,
    ];

    return [
      // Quien cubre un puesto (supervisor o administrador) ve aquí la ronda QR de ese puesto; si no cubre nada, no se ve.
      if (s.id != null && AppModules.on('rondas')) CoverPatrolCard(siteId: s.id!),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Row(children: [
          level == SiteLevel.red
              ? const BreathingDot(size: 11)
              : Container(
                  width: 11,
                  height: 11,
                  decoration:
                      BoxDecoration(color: lc.$1, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
                o == null
                    ? (_state.waiting ? 'Cargando estado…' : 'No se pudo actualizar el estado del sitio')
                    : SiteLevels.label(o, level),
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 14.5)),
          ),
          if (!s.active) const Pill('Inactivo', AppColors.muted),
        ]),
      ),
      if (o?['punctuality'] is Map &&
          const ['late', 'late_seen', 'missing', 'covered_way', 'covered']
              .contains((o!['punctuality'] as Map)['status']))
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
          child: PunctualityLine(
              p: o['punctuality'] as Map,
              canMark: true,
              canArrive: true,
              onChanged: _afterChange),
        ),
      _tabBar(tabLevels),
      const SizedBox(height: 14),
      if (_tab == 0) ...[
      for (final a in _alertsOff)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Panel(
            child: Row(children: [
              const Icon(Icons.notifications_off_outlined, size: 20, color: AppColors.muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                    'Sin alerta de ${const {'gps': 'GPS', 'outside': 'fuera del puesto', 'silent': 'señales'}[a['kind']] ?? a['kind']} en este sitio'
                    '${(a['note'] as String?) == null ? '' : ' · ${a['note']}'}',
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
              ),
            ]),
          ),
        ),
      SiteLocationCard(
          lat: s.lat,
          lng: s.lng,
          address: s.address,
          canEdit: _canEdit,
          name: s.name,
          radius: s.radius,
          siteId: s.id,
          onDuty: _duty),
      const SizedBox(height: 2),
      _caption('Ahora'),
      if (s.approved && s.id != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            // Si hay algo que cubrir lo contesta la base: el botón le pregunta y se esconde solo.
            SiteCoverButton(siteId: s.id!, tick: _ov),
            if (AppModules.on('fotos'))
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => openPhotoRequest(context, siteId: s.id!, contacts: s.contacts),
                icon: const Icon(Icons.add_a_photo_outlined, size: 19),
                label: const Text('Pedir foto'),
              ),
          ]),
        ),
      if (o != null && s.posts.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Panel(
            padding: EdgeInsets.zero,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _dutyByPost()),
          ),
        ),
      if (s.id != null) ReliefSiteCard(siteId: s.id!),
      if (s.id != null)
        SiteAlertsCard(
            siteId: s.id!, includeEscalated: widget.asAdmin, posts: _state.good ? _states : null, postsWaiting: _state.waiting),
      ] else if (_tab == 1)
        _group(peopleRows)
      else if (_tab == 2)
        _group(recordRows)
      else
        _group(configRows),
    ];
  }

  static const _tabNames = ['Hoy', 'Personal y puestos', 'Registros', 'Configuración'];

  Widget _tabBar(List<SiteLevel?> levels) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (var i = 0; i < _tabNames.length; i++)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                selected: _tab == i,
                showCheckmark: false,
                label: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text(_tabNames[i],
                      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
                  if (levels[i] != null) ...[
                    const SizedBox(width: 6),
                    Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                            color: SiteLevels.colors(levels[i]!).$1, shape: BoxShape.circle)),
                  ],
                ]),
                onSelected: (_) => setState(() => _tab = i),
              ),
            ),
        ]),
      );

  /// Cada puesto con su estado (el de la base) y, debajo, a quién se puede llamar en él.
  List<Widget> _dutyByPost() {
    const pad = EdgeInsets.fromLTRB(14, 12, 14, 8);
    final states = _states, sure = _state.good, duty = _duty;
    final rows = <Widget>[];
    void add(Widget w) {
      if (rows.isNotEmpty) rows.add(const Divider(height: 1, thickness: 1, color: AppColors.line));
      rows.add(w);
    }

    if (states == null || !sure) add(const Padding(padding: pad, child: PostsUnread()));
    final shown = <Map<String, dynamic>>{};
    for (final p in states ?? const <PostState>[]) {
      add(PostStateLine(p, confirmed: sure, padding: pad));
      for (final g in duty.where((g) => g['post_id'] == p.id)) {
        shown.add(g);
        rows.add(_dutyRow(g, false));
      }
    }
    // Un puesto que ya no está en la lista (desactivado): igual se muestra a su guarda.
    for (final g in duty) {
      if (!shown.contains(g)) add(_dutyRow(g, true));
    }
    return rows;
  }

  Widget _dutyRow(Map<String, dynamic> g, bool showPost) {
    final name = (g['name'] as String?) ?? 'Guarda';
    final since = g['since'] as String?;
    final phone = g['phone'] as String?;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(children: [
        RingAvatar(
            name: name, color: SiteLevels.colors(g['counts'] == false || !_state.good ? SiteLevel.unknown : SiteLevel.ok).$1, size: 44),
        const SizedBox(width: 12),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name,
                style: const TextStyle(
                    fontWeight: FontWeight.w600, fontSize: 15.5)),
            // Desde cuándo tiene el puesto ya lo dice la línea del puesto, arriba.
            if (showPost || g['counts'] == false)
              Text(
                [
                  if (showPost && g['post'] != null) '${g['post']}',
                  if (g['counts'] == false) kNoLongerHere else if (since != null) 'desde ${_hm(since)}'
                ].join(' · '),
                style: const TextStyle(color: AppColors.muted, fontSize: 13.5),
              ),
            if (movingTo(g, _states) case final to?)
              Text('Su puesto ahora es $to. Todavía no lo recibe.', style: const TextStyle(color: kOrange, fontSize: 13.5)),
            if (movableShift(g) != null && postsToMove(g, _states).isNotEmpty)
              TextButton(
                style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 44)),
                onPressed: () async {
                  if (await moveGuard(context, g, _states)) await _refreshAll();
                },
                child: const Text('Cambiar de puesto'),
              ),
            // Se fue sin entregar el puesto: solo el administrador (el servidor lo exige).
            if (widget.asAdmin && g['guard_id'] != null)
              TextButton(
                style: TextButton.styleFrom(
                    foregroundColor: AppColors.danger, padding: EdgeInsets.zero, minimumSize: const Size(0, 44)),
                onPressed: () async {
                  await closeGuardDuty(context,
                      siteId: widget.siteId, guardId: g['guard_id'] as String, guardName: name);
                },
                child: const Text('Cerrar turno'),
              ),
          ]),
        ),
        if (phone != null)
          IconButton(
            tooltip: 'Llamar a $name',
            onPressed: () => callNumber(phone),
            icon: const Icon(Icons.call_rounded),
            style:
                IconButton.styleFrom(backgroundColor: const Color(0xFFF1F2F5)),
          ),
      ]),
    );
  }

  String _hm(String iso) {
    final d = DateTime.parse(iso).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final now = DateTime.now();
    final today =
        d.year == now.year && d.month == now.month && d.day == now.day;
    return today
        ? timeOf(d)
        : '${two(d.day)}/${two(d.month)} ${timeOf(d)}';
  }

  String get _insideText =>
      '${_inside == null ? kNoData : countText(_inside!.length, good: _state.good)} dentro';

  Widget _entriesCard(SiteFull s) {
    String title(Map<String, dynamic> e) {
      final plate = e['plate'] as String?;
      final name = e['person_name'] as String?;
      return [
        if (plate != null && plate.isNotEmpty) fmtPlate(plate),
        if (name != null && name.isNotEmpty) name
      ].join(' · ');
    }

    String company(Map<String, dynamic> e) =>
        ((e['visitor_companies'] as Map?)?['name'] as String?) ??
        (e['visitor_company_text'] as String?) ??
        (e['company_name'] as String?) ??
        '';
    return _card(
      'Ingresos y salidas',
      [
        Text('Dentro ahora: ${_inside == null ? kNoData : countText(_inside!.length, good: _state.good)}',
            style: const TextStyle(fontWeight: FontWeight.w800)),
        for (final e in (_inside ?? const <Map<String, dynamic>>[]).take(10))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Text(
                '${title(e)}${company(e).isEmpty ? '' : ' · ${company(e)}'} · entró ${_hm(e['entered_at'] as String)}'),
          ),
        const SizedBox(height: 10),
        const Text('Últimos registros',
            style: TextStyle(color: AppColors.muted, fontSize: 13)),
        if ((_entries ?? const []).isEmpty)
          const NoneText('Aún no hay ingresos.'),
        for (final e in _entries ?? const <Map<String, dynamic>>[])
          InkWell(
            onTap: () => openVisitHistory(
              context,
              companyId: s.companyId,
              query: (e['doc_number'] as String?) ??
                  (e['plate'] as String?) ??
                  (e['person_name'] as String?),
              canSeePhotos: widget.asAdmin,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        '${title(e)}${company(e).isEmpty ? '' : ' · ${company(e)}'}\n'
                        'Entró ${_hm(e['entered_at'] as String)}'
                        '${e['exited_at'] != null ? ' · salió ${_hm(e['exited_at'] as String)}' : ' · dentro'}'
                        '${e['entry_offline'] == true ? ' · registrado sin señal' : ''}',
                      ),
                      HourDoubt(e),
                    ]),
                  ),
                  if (widget.asAdmin && e['doc_photo_path'] != null)
                    IconButton(
                      tooltip: 'Ver foto del documento',
                      onPressed: () async {
                        await showVisitorPhoto(context, e);
                      },
                      icon: const Icon(Icons.badge_rounded,
                          color: AppColors.navy),
                    ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => openVisitHistory(
              context,
              companyId: s.companyId,
              siteId: s.id,
              canSeePhotos: widget.asAdmin,
              title: 'Historial · ${s.name}',
            ),
            icon: const Icon(Icons.manage_search_rounded),
            label: const Text('Historial de visitas de este sitio'),
          ),
        ),
        if (widget.asAdmin && s.companyId != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => openVisitorPhotos(context,
                  companyId: s.companyId!,
                  siteId: s.id,
                  title: 'Fotos · ${s.name}'),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Fotos de documentos de este sitio'),
            ),
          ),
      ],
      trailing: Pill(_insideText,
          (_inside ?? const []).isEmpty ? AppColors.muted : AppColors.navy),
    );
  }

  /// La hora de lo último que pasó: la lista va por llegada, y arriba puede haber algo de ayer que entró recién.
  String _lastLog(List<Map<String, dynamic>> log) => [for (final l in log) l['happened_at'] as String]
      .reduce((a, b) => DateTime.parse(a).isAfter(DateTime.parse(b)) ? a : b);

  String _author(Map<String, dynamic> l, AdminData? d) {
    // Atención de alerta: rol y nombre de quien escribió (guardado en la anotación).
    final role = l['author_label'] as String?;
    final saved = l['author_name'] as String?;
    if (role != null) return ' · $role${saved != null ? ' · $saved' : ''}';
    final name = (l['author'] as Map?)?['full_name'] as String?;
    if (name != null && name.isNotEmpty) return ' · $name';
    final id = l['author_id'] as String?;
    if (id == null || d == null) return '';
    return ' · ${d.guardName(id)}';
  }

  Widget _logCard() {
    const labels = {
      'sin_novedad': 'Sin novedad',
      'novedad': 'Novedad',
      'incidente': 'Incidente',
      'mantenimiento': 'Mantenimiento',
      'visita_supervisor': 'Visita del supervisor',
      'relevo': 'Relevo',
      'panico': 'Pánico',
      'respuesta': 'Atención de alerta',
    };
    const icons = {
      'incidente': Icons.report_rounded,
      'panico': Icons.sos_rounded,
      'respuesta': Icons.forum_rounded,
      'relevo': Icons.swap_horiz_rounded,
      'sin_novedad': Icons.check_circle_outline_rounded,
      'mantenimiento': Icons.build_rounded,
      'visita_supervisor': Icons.badge_rounded,
    };
    final d = widget.d;
    return _card('Bitácora de novedades', [
      if ((_log ?? const []).isEmpty)
        const NoneText('Sin anotaciones recientes.'),
      for (final l in _log ?? const <Map<String, dynamic>>[])
        Builder(builder: (_) {
          final cat = l['category'] as String? ?? '';
          final hot = cat == 'incidente' || cat == 'panico';
          final color = hot ? AppColors.danger : (cat == 'respuesta' ? AppColors.navy : AppColors.muted);
          final body = (l['body'] as String?) ?? '';
          final resolved = cat == 'respuesta' && body.contains('RESUELTA');
          return Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: (resolved ? kOk : color).withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(10),
              border: Border(left: BorderSide(color: resolved ? kOk : color, width: 4)),
            ),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icons[cat] ?? Icons.notes_rounded, size: 20, color: resolved ? kOk : color),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    '${labels[cat] ?? cat}${_author(l, d)}${l['offline'] == true ? ' · sin señal' : ''}',
                    style: TextStyle(color: resolved ? kOk : color, fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  if (body.isNotEmpty)
                    Text(body, style: TextStyle(fontWeight: hot || resolved ? FontWeight.w700 : FontWeight.w400)),
                  HourDoubt(l),
                ]),
              ),
              const SizedBox(width: 8),
              Text(_hm(l['happened_at'] as String), style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            ]),
          );
        }),
      TextButton.icon(
        style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: EdgeInsets.zero),
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => AlertHistoryPage(siteId: widget.siteId))),
        icon: const Icon(Icons.forum_rounded),
        label: const Text('Ver casos de alertas con su conversación'),
      ),
    ]);
  }

  String _every(int m) => m % 60 == 0 ? 'cada ${m ~/ 60} h' : 'cada $m min';

  Widget _implLine(EditImplement i) {
    final t = _type(i.typeId);
    final extra = [
      if (i.label.isNotEmpty) i.label,
      if (i.serial.isNotEmpty) 'serie ${i.serial}',
      if (t?.tracking == 'count') '${i.quantity} unidades',
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(Icons.circle, size: 10, color: sevColor(t?.severity)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '${t?.name ?? 'Implemento'}${extra.isEmpty ? '' : ' · $extra'}',
            ),
          ),
          if (i.status != 'ok')
            Pill(implStatusLabel(i.status),
                i.status == 'missing' ? AppColors.danger : kOrange),
        ],
      ),
    );
  }
}

