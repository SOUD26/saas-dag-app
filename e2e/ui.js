// Ayudas para manejar la web de Flutter como una persona: se activa la "accesibilidad" de Flutter
// (así cada texto y botón existe como elemento de verdad) y se escribe/toca por su nombre en pantalla.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const enVuelo = require('./en-vuelo');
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

// Escribe en una casilla como una persona: la toca, espera a que Flutter la esté escuchando y teclea. Con fill() el texto llegaba
// antes de eso y la app lo perdía ("Escriba su correo"). La señal es del motor web de Flutter: mientras edita una casilla de un
// AutofillGroup le pone el atributo `form`, en el mismo momento en que empieza a oírla.
async function escribir(page, nombre, texto) {
  const casilla = page.getByRole('textbox', { name: nombre });
  await casilla.click();
  const oye = await casilla.evaluate((e) => new Promise((listo) => {
    const fin = performance.now() + 15000;
    const mirar = () => {
      if (e.getRootNode().activeElement === e && e.hasAttribute('form')) listo(true);
      else if (performance.now() > fin) listo(false);
      else requestAnimationFrame(mirar);
    };
    mirar();
  }));
  if (!oye) throw new Error(`La casilla "${nombre}" no quedó lista para escribir en 15 s`);
  await page.keyboard.type(texto, { delay: 12 });
}
// La pantalla de entrada, en un solo lugar: la usan todas las pruebas que entran con correo y contraseña en la web.
async function llenarEntrada(page, correo) {
  await escribir(page, 'Correo electrónico', correo);
  await escribir(page, 'Contraseña', password());
  await page.getByRole('button', { name: 'Ingresar' }).click();
}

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
  const p = { role, ctx, page, log: [], net: [] };
  page.on('pageerror', (e) => p.log.push('pageerror: ' + e.message.slice(0, 200)));
  vigilarRed(p);
  enVuelo.vigilar(p);
  await page.goto(BASE);
  await page.waitForSelector('flt-glass-pane', { state: 'attached', timeout: 90000 });
  await page.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 }).catch(() => {});
  await page.waitForTimeout(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(1000);
  await llenarEntrada(page, email || EMAILS[role]);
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

// Evidencia para cuando algo falla: qué pidió la pantalla de esa persona a Supabase y qué pasó (fallos, lentas,
// renovaciones del permiso de entrada). Se guarda un registro corto; el simulacro lo imprime al fallar un paso.
function vigilarRed(p) {
  const t = new Map();
  const hora = () => new Date().toISOString().slice(11, 19);
  const nota = (x) => { p.net.push(x); if (p.net.length > 400) p.net.shift(); };
  const corto = (u) => u.replace(/^https?:\/\/[^/]+/, '').replace(/[?&](select|order)=[^&]*/g, '').slice(0, 90);
  p.page.on('request', (r) => { if (/supabase\.co/.test(r.url())) t.set(r, Date.now()); });
  p.page.on('response', (r) => {
    const rq = r.request(); const u = r.url();
    if (!/supabase\.co/.test(u) || !t.has(rq)) return;
    const ms = Date.now() - t.get(rq); t.delete(rq);
    if (/\/auth\/v1\/token/.test(u)) nota(`${hora()} RENOVACION ${r.status()} ${ms} ms`);
    else if (r.status() >= 400 || ms > 8000) nota(`${hora()} ${rq.method()} ${corto(u)} -> ${r.status()} ${ms} ms`);
  });
  p.page.on('requestfailed', (rq) => { if (/supabase\.co/.test(rq.url())) { nota(`${hora()} FALLO ${rq.method()} ${corto(rq.url())} ${rq.failure()?.errorText || ''}`); t.delete(rq); } });
  p.page.on('console', (m) => { if (m.type() === 'error') nota(`${hora()} consola: ${m.text().replace(/\s+/g, ' ').slice(0, 160)}`); });
}
// Últimas anotaciones de red de esa persona (una petición colgada no deja anotación hasta que falla: se ve por la hora).
const colgadas = (p) => p.net.slice(-25);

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
      // El toque tiene lo que queda del límite de tap, el mismo que en tapText, y nunca menos de 5 s. Con 5 s fijos, un toque que ya había
      // entrado salía como falla: Playwright espera a que la página conteste, y sin tarjeta gráfica se congela al dibujar lo que se abrió.
      await p.page.locator('flt-semantics[aria-label], flt-semantics[role=button]').nth(idx).click({ timeout: Math.max(5000, end - Date.now()) });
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
  // `cual`: qué coincidencia, en el orden de la pantalla (0 = la primera).
  const por = p.page.getByText(re);
  if ((await por.count()) > 0) await por.nth(opts.cual ?? 0).click({ timeout: opts.timeout || 15000 });
  else if (opts.cual) throw new Error(`se pidió la coincidencia ${opts.cual + 1} de ${re} y solo existe como nombre (aria-label): no se puede saber cuál fila es`);
  else await tap(p, re, { timeout: opts.timeout || 15000, wait: 0 });
  await p.page.waitForTimeout(opts.wait ?? 1200);
}
module.exports = { colgadas, recargar, sinTooltip, launch, close, person, text, screenshot, see, tap, tapText, llenarEntrada, OUT };
