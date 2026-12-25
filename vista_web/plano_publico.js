// Edificios, calles y áreas verdes de un sitio verdadero, leídos del mapa público (OpenFreeMap, datos de OpenStreetMap).
// Al servicio solo le llega qué cuadro se pide. Lo que contesta es ajeno: se leen números, con topes, y lo roto se descarta.

const ORIGEN = 'https://tiles.openfreemap.org/';
const Z = 14, LADO = 2 ** Z;
const TOPE_BYTES = 6e6, TOPE_EDIFICIOS = 1500, TOPE_PUNTOS = 60000, ESPERA = 25000;

const pedir = async (url) => {
  const r = await fetch(url, { signal: AbortSignal.timeout(ESPERA) });
  if (!r.ok) throw new Error(`mapa público: ${r.status}`);
  return r;
};

let plantilla;
/** La dirección de los cuadros cambia con cada semana del mapa: se pregunta una vez. Si falla, la próxima vuelve a preguntar. */
const direccion = () => plantilla ??= (async () => {
  const t = (await (await pedir(`${ORIGEN}planet`)).json()).tiles?.[0];
  if (typeof t !== 'string' || !t.startsWith(ORIGEN)) throw new Error('mapa público: dirección desconocida');
  return t;
})().catch((e) => { plantilla = undefined; throw e; });

// De a cuatro peticiones: con una empresa de muchos sitios no se le caen encima todas juntas al servicio.
const espera = [];
let libres = 4;
const porTurno = async (hacer) => {
  if (libres > 0) libres--; else await new Promise((l) => espera.push(l));
  try { return await hacer(); } finally { const sigue = espera.shift(); if (sigue) sigue(); else libres++; }
};

const cuadros = new Map();
const cuadro = (x, y) => {
  const k = `${x}/${y}`;
  if (!cuadros.has(k)) {
    const p = porTurno(async () => {
      const r = await pedir((await direccion()).replace('{z}', Z).replace('{x}', x).replace('{y}', y));
      const b = await r.arrayBuffer();
      if (b.byteLength > TOPE_BYTES) throw new Error('mapa público: cuadro enorme');
      return leer(new Uint8Array(b));
    });
    p.catch(() => cuadros.delete(k));
    cuadros.set(k, p);
  }
  return cuadros.get(k);
};

const CAPAS = new Set(['building', 'transportation', 'landcover', 'landuse', 'park', 'water']);

/** Lector mínimo de Mapbox Vector Tile 2. Devuelve capa → [{tipo, datos, partes: [[x, y]…]}], con x, y de 0 a 1 en el cuadro. */
export function leer(b) {
  const vista = new DataView(b.buffer, b.byteOffset, b.byteLength), texto = new TextDecoder();
  let quedan = TOPE_PUNTOS * 20;
  const numero = (c) => {
    let v = 0, m = 1;
    for (let i = 0; i < 10; i++) {
      if (c.i >= c.fin) throw new Error('mapa público: cuadro roto');
      const x = b[c.i++];
      v += (x & 127) * m;
      if (x < 128) return v;
      m *= 128;
    }
    throw new Error('mapa público: cuadro roto');
  };
  /** Recorre los campos de un mensaje: (número de campo, valor o tramo). */
  const campos = (ini, fin, cada) => {
    const c = { i: ini, fin };
    while (c.i < fin) {
      const k = numero(c), n = Math.floor(k / 8);
      let v;
      switch (k & 7) {
        case 0: v = numero(c); break;
        case 1: v = c.i; c.i += 8; break;
        case 5: v = c.i; c.i += 4; break;
        case 2: { const largo = numero(c); v = [c.i, c.i + largo]; c.i += largo; break; }
        default: throw new Error('mapa público: cuadro roto');
      }
      if (c.i > fin) throw new Error('mapa público: cuadro roto');
      cada(n, v);
    }
  };
  const cadena = ([i, f]) => texto.decode(b.subarray(i, f));
  const lista = ([i, f]) => { const c = { i, fin: f }, l = []; while (c.i < f) l.push(numero(c)); return l; };
  const valor = ([i, f]) => {
    let r = null;
    campos(i, f, (n, v) => {
      if (n === 1) r = cadena(v); else if (n === 2) r = vista.getFloat32(v, true); else if (n === 3) r = vista.getFloat64(v, true);
      else if (n === 6) r = v % 2 ? -(v + 1) / 2 : v / 2; else if (n === 4 || n === 5) r = v;
    });
    return r;
  };
  const zz = (v) => (v % 2 ? -(v + 1) / 2 : v / 2);
  const salida = {};
  campos(0, b.length, (n, tramo) => {
    if (n !== 3) return;
    let nombre = '', extension = 4096;
    const claves = [], valores = [], formas = [];
    campos(...tramo, (k, v) => {
      if (k === 1) nombre = cadena(v); else if (k === 2) formas.push(v); else if (k === 3) claves.push(v); else if (k === 4) valores.push(v); else if (k === 5) extension = v;
    });
    if (!CAPAS.has(nombre) || !(extension > 0)) return;
    const K = claves.map(cadena), V = valores.map(valor);
    salida[nombre] = formas.map((f) => {
      let tipo = 0, marcas = [], ordenes = [];
      campos(...f, (k, v) => { if (k === 2) marcas = lista(v); else if (k === 3) tipo = v; else if (k === 4) ordenes = lista(v); });
      const datos = {};
      for (let i = 0; i + 1 < marcas.length; i += 2) datos[K[marcas[i]]] = V[marcas[i + 1]];
      const partes = [];
      let x = 0, y = 0;
      for (let i = 0; i < ordenes.length;) {
        const que = ordenes[i] & 7, veces = ordenes[i] >> 3;
        i++;
        if (que === 7) continue;
        if (que !== 1 && que !== 2) throw new Error('mapa público: cuadro roto');
        for (let j = 0; j < veces; j++, i += 2) {
          if (i + 1 >= ordenes.length || --quedan < 0) throw new Error('mapa público: cuadro roto');
          x += zz(ordenes[i]); y += zz(ordenes[i + 1]);
          if (que === 1) partes.push([]);
          partes.at(-1)?.push([x / extension, y / extension]);
        }
      }
      return { tipo, datos, partes };
    });
  });
  return salida;
}

const area = (p) => p.reduce((a, [x, y], i) => { const [u, v] = p[(i + 1) % p.length]; return a + x * v - u * y; }, 0) / 2;

/** Recorta un polígono al cuadrado de -m a m. */
function recortar(p, m) {
  for (const [eje, lado] of [[0, 1], [0, -1], [1, 1], [1, -1]]) {
    const dentro = (q) => q[eje] * lado <= m, r = [];
    p.forEach((a, i) => {
      const z = p[(i + 1) % p.length];
      if (dentro(a)) r.push(a);
      if (dentro(a) !== dentro(z)) {
        const t = (lado * m - a[eje]) / (z[eje] - a[eje]);
        r.push([a[0] + (z[0] - a[0]) * t, a[1] + (z[1] - a[1]) * t]);
      }
    });
    p = r;
    if (p.length < 3) return null;
  }
  return p;
}

/** El tramo de a–z que cae en el cuadrado de -m a m, o nulo. */
function tramo(a, z, m) {
  let t0 = 0, t1 = 1;
  for (const e of [0, 1]) {
    const d = z[e] - a[e];
    if (Math.abs(d) < 1e-9) { if (Math.abs(a[e]) > m) return null; continue; }
    const [u, v] = [(-m - a[e]) / d, (m - a[e]) / d].sort((x, y) => x - y);
    t0 = Math.max(t0, u); t1 = Math.min(t1, v);
  }
  if (t0 >= t1) return null;
  const en = (t) => [a[0] + (z[0] - a[0]) * t, a[1] + (z[1] - a[1]) * t];
  return [en(t0), en(t1)];
}

const ANCHO = { motorway: 14, trunk: 12, primary: 11, secondary: 9, tertiary: 8, minor: 6, service: 4, track: 3 };

/**
 * Lo que rodea a un punto, en unidades de la maqueta.
 * @param u unidades por metro. @param m media base.
 */
export async function plano({ lat, lng, u, m }) {
  const cx = ((lng + 180) / 360) * LADO, cy = ((1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2) * LADO;
  const porCuadro = (40075016.7 * Math.cos((lat * Math.PI) / 180)) / LADO * u; // unidades que mide un cuadro
  const r = m / porCuadro;
  const pedidos = [];
  for (let x = Math.floor(cx - r); x <= Math.floor(cx + r); x++) for (let y = Math.floor(cy - r); y <= Math.floor(cy + r); y++) pedidos.push([x, y]);
  if (pedidos.length > 9) throw new Error('mapa público: sitio demasiado grande');
  const hojas = await Promise.all(pedidos.map(async ([x, y]) => [x, y, await cuadro(x, y)]));

  const sale = { edificios: [], calles: [], verdes: [], aguas: [] };
  let puntos = 0;
  const cabe = (p) => (puntos += p.length) <= TOPE_PUNTOS;
  for (const [x, y, capas] of hojas) {
    const aqui = (p) => p.map(([a, b]) => [(x + a - cx) * porCuadro, (y + b - cy) * porCuadro]);
    const poligonos = (capa, cada) => {
      for (const f of capas[capa] ?? []) if (f.tipo === 3) for (const p of f.partes) {
        if (p.length < 3 || area(p) <= 0) continue; // los huecos vienen al revés: se dibuja el contorno
        const q = recortar(aqui(p), m);
        if (q && Math.abs(area(q)) > .01 && cabe(q)) cada(q, f.datos);
      }
    };
    poligonos('building', (p, d) => {
      const dice = Number(d.render_height), alto = dice > 0 && dice < 400 ? dice : 5, desde = Number(d.render_min_height);
      // A la escala del suelo. En un sitio enorme, lo justo para que se distinga de una calle.
      if (sale.edificios.length < TOPE_EDIFICIOS) sale.edificios.push({ p, y0: desde > 0 && desde < alto ? desde * u : 0, y1: Math.max(alto * u, .12) });
    });
    poligonos('landcover', (p, d) => { if (['wood', 'grass'].includes(d.class)) sale.verdes.push(p); });
    poligonos('park', (p) => sale.verdes.push(p));
    poligonos('water', (p) => sale.aguas.push(p));
    for (const f of capas.transportation ?? []) if (f.tipo === 2 && ANCHO[f.datos.class]) for (const parte of f.partes) {
      const p = aqui(parte), ancho = ANCHO[f.datos.class] * u;
      for (let i = 1; i < p.length; i++) { const t = tramo(p[i - 1], p[i], m); if (t && cabe(t)) sale.calles.push({ a: t[0], z: t[1], ancho }); }
    }
  }
  return sale;
}
