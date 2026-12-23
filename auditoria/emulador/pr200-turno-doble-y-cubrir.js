// modo: simular
// En el emulador: PR 200 pasos 1-3 (turno doble con foto, como guarda) y 5-9 (cubrir desde la app, como supervisor).
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, alertas, pantalla, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  execFileSync('psql', [process.env.E2E_DB_URL, '-q', '-v', 'ON_ERROR_STOP=1', '-c', 'update public.companies set phones_required = false']);
  const ga = guarda(1), gb = guarda(2), idSup = (await supervisor.ya()).id, yo = await ga.ya(), otro = await gb.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yo.id, otro.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const garita = S.puesto('Garita principal'), LEJOS = { ...GEO, lat: GEO.lat + 0.1 };
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const roja = async () => (await alertas(admin, S, '&case_state=neq.closed')).find((a) => a.title === 'Puesto sin guarda' && a.severity === 'red' && !a.review_pending && !a.resolved_at);
  const seVa = async (g) => { const v = await admin.rpc('duty_close_preview', { p_site: S.id, p_guard: g }); if (v) await admin.rpc('duty_close_by_admin', { p_reception: v.reception_id, p_reason: 'Prueba de Claude: se fue sin entregar' }); };
  // Al volver a abrir como supervisor, la app muestra "Preparar este teléfono" mientras falte "No molestar".
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro(`- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }`, { callado: true });
    await dormir(3000);
  };
  const cubrir = async () => { // desde la alerta, en la app, lejos del sitio
    await esperar('hay una roja', roja, { max: 720 });
    await reabrir();
    t.maestro(`
- tapOn: "(?s)Alertas.*"
- extendedWaitUntil: { visible: "(?s).*Puesto sin guarda.*", timeout: 60000 }
- tapOn: "(?s).*Puesto sin guarda.*"
- extendedWaitUntil: { visible: "Voy a cubrir|Ir al sitio a corregirlo", timeout: 60000 }`);
    // La alerta de quien cubría y se fue no trae ese botón (lo mide pr206): el otro camino es la ficha del sitio, "Cubrir turno".
    t.maestro(`${/Voy a cubrir/.test(t.texto()) ? '- tapOn: "Voy a cubrir"' : '- tapOn: "Ir al sitio a corregirlo"\n- scrollUntilVisible: { element: "Cubrir turno", timeout: 60000 }\n- tapOn: "Cubrir turno"'}
- extendedWaitUntil: { visible: "(?s).*En cuántos minutos llega al sitio.*", timeout: 30000 }
- tapOn: "(?i).*(motivo|nota).*"
- inputText: "Prueba de Claude voy"
- hideKeyboard`);
    t.foto('cubrir-antes-de-guardar'); t.maestro('- tapOn: { text: "Guardar", retryTapIfNoChange: false }'); t.foto('cubrir-despues-de-guardar');
    t.maestro('- extendedWaitUntil: { notVisible: "Guardar", timeout: 30000 }');
    await esperar('queda en camino', async () => (await supervisor.rpc('my_cover_pending', {})).length > 0, { max: 30 });
    await reabrir();
    t.ver('Va a cubrir PRUEBA Pendientes', 60);
  };
  const activa = async () => (await supervisor.rpc('my_cover_active', {}))[0];
  const adm = await aud.entrar('company_admin');
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);

  let corte;
  const { company_id } = await admin.ya();
  const turno = (de, a) => admin.post('shifts', { company_id, site_id: S.id, guard_id: yo.id, post_id: garita, notes: 'Prueba de Claude', starts_at: new Date(de).toISOString(), ends_at: new Date(a).toISOString() });
  await paso('200-1/2a Dos turnos seguidos: inicia el primero y recibe el puesto; la app avisa del segundo', [], async () => {
    corte = Date.now() + 9 * 60e3;
    await turno(corte - 60 * 60e3, corte); await turno(corte, corte + 6 * 3600e3);
    t.entrar(yo.email); t.iniciarTurno(); t.ver('Sigue con otro turno en este puesto', 90); t.foto('200-2a-aviso');
  });
  await paso('200-2b Empieza el segundo: "Sigo en el puesto" y foto de la cara', [], async () => {
    await dormir(Math.max(0, corte - Date.now()) + 5000);
    t.ver('Sigo en el puesto', 90); t.foto('200-2b-boton'); t.tocar('Sigo en el puesto', true); await dormir(6000); t.foto('200-2b-camara');
    t.tomarFoto(); await dormir(15000); t.foto('200-2b-confirmado');
    t.maestro('- assertNotVisible: "Sigo en el puesto"');
  });
  await paso('200-3 Administradora, Turnos: "Turno doble" con la foto, y ninguna roja', [adm], async () => {
    await pantalla(adm, /Turnos/); await ui.see(adm, /Turno doble/, { timeout: 60000 });
    await ui.tapText(adm, /Turno doble/, { wait: 5000 }); await ui.see(adm, /Venía del turno anterior en el mismo puesto/); await ui.see(adm, /Foto al confirmar el turno/, { timeout: 30000 });
    if (await roja()) throw new Error('hay una roja');
  });

  // ---- El teléfono pasa a ser del supervisor ----
  await paso('200-5a El guarda se va: el supervisor, lejos, toca "Voy a cubrir" en la app', [], async () => {
    await seVa(yo.id); t.gps.en(LEJOS); t.entrar((await supervisor.ya()).email); await dormir(5000);
    await cubrir(); t.foto('200-5a-en-camino'); t.ver('Llegué al sitio', 30);
  });
  if (!(await supervisor.rpc('my_cover_pending', {})).length) {
    await paso('200-5a bis Lo mismo sin el turno que acababa de terminar', [], async () => {
      await admin.patch(`shifts?site_id=eq.${S.id}&ends_at=lt.${new Date().toISOString()}`, { cancelled: true });
      await cubrir(); t.foto('200-5a-en-camino'); t.ver('Llegué al sitio', 30);
    });
  }
  await paso('200-5b Entra al sitio sin tocar nada: "Está cubriendo" en 3 min o menos y la roja se apaga', [adm], async () => {
    const t0 = Date.now(); const pon = setInterval(() => t.gps.en(GEO), 10000); t.gps.en(GEO);
    try { t.ver('Está cubriendo Garita principal', 240); } finally { clearInterval(pon); }
    const s = Math.round((Date.now() - t0) / 1000); t.foto('200-5b-cubriendo');
    if (await roja()) throw new Error('la roja sigue');
    await pantalla(adm, /Alertas/); return `a los ${s} s`;
  });
  await paso('200-6 "Me voy" en la app: a los 5 min suena "Puesto sin guarda"', [], async () => {
    t.maestro('- tapOn: "Me voy"\n- extendedWaitUntil: { visible: "¿Deja el puesto?", timeout: 15000 }'); t.foto('200-6-ventana'); t.maestro('- tapOn: "Me voy"');
    const t0 = Date.now(); await esperar('suena', roja, { max: 720 }); const m = (Date.now() - t0) / 60e3;
    if (m > 6.5) throw new Error(`sonó a los ${m.toFixed(1)} min`); return `a los ${m.toFixed(1)} min`;
  });
  await paso('200-7a Con la ubicación apagada, "Llegué al sitio" no se acepta y dice qué hacer', [], async () => {
    t.gps.en(LEJOS); await cubrir(); t.gps.prendido(false); await dormir(4000);
    t.tocar('Llegué al sitio', true); t.ver('La llegada no quedó marcada', 90); t.foto('200-7a-no-la-acepta');
    if (await activa()) throw new Error('quedó marcada');
    const x = t.texto(); t.tocar('Entendido', true); return x.split('\n').filter((l) => l.length > 60).slice(0, 1).join('');
  });
  await paso('200-7b Se apaga "Guarda sin ubicación" en el sitio: ahora sí queda marcada', [], async () => {
    await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'gps', p_orange_s: null, p_red_s: null, p_enabled: false, p_note: 'Prueba de Claude' });
    t.tocar('Llegué al sitio', true); t.ver('Está cubriendo Garita principal', 90); t.foto('200-7b-marcada');
    await admin.rpc('set_site_alert_timing', { p_site: S.id, p_kind: 'gps', p_orange_s: null, p_red_s: null, p_enabled: true, p_note: null });
  });
  await paso('200-9 Llega con el botón, dentro y con GPS, y el teléfono se apaga de golpe: a los 30 min suena "Puesto sin guarda"', [adm], async () => {
    t.gps.prendido(true); t.gps.en(LEJOS);
    t.maestro('- tapOn: "Me voy"\n- extendedWaitUntil: { visible: "¿Deja el puesto?", timeout: 15000 }\n- tapOn: "Me voy"');
    await cubrir();
    t.gps.en(GEO); await dormir(3000);
    const boton = t.maestro('- tapOn: "Llegué al sitio"', { callado: true });
    t.ver('Está cubriendo Garita principal', 200); t.foto('200-9-llego');
    await esperar('el servidor lo cuenta', activa, { max: 30 }); await dormir(3000);
    t.apagar(); const t0 = Date.now();
    const a = await esperar('suena', roja, { max: 40 * 60, cada: 15 }); const m = (Date.now() - t0) / 60e3;
    await pantalla(adm, /Alertas/); await ui.see(adm, /Puesto sin guarda · Garita principal/, { timeout: 30000 });
    if (m < 25 || m > 38) throw new Error(`sonó a los ${m.toFixed(1)} min`);
    return `a los ${m.toFixed(1)} min de apagarse; llegada ${boton ? 'con el botón' : 'automática (se adelantó al botón)'}: ${a.detail || ''}`;
  });
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
