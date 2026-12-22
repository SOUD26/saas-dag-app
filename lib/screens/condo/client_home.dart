// Inicio de la cuenta de la administración del condominio (rol client): sus sitios.
import 'package:flutter/material.dart';

import '../../models/profile.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../../util/time_text.dart';
import '../admin/admin_ui.dart' show Panel, Pill, kWarn;
import '../../modules.dart';
import '../sites/photo_request.dart' show openMyPhotoRequests;
import 'client_patrol.dart';
import 'condo_data.dart';
import 'residents_page.dart';

class ClientHome extends StatefulWidget {
  const ClientHome({super.key, required this.profile});
  final Profile profile;

  @override
  State<ClientHome> createState() => _ClientHomeState();
}

class _ClientHomeState extends State<ClientHome> {
  List<Map<String, dynamic>>? _sites;
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = asList(await supabase.rpc('my_client_sites'));
      if (!mounted) return;
      setState(() {
        _sites = r;
        _state.ok();
      });
      // Con un solo sitio, directo a él.
      if (r.length == 1 && _first) {
        _first = false;
        await openResidents(context, siteId: r.first['id'] as String, siteName: '${r.first['name']}', showVisits: true, showPhotos: true);
        await _load();
      }
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  bool _first = true;

  @override
  Widget build(BuildContext context) {
    final sites = _sites ?? const <Map<String, dynamic>>[];
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.profile.clientName ?? 'Administración'),
        actions: [
          IconButton(tooltip: 'Cerrar sesión', onPressed: () => supabase.auth.signOut(), icon: const Icon(Icons.logout_rounded)),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Hola,', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: AppColors.muted)),
            Text(widget.profile.firstName, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700, height: 1.1)),
            const SizedBox(height: 4),
            const Text('Casas, condóminos, permisos de obra y avisos.', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 18),
            LoadGate.card(
              load: _state,
              onRetry: _load,
              builder: (_) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (sites.isEmpty)
                  const NoneText('Su empresa de seguridad aún no le asignó sitios. Pídales que lo asignen en la ficha del cliente.'),
                for (final s in sites)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(18),
                      onTap: () async {
                        await openResidents(context, siteId: s['id'] as String, siteName: '${s['name']}', showVisits: true, showPhotos: true);
                        await _load();
                      },
                      child: Panel(
                        child: Row(children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: AppColors.tile, borderRadius: BorderRadius.circular(13)),
                            child: const Icon(Icons.apartment_rounded, color: AppColors.ink, size: 24),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text('${s['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                              Text(casasText((s['units'] as num?) ?? 0), style: const TextStyle(color: AppColors.muted)),
                            ]),
                          ),
                          if ((s['pending_works'] as num? ?? 0) > 0) Pill('${s['pending_works']} obras por aprobar', kWarn),
                          if (AppModules.on('rondas'))
                            IconButton(
                              tooltip: 'Rondas',
                              onPressed: () => openClientPatrol(context, siteId: s['id'] as String, siteName: '${s['name']}'),
                              icon: const Icon(Icons.directions_walk_rounded),
                            ),
                          if (AppModules.on('fotos'))
                            IconButton(
                              tooltip: 'Fotos del guarda',
                              onPressed: () =>
                                  openMyPhotoRequests(context, siteId: s['id'] as String, siteName: '${s['name']}'),
                              icon: const Icon(Icons.add_a_photo_outlined),
                            ),
                          const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                        ]),
                      ),
                    ),
                  ),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
