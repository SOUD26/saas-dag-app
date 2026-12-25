import 'package:flutter/material.dart';

import '../models/profile.dart';
import '../screens/supervisor/site_board.dart' show PunctualityLine;
import '../theme.dart';
import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_mapa.dart' show iniciales, sinLugar;

const _suave = TextStyle(color: AppColors.muted, fontSize: 14, height: 1.35);
const _fuerte = TextStyle(fontSize: 16, fontWeight: FontWeight.w700);

/// Lo que la escena no puede dibujar de un sitio verdadero.
const kLoQueNoGuarda =
    'La base no guarda las entradas ni las cámaras del sitio, ni en qué punto está cada guarda: se dibujan en fila, junto a la maqueta.';

/// Lista de sitios: los que urgen primero.
class ListaSitios extends StatelessWidget {
  const ListaSitios({super.key, required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final e = estado;
    return LoadGate(
      load: e.carga,
      onRetry: e.cargar,
      builder: (context) => ListView(
        key: const PageStorageKey('sitios'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          if (e.empresas.length > 1) _Empresas(estado: e),
          if (e.quien?.rol == AppRole.supervisor)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text('Ve los sitios que supervisa. Si está cubriendo monitoreo, los demás no salen aquí.', style: _suave),
            ),
          for (final s in e.sitios)
            Padding(
              key: ValueKey('sitio-${s.id}'),
              padding: const EdgeInsets.only(bottom: 10),
              child: _Fila(sitio: s, alTocar: () => e.elegir(s.id)),
            ),
          if (e.sitios.isEmpty)
            NoneText(e.quien?.rol == AppRole.supervisor
                ? 'No tiene sitios asignados en la base de pruebas.'
                : 'Todavía no hay sitios en esta empresa.'),
        ],
      ),
    );
  }
}

/// Solo el súper admin: qué empresa mira.
class _Empresas extends StatelessWidget {
  const _Empresas({required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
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

class Estado extends StatelessWidget {
  const Estado(this.sitio, {super.key});
  final SitioVista sitio;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: sitio.fondo, borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: sitio.color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Flexible(child: Text(sitio.palabra, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
        ]),
      );
}

String _cuantos(SitioVista s) =>
    s.puestos == 0 ? s.cuantos : '${s.cuantos}, ${s.puestos} puesto${s.puestos == 1 ? '' : 's'}';

class _Fila extends StatelessWidget {
  const _Fila({required this.sitio, required this.alTocar});
  final SitioVista sitio;
  final VoidCallback alTocar;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: alTocar,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sitio.nombre, style: _fuerte),
              const SizedBox(height: 8),
              Estado(sitio),
              const SizedBox(height: 8),
              Text(sitio.detalle, style: const TextStyle(fontSize: 14, height: 1.35)),
              Text(_cuantos(sitio), style: _suave),
            ]),
          ),
        ),
      );
}

/// Ficha de un sitio: quién está, quién cubre, quién va, el próximo turno y la ronda.
class FichaSitio extends StatelessWidget {
  const FichaSitio({super.key, required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final e = estado;
    final s = e.sitio;
    if (s == null) return const SizedBox.shrink();
    return ListView(
      key: ValueKey('ficha-${s.id}'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        _Volver('Todos los sitios', () => e.elegir(null)),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        Text(s.nombre, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, height: 1.2)),
        if (s.direccion != null) Text(s.direccion!, style: _suave),
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerLeft, child: Estado(s)),
        const SizedBox(height: 8),
        Text(s.detalle, style: const TextStyle(fontSize: 15, height: 1.35)),
        if (!s.enMapa) Padding(padding: const EdgeInsets.only(top: 8), child: Text(sinLugar(e), style: _suave)),
        if (!e.esEjemplo)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(kLoQueNoGuarda, style: _suave),
          ),
        if (e.falloFicha.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: StaleStrip.card(since: e.cargaFicha.at, what: e.falloFicha.join(', '), onRetry: e.reintentarFicha),
          ),
        _Parte('De turno ahora', [
          if (s.guardas.isEmpty) LoadScope(good: e.carga.good, child: const NoneText('Nadie de turno.')),
          for (final g in s.guardas) _Guarda(g, color: e.colorDe(g.id), reporte: reporteDe(e, g), alTocar: () => e.elegirGuarda(g.id)),
          if (s.cubre != null)
            Text('Cubre ${s.cubre}${s.cubreDesde == null ? '' : ' desde ${fmtWhen(s.cubreDesde!)}'}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          if (s.llegada != null) PunctualityLine(p: s.llegada!),
        ]),
        if (e.ficha.enCamino.isNotEmpty)
          _Parte('En camino', [
            for (final v in e.ficha.enCamino)
              Text.rich(TextSpan(children: [
                TextSpan(text: v.nombre, style: _fuerte),
                TextSpan(
                    text: ' a ${v.puesto}'
                        '${v.llega == null ? '' : v.tarde ? '. Dijo que llegaba ${fmtWhen(v.llega!)}' : '. Llega ${fmtWhen(v.llega!)}'}'
                        '${v.tarde ? ' y va tarde' : ''}.'),
              ])),
          ]),
        if (s.proximo != null)
          _Parte('Próximo turno', [
            Text('${s.proximo}${s.proximoEmpieza == null ? '' : ', ${fmtWhen(s.proximoEmpieza!)}'}'),
          ]),
        _Parte('Ronda', [
          if (e.quien?.esMonitoreo ?? false)
            const Text('A monitoreo la base no le da los puntos de ronda.', style: _suave)
          else if (e.ficha.puntos.isEmpty && e.ficha.lecturas.isEmpty)
            LoadScope(good: e.cargaFicha.good, child: const NoneText('Sin puntos de ronda con ubicación.'))
          else ...[
            if (e.ficha.puntos.isNotEmpty)
              Text('${e.ficha.puntos.length} punto${e.ficha.puntos.length == 1 ? '' : 's'} con ubicación, con su número en la maqueta.', style: _suave),
            for (final l in e.ficha.lecturas)
              Text('${s.guardas.where((g) => g.id == l.guardaId).firstOrNull?.nombre ?? 'Un guarda'} leyó ${l.nombre}'
                  '${l.leido == null ? '' : ', ${fmtWhen(l.leido!)}'}'),
          ],
        ]),
        const _Parte('Alertas', [
          Text('La lista de alertas llega después. Aquí solo ve cuántas hay por sitio; para leerlas y atenderlas, use la app de siempre.',
              style: _suave),
        ]),
      ],
    );
  }
}

/// "Sin reportes" solo se dice con el dato confirmado.
String? reporteDe(VistaEstado e, GuardaVista g) =>
    e.ficha.reportes[g.id]?.texto ?? (e.cargaFicha.good ? ReporteVista.sinReporte : null);

/// Un guarda: lo mismo que se lee de él en la ficha del sitio, y las lecturas de su ronda.
class FichaGuarda extends StatelessWidget {
  const FichaGuarda({super.key, required this.estado});
  final VistaEstado estado;

  @override
  Widget build(BuildContext context) {
    final e = estado, g = e.guarda, s = e.sitio;
    if (s == null) return const SizedBox.shrink();
    final leidas = g == null ? const <PuntoVista>[] : e.ficha.leidasDe(g.id);
    return ListView(
      key: ValueKey('guarda-${e.guardaElegido}'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
      children: [
        _Volver(s.nombre, () => e.elegirGuarda(null)),
        if (e.carga.failed) StaleStrip.card(since: e.carga.at, onRetry: e.cargar),
        if (g == null)
          const NoneText('Ya no está de turno en este sitio.')
        else ...[
          _Guarda(g, color: e.colorDe(g.id), reporte: reporteDe(e, g), grande: true),
          if (e.falloFicha.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: StaleStrip.card(since: e.cargaFicha.at, what: e.falloFicha.join(', '), onRetry: e.reintentarFicha),
            ),
          _Parte('Su ronda, últimas 24 horas', [
            if (e.quien?.esMonitoreo ?? false)
              const Text('A monitoreo la base no le da los puntos de ronda.', style: _suave)
            else if (leidas.isEmpty)
              LoadScope(good: e.cargaFicha.good, child: const NoneText('No ha leído ningún punto.'))
            else
              for (final l in leidas) Text('${l.leido == null ? '' : '${fmtWhen(l.leido!)}, '}${l.nombre}'),
          ]),
        ],
      ],
    );
  }
}

class _Volver extends StatelessWidget {
  const _Volver(this.a, this.alTocar);
  final String a;
  final VoidCallback alTocar;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(0, 48), padding: const EdgeInsets.only(right: 12)),
          onPressed: alTocar,
          icon: const Icon(Icons.arrow_back_rounded),
          label: Text(a),
        ),
      );
}

class _Parte extends StatelessWidget {
  const _Parte(this.titulo, this.hijos);
  final String titulo;
  final List<Widget> hijos;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 22),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(titulo, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          for (final h in hijos) Padding(padding: const EdgeInsets.only(top: 8), child: h),
        ]),
      );
}

class _Guarda extends StatelessWidget {
  const _Guarda(this.g, {required this.color, this.reporte, this.alTocar, this.grande = false});
  final GuardaVista g;
  final Color color;
  final String? reporte;
  final VoidCallback? alTocar;
  final bool grande;

  @override
  Widget build(BuildContext context) => InkWell(
      onTap: alTocar,
      borderRadius: BorderRadius.circular(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
          radius: 21,
          backgroundColor: color,
          foregroundColor: Colors.white,
          child: ExcludeSemantics(child: Text(iniciales(g.nombre), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g.nombre, style: grande ? const TextStyle(fontSize: 24, fontWeight: FontWeight.w700, height: 1.2) : _fuerte),
            Text(g.puesto + (g.desde == null ? '' : ', desde ${fmtWhen(g.desde!)}')),
            if (g.cubriendo) Text(g.cubreA == null ? 'Cubre el puesto' : 'Cubre a ${g.cubreA}', style: _suave),
            if (g.turnoEmpieza != null && g.turnoTermina != null)
              Text('Turno de ${fmtWhen(g.turnoEmpieza!)} a ${fmtWhen(g.turnoTermina!)}', style: _suave),
            if (g.relevo != null)
              Text('Lo releva ${g.relevo}${g.relevoEmpieza == null ? '' : ', ${fmtWhen(g.relevoEmpieza!)}'}', style: _suave),
            if (reporte != null) Text(reporte!, style: _suave),
          ]),
        ),
        if (alTocar != null) const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
      ]));
}
