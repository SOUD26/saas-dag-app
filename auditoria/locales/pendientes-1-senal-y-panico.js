// modo: simular
// Lista de Isaac sin el teléfono, parte 1: PR 195 (un guarda mudo no queda tapado), PR 193 (tarjeta, corte a mano, GPS,
// ahorro de batería, pánico a distancia) y el paso 7 del PR 197 (el relevo no llegó a los 30 min). Tiempos REALES.
module.exports = async (aud) => {
  const { GEO, uuid, dormir, min, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, atrasarRecepcion, pantalla, resultados, leToca, entrar } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitor = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id], [idSup]);
  const R = await sitio(admin, 'PRUEBA Relevo', ['Garita principal'], [gb.id, gc.id], [idSup]);
  try {
    // ---- 197-7: gb tiene el puesto, a gc le toca y no llega. Corre de fondo; se mira al final. ----
    // Su turno empezó hace 3 horas y termina en 2 minutos, justo cuando empieza el de gc: en un puesto los turnos no se enciman.
    const garitaR = R.puesto('Garita principal'), empieza = Date.parse((await leToca(admin, R, gb, garitaR, 2 / 60, 185)).ends_at);
    await gb.iniciar(R.id); await gb.puesto(garitaR); await gb.conSenal();
    // Quien recibió hasta 2 h antes del turno cuenta como el relevo que llegó (private.is_relief_for): para ser "el
    // anterior que se quedó" tiene que llevar más. Es lo único que se atrasa a mano, en esta base desechable.
    atrasarRecepcion(gb.id, 3);
    await admin.post('shifts', { company_id: (await admin.ya()).company_id, site_id: R.id, guard_id: gc.id, notes: 'Prueba de Claude',
      starts_at: new Date(empieza).toISOString(), ends_at: new Date(empieza + 6 * 3600e3).toISOString() });

    await entrar(admin, S, ga, S.puesto('Garita principal'));
    aud.anota(`- respuesta al primer latido: ${JSON.stringify(await ga.conSenal())}`);
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: GEO }), mon = await aud.entrar('monitoreo');
    const SENAL = 'Sin señales del guarda', GPS = 'Guarda sin ubicación';
    const abierta = async (t, no = []) => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.title === t && !a.reviewed_at && !no.includes(a.id));
    const latidos = async (n) => { for (let i = 0; i < n; i++) { await dormir(20e3); await ga.latido(); } };
    await latidos(2);

    // ---- 195 y 193-5/6/7 ----
    let a1, corte;
    await paso('193-5a Sin señal: a los 6 min nace "Sin señales"', [], async () => {
      ga.sinSenal(); corte = ga.ultimo;
      a1 = await esperar('nace Sin señales', () => abierta(SENAL), { max: 660, cada: 10 });
      return `a los ${min(corte)} min, ${a1.severity}`;
    });
    await pantalla(adm, /Alertas/); await aud.captura(adm, 'sin-senales-admin');
    await pantalla(sup, /Alertas/); await aud.captura(sup, 'sin-senales-supervisor');
    if (a1) {
      await ga.latido({ power: ga.corte('modo_avion', corte) }); await ga.conSenal();
      await paso('193-5b Vuelve la señal: las dos webs dicen "Volvió sola · falta la respuesta del guarda"', [adm, sup], async () => {
        for (const p of [adm, sup]) { await pantalla(p, /Alertas/); await ui.see(p, /Volvió sola · falta la respuesta del guarda/, { timeout: 30000 }); }
      });
      await paso('193-6 El guarda dice "No había señal": la lista del administrador dice "No coincide", sin abrir', [adm], async () => {
        await ga.rpc('guard_return_answer', { p_alert: a1.id, p_reason: 'sin_cobertura' });
        await pantalla(adm, /Alertas/);
        const t = await ui.see(adm, /No coincide: el guarda dijo[^\n]*modo avión activado a mano[^\n]*/, { timeout: 30000 });
        return t.match(/No coincide:[^\n]*/)[0];
      });
      await paso('193-7 Corte a mano: el supervisor no tiene botón de cerrar', [sup], async () => {
        await pantalla(sup, /Alertas/);
        await ui.tapText(sup, /Sin señales del guarda/, { wait: 5000 });
        const t = await ui.see(sup, /Expediente/, { timeout: 20000 });
        if (/Cerrar el caso con resultado|Confirmar falta o justificar/.test(t)) throw Object.assign(new Error('el supervisor ve el botón de cerrar'), { screen: t });
        const no = await supervisor.rpc('case_close', { p_alert_id: a1.id, p_outcome: 'justified', p_note: 'intento del supervisor' }).then(() => null, (e) => e.message);
        if (!no) throw new Error('la base dejó cerrar al supervisor');
        return 'ni la pantalla lo ofrece ni la base lo acepta';
      });
      await paso('195-2 El administrador cierra el caso desde la pantalla', [adm], async () => {
        await ui.tapText(adm, /Sin señales del guarda/, { wait: 5000 });
        await ui.tap(adm, /^(Cerrar el caso con resultado|Confirmar falta o justificar)/, { wait: 2500 });
        await aud.captura(adm, 'admin-cierra-dialogo');
        await ui.tap(adm, /^Justificada/, { wait: 800 });
        await adm.page.getByRole('textbox').last().click(); await adm.page.keyboard.type('Prueba de Claude: revisado', { delay: 15 });
        await ui.tap(adm, /^Guardar$/, { wait: 4000 });
        const [x] = (await alertas(admin, S)).filter((a) => a.id === a1.id);
        if (x.case_state !== 'closed') throw new Error(`el caso quedó ${x.case_state}`);
      });
      await admin.rpc('case_close', { p_alert_id: a1.id, p_outcome: 'justified', p_note: 'Prueba de Claude' }).catch(() => {});

      // ---- 195-3/4: se vuelve a apagar enseguida ----
      let a2;
      await ga.latido(); ga.sinSenal(); corte = ga.ultimo;
      await paso('195-4 Se vuelve a apagar enseguida: alerta NUEVA a los 6 a 8 min, sin esperar 30', [], async () => {
        a2 = await esperar('nace otra Sin señales', () => abierta(SENAL, [a1.id]), { max: 780, cada: 10 });
        const m = (new Date(a2.created_at) - new Date(corte)) / 60e3;
        if (m > 9) throw new Error(`salió a los ${m.toFixed(1)} min`);
        return `a los ${m.toFixed(1)} min del último latido`;
      });
      for (const [p, n] of [[adm, 'admin'], [sup, 'supervisor'], [mon, 'monitoreo']]) { await pantalla(p, p === mon ? null : /Alertas/); await aud.captura(p, `195-alerta-nueva-${n}`); }

      // ---- 193-12: la cierra el supervisor con el teléfono todavía mudo ----
      if (a2) {
        await paso('193-12 El supervisor la cierra con el teléfono mudo; al volver le nace al administrador un caso con número', [adm], async () => {
          await supervisor.rpc('case_close', { p_alert_id: a2.id, p_outcome: 'justified', p_note: 'Lo llamé y está bien' });
          await dormir(5000);
          await ga.latido({ power: ga.corte('modo_avion', corte) }); await ga.conSenal();
          const n = await esperar('caso nuevo del administrador', () => abierta(SENAL, [a1.id, a2.id]), { max: 60 });
          if (n.case_no == null || n.related_alert_id !== a2.id) throw new Error(`caso sin número o sin ligar: ${JSON.stringify(n)}`);
          await pantalla(adm, /Alertas/);
          await ui.see(adm, /Cortado a mano: se supo cuando ya la habían cerrado/, { timeout: 30000 });
          return `caso #${n.case_no}: ${n.detail}`;
        });
      }
    }

    // ---- 193-2/3: GPS y permiso ----
    for (const [num, que, perms] of [['193-2', 'GPS apagado', { gps_on: false }], ['193-3', 'permiso de ubicación quitado', { location: 'denied' }]]) {
      await paso(`${num} ${que}: "Sin ubicación" en menos de 1 min 30 s`, [], async () => {
        await ga.conSenal(); const viejas = (await alertas(admin, S)).map((a) => a.id); const t0 = Date.now();
        await ga.conSenal(perms); await dormir(35e3); await ga.latido();
        const a = await esperar('nace Sin ubicación', () => abierta(GPS, viejas), { max: 150, cada: 3 });
        const s = Math.round((new Date(a.created_at) - t0) / 1000);
        await ga.conSenal();
        // El caso de 193-12 ya lo tenía la administración hace menos de 30 minutos: es el mismo guarda, así que esta nace también con ella,
        // y ahí no se cierra sola. Dice que volvió y espera a una persona. Si hubiera nacido en el primer paso, se cierra sola.
        const conAdmin = a.case_state === 'escalated';
        const fin = await esperar('se anota que volvió la ubicación', async () => {
          const [x] = (await alertas(admin, S)).filter((y) => y.id === a.id);
          return conAdmin ? x.cause_ended_at && x : x.case_state === 'closed' && x;
        }, { max: 150 });
        if (s > 90) throw new Error(`tardó ${s} s`);
        if (!conAdmin) return `a los ${s} s, y se cerró sola al volver`;
        if (fin.case_state !== 'escalated') throw new Error(`estaba con la administración y quedó ${fin.case_state} sin que nadie la cerrara`);
        await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude: la ubicación volvió' });
        return `a los ${s} s, con la administración por ser el mismo guarda; dice que volvió y la cierra el administrador`;
      });
    }
    await paso('193-4 Ahorro de batería: el supervisor lo ve al tocar al guarda en la tarjeta del sitio', [sup], async () => {
      await ga.conSenal({ power_save: true });
      await pantalla(sup, /Inicio/); await ui.tapText(sup, /Garita principal/, { wait: 5000 });
      await ui.see(sup, /ahorro de batería encendido/, { timeout: 30000 });
    });
    await ga.conSenal();

    // ---- 193-11/13/9: pánico a distancia ----
    const p1 = uuid(), p2 = uuid();
    const panico = (id) => ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    const cerrar = async (id) => {
      const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_state`);
      if (a && a.case_state !== 'closed') await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude en staging' });
    };
    await pantalla(sup); await pantalla(mon);
    await panico(p1);
    await paso('193-11 Monitoreo toca ATENDIENDO: "LO ATIENDE USTED", sin llegada; el supervisor lee "Lo atiende a distancia"', [mon, sup], async () => {
      await ui.see(mon, /PÁNICO[\s\S]*ATENDIENDO/, { timeout: 60000 });
      await ui.tap(mon, /ATENDIENDO/, { wait: 4000 });
      const t = await ui.see(mon, /LO ATIENDE USTED/, { timeout: 20000 });
      if (/LLEGUÉ AL SITIO/.test(t)) throw Object.assign(new Error('a monitoreo le ofrece marcar llegada'), { screen: t });
      await ui.tap(sup, /^(OCULTAR|VER CASO Y MÁS OPCIONES)/, { wait: 3000, timeout: 5000 }).catch(() => {});
      await pantalla(sup, /Alertas/);
      const u = await ui.see(sup, /a distancia/i, { timeout: 45000 });
      if (/Todo atendido/.test(u)) throw Object.assign(new Error('dice "Todo atendido" con el pánico abierto'), { screen: u });
      return (u.match(/[^\n]*a distancia[^\n]*/i) || [''])[0];
    });
    await paso('193-13 El administrador cierra el pánico: la pastilla se va de monitoreo en menos de 20 s', [mon], async () => {
      await ui.tap(mon, /^OCULTAR/, { wait: 1500, timeout: 5000 }).catch(() => {});
      await ui.see(mon, /LO ATIENDE USTED/, { timeout: 10000 }); await aud.captura(mon, 'monitoreo-pastilla');
      await cerrar(p1); const t0 = Date.now();
      while (/LO ATIENDE USTED/.test(await ui.text(mon))) { if (Date.now() - t0 > 60000) throw new Error('a los 60 s sigue'); await dormir(500); }
      const s = Math.round((Date.now() - t0) / 1000);
      if (s > 20) throw new Error(`tardó ${s} s`);
      return `${s} s`;
    });
    await panico(p2); await cerrar(p2);
    await paso('193-9 Dos pánicos seguidos: al guarda le faltan los dos informes', [], async () => {
      const c = await ga.rpc('guard_context', {}); const n = await ga.rpc('guard_pending_report_count', {});
      const juntos = JSON.stringify(c);
      if (n < 2 || !juntos.includes(p1) || !juntos.includes(p2)) throw new Error(`el teléfono recibe ${n} pendientes`);
      return `${n} pendientes`;
    });
    for (const id of [p1, p2]) await ga.rpc('submit_incident_report', { p_id: uuid(), p_site_id: S.id, p_panic_id: id, p_data: { what: 'Prueba de Claude', injured: false, shots: false }, p_happened_at: new Date().toISOString() }).catch((e) => aud.anota(`  - informe: ${e.message.slice(0, 150)}`));

    await paso('197-7 El relevo no llega: a los 30 min la roja dice quién sigue en el puesto', [], async () => {
      const a = await esperar('nace la roja de los 30 min', async () => (await alertas(admin, R)).find((x) => /^El relevo no llegó \(30 min\)/.test(x.title)), { max: Math.max(60, (empieza + 36 * 60e3 - Date.now()) / 1000), cada: 10 });
      if (a.severity !== 'red' || !a.title.includes(gb.nombre)) throw new Error(JSON.stringify(a));
      return `"${a.title}" a los ${((Date.now() - empieza) / 60e3).toFixed(1)} min`;
    });
    await pantalla(sup, /Alertas/); await aud.captura(sup, '197-7-supervisor');
  } finally {
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await limpiar(admin, R, [gb]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
