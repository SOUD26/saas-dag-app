// Fase aparte (NO bloquea el simulacro): mira en pantalla lo que la web puede cubrir con las otras cuentas de
// PRUEBA Claude. No inventa pasos: toca solo lo que existe y anota lo visto con captura y texto de la pantalla.
// Resultado: e2e/informe-fase-nueva.md  (cada línea: Visto / No visto / No se pudo probar, y de quién creemos la falla).
const fs = require('fs');
const path = require('path');
const ui = require('./ui');

const filas = [];
const anota = (quien, que, estado, nota = '') => { filas.push({ quien, que, estado, nota }); console.log(`  ${estado}: ${quien} · ${que} ${nota}`); };
const resumen = (t) => t.replace(/\s+/g, ' ').slice(0, 260);

async function mirar(p, quien, que, re, { tocar, espera = 15000, ausente = false } = {}) {
  try {
    if (tocar) await ui.tap(p, tocar, { wait: 2500, timeout: 8000 });
    const t = await ui.see(p, re, { timeout: espera }).catch(async () => await ui.text(p));
    const hay = re.test(t);
    await ui.screenshot(p, `fase-${quien}-${que.slice(0, 24).replace(/[^a-z0-9]+/gi, '-').toLowerCase()}`);
    if (ausente) anota(quien, que, hay ? 'No visto (sobra algo)' : 'Visto (no aparece)', hay ? resumen(t) : '');
    else anota(quien, que, hay ? 'Visto' : 'No visto', hay ? '' : resumen(t));
    return t;
  } catch (e) {
    anota(quien, que, 'No se pudo probar', e.message.slice(0, 160));
    return '';
  }
}

(async () => {
  await ui.launch();
  try {
    // (b) condómino: pantalla de permisos
    try {
      const co = await ui.person('condomino');
      await mirar(co, 'condomino', 've su casa y los permisos', /Permiso|Casa|Visita/i);
      await mirar(co, 'condomino', 'tiene "Pedir permiso"', /Pedir permiso|Permisos de obra/, { tocar: /^Pedir permiso/ });
      await mirar(co, 'condomino', 'permiso rechazado sigue a la vista', /Rechazad/i);
    } catch (e) { anota('condomino', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (a) cliente: Obras, "Aprobar"
    try {
      const cl = await ui.person('cliente');
      await mirar(cl, 'cliente', 've su pantalla', /Obras|Permiso|Condominio|Sitio/i);
      await mirar(cl, 'cliente', 'Obras muestra "Aprobar"', /Aprobar/, { tocar: /Obras/ });
    } catch (e) { anota('cliente', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (c) monitoreo: vista del sitio sin botón de cerrar de más
    try {
      const mo = await ui.person('monitoreo');
      await mirar(mo, 'monitoreo', 've el sitio de prueba', /PRUEBA Sitio B/);
      await mirar(mo, 'monitoreo', 'no tiene botón de cerrar caso', /Cerrar el caso|Confirmar falta|Cerrar alerta/, { ausente: true });
    } catch (e) { anota('monitoreo', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (d) admin: "Hora por revisar"
    try {
      const ad = await ui.person('admin');
      await mirar(ad, 'admin', 'Turnos abre', /Turnos|Turno/, { tocar: /^Turnos/ });
      await mirar(ad, 'admin', '"Hora por revisar" aparece', /Hora por revisar/);
    } catch (e) { anota('admin', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }
  } finally {
    await ui.close();
    const md = ['# Fase nueva (no bloquea)', '', '| Quién | Qué | Resultado | Nota (texto en pantalla si no se vio) |', '|---|---|---|---|',
      ...filas.map((f) => `| ${f.quien} | ${f.que} | ${f.estado} | ${f.nota.replace(/\|/g, '/')} |`), ''].join('\n');
    fs.writeFileSync(path.join(__dirname, 'informe-fase-nueva.md'), md);
    console.log(md);
  }
})().catch((e) => { console.log('La fase nueva se cayó: ' + e.message); process.exit(0); });
