// Pestaña "Novedades" de la cuenta del cliente: solo lo que el supervisor o el administrador de la empresa de
// seguridad marcaron como visible para el cliente. Solo lectura, sin nombre del guarda: eso lo decide la base de
// datos (función client_novelties), no esta pantalla.
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import '../admin/admin_ui.dart' show EmptyState, Panel;
import 'condo_data.dart';

class ClientNoveltiesTab extends StatefulWidget {
  const ClientNoveltiesTab({super.key, required this.siteId, this.testRows});
  final String siteId;

  /// Solo para pruebas de pantalla: datos fijos en lugar de llamar al servidor.
  @visibleForTesting
  final List<Map<String, dynamic>>? testRows;

  @override
  State<ClientNoveltiesTab> createState() => _ClientNoveltiesTabState();
}

class _ClientNoveltiesTabState extends State<ClientNoveltiesTab> {
  List<Map<String, dynamic>>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.testRows != null) {
      setState(() => _rows = widget.testRows);
      return;
    }
    try {
      final rows = await supabase.rpc('client_novelties', params: {'p_site': widget.siteId, 'p_limit': 100});
      if (!mounted) return;
      setState(() {
        _rows = asList(rows);
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = condoError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return LayoutBuilder(builder: (context, box) {
      final side = ((box.maxWidth - 760) / 2).clamp(12.0, double.infinity);
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: EdgeInsets.fromLTRB(side, 12, side, 32), children: [
          const Text('Lo que su empresa de seguridad decidió compartir con usted.',
              style: TextStyle(color: AppColors.muted, fontSize: 13)),
          const SizedBox(height: 10),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: AppColors.muted))
          else if (rows == null)
            const LinearProgressIndicator()
          else if (rows.isEmpty)
            const EmptyState(Icons.edit_note_rounded, 'Todavía no hay novedades compartidas.')
          else
            for (final n in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Panel(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(
                      () {
                        final at = DateTime.tryParse('${n['happened_at']}')?.toLocal();
                        return at == null ? '' : fmtFullDateTime(at);
                      }(),
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.muted),
                    ),
                    const SizedBox(height: 4),
                    Text('${n['body'] ?? ''}', style: const TextStyle(fontSize: 15, height: 1.3)),
                  ]),
                ),
              ),
        ]),
      );
    });
  }
}
