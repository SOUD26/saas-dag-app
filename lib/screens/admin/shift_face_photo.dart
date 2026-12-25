import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../util/orden.dart';
import '../../widgets/load_state.dart';

/// La foto que el guarda se tomó al confirmar su turno ("Sigo en el puesto", o al iniciar sin GPS). Todavía no hay
/// reconocimiento automático: la compara una persona. Sin foto no se muestra nada.
class ShiftFacePhoto extends StatefulWidget {
  const ShiftFacePhoto({super.key, required this.shiftId});
  final String shiftId;

  @override
  State<ShiftFacePhoto> createState() => _ShiftFacePhotoState();
}

class _ShiftFacePhotoState extends State<ShiftFacePhoto> {
  String? _url;
  bool _onItsWay = false; // el guarda la tomó, pero el archivo no ha llegado
  final LoadState _state = LoadState();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final e = await supabase
          .from('shift_events')
          .select('source_id')
          .eq('shift_id', widget.shiftId)
          .eq('event', 'arrival')
          .eq('via', 'app')
          .primeroLoMasViejo('happened_at', desempate: 'id')
          .limit(1)
          .maybeSingle();
      if (e?['source_id'] == null) return _done();
      final v = await supabase.from('shift_verifications').select('photo_path').eq('id', e!['source_id'] as String).maybeSingle();
      final path = v?['photo_path'] as String?;
      if (path == null) return _done();
      final url = await supabase.storage.from('incident_photos').createSignedUrl(path, 3600);
      _done(url: url);
    } on StorageException catch (e) {
      if (e.statusCode == '404' || e.message.toLowerCase().contains('not found')) return _done(onItsWay: true);
      if (mounted) setState(_state.fail);
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  void _done({String? url, bool onItsWay = false}) {
    if (!mounted) return;
    setState(() {
      _url = url;
      _onItsWay = onItsWay;
      _state.ok();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_url == null && !_onItsWay && !_state.failed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Foto al confirmar el turno', style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (_state.failed) StaleStrip.card(since: _state.at, onRetry: _load),
        if (_onItsWay)
          const Text('El guarda tomó la foto, pero todavía no ha llegado de su teléfono.',
              style: TextStyle(color: AppColors.muted))
        else if (_url != null)
          GestureDetector(
            onTap: () => showDialog<void>(
              context: context,
              builder: (ctx) => Dialog(
                insetPadding: const EdgeInsets.all(12),
                child: InteractiveViewer(child: Image.network(_url!, fit: BoxFit.contain)),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.network(_url!, height: 160, width: 120, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Text('No se pudo abrir la foto.')),
            ),
          ),
      ]),
    );
  }
}
