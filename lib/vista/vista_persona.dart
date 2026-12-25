import 'package:flutter/material.dart';

import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'muestra.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_piezas.dart';

/// Lo que la ficha de un guarda de verdad todavía no trae.
const kLoQueNoTrae = 'Esta vista todavía no trae su foto, su batería, sus faltas, sus documentos ni los incidentes que reportó.';

/// "Sin reportes" solo se dice con el dato confirmado.
String? reporteDe(VistaEstado e, GuardaVista g) =>
    e.ficha.reportes[g.id]?.texto ?? (e.cargaFicha.good ? ReporteVista.sinReporte : null);

/// El encabezado de una ficha: imagen, nombre y dos líneas.
class _Encabezado extends StatelessWidget {
  const _Encabezado(this.imagen, this.nombre, {this.donde, required this.detalle});
  final Widget imagen;
  final String nombre;
  final String? donde;
  final String? detalle;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: Row(children: [
          imagen,
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(
                header: true,
                child: Text(nombre,
                    style: const TextStyle(color: kTinta, fontSize: 28, height: 1.05, fontWeight: FontWeight.w700, letterSpacing: -.84)),
              ),
              const SizedBox(height: 2),
              if (donde != null) Text(donde!, style: const TextStyle(color: kTinta, fontSize: 16, height: 1.3)),
              if (detalle != null) Text(detalle!, style: kApagadoEstilo.copyWith(height: 1.3)),
            ]),
          ),
        ]),
      );
}

class FichaGuarda extends StatelessWidget {
  const FichaGuarda({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, g = e.guarda, s = e.sitio;
    if (s == null) return const SizedBox.shrink();
    final p = g == null ? null : e.persona(g.id);
    return ListView(
      key: ValueKey('guarda-${e.guardaElegido}'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver(e.corto(s), () => e.elegirGuarda(null))),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        if (g == null)
          const Padding(padding: EdgeInsets.only(top: 16), child: NoneText('Ya no está de turno en este sitio.'))
        else ...[
          _Encabezado(
            Retrato(color: e.colorDe(g.id), persona: p, grande: true),
            g.nombre,
            donde: '${g.puesto}, ${s.nombre}',
            detalle: p?.desde ?? (g.desde == null ? null : 'De turno desde ${fmtWhen(g.desde!)}'),
          ),
          if (p != null) ..._delEjemplo(g, p) else ..._deVerdad(e, g),
        ],
      ],
    );
  }

  static List<Widget> _delEjemplo(GuardaVista g, MuestraPersona p) => [
        if (p.aviso case final a?)
          Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(color: const Color(0xFFF58A1F), borderRadius: BorderRadius.circular(14)),
            child: DefaultTextStyle.merge(
              style: const TextStyle(color: Color(0xFF1D1206), fontSize: 15, height: 1.3),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(a.titulo, style: const TextStyle(fontSize: 21, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -.42)),
                const SizedBox(height: 5),
                Text(a.detalle),
                const SizedBox(height: 5),
                Text(a.falta, style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
          ),
        if (p.nota != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(p.nota!, style: kNota)),
        Dato('Dónde está', p.donde),
        Dato('Horario de hoy', horario(g, fmtWhen)!),
        Dato('Lo releva', '${g.relevo}, ${fmtWhen(g.relevoEmpieza!)}'),
        Dato('Última señal', p.senal),
        Dato('Batería', '${p.bateria} %'),
        Dato('Cámara que lo ve', p.camara, etiqueta: 'nuevo'),
        Dato('Faltas este mes', p.faltas == 0 ? 'Ninguna' : '${p.faltas}', etiqueta: 'ya se guarda'),
        Dato('Documentos', p.documentos, etiqueta: 'ya se guarda'),
        Parte('Recorrido de su puesto', [
          Text(p.recorrido ?? 'Este puesto no tiene recorrido.', style: kApagadoEstilo),
          if (p.recorrido != null) const SizedBox(height: 8),
          for (final (i, (nombre, detalle)) in p.puntos.indexed)
            Renglon(
              alto: 52,
              antes: Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0xFF59636E), width: 2.5)),
                child: Text('${i + 1}', style: const TextStyle(color: kTinta, fontSize: 14, height: 1, fontWeight: FontWeight.w700)),
              ),
              nombre: nombre,
              detalle: detalle,
            ),
        ]),
        Parte('Incidentes que reportó hoy', [
          for (final i in p.incidentes)
            RenglonHora(i.hora, i.texto, i.cliente ? 'Lo ve el cliente' : 'Solo la empresa', apagado: true, fuerte: false),
          if (p.incidentes.isEmpty) const NoneText('Ninguno.', style: kApagadoEstilo),
        ]),
      ];

  static List<Widget> _deVerdad(VistaEstado e, GuardaVista g) {
    final leidas = e.ficha.leidasDe(g.id), reporte = reporteDe(e, g), turno = horario(g, fmtWhen);
    return [
      if (g.cubriendo) Dato('Cubre', g.cubreA ?? 'El puesto'),
      if (turno != null) Dato('Horario', turno),
      if (g.relevo != null) Dato('Lo releva', '${g.relevo}${g.relevoEmpieza == null ? '' : ', ${fmtWhen(g.relevoEmpieza!)}'}'),
      if (reporte != null) Linea(alto: 0, child: Text(reporte, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.45))),
      if (e.falloFicha.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: StaleStrip.card(since: e.cargaFicha.at, what: e.falloFicha.join(', '), onRetry: e.reintentarFicha),
        ),
      Parte('Su ronda, últimas 24 horas', [
        if (e.quien?.esMonitoreo ?? false)
          const Text('A monitoreo la base no le da los puntos de ronda.', style: kChico)
        else if (leidas.isEmpty)
          LoadScope(good: e.cargaFicha.good, child: const NoneText('No ha leído ningún punto.'))
        else
          for (final l in leidas) RenglonHora(l.leido == null ? 'QR' : fmtWhen(l.leido!), l.nombre, null, apagado: true, fuerte: false),
      ]),
      const Parte('Lo que falta', [Text(kLoQueNoTrae, style: kChico)]),
    ];
  }
}

/// Una entrada o una cámara. Solo el ejemplo tiene.
class FichaDeMarca extends StatelessWidget {
  const FichaDeMarca({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio, m = e.muestraSitio?.marcas.elementAtOrNull(e.marca ?? -1);
    if (s == null || m == null) return const SizedBox.shrink();
    final camara = m.tipo == TipoMarca.camara;
    return ListView(
      key: ValueKey('marca-${s.id}-${e.marca}'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver(e.corto(s), () => e.elegirMarca(null))),
        _Encabezado(FichaMarca(m.tipo, grande: true), m.nombre, detalle: m.tipo.nombre),
        Dato(camara ? 'Alcanza a ver' : 'Cámara que la ve', m.ve, etiqueta: 'nuevo'),
        if (camara) ...[
          const Dato('Video', 'No conectado'),
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('La app sabe dónde está la cámara y hacia dónde mira. Ver el video en vivo es otro trabajo y depende de la marca.', style: kNota),
          ),
        ],
      ],
    );
  }
}
