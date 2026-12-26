import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../panic/emergency_calls.dart' show callNumber;
import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../sites/alert_chat.dart' show openAlertChat;
import '../supervisor/shift_cover.dart' show showCoverDialog;
import 'admin_ui.dart' show Panel, toast;
import '../../util/clock.dart';
import '../../util/server_error.dart';

/// "Puesto sin guarda" después de una entrega: el guarda saliente ya se fue, así que lo principal es
/// el relevo que debía llegar y el supervisor del sitio (llamada y conversación) o cubrir el turno.
class ReliefContacts extends StatefulWidget {
  const ReliefContacts({super.key, required this.alertId, required this.title, required this.site, this.onChanged, this.coverState});
  /// Si alguien ya va a cubrir (en_camino / cubierto) lo urgente deja de ser "Contactar ahora".
  final String? coverState;
  final String alertId;
  final String title;
  final String site;
  final VoidCallback? onChanged;

  @override
  State<ReliefContacts> createState() => _ReliefContactsState();
}

class _ReliefContactsState extends State<ReliefContacts> {
  Map<String, dynamic>? _data;
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('alert_contacts', params: {'p_alert_id': widget.alertId});
      if (!mounted) return;
      setState(() {
        _data = Map<String, dynamic>.from(r as Map);
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  static String _hm(String? iso) {
    final d = DateTime.tryParse(iso ?? '')?.toLocal();
    if (d == null) return '';
    return timeOf(d);
  }

  List<Map<String, dynamic>> _list(String k) =>
      [for (final x in (_data?[k] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];

  Future<void> _chatWith(Map<String, dynamic> g) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('alert_contact_guard', params: {'p_alert_id': widget.alertId, 'p_guard': g['id']});
      if (!mounted) return;
      await openAlertChat(context, widget.alertId,
          title: widget.title, site: widget.site, onChanged: widget.onChanged);
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, serverText(e, 'No se pudo abrir la conversación. Intente de nuevo.'));
    } catch (_) {
      if (mounted) toast(context, 'No se pudo abrir la conversación. Revise su conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cover(Map<String, dynamic> g) async {
    final ok = await showCoverDialog(context,
        shiftId: g['shift_id'] as String,
        guardName: '${g['name']}');
    if (ok) {
      widget.onChanged?.call();
      await _load();
    }
  }

  Widget _person(Map<String, dynamic> p, {String? sub, List<Widget> extra = const []}) {
    final phone = (p['phone'] as String?)?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${p['name']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
        if (sub != null) Text(sub, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (phone.isNotEmpty)
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => callNumber(phone),
              icon: const Icon(Icons.call_rounded, size: 18),
              label: const Text('Llamar'),
            )
          else
            const Text('Sin teléfono registrado', style: TextStyle(color: AppColors.muted, fontSize: 13)),
          ...extra,
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Que no se pudieran leer no puede pasar por "no hay a quién llamar".
    return LoadGate.card(load: _state, what: 'a quién llamar', onRetry: _load, builder: _contacts);
  }

  Widget _contacts(BuildContext context) {
    final good = LoadScope.of(context);
    final due = _list('due');
    final sups = _list('supervisors');
    final covering = widget.coverState == 'en_camino' || widget.coverState == 'cubierto';
    return Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(covering ? 'Otros contactos' : 'Contactar ahora',
            style: TextStyle(fontSize: covering ? 14 : 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
            covering
                ? 'Ya hay alguien cubriendo el puesto. Estos contactos son por si algo cambia.'
                : 'El guarda que entregó ya se fue. Llame a quien debía llegar y al supervisor, o cubra el turno.',
            style: const TextStyle(color: AppColors.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (!covering)
          const Text('Debía llegar', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.danger)),
        if (due.isEmpty && !covering && good)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: NoneText('No hay un guarda programado que deba llegar ahora. Llame al supervisor o mande a alguien.'),
          ),
        for (final g in (covering ? const <Map<String, dynamic>>[] : due))
          _person(g,
              sub: 'Entraba a las ${_hm('${g['starts_at']}')} · ${g['state'] == 'ausente' ? 'ausente' : 'aún no inicia turno'}',
              extra: [
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: _busy ? null : () => _chatWith(g),
                  icon: const Icon(Icons.forum_rounded, size: 18),
                  label: const Text('Conversación'),
                ),
                // Si ese turno se puede cubrir lo dice el servidor (`private.shift_cover_refusal`), no la hora de este teléfono.
                if (g['can_cover'] == true)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => _cover(g),
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('Cubrir turno'),
                  ),
              ]),
        if (!covering) const Divider(height: 24) else const SizedBox(height: 10),
        const Text('Supervisor del sitio', style: TextStyle(fontWeight: FontWeight.w800)),
        if (sups.isEmpty && good)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('Este sitio no tiene supervisor asignado.', style: TextStyle(color: AppColors.muted)),
          ),
        for (final s in sups)
          _person(s,
              sub: s['last_activity_at'] == null
                  ? 'Todavía no ha usado la app'
                  : 'Última actividad: ${_hm('${s['last_activity_at']}')}',
              extra: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: () => openAlertChat(context, widget.alertId,
                      title: widget.title, site: widget.site, onChanged: widget.onChanged),
                  icon: const Icon(Icons.forum_outlined, size: 18),
                  label: const Text('Conversación del caso'),
                ),
              ]),
      ]),
    );
  }
}
