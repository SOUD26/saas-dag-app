// modo: simular
// SOLO PARA UNA PRUEBA, no se publica: el cartero vacío (CarteroVacio.kt) en el emulador, antes de dárselo a Isaac para el Xiaomi.
// Cerrada, sin señal, reiniciada y forzada a cerrar: se lee lo que él mismo anotó.
module.exports = async (aud) => {
  const { dormir, paso, resultados } = require('../pendientes')(aud);
  const t = require('../telefono')(aud);
  const lineas = () => t.sh('logcat -d -v epoch -s cartero-vacio:*').split('\n').map((l) => /^\s*(\d+\.\d+).*?cartero-vacio:\s*(.*)$/.exec(l)).filter(Boolean).map((m) => ({ a: m[1] * 1000, t: m[2] }));
  const ahora = () => Number(t.sh('date +%s')) * 1000;
  const vivo = () => { try { return t.sh(`pidof ${t.APP}`).trim(); } catch { return ''; } };
  const puesta = () => t.sh('dumpsys jobscheduler').includes(`${t.APP}/.CarteroVacioJob`);
  const espera = async (desde, min) => {
    for (const fin = Date.now() + min * 60e3; Date.now() < fin; await dormir(5000)) {
      const l = lineas().find((x) => x.a >= desde && x.t.startsWith('DESPERTÓ') && !x.t.includes('ya estaba encendida'));
      if (l) { if (!/contestó \(\d+ en el cuaderno, servidor \d+\)/.test(l.t)) throw new Error(l.t); return `${((l.a - desde) / 1000).toFixed(0)} s después: ${l.t}`; }
    }
    throw new Error(`no despertó en ${min} min · ${lineas().slice(-6).map((x) => x.t).join(' | ')} · tarea puesta: ${puesta()}`);
  };
  const cerrar = async () => {
    t.sh('input keyevent KEYCODE_HOME'); await dormir(3000); t.sh(`am kill ${t.APP}`); await dormir(3000);
    if (vivo()) throw new Error('la app sigue encendida: la prueba no vale');
  };
  await t.instalar('build/app/outputs/flutter-apk/app-release.apk');
  await paso('V1 Se abre, se cierra y a los 60 s despierta sola', [], async () => {
    t.abrir(); await dormir(8000); await cerrar();
    return espera(ahora(), 8);
  });
  // V2 (sin señal más de 15 min) salió bien en la corrida 53168058634; aquí se repite solo lo que salió en rojo.
  await paso('V3 Se reinicia el teléfono y nadie abre la app: despierta', [], async () => {
    t.adb('reboot'); await dormir(20e3); await t.volvio();
    for (let i = 0; i < 60 && t.sh('getprop sys.boot_completed').trim() !== '1'; i++) await dormir(3000);
    const r = ahora(); t.sh('input keyevent 82');
    // Por comprobar: Android puede correr una alarma sin hora exacta hasta un 75 % más tarde (15 min serían 26). Se anota su estado.
    const estado = (k) => {
      const d = t.sh('dumpsys jobscheduler'); const i = d.indexOf(`${t.APP}/.CarteroVacioJob`);
      console.log(`--- ${k}, tarea:\n${d.slice(Math.max(0, i - 200), i + 2500)}`);
      console.log(`--- ${k}, alarma:\n${t.sh('dumpsys alarm').split('\n').map((x, n, l) => (/job\.delay/.test(x) ? l.slice(n, n + 5).join('\n') : '')).filter(Boolean).slice(0, 4).join('\n')}`);
      console.log(`--- ${k}, red:\n${t.sh('dumpsys connectivity').split('\n').filter((x) => /Active default|NetworkAgentInfo/.test(x)).slice(0, 6).join('\n').slice(0, 2500)}`);
    };
    await dormir(60e3); estado('al minuto');
    try { return await espera(r, 32); } finally { estado('al final'); }
  });
  await paso('V4 Forzada a cerrar desde Ajustes: queda sin tarea hasta que la abran', [], async () => {
    t.sh(`am force-stop ${t.APP}`); await dormir(5000);
    if (puesta()) throw new Error('la tarea sigue puesta');
    t.abrir(); await dormir(8000);
    if (!puesta()) throw new Error('al abrir la app no volvió la tarea');
    return 'sin tarea al forzar el cierre; volvió al abrir';
  });
  await paso('V5 La lista se abre con su ícono', [], async () => {
    t.sh(`am start -n ${t.APP}/.CarteroVacioActivity`); await dormir(4000); t.foto('cartero-vacio-lista');
    const s = t.texto();
    if (!/DESPERTÓ/.test(s) || !/Compartir esta lista/i.test(s)) throw new Error(s.slice(0, 300));
    return s.slice(0, 1500);
  });
  if (resultados.some((r) => !r.bien)) process.exitCode = 1;
};
