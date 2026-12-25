import 'package:flutter/material.dart';

import '../models/profile.dart';
import '../screens/supervisor/site_board.dart' show PunctualityLine, SiteLevel;
import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_mapa.dart' show enMaqueta, sinLugar, textoPuntos;
import 'vista_piezas.dart';

/// Lo que la escena no puede dibujar de un sitio verdadero.
const kLoQueNoGuarda =
    'La base todavía no guarda las entradas ni las cámaras del sitio, ni en qué punto está cada guarda: se dibujan en fila, junto a la maqueta. '
    'Esta vista tampoco lee los ingresos ni los incidentes.';

String cuantosSitios(int n) => '$n sitio${n == 1 ? '' : 's'}';
String _guardas(int n) => '$n guarda${n == 1 ? '' : 's'}';

/// Lista de sitios: los que urgen primero. Con su título y, al final, a qué hora cambia cada uno.
class ListaSitios extends StatelessWidget {
  const ListaSitios({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, cambios = _cambios(e);
    return LoadGate(
      load: e.carga,
      onRetry: e.cargar,
      builder: (context) => ListView(
        key: const PageStorageKey('sitios'),
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(orilla, 28, orilla, 16),
        children: [
          if (e.empresas.length > 1) _Empresas(estado: e),
          Titular(cuantosSitios(e.sitios.length)),
          const SizedBox(height: 4),
          if (e.sitios.isEmpty)
            NoneText(e.quien?.rol == AppRole.supervisor
                ? 'No tiene sitios asignados en la base de pruebas.'
                : 'Todavía no hay sitios en esta empresa.')
          else
            const Text('Toque uno para ver su ficha.', style: kApagadoEstilo),
          if (e.quien?.rol == AppRole.supervisor)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('Ve los sitios que supervisa. Si está cubriendo monitoreo, los demás no salen aquí.', style: kChico),
            ),
          if (e.notaMapa.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(e.notaMapa, style: kChico)),
          const SizedBox(height: 14),
          for (final (i, s) in e.sitios.indexed)
            _Fila(key: ValueKey('sitio-${s.id}'), estado: e, sitio: s, primera: i == 0, alTocar: () => e.elegir(s.id)),
          if (cambios.isNotEmpty)
            Parte(e.esEjemplo ? 'Cambios de turno de hoy' : 'Próximos cambios de turno', [
              for (final c in cambios) RenglonHora(fmtWhen(c.hora), _guardas(c.total), c.sitios),
            ]),
        ],
      ),
    );
  }

  /// A qué hora entra el relevo, y en qué sitios.
  static List<({DateTime hora, int total, String sitios})> _cambios(VistaEstado e) {
    final por = <DateTime, Map<String, int>>{};
    for (final s in e.sitios) {
      for (final g in s.guardas) {
        final h = g.relevoEmpieza;
        if (h != null) (por[h] ??= {}).update(e.corto(s), (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return [
      for (final h in por.keys.toList()..sort())
        (
          hora: h,
          total: por[h]!.values.fold(0, (a, b) => a + b),
          sitios: [for (final n in por[h]!.keys.toList()..sort()) '$n${por[h]![n]! > 1 ? ' (${por[h]![n]})' : ''}'].join(', '),
        ),
    ];
  }
}

/// Solo el súper admin: qué empresa mira.
class _Empresas extends StatelessWidget {
  const _Empresas({required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final x in estado.empresas)
            ChoiceChip(
              label: Text(x.nombre, overflow: TextOverflow.ellipsis),
              selected: x.id == estado.empresa?.id,
              onSelected: (_) => estado.elegirEmpresa(x),
            ),
        ]),
      );
}

class _Fila extends StatelessWidget {
  const _Fila({super.key, required this.estado, required this.sitio, required this.primera, required this.alTocar});
  final VistaEstado estado;
  final SitioVista sitio;
  final bool primera;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) {
    final s = sitio, m = estado.muestra?.sitios[s.id], llama = atencion(s.nivel);
    return Linea(
      alto: 58,
      raya: !primera,
      alTocar: alTocar,
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.nombre, style: kFuerte.copyWith(height: 1.45)),
            if (s.guardas.isNotEmpty) Text(s.guardas.map((g) => g.nombre).join(', '), style: kChico.copyWith(height: 1.65)),
            if (m == null && s.nivel != SiteLevel.ok) Text(s.detalle, style: kChico.copyWith(color: kTinta)),
          ]),
        ),
        const SizedBox(width: 12),
        if (llama != null)
          Container(
            margin: const EdgeInsets.only(right: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: llama.$1, borderRadius: BorderRadius.circular(8)),
            child: Text(s.letrero, style: TextStyle(color: llama.$2, fontSize: 14, height: 1.3, fontWeight: FontWeight.w700)),
          ),
        // Con staging los nombres ya dicen cuántos hay, y cuántos hacen falta no lo manda el servidor.
        if (m != null) ...[Text(m.cuantos, style: kFuerte), const SizedBox(width: 8)],
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: m != null ? (m.cubiertos < m.puestos ? kMal : kBien) : (s.nivel == SiteLevel.ok ? kBien : s.color),
          ),
        ),
      ]),
    );
  }
}

/// Ficha de un sitio. Lo que la base guarda sale igual para el ejemplo y para staging; lo que todavía no, solo en el ejemplo.
class FichaSitio extends StatelessWidget {
  const FichaSitio({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio, m = e.muestraSitio;
    if (s == null) return const SizedBox.shrink();
    final relevos = [for (final g in s.guardas) if (g.relevoEmpieza != null) g];
    final primero = relevos.isEmpty ? null : relevos.map((g) => g.relevoEmpieza!).reduce((a, b) => a.isBefore(b) ? a : b);
    final cuantos = relevos.where((g) => g.relevoEmpieza == primero).length;
    final proximo = primero != null
        ? 'Próximo cambio de turno: ${fmtWhen(primero)}, ${_guardas(cuantos)}'
        : s.proximo == null
            ? null
            : 'Próximo turno: ${s.proximo}${s.proximoEmpieza == null ? '' : ', ${fmtWhen(s.proximoEmpieza!)}'}';
    final llama = atencion(s.nivel);
    return ListView(
      key: ValueKey('ficha-${s.id}'),
      physics: const ClampingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(orilla, 8, orilla, 16),
      children: [
        Transform.translate(offset: const Offset(-6, 0), child: Volver('Todos los sitios', () => e.elegir(null))),
        const SizedBox(height: 10),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        Titular(s.nombre),
        const SizedBox(height: 4),
        if (s.direccion != null) Text(s.direccion!, style: kApagadoEstilo),
        const SizedBox(height: 8),
        Text(m == null ? s.cuantos : '${m.cuantos} puestos con guarda', style: kFuerte.copyWith(height: 1.45)),
        if (proximo != null) Text(proximo, style: kApagadoEstilo),
        if (m != null) ...[
          for (final g in s.guardas)
            if (e.persona(g.id)?.aviso case final a?)
              BarraAviso(g.nombre, a.corto, colores: llama ?? atencion(SiteLevel.orange)!, alTocar: () => e.elegirGuarda(g.id)),
        ] else if (llama != null)
          BarraAviso(s.avisos, s.detalle, colores: llama)
        else if (s.nivel != SiteLevel.ok)
          Text(s.detalle, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.45)),
        if (!s.enMapa) Text(sinLugar(e), style: kChico),
        if (e.notaMapa.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(e.notaMapa, style: kChico)),
        if (e.falloFicha.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: StaleStrip.card(since: e.cargaFicha.at, what: e.falloFicha.join(', '), onRetry: e.reintentarFicha),
          ),
        const SizedBox(height: 14),
        for (final g in s.guardas)
          Renglon(
            antes: Retrato(color: e.colorDe(g.id), persona: e.persona(g.id)),
            nombre: g.nombre,
            detalle: '${g.puesto}, ${horario(g, fmtWhen) ?? (g.desde == null ? 'de turno' : 'desde ${fmtWhen(g.desde!)}')}'
                '${g.cubriendo ? '. ${g.cubreA == null ? 'Cubre el puesto' : 'Cubre a ${g.cubreA}'}' : ''}',
            alTocar: () => e.elegirGuarda(g.id),
          ),
        if (s.cubre != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Cubre ${s.cubre}${s.cubreDesde == null ? '' : ' desde ${fmtWhen(s.cubreDesde!)}'}', style: kFuerte),
          ),
        if (s.llegada != null) Padding(padding: const EdgeInsets.only(top: 8), child: PunctualityLine(p: s.llegada!)),
        if (e.ficha.enCamino.isNotEmpty)
          Parte('En camino', [
            for (final v in e.ficha.enCamino)
              Renglon(
                nombre: v.nombre,
                detalle: '${v.puesto}'
                    '${v.llega == null ? '' : v.tarde ? '. Dijo que llegaba ${fmtWhen(v.llega!)}' : '. Llega ${fmtWhen(v.llega!)}'}'
                    '${v.tarde ? ' y va tarde' : ''}.',
              ),
          ]),
        if (relevos.isNotEmpty)
          Parte(e.esEjemplo ? 'Cambios de turno de hoy' : 'Próximos cambios de turno', [
            for (final g in relevos) RenglonHora(fmtWhen(g.relevoEmpieza!), '${g.nombre} entrega a ${g.relevo ?? 'su relevo'}', g.puesto),
          ]),
        if (m != null) ..._delEjemplo(e, s) else ..._deVerdad(e, s),
      ],
    );
  }

  List<Widget> _delEjemplo(VistaEstado e, SitioVista s) {
    final m = e.muestraSitio!, incidentes = [for (final g in s.guardas) ...?e.persona(g.id)?.incidentes];
    final (cam, ronda, ciego) = m.vigila;
    return [
      Parte('Hoy', [
        Dato('Supervisor', e.muestra!.supervisor),
        Dato('Alertas', m.alertas),
        Dato('Rondas', m.rondas),
        Dato('Ingresos', m.ingresos),
      ]),
      Parte('Incidentes', [
        for (final i in incidentes)
          RenglonHora(i.hora, i.texto, i.cliente ? 'Lo ve el cliente' : 'Solo la empresa', apagado: true, fuerte: false),
        if (incidentes.isEmpty) const NoneText('Ninguno hoy.', style: kApagadoEstilo),
      ]),
      Parte('Entradas y cámaras', etiqueta: 'nuevo', [
        for (final (i, c) in m.marcas.indexed)
          Renglon(
            antes: FichaMarca(c.tipo),
            nombre: c.nombre,
            detalle: c.tipo.name == 'camara' ? 'Ve: ${c.ve}' : c.tipo.nombre,
            alTocar: () => e.elegirMarca(i),
          ),
        if (m.sinCamara != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Sin cámara: ${m.sinCamara}.', style: kNota)),
      ]),
      Parte('Qué tanto se vigila de las calles', etiqueta: 'nuevo', [
        Semantics(
          label: 'Con cámara $cam %, solo ronda $ronda %, punto ciego $ciego %',
          image: true,
          child: Container(
            height: 14,
            margin: const EdgeInsets.only(top: 4, bottom: 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final (i, (parte, color)) in [(cam, _conCamara), (ronda, _conRonda), (ciego, _ciego)].indexed) ...[
                if (i > 0) const SizedBox(width: 3),
                Expanded(flex: parte, child: _Tramo(color, vacio: parte == 0)),
              ],
            ]),
          ),
        ),
        for (final (i, (nombre, parte, color)) in [('Con cámara', cam, _conCamara), ('Solo con ronda', ronda, _conRonda), ('Punto ciego', ciego, _ciego)].indexed)
          Linea(
            alto: 0,
            raya: i > 0,
            child: Row(children: [
              Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))),
              const SizedBox(width: 8),
              Expanded(child: Text(nombre, style: const TextStyle(color: kApagado, fontSize: 15, height: 1.45))),
              Text('$parte %', style: const TextStyle(color: kTinta, fontSize: 15, height: 1.45, fontWeight: FontWeight.w600)),
            ]),
          ),
        Interruptor('Ver puntos ciegos', 'Oscurece la calle sin cámara ni ronda', valor: e.ciegos, alCambiar: e.ponerCiegos),
      ]),
    ];
  }

  List<Widget> _deVerdad(VistaEstado e, SitioVista s) => [
        Parte('Ronda', [
          if (e.quien?.esMonitoreo ?? false)
            const Text('A monitoreo la base no le da los puntos de ronda.', style: kChico)
          else if (e.ficha.puntos.isEmpty && e.ficha.lecturas.isEmpty)
            LoadScope(good: e.cargaFicha.good, child: const NoneText('Sin puntos de ronda con ubicación.'))
          else ...[
            if (e.ficha.puntos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(textoPuntos(s, e.ficha.puntos), style: kChico),
              ),
            for (final l in e.ficha.lecturas)
              RenglonHora(l.leido == null ? 'QR' : fmtWhen(l.leido!),
                  '${s.guardas.where((g) => g.id == l.guardaId).firstOrNull?.nombre ?? 'Un guarda'} leyó ${l.nombre}${enMaqueta(s, l) == null ? ' (no sale en la maqueta)' : ''}', null,
                  apagado: true, fuerte: false),
          ],
        ]),
        const Parte('Alertas', [
          Text('La lista de alertas llega después. Aquí solo ve cuántas hay por sitio; para leerlas y atenderlas, use la app de siempre.',
              style: kChico),
        ]),
        const Parte('Lo que falta', [Text(kLoQueNoGuarda, style: kChico)]),
      ];
}

const _conCamara = Color(0xFF2B5FB3), _conRonda = Color(0xFF9DB7DD), _ciego = Color(0xFF6F767D);

class _Tramo extends StatelessWidget {
  const _Tramo(this.color, {required this.vacio});
  final Color color;
  final bool vacio;
  @override
  Widget build(BuildContext context) =>
      SizedBox(width: vacio ? 3 : null, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4))));
}
