// modo: simular
// PR 213 en la web, con tiempos reales: "Voy a cubrir" recién terminado un turno, el motivo a la vista, la roja de "Me voy",
// "Mandar a alguien" de monitoreo, "Cambiar a quien va", "No puedo llegar" (el guarda va por la misma puerta que su teléfono)
// y "nadie va". Lo que el guarda VE en su teléfono va en auditoria/emulador/pr213-218-guarda.js.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const idSup = (await supervisor.ya()).id, nomSup = (await supervisor.ya()).nombre, nomMon = (await monitoreo.ya()).nombre;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  const mover = (p, g) => p.ctx.setGeolocation({ latitude: g.lat, longitude: g.lng, accuracy: 10 });
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const avisos = (id, patron) => sql(`select count(*) from public.push_outbox where user_id = '${id}' and title ~ '${patron}'`) * 1;
  const dePuesto = async (post) => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => a.post_id === post && /Puesto sin guarda|sigue sin guarda|relevo no llegó/.test(a.title) && !a.resolved_at);
  const una = async (post) => { const r = await dePuesto(post); return r.find((a) => !a.review_pending) || r[0]; };
  const debeFallar = async (que, fn, patron) => {
    try { await fn(); } catch (e) { if (patron.test(`${e.status} ${e.message}`)) return String(e.message).slice(0, 140); throw new Error(`${que}: falló, pero con otro motivo: ${String(e.message).slice(0, 200)}`); }
    throw new Error(`${que}: el servidor lo aceptó`);
  };
  const FILA = (n) => new RegExp(`Puesto sin guarda · ${n}`);
  const abrir = async (p, n) => { await pantalla(p, p.role === 'monitoreo' ? null : /Alertas/); await ui.tapText(p, FILA(n), { wait: 4500 }); return ui.text(p); };
  // Al administrador la fila de Alertas le abre el expediente; si ahí no está el botón de cubrir, se busca un toque más adentro.
  let adentro = false;
  const abrirCubrir = async (p, n) => {
    let t = await abrir(p, n);
    if (p.role === 'company_admin' && !/Voy a cubrir|Cambiar a quien va/.test(t) && /Conversación del caso/.test(t)) {
      await ui.tap(p, /^Conversación del caso/, { wait: 4500 }); t = `${t}\n${await ui.text(p)}`;
      if (!adentro && /Voy a cubrir|Cambiar a quien va/.test(t)) { adentro = true; aud.anota('  - OJO (pantalla): al administrador, "Voy a cubrir" / "Cambiar a quien va" no salen al abrir la alerta desde Alertas; están un toque más adentro, en "Conversación del caso"'); }
    }
    return t;
  };
  const cerrarHoja = async (p) => { await p.page.keyboard.press('Escape'); await dormir(800); };
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  const seVa = async (g) => { const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id }); if (v) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' }); };
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: LEJOS }), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    const { company_id } = await admin.ya();
    const turno = async (g, post, de, a) => (await admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: post, notes: 'Prueba de Claude', starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() }))[0].id;

    // ---- 1 a 4: recién terminado un turno sin relevo ----
    const fin = Date.now() + 3 * 60e3;
    await turno(ga, garita, fin - 3 * 3600e3, fin);
    await ga.iniciar(S.id); await ga.puesto(garita); await ga.conSenal();
    await paso('213-1 El turno termina sin entregar y el guarda se va: roja "Puesto sin guarda · Garita principal"', [sup, adm], async () => {
      await dormir(Math.max(0, fin - Date.now()) + 20e3);
      ga.sinSenal(); await seVa(ga);
      const a = await esperar('nace la roja', async () => { const x = await una(garita); return x && x.color === 'rojo' && x; }, { max: 420 });
      for (const p of [sup, adm]) { await pantalla(p, /Alertas/); await ui.see(p, FILA('Garita principal'), { timeout: 30000 }); }
      return `${a.title} · ${a.detail || ''}`.slice(0, 200);
    });
    await paso('213-2 Supervisor, en la primera hora: "Voy a cubrir" abre "Cubrir Garita principal" (el puesto), no el turno que ya terminó', [sup], async () => {
      await abrir(sup, 'Garita principal'); await ui.tap(sup, 'Voy a cubrir', { wait: 3500 });
      const t = await ui.see(sup, /En cuántos minutos llega al sitio/);
      if (!/Cubrir Garita principal/.test(t)) throw mal('la ventana no nombra el puesto', t);
      if (/Turno de /.test(t)) throw mal('ofrece cubrir el turno terminado', t);
    });
    await paso('213-4 Sin motivo: "Escriba el motivo" se lee dentro de la ventana y no guarda', [sup], async () => {
      await ui.tap(sup, /^Guardar$/, { wait: 2500 });
      const t = await ui.see(sup, /Escriba el motivo \(mínimo 3 letras\)/);
      if (!/En cuántos minutos llega al sitio/.test(t)) throw mal('la ventana se cerró', t);
      if ((await una(garita)).cover_state) throw new Error('quedó en camino sin motivo');
    });
    await paso('213-3 Con motivo guarda: la roja pasa a amarillo "en camino" para los tres', [sup, adm, mon], async () => {
      await sup.page.getByRole('textbox').last().click(); await sup.page.keyboard.type('Prueba de Claude: voy', { delay: 15 });
      await ui.tap(sup, /^Guardar$/, { wait: 5000 });
      const a = await esperar('queda en camino', async () => { const x = await una(garita); return x && x.cover_state === 'en_camino' && x; }, { max: 30 });
      if (a.color !== 'amarillo') throw new Error(`quedó ${a.color}`);
      for (const p of [adm, mon]) { const t = await abrir(p, 'Garita principal'); if (!new RegExp(`${nomSup} (ya )?va en camino a cubrir el puesto|En camino: ${nomSup}`).test(t)) throw mal(`${p.role} no lee quién va`, t); if (/^(Voy a cubrir|Mandar a alguien)$/m.test(t)) throw mal(`a ${p.role} se le ofrece cubrir encima`, t); await cerrarHoja(p); }
      return `${a.color}/${a.cover_state}`;
    });

    // ---- 5 y 6: llega, se va, y la roja nueva trae el botón ----
    await paso('213-5a Llega: la alerta dice que ya está en el puesto', [sup, adm], async () => {
      await pantalla(sup, /Inicio/); await mover(sup, GEO);
      await ui.see(sup, /Está cubriendo Garita principal/, { timeout: 200000 });
      const t = await abrir(adm, 'Garita principal');
      if (!new RegExp(`Cubierto: ${nomSup} ya está en el puesto`).test(t)) throw mal('no lo dice', t);
      if (/^(Voy a cubrir|Cambiar a quien va)$/m.test(t)) throw mal('ofrece cubrir o cambiar a quien ya llegó', t);
      await cerrarHoja(adm);
    });
    let nueva;
    await paso('213-5b "Me voy" sin relevo: nace una roja nueva (5 a 6 min) que trae "Voy a cubrir" para supervisor y administrador', [sup, adm], async () => {
      const viejas = (await alertas(admin, S)).map((a) => a.id);
      await pantalla(sup, /Inicio/); await ui.tap(sup, 'Me voy', { wait: 1500 }); await ui.tap(sup, 'Me voy', { wait: 2000 }); const t0 = Date.now();
      await mover(sup, LEJOS);
      nueva = await esperar('nace la roja', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.color === 'rojo' && a.title === 'Puesto sin guarda' && !viejas.includes(a.id)), { max: 720, cada: 5 });
      const m = (Date.now() - t0) / 60e3;
      for (const x of await alertas(admin, S, '&case_state=neq.closed')) if (viejas.includes(x.id)) await admin.rpc('case_close', { p_alert_id: x.id, p_outcome: 'justified', p_note: 'Prueba de Claude: caso anterior' }).catch((e) => aud.anota(`  - cierre del caso anterior: ${e.message.slice(0, 120)}`));
      for (const p of [sup, adm]) { const t = await abrirCubrir(p, 'Garita principal'); if (!/Voy a cubrir/.test(t)) throw mal(`a ${p.role} la roja nueva no le trae "Voy a cubrir"`, t); await cerrarHoja(p); }
      if (m < 4.5 || m > 6.5) throw new Error(`sonó a los ${m.toFixed(1)} min`);
      return `a los ${m.toFixed(1)} min`;
    });
    await paso('213-6 Monitoreo: esa roja no ofrece "Voy a cubrir"; ofrece "Mandar a alguien"', [mon], async () => {
      const t = await abrir(mon, 'Garita principal');
      if (/Voy a cubrir/.test(t)) throw mal('a monitoreo le ofrece "Voy a cubrir"', t);
      if (!/Mandar a alguien/.test(t)) throw mal('no ofrece "Mandar a alguien"', t);
    });

    // ---- 10a: monitoreo manda a un guarda ----
    await paso('213-10a Monitoreo manda a Guarda Dos: no se puede elegir a sí mismo, y el supervisor lee quién va y quién lo mandó', [mon, sup], async () => {
      await ui.tap(mon, 'Mandar a alguien', { wait: 3500 });
      const t = await ui.see(mon, /En cuántos minutos llega al sitio/);
      if (/Yo \((supervisor|administrador)\)/.test(t)) throw mal('monitoreo puede elegirse a sí mismo', t);
      await ui.tap(mon, new RegExp(`^${gb.nombre}`), { wait: 800 });
      await mon.page.getByRole('textbox').last().click(); await mon.page.keyboard.type('Prueba de Claude: el supervisor no responde', { delay: 12 });
      await ui.tap(mon, /^Guardar$/, { wait: 5000 });
      await esperar('queda en camino', async () => (await una(garita))?.cover_state === 'en_camino', { max: 30 });
      if (!(await gb.rpc('my_cover_pending', {})).length) throw new Error('al guarda no le figura que va a cubrir');
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 6000 });
      const u = await ui.see(sup, new RegExp(`En camino: ${gb.nombre}[^\\n]*lo mandó ${nomMon}`), { timeout: 30000 });
      return u.match(new RegExp(`En camino: ${gb.nombre}[^\\n]*`))[0];
    });
    await paso('213-ataque Monitoreo no cubre en persona ni por fuera de la pantalla, y un guarda no manda a nadie', [], async () => {
      const a = await debeFallar('monitoreo se manda a sí mismo', () => monitoreo.rpc('site_cover_open', { p_site: S.id, p_covered_by: null, p_until: hasta(120), p_note: 'ataque', p_eta: hasta(10), p_post: porton, p_replace: false }), /./);
      const b = await debeFallar('un guarda manda a otro', () => ga.rpc('site_cover_open', { p_site: S.id, p_covered_by: gc.id, p_until: hasta(120), p_note: 'ataque', p_eta: hasta(10), p_post: garita, p_replace: true }), /./);
      const c = await debeFallar('un guarda que no va avisa que no llega', async () => gc.rpc('cover_cant_arrive', { p_shift: (await gb.rpc('my_cover_pending', {}))[0].shift_id, p_reason: 'averia' }), /no va en camino/);
      if ((await gb.rpc('my_cover_pending', {})).length !== 1) throw new Error('el ataque cambió quién va');
      return `${a} | ${b} | ${c}`;
    });

    // ---- 7: cambiar a quien va ----
    await paso('213-7 Administrador abre la alerta: lee que Guarda Dos ya va, sin "Voy a cubrir", con "Cambiar a quien va"; confirma y manda a Guarda Tres; a Guarda Dos se le avisa "Ya no vaya"', [adm], async () => {
      const t = await abrirCubrir(adm, 'Garita principal');
      if (!new RegExp(`${gb.nombre} ya va en camino a cubrir el puesto \\(lo mandó ${nomMon}\\)|En camino: ${gb.nombre}[^\\n]*lo mandó ${nomMon}|${gb.nombre} va en camino a cubrir el puesto[\\s\\S]{0,60}Lo mandó ${nomMon}`).test(t)) throw mal('no dice quién va ni quién lo mandó', t);
      if (/^Voy a cubrir$/m.test(t)) throw mal('ofrece "Voy a cubrir" encima de quien va', t);
      await ui.tap(adm, 'Cambiar a quien va', { wait: 3000 });
      const q = await ui.see(adm, /¿Quiere reemplazarlo\?/);
      if (!new RegExp(gb.nombre).test(q)) throw mal('la pregunta no nombra a quien va', q);
      await aud.captura(adm, '213-7-pregunta');
      await ui.tap(adm, /^Sí, reemplazarlo$/, { wait: 3500 });
      await ui.see(adm, /En cuántos minutos llega al sitio/);
      await ui.tap(adm, new RegExp(`^${gc.nombre}`), { wait: 800 });
      await adm.page.getByRole('textbox').last().click(); await adm.page.keyboard.type('Prueba de Claude: va otro', { delay: 12 });
      await ui.tap(adm, /^Guardar$/, { wait: 5000 });
      await esperar('va Guarda Tres', async () => (await gc.rpc('my_cover_pending', {})).length === 1, { max: 30 });
      if ((await gb.rpc('my_cover_pending', {})).length) throw new Error('a Guarda Dos le sigue figurando "Va a cubrir"');
      const n = avisos(gb.id, 'Ya no vaya a Garita principal'); if (n !== 1) throw new Error(`avisos "Ya no vaya" a Guarda Dos: ${n}`);
      return 'aviso "Ya no vaya" en la cola de Guarda Dos: 1';
    });
    await paso('213-10b Monitoreo intenta "Cambiar a quien va" sobre quien mandó la administración: le dice que no puede', [mon], async () => {
      const t = await abrir(mon, 'Garita principal');
      if (!/Cambiar a quien va/.test(t)) return 'a monitoreo ni siquiera se le ofrece el botón';
      await ui.tap(mon, 'Cambiar a quien va', { wait: 3000 });
      const u = await ui.see(mon, /Solo el supervisor del sitio o la administración pueden cambiarlo/);
      await aud.captura(mon, '213-10b-no-puede'); await ui.tap(mon, /^Entendido$/, { wait: 1000 }).catch(() => {});
      await debeFallar('monitoreo lo cambia por fuera de la pantalla', () => monitoreo.rpc('site_cover_open', { p_site: S.id, p_covered_by: gb.id, p_until: hasta(120), p_note: 'ataque', p_eta: hasta(10), p_post: garita, p_replace: true }), /./);
      if ((await gc.rpc('my_cover_pending', {})).length !== 1) throw new Error('monitoreo logró cambiarlo');
      return (u.match(/[^\n]*ya va en camino[^\n]*/) || [''])[0];
    });

    // ---- 8: no puedo llegar ----
    let caso;
    await paso('213-8 Guarda Tres avisa "No puedo llegar · Accidente o avería": roja al instante, con el motivo, para supervisor, monitoreo y administrador, y vuelve "Voy a cubrir"', [sup, mon, adm], async () => {
      const [p] = await gc.rpc('my_cover_pending', {}); const t0 = Date.now();
      const r = await gc.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'averia', p_happened_at: new Date().toISOString() });
      caso = await una(garita);
      if (caso.color !== 'rojo' || caso.cover_state !== 'tarde' || caso.case_state !== 'escalated') throw new Error(`la alerta quedó ${caso.color}/${caso.cover_state}/${caso.case_state}`);
      const r2 = await gc.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'averia' });
      if (!r2.already) throw new Error(`repetirlo no dice "ya": ${JSON.stringify(r2)}`);
      const ms = Date.now() - t0;
      const sono = await admin.rpc('alert_rings', { p_alert: caso.id });
      for (const x of [sup, mon, adm]) {
        const t = await abrirCubrir(x, 'Garita principal');
        if (!/no puede llegar[^\n]*Accidente o avería|Accidente o avería/.test(t)) throw mal(`${x.role} no lee el motivo`, t);
        if (!new RegExp(x === mon ? 'Mandar a alguien' : 'Voy a cubrir').test(t)) throw mal(`a ${x.role} no le vuelve el botón de cubrir`, t);
        await cerrarHoja(x);
      }
      return `respuesta ${JSON.stringify(r)} en ${ms} ms; a quién se avisó: ${sono.map((x) => `${x.name} (${x.role}) timbre ${x.ring} ${String(x.at).slice(11, 19)}`).join(' · ').slice(0, 700)}`;
    });
    await paso('213-8b Monitoreo mandó a alguien y ese avisa que no llega: a monitoreo también le llega (quien lo mandó se entera siempre)', [], async () => {
      await monitoreo.rpc('site_cover_open', { p_site: S.id, p_covered_by: gb.id, p_until: hasta(120), p_note: 'Prueba de Claude: otra vez', p_eta: hasta(10), p_post: garita, p_replace: false });
      const [p] = await gb.rpc('my_cover_pending', {});
      await gb.rpc('cover_cant_arrive', { p_shift: p.shift_id, p_reason: 'otro', p_note: 'se ponchó la moto' });
      const a = await una(garita); if (a.color !== 'rojo' || a.cover_state !== 'tarde') throw new Error(`quedó ${a.color}/${a.cover_state}`);
      const sono = JSON.stringify(await admin.rpc('alert_rings', { p_alert: a.id }));
      const idMon = (await monitoreo.ya()).id;
      if (!sono.includes(idMon) && !sono.includes(nomMon) && !avisos(idMon, 'no puede llegar')) throw new Error(`a monitoreo no le quedó ningún aviso: ${sono.slice(0, 400)}`);
      await debeFallar('"otro" sin decir qué pasó', async () => { await monitoreo.rpc('site_cover_open', { p_site: S.id, p_covered_by: gc.id, p_until: hasta(120), p_note: 'Prueba de Claude: tercera', p_eta: hasta(10), p_post: garita, p_replace: false }); const [q] = await gc.rpc('my_cover_pending', {}); await gc.rpc('cover_cant_arrive', { p_shift: q.shift_id, p_reason: 'otro', p_note: ' ' }); }, /por qué no puede llegar/);
      const [q] = await gc.rpc('my_cover_pending', {}); await gc.rpc('cover_cant_arrive', { p_shift: q.shift_id, p_reason: 'emergencia' });
    });

    // ---- 11: nadie va y nadie avisa ----
    await paso('213-11 El supervisor manda a Guarda Dos a cubrir un turno al que le quedan 4 min y nadie va: al terminar, en un minuto vuelve a rojo y suena; al guarda se le avisa que su ida ya no cuenta', [sup, mon, adm], async () => {
      // Un turno dura una hora o más (private.shift_fits), así que este empezó hace una hora. Va en Portón porque en Garita se encimaría con el del paso 213-1.
      const acaba = Date.now() + 4 * 60e3;
      const id = await turno(gc, porton, acaba - 65 * 60e3, acaba);
      // Su hora de llegada va después de que termina el turno: si va antes, la roja vuelve porque no llegó, y no se mide lo que pasa al terminar.
      await esperar('nace la roja de Portón', async () => una(porton), { max: 90 });
      await esperar('el supervisor lo manda', async () => { try { await supervisor.rpc('shift_cover', { p_shift: id, p_covered_by: gb.id, p_from: new Date().toISOString(), p_note: 'Prueba de Claude: quedan minutos', p_eta: hasta(10), p_replace: false }); return true; } catch (e) { if (/no ha empezado|todavía/i.test(e.message)) return false; throw e; } }, { max: 60 });
      const a0 = await una(porton); if (a0.cover_state !== 'en_camino') throw new Error(`no quedó en camino: ${a0.color}/${a0.cover_state}`);
      const a = await esperar('vuelve a rojo', async () => { const x = await una(porton); return x && x.color === 'rojo' && x.cover_state !== 'en_camino' && x; }, { max: 6 * 60, cada: 5 });
      const tarde = (Date.now() - acaba) / 1000;
      const n = await esperar('aviso al guarda', async () => sql(`select count(*) from public.push_outbox where user_id = '${gb.id}' and body ~ 'terminó o fue cancelado'`) * 1, { max: 90 }).catch(() => 0);
      for (const x of [sup, mon, adm]) { const t = await abrirCubrir(x, 'Portón'); if (!new RegExp(x === mon ? 'Mandar a alguien' : 'Voy a cubrir').test(t)) throw mal(`a ${x.role} no le vuelve el botón`, t); await cerrarHoja(x); }
      if ((await gb.rpc('my_cover_pending', {})).length) throw new Error('al guarda le sigue figurando "Va a cubrir" un turno que ya terminó');
      if (!n) throw new Error('al guarda no se le avisó que su ida ya no cuenta');
      if (tarde < 0) throw new Error(`volvió a rojo ${Math.round(-tarde)} s antes de terminar el turno: no fue porque terminó`);
      if (tarde > 130) throw new Error(`volvió a rojo ${Math.round(tarde)} s después de terminar el turno`);
      return `rojo ${Math.round(tarde)} s después de terminar el turno · ${a.detail || ''}`.slice(0, 260);
    });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
