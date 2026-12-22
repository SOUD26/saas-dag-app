import 'package:flutter/material.dart';

import '../../supabase.dart';
import '../../theme.dart';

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
  String? _problem;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? path;
    try {
      final e = await supabase
          .from('shift_events')
          .select('source_id')
          .eq('shift_id', widget.shiftId)
          .eq('event', 'arrival')
          .eq('via', 'app')
          .order('happened_at')
          .limit(1)
          .maybeSingle();
      if (e?['source_id'] == null) return;
      final v = await supabase.from('shift_verifications').select('photo_path').eq('id', e!['source_id'] as String).maybeSingle();
      path = v?['photo_path'] as String?;
      if (path == null) return;
      final url = await supabase.storage.from('incident_photos').createSignedUrl(path, 3600);
      if (mounted) setState(() => _url = url);
    } catch (_) {
      if (!mounted) return;
      setState(() => _problem = path == null
          ? 'No se pudo revisar si hay foto. Revise su conexión.'
          : 'El guarda tomó la foto, pero todavía no ha llegado de su teléfono.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_url == null && _problem == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Foto al confirmar el turno', style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        if (_url == null)
          Text(_problem!, style: const TextStyle(color: AppColors.muted))
        else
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
