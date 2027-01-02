// Términos de uso: el administrador de cada empresa los acepta la primera vez que entra (y otra vez si
// cambia la versión). Queda guardado quién, cuándo y qué versión (tabla terms_acceptances).
// Si no hay señal para preguntar, NO se bloquea: la empresa sigue operando (la pregunta se repite al volver la señal).
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/profile.dart';
import '../panic/panic.dart' show PanicButton;
import '../supabase.dart';
import '../theme.dart';
import '../widgets/sign_out.dart';

const kTermsTitle = 'Términos de uso de SaaS-DAG';

/// Textos vigentes (BORRADOR pendiente de revisión del abogado). La versión la manda la base de datos
/// (my_terms_status); aquí solo el texto de cada rol.
const _kCompany = <(String, String)>[
  (
    'Qué es SaaS-DAG',
    'SaaS-DAG es una herramienta para administrar guardas, puestos, visitas y avisos. No es una empresa de seguridad '
        'ni un asesor legal, y no sustituye ninguna obligación de su empresa frente a las autoridades.'
  ),
  (
    'Sus permisos y licencias son su responsabilidad',
    'Su empresa es la única responsable de tener, mantener vigentes y renovar a tiempo sus licencias, permisos y '
        'autorizaciones (por ejemplo, la licencia de operación de la autoridad de seguridad privada de su país), y los '
        'de su personal (credenciales de agente, portación de armas, antecedentes, tarjetas de salud y otros).'
  ),
  (
    'Los avisos son una ayuda',
    'Los avisos de vencimiento y la función «Posponer» son una comodidad. Posponer un aviso no prorroga ningún plazo '
        'legal ni cambia la fecha de vencimiento real del documento.'
  ),
  (
    'Datos de personas',
    'Su empresa decide qué datos de guardas, clientes, condóminos y visitantes registra, y responde por usarlos '
        'conforme a la ley: informar a las personas y pedir su consentimiento cuando corresponda.'
  ),
  (
    'Sus cuentas',
    'Cada administrador cuida su contraseña y las cuentas que crea. Lo que se haga con una cuenta queda registrado '
        'a nombre de esa cuenta.'
  ),
];

const _kField = <(String, String)>[
  (
    'Para qué sirve la app',
    'Esta app es la herramienta de trabajo que su empresa de seguridad le da para su turno: registrar su llegada, '
        'ingresos de visitantes, rondas, reportes y avisos.'
  ),
  (
    'Qué datos se recogen',
    'Durante su turno la app guarda su ubicación (GPS) y un latido cada pocos minutos para saber que sigue en el puesto; '
        'sus registros de bitácora; las fotos que usted tome (reportes, incidentes, documentos de visitantes); y la hora '
        'de cada acción. Fuera de turno no se le sigue.'
  ),
  (
    'Quién lo ve',
    'Lo ven su supervisor, el administrador de su empresa y la central de monitoreo de esa empresa, para dirigir el '
        'trabajo y atender emergencias. SaaS-DAG no vende ni comparte esos datos con terceros.'
  ),
  (
    'Su cuenta',
    'Su usuario es personal. No lo comparta: todo lo que se registre con él queda a su nombre. En una emergencia use '
        'siempre el botón de pánico.'
  ),
];

const _kMonitor = <(String, String)>[
  (
    'Para qué sirve la app',
    'Con su usuario ve el estado de los sitios de su empresa y atiende alertas y pánicos, con su hora y su nombre.'
  ),
  (
    'Qué datos se recogen',
    'Se guarda cuándo inicia y cierra turno, su presencia (latido) mientras está de turno y lo que responde a cada alerta.'
  ),
  (
    'Confidencialidad',
    'Lo que ve en la central (ubicación de guardas, partes, fotos) es confidencial: úselo solo para atender el servicio '
        'y no lo comparta fuera de la empresa.'
  ),
];

const _kClient = <(String, String)>[
  (
    'Para qué sirve la app',
    'Con su cuenta de administración del residencial ve las casas, los permisos de obra, los avisos y el historial de '
        'visitas de su sitio.'
  ),
  (
    'Datos de terceros',
    'El historial muestra nombre, placa, empresa y destino de quienes visitan su sitio; el documento solo aparece con '
        'sus últimos 4 caracteres. Úselo únicamente para la seguridad del residencial y no lo publique ni lo comparta.'
  ),
  (
    'Datos de los condóminos',
    'Los nombres y teléfonos de los condóminos que registra se usan para invitarlos y avisarles. Usted es responsable de '
        'tener su autorización para registrarlos.'
  ),
];

const _kResident = <(String, String)>[
  (
    'Para qué sirve la app',
    'Con su cuenta de condómino usted anuncia visitas, pide permisos de obra y recibe avisos de su residencial.'
  ),
  (
    'Qué datos se recogen',
    'Se guardan su nombre, su teléfono, su casa y las visitas o permisos que usted anuncia, para que la garita pueda '
        'dejar entrar a quien usted autoriza.'
  ),
  (
    'Quién lo ve',
    'Lo ven la administración del residencial y la empresa de seguridad que lo cuida. No se comparte con terceros.'
  ),
];

List<(String, String)> termsFor(AppRole role) => switch (role) {
      AppRole.companyAdmin => _kCompany,
      AppRole.guard || AppRole.supervisor => _kField,
      AppRole.monitoreo => _kMonitor,
      AppRole.client => _kClient,
      AppRole.resident => _kResident,
      AppRole.superAdmin => const [],
    };

class TermsGate extends StatefulWidget {
  const TermsGate({super.key, required this.role, required this.child, this.deferWhile, this.showPanic = false});
  final AppRole role;
  final Widget child;

  /// Si devuelve true, la pantalla de términos no se muestra ahora (guarda en turno): se pide al abrir otra vez sin turno.
  final Future<bool> Function()? deferWhile;

  /// El guarda tiene su botón de pánico dentro de su pantalla: la de términos se pone ENCIMA sin quitarla y repite el botón.
  final bool showPanic;

  @override
  State<TermsGate> createState() => _TermsGateState();
}

class _TermsGateState extends State<TermsGate> {
  bool _checking = true;
  String? _version; // no nulo = hay que aceptar esta versión
  bool _accepted = false;
  bool _busy = false;
  String? _error;

  String get _cacheKey => 'terms_ok:${supabase.auth.currentUser?.id}';

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}
    // Ya aceptó antes en este teléfono: abre al instante; la versión se confirma en segundo plano.
    if (prefs?.getString(_cacheKey) != null && mounted) setState(() => _checking = false);
    try {
      final r = await supabase.rpc('my_terms_status').timeout(const Duration(seconds: 6));
      final version = (r as Map)['version'] as String?;
      var needed = r['needed'] == true;
      if (needed && widget.deferWhile != null) {
        try {
          if (await widget.deferWhile!()) needed = false;
        } catch (_) {}
      }
      if (r['needed'] != true && version != null) {
        try {
          await prefs?.setString(_cacheKey, version);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _version = needed ? version : null;
        _checking = false;
      });
    } catch (_) {
      // Sin señal o error: no se bloquea a la empresa; se vuelve a preguntar la próxima vez que abra la app.
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _accept() async {
    final v = _version;
    if (v == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await supabase.rpc('accept_terms', params: {'p_version': v});
      try {
        (await SharedPreferences.getInstance()).setString(_cacheKey, v);
      } catch (_) {}
      if (mounted) setState(() => _version = null);
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo guardar. Revise la conexión e intente de nuevo.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_checking) {
      return const Scaffold(body: Center(child: CircularProgressIndicator(color: AppColors.navy)));
    }
    if (_version == null) return widget.child;
    // El resto de la app sigue debajo (el pánico del guarda no se apaga); los términos van encima.
    return Stack(children: [Positioned.fill(child: widget.child), Positioned.fill(child: _page())]);
  }

  Widget _page() {
    final sections = termsFor(widget.role);
    return Scaffold(
      appBar: AppBar(
        // Con el botón de pánico y "Salir" al lado, el título se parte en dos renglones en vez de cortarse.
        title: const Text(kTermsTitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, height: 1.15)),
        automaticallyImplyLeading: false,
        actions: [
          if (widget.showPanic) PanicButton(role: widget.role, size: 44),
          TextButton(onPressed: _busy ? null : () => confirmSignOut(context), child: const Text('Salir')),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  const Text('Para usar SaaS-DAG lea y acepte estos términos.',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  for (final s in sections) ...[
                    Text(s.$1, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(s.$2, style: const TextStyle(height: 1.35)),
                    const SizedBox(height: 14),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _accepted,
                    onChanged: _busy ? null : (v) => setState(() => _accepted = v ?? false),
                    title: Text(widget.role == AppRole.companyAdmin ? 'Leí y acepto estos términos en nombre de mi empresa.' : 'Leí y acepto estos términos.'),
                  ),
                  if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger)),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: (_accepted && !_busy) ? _accept : null,
                    child: _busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Text('Aceptar y continuar'),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
