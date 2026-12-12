import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// Números de emergencia nacionales de Guatemala (gratis desde cualquier teléfono, aun sin saldo).
const nationalEmergency = <EmergencyNumber>[
  EmergencyNumber('police', 'Policía (PNC)', '110'),
  EmergencyNumber('fire', 'Bomberos Voluntarios (ambulancia)', '122'),
  EmergencyNumber('fire', 'Bomberos Municipales', '123'),
  EmergencyNumber('medical', 'Cruz Roja', '125'),
];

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
/// (la llamada usa la línea del teléfono; 110, 122, 123 y 125 no necesitan saldo).
Future<void> showEmergencyCalls(
  BuildContext context, {
  required bool queued,
  List<EmergencyNumber> local = const [],
  String? supervisorName,
  String? supervisorPhone,
}) {
  return Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (ctx) => _EmergencyCallsPage(
      queued: queued,
      local: local,
      supervisorName: supervisorName,
      supervisorPhone: supervisorPhone,
    ),
  ));
}

class _EmergencyCallsPage extends StatelessWidget {
  const _EmergencyCallsPage({required this.queued, required this.local, this.supervisorName, this.supervisorPhone});
  final bool queued;
  final List<EmergencyNumber> local;
  final String? supervisorName;
  final String? supervisorPhone;

  static const _red = Color(0xFFB3261E);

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
          label: Text('$label · $phone', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final sp = supervisorPhone;
    return Scaffold(
      backgroundColor: _red,
      appBar: AppBar(
        backgroundColor: _red,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Emergencia', style: TextStyle(fontWeight: FontWeight.w900)),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 24),
              children: [
                Text(
                  queued ? 'PÁNICO EN COLA' : 'PÁNICO ENVIADO',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 6),
                Text(
                  queued
                      ? 'Todavía no llega: se sigue intentando solo. Llame ahora: las llamadas sí funcionan.'
                      : 'Su supervisor y los administradores ya recibieron la alarma. Póngase a salvo y llame si puede.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 19, height: 1.3),
                ),
                const SizedBox(height: 18),
                _btn(Icons.local_police_rounded, 'Policía', '110', main: true),
                if (sp != null && sp.isNotEmpty)
                  _btn(Icons.support_agent_rounded, supervisorName == null ? 'Mi supervisor' : 'Supervisor ${supervisorName!.split(' ').first}', sp,
                      main: true),
                for (final n in local) _btn(n.icon, n.label, n.phone),
                for (final n in nationalEmergency.skip(1)) _btn(n.icon, n.label, n.phone),
                const SizedBox(height: 8),
                const Text('110, 122, 123 y 125 son gratis, aún sin saldo.',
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
