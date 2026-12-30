// modo: simular
// Lista de Isaac sin el teléfono, parte 2: PR 194 (cerrar desde la web el turno de quien se fue) y PR 197 ("Voy a cubrir" por puesto).
module.exports = async (aud) => {
  const { GEO, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id], [idSup]);
  // El supervisor ve un solo sitio: así "Abrir el sitio" en su Inicio no tiene pierde.
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const rojas = async () => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.title === 'Puesto sin guarda' && !a.review_pending);
  const cerrarApi = async (g, s = S) => {
    const v = await admin.rpc('duty_close_preview', { p_site: s.id, p_guard: g.id });
    return admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
  };
  let T;
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: { ...GEO, lat: GEO.lat + 0.1 } }); // lejos: al entrar al sitio, la llegada se marca sola
    await admin.post('shifts', { company_id: (await admin.ya()).company_id, site_id: S.id, guard_id: ga.id, post_id: garita, notes: 'Prueba de Claude',
      starts_at: new Date(Date.now() - 5 * 60e3).toISOString(), ends_at: new Date(Date.now() + 6 * 3600e3).toISOString() });
    await ga.iniciar(S.id); await ga.puesto(garita); await ga.latido();
    const ficha = async (p) => { await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 5000 }); };

    await paso('194-1 Turnos, ese turno: ofrece "Cerrar turno" porque recibió el puesto para él (lo decide el servidor)', [adm], async () => {
      await pantalla(adm, /Turnos/);
      await ui.tapText(adm, new RegExp(`${ga.nombre}[^\\n]*PRUEBA Pendientes|PRUEBA Pendientes`), { wait: 4000 });
      const t = await ui.see(adm, /Cerrar turno/, { timeout: 20000 });
      if (/No se pudo|no cargó/.test(t)) throw Object.assign(new Error('el detalle dice que algo no cargó'), { screen: t });
    });
    await paso('194-2 Administrador: Sitios, el sitio, Hoy, "Cerrar turno" al lado del guarda', [adm], async () => {
      await ficha(adm); await ui.see(adm, new RegExp(ga.nombre)); await ui.tap(adm, /^Cerrar turno$/, { wait: 3000 });
      await ui.see(adm, /¿Cerrar el turno de /);
    });
    await paso('194-3 La ventana dice el último reporte, sin motivo no deja, y con motivo cierra', [adm], async () => {
      const t = await ui.see(adm, /Último reporte de su teléfono[^\n]*/);
      if (!/Escriba el motivo/.test(t)) throw Object.assign(new Error('sin motivo el botón no dice "Escriba el motivo"'), { screen: t });
      await ui.tap(adm, /^Se fue sin entregar$/, { wait: 1000 }); await ui.tap(adm, /^Cerrar turno$/, { wait: 5000 });
      if (await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: ga.id })) throw new Error('el guarda sigue con el puesto');
      return t.match(/Último reporte de su teléfono[^\n]*/)[0];
    });
    await paso('194-4 Ya no sale en turno y hay UNA sola roja "Puesto sin guarda", también para el supervisor', [adm, sup], async () => {
      const r = await rojas();
      if (r.length !== 1 || r[0].color !== 'rojo') throw new Error(JSON.stringify(r));
      await ficha(adm);
      const t = await ui.text(adm); if (/Cerrar turno/.test(t)) throw Object.assign(new Error('la ficha todavía ofrece "Cerrar turno"'), { screen: t });
      await pantalla(sup, /Alertas/); await ui.see(sup, /Puesto sin guarda/);
    });
    await paso('194-5/6 El servidor le dice al teléfono que ya no tiene puesto y por qué', [], async () => {
      const b = await ga.latido(), e = await ga.rpc('guard_duty_ended', {});
      if (b.on_post !== false && !b.off_turn) throw new Error(`latido: ${JSON.stringify(b)}`);
      if (!e || e.reason !== 'admin_closed' || e.post_id !== garita) throw new Error(`motivo: ${JSON.stringify(e)}`);
      return `${e.reason}, ${e.post}`;
    });
    await paso('194-7 Turnos, ese turno: "Cierre sin entrega" con motivo, nombre y hora, y ya no ofrece "Cerrar turno"', [adm], async () => {
      await pantalla(adm, /Turnos/);
      await ui.tapText(adm, new RegExp(`${ga.nombre}[^\\n]*PRUEBA Pendientes|PRUEBA Pendientes`), { wait: 4000 });
      const t = await ui.see(adm, /Cierre sin entrega[\s\S]{0,40}Cerrado por admin[^\n]*/, { timeout: 20000 });
      if (/^Cerrar turno$/m.test(await ui.text(adm))) throw Object.assign(new Error('el detalle todavía ofrece "Cerrar turno" y el guarda ya no tiene el puesto'), { screen: t });
      return t.match(/Cerrado por admin[^\n]*/)[0];
    });
    // Recibir otra vez tiene dos finales (`private.fault_to_decide`), según si la roja ya había pasado a administración, sola por su
    // reloj o porque el puesto venía con historia. En los dos el puesto tiene guarda, deja de sonar y la falta queda por decidir.
    // El 194-8 comprueba el que salga; el 194-8b, al final del guion, provoca el otro.
    const delPuesto = (s) => alertas(admin, s, '&case_state=neq.closed&source=eq.relief');
    const recibir = async (s, post) => {
      await ga.iniciar(s.id); await ga.puesto(post);
      if (await ga.rpc('guard_duty_ended', {})) throw new Error('al teléfono le sigue diciendo que le cerraron el turno');
    };
    let pasada;
    const comprobarFinal = async (s) => {
      const c = await delPuesto(s), x = c[0];
      const bien = c.length === 1 && x.review_pending && (pasada ? x.case_state === 'escalated' && !x.resolved_at && x.cover_state === 'cubierto' : x.case_state === 'open' && !!x.resolved_at);
      if (!bien) throw new Error(`se esperaba un solo caso, ${pasada ? 'en administración y cubierto' : 'resuelto'}, con la falta por decidir; hay ${c.length}: ${JSON.stringify(c.map((y) => ({ id: y.id.slice(0, 8), title: y.title, case_state: y.case_state, review_pending: y.review_pending, resolved_at: y.resolved_at, cover_state: y.cover_state, created_at: y.created_at })))}`);
      // El puesto ya tiene guarda: en ninguna pantalla sigue como urgente.
      await pantalla(adm, /Alertas/);
      const t = await ui.see(adm, /Por decidir falta \(1\)/);
      if (/Urgente · actuar ya/.test(t)) throw Object.assign(new Error('el administrador la sigue viendo en "Urgente · actuar ya"'), { screen: t });
      await pantalla(sup, /Alertas/);
      // La del supervisor se pone al día con el aviso en vivo: se espera a que cambie antes de mirar lo que no debe decir.
      const v = await ui.see(sup, pasada ? /En manos del administrador \(1\)/ : /Por decidir falta \(1\)/, { timeout: 30000 });
      if (/Nadie la atiende|nadie atiende|Sin atender, también/.test(v)) throw Object.assign(new Error('el supervisor sigue leyendo que nadie la atiende, con el puesto ya recibido'), { screen: v });
      return `${pasada ? 'ya la tenía administración' : 'aún no había pasado'}: ${x.title} (${x.color}, ${x.cover_state})`;
    };
    await paso('194-8 El guarda recibe otra vez: la roja deja de urgir y la falta sigue por decidir', [adm, sup], async () => {
      await recibir(S, garita);
      pasada = (await delPuesto(S))[0]?.case_state === 'escalated';
      return comprobarFinal(S);
    });
    await paso('194-9 Otro guarda recibe el mismo puesto: al primero le dice quién lo recibió', [], async () => {
      await gb.iniciar(S.id); await gb.puesto(garita);
      const e = await ga.rpc('guard_duty_ended', {});
      if (!e || e.reason !== 'displaced' || e.by !== gb.nombre) throw new Error(JSON.stringify(e));
      return `lo recibió ${e.by}`;
    });

    // ---- 197 ----
    await paso('197-1 Garita y Portón sin nadie: DOS rojas "Puesto sin guarda", y cada fila dice su puesto', [sup, adm], async () => {
      await cerrarApi(gb); await ga.puesto(porton); await cerrarApi(ga);
      const r = await rojas();
      if (r.length !== 2 || new Set(r.map((a) => a.post_id)).size !== 2 || r.some((a) => a.color !== 'rojo')) throw new Error(JSON.stringify(r));
      for (const p of [adm, sup]) {
        await pantalla(p, /Alertas/);
        await ui.see(p, /Puesto sin guarda · Garita principal/); await ui.see(p, /Puesto sin guarda · Portón/);
      }
    });
    let va, otro;
    await paso('197-2/3 "Voy a cubrir" nombra el puesto; ese pasa a "En camino" y el otro sigue en rojo', [sup, adm], async () => {
      await ui.tapText(sup, /Puesto sin guarda[\s\S]*PRUEBA Pendientes|PRUEBA Pendientes[\s\S]*Puesto sin guarda/, { wait: 4000 }); await ui.tap(sup, 'Voy a cubrir', { wait: 3500 });
      const n = (await ui.see(sup, /Cubrir (Garita principal|Portón)/)).match(/Cubrir (Garita principal|Portón)/)[1];
      va = S.puesto(n); otro = va === garita ? porton : garita;
      await sup.page.getByRole('textbox').last().click(); await sup.page.keyboard.type('Prueba de Claude: voy', { delay: 15 });
      await ui.tap(sup, /^Guardar$/, { wait: 5000 });
      const r = await rojas(), x = r.find((a) => a.post_id === va), y = r.find((a) => a.post_id === otro);
      if (x?.cover_state !== 'en_camino' || y?.color !== 'rojo' || y?.cover_state) throw new Error(JSON.stringify(r));
      await pantalla(sup, /Alertas/); await pantalla(adm, /Alertas/); await ui.see(adm, /En camino/);
      return `ventana "Cubrir ${n}"`;
    });
    const cubriendo = () => admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${idSup}&cancelled=eq.false&select=id`);
    if (va) {
      await paso('197-4 Reciben el OTRO puesto: el supervisor sigue en camino', [], async () => {
        await ga.iniciar(S.id); await ga.puesto(otro);
        if (!(await cubriendo()).length) throw new Error('lo liberó');
        if ((await rojas()).find((a) => a.post_id === va)?.cover_state !== 'en_camino') throw new Error('la alerta ya no está en camino');
      });
      await paso('197-5 Otro guarda recibe el puesto que iba a cubrir: el supervisor queda libre', [sup], async () => {
        await gb.iniciar(S.id); await gb.puesto(va);
        await esperar('queda libre', async () => !(await cubriendo()).length, { max: 90 });
        await pantalla(sup, /Inicio/);
        const t = await ui.text(sup); if (/Va a cubrir PRUEBA Pendientes/.test(t)) throw Object.assign(new Error('la franja "Va a cubrir" sigue'), { screen: t });
      });
    }
    await paso('197-6 Ficha del sitio: con los dos puestos cubiertos no hay "Cubrir turno"; solos, pregunta a cuál va', [sup], async () => {
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 5000 });
      const antes = await ui.text(sup); if (/Cubrir turno/.test(antes)) throw Object.assign(new Error('ofrece cubrir sin ningún puesto solo'), { screen: antes });
      await cerrarApi(ga); await cerrarApi(gb);
      await esperar('dos rojas otra vez', async () => (await rojas()).filter((a) => a.color === 'rojo').length === 2, { max: 60 });
      await ui.recargar(sup); await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 5000 });
      await ui.tap(sup, /^Cubrir turno/, { wait: 4000 });
      const t = await ui.see(sup, /¿Qué (puesto|turno) cubre\?/);
      if (!/Garita principal/.test(t) || !/Portón/.test(t)) throw Object.assign(new Error('no nombra los dos puestos'), { screen: t });
    });
    // El otro final va en un sitio aparte: un puesto que ya tuvo un caso arriba nace ya en administración, y ahí "todavía no había
    // pasado" no se puede provocar.
    await paso('194-8b Lo mismo por el otro final: la roja que ya pasó a administración, o la que todavía no', [adm, sup], async () => {
      if (pasada === undefined) throw new Error('el 194-8 no llegó a recibir: no se sabe cuál es el otro final');
      pasada = !pasada;
      for (const g of [ga, gb]) if ((await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id }))?.reception_id) await cerrarApi(g);
      // Fuera los casos y turnos de antes, para que en las pantallas quede uno solo.
      for (const c of await alertas(admin, S, '&case_state=neq.closed')) await admin.rpc('case_close', { p_alert_id: c.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
      for (const x of await admin.get(`shifts?site_id=eq.${S.id}&cancelled=eq.false&select=id`)) await admin.patch(`shifts?id=eq.${x.id}`, { cancelled: true });
      await admin.rpc('set_site_supervisors', { p_site: S.id, p_supervisor_ids: [] });
      T = await sitio(admin, 'PRUEBA Pendientes Dos', ['Bodega'], [ga.id], [idSup]);
      const bodega = T.puesto('Bodega');
      await recibir(T, bodega); await ga.latido();
      // Para que no haya pasado: se cierra y se recibe lejos del cambio de minuto, que es cuando corre el reloj.
      if (!pasada) await esperar('lejos del cambio de minuto', async () => { const n = new Date().getSeconds(); return n >= 5 && n <= 40; }, { max: 40, cada: 1 });
      await cerrarApi(ga, T);
      if (pasada) {
        const [c] = await delPuesto(T);
        if (c && c.case_state !== 'escalated') await supervisor.rpc('case_escalate', { p_alert_id: c.id, p_note: 'Prueba de Claude' });
      }
      await recibir(T, bodega);
      return comprobarFinal(T);
    });
  } finally {
    for (const s of [S, T]) if (s) await limpiar(admin, s, [ga, gb]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
