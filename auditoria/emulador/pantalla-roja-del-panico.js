// modo: simular
// La pantalla roja del pánico en un teléfono (docs/disenos/la-pantalla-roja-dice-la-verdad.md): acostada, con el aviso de
// Android, y al cerrarse el caso. El emulador no recibe avisos de Google, así que el mensaje se le entrega a la app por la
// misma puerta por donde entra el de verdad (hace falta `adb root`, que el emulador sí deja).
module.exports = async (aud) => {
  const { execFileSync } = require('child_process');
  const { GEO, uuid, dormir, persona, paso, guarda, sitio, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const admin = persona('company_admin'), supervisor = persona('supervisor');
  sql('update public.companies set phones_required = false');
  const ga = guarda(1), yoGuarda = await ga.ya(), yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yoGuarda.id], [yoSup.id]);

  const llega = (datos) => t.sh(`am broadcast -f 32 -a com.google.android.c2dm.intent.RECEIVE -n ${t.APP}/com.google.firebase.iid.FirebaseInstanceIdReceiver `
    + Object.entries({ 'google.message_id': uuid(), from: '1', ...datos }).map(([k, v]) => `--es ${k} '${String(v).replace(/'/g, '')}'`).join(' '));
  const acostado = (si) => { t.sh('settings put system accelerometer_rotation 0'); t.sh(`settings put system user_rotation ${si ? 1 : 0}`); };
  const inicio = () => t.sh('input keyevent KEYCODE_HOME');
  // Un pánico de verdad en la base, y su alarma tal como la arma la base para este supervisor.
  async function suena() {
    const id = uuid();
    await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    const [f] = JSON.parse(sql(`select coalesce(json_agg(o.data), '[]') from public.push_outbox o where o.subject_id = '${id}' and o.kind = 'panic' and o.user_id = '${yoSup.id}'`));
    if (!f) throw new Error('la base no preparó la alarma del supervisor');
    llega({ type: 'panic', ...f });
    return id;
  }
  async function cierra(id) {
    const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id`);
    await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
    const hora = sql(`select created_at from public.push_outbox where subject_id = '${id}' and kind = 'panic_closed' limit 1`);
    llega({ type: 'panic_closed', event_id: id, queued_at: new Date(hora).toISOString() });
  }
  // Cómo está puesto el aviso de la sirena.
  const canal = () => (t.sh('dumpsys notification --noredact').split('NotificationRecord(')
    .filter((x) => x.includes(`pkg=${t.APP}`)).map((x) => (x.match(/channel=(panic_alarm\w*)/) || [])[1]).filter(Boolean))[0];
  // ¿El elemento con ese texto se ve entero en la pantalla de ahora?
  function cabe(r) {
    const alto = Math.min(...t.sh('wm size').match(/\d+/g).slice(-2).map(Number));
    const x = t.nodos().find((n) => new RegExp(r).test(`${n.text || ''} ${n.accessibilityText || ''}`) && n.bounds);
    if (!x) throw Object.assign(new Error(`no está "${r}"`), { screen: t.texto() });
    const [, y1, , y2] = x.bounds.match(/-?\d+/g).map(Number);
    if (y1 < 0 || y2 > alto || y2 <= y1) throw new Error(`"${r}" no cabe: va de ${y1} a ${y2} en ${alto}`);
  }

  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  t.adb('root'); await t.volvio();
  t.gps.en(GEO);
  t.entrar(yoSup.email); t.ver('PRUEBA Pendientes', 60);

  let id;
  await paso('C17 Acostado, sin la app abierta: se lee quién y dónde y se ven los botones', [], async () => {
    inicio(); acostado(true); await dormir(3000);
    id = await suena(); await dormir(2500); t.foto('c17-acostado-recien'); await dormir(6000); t.foto('c17-acostado');
    for (const x of ['PRUEBA Pendientes', 'ATENDER', 'SOLO CALLAR']) cabe(x);
  });
  await paso('C11 Con la pantalla roja delante el aviso no flota; al salir, flota y trae el botón de callar', [], async () => {
    acostado(false); await dormir(4000); t.foto('c11-parado');
    const dentro = canal();
    inicio(); await dormir(3000); t.foto('c11-en-otra-app');
    const fuera = canal();
    if (dentro !== 'panic_alarm_quiet' || fuera !== 'panic_alarm_v2') throw new Error(`con la pantalla delante: ${dentro}; en otra app: ${fuera}`);
    t.ver('SOLO CALLAR', 15);
  });
  await paso('C1 Va en camino y se cierra el caso: la pantalla roja lo dice', [], async () => {
    llega({ type: 'panic', ...JSON.parse(sql(`select data from public.push_outbox where subject_id = '${id}' and kind = 'panic' and user_id = '${yoSup.id}' limit 1`)) });
    t.ver('ATENDER', 20); t.tocar('ATENDER'); t.ver('QUEDÓ REGISTRADO', 40); t.foto('c1-usted-va');
    await cierra(id); await dormir(4000); t.foto('c1-cerrado');
    t.ver('PÁNICO CERRADO A LAS', 10);
  });
  await paso('C18 Acostado, dentro de la app', [], async () => {
    acostado(false); t.sh(`am force-stop ${t.APP}`); t.abrir(); t.ver('PRUEBA Pendientes', 60);
    acostado(true); await dormir(3000);
    id = uuid();
    await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    t.ver('VOY EN CAMINO', 90); await dormir(2000); t.foto('c18-app-acostado');
    for (const x of ['PRUEBA Pendientes', 'VOY EN CAMINO', 'SOLO CALLAR']) cabe(x);
  });
  await paso('C20 En la app iba en camino y se cierra: lo dice y espera ENTENDIDO', [], async () => {
    acostado(false); await dormir(3000); t.foto('c20-app-parado');
    t.tocar('VOY EN CAMINO'); t.ver('AYUDA EN CAMINO', 40);
    await cierra(id); await dormir(25000); t.foto('c20-app-cerrado');
    t.ver('PÁNICO CERRADO A LAS', 20); t.tocar('ENTENDIDO');
  });
  acostado(false);
  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
