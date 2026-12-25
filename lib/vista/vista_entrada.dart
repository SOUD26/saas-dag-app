import 'package:flutter/material.dart';

import '../theme.dart';
import 'vista_estado.dart';

/// Todo lo que se ve antes del tablero: portada, entrada, espera, rechazo y fin.
class VistaPuerta extends StatelessWidget {
  const VistaPuerta({super.key, required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) => Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _partes()),
          ),
        ),
      );

  static const _titulo = TextStyle(fontSize: 28, fontWeight: FontWeight.w700, height: 1.15);
  static const _texto = TextStyle(fontSize: 16, height: 1.45, color: AppColors.muted);

  Widget get _ejemplo => FilledButton(onPressed: estado.verEjemplo, child: const Text('Ver con datos de ejemplo'));

  List<Widget> _partes() => switch (estado.paso) {
        PasoVista.portada => [
            const Text('Sus sitios en un mapa', style: _titulo),
            const SizedBox(height: 12),
            const Text('Así se vería la nueva pantalla de sitios, guardas y turnos. El ejemplo se abre sin cuenta.', style: _texto),
            const SizedBox(height: 24),
            _ejemplo,
            const SizedBox(height: 12),
            OutlinedButton(onPressed: estado.verStaging, child: const Text('Entrar a la base de pruebas')),
          ],
        PasoVista.entrar => [_Formulario(estado: estado)],
        PasoVista.sinRespuesta => [
            Text(estado.mensaje ?? kSinRespuesta, style: _texto),
            const SizedBox(height: 20),
            FilledButton(onPressed: estado.reintentarEntrada, child: const Text('Reintentar')),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: estado.verEjemplo, child: const Text('Ver con datos de ejemplo')),
          ],
        PasoVista.rechazo => [
            Text(estado.mensaje ?? '', style: _texto),
            const SizedBox(height: 20),
            _ejemplo,
            const SizedBox(height: 12),
            OutlinedButton(onPressed: estado.salir, child: const Text('Entrar con otra cuenta')),
          ],
        PasoVista.termino => [
            const Text('La vista de prueba terminó. Use la app de siempre.', style: _titulo),
          ],
        PasoVista.cargando || PasoVista.tablero => [const Center(child: CircularProgressIndicator())],
      };
}

class _Formulario extends StatefulWidget {
  const _Formulario({required this.estado});
  final VistaEstado estado;
  @override
  State<_Formulario> createState() => _FormularioState();
}

class _FormularioState extends State<_Formulario> {
  final _correo = TextEditingController();
  final _clave = TextEditingController();
  bool _ver = false;
  String? _falta;

  @override
  void dispose() {
    _correo.dispose();
    _clave.dispose();
    super.dispose();
  }

  void _entrar() {
    final falta = _correo.text.trim().isEmpty || _clave.text.isEmpty;
    setState(() => _falta = falta ? 'Escriba su correo y su contraseña.' : null);
    if (!falta) widget.estado.entrar(_correo.text, _clave.text);
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.estado;
    final aviso = _falta ?? e.mensaje;
    return AutofillGroup(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Entrar a la base de pruebas', style: VistaPuerta._titulo),
        const SizedBox(height: 20),
        TextField(
          controller: _correo,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.username],
          textInputAction: TextInputAction.next,
          decoration: const InputDecoration(labelText: 'Correo'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _clave,
          obscureText: !_ver,
          autofillHints: const [AutofillHints.password],
          onSubmitted: (_) => _entrar(),
          decoration: InputDecoration(
            labelText: 'Contraseña',
            suffixIcon: IconButton(
              tooltip: _ver ? 'Ocultar la contraseña' : 'Ver la contraseña',
              onPressed: () => setState(() => _ver = !_ver),
              icon: Icon(_ver ? Icons.visibility_off_rounded : Icons.visibility_rounded),
            ),
          ),
        ),
        if (aviso != null) ...[
          const SizedBox(height: 12),
          Text(aviso, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 20),
        FilledButton(onPressed: e.ocupado ? null : _entrar, child: Text(e.ocupado ? 'Entrando…' : 'Entrar')),
        const SizedBox(height: 12),
        OutlinedButton(onPressed: e.verEjemplo, child: const Text('Ver con datos de ejemplo')),
      ]),
    );
  }
}
