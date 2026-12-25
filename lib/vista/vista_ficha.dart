import 'package:flutter/material.dart';

import '../models/profile.dart';
import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_fotos.dart';
import 'vista_piezas.dart';

// Lo que comparten la ficha de un sitio y la de un guarda de verdad: qué no se actualizó, la foto y los incidentes.

/// Qué parte de la ficha no se pudo actualizar, con Reintentar.
class FranjaFicha extends StatelessWidget {
  const FranjaFicha(this.estado, {super.key});
  final VistaEstado estado;
  @override
  Widget build(BuildContext context) => switch (estado.faltaFicha) {
        null => const SizedBox.shrink(),
        final falta => Padding(
            padding: const EdgeInsets.only(top: 12),
            child: StaleStrip.card(since: estado.cargaFicha.at, what: falta, onRetry: estado.reintentarFicha),
          ),
      };
}

/// El retrato de una persona de turno.
class RetratoDe extends StatelessWidget {
  const RetratoDe(this.estado, this.guarda, {super.key, this.grande = false});
  final VistaEstado estado;
  final GuardaVista guarda;
  final bool grande;
  @override
  Widget build(BuildContext context) => Retrato(
      color: estado.colorDe(guarda.id),
      muestra: estado.sitio?.muestraDe(guarda),
      foto: estado.fotos.de(guarda.id)?.imagen,
      nombre: guarda.nombre,
      grande: grande);
}

/// Por qué no se ve su foto y qué hacer. Nulo si se ve, si viene en camino o si no hubo respuesta (eso lo dice [FranjaFicha]).
String? avisoDeFoto(VistaEstado e, GuardaVista g) {
  final rol = e.quien?.rol;
  // Solo la administración puede subir una foto; los demás se la piden.
  final admin = rol == AppRole.companyAdmin || rol == AppRole.superAdmin;
  // Sin respuesta de la base no se afirma nada, y por quien acaba de entrar de turno todavía no se ha preguntado.
  if (!e.confirmada(ParteFicha.fotos) || !e.ficha.fotos.containsKey(g.id)) return null;
  final p = e.ficha.fotos[g.id];
  if (p == null) {
    return switch (rol) {
      AppRole.monitoreo =>
        'No puede ver su foto: a monitoreo se le muestra solo la de los guardas activos, y con el módulo Monitoreo encendido. Pídala a la administración.',
      AppRole.supervisor => 'No puede ver su foto: no es un guarda asignado a sus sitios. Pídala a la administración.',
      _ => 'No puede ver su foto: la base no le da la ficha de esta persona. Búsquela en Personal, en la app de siempre. Si no aparece ahí, no es de esta empresa: revise quién la puso de turno.',
    };
  }
  final otraVez = admin ? 'Súbala otra vez en su ficha, en la app de siempre.' : 'Pídale a la administración que la suba otra vez.';
  if (p.ruta == null) {
    return admin ? 'No tiene foto. Se sube en su ficha, en la app de siempre.' : 'No tiene foto. Pídale a la administración que la suba.';
  }
  return switch (e.fotos.de(g.id)?.estado) {
    EstadoFoto.noEsta => 'Su foto ya no está guardada. $otraVez',
    EstadoFoto.danada => 'Su foto no se puede abrir. $otraVez',
    _ => null,
  };
}

/// Los incidentes de un sitio en 24 horas, o los que reportó una persona ahí en 30 días. Los más nuevos primero.
class Incidentes extends StatefulWidget {
  const Incidentes(this.estado, {super.key, this.guarda});
  final VistaEstado estado;
  final String? guarda;
  @override
  State<Incidentes> createState() => _IncidentesState();
}

class _IncidentesState extends State<Incidentes> {
  static const _primeros = 5;
  bool _todos = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.estado, ficha = e.ficha, persona = widget.guarda;
    final desde = e.ahora().subtract(const Duration(hours: 24));
    final lista = [
      for (final i in ficha.incidentes)
        if (persona != null ? i.autorId == persona : i.hora.isAfter(desde)) i,
    ];
    // La base mandó hasta su tope, y lo que no mandó podría ser de esta lista.
    final cortada = ficha.conTope && (persona != null || ficha.incidentes.last.hora.isAfter(desde));
    final otros = lista.length - _primeros;
    return Parte(persona != null ? 'Incidentes que reportó en este sitio, últimos 30 días' : 'Incidentes, últimas 24 horas', [
      for (final i in _todos ? lista : lista.take(_primeros))
        RenglonHora(fmtWhen(i.hora), i.texto, _detalle(i), key: ValueKey(i.id), apagado: true, fuerte: false, renglones: 4),
      if (lista.isEmpty)
        LoadScope(
          good: e.confirmada(ParteFicha.incidentes),
          child: NoneText(
              cortada ? 'Ninguno entre los más recientes del sitio.' : 'Ninguno en ${persona != null ? '30 días' : '24 horas'}.',
              style: kApagadoEstilo),
        ),
      if (otros > 0 && !_todos)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(foregroundColor: kTinta, minimumSize: const Size(44, 44), padding: const EdgeInsets.symmetric(horizontal: 4)),
            onPressed: () => setState(() => _todos = true),
            child: Text(cortada ? 'Ver los demás' : otros == 1 ? 'Ver el otro' : 'Ver los otros $otros'),
          ),
        ),
      if (cortada && lista.isNotEmpty && (_todos || otros <= 0))
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Puede haber más antiguos que no salen aquí.', style: kChico)),
    ]);
  }

  /// En la ficha de una persona no hace falta decir quién: son los suyos.
  String? _detalle(IncidenteVista i) {
    final partes = [
      if (widget.guarda == null) ...[_autor(i)].nonNulls,
      if (i.loVeCliente) 'Lo ve el cliente',
    ];
    return partes.isEmpty ? null : partes.join('. ');
  }

  String? _autor(IncidenteVista i) {
    final e = widget.estado, nombre = e.autorDe(i);
    if (nombre != null) return nombre;
    // Si los nombres no cargaron, la franja ya lo dice: no se afirma nada de esta persona.
    return e.confirmada(ParteFicha.nombres) ? 'Quien lo reportó no está de turno aquí ahora' : null;
  }
}
