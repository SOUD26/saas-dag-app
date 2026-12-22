import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../entry_qr/entry_qr.dart';
import '../../supabase.dart';
import '../../theme.dart';
import '../../util/clock.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, toast;
import '../admin/shift_entry_scans.dart';
import 'patrol_print.dart';
import 'site_data.dart' show siteDbError;

/// "QR de la entrada" de un sitio sin GPS (contrato de turnos R18): el administrador lo crea, lo imprime y lo cambia. El
/// supervisor nunca lo ve, porque también cubre turnos. En un sitio con alerta por GPS no aparece. Quien llega a cubrir o inicia turno lo escanea con la app.
class SiteEntryQrCard extends StatefulWidget {
  const SiteEntryQrCard({super.key, required this.siteId, required this.siteName});
  final String siteId;
  final String siteName;

  @override
  State<SiteEntryQrCard> createState() => _SiteEntryQrCardState();
}

class _SiteEntryQrCardState extends State<SiteEntryQrCard> {
  Map<String, dynamic> _d = const {};
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('site_entry_qr', params: {'p_site': widget.siteId});
      if (!mounted) return;
      setState(() {
        _d = Map<String, dynamic>.from(r as Map);
        _state.ok();
      });
    } catch (e) {
      debugPrint('QR de la entrada: no se pudo cargar ($e)');
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _create({required bool change}) async {
    if (change) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('¿Cambiar el QR de la entrada?'),
          content: const Text('El QR impreso deja de servir en este momento. Imprima el nuevo y péguelo hoy mismo: mientras tanto, '
              'quien llegue tendrá que tomar una foto de la entrada y a usted le llegará un aviso.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Cambiar')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await supabase.rpc('site_entry_qr_new', params: {'p_site': widget.siteId});
      if (mounted) toast(context, change ? 'QR cambiado. Imprima el nuevo.' : 'QR creado. Imprímalo y péguelo en la entrada.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, siteDbError(e));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _print(String code) async {
    final ok = await printQrSheet(
        widget.siteName,
        [
          QrSheetItem('Entrada', entryPayload(code), instructions: 'Al llegar, escanee este código con la app SaaS-DAG.'),
        ],
        title: 'QR de la entrada');
    if (!ok && mounted) toast(context, 'No se pudo abrir la hoja. Permita las ventanas emergentes e intente otra vez.');
  }

  @override
  Widget build(BuildContext context) {
    if (!_state.failed && _d['without_gps'] != true) return const SizedBox.shrink(); // solo en sitios sin GPS
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.qr_code_2_rounded, color: AppColors.navy),
          SizedBox(width: 8),
          Expanded(child: Text('QR de la entrada', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800))),
        ]),
        const SizedBox(height: 4),
        const Text('Para sitios donde el GPS no funciona, como un sótano o un túnel. Quien llega a cubrir o a iniciar turno lo '
            'escanea con la app.', style: TextStyle(fontSize: 13, color: AppColors.muted)),
        const SizedBox(height: 10),
        LoadGate.card(load: _state, onRetry: _load, builder: (_) => EditLock(child: _body())),
      ]),
    );
  }

  Widget _body() {
    final code = _d['code'] as String?;
    final at = DateTime.tryParse('${_d['created_at']}')?.toLocal();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (code == null)
        const NoneText('Todavía no hay QR: hoy la llegada se marca con el botón de la app, sin prueba de que la persona está en el sitio.')
      else ...[
        Center(child: QrImageView(data: entryPayload(code), size: 180, backgroundColor: Colors.white)),
        const SizedBox(height: 6),
        Text('Creado el ${at == null ? '' : fmtDayTime(at)}${_d['by'] == null ? '' : ' por ${_d['by']}'}.',
            style: const TextStyle(fontSize: 13, color: AppColors.muted)),
        const SizedBox(height: 6),
        const Text('Péguelo donde solo se pueda escanear estando en el sitio. No mande fotos de este código: quien tenga una podría '
            'marcar desde otro lugar. Si sospecha, cámbielo.', style: TextStyle(fontSize: 13)),
      ],
      if (_d['outside_on'] == true) ...[
        const SizedBox(height: 8),
        const Text('«Guarda fuera del puesto» sigue encendida aquí. Si el teléfono da una ubicación lejana por falta de señal, no '
            'podrá marcar ni con el QR: apáguela también en «Tiempos de alertas».',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
      ],
      const SizedBox(height: 12),
      if (code == null)
        FilledButton.icon(
            onPressed: _busy ? null : () => _create(change: false), icon: const Icon(Icons.qr_code_2_rounded), label: const Text('Crear QR'))
      else ...[
        if (qrPrintSupported)
          FilledButton.icon(onPressed: () => _print(code), icon: const Icon(Icons.print_outlined), label: const Text('Imprimir'))
        else
          const Text('Para imprimirlo, abra esta ficha en la web.', style: TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _busy ? null : () => _create(change: true), child: const Text('Cambiar QR')),
        ShiftEntryScans.ofSite(siteId: widget.siteId),
      ],
    ]);
  }
}
