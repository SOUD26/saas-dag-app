import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../errors/error_reporter.dart';
import '../push/native_alarm.dart';
import '../screens/sites/site_location.dart' show LocationButton;
import 'panic_page.dart';
import 'panic_screens.dart';
import '../supabase.dart';
import 'panic_answer.dart';

/// "Voy" de un compañero del mismo sitio cuando suena el pánico de otro guarda.
/// Avisa al servidor (queda en el historial del caso y lo ven supervisor, monitoreo y administración), pero NO detiene
/// ni pausa nada: la escalera sigue igual. Sin señal queda en el teléfono y se reintenta solo (hasta 30 min).
class PanicVoy {
  static const _key = 'panic_voy_v1';
  static Timer? _timer;
  static bool _busy = false;

  /// Resultado de decir "Voy": `ok` true (registrado), `queued` (sin señal; se enviará solo) o `message` si el servidor lo rechazó.
  static Future<({bool ok, bool queued, String? message, Map<String, dynamic>? data})> say(String eventId) async {
    try {
      final m = await _send(eventId);
      return (ok: m['ok'] == true, queued: false, message: m['message'] as String?, data: m);
    } catch (e, st) {
      if (PanicAnswer.read(e) == PanicStep.refused) {
        ErrorReporter.report(e, st, area: 'panico-voy');
        return (ok: false, queued: false, message: 'No se pudo registrar su "Voy". Llame a su compañero y a su supervisor.', data: null);
      }
      await _enqueue(eventId);
      return (ok: false, queued: true, message: null, data: null);
    }
  }

  /// Se lo dice al servidor. Con su respuesta (quedó, o el pánico ya se cerró) se calla la sirena de este teléfono:
  /// abrir la app no la calla.
  static Future<Map<String, dynamic>> _send(String eventId) async {
    final r = await supabase.rpc('panic_coming', params: {'p_id': eventId}).timeout(const Duration(seconds: 8));
    unawaited(NativeAlarm.stopAll());
    return Map<String, dynamic>.from(r as Map);
  }

  static Future<List<Map<String, dynamic>>> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return [for (final x in (jsonDecode(p.getString(_key) ?? '[]') as List)) Map<String, dynamic>.from(x as Map)];
    } catch (_) {
      return [];
    }
  }

  static Future<void> _save(List<Map<String, dynamic>> l) async =>
      (await SharedPreferences.getInstance()).setString(_key, jsonEncode(l));

  static Future<void> _enqueue(String id) async {
    final l = await _load();
    if (!l.any((e) => e['id'] == id)) l.add({'id': id, 'at': DateTime.now().toUtc().toIso8601String()});
    await _save(l);
    _ensureTimer();
  }

  /// Al abrir la pantalla: lo que quedó pendiente se reintenta.
  static Future<void> resume() async {
    if ((await _load()).isNotEmpty) _ensureTimer();
  }

  static void _ensureTimer() => _timer ??= Timer.periodic(const Duration(seconds: 10), (_) => _flush());

  static Future<void> _flush() async {
    if (_busy) return;
    _busy = true;
    try {
      final l = await _load();
      if (l.isEmpty) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      final keep = <Map<String, dynamic>>[];
      var offline = false;
      for (final e in l) {
        final at = DateTime.tryParse('${e['at']}') ?? DateTime.now();
        if (DateTime.now().toUtc().difference(at.toUtc()) > const Duration(minutes: 30)) continue; // ya pasó mucho: se suelta
        if (offline) {
          keep.add(e);
          continue;
        }
        try {
          await _send('${e['id']}');
        } catch (err) {
          final step = PanicAnswer.read(err);
          if (step == PanicStep.refused) continue; // ya no está de turno: reintentar no sirve
          offline = step != PanicStep.failed; // la base contestó con error: el siguiente puede entrar
          keep.add(e);
        }
      }
      await _save(keep);
      if (keep.isEmpty) {
        _timer?.cancel();
        _timer = null;
      }
    } finally {
      _busy = false;
    }
  }

  /// Pantalla de confirmación: a quién va, dónde y cómo llamarlo. [info] viene de la alarma (nombre, puesto, ubicación).
  static Future<void> showConfirmation(
    BuildContext context, {
    required ({bool ok, bool queued, String? message, Map<String, dynamic>? data}) result,
    required Map<String, dynamic> info,
  }) {
    final d = result.data ?? info;
    final name = (d['sender_name'] as String?)?.trim().isNotEmpty == true ? d['sender_name'] as String : 'su compañero';
    final post = (d['post_name'] as String?) ?? '';
    final phone = (d['sender_phone'] as String?) ?? (d['phone'] as String?) ?? '';
    final lat = double.tryParse('${d['lat'] ?? ''}');
    final lng = double.tryParse('${d['lng'] ?? ''}');
    final failed = !result.ok && !result.queued;
    final title = failed ? 'No se registró' : 'Va en camino';
    final sub = failed
        ? (result.message ?? 'No se pudo registrar su "Voy".')
        : result.queued
            ? 'Todavía no está registrado: su "Voy" quedó guardado y se manda solo. La sirena se calla cuando quede. Si puede, llame.'
            : 'Su supervisor y la central ya saben que va. El aviso a ellos NO se detiene.';
    return showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => AlertDialog(
        title: Text(title,
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: failed ? PanicTone.red.fill : Colors.green.shade800)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('$name${post.isNotEmpty ? ' · puesto $post' : ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(sub, style: const TextStyle(fontSize: 17)),
              if (lat != null && lng != null) ...[
                const SizedBox(height: 14),
                const Text('Última ubicación conocida', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                LocationButton(lat: lat, lng: lng, big: true),
              ],
              if (phone.isNotEmpty) ...[
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                  onPressed: () async {
                    try {
                      await launchUrl(Uri(scheme: 'tel', path: phone));
                    } catch (_) {}
                  },
                  icon: const Icon(Icons.call_rounded),
                  label: Text('LLAMAR A ${name.split(' ').first.toUpperCase()}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ],
            ],
          ),
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Entendido'))],
      ),
    );
  }
}
