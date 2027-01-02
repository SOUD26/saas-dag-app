/// Valores públicos de la app. La clave "publishable" es pública por diseño:
/// la seguridad real está en las reglas (RLS) de la base de datos.
class AppConfig {
  // Los valores por defecto son los de la app REAL. Solo el CI de staging los cambia (--dart-define).
  static const appName = String.fromEnvironment('APP_NAME', defaultValue: 'SaaS-DAG');
  static const tagline = 'Control y monitoreo para empresas de seguridad';

  static const supabaseUrl =
      String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://tkjgavqmiyinhnvvckvo.supabase.co');
  static const supabaseKey =
      String.fromEnvironment('SUPABASE_KEY', defaultValue: 'sb_publishable_MvO7khKCreAcn5rCNVOPOw_4bneumYx');

  /// De donde se descarga la app Android (siempre la última).
  static const apkUrl =
      String.fromEnvironment('APK_URL', defaultValue: 'https://saas-dag.pages.dev/descargas/saas-dag.apk');

  /// Dirección a la que Google devuelve al usuario en Android.
  static const mobileRedirect =
      String.fromEnvironment('MOBILE_REDIRECT', defaultValue: 'com.saasdag.app://login-callback');

  /// Dominio interno de los guardas: usuario@codigo.guardas.invalid
  /// Sin ningún espacio: las cuentas no los llevan, y hay teclados que meten uno después del punto.
  static String guardEmail(String user, String companyCode) =>
      '${_noSpaces(user)}@${_noSpaces(companyCode)}.guardas.invalid';

  static String _noSpaces(String v) => v.replaceAll(RegExp(r'\s'), '').toLowerCase();
}
