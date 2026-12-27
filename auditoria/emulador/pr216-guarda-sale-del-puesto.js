// modo: simular
// PR 216 con el APK de verdad en el emulador, como GUARDA: recibe el puesto en el teléfono, el GPS del teléfono se va a más
// de 1 km sin entregar y es el latido del propio APK el que le dice al servidor que sigue afuera. Se mira: naranja a los 6 min
// (hasta 10) y roja "Puesto sin guarda" a los 10 (hasta 14): el teléfono
// reporta cada 3 min y el reloj corre cada 1. Se mira también que la roja vuelve si la cierran con el puesto vacío, que se apaga cuando el
// teléfono vuelve al sitio, y que un teléfono callado DENTRO del sitio da "Sin señales" y no "Puesto sin guarda".
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  sql('update public.companies set phones_required = false');
  const ga = guarda(1);
  const yo = await ga.ya(); ga.id = yo.id; ga.nombre = yo.nombre;
  const idSup = (await supervisor.ya()).id;
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const garita = S.puesto('Garita principal');
  const { company_id } = await admin.ya();
  const t0 = Date.now();
  await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'reopen', p_orange_s: 360, p_red_s: 360 });
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const vivas = (l) => l.filter((a) => a.case_state !== 'closed' && !a.resolved_at && !a.reviewed_at);
  const corto = (a) => `${a.severity} "${a.title}"${a.case_no ? ` #${a.case_no}` : ''} · ${(a.detail || '').replace(/\s+/g, ' ').slice(0, 200)}`;
  const min = (a, desde) => Number(((new Date(a.created_at).getTime() - desde) / 60000).toFixed(1));
  const roja = async (desde = 0) => vivas(await alertas(admin, S)).find((a) => a.color === 'rojo' && /Puesto sin guarda|sigue sin guarda/.test(a.title) && new Date(a.created_at).getTime() >= desde);
  const abiertas = async () => vivas(await alertas(admin, S)).map(corto).join(' | ') || 'nada';
  const ultimoLatido = () => sql(`select coalesce((select round(extract(epoch from now() - max(received_at)))::text || ' s' || coalesce(' (' || (select case when inside_site then 'adentro' else 'afuera a ' || round(distance_m) || ' m' end from public.guard_beats where guard_id = '${ga.id}' order by received_at desc limit 1) || ')', '') from public.guard_beats where guard_id = '${ga.id}'), 'ninguno')`);
  const telefono = (nombre) => { const s = t.texto(); t.foto(nombre); return s.replace(/\s+/g, ' ').slice(0, 260); };
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  try {
    await paso('216-E1 El guarda entra en el APK, inicia turno y recibe Garita: el servidor lo tiene en el puesto y no hay alerta', [], async () => {
      // El turno se carga para ya, cuando el teléfono está listo: así nadie lleva 5 min de atraso al recibir.
      await admin.post('shifts', { company_id, site_id: S.id, guard_id: ga.id, post_id: garita, notes: 'Prueba de Claude', starts_at: new Date(Date.now() - 30e3).toISOString(), ends_at: new Date(Date.now() + 6 * 3600e3).toISOString() });
      t.entrar(yo.email); t.iniciarTurno(); await dormir(20e3);
      const o = await admin.rpc('post_occupancy', { p_site: S.id });
      const en = (o.find((r) => r.post_id === garita)?.guards || []).map((g) => g.name).join(' + ');
      if (!en.includes(ga.nombre)) throw new Error(`el servidor no lo tiene en Garita: ${JSON.stringify(o).slice(0, 300)}`);
      if (await roja()) throw new Error(`ya hay roja: ${await abiertas()}`);
      return `en Garita: ${en} · teléfono: ${telefono('216-e1-en-turno')}`;
    });

    let r1 = null, tSale = 0;
    await paso('216-E2 Sale del sitio con el teléfono (más de 1 km) sin entregar: naranja "fuera del puesto" entre los 6 y los 10 min y roja "Puesto sin guarda" entre los 10 y los 14, una sola alerta abierta', [], async () => {
      t.gps.en({ ...GEO, lat: GEO.lat + 0.011 }); tSale = Date.now();
      const nar = await esperar('naranja', async () => (await alertas(admin, S)).find((a) => /fuera del puesto/i.test(a.title) && new Date(a.created_at).getTime() > tSale), { max: 660, cada: 8 })
        .catch(async () => { throw new Error(`en 11 min no salió la naranja · abiertas: ${await abiertas()} · último latido del teléfono hace ${ultimoLatido()}`); });
      aud.anota(`  - naranja a los ${min(nar, tSale)} min: ${corto(nar)} · teléfono: ${telefono('216-e2-naranja')}`);
      r1 = await esperar('roja', () => roja(tSale), { max: 780, cada: 8 })
        .catch(async () => { throw new Error(`a los ${((Date.now() - tSale) / 60000).toFixed(0)} min de salir no hay roja · abiertas: ${await abiertas()} · último latido del teléfono hace ${ultimoLatido()}`); });
      await dormir(8000);
      // Las que piden acción por esta salida: rojas o naranjas del puesto o del guarda. Una amarilla "por decidir" no cuenta
      // (si la naranja ya la tenía el administrador, queda por decidir sin sonar).
      const todas = vivas(await alertas(admin, S));
      const ab = todas.filter((a) => ['red', 'orange'].includes(a.severity) && !a.review_pending && /fuera del puesto|sin guarda/i.test(a.title));
      const otras = todas.filter((a) => !ab.includes(a));
      if (otras.length) aud.anota(`  - además quedan abiertas, sin pedir acción por esta salida: ${otras.map(corto).join(' | ')}`);
      const mn = min(nar, tSale), mr = min(r1, tSale);
      const nota = `naranja a los ${mn} min, roja a los ${mr} min · ${corto(r1)} · teléfono: ${telefono('216-e2-roja')}`;
      // El teléfono reporta cada 3 min y el reloj corre cada minuto: cada una puede salir hasta 4 min después de su hora.
      if (mn < 5.5 || mn > 10) throw new Error(`la naranja salió a los ${mn} min · ${nota}`);
      if (mr < 9.5 || mr > 14) throw new Error(`la roja salió a los ${mr} min · ${nota}`);
      if (ab.length !== 1) throw new Error(`quedaron ${ab.length} alertas pidiendo acción por la misma salida (debe ser una) · ${nota} · ${ab.map(corto).join(' | ')}`);
      return nota;
    });

    await paso('216-E3 El administrador cierra la roja con el guarda todavía afuera: a los 6 min sale otra, ligada, que dice quién la cerró', [], async () => {
      if (!r1) throw new Error('no hubo roja que cerrar');
      await admin.rpc('case_close', { p_alert_id: r1.id, p_outcome: 'justified', p_note: 'Prueba de Claude: la cierro con el puesto vacío' }); const tc = Date.now();
      const n = await esperar('vuelve', () => roja(tc), { max: 720, cada: 8 })
        .catch(async () => { throw new Error(`a los 12 min de cerrarla no volvió · abiertas: ${await abiertas()} · último latido hace ${ultimoLatido()}`); });
      const m = min(n, tc);
      if (m < 5.5 || m > 9.5) throw new Error(`volvió a los ${m} min: ${corto(n)}`);
      if (n.related_alert_id !== r1.id || !/\S+ cerró esta alerta a las \d/.test(n.detail || '') || /Una persona cerró/.test(n.detail || '')) throw new Error(`no está ligada o no dice quién la cerró: ${corto(n)}`);
      r1 = n;
      return `volvió a los ${m} min · ${corto(n)}`;
    });

    await paso('216-E4 El guarda vuelve al sitio con el teléfono: la roja se apaga con el siguiente latido del APK', [], async () => {
      t.gps.en(GEO); const tv = Date.now();
      await esperar('se apaga', async () => !(await roja()), { max: 420, cada: 8 })
        .catch(async () => { throw new Error(`7 min después de volver sigue la roja · abiertas: ${await abiertas()} · último latido hace ${ultimoLatido()}`); });
      const s = ((Date.now() - tv) / 1000).toFixed(0);
      const [c] = await admin.get(`alerts?id=eq.${r1.id}&select=severity,title,case_state,review_pending,resolved_at`);
      return `se apagó ${s} s después de volver · el caso quedó ${c.severity} "${c.title}" ${c.case_state}${c.review_pending ? ' · falta por decidir' : ''} · teléfono: ${telefono('216-e4-de-vuelta')}`;
    });

    await paso('216-E5 Teléfono callado DENTRO del sitio a mitad de turno (modo avión): sale "Sin señales" y NO "Puesto sin guarda" en 13 min', [], async () => {
      await dormir(200e3); // un latido completo adentro antes de callar
      await t.red.avion(false); const tq = Date.now();
      let sin = null;
      while (Date.now() - tq < 13 * 60e3) {
        const l = vivas(await alertas(admin, S));
        const r = l.find((a) => /Puesto sin guarda|sigue sin guarda/.test(a.title) && new Date(a.created_at).getTime() > tq);
        if (r) throw new Error(`a los ${min(r, tq)} min de callar salió "Puesto sin guarda" sin que el teléfono dijera que estaba afuera: ${corto(r)}`);
        sin = sin || l.find((a) => /Sin señales/i.test(a.title) && new Date(a.created_at).getTime() > tq);
        await dormir(15e3);
      }
      if (!sin) throw new Error(`en 13 min callado no salió "Sin señales" · abiertas: ${await abiertas()}`);
      return `"Sin señales" a los ${min(sin, tq)} min: ${corto(sin)} · ninguna "Puesto sin guarda" · teléfono: ${telefono('216-e5-sin-senal')}`;
    });
    await paso('216-E6 Vuelve la señal: la alerta "Sin señales" dice que volvió y desde cuándo hasta cuándo estuvo callado; como fue modo avión (a mano), queda para que el administrador decida', [], async () => {
      await t.red.normal(); const tv = Date.now();
      const a = await esperar('dice que volvió', async () => (await alertas(admin, S)).find((x) => /Sin señales/i.test(x.title) && /volvió/.test(x.detail || '')), { max: 420, cada: 8 })
        .catch(async () => { throw new Error(`7 min después de volver la señal la alerta no dice que volvió · abiertas: ${await abiertas()} · último latido hace ${ultimoLatido()}`); });
      if (a.case_state === 'closed') throw new Error(`se cerró sola un corte hecho a mano (modo avión): ${corto(a)}`);
      return `${((Date.now() - tv) / 1000).toFixed(0)} s después de volver la señal · ${corto(a)} · teléfono: ${telefono('216-e6-con-senal')}`;
    });
  } finally {
    await t.red.normal().catch(() => {});
    await limpiar(admin, S, [ga]).catch((e) => aud.anota(`  - limpieza: ${String(e.message).slice(0, 150)}`));
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
