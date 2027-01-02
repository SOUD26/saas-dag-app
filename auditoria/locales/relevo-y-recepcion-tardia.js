// modo: simular
// Todos los roles mirando el mismo sitio en el mismo momento (supervisor, administrador, monitoreo y, por la base, lo que
// lee el teléfono del guarda): relevo normal a la hora, y una recepción hecha sin señal que llega tarde, cuando otro guarda
// ya recibió ese puesto. Tiempos reales.
module.exports = async (aud) => {
  const { GEO, uuid, dormir, persona, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const gb = guarda(2), gc = guarda(3);
  for (const g of [gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) { await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.patch(`sites?id=eq.${x.id}`, { active: false }).catch(() => {}); }
  const porton = S.puesto('Portón');
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const nombre = (id) => (id === porton ? 'Portón' : 'Garita principal');
  const quien = async () => { const o = {}; for (const r of await gc.rpc('post_occupancy', { p_site: S.id })) o[nombre(r.post_id)] = `${(r.guards || []).map((g) => g.name).sort().join(' + ') || 'nadie'} (cupo ${r.cupo})`; return o; };
  const abiertas = async () => (await alertas(admin, S, '&case_state=neq.closed')).filter((a) => !a.resolved_at && !a.reviewed_at).map((a) => `${a.severity}: ${a.title}${a.detail ? ` · ${a.detail.slice(0, 110)}` : ''}`);
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    // Lo que lee cada rol del sitio, ahora mismo.
    const miran = async (etiqueta) => {
      const t = {};
      await pantalla(sup, /Inicio/); await ui.tap(sup, /^Abrir el sitio$/, { wait: 6000 }); t.supervisor = await ui.text(sup);
      await pantalla(adm, /^Sitios/); await ui.tapText(adm, /PRUEBA Pendientes/, { wait: 6000 }); t.company_admin = await ui.text(adm);
      t.monitoreo = await pantalla(mon, null);
      for (const p of [sup, adm, mon]) await aud.captura(p, `${etiqueta}-${p.role}`);
      const corto = (x) => x.split('\n').filter((l) => /Guarda|guarda|Garita|Portón|puesto|Puesto|turno|relevo/i.test(l)).join(' / ').replace(/\s+/g, ' ').slice(0, 420);
      for (const [r, x] of Object.entries(t)) aud.anota(`  - ${etiqueta} · ${r} lee: ${corto(x)}`);
      aud.anota(`  - ${etiqueta} · servidor: ${JSON.stringify(await quien())} · alertas abiertas: ${JSON.stringify(await abiertas())}`);
      return t;
    };
    const debenVer = (t, roles, si, no, que) => {
      for (const r of roles) {
        for (const n of si) if (!t[r].includes(n)) throw mal(`${que}: ${r} no ve a ${n}`, t[r]);
        for (const n of no) if (new RegExp(`${n}[^\\n]{0,40}(en turno|En turno|en el puesto)`).test(t[r])) throw mal(`${que}: ${r} todavía ve a ${n} en turno`, t[r]);
      }
    };
    const { company_id } = await admin.ya();
    const turno = async (g, post, de, a) => (await admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: post, notes: 'Prueba de Claude', starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() }))[0].id;
    // ---------- Relevo normal ----------
    await paso('Relevo-1 Relevo a la hora en Portón: el que llega recibe, el que estaba queda fuera sin alerta, y los tres roles ven al nuevo', [], async () => {
      const cambio = Date.now() + 100e3;
      await turno(gc, porton, cambio - 4 * 3600e3, cambio);
      await gc.iniciar(S.id); await gc.puesto(porton); await gc.conSenal();
      await turno(gb, porton, cambio, cambio + 6 * 3600e3);
      await dormir(Math.max(0, cambio - Date.now()) + 5000);
      const t0 = Date.now();
      await gb.iniciar(S.id); await gb.puesto(porton); await gb.conSenal(); gc.sinSenal();
      await dormir(75e3);
      const o = await quien(); if (!/^Guarda Dos \(/.test(o['Portón'])) throw new Error(`el servidor no dejó solo al relevo: ${JSON.stringify(o)}`);
      const t = await miran('relevo-1');
      debenVer(t, ['supervisor', 'company_admin'], [gb.nombre], [gc.nombre], 'relevo');
      const nuevas = (await alertas(admin, S)).filter((x) => x.post_id === porton && new Date(x.created_at).getTime() > t0 - 2000).map((x) => `${x.severity}: ${x.title}`);
      aud.anota(`  - alertas nacidas en Portón por el relevo: ${nuevas.join(' | ') || 'ninguna'}`);
      if (nuevas.some((x) => /^red/.test(x))) throw new Error(`un relevo normal dejó roja: ${nuevas.join(' | ')}`);
      return `${JSON.stringify(o)} · alertas del relevo: ${nuevas.join(' | ') || 'ninguna'}`;
    });

    // ---------- Recepción sin señal que llega tarde ----------
    await paso('Tarde-1 Recepción hecha sin señal hace 8 min que llega ahora, cuando Guarda Dos ya recibió Portón: queda anotada con su hora, NO le quita el puesto a quien lo tiene y se avisa', [], async () => {
      const hace = new Date(Date.now() - 8 * 60e3).toISOString();
      const r = await gc.rpc('record_handover', { p_client_id: uuid(), p_post_id: porton, p_kind: 'reception', p_items: [], p_phone_key: gc.telefono, p_happened_at: hace }).then((x) => ({ ok: x }), (e) => ({ error: String(e.message).slice(0, 260) }));
      await dormir(20e3);
      const o = await quien();
      const t = await miran('tarde-1');
      const nuevas = (await alertas(admin, S)).filter((x) => new Date(x.created_at).getTime() > Date.now() - 60e3).map((x) => `${x.severity}: ${x.title} · ${(x.detail || '').slice(0, 140)}`);
      aud.anota(`  - respuesta del servidor a la recepción atrasada: ${JSON.stringify(r).slice(0, 400)} · alertas: ${nuevas.join(' | ') || 'ninguna'}`);
      if (!/Guarda Dos/.test(o['Portón'])) throw mal(`una recepción con hora de hace 8 min le quitó el puesto a quien lo recibió después (ya anotada en el tablero como falla conocida sin programar): ${JSON.stringify(o)}`, t.supervisor);
      return `${JSON.stringify(o)} · ${JSON.stringify(r).slice(0, 200)}`;
    });
  } finally {
    await limpiar(admin, S, [gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
