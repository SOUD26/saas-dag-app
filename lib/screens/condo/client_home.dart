// Inicio de la cuenta de la administración del condominio (rol client): sus sitios.
import 'package:flutter/material.dart';

import '../../models/profile.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../admin/admin_ui.dart' show Panel, Pill, kWarn;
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
  String? _error;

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
        _error = null;
      });
      // Con un solo sitio, directo a él.
      if (r.length == 1 && _first) {
        _first = false;
        await openResidents(context, siteId: r.first['id'] as String, siteName: '${r.first['name']}');
        await _load();
      }
    } catch (e) {
      if (mounted) setState(() => _error = condoError(e));
    }
  }

  bool _first = true;

  @override
  Widget build(BuildContext context) {
    final sites = _sites;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.navy,
        foregroundColor: Colors.white,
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
            Text('Hola, ${widget.profile.firstName}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const Text('Casas, condóminos, permisos de obra y avisos.', style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 14),
            if (_error != null) Text(_error!, style: const TextStyle(color: AppColors.danger)),
            if (sites == null && _error == null) const Center(child: CircularProgressIndicator()),
            if (sites != null && sites.isEmpty)
              const Text('Su empresa de seguridad aún no le asignó sitios. Pídales que lo asignen en la ficha del cliente.',
                  style: TextStyle(color: AppColors.muted)),
            for (final s in sites ?? const <Map<String, dynamic>>[])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () async {
                    await openResidents(context, siteId: s['id'] as String, siteName: '${s['name']}');
                    await _load();
                  },
                  child: Panel(
                    child: Row(children: [
                      const Icon(Icons.apartment_rounded, color: AppColors.navy),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('${s['units']} casas', style: const TextStyle(color: AppColors.muted)),
                        ]),
                      ),
                      if ((s['pending_works'] as num? ?? 0) > 0) Pill('${s['pending_works']} obras por aprobar', kWarn),
                      const Icon(Icons.chevron_right_rounded, color: AppColors.muted),
                    ]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
