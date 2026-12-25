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
  const cuenta = (r) => new URL(r.url()).pathname.startsWith('/rest/v1/') && r.method() !== 'OPTIONS';
  p.page.on('request', (r) => { if (cuenta(r)) esperan.set(r, { url: r.url(), desde: Date.now() }); });
  for (const fin of ['requestfinished', 'requestfailed']) p.page.on(fin, (r) => esperan.delete(r));
  paginas.push({ role: p.role, esperan, max: { total: 0, abandonadas: 0, vieja: 0 } });
  if (reloj) return;
  fs.mkdirSync(OUT, { recursive: true });
  reloj = setInterval(anotar, 15000);
  reloj.unref(); // no mantiene viva la prueba
}

function anotar() {
  const ahora = Date.now(); const hora = new Date(ahora).toISOString().slice(11, 19);
  for (const g of paginas) {
    const f = foto([...g.esperan.values()], ahora);
    for (const k of Object.keys(g.max)) g.max[k] = Math.max(g.max[k], f[k]);
    fs.appendFileSync(path.join(OUT, 'consultas-en-vuelo.txt'), `${hora} ${g.role} esperan ${f.total} abandonadas ${f.abandonadas} la más vieja ${f.vieja} s ${f.top}\n`);
  }
}

const resumen = () => paginas.map((g) => `${g.role}: hasta ${g.max.total} a la vez, ${g.max.abandonadas} abandonadas, la más vieja ${g.max.vieja} s`);
module.exports = { vigilar, resumen, foto };
