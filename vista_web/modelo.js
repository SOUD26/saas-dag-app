// Un sitio con su propio modelo (docs/disenos/vista-sitios-modelados.md). Recibe lo que ya aceptó `ModeloSitio.leer`
// (`lib/vista/vista_modelo.dart`) y no lo vuelve a juzgar: aquí solo se pasa a unidades, se dibuja y se mide qué ven las cámaras.
//
// Una unidad son 3 m. Las medidas van desde el centro del modelo: x al este, z al sur.
import * as X from './three/three.module.min.js';

const METROS = 3;
export const SUELO = .82; // alto del terreno: encima va todo
const ABRE = .61; // una cámara ve 35 grados a cada lado

const u = (metros) => metros / METROS;
const largo = (a, b) => Math.hypot(b[0] - a[0], b[1] - a[1]);
const rumbo = (a, b) => -Math.atan2(b[1] - a[1], b[0] - a[0]);
/** Qué tan lejos queda un punto de un tramo. */
function lejos(x, z, [ax, az], [bx, bz]) {
  const dx = bx - ax, dz = bz - az, q = dx * dx + dz * dz, f = q ? Math.max(0, Math.min(1, ((x - ax) * dx + (z - az) * dz) / q)) : 0;
  return Math.hypot(x - ax - dx * f, z - az - dz * f);
}
const cercaDe = (camino, x, z, d) => camino.some((p, i) => i > 0 && lejos(x, z, camino[i - 1], p) < d);

/** El modelo en unidades de la escena. */
export function preparar(m) {
  const [cx, cz] = m.centro, en = ([x, z]) => [u(x - cx), u(z - cz)], camino = (l) => l.map(en);
  const casas = m.casas.map(([x, z, w, d, giro]) => [...en([x, z]), u(w), u(d), giro]);
  const naves = m.naves.map((n) => {
    const [x, z] = en([n.x, n.z]);
    return { x, z, ancho: u(n.ancho), largo: u(n.largo), hombro: u(n.hombro), punta: u(n.punta), zocalo: u(n.zocalo), giro: n.giro, claros: n.claros.map(([lado, a]) => [lado, u(a)]) };
  });
  const suelo = m.suelo.map((s) => ({ borde: camino(s.borde), material: s.material, alto: u(s.alto) }));
  const v = m.vista, orillas = suelo.flatMap((s) => s.borde), sen = Math.sin(m.origen.giro), cos = Math.cos(m.origen.giro);
  return {
    credito: m.credito,
    vista: {
      ...v,
      persona: u(v.persona),
      limites: [u(v.limites[0] - cx), u(v.limites[1] - cx), u(v.limites[2] - cz), u(v.limites[3] - cz)],
      placa: v.placa?.map(u) ?? null,
      mira: v.mira?.map(([x, z, porAncho, minimo]) => [...en([x, z]), u(porAncho), u(minimo)]) ?? null,
      cabe: v.cabe?.map(u) ?? null,
    },
    altura: Math.max(casas.length ? 2.7 : 0, ...naves.map((n) => n.punta), ...m.piezas.map((p) => u(p[4] + p[6]))),
    sur: Math.max(...orillas.map((p) => p[1])),
    suelo,
    calles: m.calles.map(([w, l]) => [u(w), camino(l)]),
    afuera: m.afuera.map(([w, l]) => [u(w), camino(l)]),
    redondos: m.redondos.map(([x, z, a, b, material]) => [...en([x, z]), u(a), u(b), material]),
    arboles: camino(m.arboles),
    casas,
    naves,
    muros: m.muros.map((q) => ({ camino: camino(q.camino), alto: u(q.alto), grueso: u(q.grueso), material: q.material })),
    huecos: m.huecos.map(([x, z, r]) => [...en([x, z]), u(r)]),
    puente: m.puente && { camino: camino(m.puente.camino), ancho: u(m.puente.ancho) },
    portones: m.portones.map(([x, z, w, giro]) => [...en([x, z]), u(w), giro]),
    piezas: m.piezas.map(([x, z, w, d, alto, material, y, giro]) => [...en([x, z]), u(w), u(d), u(alto), material, u(y), giro]),
    marcas: m.marcas.map((q) => { const [x, z] = en([q.x, q.z]); return { ...q, x, z, alcance: q.alcance && u(q.alcance) }; }),
    puestos: Object.fromEntries(Object.entries(m.puestos).map(([nombre, p]) => [nombre, en(p)])),
    caminos: Object.fromEntries(Object.entries(m.recorridos).map(([puesto, r]) => [puesto, camino(r.camino)])),
    rutas: Object.values(m.recorridos).map((r) => camino(r.ruta)),
    zonas: m.zonas.map(([nombre, x, z, w, d]) => [nombre, ...en([x, z]), u(w), u(d)]),
    en,
    /** De metros al este y al sur del pin del sitio, a la escena. */
    desdePin: ([este, sur]) => en([m.origen.x + este * cos + sur * sen, m.origen.z + sur * cos - este * sen]),
    /** Lo que tapa la vista de una cámara: casas y naves, no los muros ni los árboles. */
    tapan: [...casas, ...naves.map((n) => [n.x, n.z, n.ancho, n.largo, n.giro])],
  };
}

// ---------- qué ven las cámaras ----------
/** Hasta dónde llega la vista desde un punto, en una dirección. */
function alcanza(tapan, x, z, a, tope) {
  let mejor = tope;
  for (const [bx, bz, w, d, giro] of tapan) {
    const c = Math.cos(giro), s = Math.sin(giro), dx = x - bx, dz = z - bz, ux = Math.sin(a), uz = Math.cos(a);
    const p = [dx * c - dz * s, dx * s + dz * c], v = [ux * c - uz * s, ux * s + uz * c], h = [w / 2, d / 2];
    if (Math.abs(p[0]) <= h[0] && Math.abs(p[1]) <= h[1]) continue;
    let t0 = 0, t1 = mejor;
    for (const i of [0, 1]) {
      if (Math.abs(v[i]) < 1e-9) { if (Math.abs(p[i]) > h[i]) t1 = -1; continue; }
      const k = [(-h[i] - p[i]) / v[i], (h[i] - p[i]) / v[i]].sort((q, r) => q - r);
      t0 = Math.max(t0, k[0]); t1 = Math.min(t1, k[1]);
    }
    if (t0 <= t1) mejor = Math.min(mejor, t0);
  }
  return mejor;
}
const aMano = (m, c) => m.tapan.filter(([x, z, w, d]) => Math.hypot(x - c.x, z - c.z) < c.alcance + Math.hypot(w, d) / 2);

/** La orilla de lo que ve una cámara, vista desde ella. */
export function abanico(m, c) {
  const cerca = aMano(m, c), puntos = [[0, 0]];
  for (let i = 0; i <= 60; i++) {
    const t = (i / 30 - 1) * ABRE, r = alcanza(cerca, c.x, c.z, c.mira + t, c.alcance);
    puntos.push([Math.sin(t) * r, Math.cos(t) * r]);
  }
  return puntos;
}

/**
 * Cuánto de las calles tiene cámara, solo ronda, o nada: `partes` en porcentaje, y `ciegos`, los pedacitos [x, z, giro, largo,
 * ancho] sin nada. Nulo si el sitio no tiene calles o cámaras marcadas: no habría de qué hablar.
 */
export function vigilancia(m) {
  const camaras = m.marcas.filter((c) => c.tipo === 'camara').map((c) => [c, aMano(m, c)]);
  if (!camaras.length || !m.calles.length) return null;
  const ve = ([c, cerca], x, z) => {
    const dx = x - c.x, dz = z - c.z, d = Math.hypot(dx, dz), a = Math.atan2(dx, dz), t = Math.atan2(Math.sin(a - c.mira), Math.cos(a - c.mira));
    return d < c.alcance && Math.abs(t) < ABRE + .01 && alcanza(cerca, c.x, c.z, a, d) > d - .05;
  };
  const suma = [0, 0, 0], ciegos = [];
  for (const [ancho, calle] of m.calles) calle.forEach((b, i) => {
    if (!i) return;
    const a = calle[i - 1], l = largo(a, b), n = Math.max(1, Math.round(l / 2));
    for (let k = 0; k < n; k++) {
      const f = (k + .5) / n, x = a[0] + (b[0] - a[0]) * f, z = a[1] + (b[1] - a[1]) * f;
      const cual = camaras.some((c) => ve(c, x, z)) ? 0 : m.rutas.some((r) => cercaDe(r, x, z, 1.6)) ? 1 : 2;
      suma[cual] += (l / n) * ancho;
      if (cual === 2) ciegos.push([x, z, rumbo(a, b), l / n, ancho]);
    }
  });
  const todo = suma[0] + suma[1] + suma[2] || 1, camara = Math.round((suma[0] / todo) * 100), ronda = Math.round((suma[1] / todo) * 100);
  return { partes: [camara, ronda, 100 - camara - ronda], ciegos };
}

/** Puntos a lo largo de un camino, cada tanto. */
export function pasos(camino, cada) {
  const l = [];
  let falta = cada;
  for (let i = 1; i < camino.length; i++) {
    const a = camino[i - 1], b = camino[i], d = largo(a, b);
    for (; falta < d; falta += cada) l.push([a[0] + ((b[0] - a[0]) * falta) / d, a[1] + ((b[1] - a[1]) * falta) / d]);
    falta -= d;
  }
  return l;
}

/**
 * Dónde cae cada punto sobre un camino, contado desde su comienzo. Van en orden: el que sigue nunca queda antes. Si el camino pasa dos
 * veces por el mismo lugar, toma la primera.
 */
function sobre(camino, puntos) {
  let piso = 0;
  return puntos.map((p) => {
    let l = 0, mejor = null;
    for (let i = 1; i < camino.length; i++) {
      const a = camino[i - 1], b = camino[i], d = largo(a, b);
      if (d && l + d >= piso) {
        const libre = Math.max(0, piso - l) / d;
        const t = Math.min(1, Math.max(libre, ((p[0] - a[0]) * (b[0] - a[0]) + (p[1] - a[1]) * (b[1] - a[1])) / (d * d)));
        const lejos = largo(p, [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]);
        if (!mejor || lejos < mejor.lejos - .05) mejor = { lejos, en: l + d * t };
      }
      l += d;
    }
    return (piso = mejor?.en ?? piso);
  });
}

/** El pedazo de camino entre un punto y el que le sigue, con los dos incluidos. */
export function entre(camino, puntos, i) {
  const [desde, hasta] = sobre(camino, puntos.slice(0, i + 2)).slice(i), van = [puntos[i]];
  let l = 0;
  for (let k = 1; k < camino.length; k++) {
    l += largo(camino[k - 1], camino[k]);
    if (l > desde && l < hasta) van.push(camino[k]);
  }
  return [...van, puntos[i + 1]];
}

// ---------- el dibujo ----------
/**
 * El sitio entero, a su tamaño. Lo que solo se ve de lado o solo en el plano lleva `userData.solo`; lo de afuera del sitio,
 * `userData.soloAbierto`. `M`: los materiales de la escena, por nombre.
 */
export function construir(m, M) {
  const g = new X.Group(), G = SUELO, suya = (f) => Object.assign(f, { propia: true });
  const malla = (forma, material, { en = g, solo, sombra = false } = {}) => {
    const q = new X.Mesh(suya(forma), material);
    q.castShadow = sombra;
    q.receiveShadow = true;
    if (solo) q.userData.solo = solo;
    en.add(q);
    return q;
  };
  /** Muchas veces la misma forma: [x, y, z, ancho, alto, fondo, giro]. */
  const repetir = (forma, material, lugares, { en = g, solo, sombra = false } = {}) => {
    if (!lugares.length) return null;
    const q = new X.InstancedMesh(suya(forma), material, lugares.length), T = new X.Matrix4(), Q = new X.Quaternion(), EJE = new X.Vector3(0, 1, 0);
    lugares.forEach(([x, y, z, w, h, d, giro = 0], i) => q.setMatrixAt(i, T.compose(new X.Vector3(x, y, z), Q.setFromAxisAngle(EJE, giro), new X.Vector3(w, h, d))));
    q.castShadow = sombra;
    q.receiveShadow = true;
    q.frustumCulled = false;
    if (solo) q.userData.solo = solo;
    en.add(q);
    return q;
  };
  const cubo = () => new X.BoxGeometry(1, 1, 1);
  /** Cajas sueltas de varios materiales, juntas por material. */
  const cajas = () => {
    const por = {};
    return {
      poner: (material, ...caja) => (por[material] ??= []).push(caja),
      dibujar: (mas) => { for (const q in por) repetir(cubo(), M[q], por[q], mas); },
    };
  };
  const tramos = (l, y, w, h) => l.slice(1).map((b, i) => [(l[i][0] + b[0]) / 2, y, (l[i][1] + b[1]) / 2, largo(l[i], b), h, w, rumbo(l[i], b)]);

  m.suelo.forEach((s, i) => {
    const f = new X.Shape(s.borde.map(([x, z]) => new X.Vector2(x, -z)));
    // Los que se enciman no quedan al mismo alto: se verían a rayas.
    const q = malla(new X.ExtrudeGeometry(f, { depth: s.alto || (i > 2 ? .79 : .8), bevelEnabled: false }).rotateX(-Math.PI / 2), M[s.material]);
    if (s.alto) q.position.y = .8;
  });
  const calle = (l, y, h, material) => {
    const q = [repetir(cubo(), material, l.flatMap(([w, c]) => tramos(c, y, w, h)))];
    q.push(repetir(new X.CylinderGeometry(.5, .5, 1, 14), material, l.flatMap(([w, c]) => c.map(([x, z]) => [x, y, z, w, h, w]))));
    return q.filter(Boolean);
  };
  calle(m.calles, G + .04, .12, M.via);
  for (const q of calle(m.afuera, .05, .1, M.via)) q.userData.soloAbierto = true;

  const casa = (alto, y, mas) => m.casas.map(([x, z, w, d, giro]) => [x, y, z, w + mas, alto, d + mas, giro]);
  repetir(cubo(), M.casa, casa(1.8, G + .9, 0), { sombra: true });
  repetir(new X.ConeGeometry(Math.SQRT1_2, 1, 4, 1).rotateY(Math.PI / 4), M.techo, m.casas.map(([x, z, w, d, giro]) => [x, G + 2.25, z, w * 1.08, .9, d * 1.08, giro]), { solo: 'lado', sombra: true });
  repetir(cubo(), M.techo, casa(.01, G + 1.81, .25), { solo: 'plano' });
  repetir(cubo(), M.casa, casa(.01, G + 1.83, -.25), { solo: 'plano' });

  const lado = cajas(), planas = cajas();
  for (const { camino, alto, grueso, material } of m.muros) {
    camino.forEach((b, i) => {
      if (!i) return;
      const a = camino[i - 1], l = largo(a, b), n = Math.ceil(l / 2.5);
      for (let k = 0; k < n; k++) {
        const f = (k + .5) / n, x = a[0] + (b[0] - a[0]) * f, z = a[1] + (b[1] - a[1]) * f;
        // Se abre donde hay una entrada o pasa una calle.
        if (m.huecos.some(([hx, hz, r]) => Math.hypot(hx - x, hz - z) < r) || m.calles.some(([w, c]) => cercaDe(c, x, z, w * .8))) continue;
        lado.poner(material, x, G + alto / 2, z, l / n + .05, alto, grueso, rumbo(a, b));
      }
    });
    for (const t of tramos(camino, G, grueso * 10 / 3, .06)) planas.poner(material, ...t);
  }
  for (const [x, z, w, d, alto, material, y, giro] of m.piezas) {
    lado.poner(material, x, G + y + alto / 2, z, w, alto, d, giro);
    if (y > .7 && w * d > 1) planas.poner(material, x, G + 1.9, z, w, .01, d, giro); // un techo suelto
  }
  for (const [x, z, w, giro] of m.portones) {
    const c = Math.cos(giro), s = Math.sin(giro), hoja = (a, y, l, h) => lado.poner('porton', x + a * c, G + y + h / 2, z - a * s, l, h, u(.16), giro);
    hoja(0, u(.15), w, u(1.5));
    for (const y of [1.65, 2.45]) hoja(0, u(y), w, u(.14));
    for (let i = 0; i <= 4; i++) hoja((i / 4 - .5) * w, u(1.6), u(.12), u(.95));
    planas.poner('porton', x, G + .1, z, w, .06, .4, giro);
  }
  if (m.puente) {
    const { camino, ancho } = m.puente, eje = (ancho / 2) * .944;
    for (const [x, , z, l, , , giro] of tramos(camino, 0, 1, 1)) {
      lado.poner('pared', x, G - .14, z, l + .5, .3, ancho, giro);
      for (const k of [-1, 1]) lado.poner('techo', x + Math.sin(giro) * k * eje, G + .36, z + Math.cos(giro) * k * eje, l + .3, .62, .2, giro);
      planas.poner('techo', x, G + .01, z, l, .06, ancho * 1.11, giro);
    }
  }
  lado.dibujar({ solo: 'lado', sombra: true });
  planas.dibujar({ solo: 'plano' });

  for (const [x, z, a, b, material] of m.redondos) {
    const q = malla(new X.CylinderGeometry(1, 1, .08, 28), M[material]);
    q.scale.set(a, 1, b);
    q.position.set(x, G + .05, z);
  }
  repetir(new X.IcosahedronGeometry(1, 2), M.arbol, m.arboles.map(([x, z], i) => [x, G + 1.6, z, 1, 1.3 + (i % 3) * .15, 1]), { solo: 'lado', sombra: true });
  repetir(new X.CylinderGeometry(1, 1, .01, 24), M.arbol, m.arboles.map(([x, z]) => [x, G + 2, z, 1, 1, 1]), { solo: 'plano' });
  for (const n of m.naves) nave(n);
  return g;

  /** Una nave: zócalo, lámina, techo de dos aguas con su orilla y sus láminas claras. A lo largo de z. */
  function nave({ x, z, ancho: W, largo: D, hombro, punta, zocalo, giro, claros }) {
    const n = new X.Group(), arriba = new X.Group();
    for (const [q, solo] of [[n, 'lado'], [arriba, 'plano']]) {
      q.position.set(x, G, z);
      q.rotation.y = giro;
      q.userData.solo = solo;
      g.add(q);
    }
    const caja = (w, h, d, material, px, y, pz, inclina = 0, sombra = true) => {
      const q = malla(new X.BoxGeometry(w, h, d), M[material], { en: n, sombra });
      q.position.set(px, y, pz);
      q.rotation.z = inclina;
    };
    const perfil = new X.Shape([[-W / 2, 0], [W / 2, 0], [W / 2, hombro], [0, punta], [-W / 2, hombro]].map((p) => new X.Vector2(...p)));
    malla(new X.ExtrudeGeometry(perfil, { depth: D, bevelEnabled: false }).translate(0, 0, -D / 2), M.lamina, { en: n, sombra: true });
    if (zocalo) caja(W + .05, zocalo, D + .05, 'block', 0, zocalo / 2, 0);
    const sube = punta - hombro, falda = Math.hypot(W / 2, sube), a = Math.atan2(sube, W / 2), medio = (hombro + punta) / 2;
    for (const k of [-1, 1]) {
      caja(falda + .05, .05, D + .16, 'orilla', (k * W) / 4, medio + .03, 0, -k * a);
      caja(falda, .05, D + .04, 'azul', (k * W) / 4, medio + .07, 0, -k * a);
      for (const [, c] of claros.filter((q) => q[0] === k)) caja(falda * .96, .05, .36, 'claro', (k * W) / 4, medio + .08, c, -k * a, false);
    }
    caja(.14, .04, D + .06, 'azul2', 0, punta + .1, 0);
    repetir(cubo(), M.lamina, [[0, .5, 0, W + .2, .01, D + .2]], { en: arriba });
    repetir(cubo(), M.azul, [[0, .52, 0, W - .2, .01, D - .2]], { en: arriba });
    repetir(cubo(), M.azul2, [[0, .54, 0, .18, .01, D - .2]], { en: arriba });
  }
}
