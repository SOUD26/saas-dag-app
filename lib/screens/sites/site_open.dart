import 'package:flutter/material.dart';

import '../../modules.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../supervisor/site_board.dart' show loadSiteBoard;
import 'photo_request.dart' show openMyPhotoRequests, openPhotoRequest;
import 'site_detail.dart' show openSiteDetail;

/// La única puerta para abrir un sitio desde el supervisor y desde monitoreo: una lista, una alerta o un aviso del
/// teléfono. Qué se abre lo dice la base (`mine`, de `supervisor_overview`): la ficha si el sitio es de los suyos, la
/// hoja corta de monitoreo si no.
///
/// [known] es la lista que la pantalla ya tiene. Si el sitio no está ahí (un aviso que abre la app cerrada), se pide y
/// se espera: nunca se supone.
Future<void> openSite(
  BuildContext context, {
  required String siteId,
  List<Map<String, dynamic>>? known,
  bool asAdmin = false,
  bool covering = false,
  Future<void> Function()? reload,
}) async {
  var site = _find(known, siteId);
  if (site == null) {
    final r = await _wait(context);
    if (!context.mounted) return;
    if (!r.ok) {
      final again = await _say(context, 'No se pudo abrir el sitio. Revise su conexión.', 'Reintentar');
      if (again && context.mounted) {
        await openSite(context, siteId: siteId, asAdmin: asAdmin, covering: covering, reload: reload);
      }
      return;
    }
    site = _find(r.or((sites: const [], complete: false)).sites, siteId);
    if (site == null) {
      await _say(context, 'Ya no tiene este sitio a cargo. Si necesita algo, llame a la administración.');
      return;
    }
  }
  if (site['mine'] == true) {
    await openSiteDetail(context, siteId: siteId, asAdmin: asAdmin, reload: reload);
  } else {
    await _openShortSheet(context, siteId, '${site['name'] ?? 'Sitio'}', covering: covering);
  }
}

Map<String, dynamic>? _find(List<Map<String, dynamic>>? sites, String id) {
  for (final s in sites ?? const <Map<String, dynamic>>[]) {
    if (s['id'] == id) return s;
  }
  return null;
}

/// Pide la lista con la espera a la vista.
Future<PartResult<({List<Map<String, dynamic>> sites, bool complete})>> _wait(BuildContext context) async {
  final nav = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(child: CircularProgressIndicator(color: Colors.white)),
  );
  nav.push(route);
  final r = await loadPart(loadSiteBoard());
  if (route.isActive) nav.removeRoute(route);
  return r;
}

Future<bool> _say(BuildContext context, String text, [String? action]) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(text),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cerrar')),
          if (action != null) FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// La hoja corta: quien mira el sitio como monitoreo no abre la ficha, pero sí pide fotos al guarda y ve las que pidió.
Future<void> _openShortSheet(BuildContext context, String id, String name, {required bool covering}) {
  final fotos = AppModules.on('fotos');
  final note = !covering
      ? 'La ficha del sitio la ven el supervisor y el administrador. Toque al guarda para ver su turno y llamarlo.'
      : fotos
          ? 'Este sitio no es de los suyos. Puede pedir una foto o tocar el nombre del guarda para llamarlo. '
              'La ficha la abren su supervisor y el administrador.'
          : 'Este sitio no es de los suyos. Toque el nombre del guarda para llamarlo. '
              'La ficha la abren su supervisor y el administrador.';
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
            child: Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          ),
          if (fotos) ...[
            ListTile(
              leading: const Icon(Icons.add_a_photo_outlined),
              title: const Text('Pedir foto al guarda'),
              onTap: () {
                Navigator.of(ctx).pop();
                openPhotoRequest(context, siteId: id);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Fotos que pedí'),
              onTap: () {
                Navigator.of(ctx).pop();
                openMyPhotoRequests(context, siteId: id, siteName: name);
              },
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Text(note, style: const TextStyle(color: AppColors.muted)),
          ),
        ]),
      ),
    ),
  );
}
