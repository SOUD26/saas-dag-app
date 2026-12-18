import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../supabase.dart';
import 'guard_ui.dart';
import 'readers.dart' show newId;

/// Identificador de ESTA instalación de la app. Se crea una vez y se guarda en el teléfono; el administrador
/// registra ese identificador con su nombre. Si borran los datos de la app o la reinstalan, el teléfono pide registro otra vez.
class PhoneId {
  static const _key = 'phone_key1';
  static String? _cached;

  static Future<String> get() async {
    final c = _cached;
    if (c != null) return c;
    final p = await SharedPreferences.getInstance();
    var v = p.getString(_key);
    if (v == null) {
      v = newId();
      await p.setString(_key, v);
    }
    return _cached = v;
  }
}

/// Estado de este teléfono frente a la empresa del guarda.
class PhoneState {
  const PhoneState({required this.required, required this.status});
  final bool required; // la empresa exige teléfonos registrados para iniciar turno
  final String? status; // null (desconocido) | 'pending' | 'approved' | 'revoked'

  /// Puede iniciar turno aquí.
  bool get canStart => !required || status == 'approved';

  static PhoneState fromJson(Map<String, dynamic> j) =>
      PhoneState(required: j['required'] == true, status: j['status'] as String?);
}

/// Pregunta al servidor. Sin señal o ante cualquier falla devuelve null y NUNCA se bloquea (regla de la app:
/// un fallo del sistema no deja sin turno al guarda; el servidor tampoco rechaza lo que llega atrasado).
Future<PhoneState?> checkPhone({String? siteId}) async {
  try {
    final key = await PhoneId.get();
    // Con el sitio, el servidor aplica la regla del sitio (heredar de la empresa / permitir / solo registrados).
    final r = await supabase
        .rpc('phone_check', params: {'p_phone_key': key, if (siteId != null) 'p_site': siteId})
        .timeout(const Duration(seconds: 6));
    if (r is Map) return PhoneState.fromJson(Map<String, dynamic>.from(r));
  } catch (_) {}
  return null;
}

/// Antes de iniciar turno. true = puede seguir. Si la empresa exige teléfonos registrados y este no lo está,
/// explica qué pasa y deja pedir el registro. Solo el inicio de turno; nunca pánico, login ni cierre de sesión.
Future<bool> ensurePhoneAllowed(BuildContext context, {String? siteId}) async {
  final st = await checkPhone(siteId: siteId);
  if (st == null || st.canStart) return true;
  if (!context.mounted) return false;
  if (st.status == 'pending') {
    await showDone(context,
        title: 'Esperando a su administrador',
        sub: 'Ya pidió el registro de este teléfono. Cuando su administrador lo apruebe, vuelva aquí y vuelva a intentarlo.',
        color: gOrange,
        icon: Icons.hourglass_top_rounded);
    return false;
  }
  final ask = await showDialog<bool>(
    context: context,
    builder: (ctx) => guardFrame(
      ctx,
      AlertDialog(
        title: const Text('Este teléfono no está registrado'),
        content: const Text('Este sitio solo permite iniciar turno o recibir el puesto desde teléfonos registrados. '
            'Pida el registro y su administrador lo aprueba. Mientras tanto, si hay una emergencia, el botón de pánico sigue funcionando.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ahora no')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Pedir registro')),
        ],
      ),
    ),
  );
  if (ask != true || !context.mounted) return false;
  try {
    final key = await PhoneId.get();
    await supabase.rpc('phone_request', params: {'p_phone_key': key}).timeout(const Duration(seconds: 8));
    if (context.mounted) {
      await showDone(context,
          title: 'Pedido enviado',
          sub: 'Avise a su administrador para que apruebe este teléfono. Después vuelva aquí y vuelva a intentarlo.',
          icon: Icons.send_rounded);
    }
  } catch (_) {
    if (context.mounted) {
      await showDone(context,
          title: 'No se pudo enviar el pedido',
          sub: 'Revise su conexión e intente de nuevo.',
          color: gOrange,
          icon: Icons.wifi_off_rounded);
    }
  }
  return false;
}
