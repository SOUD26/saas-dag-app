// modo: simular
// Sonda, sin la app: qué contesta este Android al pedirle un SMS con línea y en modo avión, y si el emulador lo aguanta.
module.exports = async (aud) => {
  const t = require('../telefono')(aud);
  const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
  const sms = (n) => { try { return t.sh(`service call isms 5 i32 1 s16 com.android.shell s16 null s16 "${n}" s16 null s16 "prueba" s16 null s16 null i32 0 i64 0`).replace(/\s+/g, ' ').slice(0, 700); } catch (e) { return `ERROR ${e.message.slice(0, 200)}`; } };
  const radio = () => { try { return t.sh('logcat -b radio -d | grep -iE "sms" | tail -12').slice(0, 2500); } catch (e) { return e.message.slice(0, 200); } };
  t.sh('logcat -b radio -G 4M');
  aud.anota(`- red: ${t.red.estado()}`);
  await t.red.avion(true);
  aud.anota(`- modo avión: ${sms('+50255550001')}`); await dormir(5000); aud.anota('```\n' + radio() + '\n```');
  await t.red.normal(); await dormir(15000); aud.anota(`- red: ${t.red.estado()}`);
  for (const n of ['+15555215554', '+50255550001']) {
    aud.anota(`- con línea, a ${n}: ${sms(n)}`); await dormir(10000); aud.anota('```\n' + radio() + '\n```');
    aud.anota(`- el teléfono sigue vivo: ${(() => { try { return t.sh('echo si').trim(); } catch (e) { return e.message.slice(0, 120); } })()}`);
  }
};
