import 'package:flutter/material.dart';

import '../models/profile.dart';
import '../screens/sites/post_state.dart';
import '../screens/supervisor/site_board.dart' show PunctualityLine, SiteLevel;
import '../util/clock.dart';
import '../widgets/load_state.dart';
import 'vista_contorno.dart' show conComas;
import 'vista_datos.dart';
import 'vista_estado.dart';
import 'vista_ficha.dart';
import 'vista_lugares.dart' show enMaqueta;
import 'vista_mapa.dart' show sinLugar, textoPuntos;
import 'vista_modelo.dart';
import 'vista_piezas.dart';
import 'vista_panel.dart' show BotonContorno, BotonMarcas, BotonPanel, BotonRecorridos;
import 'vista_persona.dart' show textoSinCamaras;
import 'vista_ronda.dart' show kSinPermisoRondas;

/// Lo que la escena no puede dibujar de un sitio verdadero.
const kLoQueNoGuarda =
    'Este sitio todavía no tiene su modelo 3D: falta el lugar de cada puesto, y sus guardas se dibujan en fila, junto a la maqueta. '
    'Esta vista tampoco lee los ingresos ni las fotos de los incidentes.';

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
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                e.sitios.any((s) => s.ajeno)
                    ? 'Cubre monitoreo: ve todos los sitios de la empresa. Al terminar, solo los que supervisa.'
                    : 'Ve los sitios que supervisa. Mientras cubre monitoreo salen todos los de la empresa.',
                style: kChico,
              ),
            ),
          if (e.notaMapa.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(e.notaMapa, style: kChico)),
          const SizedBox(height: 14),
          for (final (i, s) in e.sitios.indexed)
            _Fila(key: ValueKey('sitio-${s.id}'), estado: e, sitio: s, primera: i == 0, alTocar: () => e.elegir(s.id)),
          if (cambios.isNotEmpty)
            Parte(tituloCambios(cambios.map((c) => c.hora)), [
              for (final c in cambios) RenglonCambio(c.hora, _guardas(c.total), c.sitios),
            ]),
        ],
      ),
    );
  }

  /// A qué hora entra el relevo, y en qué sitios, de aquí a un día.
  static List<({DateTime hora, int total, String sitios})> _cambios(VistaEstado e) {
    final por = <DateTime, Map<String, int>>{};
    for (final s in e.sitios) {
      for (final g in s.guardas) {
        final h = g.relevoEmpieza;
        if (h != null && h.difference(e.ahora()) < const Duration(days: 1)) (por[h] ??= {}).update(s.nombre, (n) => n + 1, ifAbsent: () => 1);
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
    final s = sitio, llama = atencion(s.nivel), falta = s.cubiertos < s.puestos;
    final [cuenta, ...aclara] = s.letrero.split(' (');
    return Linea(
      alto: 58,
      raya: !primera,
      alTocar: alTocar,
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.nombre, style: kFuerte.copyWith(height: 1.45)),
            if (s.guardas.isNotEmpty) Text(s.guardas.map((g) => g.nombre).join(', '), style: kChico.copyWith(height: 1.65)),
            if (s.nivelReal != SiteLevel.ok) Text(s.detalleReal, style: kChico.copyWith(color: kTinta)),
          ]),
        ),
        const SizedBox(width: 12),
        if (llama != null)
          Container(
            margin: const EdgeInsets.only(right: 10),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: llama.$1, borderRadius: BorderRadius.circular(8)),
            // "(de muestra)" va en otro renglón, más chico: así el nombre del sitio cabe entero.
            child: Text.rich(
              TextSpan(text: cuenta, children: [
                if (aclara.isNotEmpty) TextSpan(text: '\n(${aclara.first}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
              ]),
              textAlign: TextAlign.center,
              semanticsLabel: s.letrero,
              style: TextStyle(color: llama.$2, fontSize: 14, height: 1.3, fontWeight: FontWeight.w700),
            ),
          ),
        Text(s.cuantos, style: kFuerte),
        const SizedBox(width: 8),
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: s.nivel == SiteLevel.ok ? kBien : llama != null && falta ? kMal : s.color,
          ),
        ),
      ]),
    );
  }
}

/// Ficha de un sitio. Lo que sale de su modelo, solo si lo tiene; lo de muestra, solo en la empresa Demo y dicho al final.
class FichaSitio extends StatelessWidget {
  const FichaSitio({super.key, required this.estado, this.orilla = 18});
  final VistaEstado estado;
  final double orilla;

  @override
  Widget build(BuildContext context) {
    final e = estado, s = e.sitio, m = s?.muestra, modelo = s?.modelo;
    if (s == null) return const SizedBox.shrink();
    final relevos = [for (final g in s.guardas) if (g.relevoEmpieza != null) g];
    final primero = relevos.isEmpty ? null : relevos.map((g) => g.relevoEmpieza!).reduce((a, b) => a.isBefore(b) ? a : b);
    final cuantos = relevos.where((g) => g.relevoEmpieza == primero).length;
    final proximo = primero != null
        ? 'Próximo cambio de turno: ${cuando(primero)}${s.guardas.length > 1 ? ', ${_guardas(cuantos)}' : ''}'
        : s.proximo == null
            ? null
            : 'Próximo turno: ${s.proximo}${s.proximoEmpieza == null ? '' : ', ${cuando(s.proximoEmpieza!)}'}';
    final llama = atencion(s.nivelReal);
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
        Text(s.puestos == 0 ? s.cuantos : '${s.cuantos} puestos con guarda', style: kFuerte.copyWith(height: 1.45)),
        if (proximo != null) Text(proximo, style: kApagadoEstilo),
        for (final g in s.guardas)
          if (s.muestraDe(g)?.aviso case final a?)
            BarraAviso(g.nombre, a.corto, colores: atencion(SiteLevel.orange)!, alTocar: () => e.elegirGuarda(g.id)),
        if (llama != null)
          BarraAviso(s.avisosReales, s.detalleReal, colores: llama)
        else if (s.nivelReal != SiteLevel.ok)
          Text(s.detalleReal, style: const TextStyle(color: kTinta, fontSize: 15, height: 1.45)),
        if (!s.enMapa) Text(sinLugar(e), style: kChico),
        if (e.notaMapa.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(e.notaMapa, style: kChico)),
        if (s.falla case final f?) Padding(padding: const EdgeInsets.only(top: 8), child: Text(f.texto, style: kChico)),
        FranjaFicha(e),
        const SizedBox(height: 14),
        for (final g in s.guardas)
          Renglon(
            antes: RetratoDe(e, g),
            nombre: g.nombre,
            detalle: '${g.puesto}, ${horario(g) ?? (g.desde == null ? 'de turno' : 'desde ${fmtWhen(g.desde!)}')}'
                '${g.cubriendo ? '. ${g.cubreA == null ? 'Cubre el puesto' : 'Cubre a ${g.cubreA}'}' : ''}',
            alTocar: () => e.elegirGuarda(g.id),
          ),
        for (final nota in _dondeSeDibujan(e, s)) Padding(padding: const EdgeInsets.only(top: 6), child: Text(nota, style: kChico)),
        if (s.estados == null) const Padding(padding: EdgeInsets.only(top: 8), child: Text(kPostsUnread, style: kFuerte)),
        for (final p in s.porDecir) Padding(padding: const EdgeInsets.only(top: 8), child: Text(p.text(), style: kFuerte)),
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
          Parte(tituloCambios(relevos.map((g) => g.relevoEmpieza!)), [
            for (final g in relevos) RenglonCambio(g.relevoEmpieza!, '${g.nombre} entrega a ${g.relevo ?? 'su relevo'}', g.puesto),
          ]),
        if (modelo != null) ..._conModelo(e, s, modelo) else ..._sinModelo(e, s),
        if (m != null)
          SonDeMuestra([if (m.supervisor != null) 'supervisor', if (m.ingresos != null) 'ingresos', if (s.alertas > s.alertasReales) 'el aviso']),
      ],
    );
  }

  /// En qué lugar de la escena está cada guarda, y por qué.
  static List<String> _dondeSeDibujan(VistaEstado e, SitioVista s) {
    final m = s.modelo;
    if (m == null || s.guardas.isEmpty) return const [];
    return [
      'Cada guarda se dibuja en su puesto: no es dónde está su teléfono.',
      for (final g in s.guardas)
        if (e.estaFuera(g))
          '${g.nombre}: su teléfono reportó fuera del sitio, se dibuja afuera.'
        else if (!m.puestos.containsKey(g.puesto))
          'El puesto ${g.puesto} no está marcado en este plano: su guarda se dibuja afuera.',
    ];
  }

  static String _rondas(VistaEstado e) {
    switch (e.ficha.rondas?.estado) {
      case EstadoRondas.sinPermiso:
        return 'Sin permiso para verlas';
      case EstadoRondas.sinModulo:
        return 'Sin el módulo Rondas';
      case EstadoRondas.apagadas when e.ficha.leidas.isEmpty:
        return 'Apagadas';
      default:
    }
    final n = e.ficha.leidas.length, ultima = e.ficha.leidas.firstOrNull?.leido;
    if (n == 0) return e.ficha.puntos.isEmpty ? 'Sin rondas' : 'Ningún punto en 24 horas';
    return '$n punto${n == 1 ? '' : 's'} en 24 horas${ultima == null ? '' : ', último ${fmtWhen(ultima)}'}';
  }

  List<Widget> _conModelo(VistaEstado e, SitioVista s, ModeloSitio modelo) {
    final m = s.muestra;
    return [
      Parte('Hoy', [
        if (m?.supervisor case final x?) Dato('Supervisor', x),
        Dato('Alertas', s.abiertas),
        if (e.confirmada(ParteFicha.ronda) || e.ficha.leidas.isNotEmpty) Dato('Rondas', _rondas(e)),
        if (m?.ingresos case final x?) Dato('Ingresos', x),
        BotonRecorridos(e, 'Editar recorridos'),
      ]),
      Incidentes(e, key: ValueKey('incidentes-${s.id}')),
      _marcas(e),
      ..._contorno(e, s),
      if (e.vigila case (sitio: final id, partes: [final cam, final ronda, final ciego]) when id == s.id && (e.vigilancia?.cuentaAlguna ?? false))
        _vigila(e, cam, ronda, ciego),
      if (modelo.medidas.isNotEmpty || modelo.nota != null)
        Parte('Medidas del sitio', [
          for (final (nombre, valor) in modelo.medidas) Dato(nombre, valor),
          if (modelo.nota case final x?) Padding(padding: const EdgeInsets.only(top: 8), child: Text(x, style: kNota)),
        ]),
      Padding(
        padding: const EdgeInsets.only(top: 18),
        child: Text('${modelo.fuente == null ? '' : '${modelo.fuente} '}Las alertas se leen y se atienden en la app de siempre.', style: kNota),
      ),
    ];
  }

  /// Con modelo y sin él. Que no tiene, que nadie las marcó y que no se pudieron leer se dicen distinto.
  Widget _marcas(VistaEstado e) {
    final v = e.vigilancia;
    return Parte('Entradas y cámaras', etiqueta: 'nuevo', [
      if (v != null) ...[
        for (final c in v.marcas)
          Renglon(antes: FichaMarca(c.tipo), nombre: c.nombre, detalle: v.enLista(c), alTocar: () => e.elegirMarca(c.id)),
        if (v.conCamaras ? v.aviso : textoSinCamaras(e) case final t?) Padding(padding: const EdgeInsets.only(top: 8), child: Text(t, style: kNota)),
      ] else if (e.ficha.marcas != null)
        const Text('Su usuario no puede verlas.', style: kChico)
      else if (e.falloFicha.contains(ParteFicha.marcas)) ...[
        const Text('No se pudieron leer las entradas y cámaras.', style: kChico),
        const SizedBox(height: 8),
        BotonPanel('Reintentar', e.reintentarFicha),
      ] else
        const Text('Cargando…', style: kChico),
      BotonMarcas(e),
    ]);
  }

  /// Quien solo mira un sitio sin contorno no lee nada nuevo.
  List<Widget> _contorno(VistaEstado e, SitioVista s) {
    final c = e.ficha.contorno, fallo = e.falloFicha.contains(ParteFicha.contorno);
    if (c?.puesta == null && !(c?.puede ?? false) && !fallo) return const [];
    return [
      Parte('Contorno del sitio', etiqueta: 'nuevo', [
        if (c?.puesta != null) Text('Contorno: solo de referencia. La llegada y las alertas usan el círculo de ${conComas(s.radio)} m.', style: kChico),
        if (c?.puesta == null && c != null && !fallo) const Text('Este sitio no tiene contorno dibujado.', style: kChico),
        if (fallo) ...[
          const Text('No se pudo leer el contorno.', style: kChico),
          const SizedBox(height: 8),
          BotonPanel('Reintentar', e.reintentarFicha),
        ],
        BotonContorno(e),
      ]),
    ];
  }

  Widget _vigila(VistaEstado e, int cam, int ronda, int ciego) => Parte('Qué tanto se vigila de las calles', etiqueta: 'nuevo', [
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
        for (final (nombre, parte) in [('Con cámara', cam), ('Solo con ronda', ronda), ('Punto ciego', ciego)]) Dato(nombre, '$parte %'),
        if (e.vigilancia?.sinContar case final t?) Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: kNota)),
        Interruptor('Ver puntos ciegos', 'Oscurece la calle sin cámara ni ronda', valor: e.ciegos, alCambiar: e.ponerCiegos),
      ]);

  List<Widget> _sinModelo(VistaEstado e, SitioVista s) => [
        Incidentes(e, key: ValueKey('incidentes-${s.id}')),
        Parte('Ronda', [
          if (e.ficha.rondas?.estado == EstadoRondas.sinPermiso)
            const Text(kSinPermisoRondas, style: kChico)
          else if (e.ficha.rondas?.estado == EstadoRondas.sinModulo)
            const Text('Esta empresa no tiene el módulo Rondas.', style: kChico)
          else if (!e.ficha.puntos.any((p) => p.conLugar) && e.ficha.lecturas.isEmpty)
            LoadScope(good: e.confirmada(ParteFicha.ronda), child: const NoneText('Sin puntos de ronda con ubicación.'))
          else ...[
            if (e.ficha.puntos.any((p) => p.conLugar))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(textoPuntos(s, [for (final p in e.ficha.puntos) if (p.conLugar) p]), style: kChico),
              ),
            for (final l in e.ficha.lecturas)
              RenglonHora(l.leido == null ? 'QR' : fmtWhen(l.leido!),
                  '${s.guardas.where((g) => g.id == l.guardaId).firstOrNull?.nombre ?? 'Un guarda'} leyó ${l.nombre}${enMaqueta(s, l) == null ? ' (no sale en la maqueta)' : ''}', null,
                  apagado: true, fuerte: false),
          ],
          BotonRecorridos(e, 'Editar recorridos'),
        ]),
        _marcas(e),
        ..._contorno(e, s),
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
