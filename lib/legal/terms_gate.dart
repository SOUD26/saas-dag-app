// Términos de uso: el administrador de cada empresa los acepta la primera vez que entra (y otra vez si
// cambia la versión). Queda guardado quién, cuándo y qué versión (tabla terms_acceptances).
// Si no hay señal para preguntar, NO se bloquea: la empresa sigue operando (la pregunta se repite al volver la señal).
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../supabase.dart';
import '../theme.dart';

const kTermsTitle = 'Términos de uso de SaaS-DAG';

/// Texto vigente. La versión la manda la base de datos (my_terms_status); aquí solo el texto.
const kTermsSections = <(String, String)>[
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

class TermsGate extends StatefulWidget {
  const TermsGate({super.key, required this.child});
  final Widget child;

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
      final needed = r['needed'] == true;
      if (!needed && version != null) {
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
    return Scaffold(
      appBar: AppBar(
        title: const Text(kTermsTitle),
        automaticallyImplyLeading: false,
        actions: [
          TextButton(onPressed: _busy ? null : () => supabase.auth.signOut(), child: const Text('Salir')),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(children: [
              Expanded(
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  const Text('Para usar SaaS-DAG con su empresa, lea y acepte estos términos.',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 12),
                  for (final s in kTermsSections) ...[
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
                    title: const Text('Leí y acepto estos términos en nombre de mi empresa.'),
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
