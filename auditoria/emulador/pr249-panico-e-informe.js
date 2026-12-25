// modo: simular
// PR 249 en el emulador: al supervisor le suena el pánico de un guarda y su caso sale con número. Después el guarda llena en
// su APK el "Informe del pánico": queda en ESE caso, con el mismo número, y no nace otra alerta. El pánico se manda por la
// misma puerta que usa el teléfono: mantener SOS como guarda apaga el emulador.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, alertas, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  execFileSync('psql', [process.env.E2E_DB_URL, '-q', '-v', 'ON_ERROR_STOP=1', '-c', 'update public.companies set phones_required = false']);
  const ga = guarda(1), yoGuarda = await ga.ya(), yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yoGuarda.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const mal = (m) => Object.assign(new Error(m), { screen: t.texto() });
  let a;
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  await paso('249-T1 Al supervisor le suena el pánico en el teléfono y, al abrir el caso, sale con número', [], async () => {
    t.entrar(yoSup.email); t.ver('PRUEBA Pendientes', 60);
    const id = uuid();
    await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    t.ver('VOY EN CAMINO', 90); t.foto('249-t1-alarma');
    a = await esperar('el caso tiene número', async () => { const [x] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id,case_no`); return x && x.case_no && x; }, { max: 60, cada: 3 });
    t.maestro('- scrollUntilVisible: { element: "(?s).*VER CASO Y MÁS OPCIONES.*", timeout: 30000 }\n- tapOn: "(?s).*VER CASO Y MÁS OPCIONES.*"'); await dormir(5000);
    t.ver(`Expediente #${a.case_no}`, 40); t.foto('249-t1-caso');
    return `Expediente #${a.case_no}, igual que en la base`;
  });
  await paso('249-T2 El guarda llena en su teléfono el informe del pánico: queda en el mismo caso y no nace otro número', [], async () => {
    if (!a) throw new Error('no hubo pánico con número en el paso anterior');
    await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
    t.entrar(yoGuarda.email); await dormir(5000); t.foto('249-t2-inicio');
    t.maestro(`
- scrollUntilVisible: { element: "(?s).*(Llenar el informe del guarda|Informe del pánico).*", timeout: 60000 }
- tapOn: "(?s).*(Llenar el informe del guarda|Informe del pánico).*"
- extendedWaitUntil: { visible: "Enviar informe", timeout: 30000 }
- tapOn: "(?s).*Ej. un veh.*"
- inputText: "Un hombre intento entrar por la garita"
- hideKeyboard`);
    t.foto('249-t2-informe'); t.maestro('- tapOn: "Enviar informe"'); t.ver('Informe enviado', 40); t.foto('249-t2-enviado');
    const m = await esperar('el informe llega al caso', async () => { const x = await admin.get(`alert_messages?alert_id=eq.${a.id}&body=like.Informe*&select=body`); return x[0]; }, { max: 60, cada: 3 });
    const otras = (await alertas(admin, S)).filter((x) => /Informe del guarda/.test(x.title));
    if (otras.length) throw mal(`nació otra alerta: ${otras.map((x) => `${x.title} #${x.case_no}`).join(', ')}`);
    if (!m.body.includes(`#${a.case_no}`)) throw mal(`el informe no dice el número del caso: ${m.body}`);
    return `"${m.body.slice(0, 90)}"`;
  });
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
