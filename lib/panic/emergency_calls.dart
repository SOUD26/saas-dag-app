import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../supabase.dart';
import '../util/ritmo.dart';
import 'panic_lane.dart';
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

  /// La policía (primer número de tipo policía, o el primero de la lista): el botón grande del pánico.
  static EmergencyNumber get police =>
      current.firstWhere((n) => n.kind == 'police', orElse: () => current.first);
}

List<EmergencyNumber> get nationalEmergency => EmergencyRules.current;

class EmergencyNumber {
  const EmergencyNumber(this.kind, this.label, this.phone);
  final String kind; // police | fire | medical | client | other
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

/// Quién atiende el pánico del guarda, tal como lo sabe el servidor (se consulta cada pocos segundos).
class PanicHelpStatus {
  const PanicHelpStatus({this.attendedName, this.attendedRole, this.eta, this.arrivedName, this.closed = false, this.received = false});
  final String? attendedName;

  /// Rol de quien atiende (`panic_events.attended_role`, lo pone la base). null = no se sabe.
  final String? attendedRole;
  final DateTime? eta;
  final String? arrivedName;
  final bool closed;
  final bool received; // el servidor ya tiene el pánico

  static PanicHelpStatus fromRow(Map<String, dynamic>? r) => r == null
      ? const PanicHelpStatus()
      : PanicHelpStatus(
          received: true,
          attendedName: r['attended_at'] == null ? null : (r['attended_name'] as String? ?? 'Alguien'),
          attendedRole: r['attended_role'] as String?,
          eta: DateTime.tryParse('${r['help_eta']}')?.toLocal(),
          arrivedName: r['help_arrived_at'] == null ? null : (r['help_arrived_name'] as String? ?? 'Alguien'),
          closed: r['closed_at'] != null,
        );

  /// Quien atiende va al sitio: supervisor y administración tocan "VOY EN CAMINO"; monitoreo toca "ATENDIENDO" y
  /// atiende a distancia. Si no consta el rol, no se afirma que alguien va.
  bool get onTheWay => attendedRole == 'supervisor' || attendedRole == 'company_admin';

  /// El mismo estado, dicho para quien responde (franja de pánico abierto de administración, supervisor y monitoreo).
  String get forStaff {
    if (arrivedName != null) return 'AYUDA EN EL SITIO ($arrivedName)';
    if (attendedName != null) {
      return onTheWay
          ? 'ATENDIDO ($attendedName va en camino)'
          : 'ATENDIDO ${attendedRole == 'monitoreo' ? 'A DISTANCIA ' : ''}($attendedName)';
    }
    return 'SIN ATENDER';
  }

  /// (título, detalle) que ve el guarda. Nunca dice que alguien lo recibió si el servidor no lo sabe.
  /// Con [progress] (carril propio del teléfono) el envío se cuenta con lo que de verdad pasó.
  (String, String) text({required bool queued, PanicProgress? progress}) {
    // Cerrado manda sobre todo lo demás: al cerrarse el caso siguen anotados quién atendió y quién llegó, pero ya nadie
    // va hacia el guarda.
    if (closed || progress?.closed == true) {
      return ('PÁNICO CERRADO', 'El caso ya fue cerrado. Si todavía necesita ayuda, llame o presione el SOS otra vez.');
    }
    if (arrivedName != null) return ('LA AYUDA LLEGÓ', '$arrivedName ya llegó.');
    if (attendedName != null && !onTheWay) {
      return ('YA LO ATIENDEN', '$attendedName está atendiendo su pánico. Póngase a salvo y llame si puede.');
    }
    if (attendedName != null) {
      return ('AYUDA EN CAMINO', '$attendedName va hacia usted${eta == null ? '' : ' · llega a las ${timeOf(eta!)}'}. Mantenga la calma.');
    }
    if (progress != null) return (progress.title, progress.detail);
    if (queued && !received) {
      return ('PÁNICO EN COLA', 'Todavía no llega: se sigue intentando solo. Llame ahora: las llamadas sí funcionan.');
    }
    return ('PÁNICO ENVIADO',
        'Su alarma ya salió. Aquí verá quién la atiende en cuanto alguien responda. Póngase a salvo y llame si puede.');
  }
}

/// «110, 122, 123 y 125»
String _phonesText(List<EmergencyNumber> l) {
  final p = [for (final n in l) n.phone];
  return p.length < 2 ? p.join() : '${p.sublist(0, p.length - 1).join(', ')} y ${p.last}';
}

class EmergencyCallsPage extends StatefulWidget {
  const EmergencyCallsPage(
      {super.key, required this.queued, required this.local, this.progress, this.supervisorName, this.supervisorPhone, this.panicId, this.testStatus});
  final bool queued;

  /// Estado real del envío (carril propio del teléfono). Sin él vale [queued], como antes.
  final ValueListenable<PanicProgress>? progress;
  final List<EmergencyNumber> local;
  final String? supervisorName;
  final String? supervisorPhone;
  final String? panicId;
  @visibleForTesting
  final PanicHelpStatus? testStatus;

  @override
  State<EmergencyCallsPage> createState() => _EmergencyCallsPageState();
}

class _EmergencyCallsPageState extends State<EmergencyCallsPage> {
  static const _red = Color(0xFFB3261E);
  late PanicHelpStatus _st = widget.testStatus ?? const PanicHelpStatus();

  /// Quién va. Sin señal se queda lo último que se supo.
  late final Ritmo<Map<String, dynamic>?> _help = Ritmo.urgent(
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
  );
  bool get _asks => widget.panicId != null && widget.testStatus == null;

  bool get queued => widget.queued;
  List<EmergencyNumber> get local => widget.local;
  String? get supervisorName => widget.supervisorName;
  String? get supervisorPhone => widget.supervisorPhone;

  @override
  void initState() {
    super.initState();
    widget.progress?.addListener(_progressChanged);
    if (_asks) unawaited(_help.start());
  }

  void _progressChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.progress?.removeListener(_progressChanged);
    if (_asks) _help.dispose();
    super.dispose();
  }

  Widget _btn(IconData icon, String label, String phone, {bool main = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(
            backgroundColor: main ? Colors.white : const Color(0xFF7A1710),
            foregroundColor: main ? _red : Colors.white,
            minimumSize: const Size.fromHeight(70),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 18),
          ),
          onPressed: () => callNumber(phone),
          icon: Icon(icon, size: 32),
          label: Text('$label · $phone', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sp = supervisorPhone;
    final (head, detail) = _st.text(queued: queued, progress: widget.progress?.value);
    final closed = _st.closed || widget.progress?.value.closed == true;
    final helped = !closed && (_st.attendedName != null || _st.arrivedName != null);
    return Scaffold(
      backgroundColor: _red,
      appBar: AppBar(
        backgroundColor: _red,
        foregroundColor: Colors.white,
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
                  head,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: helped ? const EdgeInsets.all(12) : EdgeInsets.zero,
                  decoration: helped
                      ? BoxDecoration(color: const Color(0xFF1B5E20), borderRadius: BorderRadius.circular(14))
                      : null,
                  child: Text(
                    detail,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: helped ? 21 : 19, height: 1.3, fontWeight: helped ? FontWeight.w800 : FontWeight.w400),
                  ),
                ),
                const SizedBox(height: 18),
                _btn(Icons.local_police_rounded, 'Policía', EmergencyRules.police.phone, main: true),
                if (sp != null && sp.isNotEmpty)
                  _btn(Icons.support_agent_rounded, supervisorName == null ? 'Mi supervisor' : 'Supervisor ${supervisorName!.split(' ').first}', sp,
                      main: true),
                for (final n in local) _btn(n.icon, n.label, n.phone),
                for (final n in nationalEmergency.where((n) => n != EmergencyRules.police)) _btn(n.icon, n.label, n.phone),
                const SizedBox(height: 8),
                Text('${_phonesText(nationalEmergency)} son gratis, aún sin saldo.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white70, fontSize: 16)),
                const SizedBox(height: 14),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      backgroundColor: Colors.transparent, // el tema pinta blanco: sin esto el texto no se ve
                      side: const BorderSide(color: Colors.white),
                      minimumSize: const Size.fromHeight(56)),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cerrar', style: TextStyle(fontSize: 19)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
