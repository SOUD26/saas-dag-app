// modo: simular
// PR 254 en la web: puestos, puntos de ronda y números de emergencia salen en el orden de la empresa, guardar sin cambiar
// nada no los voltea, y los nombres van de la A a la Z. Los nombres no siguen el abecedario a propósito: así se nota si
// una lista sale por nombre, o al revés, en vez de en su orden.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { dormir, persona, paso, guarda, sitio, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), { company_id } = await admin.ya();
  const PUESTOS = ['Puesto Garita', 'Puesto Ronda', 'Puesto Azotea'];
  const PUNTOS = ['Punto Portón', 'Punto Bodega', 'Punto Techo', 'Punto Cancha'];
  const NUMEROS = ['PNC Zona 2', 'PNC Zona 9', 'PNC Zona 1', 'Bomberos Municipales', 'Bomberos Voluntarios'];
  const CLIENTES = ['Mirador', 'Zafiro', 'Alameda'].map((x) => `Cliente ${x}`);
  const S = await sitio(admin, 'PRUEBA Pendientes', PUESTOS, [ga.id], [yoSup.id]);
  await admin.rpc('save_patrol_points', { p_site: S.id, p_points: PUNTOS.map((name) => ({ name, active: true })) });
  await admin.rpc('save_site_emergency', { p_site_id: S.id, p_items: NUMEROS.map((label, i) => ({ kind: label.startsWith('PNC') ? 'police' : 'fire', label, phone: `5555000${i}` })) });
  for (const name of CLIENTES) await admin.post('clients', { company_id, name });

  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim().split('\n');
  const enBase = (tabla, col) => sql(`select ${col} from public.${tabla} where site_id = '${S.id}' and active order by sort_order, ${col}`);
  // Los nombres, de arriba abajo, como se ven: por la posición en la pantalla y no por el orden del texto de la página.
  const deArribaAbajo = (p, nombres) => p.page.evaluate((ns) => {
    const els = [...document.querySelectorAll('flt-semantics, flt-semantics *')];
    const lugar = (n) => els.filter((e) => `${e.getAttribute('aria-label') || ''}\n${e.tagName === 'TEXTAREA' || e.tagName === 'INPUT' ? e.value : e.textContent}`.includes(n))
      .map((e) => e.getBoundingClientRect()).filter((b) => b.width > 0 && b.height > 0).sort((a, b) => a.width * a.height - b.width * b.height)[0];
    return ns.map((n) => [n, lugar(n)]).filter(([, b]) => b).sort((a, b) => a[1].y - b[1].y).map(([n]) => n);
  }, nombres);
  const iguales = async (p, donde, esperado) => {
    let vistos = [];
    for (let i = 0; i < 10; i++) { vistos = await deArribaAbajo(p, esperado); if (vistos.length === esperado.length) break; await dormir(1000); }
    if (vistos.join('|') !== esperado.join('|')) throw Object.assign(new Error(`${donde}: se ve ${vistos.join(', ') || 'nada'} y debe ser ${esperado.join(', ')}`), { screen: await ui.text(p) });
    return vistos.join(', ');
  };
  const abrirSitio = async (p) => { await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 5000 }); };
  const abrir = async (p, pestana, fila) => { await abrirSitio(p); await ui.tap(p, pestana, { wait: 1500 }); await ui.tap(p, fila, { wait: 4000 }); };
  const PERSONAL = /^Personal y puestos/, REGISTROS = /^Registros/, CONFIG = /^Configuración/;
  try {
    const adm = await aud.entrar('company_admin');
    await adm.page.setViewportSize({ width: 1280, height: 2600 }); // la lista entera a la vista, sin deslizar
    aud.anota(`  - ${(await ui.text(adm)).match(/build \d+[^\n]*|v\d+\.\d+[^\n]*/i)?.[0] || 'la pantalla de inicio no dice la versión'}`);

    await paso('254-1a Puestos del sitio, antes de guardar: en el orden en que se crearon', [adm], async () => {
      await abrir(adm, PERSONAL, /^Puestos/);
      return iguales(adm, 'Puestos', PUESTOS);
    });
    for (const vez of [1, 2]) {
      await paso(`254-1b${vez} Guardar sin cambiar nada, vez ${vez}: el orden sigue igual en pantalla y en la base`, [adm], async () => {
        await abrir(adm, CONFIG, /^Datos del sitio y asignar guardas/);
        // Los nombres van en casillas de texto y la web no los deja leer: el orden del editor se mira en la captura.
        await aud.captura(adm, `254-1-editor-vez-${vez}`);
        // El botón va fijo sobre la lista: se toca por su lugar, porque el texto de la página lo da por tapado.
        const b0 = await adm.page.evaluate(() => { const e = [...document.querySelectorAll('flt-semantics[role=button]')].find((x) => /^Guardar cambios$/.test(x.textContent.trim())); const r = e && e.getBoundingClientRect(); return r && { x: r.x + r.width / 2, y: r.y + r.height / 2 }; });
        if (!b0) throw new Error('no está el botón "Guardar cambios"');
        const guardo = adm.page.waitForResponse((r) => /\/rpc\/save_site(\?|$)/.test(r.url()), { timeout: 30000 });
        await adm.page.mouse.click(b0.x, b0.y);
        const resp = await guardo; if (!resp.ok()) throw new Error(`guardar respondió ${resp.status()}`);
        await dormir(4000);
        await abrir(adm, PERSONAL, /^Puestos/);
        const r = await iguales(adm, 'Puestos', PUESTOS);
        const b = enBase('site_posts', 'name'); if (b.join('|') !== PUESTOS.join('|')) throw new Error(`en la base quedó ${b.join(', ')}`);
        return r;
      });
    }

    const abrirRondas = async () => { await abrir(adm, REGISTROS, /^Rondas/); await ui.tapText(adm, /puntos|Sin configurar|Apagad|Cada \d/i, { wait: 4000 }); };
    await paso('254-2a Puntos de ronda, antes: en su orden', [adm], async () => { await abrirRondas(); return iguales(adm, 'Puntos', PUNTOS); });
    await paso('254-2b Desactivar "Punto Bodega": los demás no se mueven, ni en pantalla ni en la base', [adm], async () => {
      const cual = await adm.page.evaluate(() => {
        const els = [...document.querySelectorAll('flt-semantics')];
        const c = (e) => { const b = e.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + b.height / 2, a: b.width * b.height }; };
        const fila = els.filter((e) => `${e.getAttribute('aria-label') || ''}${e.textContent}`.includes('Punto Bodega')).map(c).filter((b) => b.a > 0).sort((a, b) => a.a - b.a)[0];
        const menus = els.filter((e) => /^Mostrar menú$/.test((e.getAttribute('aria-label') || e.textContent || '').trim())).map(c).filter((b) => b.a > 0);
        return fila && menus.sort((a, b) => Math.abs(a.y - fila.y) - Math.abs(b.y - fila.y))[0];
      });
      if (!cual) throw Object.assign(new Error('no encontré el menú del punto'), { screen: await ui.text(adm) });
      await adm.page.mouse.click(cual.x, cual.y); await dormir(1500);
      await ui.tap(adm, /^Desactivar$/, { wait: 5000 });
      const base = () => sql(`select name || case when active then '' else ' (desactivado)' end from public.patrol_points where site_id = '${S.id}' order by sort_order, created_at`);
      const b = base(); const debe = PUNTOS.map((n) => (n === 'Punto Bodega' ? `${n} (desactivado)` : n));
      if (b.join('|') !== debe.join('|')) throw new Error(`en la base quedó ${b.join(', ')}`);
      await abrirRondas(); return iguales(adm, 'Puntos', PUNTOS);
    });

    await paso('254-3a Números de emergencia, antes: en el orden de la empresa', [adm], async () => { await abrir(adm, CONFIG, /^Números de emergencia/); return iguales(adm, 'Números', NUMEROS); });
    await paso('254-3b Editar los números y guardar sin cambiar nada: siguen en su orden', [adm], async () => {
      await ui.tap(adm, /^Editar$/, { wait: 2500 }); await ui.tap(adm, /^Guardar$/, { wait: 5000 });
      await abrir(adm, CONFIG, /^Números de emergencia/); await iguales(adm, 'Números', NUMEROS);
      const b = enBase('site_emergency_numbers', 'label'); if (b.join('|') !== NUMEROS.join('|')) throw new Error(`en la base quedó ${b.join(', ')}`);
      return b.join(', ');
    });

    await paso('254-4a Personal: los guardas de la A a la Z', [adm], async () => { await pantalla(adm, /^Personal/); return iguales(adm, 'Personal', [ga.nombre, gb.nombre, gc.nombre].sort()); });
    await paso('254-4b Clientes: de la A a la Z', [adm], async () => { await pantalla(adm, /^Clientes/); return iguales(adm, 'Clientes', [...CLIENTES].sort()); });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
