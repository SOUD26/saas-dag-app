// Prueba de tocar botones en e2e/ui.js con un navegador de verdad y una página que hace lo mismo que la web de Flutter.
// Uso: node --test ui.test.js (desde e2e, con Playwright instalado)
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { chromium } = require('playwright');

process.env.E2E_PASSWORD = 'solo-para-esta-prueba';
process.env.E2E_OUT = fs.mkdtempSync(path.join(os.tmpdir(), 'ui-'));
const ui = require('./ui');

let navegador;
before(async () => { navegador = await chromium.launch(); });
after(async () => { await navegador.close(); });

// Un nodo como los de Flutter: su nombre solo está en aria-label. Al tocarlo cuenta el toque y congela la página `ms`, que es
// lo que hace el navegador sin tarjeta gráfica cuando dibuja por primera vez la pantalla que ese toque abre.
async function pagina(ms, tapado = false) {
  const page = await (await navegador.newContext()).newPage();
  await page.setContent(`<style>flt-semantics,#tapa{position:absolute;left:0;top:0;width:300px;height:200px}</style>
    <flt-semantics role="group" aria-label="Sitio Novedades del guarda"></flt-semantics>${tapado ? '<div id="tapa"></div>' : ''}
    <script>window.toques = 0; document.querySelector('flt-semantics').addEventListener('click', () => {
      window.toques++; const fin = performance.now() + ${ms}; while (performance.now() < fin); });</script>`);
  return { role: 'prueba', page };
}
const toques = (p) => p.page.evaluate(() => window.toques);

for (const [como, tocar] of [['tap', ui.tap], ['tapText', ui.tapText]]) {
  test(`${como}: un toque que entró no es una falla aunque la página tarde 7 s en dibujar lo que abrió`, async () => {
    const p = await pagina(7000);
    await tocar(p, /Novedades del guarda/, { wait: 0 });
    assert.strictEqual(await toques(p), 1);
  });
}
test('un botón tapado por otra cosa sigue siendo una falla, y no se tocó', async () => {
  const p = await pagina(0, true);
  await assert.rejects(ui.tap(p, /Novedades del guarda/, { timeout: 1000 }), /intercepts pointer events/);
  assert.strictEqual(await toques(p), 0);
});
test('un botón que no existe sigue siendo una falla', async () => {
  const p = await pagina(0);
  await assert.rejects(ui.tap(p, /^No existe$/, { timeout: 1000 }), /No encontré el botón/);
});

// Una entrada como la de Flutter: una casilla solo cuenta lo que se escribe desde `ms` después de tocarla, cuando Flutter ya la oye.
async function entrada(ms) {
  const page = await (await navegador.newContext()).newPage();
  await page.setContent(`<form id="f"></form><input type="text" aria-label="Correo electrónico"><input type="text" aria-label="Contraseña">
    <button>Ingresar</button><script>window.llego = {}; window.enviado = null;
    for (const c of document.querySelectorAll('input')) {
      let oye = false;
      c.addEventListener('focus', () => setTimeout(() => { c.value = ''; oye = true; c.setAttribute('form', 'f'); }, ${ms}));
      c.addEventListener('input', () => { if (oye) window.llego[c.getAttribute('aria-label')] = c.value; });
      c.addEventListener('blur', () => { oye = false; c.removeAttribute('form'); });
    }
    document.querySelector('button').addEventListener('click', () => { window.enviado = { ...window.llego }; });</script>`);
  return page;
}
test('la entrada escribe el correo y la contraseña completos aunque la app tarde en oír cada casilla', async () => {
  const page = await entrada(1500);
  await ui.llenarEntrada(page, 'uno@example.com');
  assert.deepStrictEqual(await page.evaluate(() => window.enviado), { 'Correo electrónico': 'uno@example.com', Contraseña: 'solo-para-esta-prueba' });
});
