// Un teléfono Android de verdad (emulado) para los guiones de auditoria/emulador/: la app se maneja con Maestro, como una
// persona, y lo demás (GPS, modo avión, línea, cámara) se le hace al aparato. Solo contra la base desechable de la corrida.
const { execFileSync, spawnSync, spawn } = require('child_process');
const fs = require('fs');
const path = require('path');
const clave = require('../e2e/api').password();
const OUT = path.join(process.env.E2E_OUT, '..');
const APP = 'com.saasdag.saas_dag_app';
const dormir = (ms) => new Promise((r) => setTimeout(r, ms));
const re = (r) => `(?s).*${r}.*`; // Maestro exige que la expresión cubra todo el texto del elemento

module.exports = (aud) => {
  const adb = (...a) => execFileSync('adb', a, { encoding: 'utf8', timeout: 60000, maxBuffer: 64e6 });
  const sh = (c) => adb('shell', c).replace(/\r/g, '');
  const consola = (...a) => { try { return adb('emu', ...a); } catch (e) { return e.message; } };
  let n = 0;
  // Corre unas órdenes de Maestro. Si fallan, el error dice lo que había en pantalla.
  function maestro(yaml, { env = {}, tope = 420, callado } = {}) {
    const f = `/tmp/flujo-${++n}.yaml`;
    fs.writeFileSync(f, `appId: ${APP}\n---\n${yaml.trim()}\n`);
    const r = spawnSync('maestro', ['test', '-e', `CLAVE=${clave}`, ...Object.entries(env).flatMap(([k, v]) => ['-e', `${k}=${v}`]), f],
      { encoding: 'utf8', timeout: tope * 1000, maxBuffer: 64e6 });
    if (r.status === 0) return true;
    if (callado) return false;
    const e = new Error(`en el teléfono: ${`${r.stdout}\n${r.stderr}`.split(clave).join('[OCULTO]').split('\n').filter((l) => /FAILED|rror|❌/.test(l)).slice(0, 4).join(' / ').slice(0, 400)}`);
    e.screen = texto();
    throw e;
  }
  function nodos() {
    for (let i = 0; i < 3; i++) {
      const r = spawnSync('maestro', ['hierarchy'], { encoding: 'utf8', timeout: 90000, maxBuffer: 64e6 });
      const ini = (r.stdout || '').indexOf('{');
      try {
        const out = [];
        (function anda(x) { if (x.attributes) out.push(x.attributes); (x.children || []).forEach(anda); })(JSON.parse(r.stdout.slice(ini)));
        return out;
      } catch { /* otra vez */ }
    }
    return [];
  }
  const texto = () => nodos().map((a) => a.text || a.accessibilityText || a.hintText || '').filter(Boolean).join('\n');
  const ver = (r, s = 30) => maestro(`- extendedWaitUntil:\n    visible: ${JSON.stringify(re(r))}\n    timeout: ${s * 1000}`, { tope: s + 90 });
  const tocar = (r, exacto) => maestro(`- tapOn: ${JSON.stringify(exacto ? r : re(r))}`);
  // Mantiene el dedo `ms` sobre el elemento con ese texto (SOS se envía a los 2 s).
  function mantener(t, ms = 2600) {
    const a = nodos().find((x) => new RegExp(t).test(`${x.text || ''} ${x.accessibilityText || ''}`) && x.bounds);
    if (!a) { const e = new Error(`no está "${t}" en el teléfono`); e.screen = texto(); throw e; }
    const [x1, y1, x2, y2] = a.bounds.match(/-?\d+/g).map(Number);
    const x = Math.round((x1 + x2) / 2), y = Math.round((y1 + y2) / 2);
    sh(`input swipe ${x} ${y} ${x} ${y} ${ms}`);
  }
  function foto(nombre) {
    try {
      fs.writeFileSync(path.join(process.env.E2E_OUT, `${nombre}.png`), execFileSync('adb', ['exec-out', 'screencap', '-p'], { timeout: 60000, maxBuffer: 64e6 }));
      aud.anota(`- 📷 ${nombre}.png`);
    } catch (e) { aud.anota(`  - sin captura ${nombre}: ${e.message.slice(0, 100)}`); }
  }
  // Entra desde cero. Cada pantalla de primera vez se pasa solo si aparece.
  const PRIMERA_VEZ = `
- repeat:
    times: 4
    commands:
      - runFlow: { when: { visible: "Entendido" }, commands: [ { tapOn: "Entendido" } ] }
      - runFlow: { when: { visible: "Aceptar y continuar" }, commands: [ { tapOn: "Leí y acepto estos términos." }, { tapOn: "Aceptar y continuar" } ] }
      - runFlow: { when: { visible: "Preparar este teléfono" }, commands: [ { scrollUntilVisible: { element: "Continuar de todos modos" } }, { tapOn: "Continuar de todos modos" } ] }
- runFlow: { when: { visible: "Elija su sitio" }, commands: [ { tapOn: "(?s).*PRUEBA Pendientes.*" } ] }`;
  function entrar(correo) {
    const g = /^(.+)@([a-z0-9]+)\.guardas\.invalid$/i.exec(correo);
    maestro(`
- launchApp: { clearState: true, permissions: { all: allow } }
- extendedWaitUntil: { visible: "Soy guarda de seguridad", timeout: 90000 }
${g ? `- tapOn: "Soy guarda de seguridad"
- tapOn: "Código de empresa"
- inputText: "${g[2].toUpperCase()}"
- tapOn: "Usuario"
- inputText: "${g[1]}"` : `- tapOn: "Correo electrónico"
- inputText: "${correo}"`}
- tapOn: "Contraseña"
- inputText: \${CLAVE}
- hideKeyboard
- tapOn: "Ingresar"
- extendedWaitUntil: { notVisible: "Ingresar", timeout: 60000 }
${PRIMERA_VEZ}`);
  }
  // El botón de Inicio dice el puesto de su turno: "Recibir Garita principal". "Recibir el puesto" es el del equipo, después.
  const RECIBIR = 'Recibir (?!el puesto).*';
  // Inicia el turno y recibe el puesto, pasando por las pantallas que salgan.
  const iniciarTurno = () => maestro(`
- scrollUntilVisible: { element: "${RECIBIR}", timeout: 30000 }
- tapOn: "${RECIBIR}"
- repeat:
    while: { notVisible: "(?s).*En turno.*" }
    times: 20
    commands:
      - runFlow: { when: { visible: "Entendido, las cumpliré" }, commands: [ { tapOn: "Entendido, las cumpliré" } ] }
      - runFlow: { when: { visible: "Recibir el puesto" }, commands: [ { tapOn: "Recibir el puesto" } ] }
      - runFlow: { when: { visible: "Aceptar" }, commands: [ { tapOn: "Aceptar" } ] }
- extendedWaitUntil: { visible: "(?s).*En turno.*", timeout: 30000 }`);
  // La cámara de Android (la de fábrica del emulador): dispara y acepta.
  const tomarFoto = () => maestro(`
- repeat:
    times: 3
    commands:
      - runFlow: { when: { visible: "(?i)(next|while using the app|got it|ok)" }, commands: [ { tapOn: "(?i)(next|while using the app|got it|ok)" } ] }
- tapOn: { id: ".*shutter_button.*" }
- extendedWaitUntil: { visible: { id: ".*done_button.*" }, timeout: 30000 }
- tapOn: { id: ".*done_button.*" }`);

  const volvio = async () => { spawnSync('adb', ['wait-for-device'], { timeout: 120000 }); await dormir(4000); };
  // Las órdenes de red corren DENTRO del teléfono: mientras cambia la red, adb puede quedar suelto un momento.
  const dentro = async (c, s = 12) => { sh(`nohup sh -c '${c}' >/dev/null 2>&1 &`); await dormir(s * 1000); await volvio(); };
  const red = {
    avion: (wifi) => dentro(`cmd connectivity airplane-mode enable; sleep 3; svc wifi ${wifi ? 'enable' : 'disable'}`, 18),
    wifi: (si) => dentro(`svc wifi ${si ? 'enable' : 'disable'}`, 15),
    normal: () => dentro('cmd connectivity airplane-mode disable; svc wifi enable; svc data enable', 20),
    sinInternet: () => dentro('svc wifi disable; svc data disable', 10), // la línea para llamadas y SMS sigue
    estado: () => sh('settings get global airplane_mode_on; settings get global wifi_on; dumpsys telephony.registry | grep -m1 mServiceState').replace(/\s+/g, ' ').slice(0, 300),
  };
  const gps = {
    en: (g) => consola('geo', 'fix', String(g.lng), String(g.lat)),
    prendido: (si) => sh(`settings put secure location_mode ${si ? 3 : 0}`),
  };
  // Los SMS que la app le entregó de verdad al módem, según el registro de radio de Android.
  const smsAlModem = () => (sh('logcat -b radio -d | grep -cE "> ?(RIL_REQUEST_)?(SEND_SMS|IMS_SEND_SMS)" || true').match(/\d+/) || ['0'])[0] * 1;
  const aviso = (titulo) => {
    const d = sh('dumpsys notification --noredact').split('NotificationRecord(').filter((x) => x.includes(`pkg=${APP}`) && new RegExp(`android\\.title=String \\(${titulo}\\)`).test(x));
    return d.length ? { fijo: /flags=[^\n]*ONGOING_EVENT/.test(d[0]), texto: (d[0].match(/android\.(?:bigText|text)=[^(]*\(([^\n]*)\)/) || [])[1] || '' } : null;
  };
  // Los permisos que la persona da en los ajustes. En Android 17 se pierden al borrar los datos de la app (`entrar`).
  function permisos() {
    for (const c of ['settings put global hide_error_dialogs 1', 'settings put global show_first_crash_dialog 0', `dumpsys deviceidle whitelist +${APP}`,
      `cmd notification allow_dnd ${APP}`, `appops set ${APP} USE_FULL_SCREEN_INTENT allow`, `appops set ${APP} SYSTEM_ALERT_WINDOW allow`,
      'settings put secure location_mode 3', 'logcat -G 8M', 'logcat -b radio -G 4M']) { try { sh(c); } catch (e) { aud.anota(`  - ${c.slice(0, 40)}: ${e.message.slice(0, 80)}`); } }
  }
  async function instalar(apk) {
    adb('install', '-r', '-g', apk);
    permisos();
    const log = fs.openSync(path.join(OUT, 'logcat.txt'), 'w');
    spawn('adb', ['logcat', '-v', 'time'], { stdio: ['ignore', log, 'ignore'], detached: true }).unref();
  }
  const abrir = () => maestro('- launchApp: { stopApp: false }');
  const apagar = () => consola('kill'); // de golpe, como quien se queda sin teléfono
  return { APP, adb, sh, consola, maestro, nodos, texto, ver, tocar, mantener, foto, entrar, iniciarTurno, tomarFoto, red, gps, smsAlModem, aviso, permisos, instalar, abrir, apagar, volvio };
};
