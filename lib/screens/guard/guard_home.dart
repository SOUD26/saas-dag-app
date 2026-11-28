import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:url_launcher/url_launcher.dart';

import '../../models/profile.dart';
import '../../panic/emergency_calls.dart';
import '../../panic/panic.dart';
import '../../push/native_alarm.dart' show NativeAlarm, sendPanicSms;
import '../../supabase.dart';
import '../../widgets/ds.dart';
import 'guard_checklist.dart';
import 'guard_entry.dart';
import 'guard_incident.dart';
import 'guard_inside.dart';
import 'guard_progress.dart';
import 'guard_log.dart';
import 'guard_relief.dart';
import 'guard_reports.dart';
import 'guard_session.dart';
import 'guard_store.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

/// Pantalla del guarda. Funciona sin señal: lo que hace se guarda en el teléfono y se envía solo.
class GuardHome extends StatefulWidget {
  const GuardHome({super.key, required this.profile});
  final Profile profile;

  @override
  State<GuardHome> createState() => _GuardHomeState();
}

class _GuardHomeState extends State<GuardHome> with WidgetsBindingObserver {
  GuardSession? _s;
  bool _loading = true;
  bool _closing = false;
  Timer? _timer;
  String? _photoUrl;
  String? _photoFor;
  int _tab = 0; // 0 Inicio, 1 Dentro, 2 Bitácora, 3 Supervisor

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PanicContext.guardSend = _sendPanic;
    PanicContext.guardInfo = _panicInfo;
    _open();
    // SMS de respaldo del pánico: se pide el permiso una vez (solo en el APK).
    if (NativeAlarm.available) Permission.sms.request();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PanicContext.guardSend = null;
    PanicContext.guardInfo = null;
    _timer?.cancel();
    _s?.removeListener(_changed);
    _s?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _s?.refresh();
  }

  /// Pánico: se intenta enviar de una vez (no espera su turno en la cola); si no hay señal, queda en la cola.
  ({List<EmergencyNumber> local, String? supName, String? supPhone}) _panicInfo() {
    final s = _s;
    final sup = s == null || s.supervisors.isEmpty ? null : s.supervisors.first;
    return (
      local: [for (final n in (s?.site?['emergency'] as List?) ?? const []) if (n is Map) EmergencyNumber.fromMap(n)],
      supName: sup?['name'] as String?,
      supPhone: sup?['phone'] as String?,
    );
  }

  /// SMS de respaldo desde la línea del teléfono (no necesita internet):
  /// sin señal → a los 15 s, si el pánico sigue en cola; con señal → si nadie lo atiende en 2 min.
  /// Va a los supervisores del sitio y a la administración (ver `sms_contacts` en guard_context).
  Future<void> _panicBackup(String id, bool queued, double? lat, double? lng) async {
    final s = _s;
    final site = s?.site;
    if (s == null || site == null || !NativeAlarm.available) return;
    List<String> readNumbers() => <String>{
      for (final c in (s.site?['sms_contacts'] as List?) ?? const [])
        if (c is Map && (c['phone'] as String?)?.isNotEmpty == true) c['phone'] as String,
    }.toList();
    final start = DateTime.now();
    if (queued) {
      await Future<void>.delayed(const Duration(seconds: 15));
      if (!s.store.outbox.any((o) => o.id == id)) queued = false; // ya salió: se espera la atención
    }
    if (!queued) {
      while (DateTime.now().difference(start) < const Duration(minutes: 2)) {
        await Future<void>.delayed(const Duration(seconds: 20));
        try {
          final r = await supabase.from('panic_events').select('attended_at').eq('id', id).maybeSingle();
          if (r != null && r['attended_at'] != null) return; // ya lo atendieron
        } catch (_) {
          // sin señal: sigue esperando hasta los 2 min
        }
      }
    }
    // Los contactos pueden haber cambiado (supervisor nuevo o reemplazado): con señal se piden de nuevo.
    try {
      await s.refresh().timeout(const Duration(seconds: 4));
    } catch (_) {}
    final numbers = readNumbers();
    if (numbers.isEmpty) return;
    final me = s.ctx?['guard'] as Map?;
    final text = 'PANICO SaaS-DAG: ${me?['name'] ?? 'Guarda'} en ${site['name'] ?? 'su sitio'}, ${hhmm(start)}.'
        '${queued ? ' Sin internet.' : ' Nadie lo ha atendido.'}'
        '${lat != null && lng != null ? ' Ubicacion: https://maps.google.com/?q=${lat.toStringAsFixed(5)},${lng.toStringAsFixed(5)}' : ''}'
        '${(me?['phone'] as String?)?.isNotEmpty == true ? ' Llame al guarda: ${me!['phone']}' : ''}';
    final sent = await sendPanicSms(numbers, text);
    if (!mounted || sent <= 0) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text('Se mandó SMS de respaldo a $sent ${sent == 1 ? 'persona' : 'personas'}', style: const TextStyle(fontSize: 18)),
      backgroundColor: gRed,
      duration: const Duration(seconds: 8),
    ));
  }

  Future<String?> _sendPanic(String id, double? lat, double? lng) async {
    final s = _s;
    final site = s?.site;
    if (s == null || site == null) return null;
    final params = <String, dynamic>{
      'p_id': id,
      'p_site_id': site['site_id'],
      'p_post_id': s.dutyPost?['id'],
      'p_lat': lat,
      'p_lng': lng,
      'p_happened_at': DateTime.now().toUtc().toIso8601String(),
    };
    try {
      await supabase.rpc('trigger_panic', params: params).timeout(const Duration(seconds: 8));
      unawaited(s.refresh()); // aparece la tarjeta "Llenar el parte"
      unawaited(_panicBackup(id, false, lat, lng));
      return 'sent';
    } on PostgrestException {
      return null; // el servidor lo rechazó (por ejemplo, ya no está asignado a ese sitio)
    } catch (_) {
      await s.enqueue(GuardOp(id: id, kind: 'panic', label: 'Pánico', at: DateTime.now(), params: params));
      unawaited(s.sync());
      unawaited(_panicBackup(id, true, lat, lng));
      return 'queued';
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _open() async {
    final store = await GuardStore.open(widget.profile.id);
    final s = GuardSession(store, widget.profile)..addListener(_changed);
    if (!mounted) return;
    setState(() => _s = s);
    await s.refresh();
    if (!mounted) return;
    setState(() => _loading = false);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _tick());
  }

  Future<void> _tick() async {
    final s = _s;
    if (s == null) return;
    final last = s.lastRefresh;
    if (last == null || DateTime.now().difference(last).inMinutes >= 10) {
      await s.refresh();
    } else {
      await s.sync();
    }
    if (_closing && s.pending == 0) await _signOut();
  }

  Future<void> _signOut() async {
    _timer?.cancel();
    await supabase.auth.signOut();
  }

  // ───────────────────────── Iniciar turno ─────────────────────────

  Future<({double? lat, double? lng})> _locate() async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => guardFrame(
        ctx,
        const Dialog(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: gNavy),
                SizedBox(height: 18),
                Text('Buscando su ubicación…', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
    double? lat;
    double? lng;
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
      }
    } catch (_) {
      // Sin GPS: el servidor lo marca como alerta "sin GPS".
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    return (lat: lat, lng: lng);
  }

  Future<Map<String, dynamic>?> _choosePost(List<Map<String, dynamic>> posts) {
    return showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        Dialog(
          insetPadding: const EdgeInsets.all(18),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const GuardTitle('¿En qué puesto está?'),
                for (final p in posts)
                  GuardButton(
                    icon: Icons.shield_rounded,
                    label: p['name'] as String? ?? 'Puesto',
                    color: gNavy,
                    height: 76,
                    onTap: () => Navigator.of(ctx).pop(p),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _startShift() async {
    final s = _s;
    final site = s?.site;
    if (s == null || site == null) return;
    final posts = s.posts;
    if (posts.isEmpty) {
      await showDone(context,
          title: 'Este sitio no tiene puestos', sub: 'Llame a su supervisor.', color: gOrange, icon: Icons.info_rounded);
      return;
    }
    var post = s.myPost ?? posts.first;
    if (posts.length > 1) {
      final chosen = await _choosePost(posts);
      if (chosen == null || !mounted) return;
      post = chosen;
    }
    final siteId = site['site_id'] as String;

    // 1. Llegada con GPS (sin cara mientras no exista el reconocimiento facial).
    if (!s.store.recentlyVerified(siteId)) {
      final pos = await _locate();
      if (!mounted) return;
      final id = newId();
      await s.enqueue(GuardOp(
        id: id,
        kind: 'verification',
        label: 'Inicio de turno',
        at: DateTime.now(),
        params: {
          'p_client_id': id,
          'p_site_id': siteId,
          'p_device_id': null,
          'p_kind': 'shift_start',
          'p_method': 'password_fallback',
          'p_face_score': null,
          'p_matched_guard_id': null,
          'p_lat': pos.lat,
          'p_lng': pos.lng,
          'p_fallback_reason': 'reconocimiento facial no instalado',
          'p_photo_path': null,
          'p_happened_at': DateTime.now().toUtc().toIso8601String(),
        },
      ));
      await s.store.markVerified(siteId);
      unawaited(s.sync());
    }
    if (!mounted) return;

    // 2. Consignas del puesto.
    var ordersSeen = false;
    final orders = ((post['orders'] as String?) ?? '').trim();
    if (orders.isNotEmpty) {
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => _OrdersPage(postName: post['name'] as String? ?? 'Puesto', orders: orders)),
      );
      if (ok != true || !mounted) return;
      ordersSeen = true;
    }

    // 3. Recibir el puesto.
    final received = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => GuardChecklistPage(session: s, post: post, kind: 'reception', ordersSeen: ordersSeen),
      ),
    );
    if (received == true) {
      await s.store.setDuty(post['id'] as String);
      _changed();
    }
  }

  // ───────────────────────── Entregar y salir ─────────────────────────

  Future<void> _deliver() async {
    final s = _s;
    final post = s?.dutyPost;
    if (s == null || post == null) return;
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => GuardChecklistPage(session: s, post: post, kind: 'delivery')),
    );
    if (ok != true || !mounted) return;
    await s.store.setDuty(null);
    _changed();
    if (!mounted) return;
    final close = await askYesNo(context, '¿Terminó su turno?',
        sub: 'Cierre sesión para que el siguiente guarda entre con su usuario.',
        yes: 'Sí, cerrar sesión',
        no: 'No, sigo aquí');
    if (close) await _closeSession();
  }

  Future<void> _closeSession() async {
    final s = _s;
    if (s == null) return;
    if (s.onDuty) {
      final deliver = await askYesNo(context, 'Todavía tiene el puesto',
          sub: 'Antes de salir, entregue el puesto.', yes: 'Entregar el puesto', no: 'Cancelar', color: gRed);
      if (deliver) await _deliver();
      return;
    }
    await s.sync();
    if (!mounted) return;
    if (s.pending == 0) {
      await _signOut();
      return;
    }
    final wait = await askYesNo(context, 'Hay ${s.pending} registros sin enviar',
        sub: 'Se envían solos cuando haya señal, pero solo con su usuario. Lo mejor es esperar con la app abierta.',
        yes: 'Esperar la señal',
        no: 'Salir igual',
        color: gAmber);
    if (wait) {
      setState(() => _closing = true);
    } else {
      await _signOut();
    }
  }

  Future<void> _call(String phone) async {
    try {
      await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      if (mounted) await showDone(context, title: 'Llame al $phone', color: gNavy, icon: Icons.phone_rounded);
    }
  }

  Future<void> _photo(String? path) async {
    if (path == null || path == _photoFor) return;
    _photoFor = path;
    try {
      final url = await supabase.storage.from('avatars').createSignedUrl(path, 3600);
      if (mounted) setState(() => _photoUrl = url);
    } catch (_) {
      _photoFor = null; // se reintenta cuando haya señal
    }
  }

  // ───────────────────────── Pantalla ─────────────────────────

  Widget _simple(String title, String sub, {List<Widget> extra = const []}) {
    return GuardPage(
      title: 'Guarda',
      children: [
        GuardTitle(title, sub: sub),
        ...extra,
        GuardButton(icon: Icons.refresh_rounded, label: 'Reintentar', color: gNavy, onTap: () => _s?.refresh()),
        GuardButton(icon: Icons.logout_rounded, label: 'Cerrar sesión', color: gSoft, onTap: _signOut),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    if (s == null || (_loading && s.ctx == null)) {
      return guardFrame(context, const Scaffold(body: Center(child: CircularProgressIndicator(color: gNavy))));
    }
    if (s.ctx == null) {
      return _simple('Necesita señal', 'La primera vez el teléfono debe tener internet para bajar sus datos. Después funciona sin señal.');
    }
    if (s.sites.isEmpty) {
      return _simple('No tiene sitio asignado', 'Llame a su supervisor para que lo asignen a un sitio.');
    }
    final site = s.site;
    if (site == null) {
      return GuardPage(
        title: 'Elija su sitio',
        children: [
          GuardTitle('¿Dónde está hoy?', sub: 'Hola, ${widget.profile.firstName}'),
          for (final x in s.sites)
            GuardButton(
              icon: Icons.place_rounded,
              label: x['name'] as String? ?? 'Sitio',
              sub: x['address'] as String?,
              color: gNavy,
              onTap: () => s.chooseSite(x['site_id'] as String),
            ),
        ],
      );
    }
    if (_closing) {
      return GuardPage(
        title: 'Cerrando sesión',
        children: [
          GuardTitle('Esperando señal…',
              sub: 'Faltan ${s.pending} registros por enviar. Deje la app abierta: cuando haya señal se envían y se cierra la sesión sola.'),
          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(color: gNavy))),
          GuardButton(icon: Icons.sync_rounded, label: 'Intentar ahora', color: gNavy, onTap: _tick),
          GuardButton(icon: Icons.logout_rounded, label: 'Salir igual', color: gSoft, onTap: _signOut),
        ],
      );
    }

    final duty = s.dutyPost;
    if (duty == null) GuardProgress.reset(); // el avance empieza en cero con cada turno
    final sup = s.supervisors.isEmpty ? null : s.supervisors.first;
    if (sup != null && s.online) _photo(sup['avatar_path'] as String?);
    final inside = s.visitorControl ? s.store.inside(site['site_id'] as String).length : 0;

    final home = GuardPage(
      title: site['name'] as String? ?? 'Sitio',
      showHeader: false,
      children: [
        // Avisos verdes del supervisor: una franja delgada arriba de todo con el más reciente (Isaac).
        if (s.responses.isNotEmpty) _responseStrip(s.responses),
        const _GuardClock(), // encabezado: la hora siempre arriba
        // 1) Lo urgente primero: parte del incidente, relevo, fotos, respuesta del supervisor.
        if (s.pendingReport != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: StatusCard(
              kind: StatusKind.red,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const StatusLabel('Parte del incidente', icon: Icons.assignment_late_rounded),
                  const SizedBox(height: 8),
                  const Text('Cuando ya esté a salvo: cuente qué pasó después del pánico.',
                      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700, height: 1.3)),
                  const SizedBox(height: 12),
                  StatusButton(
                    kind: StatusKind.red,
                    label: 'Llenar el parte',
                    height: 58,
                    onPressed: () async {
                      await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => GuardIncidentPage(session: s, panicId: s.pendingReport!['panic_id'] as String?)));
                      _changed();
                    },
                  ),
                ],
              ),
            ),
          ),
        if (duty != null) ReliefBanner(siteId: site['site_id'] as String),
        if (duty != null) ShiftProgressBar(reportId: s.pendingReport?['panic_id'] as String?, docs: s.docs.length),
        if (duty != null) PhotoTasksPanel(session: s, siteId: site['site_id'] as String),
        // (Isaac) Sin tarjeta de "En turno desde…": la hora grande de arriba y el botón bastan.
        if (!s.online)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: AlertSoftTile(severity: 'orange', title: 'Sin señal', subtitle: 'Lo que haga se guarda y se envía solo después'),
          ),
        _syncCard(s),
        if (duty == null) ...[
          // Respira solo si no hay algo más urgente (p. ej. el parte del incidente): nunca dos a la vez.
          // Más angosto que la pantalla: los halos tienen espacio y no tocan los bordes.
          Padding(
            padding: const EdgeInsets.fromLTRB(40, 20, 40, 14),
            child: Breathe(
              color: gGreen,
              enabled: s.pendingReport == null,
              // La letra va aparte, en la capa de arriba: la respiración pasa por debajo y no la tapa.
              front: const Text('Iniciar turno', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.w900, letterSpacing: 0.3)),
              child: SizedBox(
                height: 72,
                child: GuardMainButton(label: '', color: gGreen, onTap: _startShift),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 18, 4, 16),
            child: Text('Recibir el puesto y revisar el equipo.', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, color: gSoft)),
          ),
        ],
        if (duty != null && s.visitorControl)
          const Padding(
            padding: EdgeInsets.fromLTRB(6, 4, 6, 8),
            child: Text('Visitas y vehículos del complejo', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: gSoft)),
          ),
        if (duty != null && s.visitorControl)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: GuardTile(
                    icon: Icons.login_rounded,
                    label: 'Ingreso',
                    sub: 'Entra al complejo',
                    color: gBlue,
                    onTap: () async {
                      await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => GuardEntryPage(session: s)));
                      _changed();
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GuardTile(
                    icon: Icons.logout_rounded,
                    label: 'Salida',
                    sub: 'Sale · $inside dentro',
                    color: gGreen,
                    onTap: () => setState(() => _tab = 1),
                  ),
                ),
              ],
            ),
          ),
        GuardButton(
          icon: Icons.menu_book_rounded,
          label: 'Anotar novedad',
          sub: 'En la bitácora',
          color: gBlue,
          onTap: () => setState(() => _tab = 2),
        ),
        // (Isaac) Más cerca de "Anotar novedad" y relleno gris para que se note que es entregar el puesto.
        if (duty != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Material(
              color: const Color(0xFF6B7280), // gris medio: más oscuro que el fondo, sin llegar a negro
              borderRadius: BorderRadius.circular(18),
              elevation: 3,
              shadowColor: const Color(0x556B7280),
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: _deliver,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(
                    children: [
                      Icon(Icons.assignment_return_rounded, size: 28, color: Colors.white),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Entregar puesto', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white)),
                            Text('Al terminar su turno', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xE6FFFFFF))),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 28, color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (s.sites.length > 1 && duty == null)
          TextButton(
            onPressed: () => s.store.setSiteId(null).then((_) => _changed()),
            child: const Text('Cambiar de sitio', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          ),
      ],
    );

    final supervisorTab = GuardPage(
      title: 'Supervisor',
      children: [
        if (sup != null)
          _supervisorCard(sup)
        else
          const GuardCard(child: Text('No tiene supervisor asignado.', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
        for (final d in s.docs)
          GuardCard(
            color: const Color(0xFFFFF4E5),
            border: gOrange,
            child: Text(
              '${d['name']}: ${d['status'] == 'missing' ? 'falta entregarlo' : (d['status'] == 'expired' ? 'vencido' : 'vence pronto')}. Avise a su supervisor.',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: gAmber),
            ),
          ),
        const SizedBox(height: 8),
        GuardButton(icon: Icons.logout_rounded, label: 'Cerrar sesión', color: gSoft, onTap: _closeSession),
      ],
    );

    final pages = <Widget>[
      home,
      s.visitorControl
          ? GuardInsidePage(session: s)
          : const GuardPage(title: 'Dentro', children: [
              GuardCard(child: Text('Este sitio no tiene control de visitas.', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700))),
            ]),
      GuardLogPage(session: s),
      supervisorTab,
    ];
    return guardFrame(
      context,
      Scaffold(
        backgroundColor: gBg,
        extendBody: true,
        body: GuardNavScope(child: KeyedSubtree(key: ValueKey(_tab), child: pages[_tab])),
        bottomNavigationBar: DsNavBar(
          // Orden en pantalla (Isaac): SOS · Dentro · Inicio (al centro) · Bitácora · Supervisor.
          // `_tab` conserva su numeración (0 Inicio, 1 Dentro, 2 Bitácora, 3 Supervisor); aquí solo se traduce.
          items: [
            DsNavItem(Icons.groups_rounded, 'Dentro', badge: inside, badgeColor: gBlue),
            const DsNavItem(Icons.home_rounded, 'Inicio'),
            const DsNavItem(Icons.menu_book_rounded, 'Bitácora'),
            DsNavItem(Icons.support_agent_rounded, 'Supervisor', badge: s.docs.length),
          ],
          index: const [1, 0, 2, 3][_tab],
          onTap: (i) => setState(() => _tab = const [1, 0, 2, 3][i]),
          center: const PanicButton(role: AppRole.guard, asMenuItem: true),
          centerAt: 0,
        ),
      ),
    );
  }

  String _responseTitle(Map<String, dynamic> r) =>
      const {'on_way': 'Su supervisor viene en camino', 'calling': 'Su supervisor lo va a llamar', 'help': 'Su supervisor envía apoyo', 'text': 'Mensaje de su supervisor'}[r['kind']] ??
      'Su supervisor vio su reporte';

  Widget _responseStrip(List<Map<String, dynamic>> list) {
    final r = list.first;
    return _ResponseTile(
      title: _responseTitle(r),
      who: r['name'] as String?,
      note: r['note'] as String?,
      detail: '${r['title'] ?? ''}'
          '${DateTime.tryParse(r['at'] as String? ?? '') != null ? ' · ${hhmm(DateTime.parse(r['at'] as String).toLocal())}' : ''}',
      others: [for (final o in list.skip(1)) _responseTitle(o)],
    );
  }

  Widget _syncCard(GuardSession s) {
    final pending = s.pending;
    final bad = s.rejectedCount;
    if (bad > 0) {
      return GuardCard(
        color: const Color(0xFFFDECEA),
        border: gRed,
        child: InkWell(
          onTap: _showRejected,
          child: Text('$bad registros no se aceptaron. Toque aquí y avise a su supervisor.',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gRed)),
        ),
      );
    }
    if (pending > 0) {
      return GuardCard(
        color: const Color(0xFFFFF4E5),
        border: gAmber,
        child: InkWell(
          onTap: () => s.sync(),
          child: Row(
            children: [
              const Icon(Icons.cloud_off_rounded, color: gAmber, size: 30),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  pending == 1 ? '1 registro por enviar. Se envía solo cuando haya señal.' : '$pending registros por enviar. Se envían solos cuando haya señal.',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: gAmber),
                ),
              ),
            ],
          ),
        ),
      );
    }
    // Todo enviado: no se muestra nada (la señal ya se ve en la tarjeta del turno).
    return const SizedBox.shrink();
  }

  Future<void> _showRejected() async {
    final s = _s;
    if (s == null) return;
    final list = s.store.rejected;
    await showDialog<void>(
      context: context,
      builder: (ctx) => guardFrame(
        ctx,
        AlertDialog(
          title: const Text('No se aceptaron', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final o in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text('${dayHhmm(o.at)} · ${o.label}\n${o.error ?? ''}', style: const TextStyle(fontSize: 17)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await s.store.clearRejected();
                if (ctx.mounted) Navigator.of(ctx).pop();
                _changed();
              },
              child: const Text('Ya avisé, borrar la lista', style: TextStyle(fontSize: 17)),
            ),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar', style: TextStyle(fontSize: 17))),
          ],
        ),
      ),
    );
  }

  Widget _supervisorCard(Map<String, dynamic> sup) {
    final name = sup['name'] as String? ?? 'Supervisor';
    final phone = sup['phone'] as String?;
    final initials = name.trim().isEmpty
        ? '?'
        : name.trim().split(RegExp(r'\s+')).take(2).map((w) => w[0].toUpperCase()).join();
    return GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 40,
                backgroundColor: gNavy,
                foregroundImage: _photoUrl != null ? NetworkImage(_photoUrl!) : null,
                child: Text(initials, style: const TextStyle(fontSize: 26, color: Colors.white, fontWeight: FontWeight.w900)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Su supervisor', style: TextStyle(fontSize: 17, color: gSoft)),
                    Text(name, style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900)),
                    if (phone != null && phone.isNotEmpty) Text(phone, style: const TextStyle(fontSize: 19)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (phone != null && phone.isNotEmpty)
            SizedBox(height: 64, child: GuardMainButton(label: 'Llamar', color: gGreen, onTap: () => _call(phone)))
          else
            const Text('Su supervisor no tiene teléfono registrado. Pídale a su administrador que lo agregue.',
                textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: gSoft)),
        ],
      ),
    );
  }
}

/// Respuesta del supervisor: tarjeta verde compacta; la flecha de la derecha abre los detalles.
class _ResponseTile extends StatefulWidget {
  const _ResponseTile({required this.title, this.who, this.note, required this.detail, this.others = const []});
  final String title;
  final String? who;
  final String? note;
  final String detail;
  final List<String> others; // avisos anteriores: se ven al abrir

  @override
  State<_ResponseTile> createState() => _ResponseTileState();
}

class _ResponseTileState extends State<_ResponseTile> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final hasMore = widget.who != null || widget.note != null || widget.detail.trim().isNotEmpty || widget.others.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: StatusCard(
        kind: StatusKind.green,
        padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
        onTap: hasMore ? () => setState(() => _open = !_open) : null,
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(widget.title, maxLines: _open ? 3 : 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
                    ),
                    if (widget.others.isNotEmpty && !_open)
                      Padding(
                        padding: const EdgeInsets.only(right: 2),
                        child: Text('+${widget.others.length} más', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xE6FFFFFF))),
                      ),
                    if (hasMore)
                      Icon(_open ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded, size: 30, color: Colors.white),
                  ],
                ),
              ),
              if (_open) ...[
                if (widget.who != null) Text(widget.who!, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                if (widget.note != null)
                  Padding(padding: const EdgeInsets.only(top: 2), child: Text('«${widget.note}»', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                if (widget.detail.trim().isNotEmpty)
                  Padding(padding: const EdgeInsets.only(top: 2, bottom: 8), child: Text(widget.detail, style: const TextStyle(fontSize: 15, color: Color(0xE6FFFFFF)))),
                for (final o in widget.others)
                  Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('Antes: $o', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700))),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Consignas del puesto: el guarda las lee y las acepta antes de recibir.
class _OrdersPage extends StatelessWidget {
  const _OrdersPage({required this.postName, required this.orders});
  final String postName;
  final String orders;

  @override
  Widget build(BuildContext context) {
    return GuardPage(
      title: 'Consignas',
      bottom: GuardMainButton(label: 'Entendido, las cumpliré', onTap: () => Navigator.of(context).pop(true)),
      children: [
        GuardTitle('Consignas de $postName', sub: 'Léalas antes de recibir el puesto.'),
        GuardCard(child: Text(orders, style: const TextStyle(fontSize: 21, height: 1.45))),
      ],
    );
  }
}

/// Hora grande arriba del inicio del guarda (se actualiza sola).
class _GuardClock extends StatefulWidget {
  const _GuardClock();
  @override
  State<_GuardClock> createState() => _GuardClockState();
}

class _GuardClockState extends State<_GuardClock> {
  static const _days = ['lunes', 'martes', 'miércoles', 'jueves', 'viernes', 'sábado', 'domingo'];
  static const _months = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
  late Timer _t;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void dispose() {
    _t.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = _now;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(hhmm(n),
              style: const TextStyle(fontSize: 52, height: 1, fontWeight: FontWeight.w900, color: gInk, fontFeatures: [FontFeature.tabularFigures()])),
          const SizedBox(width: 12),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${_days[n.weekday - 1]} ${n.day} ${_months[n.month - 1]}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: gSoft)),
          ),
        ],
      ),
    );
  }
}
