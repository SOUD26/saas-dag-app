// modo: simular
// PR 213, paso 12: puesto de DOS guardas cuyo turno terminó y el relevo no llega. Se manda a dos personas y la tarjeta
// "El relevo no llegó" del sitio debe nombrar a las dos. Tiempos reales (la tarjeta puede tardar hasta 30 min en salir).
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, soltarTelefonos, pantalla, atrasarRecepcion, resultados } = require('../pendientes')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const ga = guarda(1), gb = guarda(2), gc = guarda(3);
  for (const g of [ga, gb, gc]) await g.preparar(admin);
  const yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id, gb.id, gc.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] });
  const garita = S.puesto('Garita principal');
  execFileSync('psql', [process.env.E2E_DB_URL, '-q', '-v', 'ON_ERROR_STOP=1', '-c', `alter table public.site_posts disable trigger site_post_one_guard; update public.site_posts set guards_on_duty = 2, guards_required = greatest(guards_required, 2) where id = '${garita}'`]);
  const mal = (texto, t) => Object.assign(new Error(texto), { screen: t });
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  const LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  try {
    const adm = await aud.entrar('company_admin'), sup = await aud.entrar('supervisor', 'sg', { geo: LEJOS });
    const { company_id } = await admin.ya();
    const fin = Date.now() + 150e3;
    for (const g of [ga, gb]) {
      await admin.post('shifts', { company_id, site_id: S.id, guard_id: g.id, post_id: garita, notes: 'Prueba de Claude', starts_at: new Date(fin - 6 * 3600e3).toISOString(), ends_at: new Date(fin).toISOString() });
      await g.iniciar(S.id); await g.puesto(garita); await g.conSenal(); atrasarRecepcion(g.id, 5);
    }
    const ocup = await gc.rpc('post_occupancy', { p_site: S.id });
    aud.anota(`  - puesto de dos: ${JSON.stringify(ocup).slice(0, 300)}`);
    const verSitio = async (p) => { if (p.role === 'supervisor') { await pantalla(p, /Inicio/); await ui.tap(p, /^Abrir el sitio$/, { wait: 6000 }); } else { await pantalla(p, /^Sitios/); await ui.tapText(p, /PRUEBA Pendientes/, { wait: 5000 }); } return ui.text(p); };
    let mandados = [];
    await paso('213-12a Turno de los dos terminado y nadie releva: se manda a Guarda Tres y el supervisor se manda él mismo; el servidor acepta a los dos', [adm], async () => {
      await dormir(Math.max(0, fin - Date.now()) + 60e3);
      const intento = async (quien, params) => esperar(`se manda ${quien}`, async () => { try { await params(); return true; } catch (e) { if (/todavía|no ha terminado|no necesita|no hay/i.test(e.message)) { aud.anota(`  - aún no: ${e.message.slice(0, 140)}`); return false; } throw e; } }, { max: 2100, cada: 60 });
      await intento('a Guarda Tres', () => admin.rpc('site_cover_open', { p_site: S.id, p_covered_by: gc.id, p_until: hasta(180), p_note: 'Prueba de Claude: primero', p_eta: hasta(15), p_post: garita, p_replace: false }));
      await intento('el supervisor', () => supervisor.rpc('site_cover_open', { p_site: S.id, p_covered_by: null, p_until: hasta(180), p_note: 'Prueba de Claude: segundo', p_eta: hasta(20), p_post: garita, p_replace: false }));
      mandados = [gc.nombre, yoSup.nombre];
      const a = (await alertas(admin, S, '&case_state=neq.closed')).map((x) => `${x.severity}/${x.cover_state || '-'}: ${x.title} · ${(x.detail || '').slice(0, 120)}`);
      return a.join(' | ').slice(0, 500);
    });
    await paso('213-12b La tarjeta "El relevo no llegó" del sitio nombra a los dos que van, para administrador y supervisor', [adm, sup], async () => {
      if (mandados.length < 2) throw new Error('no se pudo mandar a dos');
      for (const p of [adm, sup]) {
        const t = await esperar(`la tarjeta nombra a los dos (${p.role})`, async () => { const x = await verSitio(p); return /ya van en camino a cubrir/.test(x) && x; }, { max: 2100, cada: 45 })
          .catch(async () => { const rs = await (p === adm ? admin : supervisor).rpc('relief_status', { p_site: S.id }).then((x) => JSON.stringify(x).slice(0, 700), (e) => String(e.message).slice(0, 200)); aud.anota(`  - relief_status para ${p.role}: ${rs}`); throw mal(`${p.role} no lee "… ya van en camino a cubrir"`, await ui.text(p)); });
        aud.anota(`  - ${p.role} lee: ${(t.match(/[^\n]*ya van en camino a cubrir[^\n]*/) || [''])[0].slice(0, 200)}`);
        const linea = (t.match(/[^\n]*ya van en camino a cubrir[^\n]*/) || [''])[0];
        for (const n of mandados) if (!linea.includes(n)) throw mal(`${p.role}: la tarjeta no nombra a ${n}: "${linea}"`, t);
      }
      return (await ui.text(adm)).match(/[^\n]*ya van en camino a cubrir[^\n]*/)[0].slice(0, 200);
    });
  } finally {
    await limpiar(admin, S, [ga, gb, gc]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
    await soltarTelefonos(admin, [ga, gb, gc]);
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
