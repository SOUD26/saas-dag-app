// El APK de la vista de prueba en un emulador, instalado junto al APK real (docs/disenos/vista-apk.md, casos A1 a A14).
// Toca la pantalla como una persona: busca dónde está cada cosa y manda el toque de Android a ese punto. Lo de la página se busca en
// la página (el APK de prueba es depurable; el que se publica, no) y lo propio de la app, con el lector de accesibilidad.
// Uso: node e2e/vista-apk.js <apk de prueba> <apk como se publica> <apk real> [carpeta de capturas]
//   El de prueba abre la página de este mismo código, servida aquí, y a la base y al mapa los contesta `vista-falsos.js` desde el
//   depurador de la página: lo que se publica no lleva nada de esto. El otro abre la publicada.
const { execFileSync } = require('child_process');
const fs = require('fs');
const http = require('http');
const path = require('path');
const { _android } = require('playwright');
const { servir } = require('./vista-servidor');
const { mapaFalso, baseFalsa } = require('./vista-falsos');
const { demoFalsa } = require('./vista-modelos');

const [DE_PRUEBA, DE_VERDAD, REAL, CAPTURAS = 'capturas-vista-apk'] = process.argv.slice(2);
const PUERTO = 8787;
const NUESTRA = 'com.saasdag.vista', SUYA = 'com.saasdag.saas_dag_app';
const GOOGLE = 'com.google.android.gms';
const SUENA = 'Vista de prueba: solo para mirar y no suena.';
const PUBLICADA = 'saas-dag-vista.pages.dev';
const FALLO = 'No se pudo abrir la vista', ABRIENDO = 'Abriendo la vista…';
const SITIO = 'Villas del Encino', GUARDA = 'Óscar';

const adb = (...a) => execFileSync('adb', a, { encoding: 'utf8', maxBuffer: 1 << 26 });
const sh = (...a) => adb('shell', ...a);
const espera = (ms) => new Promise((l) => setTimeout(l, ms));
const exigir = (bien, que) => { if (!bien) throw new Error(que); };

/** Lo que el lector de accesibilidad ve en la pantalla: [{ texto, x, y, arriba, izquierda, clase }]. */
function pantalla() {
  let xml = '';
  try {
    sh('uiautomator', 'dump', '/sdcard/ui.xml');
    xml = sh('cat', '/sdcard/ui.xml');
  } catch { /* la pantalla se estaba moviendo: se vuelve a leer */ }
  const limpio = (t) => t.replace(/&#10;/g, ' ').replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/\s+/g, ' ').trim();
  return [...xml.matchAll(/<node [^>]*>/g)].map(([n]) => {
    const de = (k) => limpio(n.match(new RegExp(` ${k}="([^"]*)"`))?.[1] ?? '');
    const [a, b, c, d] = de('bounds').match(/\d+/g)?.map(Number) ?? [0, 0, 0, 0];
    return { texto: de('text') || de('content-desc'), x: (a + c) / 2, y: (b + d) / 2, izquierda: a, arriba: b, clase: de('class') };
  });
}
async function ver(texto, seg = 40) {
  const fin = Date.now() + seg * 1000;
  let hay;
  do {
    hay = pantalla();
    const n = hay.find((x) => x.texto === texto) ?? hay.find((x) => x.texto.includes(texto));
    if (n) return n;
    await espera(500);
  } while (Date.now() < fin);
  throw new Error(`no se lee "${texto}". Se lee: ${hay.map((x) => x.texto).filter(Boolean).slice(0, 25).join(' | ')}`);
}
const dedo = (x, y) => sh('input', 'tap', `${Math.round(x)}`, `${Math.round(y)}`);
const tocar = async (texto) => { const n = await ver(texto); dedo(n.x, n.y); };

/** La página que tiene abierta la app de prueba. Cada vez que la app se abre es otra. */
async function pagina() {
  const [telefono] = await _android.devices();
  // Se busca por el número de proceso que Android le dio ahora: por el nombre de la app, el depurador a veces entrega la página de la vez
  // anterior, ya cerrada, porque revisa cuáles hay solo cada tanto.
  const proceso = Number(sh('pidof', NUESTRA)), fin = Date.now() + 60000;
  let vista;
  while (!(vista = telefono.webViews().find((v) => v.pid() === proceso))) {
    exigir(Date.now() < fin, `el depurador no encontró la página del proceso ${proceso}; ve ${telefono.webViews().map((v) => v.pid())}`);
    await espera(200);
  }
  const p = await vista.page();
  p.setDefaultTimeout(60000);
  return p;
}
/** Toca con el dedo algo de la página: su lugar en la página, llevado a la pantalla. */
async function tocarEn(p, cosa) {
  await cosa.waitFor();
  const caja = await cosa.boundingBox(), densidad = await p.evaluate(() => devicePixelRatio);
  const web = pantalla().find((x) => x.clase === 'android.webkit.WebView');
  exigir(caja && web, 'no se encontró dónde tocar');
  dedo(web.izquierda + (caja.x + caja.width / 2) * densidad, web.arriba + (caja.y + caja.height / 2) * densidad);
}
const boton = (p, name) => p.getByRole('button', { name });
const letrero = (p, hasText) => p.locator('.vm-letrero', { hasText }).first();
const titulo = (p, name) => p.getByRole('heading', { name, exact: true });
const atras = () => sh('input', 'keyevent', 'BACK');
const alFrente = () => /topResumedActivity=.*?([\w.]+)\//.exec(sh('dumpsys', 'activity', 'activities'))?.[1];
const abrir = () => { sh('am', 'force-stop', NUESTRA); sh('am', 'start', '-W', '-n', `${NUESTRA}/.Vista`); };
/**
 * La página con su base simulada. Se pone antes de que arranque su programa, para que ni la primera petición salga a la base de verdad.
 * La página sí tiene que haber terminado de cargar: el depurador no la entrega antes, y reteniéndola se esperarían uno al otro sin fin.
 */
async function conBase() {
  const p = await pagina();
  await mapaFalso(p.context());
  await baseFalsa(p.context(), demoFalsa());
  ponerRed('sirve');
  return p;
}
async function abrirCon(comoAbre = abrir) {
  ponerRed('sin programa');
  comoAbre();
  await ver(ABRIENDO);
  return conBase();
}
/** Escribe con el teclado de Android en el campo que tiene el cursor, hasta que quede escrito. */
async function escribir(p, tipo, texto) {
  const campo = p.locator(`input${tipo}:focus`);
  for (let i = 0; i < 10; i++) {
    await campo.waitFor();
    sh('input', 'keycombination', 'KEYCODE_CTRL_LEFT', 'KEYCODE_A');
    sh('input', 'text', texto);
    await espera(500);
    if ((await campo.count()) && (await campo.inputValue()) === texto) return;
  }
  throw new Error('no se pudo escribir en el campo');
}
async function entrar(p) {
  await tocarEn(p, p.locator('input').first());
  await escribir(p, ':not([type=password])', 'persona@prueba.local');
  sh('input', 'keyevent', 'TAB');
  await escribir(p, '[type=password]', 'x');
  sh('input', 'keyevent', 'ENTER');
  await titulo(p, '2 sitios').waitFor();
}
/** La app abierta en la entrada, sin ninguna sesión guardada. */
const enEntrada = async () => {
  sh('pm', 'clear', NUESTRA);
  const p = await abrirCon();
  await ver(SUENA, 90);
  return p;
};
/** La app abierta en los sitios: con la sesión que tenga, o entrando. */
const enSitios = async () => {
  const p = await abrirCon(), campo = p.locator('input').nth(1);
  await titulo(p, '2 sitios').or(campo).first().waitFor();
  if (await campo.count()) await entrar(p);
  await espera(2500);
  return p;
};
/** Un solo atrás, y sale. */
const salir = async () => {
  atras();
  for (let i = 0; i < 10 && alFrente() === NUESTRA; i++) await espera(300);
  exigir(alFrente() !== NUESTRA, 'un toque de atrás no salió de la app');
};
/**
 * La red de la app de prueba, entre ella y la página: `sirve`, `calla` (acepta y no contesta; lo guardado se entrega al volver a servir),
 * `sin programa` (la página carga entera, y su programa arranca cuando se vuelva a servir) o `corta`. Se cambia aquí y no con `adb reverse`, que con conexiones abiertas a veces tumba al propio adb.
 */
const red = { modo: 'sirve', guardados: [], detras: '' };
const pasar = (q, r) => http.get(red.detras + q.url.slice(1), (x) => { r.writeHead(x.statusCode, x.headers); x.pipe(r); }).on('error', () => r.destroy());
const ponerRed = (modo) => { red.modo = modo; if (modo === 'sirve') red.guardados.splice(0).forEach((g) => pasar(...g)); };
const abrirRed = (detras) => new Promise((listo) => {
  red.detras = detras;
  const callar = (...g) => red.guardados.push(g);
  // En lugar del programa va uno que espera y pide el verdadero. Espera con `fetch`, que no deja la página a medio cargar.
  const luego = "fetch('/luego').finally(() => { const s = document.createElement('script'); s.src = 'flutter_bootstrap.js?ya'; document.body.append(s); });";
  const sinPrograma = (q, r) => {
    if (q.url === '/luego') callar(q, r);
    else if (q.url === '/flutter_bootstrap.js') r.writeHead(200, { 'Content-Type': 'text/javascript', 'Cache-Control': 'no-store' }).end(luego);
    else pasar(q, r);
  };
  const modos = { sirve: pasar, calla: callar, 'sin programa': sinPrograma, corta: (q) => q.socket.destroy() };
  http.createServer((q, r) => modos[red.modo](q, r)).listen(PUERTO, '127.0.0.1', listo);
});
const foto = (n) => fs.writeFileSync(path.join(CAPTURAS, `${n}.png`), execFileSync('adb', ['exec-out', 'screencap', '-p'], { maxBuffer: 1 << 26 }));
/** Quita o devuelve el internet del teléfono con su cortafuegos. No con el modo avión: la radio del emulador a veces no vuelve a conectar. */
const internet = (si) => {
  for (const tabla of ['iptables', 'ip6tables']) {
    for (const red of ['tcp', 'udp']) {
      for (const puerto of ['53', '443', '853']) sh('su', '0', tabla, '-w', si ? '-D' : '-I', 'OUTPUT', '-p', red, '--dport', puerto, '-j', 'REJECT');
    }
  }
};
/** Espera a que el teléfono llegue de verdad a la página publicada. */
const conInternet = async () => {
  const fin = Date.now() + 120000;
  do {
    try {
      sh(`nc -w 5 ${PUBLICADA} 443 </dev/null >/dev/null`);
      return;
    } catch { await espera(1000); }
  } while (Date.now() < fin);
  const como = ['device_provisioned', 'mobile_data', 'wifi_on'].map((k) => `${k}=${sh('settings', 'get', 'global', k).trim()}`).join(', ');
  throw new Error(`el emulador no tiene internet tras 2 minutos: no llega a ${PUBLICADA} (${como}). La app no se probó.`);
};
/**
 * Termina de preparar el teléfono. El emulador a veces se queda "en preparación", y Android le deja los datos apagados toda la prueba:
 * nadie lo notaba hasta A7, el único caso que sale a internet. Un teléfono ya preparado, en cambio, pone su pantalla de bloqueo:
 * se le quita, y no se empieza mientras siga a la vista.
 */
const preparar = async () => {
  sh('locksettings', 'set-disabled', 'true');
  sh('svc', 'power', 'stayon', 'true');
  sh('settings', 'put', 'global', 'device_provisioned', '1');
  sh('settings', 'put', 'secure', 'user_setup_complete', '1');
  sh('svc', 'data', 'enable');
  await conInternet();
  const fin = Date.now() + 60000;
  do {
    sh('input', 'keyevent', 'KEYCODE_WAKEUP');
    sh('wm', 'dismiss-keyguard');
    await espera(1000);
  } while (/KeyguardShowing=true/.test(sh('dumpsys', 'activity', 'activities')) && Date.now() < fin);
  exigir(!/KeyguardShowing=true/.test(sh('dumpsys', 'activity', 'activities')), 'el emulador no quitó su pantalla de bloqueo en un minuto. La app no se probó.');
};

(async () => {
  fs.mkdirSync(CAPTURAS, { recursive: true });
  const servido = await servir(path.resolve(__dirname, '../build/vista'), PUERTO + 1);
  await abrirRed(servido.url);
  await preparar();
  adb('reverse', `tcp:${PUERTO}`, `tcp:${PUERTO}`);
  // La pantalla de inicio del emulador a veces se traba al arrancar y su aviso ("Pixel Launcher isn't responding") o ella misma se
  // ponen encima de la app. Aquí no se prueba: se apaga y queda la de respaldo del sistema.
  const inicio = sh('cmd', 'package', 'resolve-activity', '--brief', '-c', 'android.intent.category.HOME', '-a', 'android.intent.action.MAIN').trim().split('\n').pop().split('/')[0];
  sh('pm', 'disable-user', '--user', '0', inicio);
  // Los servicios de Google del emulador se actualizan al arrancar, y al reiniciarse Android cierra toda app con una página abierta
  // ("depends on provider … FontsProvider in dying proc", que las páginas usan para las letras). Se apagan hasta A8, que abre la app real.
  sh('pm', 'disable-user', '--user', '0', GOOGLE);
  sh('settings', 'put', 'global', 'heads_up_notifications_enabled', '0'); // ningún aviso del emulador tapa la app
  sh('settings', 'put', 'global', 'hide_error_dialogs', '1');
  sh('am', 'start', '-W', '-a', 'android.intent.action.MAIN', '-c', 'android.intent.category.HOME');
  let mal = 0;
  const caso = async (nombre, hacer) => {
    let reloj, trabado = false;
    try {
      // Ningún caso espera sin fin: si algo se traba, se dice en cuál y con su captura, en vez de agotar el tiempo del chequeo en silencio.
      await Promise.race([hacer(), new Promise((_, no) => { reloj = setTimeout(() => { trabado = true; no(new Error('lleva 5 minutos sin terminar')); }, 300000); })]);
      console.log(`bien  ${nombre}`);
    } catch (e) {
      mal++;
      ponerRed('sirve'); // que la falla de un caso no arrastre a los siguientes
      console.log(`::error::${nombre}: ${e.message}`);
      foto(`falla-${nombre.split(' ')[0]}`);
      // Si la app se cayó o Android la volvió a armar, aquí dice cuándo y por qué. Lo completo queda con las capturas.
      const registro = adb('logcat', '-d', '-b', 'all', '-v', 'threadtime');
      fs.writeFileSync(path.join(CAPTURAS, `falla-${nombre.split(' ')[0]}.log`), registro);
      console.log(registro.split('\n').filter((l) => l.includes(NUESTRA) && /am_|wm_(finish|relaunch|restart)|Killing|FATAL/.test(l)).slice(-25).join('\n'));
      console.log(sh('dumpsys', 'activity', 'exit-info', NUESTRA).split('\n').slice(0, 30).join('\n'));
      if (trabado) process.exit(1); // sigue a medias: los demás casos ya no dirían nada cierto
    } finally {
      clearTimeout(reloj);
    }
  };

  await caso('A1 se instala junto al APK real y ninguno toca al otro', async () => {
    adb('install', '-r', REAL);
    const antes = sh('dumpsys', 'package', SUYA).match(/versionCode=\d+|lastUpdateTime=.*/g).join();
    adb('install', '-r', DE_PRUEBA);
    const estan = sh('pm', 'list', 'packages', 'com.saasdag');
    exigir(estan.includes(NUESTRA) && estan.includes(SUYA), `instaladas: ${estan}`);
    exigir(sh('dumpsys', 'package', SUYA).match(/versionCode=\d+|lastUpdateTime=.*/g).join() === antes, 'instalarla cambió la app real');
  });

  let p;
  await caso('A2 y M15 abre, dice que no suena, se entra con correo y contraseña, y el 3D dibuja los sitios, uno y un guarda', async () => {
    p = await enEntrada();
    foto('1-entrada');
    exigir(!(await p.getByText(/ejemplo/i).count()), 'todavía ofrece datos de ejemplo');
    await entrar(p);
    exigir(!(await p.getByText('no pudo abrir el mapa').count()), 'el 3D no abrió');
    await p.evaluate(() => document.fonts.ready.then(() => true));
    await espera(2500);
    foto('2-sitios');
    await tocarEn(p, letrero(p, SITIO));
    await titulo(p, SITIO).waitFor();
    await espera(2500);
    foto('3-un-sitio');
    await tocarEn(p, letrero(p, GUARDA));
    await titulo(p, GUARDA).waitFor();
    await espera(1500);
    foto('4-un-guarda');
  });

  await caso('A13 si se gira el teléfono o Android cambia sus colores o su barra, sigue donde estaba', async () => {
    const barra = (n) => sh('cmd', 'overlay', 'enable-exclusive', '--category', `com.android.internal.systemui.navbar.${n}`);
    sh('settings', 'put', 'system', 'accelerometer_rotation', '0');
    for (const cambio of [() => barra('threebutton'), () => barra('gestural'), () => sh('settings', 'put', 'system', 'user_rotation', '1'), () => sh('settings', 'put', 'system', 'user_rotation', '0')]) {
      cambio();
      await espera(3000);
      exigir(await titulo(p, GUARDA).count(), `perdió lo que estaba abierto tras ${cambio}`);
    }
  });

  await caso('A3 el botón atrás cierra lo abierto, de adentro hacia afuera, y al final un solo toque sale', async () => {
    atras();
    await titulo(p, SITIO).waitFor();
    atras();
    await titulo(p, '2 sitios').waitFor();
    exigir(alFrente() === NUESTRA, 'se salió antes de tiempo');
    await salir();
  });

  await caso('A4 sin internet lo dice, y Reintentar sirve', async () => {
    ponerRed('corta');
    abrir();
    await ver(FALLO);
    await ver('Si hay una emergencia, use la app de siempre');
    foto('5-sin-internet');
    // Quien no tiene señal toca Reintentar muchas veces: la app nunca se cierra por eso.
    const viva = sh('pidof', NUESTRA).trim();
    for (let i = 1; i <= 15; i++) {
      await tocar('Reintentar');
      await espera(400);
      await ver(FALLO, 20);
      exigir(sh('pidof', NUESTRA).trim() === viva, `la app se cayó en el toque ${i}`);
    }
    ponerRed('sin programa');
    await tocar('Reintentar');
    await ver(ABRIENDO);
    p = await conBase();
    await titulo(p, '2 sitios').waitFor(); // con la sesión guardada abre en los sitios
  });

  await caso('A5 Salir vuelve a la entrada, y el teclado no la tapa', async () => {
    p = await enSitios();
    await tocarEn(p, boton(p, 'Salir'));
    await ver(SUENA);
    const clave = p.locator('input').nth(1);
    const alto = await p.evaluate(() => innerHeight);
    await tocarEn(p, clave);
    await espera(2500);
    foto('6-teclado');
    const queda = await p.evaluate(() => innerHeight), caja = await clave.boundingBox();
    exigir(/mInputShown=true/.test(sh('dumpsys', 'input_method')), 'no salió el teclado');
    exigir(queda < alto - 100, `la página no se encogió: ${alto} y ${queda}`);
    exigir(caja.y >= 0 && caja.y + caja.height <= queda, `la contraseña queda en ${caja.y}, con ${queda} a la vista`);
  });

  await caso('A6 al salir no queda nada corriendo, y su único permiso es internet', async () => {
    atras(); // el teclado
    await espera(1000);
    await salir();
    const d = sh('dumpsys', 'package', NUESTRA);
    const pide = d.match(/requested permissions:\s*((?:\s+[\w.]+\s*\n)+)/)?.[1].trim().split(/\s+/) ?? [];
    exigir(pide.join() === 'android.permission.INTERNET', `permisos: ${pide}`);
    // Android tarda unos segundos en apagar el proceso donde se dibujaba la página.
    const sigue = () => /ServiceRecord\{[^}]*com\.saasdag\.vista\//.test(sh('dumpsys', 'activity', 'services'));
    for (let i = 0; i < 20 && sigue(); i++) await espera(1000);
    exigir(!sigue(), 'dejó un servicio corriendo');
    exigir(!sh('dumpsys', 'alarm').includes(NUESTRA), 'dejó una alarma programada');
  });

  await caso('A9 atrás en la entrada sale al primer toque, y al volver a abrirla se entra y el botón sirve igual', async () => {
    await enEntrada();
    await salir();
    p = await abrirCon(() => sh('am', 'start', '-W', '-n', `${NUESTRA}/.Vista`));
    await ver(SUENA, 90);
    await entrar(p);
    await espera(2500);
    await tocarEn(p, letrero(p, SITIO));
    await titulo(p, SITIO).waitFor();
    atras();
    await titulo(p, '2 sitios').waitFor();
    exigir(alFrente() === NUESTRA, 'se salió antes de tiempo');
    await salir();
  });

  await caso('A14 con la página ocupada, atrás espera y no cierra la app', async () => {
    p = await enSitios();
    await tocarEn(p, letrero(p, SITIO));
    await titulo(p, SITIO).waitFor();
    await espera(2500);
    await p.evaluate(() => { setTimeout(() => { const fin = Date.now() + 3000; while (Date.now() < fin); }, 0); });
    atras();
    await titulo(p, '2 sitios').waitFor();
    exigir(alFrente() === NUESTRA, 'un atrás con la página ocupada cerró la app');
    await salir();
  });

  sh('pm', 'clear', NUESTRA); // lo que sigue abre sin sesión: a la base de verdad no le pide nada
  await caso('A10 si la página se cae, lo dice, y Reintentar la abre', async () => {
    abrir();
    await ver(SUENA, 90);
    const viva = sh('pidof', NUESTRA).trim();
    const paginas = sh('ps', '-A', '-o', 'PID,NAME').split('\n').filter((l) => l.includes('sandboxed_process')).map((l) => l.trim().split(/\s+/)[0]);
    exigir(paginas.length, 'no se encontró el proceso de la página');
    sh('su', '0', 'kill', '-9', ...paginas);
    await ver(FALLO);
    await ver('Se cerró de repente. Toque Reintentar.');
    foto('8-se-cerro');
    exigir(sh('pidof', NUESTRA).trim() === viva, 'la app se cayó con la página');
    await tocar('Reintentar');
    await ver(SUENA, 90);
    await salir();
  });

  await caso('A11 con señal pero sin respuesta, avisa a los 25 segundos; Reintentar sirve, y si al fin llega se abre sola', async () => {
    ponerRed('calla');
    const desde = Date.now();
    abrir();
    await ver(ABRIENDO);
    await ver(FALLO, 45);
    exigir(Date.now() - desde > 20000, 'avisó antes de tiempo');
    await ver('Revise su internet y toque Reintentar');
    await tocar('Reintentar');
    await ver(ABRIENDO, 15);
    await ver(FALLO, 45);
    ponerRed('sirve');
    await ver(SUENA, 90);
    exigir(!pantalla().some((x) => x.texto.includes(FALLO)), 'el aviso sigue puesto');
  });

  await caso('A12 con la página sin contestar, atrás sale', async () => {
    ponerRed('calla');
    abrir();
    await ver(ABRIENDO);
    await salir();
    ponerRed('sirve');
  });

  await caso('A7 el APK como se publica: sin internet lo dice, y con internet abre la página publicada', async () => {
    adb('uninstall', NUESTRA); // el de prueba lleva otra firma
    adb('install', '-r', DE_VERDAD);
    internet(false);
    abrir();
    await ver(FALLO);
    internet(true);
    await conInternet();
    await tocar('Reintentar');
    await ver(SUENA, 90);
    foto('7-publicada');
  });

  await caso('A8 se quita sin tocar la app real, y la real abre', async () => {
    adb('uninstall', NUESTRA);
    sh('pm', 'enable', GOOGLE);
    exigir(sh('pm', 'list', 'packages', SUYA).includes(SUYA), 'se fue la app real');
    sh('monkey', '-p', SUYA, '-c', 'android.intent.category.LAUNCHER', '1');
    for (let i = 0; i < 20 && alFrente() !== SUYA; i++) await espera(500);
    exigir([SUYA, 'com.android.permissioncontroller', 'com.google.android.permissioncontroller'].includes(alFrente()), `al frente: ${alFrente()}`);
  });

  servido.cerrar();
  process.exit(mal ? 1 : 0);
})();
