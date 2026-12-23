// modo: simular
// Sonda, sin iniciar sesión: qué tumba al emulador (apagar los datos, un SMS sin datos, un SMS con tildes) y si la app puede mandar SMS.
module.exports = async (aud) => {
  const t = require('../telefono')(aud);
  const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
  const vivo = () => { try { return t.sh('echo si').trim(); } catch (e) { return `NO: ${e.message.slice(0, 120)}`; } };
  const sms = (n, x) => { try { return t.sh(`service call isms 5 i32 1 s16 com.android.shell s16 null s16 "${n}" s16 null s16 "${x}" s16 null s16 null i32 0 i64 0`).replace(/\s+/g, ' ').slice(0, 300); } catch (e) { return `ERROR ${e.message.slice(0, 200)}`; } };
  const ver = (que, c) => { try { aud.anota(`- ${que}:\n\`\`\`\n${t.sh(c).slice(0, 2500)}\n\`\`\``); } catch (e) { aud.anota(`- ${que}: ${e.message.slice(0, 200)}`); } };
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  const permisos = `dumpsys package ${t.APP} | grep -A1 -E "SEND_SMS"; cmd appops get ${t.APP} SEND_SMS`;
  ver('permiso recién instalada', permisos);
  t.maestro('- launchApp: { clearState: true, permissions: { all: allow } }'); await dormir(8000);
  ver('permiso después de entrar', permisos);
  for (const [que, hacer] of [
    ['apagar Wi-Fi y datos', () => t.red.sinInternet()],
    ['30 s sin internet', () => dormir(30000)],
    ['SMS corto sin internet', () => sms('+50255550001', 'prueba')],
    ['SMS con tildes', () => sms('+50255550001', 'PÁNICO Señal en garita')],
    ['SMS largo con tildes', () => sms('+50255550001', 'PÁNICO ñ '.repeat(12))],
    ['volver a lo normal', () => t.red.normal()],
  ]) {
    let r; try { r = await hacer(); } catch (e) { r = `ERROR ${e.message.slice(0, 200)}`; }
    await dormir(10000); aud.anota(`- ${que}: ${r || 'hecho'} · el teléfono sigue vivo: ${vivo()}`);
  }
  ver('radio', 'logcat -b radio -d | grep -iE "sms" | tail -12');
};
