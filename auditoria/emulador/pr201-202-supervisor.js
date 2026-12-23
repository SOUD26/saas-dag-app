// modo: simular
// En el emulador, como supervisor: PR 202 pasos 1-5 (modo avión) y PR 201 A y B (cuenta de los SMS del pánico).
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
  // El SOS del supervisor va por la persona, no por un sitio (SOS en ruta, PR 212): se busca por quien lo envió.
  const ultimo = async () => (await admin.get(`panic_events?sender_id=eq.${idSup}&order=created_at.desc&limit=1&select=*`))[0];
  const cuenta = (p) => JSON.stringify(Object.fromEntries(Object.entries(p || {}).filter(([k]) => /^sms_/.test(k))));
  const cerrar = async (id) => {
    const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_state`);
    if (a && a.case_state !== 'closed') await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
  };
  const nuevo = (max = 60) => esperar('el pánico llega al servidor', async () => { const p = await ultimo(); return p && !yaHubo.includes(p.id) && (yaHubo.push(p.id), p); }, { max, cada: 3 });
  const sos = async () => { t.mantener('SOS'); await dormir(1500); };
  // t.ver espera hasta 200 s SIN soltar el hilo (maestro corre de forma síncrona): mientras tanto Node no se entera de
  // que el servidor cerró sus conexiones en reposo, y la primera llamada después salía por una conexión muerta
  // ("fetch failed" en 201-A1 y 201-B, también en ramas sin el SOS en ruta). Soltar el hilo un momento deja que las
  // cierre antes de volver a llamar.
  const respira = () => dormir(1500);
  const mal = (m, s) => Object.assign(new Error(m), { screen: s });
  const reabrir = async () => {
    t.sh(`am force-stop ${t.APP}`); t.abrir(); await dormir(12000);
    t.maestro(`- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }`, { callado: true });
    await dormir(3000);
  };
  const adm = await aud.entrar('company_admin');

  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  await paso('202-1 El supervisor entra en el APK y ve su sitio', [], async () => { t.entrar((await supervisor.ya()).email); t.ver('PRUEBA Pendientes', 60); t.foto('202-1-supervisor'); });
  await paso('202-2/3 Modo avión y deslizar: "No se pudo actualizar", con la hora y Reintentar, y ningún sitio "En orden"', [], async () => {
    await t.red.avion(false); aud.anota(`  - red: ${t.red.estado()}`);
    t.sh('input swipe 540 800 540 1700 400'); t.ver('No se pudo actualizar', 90);
    const x = t.texto(); t.foto('202-3-modo-avion');
    if (/\bEn orden\b/.test(x)) throw mal('un sitio dice "En orden"', x);
    if (!/Reintentar/.test(x) || !/Lo que ve es de las/.test(x)) throw mal('falta la hora o Reintentar', x);
    return (x.match(/No se pudo actualizar[^\n]*/) || [])[0];
  });
  await paso('202-4 Alertas en modo avión: no dice "Todo atendido"', [], async () => {
    t.maestro('- tapOn: "(?s)Alertas.*"'); await dormir(5000); const x = t.texto(); t.foto('202-4-alertas');
    if (/Todo atendido/.test(x)) throw mal('dice "Todo atendido"', x);
  });
  await paso('202-5 Vuelve la red, Reintentar: la franja se va', [], async () => {
    await t.red.normal(); t.maestro('- runFlow: { when: { visible: "Reintentar" }, commands: [ { tapOn: { text: "Reintentar", optional: true } } ] }'); // puede irse sola antes del toque: también vale
    t.maestro('- extendedWaitUntil: { notVisible: "(?s).*No se pudo actualizar.*", timeout: 60000 }'); t.foto('202-5-volvio');
  });

  // ---- 201 A y B: supervisor ----
  t.maestro('- tapOn: "(?s)Inicio.*"', { callado: true });
  let pa, antes;
  await paso('201-A1 Supervisor, modo avión con Wi-Fi, SOS sin que nadie atienda: a los 2 min dice "faltan N (no hay línea…)"', [adm], async () => {
    await t.red.avion(true); aud.anota(`  - red: ${t.red.estado()}`); antes = t.smsAlModem();
    await sos(); t.foto('201-A1-recien'); pa = await nuevo();
    t.ver('no hay línea, se sigue intentando', 200); t.foto('201-A1-faltan'); await respira();
    const x = t.texto().match(/Mensaje de texto:[^\n]*/)[0];
    await esperar('la cuenta llega al caso', async () => /[1-9]/.test(cuenta(await ultimo())), { max: 60 });
    await pantalla(adm, /Alertas/);
    return `${x} · base ${cuenta(await ultimo())}`;
  });
  await paso('201-A2 Se quita el modo avión: salen los SMS y la pantalla y el caso pasan a "enviado a N"', [adm], async () => {
    await t.red.normal(); t.ver('enviado a [1-9]', 90); t.foto('201-A2-enviado');
    // Al administrador el SOS del supervisor le suena al instante (SOS en ruta): la pantalla roja tapa la lista, y al caso
    // se entra por su botón. Si ya no está la pantalla roja, por la fila del aviso.
    if (/VER CASO Y MÁS OPCIONES/.test(await ui.text(adm))) await ui.tap(adm, /VER CASO Y MÁS OPCIONES/, { wait: 5000 });
    else await ui.tapText(adm, /SOS del supervisor|P[ÁA]NICO|Pánico/, { wait: 5000 }); const u = await ui.see(adm, /enviado a [1-9][^\n]*/, { timeout: 60000 });
    return `${u.match(/enviado a [1-9][^\n]*/)[0]} · al módem: ${t.smsAlModem() - antes}`;
  });
  await paso('201-A3 Al supervisor que presionó SOS no le suena su propia alarma ni puede "ir en camino" a sí mismo', [adm], async () => {
    const x = t.texto(); t.foto('201-A3-su-propio-panico');
    if (!/VOY EN CAMINO/.test(x)) return 'no le sale';
    t.tocar('VOY EN CAMINO', true); await dormir(8000); t.foto('201-A3-despues-de-tocar');
    const p = await ultimo();
    throw mal(p.attended_by === idSup ? 'su propia alarma le tapa la pantalla, y al tocar "VOY EN CAMINO" el sistema lo da por atendido por él mismo' : 'su propia alarma le tapa la pantalla (el sistema no lo da por atendido)', t.texto());
  });
  if (pa) await cerrar(pa.id);
  await paso('201-B Igual, pero atienden desde otro lado antes de recuperar la línea: no sale ningún SMS', [], async () => {
    await reabrir(); await t.red.avion(true); antes = t.smsAlModem(); await sos(); const p = await nuevo();
    t.ver('no hay línea, se sigue intentando', 200); await respira();
    await admin.rpc('attend_panic', { p_id: p.id }); await dormir(60e3); t.foto('201-B-atendido');
    const intentos = t.smsAlModem(); await t.red.normal(); await dormir(60e3); t.foto('201-B-con-linea');
    const salieron = t.smsAlModem() - intentos; await cerrar(p.id);
    if (salieron > 0) throw new Error(`salieron ${salieron} SMS después de que ya lo atendían`);
    return `0 SMS al módem al volver la línea; pantalla: ${(t.texto().match(/Mensaje de texto:[^\n]*/) || ['sin cuenta'])[0]}`;
  });

  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
