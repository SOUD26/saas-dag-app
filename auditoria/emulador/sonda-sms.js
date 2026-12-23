// modo: simular
// Sonda: pide SMS a Android con la identidad de la app (como root del emulador), con el texto real del pánico, en modo
// avión y sin internet. Dice qué contesta Android y si el emulador se cae.
module.exports = async (aud) => {
  const t = require('../telefono')(aud);
  const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
  const corre = (c) => { try { return t.sh(c).replace(/\s+$/, '').slice(0, 1800); } catch (e) { return `ERROR ${e.message.slice(0, 300)}`; } };
  const anota = (que, x) => aud.anota(`- ${que}:\n\`\`\`\n${x}\n\`\`\``);
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.maestro('- launchApp: { clearState: true, permissions: { all: allow } }'); await dormir(5000);
  t.adb('root'); await dormir(5000); await t.volvio();
  const uid = corre(`dumpsys package ${t.APP} | grep -m1 -oE "(appId|userId)=[0-9]+"`).match(/\d+/)[0];
  const largo = 'PANICO E2E Guarda en PRUEBA Pendientes 03:27. maps.google.com/?q=14.64070,-90.51330';
  // El número y el texto van como los manda la app. persist = 1: Android guarda el mensaje, igual que con sendTextMessage.
  const sms = (quien, pkg, n, x, guardar) => corre(`su ${quien} service call isms 5 i32 1 s16 ${pkg} s16 null s16 "${n}" s16 null s16 "${x}" s16 null s16 null i32 ${guardar} i64 0`);
  const radio = () => corre('logcat -b radio -d | grep -iE "sms|RemoteEx|Exception" | grep -v SmsApplication | tail -14 | cut -c1-260');
  const fallas = () => corre('logcat -d | grep -iE "Exception|SMSDispatcher|SmsTracker|SmsProvider|DatabaseUtils" | grep -viE "maestro|QueryController" | tail -14 | cut -c1-300');
  anota('uid', uid);
  await t.red.avion(true); anota('red', t.red.estado());
  for (const g of [0, 1]) { anota(`modo avión, como la app, guardar=${g}`, sms(uid, t.APP, '+50255550001', largo, g)); await dormir(3000); }
  anota('radio', radio()); anota('sistema', fallas());
  await t.red.normal(); await dormir(10000); await t.red.sinInternet();
  for (const g of [0, 1]) { anota(`con línea sin internet, como la app, guardar=${g}`, sms(uid, t.APP, '+50255550001', largo, g)); await dormir(10000); anota('vivo', corre('echo si')); }
  anota('radio', radio()); anota('sistema', fallas());
};
