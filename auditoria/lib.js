// Ayudas para los guiones de AUDITORÍA en el STAGING (workflow auditoria-staging). Solo staging, nunca la real:
// la dirección, la llave y la web las fija el flujo; e2e/api.js y webDePrueba() se niegan a la real.
// Las cuentas vienen del flujo (AUD_CUENTAS: correo, rol, empresa), solo de las empresas PERMITIDAS:
// la copia de "Seguridad Guatemala" (sg) y "STAGING Seguridad (prueba)" (stg). Nunca la empresa de las pruebas
// automáticas (PRUEBA Claude). La clave la pone el flujo (oculta en los registros): el guion nunca la ve escrita.
// MODO=lectura: la pantalla no puede escribir en tablas (PATCH/PUT/DELETE y POST a tablas se cortan). Las funciones
// (rpc) pasan, porque desde fuera no se sabe cuáles escriben: en modo lectura, no tocar botones que guarden.
const fs = require('fs');
const path = require('path');
const api = require('../e2e/api');
const ui = require('../e2e/ui');

const PERMITIDAS = { sg: 'ee8b97e9-8fee-4d09-a290-6018bca79234' }; // stg se resuelve por nombre en el flujo
const MODO = process.env.AUD_MODO === 'simular' ? 'simular' : 'lectura';
const OUT = ui.OUT;
const cuentas = JSON.parse(process.env.AUD_CUENTAS || '[]'); // [{email, rol, empresa: 'sg'|'stg', company_id, nombre}]
const lineas = [];

function anota(texto) { lineas.push(texto); console.log(texto); }

function cuenta(rol, empresa = 'sg', n = 1) {
  const lista = cuentas.filter((c) => c.rol === rol && c.empresa === empresa);
  if (!lista.length) throw new Error(`No hay cuenta "${rol}" en la empresa "${empresa}" (permitidas: sg, stg)`);
  return lista[Math.min(n, lista.length) - 1];
}

// Abre la web de staging con esa persona. geo: {lat,lng} si la pantalla pide GPS.
async function entrar(rol, empresa = 'sg', { n = 1, geo } = {}) {
  const c = cuenta(rol, empresa, n);
  const p = await ui.person(rol, { email: c.email, geo });
  if (MODO === 'lectura') {
    await p.ctx.route(/\.supabase\.co\/rest\/v1\//, (route) => {
      const r = route.request();
      const m = r.method();
      const esRpc = /\/rest\/v1\/rpc\//.test(r.url());
      if (m === 'GET' || m === 'HEAD' || m === 'OPTIONS' || (m === 'POST' && esRpc)) return route.continue();
      anota(`- ⛔ modo lectura: se cortó ${m} ${r.url().replace(/^.*\/rest\/v1\//, '')}`);
      return route.abort();
    });
  }
  return p;
}

// Por API, como esa persona (solo GET en modo lectura).
async function comoPersona(rol, empresa = 'sg', n = 1) {
  const c = cuenta(rol, empresa, n);
  const s = await api.login(c.email);
  const pedir = (ruta, opts = {}) => {
    const m = (opts.method || 'GET').toUpperCase();
    if (MODO === 'lectura' && m !== 'GET') throw new Error(`modo lectura: no se permite ${m} ${ruta}`);
    return api.http(ruta, { ...opts, token: s.token });
  };
  return { ...c, id: s.id, get: (ruta) => pedir(`/rest/v1/${ruta}`), rpc: (fn, params = {}) => {
    if (MODO === 'lectura') throw new Error(`modo lectura: rpc ${fn} no permitido por API (puede escribir)`);
    return pedir(`/rest/v1/rpc/${fn}`, { method: 'POST', body: params });
  } };
}

async function captura(p, nombre) { await ui.screenshot(p, nombre); anota(`- 📷 ${nombre}.png`); }

function guardarInforme(titulo) {
  fs.mkdirSync(OUT, { recursive: true });
  fs.writeFileSync(path.join(OUT, '..', 'informe-auditoria.md'), `## ${titulo} (modo ${MODO})\n\n${lineas.join('\n')}\n`);
}

module.exports = { MODO, PERMITIDAS, cuentas, cuenta, entrar, comoPersona, captura, anota, guardarInforme, ui, api };
