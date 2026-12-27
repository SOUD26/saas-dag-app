import 'package:flutter/material.dart';

import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_ficha.dart';
import 'vista_lugar.dart';
import 'vista_mapa.dart' show textoRecorrido;
import 'vista_modelo.dart';
import 'vista_piezas.dart';
import 'vista_panel.dart' show BotonRecorridos;
import 'vista_ronda.dart';

/// Lo que la ficha de un guarda todavía no trae.
const kLoQueNoTrae = 'Esta vista todavía no trae sus faltas, sus documentos ni las fotos de sus incidentes.';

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
    final m = g == null ? null : s.muestraDe(g);
    return ListView(
      key: ValueKey('guarda-${e.guardaElegido}'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver(s.nombre, () => e.elegirGuarda(null))),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        if (g == null)
          const Padding(padding: EdgeInsets.only(top: 16), child: NoneText('Ya no está de turno en este sitio.'))
        else ...[
          _Encabezado(
            RetratoDe(e, g, grande: true),
            g.nombre,
            donde: '${g.puesto}, ${s.nombre}',
            detalle: g.desde == null
                ? null
                : '${m?.aviso != null || e.estaFuera(g) ? 'En turno' : 'En su puesto'} desde ${fmtWhen(g.desde!)}',
          ),
          ..._datos(e, s, g, m),
        ],
      ],
    );
  }

  /// Dónde dice su teléfono que está. La base solo sabe si es dentro o fuera del sitio.
  static String _donde(ReporteVista? r) => switch (r) {
        null => ReporteVista.sinReporte,
        ReporteVista(fuera: true, :final metros) => 'Fuera del sitio${metros == null ? '' : ', a $metros m del centro'}',
        ReporteVista(dentro: true) => 'Dentro del sitio',
        _ => 'Sin ubicación',
      };

  static List<Widget> _datos(VistaEstado e, SitioVista s, GuardaVista g, PuestoDeMuestra? m) {
    final r = e.ficha.reportes[g.id], sabido = r != null || e.confirmada(ParteFicha.reportes), turno = horario(g), modelo = s.modelo, a = m?.aviso;
    return [
      if (a != null) _CajaAviso(a, e.ahora()),
      // Con un aviso de muestra, lo que se lee y lo que se ve son de la muestra.
      if (a == null) SuUbicacion(e, s, g),
      // El dibujo de muestra está en lugar de su foto: no se le pide a nadie que la suba.
      if (avisoDeFoto(e, g) case final texto? when m == null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(texto, style: kChico)),
      if (g.cubriendo) Dato('Cubre', g.cubreA ?? 'El puesto'),
      if (a != null) Dato('Dónde está', '${a.donde} (de muestra)') else if (sabido) Dato('Dónde está', _donde(r)),
      if (turno != null) Dato('Horario de hoy', turno),
      if (g.relevo != null) Dato('Lo releva', '${g.relevo}${g.relevoEmpieza == null ? '' : ', ${cuando(g.relevoEmpieza!)}'}'),
      if (r?.hora case final h?) Dato('Última señal', haceCuanto(h, e.ahora())),
      if (r?.bateria case final b?) Dato('Batería', '$b %${r!.cargando ? ', cargando' : ''}'),
      if (e.vigilancia case final v?)
        Dato(
            'Cámara que lo ve',
            !v.conCamaras
                ? (e.ficha.marcas!.sinCamaras ? 'Ninguna' : 'Sin marcar')
                : a != null || e.estaFuera(g)
                    ? 'No se sabe: no está en su puesto'
                    : v.dePuesto(g.puesto),
            etiqueta: 'nuevo'),
      if (m != null) ...[
        Dato('Faltas este mes', m.faltas == 0 ? 'Ninguna' : '${m.faltas}', etiqueta: 'ya se guarda'),
        Dato('Documentos', m.documentos, etiqueta: 'ya se guarda'),
      ],
      FranjaFicha(e),
      if (modelo != null) _recorrido(e, s, g) else _ronda(e, g),
      Incidentes(e, guarda: g.id, key: ValueKey('incidentes-${g.id}')),
      if (m != null) SonDeMuestra(['faltas', 'documentos', if (a != null) 'aviso']) else const Parte('Lo que falta', [Text(kLoQueNoTrae, style: kChico)]),
      BotonRonda(e, g),
    ];
  }

  /// Los puntos de ronda de su puesto, en su orden, y cuánto se camina.
  static Widget _recorrido(VistaEstado e, SitioVista s, GuardaVista g) {
    final puntos = e.ficha.puntosDe(g);
    return Parte('Recorrido de su puesto', [
      if (e.ficha.rondas == null) const LoadScope(good: false, child: NoneText('Este puesto no tiene recorrido.', style: kApagadoEstilo)),
      AvisosDeRonda(e, g),
      if (puntos.isNotEmpty) ...[
        Text(textoRecorrido(s, puntos), style: kChico),
        const SizedBox(height: 8),
      ],
      for (final (i, p) in puntos.indexed)
        Renglon(
          alto: 52,
          antes: Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0xFF59636E), width: 2.5)),
            child: Text('${i + 1}', style: const TextStyle(color: kTinta, fontSize: 16, height: 1)),
          ),
          nombre: p.nombre,
          detalle: p.conLugar ? '${p.lat!.toStringAsFixed(5)}, ${p.lng!.toStringAsFixed(5)}' : 'Sin ubicación guardada',
        ),
      _editar(e, g),
    ]);
  }

  static Widget _editar(VistaEstado e, GuardaVista g) =>
      BotonRecorridos(e, e.ficha.puntosDe(g).isEmpty ? 'Crear su recorrido' : 'Cambiar el recorrido', puesto: g.puestoId);

  static Widget _ronda(VistaEstado e, GuardaVista g) {
    final leidas = e.ficha.leidasDe(g.id), avisos = avisosDeRonda(e, g);
    return Parte('Su ronda, últimas 24 horas', [
      AvisosDeRonda(e, g),
      if (leidas.isEmpty && avisos.isEmpty)
        LoadScope(good: e.confirmada(ParteFicha.ronda), child: const NoneText('No ha leído ningún punto.'))
      else
        for (final l in leidas) RenglonHora(l.leido == null ? 'QR' : fmtWhen(l.leido!), l.nombre, null, apagado: true, fuerte: false),
      _editar(e, g),
    ]);
  }
}

/// Un aviso inventado, con lo que falta hacer.
class _CajaAviso extends StatelessWidget {
  const _CajaAviso(this.a, this.ahora);
  final AvisoDeMuestra a;
  final DateTime ahora;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: const Color(0xFFF58A1F), borderRadius: BorderRadius.circular(14)),
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Color(0xFF1D1206), fontSize: 15, height: 1.3),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${a.titulo} (de muestra)', style: const TextStyle(fontSize: 21, height: 1.1, fontWeight: FontWeight.w700, letterSpacing: -.42)),
            const SizedBox(height: 5),
            Text('Desde las ${timeOf(ahora.subtract(Duration(minutes: a.minutos)))}. ${a.detalle}'),
            const SizedBox(height: 5),
            Text(a.falta, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

/// Una entrada o una cámara del sitio.
class FichaDeMarca extends StatelessWidget {
  const FichaDeMarca({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio, m = e.marca, v = e.vigilancia;
    if (s == null) return const SizedBox.shrink();
    return ListView(
      key: ValueKey('marca-${s.id}-${e.marcaElegida}'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver(s.nombre, () => e.elegirMarca(null))),
        if (m == null || v == null)
          const Padding(padding: EdgeInsets.only(top: 10), child: Text('Ya no está puesta en este sitio.', style: kApagadoEstilo))
        else ...[
          _Encabezado(FichaMarca(m.tipo, grande: true), m.nombre, detalle: m.tipo.nombre),
          if (v.noSale(m) case final t?) Text(t, style: kFuerte),
          if (m.esCamara) ...[
            if (v.sale(m)) Dato('Alcanza a ver', v.alcanza(m), etiqueta: 'nuevo'),
            Dato('Mira', m.haciaDonde, etiqueta: 'nuevo'),
            const Dato('Video', 'No conectado'),
            for (final t in [if (v.sale(m)) v.salvo(m), v.aviso, 'La app sabe dónde está la cámara y hacia dónde mira. No muestra su video.'].nonNulls)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: kNota)),
          ] else if (v.conCamaras) ...[
            if (v.sale(m)) Dato('Cámara que la ve', v.deEntrada(m), etiqueta: 'nuevo'),
          ] else
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(textoSinCamaras(e), style: kApagadoEstilo)),
        ],
      ],
    );
  }
}

/// Un sitio sin ninguna cámara puesta: que no tiene y que nadie las ha marcado no son lo mismo.
String textoSinCamaras(VistaEstado e) => e.ficha.marcas!.sinCamaras
    ? 'Este sitio no tiene cámaras.'
    : 'Las cámaras de este sitio no están marcadas.${e.ficha.marcas!.puede ? ' Márquelas en Entradas y cámaras.' : ''}';
