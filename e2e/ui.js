// Ayudas para manejar la web de Flutter como una persona: se activa la "accesibilidad" de Flutter
// (así cada texto y botón existe como elemento de verdad) y se escribe/toca por su nombre en pantalla.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { password, EMAILS } = require('./api');
const candado = require('./candado-auditoria');

const OUT = process.env.E2E_OUT || path.join(__dirname, 'capturas');
fs.mkdirSync(OUT, { recursive: true });
const BASE = require('./api').webDePrueba(process.env.E2E_BASE || 'http://localhost:8080/');

let browser;
async function launch() {
  browser = await chromium.launch({ args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
  return browser;
}
async function close() { if (browser) await browser.close(); }

// Una "persona" = un navegador con su propia sesión y, si hace falta, un GPS falso.
async function person(role, opts = {}) {
  let last;
  for (let i = 0; i < 3; i++) {
    try { return await personOnce(role, opts); } catch (e) {
      last = e;
      if (/incorrectos/.test(e.message)) break; // contraseña mala: reintentar no sirve
      console.log(`  (reintento de entrada de ${role}: ${e.message.slice(0, 80)})`);
    }
  }
  throw last;
}
async function personOnce(role, { geo, email } = {}) {
  candado.revisarCuenta(candado.ACTIVO ? email : null); // auditoría: correo explícito y de empresa permitida
  const ctx = await browser.newContext({
    viewport: { width: 1100, height: 900 },
    locale: 'es-GT',
    timezoneId: 'America/Guatemala',
    ...(geo ? { geolocation: { latitude: geo.lat, longitude: geo.lng, accuracy: 10 }, permissions: ['geolocation'] } : {}),
  });
  await candado.vigilar(ctx); // auditoría: corta otra base y, en modo lectura, toda escritura
  const page = await ctx.newPage();
  const p = { role, ctx, page, log: [] };
  page.on('pageerror', (e) => p.log.push('pageerror: ' + e.message.slice(0, 200)));
  await page.goto(BASE);
  await page.waitForSelector('flt-glass-pane', { state: 'attached', timeout: 90000 });
  await page.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 }).catch(() => {});
  await page.waitForTimeout(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(1000);
  await page.getByRole('textbox', { name: 'Correo electrónico' }).fill(email || EMAILS[role]);
  await page.getByRole('textbox', { name: 'Contraseña' }).click();
  await page.waitForTimeout(700);
  await page.keyboard.type(password(), { delay: 12 });
  await page.getByRole('button', { name: 'Ingresar' }).click();
  // El texto debe ser EXACTAMENTE el de la pantalla de entrada (lib/screens/login_screen.dart). Del 16 al 19 de
  // diciembre decía "Ingresa" y la pantalla "Ingrese": la espera pasaba siempre y una entrada fallida seguía
  // el simulacro con esa persona en la pantalla de entrada (9 pasos en rojo en cadena).
  try {
    await page.waitForFunction(() => !document.body.innerText.includes('Ingrese para continuar'), null, { timeout: 45000 });
  } catch (e) {
    const err = new Error(`No se pudo entrar como ${role}: ` + (await page.evaluate(() => document.body.innerText)).replace(/\s+/g, ' ').slice(0, 300));
    await page.screenshot({ path: path.join(OUT, `login-${role}-fallo.png`) });
    throw err;
  }
  await page.waitForTimeout(2500);
  await aceptarTerminos(p);
  return p;
}

// Términos de uso (PR 71): cada cuenta los acepta en su primer ingreso. Las cuentas del simulacro también.
async function aceptarTerminos(p) {
  const page = p.page;
  const hay = await page.evaluate(() => document.body.innerText.includes('Términos de uso de SaaS-DAG')).catch(() => false);
  if (!hay) return;
  const casilla = page.getByRole('checkbox', { name: /Leí y acepto/ });
  if (await casilla.count()) await casilla.first().click();
  else await page.getByText(/Leí y acepto/).first().click();
  await page.waitForTimeout(500);
  await page.getByRole('button', { name: 'Aceptar y continuar' }).click();
  await page.waitForFunction(() => !document.body.innerText.includes('Términos de uso de SaaS-DAG'), null, { timeout: 30000 });
  await page.waitForTimeout(2000);
  p.log.push('aceptó los términos de uso');
}

// Vuelve a cargar la página de esa persona (la sesión sigue abierta) y reactiva la accesibilidad de Flutter.
async function recargar(p) {
  await p.page.reload();
  await p.page.waitForSelector('flt-glass-pane', { state: 'attached', timeout: 90000 });
  await p.page.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 }).catch(() => {});
  await p.page.waitForTimeout(1500);
  await p.page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await p.page.waitForTimeout(3500);
}
// Lo que se lee en pantalla: el texto de la página más los nombres (aria-label) de los elementos de Flutter que
// no aparecen en el texto (hay filas que Flutter expone solo con nombre). Sin repetir lo que ya está.
const text = (p) => p.page.evaluate(() => {
  const base = document.body.innerText;
  const extra = [...document.querySelectorAll('flt-semantics[aria-label]')]
    .map((e) => (e.getAttribute('aria-label') || '').trim())
    .filter((l) => l && !base.includes(l));
  return extra.length ? base + '\n' + [...new Set(extra)].join('\n') : base;
});
async function screenshot(p, name) {
  await p.page.screenshot({ path: path.join(OUT, `${name}.png`) });
}
// Espera a que aparezca un texto (o una expresión) en pantalla.
async function see(p, what, { timeout = 20000, reload } = {}) {
  const re = what instanceof RegExp ? what : new RegExp(what.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  const end = Date.now() + timeout;
  let last = '';
  while (Date.now() < end) {
    last = await text(p);
    if (re.test(last)) return last;
    await p.page.waitForTimeout(700);
  }
  const e = new Error(`No se ve "${what}" en la pantalla de ${p.role}`);
  e.screen = last;
  throw e;
}
async function tap(p, name, opts = {}) {
  await sinTooltip(p);
  // Botones, fichas y casillas de Flutter son elementos "flt-semantics" con su nombre en aria-label.
  const re = name instanceof RegExp ? name : new RegExp('^' + name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  const end = Date.now() + (opts.timeout || 15000);
  while (Date.now() < end) {
    const idx = await p.page.evaluate(({ src, flags }) => {
      const r = new RegExp(src, flags);
      const els = [...document.querySelectorAll('flt-semantics[aria-label], flt-semantics[role=button]')];
      const i = els.findIndex((e) => r.test((e.getAttribute('aria-label') || e.textContent || '').trim()) && e.getAttribute('aria-disabled') !== 'true');
      return i;
    }, { src: re.source, flags: re.flags });
    if (idx >= 0) {
      await p.page.locator('flt-semantics[aria-label], flt-semantics[role=button]').nth(idx).click({ timeout: 5000 });
      await p.page.waitForTimeout(opts.wait ?? 1200);
      return;
    }
    await p.page.waitForTimeout(500);
  }
  const e = new Error(`No encontré el botón "${name}" en la pantalla de ${p.role}`);
  e.screen = await text(p);
  throw e;
}
async function sinTooltip(p) { await p.page.mouse.move(640, 880); await p.page.waitForTimeout(400); }
async function tapText(p, re, opts = {}) {
  await sinTooltip(p);
  // Algunas filas de Flutter solo exponen su texto en aria-label (getByText no las ve): se busca en ambos sitios.
  const por = p.page.getByText(re).first();
  const n = await por.count();
  if (n > 0) await por.click({ timeout: opts.timeout || 15000 });
  else await tap(p, re, { timeout: opts.timeout || 15000, wait: 0 });
  await p.page.waitForTimeout(opts.wait ?? 1200);
}
module.exports = { recargar, sinTooltip, launch, close, person, text, screenshot, see, tap, tapText, OUT };
