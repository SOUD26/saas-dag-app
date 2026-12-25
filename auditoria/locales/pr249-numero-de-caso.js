// modo: simular
// PR 249 en la web: el informe del guarda y la novedad convertida en incidente salen con número; "Abrir caso (darle número)"
// da uno solo y, a quien llega segundo, le dice quién lo abrió y a qué hora; el pánico suena a los mismos y sale con número.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoMon = await monitoreo.ya(), { id: idAdm, company_id } = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const nombreMon = sql(`select full_name from public.profiles where id = '${yoMon.id}'`);
  const mal = (m, t) => Object.assign(new Error(m), { screen: t });
  const una = async (id) => (await alertas(admin, S)).find((a) => a.id === id);
  const deOrigen = (id) => esperar('nace la alerta', async () => { const [x] = await admin.get(`alerts?source_id=eq.${id}&select=id,title,case_no`); return x; }, { max: 60, cada: 2 });
  const cerrar = (a) => admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
  // El número que se lee en el expediente es el mismo de la base.
  const conNumero = async (p, a) => {
    const n = (await una(a.id)).case_no;
    if (!n) throw mal('en la base no tiene número', await ui.text(p));
    await ui.see(p, new RegExp(`Expediente #${n}\\b`), { timeout: 20000 });
    return `${a.title}: Expediente #${n}, igual que en la base`;
  };
  try {
    const sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo'), adm = await aud.entrar('company_admin');
    for (const p of [sup, mon, adm]) { await p.page.setViewportSize({ width: 1280, height: 1500 }); await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {}); }

    await paso('249-1 Informe del guarda sin pánico: el supervisor abre la alerta y arriba sale con número', [sup], async () => {
      const id = uuid();
      await ga.rpc('submit_incident_report', { p_id: id, p_site_id: S.id, p_panic_id: null, p_data: { what: 'Un carro desconocido estuvo parado frente al portón', injured: false, shots: false }, p_happened_at: new Date().toISOString() });
      const a = await deOrigen(id);
      await pantalla(sup, /Alertas/); await ui.tapText(sup, /Informe del guarda/, { wait: 4500 });
      const r = await conNumero(sup, a); await aud.captura(sup, '249-1-informe'); await cerrar(a);
      return r;
    });

    await paso('249-2 El supervisor toca "Esto es un incidente" en una novedad: la alerta sale con número', [sup], async () => {
      const id = uuid(), desde = Date.now();
      await ga.rpc('add_log_entry', { p_id: id, p_site_id: S.id, p_post_id: S.puesto('Garita principal'), p_category: 'novedad', p_body: 'Encontré forzado el candado de la bodega', p_happened_at: new Date().toISOString(), p_device_id: null });
      await pantalla(sup, null); await ui.tapText(sup, /Novedades del guarda/, { wait: 4000 }); // está en la tarjeta del sitio
      await ui.see(sup, /candado de la bodega/, { timeout: 20000 });
      await ui.tap(sup, /^Esto es un incidente$/, { wait: 2000 }); await ui.tap(sup, /^Crear la alerta$/, { wait: 3000 });
      const a = await esperar('nace la alerta', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => new Date(x.created_at).getTime() > desde - 2000), { max: 40, cada: 2 });
      await ui.see(sup, new RegExp(`caso #${(await una(a.id)).case_no}\\b`), { timeout: 20000 }); await aud.captura(sup, '249-2-novedad');
      await pantalla(sup, /Alertas/); await ui.tapText(sup, new RegExp(a.title.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')), { wait: 4500 });
      const r = await conNumero(sup, a); await cerrar(a);
      return r;
    });

    let a3;
    const TITULO = /no ha iniciado su turno/;
    await paso('249-3a Monitoreo abre una alerta sin número y toca "Abrir caso (darle número)": sale "Se abrió el caso #…"', [mon], async () => {
      // Tolerancia 0: así nace sola "El guarda no ha iniciado su turno", que es un aviso sin número.
      await admin.post('shifts', { company_id, site_id: S.id, guard_id: gb.id, post_id: S.puesto('Portón'), notes: 'Prueba de Claude', grace_minutes: 0, starts_at: new Date(Date.now() - 60e3).toISOString(), ends_at: new Date(Date.now() + 8 * 3600e3).toISOString() });
      a3 = await esperar('nace la alerta', async () => (await alertas(admin, S, '&case_state=neq.closed')).find((x) => TITULO.test(x.title)), { max: 420, cada: 5 });
      if (a3.case_no) throw new Error(`nació con número #${a3.case_no}: no sirve para probar el botón`);
      await pantalla(sup, /Alertas/); await ui.tapText(sup, TITULO, { wait: 4500 }); await ui.see(sup, /Abrir caso \(darle número\)/);
      await pantalla(mon, null); await ui.tapText(mon, TITULO, { wait: 4500 });
      // El supervisor queda con señal lenta: su pantalla aún no sabe que ya hay número, como cuando dos tocan casi a la vez.
      sup.frenar = true;
      await sup.page.route(/\/rest\/v1\//, async (r) => { while (sup.frenar && !/alert_case_open/.test(r.request().url())) await dormir(200); await r.continue().catch(() => {}); });
      await ui.tap(mon, /Abrir caso \(darle número\)/, { wait: 0 });
      const t = await ui.see(mon, /Se abrió el caso #\d+\./, { timeout: 15000 }); await aud.captura(mon, '249-3a-mensaje');
      return `${String(t).match(/Se abrió el caso #\d+\./)?.[0] || ''} · ${await conNumero(mon, a3)}`;
    });
    await paso('249-3b El supervisor toca el mismo botón en la misma alerta: le dice quién lo abrió y a qué hora, y no nace otro número', [sup], async () => {
      const antes = (await una(a3.id)).case_no;
      await ui.tap(sup, /Abrir caso \(darle número\)/, { wait: 0 });
      const t = await ui.see(sup, /ya estaba abierto/, { timeout: 15000 }); await aud.captura(sup, '249-3b-mensaje');
      const m = String(t).match(/El caso #\d+ ya estaba abierto[^\n]*?mismo caso\./)?.[0] || '';
      if (!m.includes(`#${antes} `) || !m.includes(nombreMon) || !/a las \d/.test(m)) throw mal(`el mensaje no dice el caso, quién y a qué hora: "${m}"`, t);
      sup.frenar = false; await dormir(3000);
      if ((await una(a3.id)).case_no !== antes) throw new Error('cambió el número');
      await conNumero(sup, a3);
      return m;
    });
    sup.frenar = false;

    await paso('249-4 Pánico de prueba: suena a supervisor y monitoreo, después al administrador, y el caso sale con número', [sup, mon, adm], async () => {
      await ga.iniciar(S.id); await ga.puesto(S.puesto('Garita principal')); await ga.conSenal();
      const id = uuid(), t0 = Date.now();
      await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
      for (const p of [sup, mon]) await ui.see(p, /PÁNICO|SOS DEL/, { timeout: 20000 });
      const visto = Math.round((Date.now() - t0) / 1000);
      const a = await deOrigen(id); await aud.captura(sup, '249-4-alarma');
      // El administrador ve la franja "PÁNICO · SIN ATENDER" desde el principio; la alarma grande le suena a los 2 min sin atender.
      await ui.see(adm, /VOY EN CAMINO/, { timeout: 200000 }); const visAdm = Math.round((Date.now() - t0) / 1000);
      const quien = { [yoSup.id]: 'supervisor', [yoMon.id]: 'monitoreo', [idAdm]: 'administrador', [gb.id]: 'compañero', [ga.id]: 'quien lo envió' };
      const a_quien = [...new Set(sql(`select user_id from public.push_outbox where data->>'event_id' = '${id}'`).split('\n').filter(Boolean).map((u) => quien[u] || 'otra persona'))];
      for (const q of ['supervisor', 'monitoreo', 'administrador']) if (!a_quien.includes(q)) throw new Error(`no hay aviso para ${q}: ${a_quien.join(', ')}`);
      for (const q of ['quien lo envió', 'otra persona']) if (a_quien.includes(q)) throw new Error(`le sonó a ${q}`);
      await ui.tap(sup, /VER CASO Y MÁS OPCIONES/, { wait: 5000 });
      const r = await conNumero(sup, a); await cerrar(a);
      return `rojas supervisor y monitoreo a los ${visto} s, administrador a los ${visAdm} s · avisos a ${a_quien.join(', ')} · ${r}`;
    });
    const rep = sql(`select count(*) - count(distinct case_no) from public.alerts where company_id = '${company_id}' and case_no is not null`);
    await paso('249-5 Ningún número repetido y ninguno pendiente de dar', [], async () => {
      const pend = sql('select count(*) from private.alert_number_todo');
      if (rep !== '0' || pend !== '0') throw new Error(`repetidos ${rep}, pendientes ${pend}`);
    });
  } finally {
    await limpiar(admin, S, [ga, gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
