// Ayudas para los guiones de AUDITORÍA en el STAGING (workflow auditoria-staging). Solo staging, nunca la real.
// Las barandas viven en e2e/candado-auditoria.js (las usan e2e/api.js y e2e/ui.js por dentro), así que valen
// aunque el guion use otras ayudas o requiera esos archivos directo:
// - Solo cuentas de las empresas PERMITIDAS (AUD_CUENTAS, la arma el flujo): copia de "Seguridad Guatemala" (sg) y
//   "STAGING Seguridad (prueba)" (stg). Nunca la empresa de las pruebas automáticas (PRUEBA Claude).
// - MODO=lectura (por defecto): se corta toda escritura, por pantalla y por API: tablas, subidas, funciones Edge y
//   toda función del servidor que no sea de lectura (STABLE). Lo cortado sale en el informe.
// - La clave la pone el flujo (oculta en los registros y fuera del entorno del guion).
// Aquí se entregan solo ayudas seguras: entrar con una cuenta permitida, mirar, tocar, capturar y anotar.
const fs = require('fs');
const path = require('path');
const api = require('../e2e/api');
const ui = require('../e2e/ui');
const candado = require('../e2e/candado-auditoria');

if (!candado.ACTIVO) throw new Error('auditoria/lib.js solo corre dentro del flujo auditoria-staging (falta AUD_CUENTAS)');

const MODO = candado.LECTURA ? 'lectura' : 'simular';
const OUT = ui.OUT;
const cuentas = JSON.parse(process.env.AUD_CUENTAS); // [{email, rol, empresa: 'sg'|'stg', company_id, nombre}]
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
  return ui.person(rol, { email: c.email, geo });
}

// Por API, como esa persona. En modo lectura el candado deja solo leer (GET y funciones de lectura).
async function comoPersona(rol, empresa = 'sg', n = 1) {
  const c = cuenta(rol, empresa, n);
  const s = await api.login(c.email);
  const pedir = (ruta, opts = {}) => api.http(ruta, { ...opts, token: s.token });
  return {
    ...c, id: s.id,
    get: (ruta) => pedir(`/rest/v1/${ruta}`),
    rpc: (fn, params = {}) => pedir(`/rest/v1/rpc/${fn}`, { method: 'POST', body: params }),
    // Solo en modo simular (en lectura el candado las corta):
    patch: (ruta, body) => pedir(`/rest/v1/${ruta}`, { method: 'PATCH', body, headers: { prefer: 'return=representation' } }),
    post: (ruta, body) => pedir(`/rest/v1/${ruta}`, { method: 'POST', body, headers: { prefer: 'return=representation' } }),
  };
}

async function captura(p, nombre) { await ui.screenshot(p, nombre); anota(`- 📷 ${nombre}.png`); }

function guardarInforme(titulo) {
  fs.mkdirSync(OUT, { recursive: true });
  const cortes = candado.cortes.length
    ? `\n\n### Cortado por el modo lectura (${candado.cortes.length})\n${[...new Set(candado.cortes)].map((c) => `- ${c}`).join('\n')}\n`
    : '';
  let texto = `## ${titulo} (modo ${MODO})\n\n${lineas.join('\n')}${cortes}\n`;
  const pw = api.password();
  if (pw) texto = texto.split(pw).join('[OCULTO]');
  fs.writeFileSync(path.join(OUT, '..', 'informe-auditoria.md'), texto);
}

// Ayudas de pantalla seguras (sin "person": se entra solo con entrar()).
const pantalla = { see: ui.see, tap: ui.tap, tapText: ui.tapText, text: ui.text, recargar: ui.recargar, sinTooltip: ui.sinTooltip };

module.exports = { MODO, cuentas, cuenta, entrar, comoPersona, captura, anota, guardarInforme, ui: pantalla, _lanzar: ui.launch, _cerrar: ui.close };
