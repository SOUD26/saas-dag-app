// Corre UN guion: los de auditoria/guiones/ en el staging (flujo auditoria-staging) y los de auditoria/locales/ en una base
// nueva por corrida (flujo auditoria-local). Los de auditoria/emulador/ además manejan el APK en un emulador (auditoria-emulador). No correr a mano: la clave solo existe en el CI.
const path = require('path');
const aud = require('./lib');
const nombre = process.argv[2];
if (!nombre || !/^auditoria\/(guiones|locales|emulador)\/[a-z0-9-]+\.js$/.test(nombre)) {
  console.error('Uso: node auditoria/correr.js auditoria/(guiones|locales|emulador)/<nombre>.js'); process.exit(2);
}
(async () => {
  await aud._lanzar();
  try {
    await require(path.resolve(nombre))(aud);
  } catch (e) {
    aud.anota(`- ❌ El guion se cayó: ${String(e.message).slice(0, 400)}`);
    process.exitCode = 1;
  } finally {
    aud.guardarInforme(path.basename(nombre, '.js'));
    await aud._cerrar();
  }
})();
