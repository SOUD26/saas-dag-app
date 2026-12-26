// modo: simular
// PR 221 con el APK en el emulador, como el GUARDA enviado a cubrir: qué ve cuando otro recibe el puesto antes de que llegue,
// cuando ya había llegado, y cuando es él quien recibe sin tocar "Llegué al sitio". La app se deja abierta: la tarjeta tiene
// que quitarse sola. El aviso ("Ya no vaya") se mira en la cola: Firebase no llega a un emulador.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, limpiar, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor'), monitoreo = persona('monitoreo');
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  sql('update public.companies set phones_required = false');
  const ga = guarda(1), gc = guarda(3), yo = await ga.ya(), otro = await gc.ya();
  ga.id = yo.id; ga.nombre = yo.nombre; gc.id = otro.id; gc.nombre = otro.nombre; gc.boleto = await gc.rpc('panic_ticket_issue', { p_phone_key: gc.telefono });
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [ga.id, gc.id], [(await supervisor.ya()).id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const garita = S.puesto('Garita principal'), LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const hasta = (m) => new Date(Date.now() + m * 60e3).toISOString();
  const TARJETA = /Va a cubrir PRUEBA Pendientes/;
  const avisos = (patron, desde) => sql(`select coalesce(string_agg(title || ' · ' || body, ' | '), '') from public.push_outbox where user_id = '${ga.id}' and title ~ '${patron}' and created_at >= '${new Date(desde).toISOString()}'`);
  const quienes = async () => ((await admin.rpc('post_occupancy', { p_site: S.id })).find((x) => x.post_id === garita)?.guards || []).map((g) => g.name).join(' + ') || 'nadie';
  const roja = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.color === 'rojo' && /Puesto sin guarda/.test(a.title) && !a.review_pending && !a.resolved_at);
  const seVa = async (g) => {
    g.sinSenal(); const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g.id });
    if (v) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' });
    for (const x of await admin.get(`shifts?site_id=eq.${S.id}&guard_id=eq.${g.id}&cancelled=eq.false&select=id`)) await admin.patch(`shifts?id=eq.${x.id}`, { cancelled: true });
  };
  const recibe = async () => { await gc.iniciar(S.id); await gc.puesto(garita); await gc.conSenal(); };
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro('- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }', { callado: true });
    await dormir(3000);
  };
  const manda = async (min = 20) => {
    await esperar('hay roja', roja, { max: 480, cada: 6 });
    await monitoreo.rpc('site_cover_open', { p_site: S.id, p_covered_by: ga.id, p_until: hasta(180), p_note: 'Prueba de Claude: vaya a cubrir', p_eta: hasta(min), p_post: garita, p_replace: false });
    await reabrir(); t.ver('Va a cubrir PRUEBA Pendientes', 90);
  };
  const seQuita = async (que) => { // sin tocar nada en el teléfono
    const t0 = Date.now(); let s = '';
    while (Date.now() - t0 < 150e3) { s = t.texto(); await new Promise((r) => setImmediate(r)); if (s && !TARJETA.test(s)) return `la tarjeta se quitó sola a los ${Math.round((Date.now() - t0) / 1000)} s`; await dormir(6000); }
    throw mal(`${que}: a los 150 s la tarjeta "Va a cubrir" sigue en el teléfono`, s);
  };
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(LEJOS);
  try {
    await paso('221-E1 Monitoreo lo manda: en su Inicio sale "Va a cubrir PRUEBA Pendientes" con "No puedo llegar"', [], async () => {
      t.entrar(yo.email); await recibe(); await dormir(3000); await seVa(gc); await manda();
      t.ver('No puedo llegar', 30); t.foto('221-e1-va-a-cubrir');
    });
    await paso('221-E2 Otro guarda recibe Garita antes: la tarjeta se quita sola y sale el aviso "Ya no vaya"', [], async () => {
      const t0 = Date.now() - 2000; await recibe();
      const q = await seQuita('otro recibió'); t.foto('221-e2-ya-no-va');
      const a = avisos('Ya no vaya', t0); if (!/Ya no vaya a Garita principal: .* recibió el puesto a las .*Usted queda libre\./.test(a)) throw new Error(`aviso en la cola: "${a}"`);
      const s = t.texto(); if (!/ya no va|queda libre/i.test(s)) aud.anota('  - OJO (mensaje): en la app no queda nada escrito de por qué se quitó la tarjeta; si se pierde la notificación, el guarda no sabe que ya no tiene que ir');
      return `${q} · ${a}`;
    });
    await paso('221-E3 Lo mandan, llega y toca "Llegué al sitio"; después otro recibe: "Usted ya no cubre Garita principal" y el puesto queda con uno solo', [], async () => {
      await seVa(gc); await manda(); t.gps.en(GEO); await dormir(5000);
      t.maestro('- scrollUntilVisible: { element: "Llegué al sitio", timeout: 20000 }\n- tapOn: "Llegué al sitio"', { callado: true });
      await esperar('el servidor lo tiene como llegado', async () => !(await ga.rpc('my_cover_pending', {})).length, { max: 180, cada: 6 }).catch((e) => { throw mal(e.message, t.texto()); });
      await dormir(5000); t.foto('221-e3-llego'); const antes = t.texto().replace(/\s+/g, ' ').slice(0, 300);
      const t0 = Date.now() - 2000; await recibe();
      const a = avisos('Usted ya no cubre Garita principal', t0); if (!/recibió Garita principal a las .*Usted queda libre\./.test(a)) throw new Error(`aviso en la cola: "${a}" · en Garita: ${await quienes()}`);
      if (await quienes() !== gc.nombre) throw new Error(`en Garita cuenta: ${await quienes()}`);
      await dormir(100e3); const s = t.texto(); t.foto('221-e3-ya-libre');
      if (/Cubriendo (el puesto|a )|Está cubriendo/.test(s)) throw mal('el teléfono le sigue diciendo que está cubriendo', s);
      return `${a} · antes leía: ${antes} · ahora lee: ${s.replace(/\s+/g, ' ').slice(0, 300)}`;
    });
    await paso('221-E4 El otro se va y él, ya libre, sigue parado en el sitio con la app abierta: "Puesto sin guarda" suena', [], async () => {
      await gc.puesto(garita, 'delivery'); gc.sinSenal(); const t0 = Date.now();
      const r = await esperar('suena', roja, { max: 600, cada: 6 }).catch(async (e) => { throw new Error(`${e.message} · en Garita cuenta: ${await quienes()}`); });
      return `a los ${((new Date(r.created_at).getTime() - t0) / 60e3).toFixed(1)} min`;
    });
    await paso('221-E5 Lo mandan (llega en 6 min), inicia turno y recibe Garita sin tocar "Llegué": se quita "Va a cubrir" y pasada su hora no sale "no ha llegado"', [], async () => {
      t.gps.en(LEJOS); await dormir(20e3); await manda(6); const t0 = Date.now(); t.gps.en(GEO); await dormir(4000);
      t.iniciarTurno(); await dormir(10e3);
      if (await quienes() !== ga.nombre) throw mal(`en Garita cuenta: ${await quienes()}`, t.texto());
      const q = await seQuita('recibió el puesto'); t.foto('221-e5-en-turno');
      await dormir(Math.max(0, t0 + 11 * 60e3 - Date.now()));
      const v = (await alertas(admin, S)).filter((x) => new Date(x.created_at).getTime() > t0 && /no ha llegado|sin guarda/i.test(x.title)); if (v.length) throw new Error(`salió ${v.map((x) => `${x.severity} "${x.title}" · ${x.detail || ''}`).join(' | ')}`);
      return `${q} · en Garita: ${await quienes()}`;
    });
  } finally {
    await limpiar(admin, S, [ga, gc]).catch((e) => aud.anota(`- limpieza: ${e.message.slice(0, 200)}`));
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
