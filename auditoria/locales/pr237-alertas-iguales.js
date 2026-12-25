// modo: simular
// PR 237 en la web: con un turno que nadie inició, el supervisor lee "Voy a cubrir" y monitoreo "Mandar a alguien"; la
// alerta sale en su grupo y su color, y los contadores del administrador son los de la base. Lo que ya existía de antes
// (casos viejos con historial) se mira en staging con auditoria/guiones/pr237-alertas-viejas.js.
module.exports = async (aud) => {
  const { persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), { company_id } = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const mal = (m, t) => Object.assign(new Error(m), { screen: t });
  const TITULO = /no ha iniciado su turno/;
  const deInicio = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => TITULO.test(a.title));
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo');
    for (const p of [adm, sup, mon]) { await p.page.setViewportSize({ width: 1280, height: 1500 }); await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {}); }
    let a;
    // Tolerancia 0: con la de siempre nace antes "Puesto sin guarda" (5 min) y esta se le junta, así que no se vería sola.
    await paso('237-3 Nadie inicia el turno: nace "El guarda no ha iniciado su turno" y el supervisor, al abrirla, lee "Voy a cubrir"', [sup], async () => {
      await admin.post('shifts', { company_id, site_id: S.id, guard_id: ga.id, post_id: S.puesto('Garita principal'), notes: 'Prueba de Claude', grace_minutes: 0, starts_at: new Date(Date.now() - 60e3).toISOString(), ends_at: new Date(Date.now() + 8 * 3600e3).toISOString() });
      a = await esperar('nace la alerta', deInicio, { max: 420, cada: 5 });
      await pantalla(sup, /Alertas/); await ui.tapText(sup, TITULO, { wait: 4500 });
      const t = await ui.text(sup);
      if (!/Voy a cubrir/.test(t)) throw mal('no ofrece "Voy a cubrir"', t);
      if (/Mandar a alguien/.test(t)) throw mal('al supervisor le ofrece "Mandar a alguien"', t);
      return `${a.title} · ${a.severity}`;
    });
    await paso('237-4 Monitoreo abre la misma: lee "Mandar a alguien" y no "Voy a cubrir"', [mon], async () => {
      await pantalla(mon, null); await ui.tapText(mon, TITULO, { wait: 4500 });
      const t = await ui.text(mon);
      if (!/Mandar a alguien/.test(t)) throw mal('no ofrece "Mandar a alguien"', t);
      if (/Voy a cubrir/.test(t)) throw mal('a monitoreo le ofrece "Voy a cubrir"', t);
    });
    await paso('237-1 Administrador: la alerta sale en la lista y los contadores por color son los de la base', [adm], async () => {
      await pantalla(adm, /Alertas/); const t = await ui.see(adm, TITULO, { timeout: 30000 });
      const [c] = await admin.get(`alerts?company_id=eq.${company_id}&id=eq.${a.id}&select=severity,title,kind`);
      const n = Object.fromEntries(['Rojas', 'Naranjas', 'Amarillas'].map((k) => [k, Number((t.match(new RegExp(`${k} \\((\\d+)\\)`)) || [])[1])]));
      const color = { red: 'Rojas', orange: 'Naranjas', yellow: 'Amarillas' }[c.severity];
      if (!(n[color] >= 1)) throw mal(`la alerta es ${c.severity} y "${color}" dice ${n[color]}`, t);
      return `${c.title} · ${c.severity} · hecho guardado: ${c.kind} · ${JSON.stringify(n)}`;
    });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
