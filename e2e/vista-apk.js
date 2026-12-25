// El APK de la vista de prueba en un emulador, instalado junto al APK real (docs/disenos/vista-apk.md, casos A1 a A8).
// Toca la pantalla como una persona: lee lo que hay con el lector de accesibilidad de Android y toca donde está.
// Uso: node e2e/vista-apk.js <apk de prueba> <apk como se publica> <apk real> [carpeta de capturas]
//   El de prueba abre la página de este mismo código, servida aquí; el otro abre la publicada.
const { execFileSync } = require('child_process');
const fs = require('fs');
const path = require('path');
const { servir } = require('./vista-servidor');

const [DE_PRUEBA, DE_VERDAD, REAL, CAPTURAS = 'capturas-vista-apk'] = process.argv.slice(2);
const PUERTO = 8787;
const NUESTRA = 'com.saasdag.vista', SUYA = 'com.saasdag.saas_dag_app';
const SUENA = 'Vista de prueba: solo para mirar y no suena.';
const FALLO = 'No se pudo abrir la vista';

const adb = (...a) => execFileSync('adb', a, { encoding: 'utf8', maxBuffer: 1 << 26 });
const sh = (...a) => adb('shell', ...a);
const espera = (ms) => new Promise((l) => setTimeout(l, ms));
const exigir = (bien, que) => { if (!bien) throw new Error(que); };

/** Lo que hay en la pantalla: [{ texto, x, y }]. */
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
    return { texto: de('text') || de('content-desc'), x: (a + c) / 2, y: (b + d) / 2, clase: de('class'), paquete: de('package') };
  });
}
async function ver(texto, seg = 40) {
  const fin = Date.now() + seg * 1000;
  let hay;
  do {
    hay = pantalla();
    const n = hay.find((x) => x.texto.includes(texto));
    if (n) return n;
    await espera(500);
  } while (Date.now() < fin);
  throw new Error(`no se lee "${texto}". Se lee: ${hay.map((x) => x.texto).filter(Boolean).slice(0, 25).join(' | ')}`);
}
const tocar = async (texto) => { const n = await ver(texto); sh('input', 'tap', `${Math.round(n.x)}`, `${Math.round(n.y)}`); };
const atras = () => sh('input', 'keyevent', 'BACK');
const alFrente = () => /topResumedActivity=.*?([\w.]+)\//.exec(sh('dumpsys', 'activity', 'activities'))?.[1];
const abrir = () => { sh('am', 'force-stop', NUESTRA); sh('am', 'start', '-W', '-n', `${NUESTRA}/.Vista`); };
const foto = (n) => fs.writeFileSync(path.join(CAPTURAS, `${n}.png`), execFileSync('adb', ['exec-out', 'screencap', '-p'], { maxBuffer: 1 << 26 }));
const internet = async (si) => { for (const q of ['wifi', 'data']) sh('svc', q, si ? 'enable' : 'disable'); await espera(si ? 6000 : 2500); };

(async () => {
  fs.mkdirSync(CAPTURAS, { recursive: true });
  const servido = await servir(path.resolve(__dirname, '../build/vista'), PUERTO);
  adb('reverse', `tcp:${PUERTO}`, `tcp:${PUERTO}`);
  let mal = 0;
  const caso = async (nombre, hacer) => {
    try {
      await hacer();
      console.log(`bien  ${nombre}`);
    } catch (e) {
      mal++;
      console.log(`::error::${nombre}: ${e.message}`);
      foto(`falla-${nombre.slice(0, 2)}`);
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

  await caso('A2 abre, dice que no suena, y el 3D dibuja', async () => {
    abrir();
    await ver(SUENA, 90);
    foto('1-portada');
    await tocar('Ver con datos de ejemplo');
    await ver('6 sitios');
    await ver('Torre Sol');
    exigir(!pantalla().some((x) => x.texto.includes('no pudo abrir el mapa')), 'el 3D no abrió');
    await espera(2500);
    foto('2-sitios');
    await tocar('Los Pinos');
    await ver('Residencial Los Pinos');
    await espera(2500);
    foto('3-un-sitio');
    await tocar('Mario');
    await ver('Fase 2, Residencial Los Pinos');
    await espera(1500);
    foto('4-un-guarda');
  });

  await caso('A3 el botón atrás cierra lo abierto, de adentro hacia afuera, y al final sale', async () => {
    atras();
    await ver('Residencial Los Pinos');
    await ver('Todos los sitios');
    atras();
    await ver('6 sitios');
    exigir(alFrente() === NUESTRA, 'se salió antes de tiempo');
    atras();
    await ver('Ver con datos de ejemplo');
    for (let i = 0; i < 3 && alFrente() === NUESTRA; i++) { atras(); await espera(1500); }
    exigir(alFrente() !== NUESTRA, 'no salió de la app');
  });

  await caso('A4 sin internet lo dice, y Reintentar sirve', async () => {
    adb('reverse', '--remove', `tcp:${PUERTO}`);
    abrir();
    await ver(FALLO);
    await ver('Si hay una emergencia, use la app de siempre');
    foto('5-sin-internet');
    await tocar('Reintentar');
    await ver(FALLO);
    adb('reverse', `tcp:${PUERTO}`, `tcp:${PUERTO}`);
    await tocar('Reintentar');
    await ver('Ver con datos de ejemplo');
  });

  await caso('A5 el teclado no tapa la entrada', async () => {
    await tocar('Entrar a la base de pruebas');
    const campo = await (async () => { for (let i = 0; i < 40; i++) { const c = pantalla().filter((x) => x.clase.endsWith('EditText')); if (c.length > 1) return c[1]; await espera(500); } throw new Error('no salen los campos'); })();
    sh('input', 'tap', `${Math.round(campo.x)}`, `${Math.round(campo.y)}`);
    await espera(2500);
    foto('6-teclado');
    const ventana = /mInputShown=true/.test(sh('dumpsys', 'input_method'));
    const alto = Number(sh('wm', 'size').match(/x(\d+)/)[1]);
    const ahora = pantalla().filter((x) => x.clase.endsWith('EditText'));
    exigir(ventana && ahora.length > 1 && ahora[1].y < alto * .62, `teclado ${ventana}, campo a ${ahora[1]?.y} de ${alto}`);
    atras();
  });

  await caso('A6 no corre nada con la app cerrada, y su único permiso es internet', async () => {
    const p = sh('dumpsys', 'package', NUESTRA);
    const pide = p.match(/requested permissions:\s*((?:\s+[\w.]+\s*\n)+)/)?.[1].trim().split(/\s+/) ?? [];
    exigir(pide.join() === 'android.permission.INTERNET', `permisos: ${pide}`);
    exigir(!sh('dumpsys', 'activity', 'services', NUESTRA).includes('ServiceRecord{'), 'dejó un servicio corriendo');
    exigir(!sh('dumpsys', 'alarm').includes(NUESTRA), 'dejó una alarma programada');
  });

  await caso('A7 el APK como se publica: sin internet lo dice, y con internet abre la página publicada', async () => {
    adb('uninstall', NUESTRA); // el de prueba lleva otra firma
    adb('install', '-r', DE_VERDAD);
    await internet(false);
    abrir();
    await ver(FALLO);
    await internet(true);
    await tocar('Reintentar');
    await ver(SUENA, 90);
    foto('7-publicada');
  });

  await caso('A8 se quita sin tocar la app real, y la real abre', async () => {
    adb('uninstall', NUESTRA);
    exigir(sh('pm', 'list', 'packages', SUYA).includes(SUYA), 'se fue la app real');
    sh('monkey', '-p', SUYA, '-c', 'android.intent.category.LAUNCHER', '1');
    for (let i = 0; i < 20 && alFrente() !== SUYA; i++) await espera(500);
    exigir([SUYA, 'com.android.permissioncontroller', 'com.google.android.permissioncontroller'].includes(alFrente()), `al frente: ${alFrente()}`);
  });

  servido.cerrar();
  process.exit(mal ? 1 : 0);
})();
