// Fase aparte (NO bloquea el simulacro): mira en pantalla lo que la web puede cubrir con las otras cuentas de
// PRUEBA Claude. No inventa pasos: toca solo lo que existe y anota lo visto con captura y texto de la pantalla.
// Resultado: e2e/informe-fase-nueva.md  (cada línea: Visto / No visto / No se pudo probar, y de quién creemos la falla).
const fs = require('fs');
const path = require('path');
const ui = require('./ui');
const api = require('./api');
const setup = require('./setup');
const SITE_GEO = { lat: 14.6407, lng: -90.5133 };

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
    // Siembra por API (pocos datos exactos): un pase de visita del condómino y un intento de permiso de obra.
    let pase = null; let unidad = null;
    try {
      const casas = await api.rpc('condomino', 'my_homes');
      unidad = (Array.isArray(casas) ? casas : casas?.homes || [])[0]?.unit_id || (Array.isArray(casas) ? casas[0]?.id : null);
      if (!unidad) throw new Error('no se encontró la casa del condómino: ' + JSON.stringify(casas).slice(0, 120));
      const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Guatemala' });
      pase = await api.rpc('condomino', 'save_visit_pass', { p_id: null, p_unit: unidad, p_data: { kind: 'visit', person_name: 'E2E Visita Prueba', plate: '', doc_last4: '', valid_from: hoy, valid_to: hoy, time_from: '00:00', time_to: '23:59' } });
      anota('condomino', 'crea un pase de visita (por API)', 'Visto', `id ${String(pase).slice(0, 8)}`);
    } catch (e) { anota('condomino', 'crea un pase de visita (por API)', 'No se pudo probar', e.message.slice(0, 200)); }
    let obra = null;
    try {
      const hoy = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Guatemala' });
      obra = await api.rpc('condomino', 'request_works_permit', { p_unit: unidad, p_data: { description: 'E2E permiso de obra', starts_on: hoy, ends_on: hoy, time_from: '08:00', time_to: '12:00', days: [1, 2, 3, 4, 5], workers: [{ person_name: 'E2E Albanil', doc_last4: '4321' }] } });
      anota('condomino', 'pide permiso de obra (por API)', 'Visto');
    } catch (e) { anota('condomino', 'pide permiso de obra (por API)', 'No se pudo probar', 'La cuenta de prueba no es titular: ' + e.message.slice(0, 160)); }

    // (b) condómino: pantalla de permisos
    try {
      const co = await ui.person('condomino');
      if (pase) {
        await mirar(co, 'condomino', 've su pase de visita', /E2E Visita Prueba/);
        try { await api.rpc('condomino', 'cancel_visit_pass', { p_id: pase }); anota('condomino', 'cancela el pase (por API)', 'Visto'); } catch (e) { anota('condomino', 'cancela el pase (por API)', 'No se pudo probar', e.message.slice(0, 160)); }
        await ui.recargar(co);
        await mirar(co, 'condomino', 'el pase cancelado ya no está', /E2E Visita Prueba/, { ausente: true });
      }
      await mirar(co, 'condomino', 've su casa y los permisos', /Permiso|Casa|Visita/i);
      // El condómino de prueba no es titular: no tiene "Pedir permiso"; se comprueba lo que sí tiene (Anunciar visita).
      await mirar(co, 'condomino', 'puede anunciar una visita', /Anunciar visita/);
    } catch (e) { anota('condomino', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (a) cliente: Obras, "Aprobar"
    try {
      const cl = await ui.person('cliente');
      await mirar(cl, 'cliente', 've su pantalla', /Obras|Permiso|Condominio|Sitio/i);
      await mirar(cl, 'cliente', 'Obras muestra "Aprobar"', /Aprobar/, { tocar: /Obras/ });
      if (obra) { try { await api.rpc('condomino', 'cancel_works_permit', { p_id: obra }); anota('condomino', 'cancela el permiso de obra sembrado (por API)', 'Visto'); } catch (e) { anota('condomino', 'cancela el permiso de obra sembrado (por API)', 'No se pudo probar', e.message.slice(0, 160)); } }
    } catch (e) { anota('cliente', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (c) monitoreo: vista del sitio sin botón de cerrar de más
    try {
      const mo = await ui.person('monitoreo');
      await mirar(mo, 'monitoreo', 've el sitio de prueba', /PRUEBA Sitio B/);
      await mirar(mo, 'monitoreo', 'no tiene botón de cerrar caso', /Cerrar el caso|Confirmar falta|Cerrar alerta/, { ausente: true });
    } catch (e) { anota('monitoreo', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }

    // (d) admin: "Hora por revisar". Se siembra: turno de hace 5 min, el guarda llega y su teléfono avisa que el reloj cambió.
    try {
      await setup.reset();
      await setup.createShift(5);
      await api.rpc('guard', 'record_verification', {
        p_client_id: api.uuid(), p_site_id: api.SITE, p_device_id: null, p_kind: 'shift_start', p_method: 'password_fallback',
        p_face_score: null, p_matched_guard_id: null, p_lat: SITE_GEO.lat, p_lng: SITE_GEO.lng,
        p_fallback_reason: 'reconocimiento facial no instalado', p_photo_path: null, p_happened_at: new Date().toISOString(),
      });
      const n = await api.rpc('guard', 'report_clock_jump', { p_id: api.uuid(), p_since: new Date(Date.now() - 3600e3).toISOString(), p_offset_s: 3600 });
      anota('admin', 'se siembra un reloj alterado (por API)', 'Visto', `llegadas marcadas: ${n}`);
    } catch (e) { anota('admin', 'se siembra un reloj alterado (por API)', 'No se pudo probar', e.message.slice(0, 200)); }
    try {
      const ad = await ui.person('admin');
      await mirar(ad, 'admin', 'Turnos abre', /Turnos|Turno/, { tocar: /^Turnos/ });
      // La lista trae muchos turnos cancelados de corridas anteriores y el de hoy queda abajo: se baja hasta verlo.
      let tt = '';
      for (let i = 0; i < 12 && !/Hora por revisar/.test(tt); i++) {
        await ad.page.mouse.move(550, 500);
        await ad.page.mouse.wheel(0, 900);
        await ad.page.waitForTimeout(700);
        tt = await ui.text(ad);
      }
      await mirar(ad, 'admin', '"Hora por revisar" aparece', /Hora por revisar/, { espera: 3000 });
    } catch (e) { anota('admin', 'entrar', 'No se pudo probar', e.message.slice(0, 160)); }
  } finally {
    try { await setup.reset(); } catch {}
    await ui.close();
    const md = ['# Fase nueva (no bloquea)', '', '| Quién | Qué | Resultado | Nota (texto en pantalla si no se vio) |', '|---|---|---|---|',
      ...filas.map((f) => `| ${f.quien} | ${f.que} | ${f.estado} | ${f.nota.replace(/\|/g, '/')} |`), ''].join('\n');
    fs.writeFileSync(path.join(__dirname, 'informe-fase-nueva.md'), md);
    console.log(md);
  }
})().catch((e) => { console.log('La fase nueva se cayó: ' + e.message); process.exit(0); });
