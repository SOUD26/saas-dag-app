// Corre UN guion de auditoria/guiones/ en el staging. Lo llama el flujo auditoria-staging (no correr a mano:
// desde un contenedor de hilo no se llega a Supabase, y la clave solo existe en el CI).
const path = require('path');
const aud = require('./lib');
const nombre = process.argv[2];
if (!nombre || !/^auditoria\/guiones\/[a-z0-9-]+\.js$/.test(nombre)) {
  console.error('Uso: node auditoria/correr.js auditoria/guiones/<nombre>.js'); process.exit(2);
}
(async () => {
  await aud.ui.launch();
  try {
    await require(path.resolve(nombre))(aud);
  } catch (e) {
    aud.anota(`- ❌ El guion se cayó: ${String(e.message).slice(0, 400)}`);
    process.exitCode = 1;
  } finally {
    aud.guardarInforme(path.basename(nombre, '.js'));
    await aud.ui.close();
  }
})();
