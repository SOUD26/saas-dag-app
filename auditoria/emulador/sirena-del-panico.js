// modo: simular
// La sirena del pánico en un teléfono (docs/disenos/la-sirena-nunca-falla-callada.md): lo que los simulados no reproducen.
// Se le pregunta a Android qué suena como alarma y en cuánto está «Alarma». Para ver el aviso de respaldo compila aparte un
// APK con el reproductor roto a propósito: la línea se cambia solo en este equipo y ese APK no se publica.
module.exports = async (aud) => {
  const { execFileSync, spawn } = require('child_process');
  const fs = require('fs');
  const { GEO, uuid, dormir, persona, paso, guarda, sitio, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const sql = (q) => execFileSync('psql', [process.env.E2E_DB_URL, '-qAt', '-v', 'ON_ERROR_STOP=1', '-c', q], { encoding: 'utf8' }).trim();
  const APK = 'build/app/outputs/flutter-apk/app-release.apk', BUENO = '/tmp/sirena-buena.apk', ROTO = '/tmp/sirena-rota.apk';

  // Los dos se compilan aquí: Android solo cambia uno por otro si los firmó la misma llave de prueba.
  const compila = (a) => {
    const { port } = new URL(process.env.E2E_API_URL);
    execFileSync('flutter', ['build', 'apk', '--release', '--target-platform', 'android-x64', '--dart-define=APP_BUILD=emulador',
      `--dart-define=SUPABASE_URL=http://10.0.2.2:${port}`, `--dart-define=SUPABASE_KEY=${process.env.E2E_SUPABASE_KEY}`], { stdio: ['ignore', 'ignore', 'inherit'] });
    fs.copyFileSync(APK, a);
  };
  const f = 'android/app/src/main/kotlin/com/saasdag/saas_dag_app/PanicAlarmService.kt', codigo = fs.readFileSync(f, 'utf8');
  if (codigo.split('p.prepare()').length !== 2) throw new Error('cambió la línea del reproductor: ajustar este guion');
  try {
    fs.writeFileSync(f, codigo.replace('p.prepare()', 'error("roto a propósito")'));
    compila(ROTO);
  } finally { fs.writeFileSync(f, codigo); }
  compila(BUENO);
  execFileSync('bash', ['android/gradlew', '-p', 'android', '--stop'], { stdio: 'ignore' }); // libera memoria para el emulador

  const admin = persona('company_admin'), supervisor = persona('supervisor');
  sql('update public.companies set phones_required = false');
  const ga = guarda(1), yoGuarda = await ga.ya(), yoSup = await supervisor.ya();
  const S = await sitio(admin, 'PRUEBA Pendientes', ['Garita principal'], [yoGuarda.id], [yoSup.id]);

  // El mensaje se arma con el mismo archivo que usa la función de servidor, y entra por la puerta del de verdad.
  const ARMA = `import { mensaje } from "file://${require('path').resolve('supabase/functions/send-push/mensaje.ts')}"; console.log(JSON.stringify(mensaje(JSON.parse(Deno.args[0]))));`;
  function entrega(id, kind) {
    const f = sql(`select row_to_json(o) from public.push_outbox o where o.subject_id = '${id}' and o.kind = '${kind}' and o.user_id = '${yoSup.id}' order by o.created_at desc limit 1`);
    if (!f) throw new Error(`la base no preparó "${kind}" para el supervisor`);
    const datos = JSON.parse(execFileSync('deno', ['eval', ARMA, f], { encoding: 'utf8' }));
    t.sh(`am broadcast -f 32 -a com.google.android.c2dm.intent.RECEIVE -n ${t.APP}/com.google.firebase.iid.FirebaseInstanceIdReceiver `
      + Object.entries({ 'google.message_id': uuid(), from: '1', ...datos }).map(([k, v]) => `--es ${k} '${String(v).replace(/'/g, '')}'`).join(' '));
  }
  let id;
  async function suena() {
    t.sh('input keyevent KEYCODE_HOME');
    id = uuid();
    await ga.rpc('trigger_panic', { p_id: id, p_site_id: S.id, p_lat: GEO.lat, p_lng: GEO.lng });
    entrega(id, 'panic');
  }
  async function cierra() {
    const [a] = await admin.get(`alerts?source=eq.panic&source_id=eq.${id}&select=id`);
    await admin.rpc('case_close', { p_alert_id: a.id, p_outcome: 'justified', p_note: 'Prueba de Claude' });
    entrega(id, 'panic_closed');
  }

  // Lo que Android dice que está sonando como alarma: la app (el reproductor) u otro (el aviso, que lo toca Android).
  let uid;
  let crudo = '';
  const alarmas = () => {
    crudo = t.sh('dumpsys audio');
    return crudo.split('\n').filter((l) => /AudioPlaybackConfiguration/.test(l) && /state:started/.test(l) && /USAGE_ALARM/.test(l))
      .map((l) => ({ id: (l.match(/piid:(\d+)/) || [])[1], app: (l.match(/u\/pid:(\d+)/) || [])[1] === uid }));
  };
  // Lo que Android contestó, completo, para cuando algo no cuadra.
  const loDeAndroid = () => { const a = `audio-${Date.now()}.txt`; fs.writeFileSync(`${process.env.E2E_OUT}/../${a}`, crudo); return `ver ${a}`; };
  // Mira seguido durante `s` segundos: en ningún momento puede faltar.
  async function sinHuecos(quien, s) {
    let veces = 0;
    for (const t0 = Date.now(); Date.now() - t0 < s * 1000; veces++) {
      if (quien().length !== 1) throw new Error(`a los ${Date.now() - t0} ms no había uno solo: ${JSON.stringify(alarmas())}\n${loDeAndroid()}`);
      await dormir(150);
    }
    return veces;
  }
  const app = () => alarmas().filter((a) => a.app), aviso = () => alarmas().filter((a) => !a.app);
  // El número del que suena, si suena uno solo. Con UNA lectura: preguntar "¿hay uno?" y después "¿cuál?" son dos, y en estos
  // pasos el sonido se corta justo en medio.
  const cual = (quien) => { const s = quien(); return s.length === 1 ? s[0].id : null; };
  const otro = (quien, era) => () => { const id = cual(quien); return id !== null && id !== era; };
  const volumen = () => t.sh('cmd media_session volume --stream 4 --get').match(/volume is (\d+) in range \[(\d+)\.\.(\d+)\]/).slice(1).map(Number);
  const pon = (v) => t.sh(`cmd media_session volume --stream 4 --set ${v}`);
  async function hasta(que, f, s = 8) {
    const t0 = Date.now();
    while (Date.now() - t0 < s * 1000) { if (f()) return Date.now() - t0; await dormir(200); }
    throw new Error(`${que}: no pasó en ${s} s (suena ${JSON.stringify(alarmas())}, «Alarma» ${volumen().join('/')})\n${loDeAndroid()}`);
  }
  const alMaximo = () => { const [v, , max] = volumen(); return v === max; };
  const como = (n) => hasta(`callada y «Alarma» en ${n}`, () => !alarmas().length && volumen()[0] === n, 12);

  await t.instalar(BUENO);
  t.adb('root'); await t.volvio();
  // `adb root` corta el registro que dejó `instalar`: se abre otra vez.
  spawn('adb', ['logcat', '-v', 'time'], { stdio: ['ignore', fs.openSync(`${process.env.E2E_OUT}/../logcat.txt`, 'a'), 'ignore'], detached: true }).unref();
  const version = t.sh('getprop ro.build.version.sdk').trim();
  if (+version >= 37) t.sh('cmd audio set-enable-hardening enable');
  aud.anota(`Android API ${version}, código ${(process.env.GITHUB_SHA || '').slice(0, 7)}`);
  uid = t.sh(`pm list packages -U ${t.APP}`).match(/uid:(\d+)/)[1];
  t.gps.en(GEO);
  try { t.entrar(yoSup.email); } catch (e) {
    // Android 17: entró, pero le faltan los permisos de los ajustes. Se dan otra vez y se abre de nuevo, como haría la persona.
    if (+version < 37) throw e;
    const tiene = () => t.sh(`appops get ${t.APP} USE_FULL_SCREEN_INTENT; appops get ${t.APP} SYSTEM_ALERT_WINDOW; dumpsys deviceidle whitelist | grep ${t.APP}; dumpsys notification | grep -m3 -i "policy access\\|approved.*${t.APP}"; true`).trim().replace(/\s*\n\s*/g, ' | ');
    aud.anota(`- permisos al entrar: ${tiene()}`);
    t.permisos(); for (const o of ['USE_FULL_SCREEN_INTENT', 'SYSTEM_ALERT_WINDOW']) t.sh(`appops set --uid ${t.APP} ${o} allow`);
    aud.anota(`- permisos después: ${tiene()}`);
    t.sh('input keyevent KEYCODE_HOME'); await dormir(2000); t.abrir(); await dormir(5000);
    t.maestro('- runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }', { callado: true });
  }
  try { t.ver('PRUEBA Pendientes', 60); } catch (e) { t.foto('no-entro'); aud.anota(`\n${e.screen}\n`); throw e; }
  sql(`insert into public.device_tokens (user_id, company_id, token, platform, session_id) select user_id, '${yoSup.company_id}', 'emulador-' || id, 'android', id from auth.sessions where user_id = '${yoSup.id}' order by created_at desc limit 1`);

  await paso('C6 y C7 «Alarma» en 3: suena al máximo, sube si la bajan, y al callarla vuelve a 3', [], async () => {
    pon(3); await suena();
    await hasta('suena la app al máximo', () => app().length === 1 && alMaximo()); await sinHuecos(app, 12); t.foto('c6-suena');
    pon(2); const ms = await hasta('vuelve a subir', alMaximo, 4);
    t.tocar('SOLO CALLAR'); await como(3); await cierra();
    return `bajó a 2 y subió otra vez en ${ms} ms`;
  });
  await paso('C2 Se cae el audio de Android con la sirena sonando: se rehace sola', [], async () => {
    await suena(); await hasta('suena la app', () => app().length === 1 && alMaximo());
    await sinHuecos(app, 2); const era = cual(app);
    t.sh('pkill mediaserver'); const ms = await hasta('otro reproductor', otro(app, era));
    await dormir(3000);
    const a = alarmas();
    if (a.length !== 1 || !a[0].app || !alMaximo()) throw new Error(`quedó ${JSON.stringify(a)}, ${volumen()}`);
    t.tocar('ATENDER'); await como(3); await cierra();
    return `${ms} ms sin sonar`;
  });
  await paso('C29 Una llamada en medio, y colgar: la sirena sigue y al cerrarse el caso el volumen vuelve', [], async () => {
    await suena(); await hasta('suena la app', () => app().length === 1 && alMaximo());
    t.consola('gsm', 'call', '55512345'); await dormir(4000); t.consola('gsm', 'accept', '55512345'); await dormir(4000);
    t.consola('gsm', 'cancel', '55512345'); await dormir(3000); t.foto('c29-al-colgar');
    await hasta('suena al colgar', () => app().length === 1 && alMaximo());
    await cierra(); await como(3);
  });

  // Desde aquí, el reproductor no arranca nunca: suena el aviso, que lo toca Android.
  t.adb('install', '-r', '-g', ROTO); await dormir(3000);
  const canal = () => t.sh('dumpsys notification --noredact').split('NotificationRecord(').filter((x) => x.includes(`pkg=${t.APP}`)).map((x) => (x.match(/channel=(panic_alarm\w*)/) || [])[1]).filter(Boolean);
  await paso('C1 El reproductor no arranca: suena el aviso de respaldo, al máximo y uno solo', [], async () => {
    t.sh('logcat -c'); await suena();
    await hasta('suena el aviso', () => aviso().length === 1 && alMaximo()); t.foto('c1-respaldo');
    await sinHuecos(aviso, 12); // más que los 2 s para empezar y los 5 entre intentos: si Android contestara mal, aquí se vería
    const puesto = t.sh('logcat -d -v time -s PanicAlarm').split('\n').filter((l) => /respaldo/.test(l));
    const c = canal(), a = alarmas();
    if (c.join() !== 'panic_alarm_fallback_v2' || a.length !== 1 || a[0].app) throw new Error(`canales ${c}; ${JSON.stringify(a)}`);
    if (puesto.length !== 1) throw new Error(`se puso ${puesto.length} veces:\n${puesto.join('\n')}`);
    // Cuánto tardó Android en tocarlo: la hora de nuestro renglón contra la de su registro de sonidos.
    const seg = (h) => h.split(/[:.]/).reduce((a, x, i) => a + Number(x) * [3600, 60, 1, 0.001][i], 0);
    const mio = seg(puesto[0].match(/\d\d:\d\d:\d\d\.\d{3}/)[0]);
    const toca = cual(aviso);
    const suyo = t.sh('dumpsys audio').split('\n').filter((l) => l.includes(`piid:${toca} `) && /started/.test(l)).map((l) => (l.match(/\d\d:\d\d:\d\d[:.]\d{3}/) || [])[0]).filter(Boolean)[0];
    return suyo ? `Android tardó ${Math.round((seg(suyo) - mio) * 1000)} ms en tocarlo` : 'sin la hora de Android';
  });
  await paso('C23 Despliegan la barra: Android corta el aviso y vuelve a sonar', [], async () => {
    await sinHuecos(aviso, 2); const era = cual(aviso);
    t.sh('cmd statusbar expand-notifications');
    const ms = await hasta('suena otra vez', otro(aviso, era));
    t.foto('c23-barra'); t.sh('cmd statusbar collapse'); await dormir(3000);
    if (aviso().length !== 1 || !alMaximo()) throw new Error(`quedó ${JSON.stringify(alarmas())}`);
    return `${ms} ms`;
  });
  await paso('C23 Llega un aviso con sonido de otra app: el pánico vuelve a sonar', [], async () => {
    t.sh("cmd notification post -t 'Otra app' otra 'Un mensaje cualquiera'"); await dormir(4000);
    await hasta('suena otra vez', () => aviso().length === 1 && alMaximo());
  });
  await paso('C7 y C9 Con el respaldo: sube si lo bajan, y al cerrarse el caso calla y vuelve a 3', [], async () => {
    const [, min] = volumen(); pon(min);
    await hasta('vuelve a subir y suena', () => alMaximo() && aviso().length === 1);
    await cierra(); await como(3);
    return `lo más bajo que deja este Android es ${min}`;
  });

  const malos = resultados.filter((r) => !r.bien).length;
  aud.anota(`\n**${resultados.length - malos} bien, ${malos} mal.**`);
  if (malos) process.exitCode = 1;
};
