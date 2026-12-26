// modo: simular
// PR 222: pánico en dos tiempos. Un guarda en turno con un compañero en el mismo sitio aprieta SOS (misma puerta que el
// teléfono con sesión). Primero suena a supervisor y monitoreo; después, en otro paso, al compañero; el reintento del
// teléfono no duplica nada; no queda nada a medias. En esta base local el segundo paso lo hace el reloj (cada 20 s).
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, limpiar, soltarTelefonos, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const ga = guarda(1), gb = guarda(2);
  for (const g of [ga, gb]) await g.preparar(admin);
  const yoSup = await supervisor.ya(), yoMon = await monitoreo.ya(), yoAdm = await admin.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal', 'Portón'], [ga.id, gb.id], [yoSup.id]);
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q]).toString().trim();
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const nombres = { [yoSup.id]: 'supervisor', [yoMon.id]: 'monitoreo', [yoAdm.id]: 'administrador', [ga.id]: 'quien lo envió', [gb.id]: 'compañero' };
  // Avisos encolados desde t0: a quién, cuántos y a los cuántos segundos.
  const avisos = (t0) => sql(`select user_id || '|' || kind || '|' || round(extract(epoch from created_at - to_timestamp(${t0 / 1000}))::numeric, 1) || '|' || coalesce(data->>'event_id', '') || '|' || coalesce(data->>'ring', '') || '|' || title from public.push_outbox where created_at > to_timestamp(${(t0 - 2000) / 1000}) order by created_at`)
    .split('\n').filter(Boolean).map((l) => { const [u, kind, s, evento, ring, ...t] = l.split('|'); return { quien: nombres[u] || u.slice(0, 8), kind, s: Number(s), evento, ring, title: t.join('|') }; });
  // Solo los avisos de ESTE pánico (los llevan en data.event_id). Un aviso ajeno que llegue en ese rato
  // (p. ej. "Sitio sin números de emergencia") no es un duplicado del pánico.
  const delPanico = async (t0, id) => (await avisos(t0)).filter((x) => x.evento === id);
  try {
    const sup = await aud.entrar('supervisor'), mon = await aud.entrar('monitoreo'), adm = await aud.entrar('company_admin');
    for (const p of [sup, mon, adm]) await ui.tap(p, /^Activar sonido/, { timeout: 8000 }).catch(() => {});
    await ga.iniciar(S.id); await ga.puesto(S.puesto('Garita principal')); await ga.conSenal();
    await gb.iniciar(S.id); await gb.puesto(S.puesto('Portón')); await gb.conSenal();
    await dormir(8000);
    const id = uuid(); let t0 = 0, ev = null;
    await paso('222-1 El guarda aprieta SOS: el servidor contesta en menos de 3 s y supervisor y monitoreo ven la alarma roja con el nombre', [sup, mon], async () => {
      t0 = Date.now();
      const r = await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
      const ms = Date.now() - t0;
      for (const p of [sup, mon]) await ui.see(p, /PÁNICO|SOS DEL/, { timeout: 20000 });
      const visto = ((Date.now() - t0) / 1000).toFixed(1);
      [ev] = await admin.get(`panic_events?id=eq.${id}&select=id,created_at,closed_at`);
      if (!ev) throw new Error('el pánico no quedó guardado');
      if (ms > 3000) throw new Error(`el servidor tardó ${ms} ms en contestar`);
      return `respuesta en ${ms} ms (${JSON.stringify(r).slice(0, 120)}) · las dos pantallas rojas antes de ${visto} s`;
    });
    await paso('222-2 Primero la cadena (supervisor y monitoreo, al instante); después el compañero del sitio, en menos de 30 s; a quien lo envió no le suena', [], async () => {
      const comp = await esperar('le suena al compañero', async () => (await avisos(t0)).find((a) => a.quien === 'compañero' && /p[aá]nic|SOS/i.test(`${a.kind} ${a.title}`)), { max: 60, cada: 3 })
        .catch(async () => { throw new Error(`en 60 s no se encoló el aviso del compañero · avisos: ${JSON.stringify(await avisos(t0))}`); });
      const a = await avisos(t0);
      aud.anota(`  - avisos encolados: ${a.map((x) => `${x.quien} ${x.kind} a los ${x.s} s`).join(' · ')}`);
      const cadena = a.filter((x) => ['supervisor', 'monitoreo'].includes(x.quien) && /p[aá]nic|SOS/i.test(`${x.kind} ${x.title}`));
      for (const q of ['supervisor', 'monitoreo']) if (!cadena.some((x) => x.quien === q)) throw new Error(`no hay aviso de pánico para ${q}`);
      if (cadena.some((x) => x.s > 3)) throw new Error(`la cadena no sonó al instante: ${JSON.stringify(cadena)}`);
      if (a.some((x) => x.quien === 'quien lo envió' && /p[aá]nic|SOS/i.test(`${x.kind} ${x.title}`))) throw new Error('a quien lo envió se le encoló su propia alarma');
      if (comp.s > 30) throw new Error(`al compañero le sonó a los ${comp.s} s`);
      return `cadena a los ${Math.max(...cadena.map((x) => x.s))} s · compañero a los ${comp.s} s`;
    });
    await paso('222-3 El caso nace con número y los tres roles lo ven', [sup, mon, adm], async () => {
      const a = await esperar('la alerta tiene número', async () => { const [x] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_no,severity,case_state`); return x && x.case_no && x; }, { max: 60, cada: 3 });
      const s = (new Date().getTime() - t0) / 1000;
      await ui.see(adm, /PÁNICO|SOS DEL/, { timeout: 150000 });
      return `caso #${a.case_no} (visto con número a los ${s.toFixed(0)} s o antes) · al administrador también le llega`;
    });
    await paso('222-4 El teléfono reintenta el mismo pánico 3 veces (como cuando no le llega la respuesta): contesta al instante y no duplica pánico, alerta ni avisos', [], async () => {
      const antes = await delPanico(t0, id);
      if (!antes.length) throw new Error('no hay avisos de este pánico antes de los reintentos: no se puede comprobar que no se dupliquen');
      const tiempos = [];
      for (let i = 0; i < 3; i++) { const t = Date.now(); await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng }); tiempos.push(Date.now() - t); await dormir(4000); }
      await dormir(25e3);
      const n = sql(`select (select count(*) from public.panic_events where sender_id = '${ga.id}' and created_at > to_timestamp(${(t0 - 2000) / 1000})) || '|' || (select count(*) from public.alerts where source = 'panic' and source_id = '${id}')`);
      const todos = await avisos(t0);
      const despues = todos.filter((x) => x.evento === id);
      const ajenos = todos.filter((x) => x.evento !== id);
      if (ajenos.length) aud.anota(`  - avisos que no son de este pánico en ese rato (no cuentan): ${ajenos.map((x) => `${x.quien} ${x.kind} "${x.title}"`).join(' · ')}`);
      const porPersona = {}; for (const x of despues) porPersona[`${x.quien} ${x.kind}`] = (porPersona[`${x.quien} ${x.kind}`] || 0) + 1;
      aud.anota(`  - avisos de pánico por persona y tipo tras los reintentos: ${JSON.stringify(porPersona)}`);
      if (n !== '1|1') throw new Error(`pánicos|alertas = ${n} (debe ser 1|1)`);
      const clave = (x) => `${x.quien}|${x.kind}|${x.ring}`;
      const repetidos = despues.map(clave).filter((k, i, v) => v.indexOf(k) !== i);
      if (repetidos.length) throw new Error(`avisos de este pánico repetidos para la misma persona, tipo y timbre: ${JSON.stringify(repetidos)}`);
      if (despues.length !== antes.length) throw new Error(`los reintentos encolaron ${despues.length - antes.length} avisos más de este pánico: ${JSON.stringify(despues.slice(antes.length))}`);
      if (Math.max(...tiempos) > 3000) throw new Error(`un reintento tardó ${Math.max(...tiempos)} ms`);
      return `reintentos en ${tiempos.join(', ')} ms · 1 pánico, 1 alerta, ${despues.length} avisos de este pánico (igual que antes)`;
    });
    await paso('222-5 No queda nada a medias: sin pendientes del segundo paso y sin "panico_a_medias" en Fallos de la app', [], async () => {
      const r = sql(`select (select count(*) from private.panic_todo) || '|' || (select count(*) from public.app_errors where created_at > to_timestamp(${(t0 - 2000) / 1000}) and (coalesce(area, '') || coalesce(message, '')) ~ 'panico_a_medias|panic_finish')`);
      if (r !== '0|0') throw new Error(`pendientes|fallos = ${r}`);
      return 'sin pendientes y sin fallos';
    });
    await paso('222-6 El administrador cierra el caso y la alarma se va de supervisor y monitoreo', [sup, mon], async () => {
      const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id`);
      await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
      for (const p of [sup, mon]) await esperar(`se va de ${p.role}`, async () => !/SOS DEL|VOY EN CAMINO|ATENDIENDO/.test(await ui.text(p)), { max: 90, cada: 3 });
    });
  } finally {
    await limpiar(admin, S, [ga, gb]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
