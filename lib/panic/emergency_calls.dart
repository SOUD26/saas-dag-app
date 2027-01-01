import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../alerts/web_alarm_state.dart';
import '../supabase.dart';
import '../util/ritmo.dart';
import 'panic_lane.dart';
import 'panic_page.dart';
import 'panic_screens.dart';
import '../util/clock.dart';

/// Números de emergencia nacionales del país de la empresa (columna `countries.emergency_numbers`, llega con `my_country`).
/// Mientras no se sepa el país se usan los de Guatemala (gratis desde cualquier teléfono, aun sin saldo).
/// Lo último que llegó queda guardado en el teléfono: sin señal, y en la pantalla de entrar, se siguen mostrando.
class EmergencyRules {
  static const _prefsKey = 'emergency_numbers1';
  static const _guatemala = <EmergencyNumber>[
    EmergencyNumber('police', 'Policía (PNC)', '110'),
    EmergencyNumber('fire', 'Bomberos Voluntarios (ambulancia)', '122'),
    EmergencyNumber('fire', 'Bomberos Municipales', '123'),
    EmergencyNumber('medical', 'Cruz Roja', '125'),
  ];

  static List<EmergencyNumber> current = _guatemala;

  /// Lee la lista del país (`emergency_numbers` dentro de la respuesta de `my_country`). Vacía o dañada = no cambia nada.
  static List<EmergencyNumber>? parse(Object? raw) {
    if (raw is! List) return null;
    final out = <EmergencyNumber>[
      for (final m in raw)
        if (m is Map && '${m['phone'] ?? ''}'.trim().isNotEmpty) EmergencyNumber.fromMap(m),
    ];
    return out.isEmpty ? null : out;
  }

  /// Aplica el país de quien entró y lo guarda para la próxima vez.
  static Future<void> apply(Object? raw) async {
    final list = parse(raw);
    if (list == null) return;
    current = list;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, jsonEncode(raw));
    } catch (_) {}
  }

  /// Al abrir la app: los últimos números conocidos (la pantalla de entrar no tiene empresa todavía).
  static Future<void> restore() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getString(_prefsKey);
      final list = saved == null ? null : parse(jsonDecode(saved));
      if (list != null) current = list;
    } catch (_) {}
  }

}

List<EmergencyNumber> get nationalEmergency => EmergencyRules.current;

class EmergencyNumber {
  const EmergencyNumber(this.kind, this.label, this.phone);
  final String kind; // police | fire | medical | client | other, y supervisor (solo en pantalla)
  final String label;
  final String phone;

  static EmergencyNumber fromMap(Map m) =>
      EmergencyNumber((m['kind'] as String?) ?? 'other', (m['label'] as String?) ?? 'Contacto', (m['phone'] as String?) ?? '');

  IconData get icon {
    switch (kind) {
      case 'police':
        return Icons.local_police_rounded;
      case 'fire':
        return Icons.local_fire_department_rounded;
      case 'medical':
        return Icons.local_hospital_rounded;
      case 'client':
        return Icons.apartment_rounded;
      case 'supervisor':
        return Icons.support_agent_rounded;
    }
    return Icons.phone_rounded;
  }
}

String emergencyKindLabel(String k) => const {
      'police': 'Policía',
      'fire': 'Bomberos',
      'medical': 'Hospital / ambulancia',
      'client': 'Encargado del cliente',
      'other': 'Otro',
    }[k] ??
    'Otro';

Future<void> callNumber(String phone) async {
  final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
  if (clean.isEmpty) return;
  await launchUrl(Uri(scheme: 'tel', path: clean));
}

/// Los números que se ofrecen en una emergencia: [main], botones grandes; [more], detrás de "Más números". Única dueña de cuáles salen,
/// en qué orden y de que ninguno salga dos veces. Con el pánico [closed] quedan la policía y su supervisor (docs/disenos/el-sos-nunca-queda-tapado.md).
({List<EmergencyNumber> main, List<EmergencyNumber> more}) emergencyButtons({
  List<EmergencyNumber> local = const [],
  String? supervisorName,
  String? supervisorPhone,
  bool closed = false,
}) {
  final country = EmergencyRules.current;
  final police = country.firstWhere((n) => n.kind == 'police', orElse: () => country.first);
  final fire = country.where((n) => n.kind == 'fire' && !sameNumber(n.phone, police.phone)).firstOrNull;
  final sup = (supervisorPhone ?? '').trim();
  final seen = <EmergencyNumber>[];
  // Se queda el que va primero.
  List<EmergencyNumber> fresh(Iterable<EmergencyNumber> l) {
    final from = seen.length;
    for (final n in l) {
      if (_digits(n.phone).isNotEmpty && !seen.any((s) => sameNumber(s.phone, n.phone))) seen.add(n);
    }
    return seen.sublist(from);
  }

  return (
    main: fresh([
      EmergencyNumber('police', 'Policía', police.phone),
      if (fire != null && !closed) fire,
      if (sup.isNotEmpty)
        EmergencyNumber('supervisor', supervisorName == null ? 'Mi supervisor' : 'Supervisor ${supervisorName.split(' ').first}', sup),
    ]),
    more: closed ? const [] : fresh([...local, ...country]),
  );
}

String _digits(String phone) => phone.replaceAll(RegExp('[^0-9]'), '');

/// ¿Marcan al mismo lugar? Con 8 cifras o más basta con que uno termine en el otro: el código de país puede faltar.
bool sameNumber(String a, String b) {
  final (x, y) = (_digits(a), _digits(b));
  return x == y || (x.length >= 8 && y.length >= 8 && (x.endsWith(y) || y.endsWith(x)));
}

/// No se conoce el teléfono del supervisor: los números del país, a un toque.
Future<void> showNationalNumbers(BuildContext context) => showDialog<void>(
      context: context,
      builder: (ctx) {
        final b = emergencyButtons();
        return AlertDialog(
          scrollable: true,
          title: const Text('Falta el teléfono de su supervisor'),
          content: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Este teléfono todavía no lo tiene guardado. Si es una emergencia, llame aquí:', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 12),
            for (final n in [...b.main, ...b.more])
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), alignment: Alignment.centerLeft),
                  onPressed: () => callNumber(n.phone),
                  icon: Icon(n.icon),
                  label: Text('${n.label} · ${n.phone}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
              ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cerrar'))],
        );
      },
    );

/// Pantalla después de enviar el pánico (guarda): llamar a un toque. Funciona sin internet
/// (la llamada usa la línea del teléfono; los números nacionales no necesitan saldo).
Future<void> showEmergencyCalls(
  BuildContext context, {
  required bool queued,
  ValueListenable<PanicProgress>? progress,
  List<EmergencyNumber> local = const [],
  String? supervisorName,
  String? supervisorPhone,
  String? panicId,
}) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (ctx) => EmergencyCallsPage(
      queued: queued,
      progress: progress,
      local: local,
      supervisorName: supervisorName,
      supervisorPhone: supervisorPhone,
      panicId: panicId,
    ),
  ));
}

/// En qué va un pánico, tal como lo sabe el servidor (se consulta cada pocos segundos). Decide el estado; qué color, qué
/// título y qué palabras le tocan lo dice la tabla (`panic_screens.dart`).
class PanicHelpStatus {
  const PanicHelpStatus({this.attendedName, this.attendedRole, this.attendedAt, this.arrivedName, this.closed = false, this.closedAt, this.again = false, this.received = false});
  final String? attendedName;

  /// Rol de quien atiende (`panic_events.attended_role`, lo pone la base). null = no se sabe.
  final String? attendedRole;

  /// Desde cuándo va, o lo atiende. La base guarda además un plazo para volver a sonar (`help_eta`): no es una hora de
  /// llegada que alguien haya dicho, y aquí no se lee.
  final DateTime? attendedAt;
  final String? arrivedName;
  final bool closed;
  final DateTime? closedAt;

  /// Quien iba no marcó la llegada y nadie más lo ha tomado: está sonando otra vez.
  final bool again;
  final bool received; // el servidor ya tiene el pánico

  static PanicHelpStatus fromRow(Map<String, dynamic>? r) {
    if (r == null) return const PanicHelpStatus();
    DateTime? at(String k) => DateTime.tryParse('${r[k]}')?.toLocal();
    final attended = r['attended_at'] != null, arrived = r['help_arrived_at'] != null;
    return PanicHelpStatus(
      received: true,
      attendedName: attended ? r['attended_name'] as String? ?? 'Alguien' : null,
      attendedRole: r['attended_role'] as String?,
      attendedAt: at('attended_at'),
      arrivedName: arrived ? r['help_arrived_name'] as String? ?? 'Alguien' : null,
      closed: r['closed_at'] != null,
      closedAt: at('closed_at'),
      again: !attended && (r['reopen_count'] as num? ?? 0) > 0,
    );
  }

  /// Cerrado manda sobre todo lo demás: al cerrarse siguen anotados quién atendió y quién llegó. Quien atiende va al sitio si
  /// es supervisor o administración; monitoreo atiende a distancia. Si no consta el rol, no se afirma que alguien va.
  PanicCase get how => closed
      ? PanicCase.closed
      : arrivedName != null
          ? PanicCase.arrived
          : attendedName != null
              ? switch (attendedRole) {
                  'supervisor' || 'company_admin' => PanicCase.going,
                  'monitoreo' => PanicCase.remote,
                  _ => PanicCase.someone,
                }
              : again
                  ? PanicCase.again
                  : PanicCase.open;

  /// Quien llegó, o quien lo atiende.
  String get who => arrivedName ?? attendedName ?? '';

  /// Lo que ve quien pidió auxilio. Nunca dice que alguien lo recibió si el servidor no lo sabe. [progress]: el carril propio del
  /// teléfono, que puede saber algo antes que esta lectura. [lostAt]: la hora de la última noticia, si ya pasó demasiado tiempo.
  PanicScreen screen({required bool queued, PanicProgress? progress, DateTime? lostAt}) {
    PanicScreen of(PanicCase c, {String? name, DateTime? at, String suffix = ''}) =>
        PanicScreens.of('${c.state}$suffix', PanicEye.asked, name: name ?? who, at: at == null ? '' : timeOf(at));

    if (closed || progress?.closed == true) {
      // ¿Iba alguien al cerrarse? Solo si quien atiende es quien va al sitio, y la ayuda todavía no había llegado.
      final going = attendedName != null && (attendedRole == 'supervisor' || attendedRole == 'company_admin');
      return of(PanicCase.closed, at: closedAt, suffix: arrivedName == null && going ? '' : '_sin_ida');
    }
    final lane = progress?.attendedName ?? '';
    final now = how == PanicCase.open && lane.isNotEmpty ? PanicCase.someone : how;
    switch (now) {
      case PanicCase.arrived || PanicCase.closed:
        return of(now);
      case PanicCase.going || PanicCase.remote || PanicCase.someone:
        final name = attendedName ?? lane;
        return lostAt == null ? of(now, name: name, at: attendedAt) : of(now, name: name, at: lostAt, suffix: '_sin_noticias');
      case PanicCase.again || PanicCase.open:
        final (title, text) = now == PanicCase.again
            ? (of(now).title, of(now).text)
            : progress != null
                ? (progress.title, progress.detail)
                : queued && !received
                    ? ('PÁNICO EN COLA', 'Todavía no llega: se sigue intentando solo. Llame ahora: las llamadas sí funcionan.')
                    : (
                        'PÁNICO ENVIADO',
                        'Su alarma ya salió. Aquí verá quién la atiende en cuanto alguien responda. Póngase a salvo y llame si puede.'
                      );
        // Si no consta que el servidor lo tenga, no se le dice que alguien pueda estar atendiéndolo.
        final silent = lostAt != null && (received || progress?.received == true);
        return of(now).saying(title, silent ? '$text ${PanicScreens.noNewsYet(timeOf(lostAt))}' : text);
    }
  }
}

/// «110, 122, 123 y 125»
String _phonesText(List<EmergencyNumber> l) {
  final p = [for (final n in l) n.phone];
  return p.length < 2 ? p.join() : '${p.sublist(0, p.length - 1).join(', ')} y ${p.last}';
}

class EmergencyCallsPage extends StatefulWidget {
  const EmergencyCallsPage(
      {super.key, required this.queued, required this.local, this.progress, this.supervisorName, this.supervisorPhone, this.panicId, this.testAsk});
  final bool queued;

  /// Estado real del envío (carril propio del teléfono). Sin él vale [queued], como antes.
  final ValueListenable<PanicProgress>? progress;
  final List<EmergencyNumber> local;
  final String? supervisorName;
  final String? supervisorPhone;
  final String? panicId;
  @visibleForTesting
  final Future<Map<String, dynamic>?> Function()? testAsk;

  @override
  State<EmergencyCallsPage> createState() => _EmergencyCallsPageState();
}

class _EmergencyCallsPageState extends State<EmergencyCallsPage> {
  PanicHelpStatus _st = const PanicHelpStatus();

  /// Quién va. Sin señal se queda lo último que se supo, y a los [WebAlarmState.lostAfter] la pantalla lo dice.
  late final Ritmo<Map<String, dynamic>?> _help = Ritmo.urgent(
    widget.testAsk ??
        () => supabase
            .from('panic_events')
            .select() // toda la fila: la pantalla sigue sirviendo si la base aún no tiene una columna nueva
            .eq('id', widget.panicId!)
            .maybeSingle(),
    every: Every.help,
    got: (r) {
      setState(() => _st = PanicHelpStatus.fromRow(r));
      return true;
    },
    onBeat: () => setState(() {}), // el silencio también cambia lo que se ve
  );
  bool get _asks => widget.panicId != null;

  bool get queued => widget.queued;
  bool _all = false; // tocó "Más números"

  @override
  void initState() {
    super.initState();
    _laneKnew = _known(widget.progress?.value);
    widget.progress?.addListener(_progressChanged);
    if (_asks) unawaited(_help.start());
  }

  /// Lo que el carril propio supo del servidor.
  static (bool, String, bool) _known(PanicProgress? p) => (p?.received ?? false, p?.attendedName ?? '', p?.closed ?? false);
  late (bool, String, bool) _laneKnew;

  void _progressChanged() {
    if (!mounted) return;
    final knows = _known(widget.progress?.value);
    if (_asks && knows != _laneKnew) _help.heard(); // también es una noticia
    setState(() => _laneKnew = knows);
  }

  @override
  void dispose() {
    widget.progress?.removeListener(_progressChanged);
    if (_asks) _help.dispose();
    super.dispose();
  }

  Widget _btn(PanicTone tone, EmergencyNumber n, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: main ? Colors.white : tone.onSoft,
            foregroundColor: main ? tone.onWhite : Colors.white,
            minimumSize: const Size.fromHeight(70),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 18),
          ),
          onPressed: () => callNumber(n.phone),
          icon: Icon(n.icon, size: 32),
          label: Text('${n.label} · ${n.phone}', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final lost = _asks && WebAlarmState.lost(_help.silence);
    final row = _st.screen(queued: queued, progress: widget.progress?.value, lostAt: lost ? _help.heardAt : null);
    final tone = row.tone;
    final ink = tone.letter;
    final closed = row.app == PanicLeave.understood;
    final calls = emergencyButtons(
        local: widget.local, supervisorName: widget.supervisorName, supervisorPhone: widget.supervisorPhone, closed: closed);
    // Cerrado, es el botón blanco y va primero.
    final leave = FilledButton(
      style: closed
          ? FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: tone.onWhite, minimumSize: const Size.fromHeight(70))
          : FilledButton.styleFrom(
              backgroundColor: Colors.transparent, foregroundColor: ink, side: BorderSide(color: ink), minimumSize: const Size.fromHeight(56)),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(row.app.label, style: TextStyle(fontSize: closed ? 22 : 19, fontWeight: closed ? FontWeight.w700 : FontWeight.w400)),
    );
    return Scaffold(
      backgroundColor: tone.fill,
      appBar: AppBar(
        backgroundColor: tone.fill,
        foregroundColor: ink,
        elevation: 0,
        title: const Text('Emergencia', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
              children: [
                Text(
                  row.title,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ink, fontSize: 32, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Text(
                  row.text,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: ink, fontSize: 20, height: 1.3, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 18),
                if (closed) ...[leave, const SizedBox(height: 18)],
                for (final n in calls.main) _btn(tone, n, main: !closed),
                if (!closed) ...[
                  if (_all)
                    for (final n in calls.more) _btn(tone, n)
                  else if (calls.more.isNotEmpty)
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        foregroundColor: ink,
                        side: BorderSide(color: ink),
                        minimumSize: const Size.fromHeight(60),
                        textStyle: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                      ),
                      onPressed: () => setState(() => _all = true),
                      icon: const Icon(Icons.expand_more_rounded, size: 28),
                      label: Text('Más números (${calls.more.length})'),
                    ),
                  const SizedBox(height: 8),
                  Text('${_phonesText(nationalEmergency)} son gratis, aún sin saldo.',
                      textAlign: TextAlign.center, style: TextStyle(color: ink, fontSize: 16)),
                  const SizedBox(height: 14),
                  leave,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
