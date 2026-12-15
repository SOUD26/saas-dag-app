// Prueba de punta a punta de "Rondas por zona" (PR 97) contra la web publicada y la base real,
// SOLO en la empresa de prueba ("PRUEBA Claude (borrar)", sitio "PRUEBA Sitio B").
// Enciende las rondas por zona, crea puntos en 2 zonas, el guarda de prueba recibe su puesto, espera a que
// nazca su ronda (30 min, el mínimo), escanea un punto suyo y uno de otra zona, y toma capturas del
// administrador y del guarda. Al final lo deja todo apagado (no afecta al simulacro).
const fs = require('fs');
const path = require('path');
const api = require('./api');
const ui = require('./ui');
const { createShift } = require('./setup');

const SITE = api.SITE;
const lines = [];
const log = (s) => { console.log(s); lines.push(s); };
const ok = (name, cond, extra = '') => log(`- ${cond ? '✅' : '❌'} ${name}${extra ? ' · ' + extra : ''}`);

async function intento(nombre, f) {
  try { return await f(); } catch (e) { log(`- ⚠️ ${nombre}: ${e.message.slice(0, 200)}`); return null; }
}

async function guardWeb(email) {
  const ctx = await (await ui.launch()).newContext({
    viewport: { width: 412, height: 900 }, locale: 'es-GT', timezoneId: 'America/Guatemala',
    geolocation: { latitude: 14.6407, longitude: -90.5133, accuracy: 10 }, permissions: ['geolocation'],
  });
  const page = await ctx.newPage();
  const p = { role: 'guarda', ctx, page, log: [] };
  await page.goto(process.env.E2E_BASE || 'https://saas-dag.pages.dev/');
  await page.waitForSelector('flt-glass-pane', { state: 'attached', timeout: 90000 });
  await page.waitForTimeout(1500);
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.waitForTimeout(1000);
  await page.getByRole('textbox').first().fill(email);
  await page.getByRole('textbox').nth(1).click();
  await page.waitForTimeout(700);
  await page.keyboard.type(api.password(), { delay: 12 });
  await page.getByRole('button', { name: 'Ingresar' }).click();
  await page.waitForTimeout(12000);
  return p;
}

async function admin() {
  return ui.person('admin');
}

async function abrirRondas(p, etiqueta) {
  await intento(`${etiqueta}: abrir Sitios`, () => ui.tapText(p, /^Sitios$/, { wait: 3000 }));
  await ui.screenshot(p, `${etiqueta}-1-sitios`);
  await intento(`${etiqueta}: abrir PRUEBA Sitio B`, () => ui.tapText(p, /PRUEBA Sitio B/, { wait: 4000 }));
  await ui.screenshot(p, `${etiqueta}-2-ficha`);
  await intento(`${etiqueta}: pestaña Registros`, () => ui.tapText(p, /^Registros/, { wait: 2500 }));
  await intento(`${etiqueta}: Rondas con QR`, () => ui.tapText(p, /Rondas con QR/, { wait: 3000 }));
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

(async () => {
  log('## Rondas por zona: prueba en la empresa de prueba (PRUEBA Sitio B)');
  const g = (await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
  const posts = await api.rest('admin', `site_posts?site_id=eq.${SITE}&active=eq.true&select=id,name&order=sort_order`);
  log(`Puestos del sitio: ${posts.map((x) => x.name).join(', ') || '(ninguno)'}`);
  const z1 = posts[0];
  const z2 = posts[1] || null;
  if (!z1) throw new Error('El sitio de prueba no tiene puestos');

  await intento('turno del guarda', () => createShift(5));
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
      ok('El guarda ve "Toca la ronda · ' + z1.name + '"', t.includes('Toca la ronda') && t.includes(z1.name));
    }
    const r1 = await api.rpc('guard', 'patrol_scan', {
      p_id: api.uuid(), p_code: mine.code, p_lat: 14.6407, p_lng: -90.5133, p_happened_at: new Date().toISOString(), p_accuracy_m: 8, p_is_mocked: false });
    ok(`Escanea un punto de su zona (${mine.name}): cuenta`, r1.in_round === true, `${r1.scanned} hecho(s), faltan ${r1.missing}`);
    if (other) {
      const r2 = await api.rpc('guard', 'patrol_scan', {
        p_id: api.uuid(), p_code: other.code, p_lat: 14.6407, p_lng: -90.5133, p_happened_at: new Date().toISOString(), p_accuracy_m: 8, p_is_mocked: false });
      ok(`Escanea un punto de otra zona (${other.name}): no cuenta y dice cuál es`, r2.in_round === false, `respuesta: zona "${r2.other_zone}"`);
    }
    if (gw) {
      await ui.recargar(gw);
      await ui.screenshot(gw, 'guarda-2-tras-escanear');
    }
    await ui.recargar(adm);
    await abrirRondas(adm, 'admin-despues');
  }
})()
  .catch((e) => log(`- ❌ Falló: ${e.message.slice(0, 300)}`))
  .finally(async () => {
    // Todo apagado otra vez: el sitio queda como estaba para el simulacro.
    await intento('entregar el puesto', async () => {
      const posts = await api.rest('admin', `site_posts?site_id=eq.${SITE}&active=eq.true&select=id&order=sort_order`);
      await api.rpc('guard', 'record_handover', { p_client_id: api.uuid(), p_post_id: posts[0].id, p_kind: 'delivery', p_items: [] });
    });
    await intento('apagar rondas', () => api.rpc('admin', 'save_patrol_settings', { p_site: SITE, p_data: { enabled: false, by_zone: false } }));
    await intento('quitar el puesto fijo del guarda', async () => {
      const g = (await api.rest('admin', 'profiles?username=eq.e2eguarda&select=id'))[0].id;
      await api.rpc('admin', 'set_site_guards', { p_site: SITE, p_items: [{ guard_id: g, post_id: null }] });
    });
    log('Al final: rondas apagadas en PRUEBA Sitio B.');
    fs.writeFileSync(path.join(__dirname, 'informe-rondas.md'), lines.join('\n') + '\n');
    await ui.close();
  });
