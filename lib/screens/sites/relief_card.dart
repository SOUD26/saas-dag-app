import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../../supabase.dart';
import '../../theme.dart';
import '../../widgets/load_state.dart';
import '../admin/admin_ui.dart' show Panel, toast;
import '../supervisor/shift_cover.dart' show confirmReplaceOnWay, coverOnWay, coverReplaceLabel, coverSomeoneOnWay;
import '../../util/clock.dart';

String _two(int n) => n.toString().padLeft(2, '0');
String _hm(String? iso) {
  if (iso == null) return '—';
  final d = DateTime.parse(iso).toLocal();
  return '${_two(d.day)}/${_two(d.month)} ${timeOf(d)}';
}

/// Quiénes van en camino a un puesto, en una frase: "Pedro ya va en camino a cubrir." o "Sahir y Juan ya van en camino a
/// cubrir.". Son TODOS los que van (`going` de `relief_status`), no solo a quien habría que cambiar: con un solo nombre
/// en un puesto de dos parecía que faltaba mandar a otro (Isaac, 23 dic). Quien ya pasó su hora va en su propia frase
/// ("Sahir dijo que iba y no llegó a su hora."): decir de él "ya va en camino" sonaba contradictorio.
/// null = no va nadie. Con un servidor anterior (sin `going`) vale el nombre de `on_way`.
String? coverGoingText(Map<String, dynamic> r) {
  final onTime = <String>[];
  final late = <String>[];
  if (r['going'] is List) {
    for (final g in r['going'] as List) {
      if (g is Map) (g['late'] == true ? late : onTime).add('${g['name'] ?? 'Alguien'}');
    }
  }
  if (onTime.isEmpty && late.isEmpty) {
    final onWay = coverOnWay(r);
    if (onWay == null) return null;
    onTime.add((onWay['name'] as String?) ?? 'Alguien');
  }
  String names(List<String> l) => l.length == 1 ? l.first : '${l.sublist(0, l.length - 1).join(', ')} y ${l.last}';
  return [
    if (onTime.isNotEmpty) '${names(onTime)} ya ${onTime.length == 1 ? 'va' : 'van'} en camino a cubrir.',
    if (late.isNotEmpty) '${names(late)} ${late.length == 1 ? 'dijo que iba y no llegó' : 'dijeron que iban y no llegaron'} a su hora.',
  ].join(' ');
}

/// "El relevo no llegó": aparece en la ficha del sitio solo cuando hay un puesto esperando relevo
/// o alguien cubriendo. El supervisor (o el admin) decide: que siga el mismo guarda o cubrir él.
class ReliefSiteCard extends StatefulWidget {
  const ReliefSiteCard({super.key, required this.siteId});
  final String siteId;

  @override
  State<ReliefSiteCard> createState() => _ReliefSiteCardState();
}

class _ReliefSiteCardState extends State<ReliefSiteCard> {
  List<Map<String, dynamic>> _rows = [];
  final LoadState _state = LoadState();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await supabase.rpc('relief_status', params: {'p_site': widget.siteId});
      if (!mounted) return;
      setState(() {
        _rows = [for (final x in (r as List<dynamic>)) Map<String, dynamic>.from(x as Map)];
        _state.ok();
      });
    } catch (_) {
      if (mounted) setState(_state.fail);
    }
  }

  Future<void> _ack(String postId) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc('relief_ack', params: {'p_post': postId});
      if (mounted) toast(context, 'Anotado en la bitácora. El guarda ya sabe que lo viste.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// [onWay] = quién va ya en camino a ese puesto: entonces "cubrir" es reemplazarlo y se confirma con su nombre.
  Future<void> _decide(String postId, String mode, {String? onWay}) async {
    final ok = onWay != null
        ? await confirmReplaceOnWay(context, '$onWay ya va en camino.')
        : await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(mode == 'stay' ? '¿Que siga el mismo guarda?' : '¿Vas a cubrir el puesto?'),
        content: Text(mode == 'stay'
            ? 'El guarda sigue en el puesto hasta que llegue el relevo. El tiempo queda registrado a su nombre.'
            : 'Quedas en camino. Tu llegada se marca sola al entrar al sitio: desde ahí cuentas como el guarda del puesto, hasta que llegue el relevo o toques "Me voy".'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancelar')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Confirmar')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      try {
        await supabase.rpc('relief_decide', params: {'p_post': postId, 'p_mode': mode, 'p_replace': onWay != null});
      } on PostgrestException catch (e) {
        // Mientras decidía, otra persona mandó a alguien: se le dice quién va y, si puede cambiarlo, se le pregunta.
        if (!coverSomeoneOnWay(e) || e.hint != 'replace' || !mounted) rethrow;
        if (!await confirmReplaceOnWay(context, e.message)) return;
        await supabase.rpc('relief_decide', params: {'p_post': postId, 'p_mode': mode, 'p_replace': true});
      }
      if (mounted) toast(context, 'Listo. El guarda ya lo ve en su teléfono.');
      await _load();
    } on PostgrestException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'No se pudo guardar. Revisa tu conexión.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Sin la tarjeta no hay relevo pendiente; si no se pudo saber, se dice.
    final strip = StaleStrip.card(since: _state.at, what: 'relevo pendiente', onRetry: _load);
    if (_rows.isEmpty) {
      return _state.failed ? Padding(padding: const EdgeInsets.only(bottom: 14), child: strip) : const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Row(children: [
              Icon(Icons.people_alt_rounded, color: AppColors.danger),
              SizedBox(width: 8),
              Expanded(
                child: Text('Relevo pendiente', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              ),
            ]),
            if (_state.failed) strip,
            for (final r in _rows) _post(r),
          ],
        ),
      ),
    );
  }

  Widget _post(Map<String, dynamic> r) {
    final cov = r['coverage'] is Map ? Map<String, dynamic>.from(r['coverage'] as Map) : null;
    final supervisorCovers = cov?['kind'] == 'supervisor';
    final decided = cov?['decided'] == true;
    final acked = cov?['acked_name'] as String?;
    // Alguien ya va en camino a este puesto (lo mandaron desde la alerta o la ficha): no se ofrece cubrir encima.
    final onWay = coverOnWay(r);
    final going = coverGoingText(r);
    final String status;
    if (supervisorCovers) {
      status = '${cov?['covering_name'] ?? 'El supervisor'} dijo que cubre (${_hm(cov?['started_at'] as String?)}). Cuenta cuando llega al sitio.';
    } else if (decided) {
      status = '${r['guard_name'] ?? 'El guarda'} sigue en el puesto (decidido).';
    } else {
      status = '${r['guard_name'] ?? 'El guarda'} sigue en el puesto. Falta decidir.';
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r['post_name'] as String? ?? 'Puesto', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (r['expected_at'] != null)
            Text('${r['missing_name'] ?? 'Nadie programado'} debía llegar el ${_hm(r['expected_at'] as String?)}.',
                style: const TextStyle(color: AppColors.muted)),
          Text(status, style: TextStyle(color: decided || supervisorCovers ? AppColors.muted : AppColors.danger)),
          // Todos los que van. Si el único que va es el supervisor de la línea de arriba, no se repite.
          if (going != null && !(supervisorCovers && going == '${cov?['covering_name']} ya va en camino a cubrir.'))
            Text(going, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (acked != null)
            Text('Visto por $acked (anotado en la bitácora).', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          if (!supervisorCovers)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                if (acked == null && !decided)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => _ack(r['post_id'] as String),
                    child: const Text('Entendido'),
                  ),
                if (!decided && r['guard_name'] != null)
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => _decide(r['post_id'] as String, 'stay'),
                    child: const Text('Que siga el mismo guarda'),
                  ),
                // Solo con una alerta de que al puesto le falta gente (contrato de turnos R17). Antes, se decide si sigue el mismo.
                if (r['can_cover'] != false && onWay != null && onWay['can_replace'] == true && onWay['mine'] != true)
                  TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => _decide(r['post_id'] as String, 'supervisor', onWay: (onWay['name'] as String?) ?? 'Alguien'),
                    child: const Text(coverReplaceLabel),
                  ),
                if (r['can_cover'] != false && onWay == null)
                  FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => _decide(r['post_id'] as String, 'supervisor'),
                    child: const Text('Voy a cubrir yo'),
                  ),
              ]),
            ),
        ],
      ),
    );
  }
}
