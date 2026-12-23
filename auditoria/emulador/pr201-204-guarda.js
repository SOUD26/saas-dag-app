// modo: simular
// En el emulador, como guarda: PR 201 C-F y PR 204 (cuenta de los SMS del pánico y su notificación).
// El módem del emulador acepta los SMS pero no los entrega a nadie: que LLEGUEN a otro teléfono solo se ve con uno real.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, dormir, persona, esperar, paso, guarda, sitio, pantalla, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const { ui } = aud;
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-At', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  sql(`update public.companies set phones_required = false;
    update public.profiles set phone = '+5025555' || case role::text when 'supervisor' then '0001' when 'monitoreo' then '0002' else '0003' end where role::text in ('supervisor','monitoreo','company_admin')`);
  const ga = guarda(1), idSup = (await supervisor.ya()).id, yoGuarda = await ga.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yoGuarda.id], [idSup]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const yaHubo = [];
  const ultimo = async () => (await admin.get(`panic_events?site_id=eq.${S.id}&order=created_at.desc&limit=1&select=*`))[0];
  const cuenta = (p) => JSON.stringify(Object.fromEntries(Object.entries(p || {}).filter(([k]) => /^sms_/.test(k))));
  const cerrar = async (id) => {
    const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_state`);
    if (a && a.case_state !== 'closed') await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
  };
  const nuevo = (max = 60) => esperar('el pánico llega al servidor', async () => { const p = await ultimo(); return p && !yaHubo.includes(p.id) && (yaHubo.push(p.id), p); }, { max, cada: 3 });
  const sos = async () => { t.mantener('SOS'); await dormir(1500); };
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro(`- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }`, { callado: true });
    await dormir(3000);
  };
  // Con el guarda en turno, apagar las radios del teléfono (modo avión, Wi-Fi o datos) tumba al emulador. Aquí la falta de
  // internet es no llegar al servidor, y la falta de línea, que la red telefónica no registre al teléfono.
  const internet = (si) => t.sh(`iptables -${si ? 'D' : 'I'} OUTPUT -p tcp --dport 54321 -j REJECT`);
  const linea = (si) => { t.consola('gsm', 'voice', si ? 'home' : 'unregistered'); };
  const adm = await aud.entrar('company_admin');

  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  // ---- 201 C-F y 204: guarda ----
  await paso('Preparación: el guarda inicia turno y recibe el puesto', [], async () => {
    const ahora = Date.now();
    await admin.post('shifts', { company_id: (await admin.ya()).company_id, site_id: S.id, guard_id: yoGuarda.id, notes: 'Prueba de Claude', starts_at: new Date(ahora - 6e5).toISOString(), ends_at: new Date(ahora + 7 * 3600e3).toISOString() });
    t.entrar(yoGuarda.email); t.iniciarTurno(); await dormir(20000);
    t.adb('root'); await dormir(5000); await t.volvio();
  });
  let pd;
  await paso('201-D1 Guarda sin internet y sin línea, SOS: "SIN SEÑAL: NO HA SALIDO"', [], async () => {
    internet(false); linea(false); await dormir(8000); aud.anota(`  - ${t.red.estado()}`); await sos(); t.foto('201-D1-recien'); t.ver('SIN SEÑAL: NO HA SALIDO', 60); t.foto('201-D1-sin-senal');
  });
  await paso('201-D2 Vuelve solo el internet: "PÁNICO RECIBIDO" y "no ha salido, faltan N (no hay línea, se sigue intentando)"', [], async () => {
    internet(true); pd = await nuevo(120); t.ver('PÁNICO RECIBIDO', 60); await dormir(5000); t.foto('201-D2-recibido'); t.ver('no ha salido, faltan? [1-9][0-9]* \\(no hay línea, se sigue intentando\\)', 60);
    return (t.texto().match(/Mensaje de texto:[^\n]*/) || [])[0];
  });
  await paso('201-E El supervisor abre ese caso: "no ha salido, faltan N", con la hora de la cuenta', [], async () => {
    const sup = await aud.entrar('supervisor'); await ui.tap(sup, /^(VER CASO Y MÁS OPCIONES)/, { wait: 6000, timeout: 30000 });
    const u = await ui.see(sup, /no ha salido, faltan? \d+[^\n]*/, { timeout: 60000 }); await aud.captura(sup, '201-E-caso-supervisor'); await sup.ctx.close();
    return u.match(/[^\n]*no ha salido, faltan? \d+[^\n]*/)[0];
  });
  await paso('201-F Vuelve la línea: en menos de 1 min salen los SMS y el caso pasa a "enviado a N"', [adm], async () => {
    const t0 = Date.now(); linea(true); t.ver('enviado a [1-9]', 60); t.foto('201-F-enviado'); const s = Math.round((Date.now() - t0) / 1000);
    await pantalla(adm, /Alertas/); await ui.tapText(adm, /P[ÁA]NICO|Pánico/, { wait: 5000 }); const u = await ui.see(adm, /enviado a [1-9][^\n]*/, { timeout: 60000 });
    return `${u.match(/enviado a [1-9][^\n]*/)[0]}, a los ${s} s`;
  });
  if (pd) await cerrar(pd.id);
  // Al final: si el emulador se cae al mandar SMS de verdad, lo demás ya quedó visto.
  let pc;
  await paso('201-C Guarda en turno, sin datos ni Wi-Fi y con línea, SOS: "ENVIANDO POR MENSAJE…" y luego "enviado a N"', [], async () => {
    linea(true); await reabrir(); internet(false); const antes = t.smsAlModem(); await sos(); t.foto('201-C1-recien');
    t.ver('enviado a [1-9]', 100); t.foto('201-C2-enviado');
    const x = t.texto().match(/enviado a [^\n.]*/)[0], n = Number(x.match(/enviado a (\d+)/)[1]);
    await dormir(5000); const m = t.smsAlModem() - antes;
    if (m && m !== n) throw new Error(`dice ${n} y al módem le llegaron ${m}`);
    return `${x} · al módem: ${m}`;
  });
  await paso('204-2 La notificación "Pánico" sigue el resultado y no se repite ningún SMS en 12 min', [], async () => {
    const base = t.smsAlModem(), n0 = t.aviso('Pánico'), t0 = Date.now(); let suelta = n0 && !n0.fijo ? 0 : null;
    while (Date.now() - t0 < 13 * 60e3) { await dormir(30e3); const a = t.aviso('Pánico'); if (suelta === null && a && !a.fijo) suelta = Math.round((Date.now() - t0) / 60e3); }
    const rep = t.smsAlModem() - base; if (rep) throw new Error(`se repitieron ${rep} SMS`);
    return `al empezar ${JSON.stringify(n0)}; ${suelta === null ? 'a los 13 min sigue fija' : `normal a los ${suelta} min`}`;
  });
  await paso('201-C3 Vuelve internet: el pánico entra al sistema', [], async () => { internet(true); pc = await nuevo(120); t.foto('201-C3-recibido'); return cuenta(await ultimo()); });
  if (pc) await cerrar(pc.id);
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
