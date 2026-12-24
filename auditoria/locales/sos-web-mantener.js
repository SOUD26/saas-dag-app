// modo: simular
// ¿Mantener SOS 2 s en la WEB dispara el pánico? Supervisor y administrador, en Chrome, con ratón, con dedo (pantalla
// táctil) y con teclado. Se cuenta SOLO lo que llega al servidor por el botón: aquí nada se envía por otra puerta.
module.exports = async (aud) => {
  const { dormir, persona, paso, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin');
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const abiertos = async (id) => admin.get(`panic_events?sender_id=eq.${id}&order=created_at.desc&select=id,created_at,closed_at,guard_cancel_at`);
  const cerrar = async (id) => { for (const e of await abiertos(id)) if (!e.closed_at) { const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${e.id}&select=id,case_state`); if (a && a.case_state !== 'closed') await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' }).catch((x) => aud.anota(`  - cierre: ${String(x.message).slice(0, 120)}`)); } };
  // Dónde está el botón y qué hay encima de él para el navegador.
  const boton = (p) => p.page.evaluate(() => {
    const els = [...document.querySelectorAll('flt-semantics, flt-semantics *')].filter((e) => /Pánico: mantenga/.test(`${e.getAttribute('aria-label') || ''} ${e.textContent || ''}`) || /^SOS(\s*mantener 2 s)?$/.test((e.textContent || '').trim()));
    const cajas = els.map((e) => ({ e, b: e.getBoundingClientRect() })).filter((x) => x.b.width > 0).sort((a, b) => a.b.width * a.b.height - b.b.width * b.b.height);
    if (!cajas.length) return null;
    const { e, b } = cajas[0]; const x = b.x + b.width / 2, y = b.y + b.height / 2; const arriba = document.elementFromPoint(x, y);
    return { x, y, w: Math.round(b.width), h: Math.round(b.height), nodo: `${e.tagName} role=${e.getAttribute('role')} label=${(e.getAttribute('aria-label') || e.textContent || '').trim().slice(0, 40)} pe=${getComputedStyle(e).pointerEvents}`,
      encima: arriba ? `${arriba.tagName} role=${arriba.getAttribute('role')} label=${(arriba.getAttribute('aria-label') || '').slice(0, 40)} pe=${getComputedStyle(arriba).pointerEvents}` : 'nada', n: cajas.length };
  });
  const formas = {
    raton: async (p, c) => { await p.page.mouse.move(c.x, c.y); await p.page.mouse.down(); await dormir(2800); await p.page.mouse.up(); },
    'raton-sin-mover-antes': async (p, c) => { await p.page.mouse.move(c.x - 200, c.y + 150); await dormir(300); await p.page.mouse.move(c.x, c.y, { steps: 12 }); await dormir(700); await p.page.mouse.down(); await dormir(3500); await p.page.mouse.up(); },
    dedo: async (p, c) => {
      const cdp = await p.ctx.newCDPSession(p.page);
      const pt = [{ x: Math.round(c.x), y: Math.round(c.y), id: 1, radiusX: 4, radiusY: 4, force: 1 }];
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: pt }); await dormir(2800);
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] }); await cdp.detach().catch(() => {});
    },
    teclado: async (p) => { for (let i = 0; i < 40; i++) { await p.page.keyboard.press('Tab'); const en = await p.page.evaluate(() => (document.activeElement?.getAttribute('aria-label') || document.activeElement?.textContent || '').trim()); if (/^SOS|Pánico/.test(en)) break; } await p.page.keyboard.down('Enter'); await dormir(2800); await p.page.keyboard.up('Enter'); await p.page.keyboard.down('Space'); await dormir(2800); await p.page.keyboard.up('Space'); },
  };
  for (const [rol, nombre, ancho] of [['supervisor', 'Supervisor', null], ['company_admin', 'Administrador', null], ['company_admin', 'Administrador en pantalla angosta (como teléfono)', { width: 400, height: 860 }]]) {
    const p = await aud.entrar(rol);
    const yo = await persona(rol).ya();
    if (ancho) await p.page.setViewportSize(ancho);
    for (const [forma, hacer] of Object.entries(formas)) {
      await paso(`SOS-web ${nombre}, ${forma}: mantener 2 s envía el pánico`, [p], async () => {
        await cerrar(yo.id); await pantalla(p, null);
        const antes = (await abiertos(yo.id)).length;
        let c = null; for (let i = 0; i < 20 && !c; i++) { c = await boton(p); if (!c) await dormir(1000); }
        if (!c) throw mal('no hay botón SOS en esta pantalla', await ui.text(p));
        await hacer(p, c);
        let visto = '';
        for (let i = 0; i < 14 && !/FUE UN ERROR|No se pudo enviar|enviad|Enviando/i.test(visto); i++) { await dormir(700); visto = await ui.text(p); }
        await aud.captura(p, `sos-web-${rol}-${ancho ? 'angosta-' : ''}${forma}`);
        await dormir(9000);
        const n = (await abiertos(yo.id)).length - antes;
        const pantallaDijo = (visto.match(/FUE UN ERROR|No se pudo enviar[^\n]*|[^\n]*(enviad|Enviando)[^\n]*/i) || ['nada'])[0].slice(0, 90);
        const dato = `botón ${c.w}x${c.h} en (${Math.round(c.x)}, ${Math.round(c.y)}) · nodo: ${c.nodo} · encima: ${c.encima} · la pantalla dijo: ${pantallaDijo} · pánicos nuevos en el servidor: ${n}`;
        await p.page.keyboard.press('Escape').catch(() => {});
        if (n < 1) throw mal(`no llegó ningún pánico al servidor · ${dato}`, await ui.text(p));
        if (n > 1) throw new Error(`llegaron ${n} pánicos por un solo toque · ${dato}`);
        return dato;
      });
    }
    await cerrar(yo.id);
    await p.ctx.close().catch(() => {});
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
