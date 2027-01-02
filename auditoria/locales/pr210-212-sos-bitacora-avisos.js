// modo: simular
// PR 210 y 212 en la web, por la pantalla y con tiempos reales: el SOS en ruta apretado con el botón (supervisor y
// administrador), "VOY EN CAMINO" y "LLEGUÉ" lejos y junto, el caso propio que cierra otra persona (con uno y con dos
// administradores), la bitácora del sitio con el nombre de quien anotó y los avisos a tiempo (entrega sin relevo a los
// 5-6 min; turno no iniciado a menos de 1 min de vencer la tolerancia, también con tolerancia 0).
// El simulacro (pasos 10c y 10d) ya prueba lo mismo por API: aquí se mira lo que se ve y se ataca por los lados.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const crypto = require('crypto');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados, entrar } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoAdm = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón');
  const LEJOS = { ...GEO, lat: GEO.lat + 0.02 }; // unos 2 km
  const mover = (p, g) => p.ctx.setGeolocation({ latitude: g.lat, longitude: g.lng, accuracy: 10 });
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const debeFallar = async (que, fn, patron) => {
    try { await fn(); } catch (e) { if (patron.test(`${e.status} ${e.message}`)) return String(e.message).slice(0, 120); throw new Error(`${que}: falló, pero con otro motivo: ${String(e.message).slice(0, 200)}`); }
    throw new Error(`${que}: el servidor lo aceptó`);
  };
  const ALARMA = /SOS DEL|VOY EN CAMINO|ATENDIENDO|VER CASO Y MÁS OPCIONES/;
  // Mantener el botón SOS con el ratón, como el dedo: 2 s. Devuelve false si el botón no se halló o no reaccionó.
  const mantenerSOS = async (p) => {
    const buscar = () => p.page.evaluate(() => {
      const els = [...document.querySelectorAll('flt-semantics, flt-semantics *')].filter((e) => /Pánico: mantenga/.test(`${e.getAttribute('aria-label') || ''} ${e.textContent || ''}`) || /^SOS(\s*mantener 2 s)?$/.test((e.textContent || '').trim()));
      if (!els.length) return null;
      const r = els.map((e) => e.getBoundingClientRect()).filter((b) => b.width > 0).sort((a, b) => a.width * a.height - b.width * b.height)[0];
      return r ? { x: r.x + r.width / 2, y: r.y + r.height / 2 } : null;
    });
    let caja = null; for (let i = 0; i < 20 && !caja; i++) { caja = await buscar(); if (!caja) await dormir(1000); }
    if (!caja) return false;
    await p.page.mouse.move(caja.x, caja.y); await p.page.mouse.down(); await dormir(2700); await p.page.mouse.up();
    const de = p.role === 'supervisor' ? yoSup.id : yoAdm.id;
    for (let i = 0; i < 9; i++) { await dormir(2000); if ((await admin.get(`panic_events?sender_id=eq.${de}&closed_at=is.null&select=id`)).length) return true; }
    return false;
  };
  const panicoDe = async (id) => (await admin.get(`panic_events?sender_id=eq.${id}&closed_at=is.null&order=created_at.desc&limit=1&select=id,site_id,attended_at,created_at`))[0];
  const casoDe = async (pid) => (await admin.get(`alerts?source=eq.panic&source_id=eq.${pid}&select=id,case_no,case_state`))[0];
  const abrirCasoPropio = async (p) => {
    await p.page.keyboard.press('Escape'); await dormir(600);
    await pantalla(p, /Alertas/);
    await ui.tap(p, /^En curso/, { wait: 1500, timeout: 4000 }).catch(() => {});
    // La fila del caso: "PÁNICO Alerta desde hoy 5:53 PM · …" (supervisor) o "#2 · PÁNICO hace un momento" (administrador); no el aviso fijo de arriba.
    const c = await p.page.evaluate(() => {
      const els = [...document.querySelectorAll('flt-semantics, flt-semantics *')].filter((e) => /PÁNICO\s+(Alerta desde|hoy|ayer|hace)/.test(`${e.getAttribute('aria-label') || ''} ${e.textContent || ''}`));
      const r = els.map((e) => e.getBoundingClientRect()).filter((b) => b.width > 0 && b.height > 0).sort((x, y) => x.width * x.height - y.width * y.height)[0];
      return r ? { x: r.x + Math.min(r.width / 2, 160), y: r.y + r.height / 2 } : null;
    });
    if (c) { await p.page.mouse.click(c.x, c.y); await dormir(4500); } else aud.anota(`  - ${p.role}: no hallé la fila del pánico en Alertas`);
    return ui.text(p);
  };
  const sinAlarmas = async (ps) => { for (const p of ps) await esperar(`la alarma se va de ${p.role}`, async () => !ALARMA.test(await ui.text(p)), { max: 90, cada: 3 }); };
  let segundo = null;
  try {
    const adm = await aud.entrar('company_admin', 'sg', { geo: LEJOS }), sup = await aud.entrar('supervisor', 'sg', { geo: GEO }), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});

    // ---------- SOS en ruta del supervisor, por el botón ----------
    let p1 = null;
    await paso('212-1 Supervisor mantiene SOS 2 s en la web: sale sin preguntar el sitio y él no recibe su propia alarma', [sup], async () => {
      await pantalla(sup, null);
      const toque = await mantenerSOS(sup);
      if (!toque) {
        aud.anota('  - el toque mantenido no hizo salir el SOS en la web del guion: se envía por la misma puerta (panic_route) y se sigue');
        await supervisor.rpc('panic_route', { p_id: uuid(), p_lat: GEO.lat, p_lng: GEO.lng, p_accuracy_m: 10, p_pos_at: new Date().toISOString() });
      }
      p1 = await esperar('el pánico del supervisor llega al servidor', () => panicoDe(yoSup.id), { max: 40, cada: 2 });
      if (p1.site_id) throw new Error('quedó amarrado a un sitio');
      await dormir(7000); // pasa la ventana de "fue un error"
      const t0 = await ui.see(sup, /PÁNICO · Sin atender/, { timeout: 45000 });
      await dormir(60000);
      const t = await ui.text(sup);
      if (/VOY EN CAMINO|VER CASO Y MÁS OPCIONES/.test(t)) throw mal('al minuto le sale su propia alarma con botón para atenderla', t);
      return `${toque ? 'apretado con el botón' : 'enviado por API'} · ${(t0.match(/PÁNICO · Sin atender[^\n]*/) || [''])[0].slice(0, 80)}`;
    });
    await paso('212-2 Administrador y monitoreo: suena "SOS DEL SUPERVISOR", el nombre, "En ruta" y la ubicación con precisión', [adm, mon], async () => {
      await ui.see(adm, new RegExp(`SOS DEL SUPERVISOR[\\s\\S]*${yoSup.nombre}[\\s\\S]*En ruta[\\s\\S]*VOY EN CAMINO`), { timeout: 45000 });
      await ui.see(mon, new RegExp(`SOS DEL SUPERVISOR[\\s\\S]*${yoSup.nombre}[\\s\\S]*En ruta[\\s\\S]*ATENDIENDO`), { timeout: 45000 });
      const t = await ui.see(adm, /Ubicación de [\s\S]*precisión \d+ m/, { timeout: 20000 });
      return (t.match(/Ubicación de [^\n]*/) || [''])[0].slice(0, 100);
    });
    await paso('212-7a El administrador toca "VOY EN CAMINO": al supervisor le dice que la ayuda va hacia él', [adm, sup], async () => {
      await ui.tap(adm, /VOY EN CAMINO/, { wait: 4000 });
      await ui.see(adm, /USTED VA EN CAMINO/, { timeout: 20000 });
      const t = await ui.see(sup, /AYUDA EN CAMINO|va hacia usted|va en camino/, { timeout: 60000 });
      return (t.match(/[^\n]*(va hacia usted|va en camino)[^\n]*/) || ['AYUDA EN CAMINO'])[0].slice(0, 110);
    });
    await paso('212-7b "LLEGUÉ" a 2 km del supervisor: lo rechaza y dice a qué distancia está', [adm], async () => {
      await ui.tap(adm, /^LLEGUÉ/, { wait: 6000 });
      const t = await ui.text(adm);
      if (/USTED YA LLEGÓ/.test(t)) throw mal('aceptó la llegada a 2 km', t);
      const m = t.match(/[^\n]*\b\d[\d.,]* ?(m|km|metros)\b[^\n]*/);
      if (!m) throw mal('no dice a qué distancia está', t);
      return m[0].slice(0, 160);
    });
    await paso('212-7c "LLEGUÉ" junto al supervisor: lo acepta y los dos leen que la ayuda llegó', [adm, sup], async () => {
      await mover(adm, GEO); await dormir(1500);
      await ui.tap(adm, /^LLEGUÉ/, { wait: 6000 });
      await ui.see(adm, /USTED YA LLEGÓ/, { timeout: 30000 });
      await ui.see(sup, /LA AYUDA LLEGÓ|ya llegó|AYUDA EN EL SITIO/, { timeout: 60000 });
    });
    let c1 = null;
    await paso('210-3 El supervisor abre el caso de su propio pánico: no ve "Cerrar el caso con resultado" y lee que lo cierra otra persona', [sup], async () => {
      c1 = await casoDe(p1.id);
      const t = await abrirCasoPropio(sup);
      if (/Cerrar el caso con resultado/.test(t)) throw mal('ve el botón de cerrar su propio caso', t);
      if (/se cierra sola cuando se corrige/.test(t)) throw mal('la hoja de su propio SOS dice "Esta alerta es del sitio, no de un guarda: se cierra sola cuando se corrige" (un pánico no se cierra solo) y no explica que lo cierra otra persona', t);
      if (!/Este pánico lo envió usted: el caso lo cierra otra persona/.test(t)) throw mal('no se lee el motivo', t);
    });
    await paso('210-ataque Quien envió el pánico intenta atenderlo, llegar, responder y cerrarlo por otras puertas: el servidor lo rechaza todo', [], async () => {
      const r = [];
      r.push(await debeFallar('atender', () => supervisor.rpc('attend_panic', { p_id: p1.id }), /lo envió usted/));
      r.push(await debeFallar('llegar', async () => { const x = await supervisor.rpc('panic_arrive', { p_id: p1.id, p_lat: GEO.lat, p_lng: GEO.lng }); if (x && x.ok === false) throw Object.assign(new Error(`lo envió usted (ok=false: ${x.message || ''})`), { status: 200 }); }, /lo envió usted/));
      for (const k of ['ack', 'en_camino']) r.push(await debeFallar(`responder ${k}`, () => supervisor.rpc('alert_respond', { p_alert_id: c1.id, p_kind: k, p_note: 'Prueba de Claude', p_eta: new Date(Date.now() + 600e3).toISOString() }), /lo envió usted|42501|22023|no v[aá]lid/i));
      r.push(await debeFallar('llegué al sitio', () => supervisor.rpc('alert_arrive', { p_alert_id: c1.id, p_lat: GEO.lat, p_lng: GEO.lng }), /lo envió usted|42501|22023|PGRST202|404/i));
      r.push(await debeFallar('cerrar', () => supervisor.rpc('case_close', { p_alert_id: c1.id, p_outcome: 'justified', p_note: 'Prueba de Claude: cerrar el propio' }), /lo envió usted/));
      const [fila] = await admin.get(`alerts?id=eq.${c1.id}&select=case_state,attend_by`);
      if (fila.case_state === 'closed') throw new Error('el caso quedó cerrado');
      if (fila.attend_by === yoSup.id) throw new Error('quedó como quien lo atiende');
      return `${r.length} intentos rechazados`;
    });
    await paso('229-1 Quien pidió auxilio escribe en su caso: a administrador y monitoreo les sale el mensaje nuevo, y no queda como quien lo atendió', [sup, adm, mon], async () => {
      const antes = (await admin.get(`alerts?id=eq.${c1.id}&select=first_response_by,first_response_name`))[0];
      if (antes.first_response_by === yoSup.id) throw new Error('ya figuraba como su propia ayuda antes de escribir');
      const TEXTO = 'Prueba de Claude: estoy herido';
      await abrirCasoPropio(sup);
      const caja = sup.page.getByRole('textbox').last();
      await caja.click();
      // Como en la entrada (ui.js): si ya se escribió en otra caja, Flutter web pierde la primera letra tecleada en el mismo
      // instante del toque. Medido el 24 dic: pasa a 0 ms y ya no a 50 ms, así que a una persona no le ocurre.
      await dormir(700);
      await sup.page.keyboard.type(TEXTO, { delay: 15 });
      const escrito = await caja.inputValue();
      if (escrito !== TEXTO) throw new Error(`la caja no tiene lo que se tecleó: "${escrito}"`);
      await ui.tap(sup, /^Enviar$/, { wait: 3000 });
      const [fila] = await admin.get(`alerts?id=eq.${c1.id}&select=first_response_by,first_response_name`);
      if (fila.first_response_by === yoSup.id) throw new Error(`el historial dice que lo atendió quien pidió auxilio (${fila.first_response_name})`);
      for (const [p, quien] of [[adm, admin], [mon, persona('monitoreo')]]) {
        const sinLeer = (await quien.rpc('alert_unread', {})).find((x) => x.alert_id === c1.id);
        if (!sinLeer || sinLeer.last_body !== TEXTO) throw new Error(`a ${p.role} no le sale sin leer: ${JSON.stringify(sinLeer || null)}`);
      }
      // "USTED YA LLEGÓ" (212-7c) le tapa la pantalla al administrador hasta que toca OCULTAR.
      await ui.tap(adm, /^OCULTAR/, { wait: 1500 });
      const t = await pantalla(adm, null);
      await esperar('el administrador lee el mensaje nuevo en pantalla', async () => /estoy herido/i.test(await ui.text(adm)), { max: 60, cada: 5 }).catch(() => { throw mal('el administrador no ve el mensaje nuevo', t); });
      const avisos = sql(`select count(distinct o.user_id) from public.push_outbox o where o.subject_id = '${c1.id}' and o.kind = 'alert' and o.title like '%estoy herido%'`);
      if (Number(avisos) < 2) throw new Error(`el aviso normal salió para ${avisos} personas`);
      return `aviso normal a ${avisos} personas; primera respuesta: ${fila.first_response_name || 'nadie todavía'}`;
    });
    await paso('210-3b El administrador cierra el caso del supervisor y la alarma se va de las tres pantallas', [adm, sup, mon], async () => {
      await admin.rpc('case_close', { p_alert_id: c1.id, p_outcome: 'justified', p_note: 'Prueba de Claude: SOS del supervisor' });
      for (const p of [adm, sup, mon]) await p.page.keyboard.press('Escape').catch(() => {});
      await sinAlarmas([adm, mon]);
      await esperar('la franja se va del supervisor', async () => !/PÁNICO · /.test(await pantalla(sup, null)), { max: 90, cada: 5 });
    });

    // ---------- SOS en ruta del administrador, con dos administradores y con uno ----------
    let p2 = null, c2 = null;
    await paso('212-8 El administrador mantiene SOS 2 s (botón rojo de la barra): al supervisor y a monitoreo les suena "SOS DEL ADMINISTRADOR"', [adm, sup, mon], async () => {
      // Segundo administrador activo, solo en esta base desechable: así el caso propio lo debe cerrar "otra persona".
      segundo = crypto.randomUUID();
      const r = await fetch(`${process.env.E2E_API_URL}/auth/v1/admin/users`, { method: 'POST', headers: { apikey: process.env.E2E_SERVICE_KEY, Authorization: `Bearer ${process.env.E2E_SERVICE_KEY}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ id: segundo, email: `segundo.admin.${segundo.slice(0, 8)}@ab3f3c.guardas.invalid`, password: crypto.randomBytes(24).toString('base64'), email_confirm: true }) });
      if (!r.ok) throw new Error(`no se pudo crear el segundo administrador (${r.status})`);
      sql(`insert into public.profiles (id, company_id, role, full_name, email) values ('${segundo}', '${yoAdm.company_id}', 'company_admin', 'PRUEBA Segundo Admin', 'segundo.admin.${segundo.slice(0, 8)}@ab3f3c.guardas.invalid') on conflict (id) do update set role = excluded.role, company_id = excluded.company_id, active = true`);
      await pantalla(adm, null); await pantalla(sup, null);
      const toque = await mantenerSOS(adm);
      if (!toque) {
        aud.anota('  - el toque mantenido no hizo salir el SOS del administrador en el guion: se envía por la misma puerta y se sigue');
        await admin.rpc('panic_route', { p_id: uuid(), p_lat: GEO.lat, p_lng: GEO.lng, p_accuracy_m: 10, p_pos_at: new Date().toISOString() });
      }
      p2 = await esperar('el pánico del administrador llega al servidor', () => panicoDe(yoAdm.id), { max: 40, cada: 2 });
      await ui.see(sup, /SOS DEL ADMINISTRADOR[\s\S]*En ruta[\s\S]*VOY EN CAMINO/, { timeout: 45000 });
      await ui.see(mon, /SOS DEL ADMINISTRADOR[\s\S]*En ruta[\s\S]*ATENDIENDO/, { timeout: 45000 });
      await dormir(8000);
      const t = await ui.text(adm);
      if (/VOY EN CAMINO|VER CASO Y MÁS OPCIONES/.test(t)) throw mal('al administrador le sale su propia alarma', t);
      return toque ? 'apretado con el botón' : 'enviado por API';
    });
    await paso('212-8b Monitoreo toca "ATENDIENDO" y el supervisor "VOY EN CAMINO": el administrador lee quién va', [mon, sup, adm], async () => {
      await ui.tap(sup, /VOY EN CAMINO/, { wait: 4000 });
      await ui.tap(mon, /ATENDIENDO/, { wait: 4000 }).catch(() => aud.anota('  - con el supervisor ya en camino, a monitoreo ya no le sale "ATENDIENDO"'));
      await ui.see(sup, /USTED VA EN CAMINO/, { timeout: 20000 });
      const t = await ui.see(adm, new RegExp(`AYUDA EN CAMINO|${yoSup.nombre} va`), { timeout: 60000 });
      return (t.match(/[^\n]*(va hacia usted|va en camino)[^\n]*/) || ['AYUDA EN CAMINO'])[0].slice(0, 110);
    });
    await paso('212-9a Con otro administrador activo, el que envió el SOS no puede cerrar su caso (pantalla y servidor)', [adm], async () => {
      c2 = await casoDe(p2.id);
      const t = await abrirCasoPropio(adm);
      if (/Cerrar el caso con resultado/.test(t)) throw mal('ve el botón de cerrar su propio caso habiendo otro administrador', t);
      if (!/Este pánico lo envió usted: el caso lo cierra otra persona/.test(t)) throw mal('no se lee el motivo', t);
      return debeFallar('cerrar', () => admin.rpc('case_close', { p_alert_id: c2.id, p_outcome: 'justified', p_note: 'Prueba de Claude: cerrar el propio' }), /lo envió usted/);
    });
    await paso('212-9b Si queda como único administrador activo, sí puede cerrarlo y queda escrito "cerrado por quien lo envió (único administrador)"', [adm, sup, mon], async () => {
      sql(`update public.profiles set active = false where id = '${segundo}'`);
      const t = await abrirCasoPropio(adm);
      if (!/Cerrar el caso con resultado/.test(t)) throw mal('siendo el único administrador no ve el botón de cerrar', t);
      await admin.rpc('case_close', { p_alert_id: c2.id, p_outcome: 'justified', p_note: 'Prueba de Claude: lo cierra el único administrador' });
      const notas = await admin.get(`alert_messages?alert_id=eq.${c2.id}&select=body`);
      if (!notas.some((n) => /cerrado por quien lo envió \(único administrador/.test(String(n.body)))) throw new Error('el caso no dice que lo cerró quien lo envió');
      for (const p of [adm, sup, mon]) await p.page.keyboard.press('Escape').catch(() => {});
      await sinAlarmas([sup, mon]);
    });

    // ---------- Avisos a tiempo y bitácora ----------
    const { company_id } = yoAdm;
    const turno = async (g, post, de, a, gracia) => (await admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: post, notes: 'Prueba de Claude', grace_minutes: gracia, starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() }))[0];
    let entrega = 0;
    await paso('210-6 Un guarda entrega el puesto sin relevo: la roja "Puesto sin guarda" nace entre 5 y 6 min después', [adm, sup], async () => {
      await entrar(admin, S, ga, garita); await ga.conSenal();
      await ga.rpc('add_log_entry', { p_id: uuid(), p_site_id: S.id, p_post_id: garita, p_category: 'novedad', p_body: 'Prueba de Claude: portón con ruido', p_happened_at: new Date().toISOString(), p_device_id: null }).catch((e) => aud.anota(`  - anotación del guarda: ${String(e.message).slice(0, 160)}`));
      await dormir(20e3);
      await ga.puesto(garita, 'delivery'); entrega = Date.now(); ga.sinSenal();
      const a = await esperar('nace la roja', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => x.post_id === garita && /Puesto sin guarda/.test(x.title) && x.severity === 'red' && new Date(x.created_at).getTime() > entrega - 5000), { max: 480, cada: 5 });
      const m = (new Date(a.created_at).getTime() - entrega) / 60e3;
      for (const p of [adm, sup]) { await pantalla(p, /Alertas/); await ui.see(p, /Puesto sin guarda · Garita principal/, { timeout: 30000 }); }
      if (m < 4.8 || m > 6.3) throw new Error(`nació a los ${m.toFixed(1)} min`);
      return `a los ${m.toFixed(1)} min`;
    });
    await paso('210-7 Turno programado que nadie inicia: el aviso sale a menos de 1 min de vencer la tolerancia (2 min) y, con tolerancia 0, a menos de 1 min de la hora', [adm, sup], async () => {
      const todas = async (desde) => (await admin.get(`alerts?site_id=eq.${S.id}&order=created_at.desc&select=id,title,detail,severity,created_at,guard_id,post_id,source`)).filter((a) => new Date(a.created_at).getTime() > desde - 60e3);
      const de = async (g, desde) => (await todas(desde)).find((a) => (a.source === 'late_start' || /no ha iniciado/i.test(a.title)) && (a.guard_id === g.id || new RegExp(g.nombre).test(`${a.title} ${a.detail}`)));
      const uno = async (g, tol) => {
        const ini = Date.now() + 75e3;
        const { id } = await turno(g, porton, ini, ini + 3600e3, tol);
        const a = await esperar(`aviso del turno con tolerancia ${tol}`, () => de(g, ini), { max: 300 + tol * 60, cada: 4 }).catch(async (e) => { throw new Error(`${e.message} · alertas nacidas: ${JSON.stringify((await todas(ini)).map((x) => `${x.source}|${x.title}|${x.created_at.slice(11, 19)}`))}`); });
        const d = (new Date(a.created_at).getTime() - (ini + tol * 60e3)) / 1000;
        await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' }).catch((e) => aud.anota(`  - cierre del aviso: ${String(e.message).slice(0, 120)}`));
        await admin.patch(`shifts?id=eq.${id}`, { cancelled: true }); // libera el puesto para el turno siguiente
        return { a, d };
      };
      const { d: dc } = await uno(gc, 0);
      await pantalla(sup, /Alertas/); const t = await ui.text(sup);
      const { a: ab, d: db } = await uno(gb, 2);
      if (dc < -1 || dc > 60) throw new Error(`con tolerancia 0 salió ${dc.toFixed(0)} s después de la hora`);
      if (db < -1 || db > 60) throw new Error(`con tolerancia 2 salió ${db.toFixed(0)} s después de vencer (antes de vencer si es negativo)`);
      void t;
      return `tolerancia 0: ${dc.toFixed(0)} s · tolerancia 2 min: ${db.toFixed(0)} s después de vencer · ${ab.severity}`;
    });
    await paso('210-4 y 209-1/2 Ficha del sitio, Bitácora: administrador y supervisor leen las mismas anotaciones, con el nombre de quien las hizo', [adm, sup], async () => {
      const filas = await admin.get(`site_log?site_id=eq.${S.id}&order=happened_at.desc&limit=30&select=category,author_name,body`);
      if (!filas.length) throw new Error('la base no tiene anotaciones del sitio');
      const leidos = {};
      for (const p of [adm, sup]) {
        if (p.role === 'supervisor') { await pantalla(p, /Inicio/); await ui.tap(p, /^Abrir el sitio$/, { wait: 6000 }); } else { await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 4500 }); }
        try { await ui.tapText(p, /^Bitácora/, { wait: 4000, timeout: 6000 }); } catch (_) { await ui.tapText(p, /^Registros$/, { wait: 3000 }); await ui.tapText(p, /^Bitácora/, { wait: 4000 }); }
        const t = await ui.see(p, /Bitácora de novedades/, { timeout: 20000 });
        if (/Sin anotaciones recientes/.test(t)) throw mal(`${p.role} lee "Sin anotaciones" y la base tiene ${filas.length}`, t);
        if (!new RegExp(ga.nombre).test(t)) throw mal(`${p.role} no lee el nombre de quien anotó (${ga.nombre})`, t);
        leidos[p.role] = ['Relevo', 'Pánico', 'Atención de alerta', 'Novedad'].filter((k) => new RegExp(k).test(t)).join(', ');
      }
      if (leidos.company_admin !== leidos.supervisor) throw new Error(`no ven lo mismo: administrador [${leidos.company_admin}] · supervisor [${leidos.supervisor}]`);
      return `${filas.length} anotaciones en la base · en pantalla: ${leidos.supervisor}`;
    });
    await paso('209-2 El supervisor no ve los sitios que no son suyos; el administrador sí', [sup, adm], async () => {
      await pantalla(sup, /Inicio/); const ts = await ui.see(sup, /PRUEBA Pendientes/, { timeout: 30000 });
      if (/PRUEBA Sitio A|PRUEBA Sitio B/.test(ts)) throw mal('el supervisor ve un sitio que no tiene asignado', ts);
      const porApi = await supervisor.get('sites?select=name');
      if (porApi.some((s) => /PRUEBA Sitio [AB]/.test(s.name))) throw new Error(`por la base el supervisor lee sitios ajenos: ${porApi.map((s) => s.name).join(', ')}`);
      await pantalla(adm, /^Sitios/); await ui.see(adm, /PRUEBA Sitio B/, { timeout: 30000 });
    });
  } finally {
    if (segundo) { try { sql(`update public.profiles set active = false where id = '${segundo}'`); } catch (e) { aud.anota(`  - limpieza segundo administrador: ${String(e.message).slice(0, 120)}`); } }
    for (const id of [yoSup.id, yoAdm.id]) for (const e of await admin.get(`panic_events?sender_id=eq.${id}&closed_at=is.null&select=id`).catch(() => [])) {
      const c = await casoDe(e.id).catch(() => null);
      if (c) await admin.rpc('case_close', { p_alert_id: c.id, p_outcome: 'justified', p_note: 'Prueba de Claude' }).catch((x) => aud.anota(`  - limpieza pánico: ${String(x.message).slice(0, 120)}`));
    }
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
