// modo: simular
// Pasos de "Solo tú puedes" de los PR 199, 200 y 205 que se ven en la web, con tiempos REALES. Lo del APK va en auditoria/emulador/.
module.exports = async (aud) => {
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1);
  await ga.preparar(admin);
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal');
  const LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  const mover = (p, g) => p.ctx.setGeolocation({ latitude: g.lat, longitude: g.lng, accuracy: 10 });
  const sola = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.title === 'Puesto sin guarda' && !a.review_pending && !a.resolved_at);
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const FILA = /Puesto sin guarda · Garita principal/, SONANDO = /Sin atender, también la tiene el administrador/;
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: LEJOS }), mon = await aud.entrar('monitoreo');
    // Como en la vida real, las páginas escuchan la alarma (sin nadie escuchando, sube al administrador al nacer).
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    const turno = async (de, a) => (await admin.post('shifts', { company_id: (await admin.ya()).company_id, site_id: S.id, guard_id: ga.id, post_id: garita,
      notes: 'Prueba de Claude', starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() }))[0].id;
    const t0 = Date.now();
    await turno(t0 - 5 * 60e3, t0 + 3 * 3600e3);
    const manana = t0 + 24 * 3600e3;
    await turno(manana, manana + 3 * 3600e3);
    await ga.iniciar(S.id); await ga.puesto(garita); await ga.conSenal();

    // "Hoy y próximos" va por hora de inicio: la primera fila del guarda es la de hoy y la segunda, la de mañana. La que empezó
    // antes de las 00:00 dice sus dos días y une las horas con "→" en vez de "–".
    const fila = async (n) => { await adm.page.getByText(/(–|→)[^\n]*PRUEBA Pendientes/).nth(n).click({ timeout: 15000 }); await dormir(4000); };
    await paso('205-1 Turnos: el turno de hoy, con el puesto recibido, ofrece "Cerrar turno"', [adm], async () => {
      await pantalla(adm, /Turnos/);
      await fila(0);
      await ui.see(adm, /^Cerrar turno$/m, { timeout: 20000 });
    });
    await paso('205-2 Turnos: el turno de mañana del mismo guarda NO lo ofrece', [adm], async () => {
      await pantalla(adm, /Turnos/);
      await fila(1);
      const t = await ui.see(adm, /Llegada\s+Sin registro/, { timeout: 20000 });
      if (/^Cerrar turno$/m.test(t)) throw mal('ofrece cerrar un turno de otro día', t);
    });
    await paso('200-4 Con el puesto atendido, el supervisor no tiene "Cubrir turno"', [sup], async () => {
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 5000 });
      const f = await ui.see(sup, /Personal y puestos/);
      if (/Cubrir turno/.test(f)) throw mal('ofrece cubrir un puesto atendido', f);
      await ui.tap(sup, /^Personal y puestos/, { wait: 3000 }); await ui.tapText(sup, /^Puestos/, { wait: 3000 });
      const t = await ui.see(sup, /Garita principal/);
      if (/Cubrir turno/.test(t)) throw mal('ofrece cubrir un puesto atendido', t);
    });
    // Con internet la ficha tiene que cargar entera: la bitácora falló meses en silencio (dos o más enlaces a la misma tabla).
    await paso('202-8 La ficha del sitio del supervisor carga completa con internet', [sup], async () => {
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 6000 });
      const t = await ui.see(sup, /Personal y puestos/);
      if (/No se pudo actualizar/.test(t)) throw mal('dice que no se pudo actualizar', t);
    });

    // El guarda se va sin entregar: nace la roja y nadie la toca.
    ga.sinSenal();
    const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: ga.id });
    await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
    const nacio = Date.now();
    await paso('199-8a Recién nacida: roja y con el nombre del puesto para los tres', [adm, sup, mon], async () => {
      for (const p of [adm, sup, mon]) { await pantalla(p, p === mon ? null : /Alertas/); await ui.see(p, FILA, { timeout: 30000 }); }
      await ui.see(adm, /Urgente · actuar ya/);
    });
    await paso('199-8b Al pasar al administrador: supervisor y monitoreo la siguen viendo roja en "Sin atender, también la tiene el administrador"', [adm, sup, mon], async () => {
      await esperar('pasa al administrador', async () => { const a = await sola(); return a && a.case_state === 'escalated'; }, { max: 40 * 60, cada: 10 });
      const m = ((Date.now() - nacio) / 60e3).toFixed(0);
      await pantalla(adm, /Alertas/); await ui.see(adm, FILA, { timeout: 30000 });
      for (const p of [sup, mon]) { await pantalla(p, p === mon ? null : /Alertas/); await ui.see(p, SONANDO, { timeout: 30000 }); await ui.see(p, FILA); }
      return `subió a los ${m} min`;
    });
    await paso('199-9 / 200-8 El supervisor toca "Voy a cubrir": deja de estar en rojo; en la web no hay botón de llegada y lo explica', [sup, mon], async () => {
      await pantalla(sup, /Alertas/);
      await ui.tapText(sup, FILA, { wait: 4000 }); await ui.tap(sup, 'Voy a cubrir', { wait: 3500 });
      await sup.page.getByRole('textbox').last().click(); await sup.page.keyboard.type('Prueba de Claude: voy', { delay: 15 });
      await ui.tap(sup, /^Guardar$/, { wait: 5000 });
      await pantalla(sup, /Inicio/);
      const t = await ui.see(sup, /Va a cubrir PRUEBA Pendientes/, { timeout: 30000 });
      if (!/La llegada se marca sola al entrar al sitio/.test(t)) throw mal('no explica cómo se marca la llegada', t);
      if (/^Llegué al sitio$/m.test(t)) throw mal('la web ofrece el botón "Llegué al sitio"', t);
      await aud.captura(sup, '200-8-web-sin-boton');
      for (const p of [sup, mon]) {
        await pantalla(p, p === mon ? null : /Alertas/); const u = await ui.see(p, FILA, { timeout: 30000 });
        if (SONANDO.test(u)) throw mal(`${p.role} la sigue viendo como sin atender`, u);
      }
    });
    await paso('200-5 El supervisor entra al sitio: pasa solo a "Está cubriendo" y la roja se apaga', [sup, adm], async () => {
      await pantalla(sup, /Inicio/); const t1 = Date.now(); await mover(sup, GEO);
      await ui.see(sup, /Está cubriendo Garita principal/, { timeout: 200000 });
      const s = Math.round((Date.now() - t1) / 1000);
      if (await sola().then((a) => a && a.color === 'rojo')) throw new Error('la alerta sigue en rojo');
      await pantalla(adm, /Alertas/);
      return `a los ${s} s`;
    });
    await paso('200-6 "Me voy": a los 5 min vuelve a sonar "Puesto sin guarda"', [sup, adm], async () => {
      const viejas = (await alertas(admin, S)).filter((a) => a.color === 'rojo' && !a.resolved_at).map((a) => a.id);
      await pantalla(sup, /Inicio/);
      await ui.tap(sup, 'Me voy', { wait: 1500 }); await ui.see(sup, /El relevo no ha llegado: el puesto queda sin nadie/);
      await aud.captura(sup, '200-6-ventana-me-voy');
      await ui.tap(sup, 'Me voy', { wait: 2000 }); const t1 = Date.now();
      await ui.see(sup, /Ya no cubre Garita principal/, { timeout: 20000 });
      const a = await esperar('nace la roja', async () => { const x = await sola(); return x && x.color === 'rojo' && !viejas.includes(x.id) && x; }, { max: 720, cada: 5 });
      const m = (Date.now() - t1) / 60e3;
      for (const p of [sup, adm]) { await pantalla(p, /Alertas/); await ui.see(p, FILA, { timeout: 30000 }); }
      if (m > 6.5) throw new Error(`tardó ${m.toFixed(1)} min`);
      return `a los ${m.toFixed(1)} min, ${a.title}`;
    });
    await paso('199-10a El guarda recibe otra vez: al administrador le queda en "Por decidir falta" y ya no en Urgente', [adm], async () => {
      await ga.iniciar(S.id); await ga.puesto(garita); await ga.conSenal(); await dormir(5000);
      await pantalla(adm, /Alertas/);
      const t = await ui.see(adm, /Por decidir falta \(\d\)/, { timeout: 30000 });
      if (/Urgente · actuar ya/.test(t)) throw mal('sigue en Urgente', t);
      return t.match(/Por decidir falta \(\d\)/)[0];
    });
    await paso('199-10b Decide la falta y la fila sale de la lista', [adm], async () => {
      const cuantas = async () => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.title === 'Puesto sin guarda').length;
      for (let n = await cuantas(), i = 0; n > 0 && i < 3; i++) {
        await pantalla(adm, /Alertas/); await ui.tapText(adm, FILA, { wait: 5000 });
        await ui.tap(adm, /^(Cerrar el caso con resultado|Confirmar falta o justificar)/, { wait: 2500 });
        if (!i) await aud.captura(adm, '199-10-decidir');
        await ui.tap(adm, /^Justificada/, { wait: 800 });
        await adm.page.getByRole('textbox').last().click(); await adm.page.keyboard.type('Prueba de Claude: revisado', { delay: 15 });
        await ui.tap(adm, /^Guardar$/, { wait: 4000 });
        const m = await cuantas(); if (m >= n) throw new Error(`quedaron ${m} abiertas`); n = m;
      }
      await pantalla(adm, /Alertas/); const t = await ui.text(adm);
      if (FILA.test(t)) throw mal('la fila sigue en la lista', t);
    });
  } finally {
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
