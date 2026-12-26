// Prueba de punta a punta de "Rondas por zona" (PR 97) contra la web publicada y la base real,
// SOLO en la empresa de prueba ("PRUEBA Claude (borrar)"), en un sitio propio "PRUEBA Rondas por zona" con 2 puestos
// (lo crea la primera vez; el "PRUEBA Sitio B" del simulacro no tiene puestos y no se toca).
// Enciende las rondas por zona, crea puntos en 2 zonas, el guarda de prueba recibe su puesto, espera a que
// nazca su ronda (30 min, el mínimo), escanea un punto suyo y uno de otra zona, y toma capturas del
// administrador y del guarda. Al final lo deja todo apagado (no afecta al simulacro).
const fs = require('fs');
const path = require('path');
const api = require('./api');
const ui = require('./ui');
const { chromium } = require('playwright');

// Escribe datos: SOLO la web de staging (que habla con la base de staging). Nunca la web real.
const BASE = api.webDePrueba(process.env.E2E_BASE || 'https://saas-dag-staging.pages.dev/');
const SITE_NAME = 'PRUEBA Rondas por zona';
const LAT = 14.6407;
const LNG = -90.5133;
let SITE = null;
let shiftId = null;
let failed = false;
let gwBrowser = null; // navegador aparte para el guarda (ui.launch reemplazaría el del admin y el proceso no terminaría)
const lines = [];
const log = (s) => { console.log(s); lines.push(s); };
const ok = (name, cond, extra = '') => {
  if (!cond) failed = true;
  log(`- ${cond ? '✅' : '❌'} ${name}${extra ? ' · ' + extra : ''}`);
};

async function intento(nombre, f) {
  try { return await f(); } catch (e) { log(`- ⚠️ ${nombre}: ${e.message.slice(0, 200)}`); return null; }
}

async function guardWeb(email) {
  gwBrowser = await chromium.launch({ args: ['--use-gl=swiftshader', '--enable-unsafe-swiftshader'] });
  const ctx = await gwBrowser.newContext({
    viewport: { width: 412, height: 900 }, locale: 'es-GT', timezoneId: 'America/Guatemala',
    geolocation: { latitude: 14.6407, longitude: -90.5133, accuracy: 10 }, permissions: ['geolocation'],
  });
  const page = await ctx.newPage();
  const p = { role: 'guarda', ctx, page, log: [] };
  await page.goto(BASE);
  await page.waitForSelector('flt-glass-pane', { state: 'attached', timeout: 90000 });
  await page.waitForTimeout(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(1000);
  // Igual que ui.person: los campos se buscan por su nombre (el de la contraseña no es el 2.º textbox).
  await page.getByRole('textbox', { name: 'Correo electrónico' }).fill(email);
  await page.getByRole('textbox', { name: 'Contraseña' }).click();
  await page.waitForTimeout(700);
  await page.keyboard.type(api.password(), { delay: 12 });
  await page.getByRole('button', { name: 'Ingresar' }).click();
  await page.waitForFunction(() => !document.body.innerText.includes('Ingrese para continuar'), null, { timeout: 45000 })
    .catch(() => log('- ⚠️ el guarda no pasó de la pantalla de entrada'));
  await page.waitForTimeout(8000);
  // Términos de uso (primer ingreso) y avisos: se aceptan si aparecen.
  for (const b of [/^Acepto/, /^Aceptar/, /^Entendido/, /^Continuar de todos modos/]) {
    await ui.tap(p, b, { timeout: 2500, wait: 2500 }).catch(() => {});
  }
  // El guarda tiene dos sitios de prueba: elige el de esta prueba.
  await ui.tapText(p, new RegExp(SITE_NAME), { wait: 8000 }).catch(() => log('- ⚠️ el guarda no vio la lista de sitios'));
  return p;
}

async function admin() {
  return ui.person('admin');
}

async function abrirRondas(p, etiqueta) {
  await intento(`${etiqueta}: abrir Sitios`, () => ui.tap(p, /^Sitios/, { wait: 3000 }));
  await ui.screenshot(p, `${etiqueta}-1-sitios`);
  await intento(`${etiqueta}: abrir ${SITE_NAME}`, () => ui.tapText(p, /PRUEBA Rondas por zona/, { wait: 4000 }));
  await ui.screenshot(p, `${etiqueta}-2-ficha`);
  await intento(`${etiqueta}: pestaña Registros`, () => ui.tap(p, /Registros/, { wait: 2500 }));
  await intento(`${etiqueta}: Rondas con QR`, () => ui.tapText(p, /^Rondas( con QR)?$/, { wait: 3000 }));
  await ui.screenshot(p, `${etiqueta}-3-tarjeta`);
  await intento(`${etiqueta}: abrir la pantalla de rondas`, () => ui.tapText(p, /Por zona|Cada|Apagadas|Sin puntos/, { wait: 4000 }));
  await ui.screenshot(p, `${etiqueta}-4-rondas`);
  await p.page.mouse.wheel(0, 900);
  await p.page.waitForTimeout(1200);
  await ui.screenshot(p, `${etiqueta}-5-rondas-abajo`);
  await p.page.mouse.wheel(0, 1200);
  await p.page.waitForTimeout(1200);
  await ui.screenshot(p, `${etiqueta}-6-rondas-historial`);
  return ui.text(p);
}

// Sitio propio de la prueba con 2 puestos (zonas). Se crea una vez y se reactiva en cada corrida.
async function sitioDePrueba() {
  const found = await api.rest('admin', `sites?company_id=eq.${api.COMPANY}&name=eq.${encodeURIComponent(SITE_NAME)}&select=id`);
  let id = found[0] && found[0].id;
  if (!id) {
    id = await api.rpc('admin', 'save_site', {
      p_site_id: null, p_submit: false,
      p_payload: {
        name: SITE_NAME, lat: LAT, lng: LNG, radius_m: 300, address: 'Sitio de prueba automática (no es real)',
        posts: [
          { name: 'E2E Zona 1', cover_from: '06:00', shift_hours: 12, guards_required: 1 },
          { name: 'E2E Zona 2', cover_from: '06:00', shift_hours: 12, guards_required: 1 },
        ],
      },
    });
    await api.rpc('admin', 'save_site_emergency', { p_site_id: id, p_items: [{ kind: 'police', label: 'Policía', phone: '110' }] });
  } else {
    await api.rest('admin', `sites?id=eq.${id}`, { method: 'PATCH', body: { active: true } });
  }
  return id;
}

(async () => {
  log(`## Rondas por zona: prueba en la empresa de prueba (${SITE_NAME})`);
  SITE = await sitioDePrueba();
  const g = (await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
  const posts = await api.rest('admin', `site_posts?site_id=eq.${SITE}&active=eq.true&select=id,name&order=sort_order`);
  log(`Puestos del sitio: ${posts.map((x) => x.name).join(', ') || '(ninguno)'}`);
  const z1 = posts[0];
  const z2 = posts[1] || null;
  if (!z1) throw new Error('El sitio de prueba no tiene puestos');

  await intento('turno del guarda', async () => {
    const now = Date.now();
    const from = new Date(now - 5 * 60e3).toISOString();
    const to = new Date(now + 2 * 3600e3).toISOString();
    // Otra prueba que quedó a medias puede dejar un turno abierto del mismo guarda (no se pueden solapar):
    // se cancela, igual que hace el simulacro en su sitio. Esta prueba ya esperó a que no corra ninguna otra.
    const viejos = await api.rest('admin', `shifts?guard_id=eq.${g}&cancelled=eq.false&starts_at=lt.${to}&ends_at=gt.${from}&select=id,notes`);
    for (const v of viejos) {
      await api.rest('admin', `shifts?id=eq.${v.id}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } });
      log(`- (se canceló un turno sobrante del guarda de prueba: ${v.notes || v.id})`);
    }
    const r = await api.rest('admin', 'shifts', { method: 'POST', body: {
      company_id: api.COMPANY, site_id: SITE, guard_id: g, notes: 'E2E rondas por zona', starts_at: from, ends_at: to } });
    shiftId = r[0].id;
  });
  await intento('asignar el guarda a la zona 1', () =>
    api.rpc('admin', 'set_site_guards', { p_site: SITE, p_items: [{ guard_id: g, post_id: z1.id }] }));

  // Puntos: 2 en la zona 1 y 1 en la zona 2 (o en "Todo el sitio" si solo hay un puesto).
  const prev = await api.rest('admin', `patrol_points?site_id=eq.${SITE}&select=id,name,instructions,active,post_id&order=sort_order`);
  const want = [
    { name: 'E2E Bodega', post_id: z1.id },
    { name: 'E2E Piscina', post_id: z1.id },
    { name: 'E2E Parque', post_id: z2 ? z2.id : null },
  ];
  const list = prev.map((x) => ({ id: x.id, name: x.name, instructions: x.instructions, active: false, post_id: x.post_id }));
  for (const w of want) {
    const found = list.find((x) => x.name === w.name);
    if (found) { found.active = true; found.post_id = w.post_id; } else list.push({ ...w, active: true });
  }
  await api.rpc('admin', 'save_patrol_points', { p_site: SITE, p_points: list });
  await api.rpc('admin', 'save_patrol_settings', {
    p_site: SITE, p_data: { enabled: true, by_zone: true, every_minutes: 30, window_minutes: 10 } });
  const st = await api.rpc('admin', 'patrol_status', { p_site: SITE });
  ok('El admin enciende "Rondas por zona" y asigna zonas', st.by_zone === true,
    `zonas con puntos: ${(st.zones || []).filter((z) => z.points > 0).map((z) => `${z.name} (${z.points})`).join(', ')} · todo el sitio: ${st.general_points}`);

  await intento('el guarda inicia su turno', () => api.rpc('guard', 'record_verification', {
    p_client_id: api.uuid(), p_site_id: SITE, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
    p_face_score: null, p_matched_guard_id: null, p_lat: LAT, p_lng: LNG,
    p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date().toISOString() }));
  await intento('el guarda recibe su puesto', () => api.rpc('guard', 'record_handover', {
    p_client_id: api.uuid(), p_post_id: z1.id, p_kind: 'reception', p_items: [] }));

  await ui.launch();
  const adm = await admin();
  await abrirRondas(adm, 'admin-antes');

  // Espera a que nazca la ronda de su zona (el horario mínimo es cada 30 min).
  let round = null;
  const end = Date.now() + 36 * 60e3;
  while (Date.now() < end) {
    const s = await api.rpc('guard', 'patrol_guard_state', { p_site: SITE });
    if (s.round) { round = s.round; break; }
    await api.sleep(60e3);
  }
  ok('Nace la ronda de la zona del guarda', !!round && round.post_name === z1.name,
    round ? `"${round.post_name}" con ${round.points.length} puntos; QR de otras zonas conocidos: ${round.others.length}` : 'no nació en 36 min');

  if (round) {
    const codes = await api.rest('admin', `patrol_points?site_id=eq.${SITE}&active=eq.true&select=name,code,post_id`);
    const mine = codes.find((c) => c.post_id === z1.id);
    const other = codes.find((c) => c.post_id !== z1.id);
    const gw = await intento('pantalla del guarda en la web', () =>
      api.companyCode().then((code) => guardWeb(`e2eguarda@${code}.guardas.invalid`)));
    if (gw) {
      await ui.screenshot(gw, 'guarda-1-ronda');
      const t = await ui.text(gw);
      // Solo captura: el guarda web no adopta un turno iniciado por API, así que esta pantalla no se puede afirmar aquí.
      // La tarjeta "Toca la ronda · <puesto>" del guarda se verificó en teléfono real el 2026-12-15 (capturas en el hilo).
      log(`- ℹ️ Pantalla del guarda en la web (solo captura, verificada en teléfono real): ${t.includes('Toca la ronda') ? 'muestra la ronda' : 'no muestra la ronda (límite del guion web)'}`);
    }
    const r1 = await api.rpc('guard', 'patrol_scan', {
      p_id: api.uuid(), p_code: mine.code, p_lat: LAT, p_lng: LNG, p_happened_at: new Date().toISOString(), p_accuracy_m: 8, p_is_mocked: false });
    ok(`Escanea un punto de su zona (${mine.name}): cuenta`, r1.in_round === true, `${r1.scanned} hecho(s), faltan ${r1.missing}`);
    if (other) {
      const r2 = await api.rpc('guard', 'patrol_scan', {
        p_id: api.uuid(), p_code: other.code, p_lat: LAT, p_lng: LNG, p_happened_at: new Date().toISOString(), p_accuracy_m: 8, p_is_mocked: false });
      ok(`Escanea un punto de otra zona (${other.name}): no cuenta`, r2.in_round === false,
        r2.other_zone ? `el servidor dice que es de "${r2.other_zone}"` : 'esa zona no tiene ronda abierta (nadie la tiene)');
    }
    if (gw) {
      await ui.recargar(gw);
      await ui.screenshot(gw, 'guarda-2-tras-escanear');
    }
    await ui.recargar(adm);
    await abrirRondas(adm, 'admin-despues');
  }
})()
  .catch((e) => { failed = true; log(`- ❌ Falló: ${e.message.slice(0, 300)}`); })
  .finally(async () => {
    // Todo apagado otra vez y el sitio de prueba desactivado (no deja alertas ni guardas colgados).
    if (SITE) {
      await intento('entregar el puesto', async () => {
        const posts = await api.rest('admin', `site_posts?site_id=eq.${SITE}&active=eq.true&select=id&order=sort_order`);
        await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: posts[0].id, p_kind: 'delivery', p_items: [] });
      });
      await intento('apagar rondas', () => api.rpc('admin', 'save_patrol_settings', { p_site: SITE, p_data: { enabled: false, by_zone: false } }));
      if (shiftId) {
        await intento('cerrar el turno de prueba', () => api.rest('admin', `shifts?id=eq.${shiftId}`, { method: 'PATCH', body: { cancelled: true, updated_at: new Date().toISOString() } }));
      }
      await intento('quitar al guarda del sitio de prueba', () => api.rpc('admin', 'set_site_guards', { p_site: SITE, p_items: [] }));
      await intento('desactivar el sitio de prueba', () => api.rest('admin', `sites?id=eq.${SITE}`, { method: 'PATCH', body: { active: false } }));
      log(`Al final: rondas apagadas y ${SITE_NAME} desactivado.`);
    }
    fs.writeFileSync(path.join(__dirname, 'informe-rondas.md'), lines.join('\n') + '\n');
    if (gwBrowser) await gwBrowser.close().catch(() => {});
    await ui.close().catch(() => {});
    process.exit(failed ? 1 : 0);
  });
