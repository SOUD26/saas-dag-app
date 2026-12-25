// Medición: cuántas consultas a la base tiene cada página esperando respuesta, cada 15 s. No cambia la prueba ni la frena.
// Para qué: saber si la web amontona consultas cuando la base se pone lenta (F11, 2026-12-24). La app deja de esperar a los
// 25 s (lib/util/timed_http.dart): una consulta más vieja que eso ya no la espera nadie y sigue ocupando la base.
// Queda en capturas/consultas-en-vuelo.txt, una línea por página y vuelta.
const fs = require('fs');
const path = require('path');
const ABANDONADA_MS = 25000;
const OUT = process.env.E2E_OUT || path.join(__dirname, 'capturas');
const paginas = [];
let reloj = null;

// Una foto de las que esperan: total, abandonadas, la más vieja y las tres más repetidas.
function foto(pedidas, ahora) {
  const veces = {};
  let abandonadas = 0; let vieja = 0;
  for (const { url, desde } of pedidas) {
    const ms = ahora - desde;
    if (ms > vieja) vieja = ms;
    if (ms > ABANDONADA_MS) abandonadas++;
    const que = new URL(url).pathname.replace('/rest/v1/', '').replace('rpc/', '');
    veces[que] = (veces[que] || 0) + 1;
  }
  const top = Object.entries(veces).sort((a, b) => b[1] - a[1]).slice(0, 3).map(([q, n]) => `${q}×${n}`).join(' ');
  return { total: pedidas.length, abandonadas, vieja: Math.round(vieja / 1000), top };
}

function vigilar(p) {
  const esperan = new Map();
  const g = { role: p.role, esperan, abierta: true, max: { total: 0, abandonadas: 0, vieja: 0 } };
  const cuenta = (r) => new URL(r.url()).pathname.startsWith('/rest/v1/') && r.method() !== 'OPTIONS';
  // Al recargar o cerrar, el navegador suelta las consultas sin avisar que terminaron: hay que vaciar la cuenta a mano, o las
  // viejas se contarían para siempre. Se vacía cuando la página nueva reemplaza a la vieja; un cambio de ruta dentro de la app
  // (sin petición de navegación) no suelta nada.
  let recarga = null;
  p.page.on('request', (r) => {
    if (r.isNavigationRequest() && r.frame() === p.page.mainFrame()) recarga = r;
    else if (cuenta(r)) esperan.set(r, { url: r.url(), desde: Date.now() });
  });
  p.page.on('framenavigated', (f) => { if (recarga && f === p.page.mainFrame()) { esperan.clear(); recarga = null; } });
  p.page.on('requestfinished', (r) => esperan.delete(r));
  p.page.on('requestfailed', (r) => { esperan.delete(r); if (r === recarga) recarga = null; });
  p.page.on('close', () => { esperan.clear(); g.abierta = false; });
  paginas.push(g);
  if (reloj) return;
  reloj = setInterval(anotar, 15000);
  reloj.unref(); // no mantiene viva la prueba
}

// Corre dentro de un reloj: un error aquí tumbaría la prueba entera. Si no se puede escribir, se dice y se sigue midiendo.
let sinAnotar = null;
function anotar() {
  const ahora = Date.now(); const hora = new Date(ahora).toISOString().slice(11, 19);
  let lineas = '';
  for (const g of paginas.filter((x) => x.abierta)) {
    const f = foto([...g.esperan.values()], ahora);
    for (const k of Object.keys(g.max)) g.max[k] = Math.max(g.max[k], f[k]);
    lineas += `${hora} ${g.role} esperan ${f.total} abandonadas ${f.abandonadas} la más vieja ${f.vieja} s ${f.top}\n`;
  }
  try {
    fs.mkdirSync(OUT, { recursive: true });
    fs.appendFileSync(path.join(OUT, 'consultas-en-vuelo.txt'), lineas);
  } catch (e) {
    if (!sinAnotar) console.log(`Medición: no se pudo escribir consultas-en-vuelo.txt (${e.code}). La prueba sigue.`);
    sinAnotar = e.code || 'error';
  }
}

const resumen = () => [
  ...paginas.map((g) => `${g.role}: hasta ${g.max.total} a la vez, ${g.max.abandonadas} abandonadas, la más vieja ${g.max.vieja} s`),
  ...(sinAnotar ? [`El detalle quedó incompleto: no se pudo escribir el archivo (${sinAnotar})`] : []),
];
module.exports = { vigilar, anotar, resumen, foto };
