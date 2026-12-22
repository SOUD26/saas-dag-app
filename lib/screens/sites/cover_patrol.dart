import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FileOptions, PostgrestException, StorageException;

import '../../place.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, toast, kOk;
import '../guard/guard_patrol.dart' show PatrolScanPage;
import '../guard/patrol_code.dart';
import '../guard/readers.dart' show newId;
import 'site_data.dart' show kOrange;

/// Ronda QR de quien CUBRE un puesto con su usuario (p. ej. el supervisor), en la ficha del sitio.
/// Decisión de Isaac 2026-12-15: el supervisor que cubre un puesto también hace su ronda.
/// Solo aparece si el servidor le entrega una ronda (patrol_guard_state); si no cubre nada, no se ve.
/// A diferencia del APK del guarda, aquí se envía directo (necesita señal). Si el sitio usa rondas con foto, cada
/// punto lleva su botón "Foto" (cámara, sin galería); la foto sube directo a patrol_photos y se registra.
class CoverPatrolCard extends StatefulWidget {
  const CoverPatrolCard({super.key, required this.siteId, this.testRound});
  final String siteId;

  /// Ronda de prueba (sin servidor) para la prueba de diseño.
  @visibleForTesting
  final Map<String, dynamic>? testRound;

  @override
  State<CoverPatrolCard> createState() => _CoverPatrolCardState();
}

class _CoverPatrolCardState extends State<CoverPatrolCard> {
  Map<String, dynamic>? _round;
  final LoadState _state = LoadState();
  bool _busy = false;
  String _method = 'qr';
  String? _prefix;

  @override
  void initState() {
    super.initState();
    if (widget.testRound != null) {
      _round = widget.testRound;
      return;
    }
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('patrol_guard_state', params: {'p_site': widget.siteId});
      final m = Map<String, dynamic>.from(r as Map);
      final round = m['round'];
      if (mounted) {
        setState(() {
          _round = round is Map ? Map<String, dynamic>.from(round) : null;
          _method = m['method'] == 'photo' ? 'photo' : 'qr';
          _prefix = m['photo_prefix'] as String?;
          _state.ok();
        });
      }
    } on PostgrestException catch (e) {
      // No cubre ningún puesto de este sitio: no le toca ronda.
      if (!mounted) return;
      setState(() {
        if (e.code != '42501') return _state.fail();
        _round = null;
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  List<Map> get _points => ((_round?['points'] as List?) ?? const []).cast<Map>();

  Future<void> _scan() async {
    if (_busy || _round == null) return;
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const PatrolScanPage()));
    if (raw == null || !mounted) return;
    final code = patrolCodeFrom(raw);
    final h = code == null ? null : patrolHash(code);
    final hit = h == null ? null : _points.where((p) => p['h'] == h).firstOrNull;
    if (hit == null) {
      final other = h == null ? null : ((_round!['others'] as List?) ?? const []).cast<Map>().where((o) => o['h'] == h).firstOrNull;
      toast(context, other != null ? 'Ese punto es de ${other['post']}: no es de esta ronda.' : 'Ese QR no es de esta ronda.');
      return;
    }
    if (hit['done'] == true) {
      toast(context, 'Ese punto ya está hecho.');
      return;
    }
    setState(() => _busy = true);
    try {
      final pos = await readPlace(limit: const Duration(seconds: 10));
      final res = await supabase.rpc('patrol_scan', params: {
        'p_id': newId(),
        'p_code': code,
        'p_lat': pos.lat,
        'p_lng': pos.lng,
        'p_accuracy_m': pos.accuracyM,
        'p_is_mocked': pos.mocked,
        'p_happened_at': DateTime.now().toUtc().toIso8601String(),
      });
      if (!mounted) return;
      final m = Map<String, dynamic>.from(res as Map);
      toast(
          context,
          m['rejected'] == true
              ? 'No contó: estaba a ${m['distance_m']} m del punto (máximo ${m['limit_m']} m).'
              : (m['done'] == true ? '¡Ronda completa!' : 'Punto hecho: ${hit['name']}'));
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo enviar. Revise la señal e intente otra vez.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _photo(Map p) async {
    final prefix = _prefix;
    if (_busy || _round == null || prefix == null) return;
    XFile? x;
    try {
      x = await ImagePicker().pickImage(
          source: ImageSource.camera, maxWidth: 1280, imageQuality: 60, preferredCameraDevice: CameraDevice.rear);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo abrir la cámara.');
      return;
    }
    if (x == null || !mounted) return;
    final takenAt = DateTime.now().toUtc();
    setState(() => _busy = true);
    try {
      final pos = await readPlace(limit: const Duration(seconds: 10));
      final id = newId();
      final bytes = await x.readAsBytes();
      try {
        await supabase.storage
            .from('patrol_photos')
            .uploadBinary('$prefix/$id.jpg', bytes, fileOptions: const FileOptions(contentType: 'image/jpeg'));
      } on StorageException catch (e) {
        if (mounted) toast(context, 'La foto no se pudo subir: ${e.message}');
        return;
      }
      final res = await supabase.rpc('patrol_photo', params: {
        'p_id': id,
        'p_point': p['id'],
        'p_lat': pos.lat,
        'p_lng': pos.lng,
        'p_accuracy_m': pos.accuracyM,
        'p_is_mocked': pos.mocked,
        'p_happened_at': takenAt.toIso8601String(),
      });
      if (!mounted) return;
      final m = Map<String, dynamic>.from(res as Map);
      toast(
          context,
          m['rejected'] == true
              ? 'No contó: estaba a ${m['distance_m']} m del punto (máximo ${m['limit_m']} m).'
              : (m['done'] == true ? '¡Ronda completa!' : 'Punto hecho: ${p['name']}'));
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo enviar. Revise la señal e intente otra vez.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _round;
    if (_state.failed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(children: [
          StaleStrip.card(since: _state.at, what: 'ronda que le toca', onRetry: _load),
          if (r != null) _card(r),
        ]),
      );
    }
    return r == null ? const SizedBox.shrink() : _card(r);
  }

  Widget _card(Map<String, dynamic> r) {
    final photo = _method == 'photo';
    final points = _points;
    final done = points.where((p) => p['done'] == true).length;
    final exp = DateTime.tryParse(r['expires_at'] as String? ?? '');
    final left = exp == null ? 0 : (exp.difference(DateTime.now().toUtc()).inSeconds / 60).ceil();
    final late = left <= 0;
    final color = late ? AppColors.danger : AppColors.navy;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.qr_code_scanner_rounded, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                ['Ronda que le toca', if (r['post_name'] is String) '· ${r['post_name']}'].join(' '),
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: color),
              ),
            ),
            Text('$done de ${points.length}', style: TextStyle(fontWeight: FontWeight.w800, color: color)),
          ]),
          Text(late ? 'Ya pasó el plazo. Termínela ya.' : (left == 1 ? 'Queda 1 minuto' : 'Quedan $left minutos'),
              style: TextStyle(color: late ? AppColors.danger : AppColors.muted)),
          const SizedBox(height: 4),
          for (final p in points)
            Row(children: [
              Icon(p['done'] == true ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                  size: 20, color: p['done'] == true ? kOk : kOrange),
              const SizedBox(width: 8),
              Expanded(child: Text(p['name'] as String? ?? '')),
              if (photo && p['done'] != true)
                TextButton.icon(
                  onPressed: _busy ? null : () => _photo(p),
                  icon: const Icon(Icons.photo_camera_rounded),
                  label: const Text('Foto'),
                ),
            ]),
          const SizedBox(height: 8),
          if (!photo)
            FilledButton.icon(
              onPressed: _busy ? null : _scan,
              icon: const Icon(Icons.qr_code_scanner_rounded),
              label: Text(_busy ? 'Enviando…' : 'Escanear un punto'),
            ),
        ]),
      ),
    );
  }
}
