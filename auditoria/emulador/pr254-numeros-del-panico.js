// modo: simular
// PR 254 en el emulador: al supervisor le suena el pánico de un guarda y los números de emergencia del sitio salen en el
// orden que puso la empresa, el mismo de la ficha del sitio. El guarda aprieta por la misma puerta que usa su teléfono.
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, esperar, paso, guarda, sitio, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  execFileSync('psql', [process.env.E2E_DB_URL, '-q', '-v', 'ON_ERROR_STOP=1', '-c', 'update public.companies set phones_required = false']);
  const ga = guarda(1), yoGuarda = await ga.ya(), yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yoGuarda.id], [yoSup.id]);
  for (const x of await admin.get('sites?name=in.("PRUEBA Sitio A","PRUEBA Sitio B")&select=id')) {
    await admin.rpc('set_site_supervisors', { p_site: x.id, p_supervisor_ids: [] }); await admin.rpc('set_site_guards', { p_site: x.id, p_items: [] });
  }
  const NUMEROS = ['PNC Zona 2', 'PNC Zona 9', 'PNC Zona 1', 'Bomberos Municipales'];
  await admin.rpc('save_site_emergency', { p_site_id: S.id, p_items: NUMEROS.map((label, i) => ({ kind: label.startsWith('PNC') ? 'police' : 'fire', label, phone: `5555000${i}` })) });
  // En qué orden aparecen en el teléfono: cuenta la última vez que sale cada uno, porque el renglón de los nacionales también
  // dice "Bomberos Municipales" y la alarma se lee después de la ficha que queda debajo. La lista puede no caber: se desliza y se suma lo nuevo que va saliendo.
  const orden = async () => {
    const vistos = [];
    for (let i = 0; i < 5 && vistos.length < NUMEROS.length; i++) {
      const x = t.texto().toUpperCase();
      vistos.push(...NUMEROS.filter((n) => !vistos.includes(n) && x.includes(n.toUpperCase())).sort((a, b) => x.lastIndexOf(a.toUpperCase()) - x.lastIndexOf(b.toUpperCase())));
      if (vistos.length < NUMEROS.length) { t.sh('input swipe 540 1500 540 900 600'); await dormir(1500); }
    }
    return vistos;
  };
  const enOrden = async (donde) => {
    const v = await orden();
    if (v.join('|') !== NUMEROS.join('|')) throw Object.assign(new Error(`${donde}: se ve ${v.join(', ') || 'ninguno'} y debe ser ${NUMEROS.join(', ')}`), { screen: t.texto() });
    return v.join(', ');
  };
  let id;
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.gps.en(GEO);
  await paso('254-5a El supervisor entra en el APK y abre su sitio: los números de emergencia, en el orden de la empresa', [], async () => {
    t.entrar(yoSup.email); t.ver('PRUEBA Pendientes', 60);
    t.maestro('- scrollUntilVisible: { element: "(?s).*Abrir el sitio.*", timeout: 60000 }\n- tapOn: "(?s).*Abrir el sitio.*"'); await dormir(5000);
    // Las pestañas de la ficha se deslizan de lado: "Configuración" es la última y puede no caber.
    t.maestro('- scrollUntilVisible: { element: "(?s)Configuración.*", direction: RIGHT, timeout: 30000 }\n- tapOn: "(?s)Configuración.*"'); await dormir(2000);
    t.maestro('- scrollUntilVisible: { element: "(?s).*Números de emergencia.*", timeout: 60000 }\n- tapOn: "(?s).*Números de emergencia.*"'); await dormir(4000);
    t.foto('254-5a-ficha-del-sitio');
    return enOrden('Ficha del sitio');
  });
  await paso('254-5b El guarda pide auxilio: al supervisor le suena en el teléfono, con los números en ese mismo orden', [], async () => {
    id = uuid();
    await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    t.ver('VOY EN CAMINO', 90); t.foto('254-5b-alarma');
    const r = await enOrden('Alarma de pánico'); t.foto('254-5b-numeros');
    return r;
  });
  if (id) {
    const [a] = await esperar('el pánico tiene caso', async () => { const x = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id`); return x.length && x; }, { max: 30 }).catch(() => []);
    if (a) await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
  }
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
