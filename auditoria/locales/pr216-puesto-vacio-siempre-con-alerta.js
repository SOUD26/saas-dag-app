// modo: simular
// PR 216 (R19): un puesto que pide guarda y está vacío siempre tiene su roja "Puesto sin guarda", sea cual sea la causa:
// el guarda sale a mitad de turno sin entregar, entrega y nadie recibe, o el turno empezó y nadie ha recibido el puesto.
// Cerrarla con el puesto vacío no la tapa: vuelve al plazo que pone el administrador en "Tiempos de alertas".
// Además "Puesto sin turno programado" (solo al administrador). Tiempos reales, con supervisor, monitoreo y administrador mirando.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q]).toString().trim();
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoMon = await monitoreo.ya(), yoAdm = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón', 'Bodega', 'Parqueo'], [ga.id, gb.id, gc.id], [yoSup.id]);
  const t0 = Date.now();
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) { await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.patch(`sites?id=eq.${x.id}`, { active: false }).catch(() => {}); }
  const garita = S.puesto('Garita principal'), porton = S.puesto('Portón'), bodega = S.puesto('Bodega'), parqueo = S.puesto('Parqueo');
  // Parqueo pide guarda las 24 horas (así nace: de 06:00 a 06:00) y no tiene turno cargado: es el caso de "Puesto sin turno programado".
  aud.anota(`  - Parqueo: ${sql(`select 'de ' || cover_from || ' a ' || cover_to || ', días ' || days::text || ', guardas ' || guards_required from public.site_posts where id = '${parqueo}'`)}`);
  const estado = sql(`select status from public.sites where id = '${S.id}'`);
  aud.anota(`  - el sitio de prueba está en estado "${estado}"`);
  const min = (a, desde) => ((new Date(a.created_at).getTime() - desde) / 60000).toFixed(1);
  const vivas = (lista) => lista.filter((a) => a.case_state !== 'closed' && !a.resolved_at && !a.reviewed_at);
  const delPuesto = async (post) => vivas(await alertas(admin, S)).filter((a) => a.post_id === post);
  const rojaDe = async (post, desde = 0) => (await delPuesto(post)).find((a) => a.color === 'rojo' && /Puesto sin guarda|sigue sin guarda/.test(a.title) && new Date(a.created_at).getTime() >= desde);
  const corto = (a) => `${a.severity} "${a.title}"${a.case_no ? ` #${a.case_no}` : ''} · ${(a.detail || '').replace(/\s+/g, ' ').slice(0, 200)}`;
  // Latido del guarda desde fuera del sitio (a más de 1 km), cada minuto, como hace el teléfono cuando se va con la app abierta.
  let afuera = null;
  const latidoFuera = () => ga.rpc('guard_beat_ticket', {
    p_ticket: ga.boleto, p_id: uuid(), p_at: new Date().toISOString(), p_lat: GEO.lat + 0.011, p_lng: GEO.lng, p_accuracy_m: 8, p_battery: 80, p_charging: false,
    p_perms: { location: 'ok', gps_on: true, notifications: true, battery_ok: true }, p_app_build: 'guion', p_phone_model: 'Guion', p_android: '14', p_power: { v: 1 },
  });
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    for (const p of [sup, mon, adm]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    const { company_id } = yoAdm;
    const turno = async (g, post, de, a) => (await admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: post, notes: 'Prueba de Claude', starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() }))[0].id;
    await turno(ga, garita, t0 - 3600e3, t0 + 5 * 3600e3); await turno(gb, porton, t0 - 3600e3, t0 + 5 * 3600e3);

    await paso('216-1 Administrador: "Tiempos de alertas" dice el mínimo y el máximo de cada tiempo; el plazo de la alerta cerrada no se puede apagar ni poner fuera de 6 a 60 min; queda en 6 min', [adm], async () => {
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, /PRUEBA Pendientes/, { wait: 5000 }); await ui.tap(adm, /^Configuración/, { wait: 2500 });
      await ui.tapText(adm, /^Tiempos de alertas/, { wait: 4000 });
      const t = await ui.see(adm, /Si cierran la alerta y sigue el problema/);
      const limites = t.split('\n').filter((l) => /Mínimo .*máximo|Naranja: de .* Roja: de /.test(l));
      if (limites.length < 4) throw mal(`la tarjeta no dice el mínimo y el máximo de los 4 tiempos (dice ${limites.length})`, t);
      if (!limites.some((l) => /No se puede apagar/.test(l))) throw mal('el plazo de la alerta cerrada no dice que no se puede apagar', t);
      const rechazos = [];
      for (const [k, o, r, que] of [['reopen', 300, 300, '5 min (menos del mínimo)'], ['reopen', 3900, 3900, '65 min (más del máximo)'], ['outside', 360, 2400, 'fuera del puesto roja a 40 min'], ['outside', 360, 420, 'fuera del puesto roja 1 min después de la naranja']]) {
        const e = await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: k, p_orange_s: o, p_red_s: r }).then(() => null, (x) => x);
        if (!e) throw new Error(`el servidor aceptó ${que}`);
        rechazos.push(`${que}: "${String(e.message).replace(/\s+/g, ' ').slice(0, 90)}"`);
      }
      const apagar = await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'reopen', p_orange_s: null, p_red_s: null, p_enabled: false, p_note: 'Prueba de Claude' }).then(() => null, (x) => x);
      if (!apagar) throw new Error('el servidor dejó apagar el plazo de la alerta cerrada');
      const sinPermiso = await supervisor.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'reopen', p_orange_s: 360, p_red_s: 360 }).then(() => null, (x) => x);
      if (!sinPermiso) throw new Error('el supervisor pudo cambiar los tiempos del sitio');
      // El cambio se guarda con la misma función que llama el botón Guardar de esa tarjeta.
      await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'reopen', p_orange_s: 360, p_red_s: 360 });
      await ui.recargar(adm); await pantalla(adm, /^Sitios/); await ui.tapText(adm, /PRUEBA Pendientes/, { wait: 5000 }); await ui.tap(adm, /^Configuración/, { wait: 2500 });
      await ui.tapText(adm, /^Tiempos de alertas/, { wait: 4000 });
      const t2 = await ui.see(adm, /Si cierran la alerta y sigue el problema/);
      if (!/QUIÉN CAMBIÓ QUÉ/.test(t2)) throw mal('tras guardar no sale "Quién cambió qué"', t2);
      return `límites en pantalla: ${limites.join(' | ')} · rechazados: ${rechazos.join(' · ')} · apagar: rechazado · supervisor: rechazado`;
    });

    await paso('216-2 Con cada guarda en su puesto no hay ninguna alerta de puesto vacío', [], async () => {
      await ga.iniciar(S.id); await ga.puesto(garita); await ga.conSenal();
      await gb.iniciar(S.id); await gb.puesto(porton); await gb.conSenal();
      await dormir(75e3);
      const a = vivas(await alertas(admin, S)).filter((x) => [garita, porton].includes(x.post_id) && /sin guarda/i.test(x.title));
      if (a.length) throw new Error(`hay alerta con los dos en su puesto: ${a.map(corto).join(' | ')}`);
    });

    // Tres formas de quedar vacío, a la vez: A sale a mitad de turno (Garita), B entrega y nadie recibe (Portón),
    // y un puesto nuevo con turno cargado que nadie ha recibido (Bodega).
    ga.sinSenal(); await latidoFuera(); afuera = setInterval(() => latidoFuera().catch((e) => aud.anota(`  - latido de fuera falló: ${e.message.slice(0, 100)}`)), 60e3);
    const tSale = Date.now();
    await gb.puesto(porton, 'delivery'); gb.sinSenal(); const tEntrega = Date.now();
    await turno(gc, bodega, tSale - 6 * 60e3, tSale + 5 * 3600e3);

    await paso('216-3 Entrega el puesto y nadie lo recibe (Portón): roja "Puesto sin guarda" a los 5 min, y la ven supervisor, monitoreo y administrador', [sup, mon, adm], async () => {
      const a = await esperar('roja de Portón', () => rojaDe(porton, tEntrega - 5000), { max: 540, cada: 6 })
        .catch(async () => { throw new Error(`en 9 min no salió la roja de Portón · del puesto: ${(await delPuesto(porton)).map(corto).join(' | ') || 'nada'}`); });
      const m = Number(min(a, tEntrega));
      for (const p of [sup, adm]) { const t = await pantalla(p, /Alertas/); if (!/Puesto sin guarda/.test(t)) throw mal(`${p.role} no ve "Puesto sin guarda"`, t); }
      const tm = await pantalla(mon, null); if (!/Puesto sin guarda/.test(tm)) throw mal('monitoreo no ve "Puesto sin guarda"', tm);
      if (m < 4.5 || m > 7.5) throw new Error(`salió a los ${m} min de la entrega (debe ser a los 5, con hasta 2 de margen del reloj): ${corto(a)}`);
      return `a los ${m} min · ${corto(a)}`;
    });

    await paso('216-4 Puesto nuevo con turno cargado que nadie ha recibido (Bodega): roja "Puesto sin guarda" a los 5 min de la hora del turno, sin esperar los 30 de "no inició turno"', [sup], async () => {
      const a = await esperar('roja de Bodega', () => rojaDe(bodega), { max: 300, cada: 6 })
        .catch(async () => { throw new Error(`no salió la roja de Bodega · del puesto: ${(await delPuesto(bodega)).map(corto).join(' | ') || 'nada'}`); });
      if (!/nadie ha recibido/.test(a.detail || '')) throw new Error(`la roja no dice que nadie ha recibido el puesto: ${corto(a)}`);
      return `${((new Date(a.created_at).getTime() - (tSale - 6 * 60e3)) / 60000).toFixed(1)} min después de la hora del turno · ${corto(a)}`;
    });

    let roja = null;
    await paso('216-5 Sale a mitad de turno sin entregar (Garita): naranja "fuera del puesto" a los 6 min y roja "Puesto sin guarda" entre los 10 y los 13; queda una sola alerta abierta de ese puesto', [sup, mon, adm], async () => {
      const deGarita = (a) => a.post_id === garita || (!a.post_id && `${a.title} ${a.detail}`.includes(ga.nombre));
      const todas = async () => vivas(await alertas(admin, S)).filter(deGarita);
      // La naranja se busca también entre las ya cerradas: al nacer la roja pasa a su caso.
      const nar = await esperar('naranja de fuera del puesto', async () => (await alertas(admin, S)).find((a) => deGarita(a) && /fuera del puesto/i.test(a.title) && new Date(a.created_at).getTime() > tSale), { max: 600, cada: 6 })
        .catch(async () => { throw new Error(`en 10 min no salió la naranja "fuera del puesto" · abiertas: ${(await todas()).map(corto).join(' | ') || 'nada'}`); });
      const mn = Number(min(nar, tSale));
      aud.anota(`  - naranja a los ${mn} min: ${corto(nar)}`);
      await aud.captura(sup, '216-5-naranja-supervisor').catch(() => {});
      roja = await esperar('roja de Garita', () => rojaDe(garita, tSale), { max: 720, cada: 6 })
        .catch(async () => { throw new Error(`a los ${((Date.now() - tSale) / 60000).toFixed(0)} min de salir no hay roja "Puesto sin guarda" en Garita · abiertas: ${(await todas()).map(corto).join(' | ') || 'nada'}`); });
      const mr = Number(min(roja, tSale));
      await dormir(8000);
      const ab = await todas();
      for (const p of [sup, adm]) { const t = await pantalla(p, /Alertas/); if (!/Puesto sin guarda/.test(t)) throw mal(`${p.role} no ve "Puesto sin guarda"`, t); }
      await pantalla(mon, null);
      if (mn < 5.5 || mn > 8.5) throw new Error(`la naranja salió a los ${mn} min (debe ser a los 6)`);
      if (mr < 9.5 || mr > 14) throw new Error(`la roja salió a los ${mr} min (debe ser entre 10 y 13)`);
      // R19: si la naranja ya la tenía el administrador cuando nace la roja (sube sola si a nadie más le puede sonar), no se
      // cierra: queda solo para decidir la falta, sin sonar. No es una segunda alerta, pero él debe verla en "Por decidir falta".
      const porDecidir = ab.filter((a) => a.review_pending && a.grupo === 'por_decidir');
      const piden = ab.filter((a) => !porDecidir.includes(a));
      if (piden.length !== 1) throw new Error(`quedaron ${piden.length} alertas que piden acción por la misma salida (debe ser una): ${piden.map(corto).join(' | ')}`);
      for (const a of porDecidir) {
        const [c] = await admin.get(`alerts?id=eq.${a.id}&select=alert_card`);
        const grupo = c.alert_card && c.alert_card.group;
        if (grupo !== 'por_decidir') throw new Error(`${corto(a)}: solo falta decidir la falta, pero al administrador le sale como "${grupo}" y no en "Por decidir falta"`);
      }
      return `naranja a los ${mn} min, roja a los ${mr} min · una sola abierta: ${corto(roja)}`;
    });

    let tCierre = 0;
    await paso('216-6 El administrador cierra la roja con el guarda todavía afuera: a los 6 min (el plazo que puso) sale otra, ligada a la anterior, y dice quién la cerró y a qué hora', [sup, mon, adm], async () => {
      if (!roja) throw new Error('no hubo roja que cerrar (falló el paso anterior)');
      await admin.rpc('case_close', { p_alert_id: roja.id, p_outcome: 'justified', p_note: 'Prueba de Claude: la cierro con el puesto vacío' }); tCierre = Date.now();
      const nueva = await esperar('la roja vuelve', () => rojaDe(garita, tCierre), { max: 660, cada: 6 })
        .catch(async () => { throw new Error(`a los 11 min de cerrarla no volvió · del puesto: ${(await delPuesto(garita)).map(corto).join(' | ') || 'nada'}`); });
      const m = Number(min(nueva, tCierre));
      for (const p of [sup, adm]) { const t = await pantalla(p, /Alertas/); if (!/sin guarda/i.test(t)) throw mal(`${p.role} no ve la roja que volvió`, t); }
      await pantalla(mon, null);
      if (m < 5.5 || m > 8.5) throw new Error(`volvió a los ${m} min (el plazo es 6): ${corto(nueva)}`);
      if (nueva.related_alert_id !== roja.id) throw new Error(`la nueva no está ligada a la que se cerró: ${corto(nueva)}`);
      if (!/\S+ cerró esta alerta a las \d/.test(nueva.detail || '') || /Una persona cerró/.test(nueva.detail || '')) throw new Error(`la nueva no dice quién la cerró y a qué hora: ${corto(nueva)}`);
      roja = nueva;
      return `volvió a los ${m} min · ${corto(nueva)}`;
    });

    await paso('216-7 El guarda vuelve al sitio: la roja de Garita deja de estar abierta en rojo y no se abre otra', [sup, mon], async () => {
      clearInterval(afuera); afuera = null; await ga.conSenal(); const tVuelve = Date.now();
      await esperar('la roja se apaga', async () => !(await rojaDe(garita)), { max: 300, cada: 6 })
        .catch(async () => { throw new Error(`5 min después de volver sigue la roja · del puesto: ${(await delPuesto(garita)).map(corto).join(' | ')}`); });
      const s = ((Date.now() - tVuelve) / 1000).toFixed(0);
      const [como] = await admin.get(`alerts?id=eq.${roja.id}&select=severity,title,case_state,review_pending,resolved_at,reviewed_at,review_note`);
      await dormir(150e3);
      if (await rojaDe(garita)) throw new Error('con el guarda de vuelta salió otra roja');
      // Si la roja ya la tenía la administración, el caso sigue abierto para que decida la falta: se ve, pero no pide mandar a nadie.
      const pide = vivas(await alertas(supervisor, S)).filter((a) => a.post_id === garita && ['actuar_ya', 'hoy'].includes(a.grupo));
      const ts = await pantalla(sup, /Alertas/);
      const filas = ts.match(/Puesto sin guarda · Garita principal PRUEBA Pendientes · hoy \d+:\d+ [AP]M(?! · (?:Por revisar|Cubierto):)/g) || [];
      if (pide.length || filas.length) throw mal(`con el guarda de vuelta, el supervisor sigue viendo "Puesto sin guarda · Garita" entre las que piden acción: ${pide.map(corto).join(' | ') || filas.join(' | ')}`, ts);
      return `se apagó ${s} s después de volver · el caso quedó: ${como.severity} "${como.title}" ${como.case_state}${como.review_pending ? ' · falta por decidir' : ''}${como.resolved_at ? ' · resuelta' : ''} · supervisor ya no ve la de Garita entre las que piden acción`;
    });

    await paso('216-8 Alguien recibe el puesto: las rojas de Portón y de Bodega se apagan', [sup, mon], async () => {
      await gb.puesto(porton); await gb.conSenal();
      await gc.iniciar(S.id); await gc.puesto(bodega); await gc.conSenal();
      for (const [n, post] of [['Portón', porton], ['Bodega', bodega]]) {
        await esperar(`se apaga la de ${n}`, async () => !(await rojaDe(post)), { max: 300, cada: 6 })
          .catch(async () => { throw new Error(`5 min después de recibir ${n} sigue la roja: ${(await delPuesto(post)).map(corto).join(' | ')}`); });
      }
      const quedan = vivas(await alertas(admin, S)).filter((a) => a.color === 'rojo');
      await pantalla(sup, /Alertas/); await pantalla(mon, null);
      return `rojas abiertas del sitio después: ${quedan.map(corto).join(' | ') || 'ninguna'}`;
    });

    await paso('216-9 "Puesto sin turno programado" (Parqueo pide guarda, no tiene turno y nunca entró nadie): naranja a los 15 min, solo al administrador', [adm, sup, mon], async () => {
      if (estado !== 'approved') aud.anota(`  - ojo: el sitio no está aprobado ("${estado}") y este aviso solo sale en sitios aprobados`);
      const a = await esperar('aviso de Parqueo', async () => vivas(await alertas(admin, S)).find((x) => x.post_id === parqueo && x.title === 'Puesto sin turno programado'), { max: Math.max(120, 22 * 60 - (Date.now() - t0) / 1000), cada: 10 })
        .catch(async () => { throw new Error(`a los ${((Date.now() - t0) / 60000).toFixed(0)} min de crear el puesto no salió · de Parqueo: ${(await delPuesto(parqueo)).map(corto).join(' | ') || 'nada'}`); });
      const m = Number(min(a, t0));
      const ta = await pantalla(adm, /Alertas/); if (!/Puesto sin turno programado/.test(ta)) throw mal('el administrador no lo ve en Alertas', ta);
      const tsup = await pantalla(sup, /Alertas/), tmon = await pantalla(mon, null);
      const avisados = sql(`select count(*) from public.push_outbox where user_id in ('${yoSup.id}', '${yoMon.id}') and (title ~ 'sin turno programado' or body ~ 'sin turno programado')`) * 1;
      if (a.severity !== 'orange') throw new Error(`salió ${a.severity}, no naranja`);
      if (m < 14.5 || m > 18.5) throw new Error(`salió a los ${m} min de crear el puesto (debe ser a los 15)`);
      if (avisados) throw new Error(`se le mandaron ${avisados} avisos a supervisor o monitoreo (es solo del administrador)`);
      // La campana sale de private.alert_counts, que sí mira alert_rules.seen_by; la lista tiene que mostrar lo mismo.
      const laVen = [['el supervisor', tsup], ['monitoreo', tmon]].filter(([, x]) => /Puesto sin turno programado/.test(x)).map(([n]) => n);
      if (laVen.length) throw mal(`${laVen.join(' y ')} lo ve en su lista de alertas y se le cuenta por atender (es solo del administrador)`, tsup);
      return `a los ${m} min · ${corto(a)} · ni al supervisor ni a monitoreo se les avisó ni les sale`;
    });
  } finally {
    clearInterval(afuera);
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
