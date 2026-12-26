import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saas_dag_app/screens/sites/site_location.dart';
import 'package:saas_dag_app/screens/sites/sites_board.dart';
import 'package:saas_dag_app/screens/supervisor/site_board.dart' show SiteLevel;
import 'package:saas_dag_app/theme.dart';
import 'package:saas_dag_app/widgets/app_nav.dart';
import 'package:saas_dag_app/widgets/line_icons.dart';

import 'support/layout_check.dart';

final _sites = [
  const SiteCardInfo(
    id: 'a',
    name: 'Condominio Vista Verde con un nombre bastante largo',
    level: SiteLevel.orange,
    reason: '1 aviso sin respuesta (hace 12 min) · supervisor sin responder · Sin guarda de turno',
    client: 'Administración Vista Verde S.A.',
    region: 'Guatemala',
    supervisor: 'Luis Fernando Pérez Hernández',
    onDuty: 1,
    posts: 2,
    alerts: 2,
    photos: 2,
    problems: ['Ningún guarda verificó en turnos de hoy'],
    lat: 14.6,
    lng: -90.48,
  ),
  const SiteCardInfo(
    id: 'b',
    name: 'Bodega Zona 12',
    level: SiteLevel.red,
    reason: '1 alerta roja',
    region: 'Escuintla',
    supervisor: '',
    onDuty: 0,
    posts: 1,
    alerts: 1,
    photos: 0,
    problems: ['Sin guardas asignados'],
    lat: 14.3,
    lng: -90.78,
  ),
  const SiteCardInfo(
    id: 'c',
    name: 'Residencial Los Pinos',
    level: SiteLevel.ok,
    reason: 'Todo en orden',
    region: 'Sacatepéquez',
    supervisor: 'Marta Ruiz',
    onDuty: 2,
    posts: 2,
    lat: 14.55,
    lng: -90.73,
    listOrder: 2,
  ),
  const SiteCardInfo(
    id: 'd',
    name: 'Torre Reforma 8',
    level: SiteLevel.yellow,
    reason: 'Falta Policía y Bomberos',
    supervisor: 'Marta Ruiz',
    onDuty: null,
    listOrder: 1,
  ),
];

/// La lista como la arma la pantalla de Sitios: grupos y tarjetas (con y sin flechas de orden).
Widget _list(SitesSort sort, {bool reorder = false}) => Theme(
      data: buildTheme(),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final (title, list) in groupSites(_sites, sort)) ...[
            SiteGroupHead(title, list.length, urgent: title == 'Requieren atención'),
            SiteCardGrid(children: [
              for (var i = 0; i < list.length; i++)
                SiteCard(
                  s: list[i],
                  onOpen: () {},
                  onUp: reorder && i > 0 ? () {} : null,
                  onDown: reorder && i < list.length - 1 ? () {} : null,
                ),
            ]),
          ],
        ]),
      ),
    );

void main() {
  test('Con alertas va arriba (rojo primero) y el resto en Mi orden', () {
    final g = groupSites(_sites, SitesSort.mine);
    expect(g.first.$1, 'Requieren atención');
    expect(g.first.$2.map((s) => s.id), ['b', 'a']);
    expect(g[1].$2.map((s) => s.id), ['d', 'c']); // list_order 1 y 2
  });

  test('Por supervisor y por provincia: los "Sin…" al final', () {
    final sup = groupSites(_sites, SitesSort.supervisor);
    expect(sup.map((g) => g.$1), ['Requieren atención', 'Supervisor: Marta Ruiz']);
    final reg = groupSites(_sites, SitesSort.region);
    expect(reg.map((g) => g.$1), ['Requieren atención', 'Sacatepéquez', 'Sin departamento o provincia']);
  });

  test('El buscador encuentra por cliente, supervisor y provincia', () {
    expect(matchesQuery(_sites[0], 'vista verde s.a'), isTrue);
    expect(matchesQuery(_sites[2], 'marta'), isTrue);
    expect(matchesQuery(_sites[1], 'escuintla'), isTrue);
    expect(matchesQuery(_sites[2], 'zona 12'), isFalse);
  });

  testWidgets('Lista de Sitios en tarjetas (360 y 1280 px)', (tester) async {
    await checkLayout(tester, () => _list(SitesSort.mine), label: 'Sitios, Mi orden');
    await checkLayout(tester, () => _list(SitesSort.region), label: 'Sitios, por provincia');
  });

  testWidgets('Lista de Sitios cambiando el orden (flechas)', (tester) async {
    await checkLayout(tester, () => _list(SitesSort.mine, reorder: true), label: 'Sitios, cambiar orden');
  });

  testWidgets('Buscador con Mapa y menú "Más" (360 y 1280 px), menú abierto', (tester) async {
    Widget bar() => Theme(
          data: buildTheme(),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SitesSearchBar(onQuery: (_) {}, onMap: () {}, onNew: () {}, menu: [
              SitesMenuItem(Icons.inventory_2_outlined, 'Catálogo de implementos y nivel de alerta', () {}),
              SitesMenuItem(Icons.manage_search_rounded, 'Historial de visitas', () {}),
              SitesMenuItem(Icons.business_outlined, 'Empresas que visitan', () {}),
              SitesMenuItem(Icons.photo_library_outlined, 'Fotos de documentos', () {}),
            ]),
          ),
        );
    await checkLayout(tester, bar, label: 'Buscador de Sitios');
    await checkLayout(tester, bar, label: 'Menú Más abierto', afterPump: (t) async {
      if (find.text('Fotos de documentos').evaluate().isEmpty) {
        await t.tap(find.byTooltip('Más opciones'));
        await t.pumpAndSettle();
      }
      expect(find.text('Catálogo de implementos y nivel de alerta'), findsOneWidget);
      expect(find.text('Fotos de documentos'), findsOneWidget);
    });
  });

  testWidgets('"Ordenar por" con lista desplegable; flechas solo en Mi orden (360 y 1280 px)', (tester) async {
    Widget bar(SitesSort s, {bool reordering = false}) => Theme(
          data: buildTheme(),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SitesSortBar(
                sort: s, onSort: (_) {}, canReorder: true, reordering: reordering, onReorder: () {}),
          ),
        );
    await checkLayout(tester, () => bar(SitesSort.mine), label: 'Ordenar por, Mi orden');
    expect(find.byTooltip('Cambiar orden'), findsOneWidget);
    await checkLayout(tester, () => bar(SitesSort.mine, reordering: true), label: 'Ordenar por, cambiando');
    expect(find.text('Listo'), findsOneWidget);
    await checkLayout(tester, () => bar(SitesSort.supervisor), label: 'Ordenar por, Supervisor');
    expect(find.byTooltip('Cambiar orden'), findsNothing);
    await checkLayout(tester, () => bar(SitesSort.region), label: 'Ordenar por, Provincia', afterPump: (t) async {
      await t.tap(find.text('Provincia'));
      await t.pumpAndSettle();
      expect(find.text('Mi orden'), findsWidgets);
      expect(find.text('Supervisor'), findsWidgets);
    });
  });

  testWidgets('Barra de abajo del administrador: 6 opciones con el estilo del guarda (360 px)', (tester) async {
    for (final sel in [0, 2, 5]) {
      await checkLayout(
        tester,
        () => Theme(
          data: buildTheme(),
          child: AppNavBar(selected: sel, onSelect: (_) {}, items: const [
            AppNavItem(id: 0, icon: LineIcons.panel, label: 'Panel'),
            AppNavItem(id: 1, icon: LineIcons.flag, label: 'Alertas', badge: 3),
            AppNavItem(id: 2, icon: LineIcons.pin, label: 'Sitios'),
            AppNavItem(id: 3, icon: LineIcons.inside, label: 'Personal'),
            AppNavItem(id: 4, icon: LineIcons.calendar, label: 'Turnos'),
            AppNavItem(id: 5, icon: LineIcons.building, label: 'Clientes'),
          ]),
        ),
        label: 'Barra del administrador ($sel)',
        sizes: const [Size(360, 800), Size(320, 800)],
      );
    }
  });

  testWidgets('Resumen del sitio en el mapa (360 y 1280 px)', (tester) async {
    await checkLayout(
      tester,
      () => Theme(
        data: buildTheme(),
        child: Padding(
            padding: const EdgeInsets.all(12), child: SiteMapSummary(s: _sites[0], onOpen: () {}, missing: 1)),
      ),
      label: 'Resumen del mapa',
    );
  });

  testWidgets('Mapa de sitios: pines y resumen sin desbordes (360 y 1280 px)', (tester) async {
    for (final size in const [Size(360, 800), Size(1280, 800)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const SizedBox()); // estado nuevo en cada ancho
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.55)),
          child: child!,
        ),
        home: SitesMapPage(sites: _sites, onOpen: (_) {}, showTiles: false),
      ));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull, reason: 'Mapa a ${size.width} px');
      expect(find.text('Abrir sitio'), findsOneWidget);
      expect(find.text('Compartir ubicación'), findsOneWidget);
      // Empieza en el más grave: la bodega en rojo.
      expect(find.text('1 alerta roja'), findsOneWidget);
      // Tocar otro pin cambia el resumen.
      await tester.tap(find.text(pinLabel('Residencial Los Pinos')).first);
      await tester.pump();
      expect(find.text('Todo en orden'), findsOneWidget);
      expect(narrowTexts(tester), isEmpty, reason: 'Mapa a ${size.width} px');
    }
  });

  testWidgets('Mapa del sitio compacto y plegable, con guardas dentro y fuera (360 y 1280 px)', (tester) async {
    Widget card() => Theme(
          data: buildTheme(),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SiteLocationCard(
              lat: 14.6,
              lng: -90.48,
              address: 'Zona 16, Ciudad de Guatemala, frente a la garita principal',
              name: 'Vista Verde',
              radius: 20,
              siteId: 's',
              onDuty: const [
                {'guard_id': 'g1', 'name': 'Carlos Méndez', 'post': 'Garita'},
                {'guard_id': 'g2', 'name': 'Ana Ramírez', 'post': 'Ronda'},
              ],
              testPresence: const [
                {'guard_id': 'g1', 'inside_site': true, 'distance_m': 4},
                {'guard_id': 'g2', 'inside_site': false, 'distance_m': 140},
              ],
              showTiles: false,
            ),
          ),
        );
    await checkLayout(tester, card, label: 'Mapa del sitio abierto');
    expect(find.text('1 de 2 guardas de turno dentro.'), findsOneWidget);
    await checkLayout(tester, card, label: 'Mapa del sitio plegado', afterPump: (t) async {
      if (find.text('Ocultar').evaluate().isNotEmpty) {
        await t.tap(find.text('Ocultar'));
        await t.pump();
      }
      expect(find.text('Mostrar · 1 de 2 dentro'), findsOneWidget);
    });
  });
}
