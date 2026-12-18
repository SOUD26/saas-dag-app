// Teléfonos con código de país según el país de la empresa (tabla countries: dial_code y phone_digits).
// Se escribe el número local (8 dígitos) o completo con "+"; se GUARDA siempre con "+código".
// Los números viejos (8 dígitos sin código) se siguen leyendo y marcando igual; no se tocó la base.
import '../panic/emergency_calls.dart' show EmergencyRules;
import '../supabase.dart';

String _digits(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

class PhoneRules {
  const PhoneRules(this.dial, this.digits);
  final String dial; // 502
  final int digits; // 8

  /// Reglas de la empresa con la que se está trabajando. Guatemala mientras no se sepa otra cosa.
  static PhoneRules current = const PhoneRules('502', 8);

  static PhoneRules? _from(Map? m) {
    final d = m?['dial_code'] as String?;
    final n = (m?['phone_digits'] as num?)?.toInt();
    return d == null || n == null ? null : PhoneRules(d, n);
  }

  /// Reglas del país de la empresa de quien entró (guarda, supervisor, administrador).
  static Future<void> loadMine() async {
    try {
      final r = await supabase.rpc('my_country').timeout(const Duration(seconds: 6));
      final x = _from(r is Map ? r : null);
      if (x != null) current = x;
      if (r is Map) await EmergencyRules.apply(r['emergency_numbers']);
    } catch (_) {}
  }

  /// Reglas de un país (para el formulario de empresa nueva del súper admin).
  static Future<PhoneRules?> forCountry(String code) async {
    try {
      final r = await supabase.from('countries').select('dial_code, phone_digits').eq('code', code).maybeSingle();
      return _from(r);
    } catch (_) {
      return null;
    }
  }

  /// El súper admin cambia de empresa: se usan las reglas del país de esa empresa.
  static String? _loadedFor;
  static Future<void> loadForCompany(String companyId) async {
    if (_loadedFor == companyId) return;
    try {
      final r = await supabase.from('companies').select('countries(dial_code, phone_digits)').eq('id', companyId).maybeSingle();
      final x = _from(r?['countries'] as Map?);
      if (x != null) {
        current = x;
        _loadedFor = companyId;
      }
    } catch (_) {}
  }

  /// null = está bien (vacío también, salvo [required]).
  String? check(String raw, {bool required = false}) {
    final t = raw.trim();
    if (t.isEmpty) return required ? 'Escribe el teléfono.' : null;
    final n = _digits(t);
    if (t.startsWith('+')) return n.length >= 8 && n.length <= 15 ? null : 'Revisa el número con su código de país.';
    return n.length == digits ? null : 'El teléfono tiene $digits dígitos (el +$dial se agrega solo).';
  }

  /// Lo que se guarda: "+50212345678". Vacío → null.
  String? store(String raw) {
    final t = raw.trim();
    final n = _digits(t);
    if (n.isEmpty) return null;
    return t.startsWith('+') ? '+$n' : '+$dial$n';
  }

  /// Lo que se muestra al editar: sin el código de este país.
  String edit(String? stored) {
    final s = stored ?? '';
    final pre = '+$dial';
    if (s.startsWith(pre) && s.length - pre.length == digits) return s.substring(pre.length);
    return s;
  }

  /// Para ver el detalle: "+502 5555 1234". El teléfono viejo sin código sale con el código de este país.
  String show(String? stored) {
    final t = (stored ?? '').trim();
    if (t.isEmpty) return '';
    final n = _digits(t);
    if (t.startsWith('+')) {
      if (n.startsWith(dial) && n.length - dial.length == digits) return '+$dial ${_group(n.substring(dial.length))}';
      return '+$n';
    }
    return n.length == digits ? '+$dial ${_group(n)}' : t;
  }

  static String _group(String n) => n.length == 8 ? '${n.substring(0, 4)} ${n.substring(4)}' : n;

  /// Solo dígitos con código de país, listo para WhatsApp.
  String dialable(String stored) {
    final n = _digits(stored);
    if (stored.trim().startsWith('+')) return n;
    return n.length == digits ? '$dial$n' : n;
  }
}

extension PhoneText on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
