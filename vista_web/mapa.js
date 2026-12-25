// La escena 3D de la vista de prueba (docs/disenos/vista-en-maquetas.md). Recibe datos ya resueltos por
// `lib/vista/vista_mapa.dart` y devuelve toques: no consulta al servidor ni decide colores, palabras o quién está. Todo texto
// entra con textContent, nunca como HTML.
import * as X from './three/three.module.min.js';
import { MAQUETAS } from './maquetas.js';
import { plano } from './plano_publico.js';

const PASO = 26, PASO_Z = 32; // de una maqueta a la siguiente; más hondo, para que quepa el letrero
const MEDIA = 10; // media base
const SUELO = .82;
const TODOS = { az: .2, pol: .94 }, UNO = { az: .55, pol: .94 }, DESDE_ARRIBA = { az: 0, pol: 0 };
const CERCA = 60; // píxeles por unidad: más cerca no hay nada que ver
const FILA = 13.1; // delante de la base: ahí se forman los guardas de los que no se sabe el punto
const GUARDA_M = 1.75, GUARDA_PX = 24, GUARDA_TOPE = 2.3; // alto de un guarda: en metros, lo menos que se ve y lo más que crece
const DEDOS_GIRO = .14; // radianes: menos que esto es un temblor, no un giro

const TINTES = {
  piso: '#d3d9de', lote: '#f1f3f5', via: '#c2c9d0', muro: '#dfe4e8', pared: '#fbfcfd', techo: '#8e99a5', casa: '#ffffff', casa2: '#b7c0c9',
  hueco: '#5b6672', cancha: '#d5dce2', linea: '#ffffff', arbol: '#a9bab1', verde: '#cfdcd3', agua: '#8fc1dc', piel: '#20262c',
};
const MARCAS = {
  entrada: ['Entrada', '#1a9a55'], salida: ['Salida', '#d6202b'], ambas: ['Entrada y salida', '#2f6fed'], camara: ['Cámara', '#46525f'],
};
const CREDITO = '© OpenStreetMap, OpenFreeMap';
const NOTA_PUBLICO = 'Edificios del mapa público, con alturas aproximadas. Algunos sitios de prueba están corridos de lugar: pueden no ser los suyos.';
const NOTA_VACIO = 'El mapa público no tiene edificios dibujados en este lugar.';
const NOTA_CAIDO = 'No se pudieron cargar los edificios de este sitio.';

const el = (tipo, clase, texto) => {
  const e = document.createElement(tipo);
  if (clase) e.className = clase;
  if (texto != null) e.textContent = texto;
  return e;
};
const boton = (clase, texto, hacer) => {
  const b = el('button', clase, texto);
  b.type = 'button';
  b.onclick = hacer;
  return b;
};
const TRAZOS = {
  mas: 'M12 5v14M5 12h14', menos: 'M5 12h14', completo: 'M9 4H4v5M15 4h5v5M9 20H4v-5M15 20h5v-5', salir: 'M4 9h5V4M20 9h-5V4M4 15h5v5M20 15h-5v5',
  camara: 'M3 7h12v10H3zM15 11l6-4v10l-6-4z', centrar: 'M12 3v4M12 17v4M3 12h4M17 12h4M12 9a3 3 0 1 0 .01 0z',
};
const icono = (cual) => {
  const NS = 'http://www.w3.org/2000/svg', s = document.createElementNS(NS, 'svg'), p = document.createElementNS(NS, 'path');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('aria-hidden', 'true');
  p.setAttribute('d', TRAZOS[cual]);
  s.append(p);
  return s;
};

/** Unidades de la maqueta por metro: el radio del sitio ocupa casi toda la base. */
const porMetro = (s) => (MEDIA - 1.2) / Math.min(Math.max(s.radio || 45, 40), 1500);
/** Dónde cae una coordenada en la maqueta de su sitio, o nulo si cae fuera de la base. */
function enBase(s, p) {
  if (s.lat == null || p.lat == null) return null;
  const u = porMetro(s), x = (p.lng - s.lng) * 111320 * Math.cos((s.lat * Math.PI) / 180) * u, z = (s.lat - p.lat) * 110540 * u;
  return Math.abs(x) <= MEDIA && Math.abs(z) <= MEDIA ? [x, z] : null;
}

/** Lo que alcanza a ver una cámara: abanico de 70 grados que las cajas altas tapan. */
function abanico(maqueta, c) {
  const tapan = maqueta.cajas.filter(([, , , , alto, , y = 0]) => alto + y > 1.4 && y < 1.4);
  const puntos = [[0, 0]];
  for (let i = 0; i <= 28; i++) {
    const a = c.mira + (i / 28 - .5) * 1.22, dx = Math.sin(a), dz = Math.cos(a);
    let r = 0;
    for (; r < (c.alcance ?? 8); r += .2) {
      const x = c.x + dx * r, z = c.z + dz * r;
      if (Math.abs(x) > MEDIA || Math.abs(z) > MEDIA) break;
      if (r > .8 && tapan.some(([bx, bz, w, d]) => Math.abs(x - bx) < w / 2 && Math.abs(z - bz) < d / 2)) break;
    }
    puntos.push([dx * r, dz * r]);
  }
  return puntos;
}

const FLECHA = [[0, 1.8], [1.05, .45], [.42, .45], [.42, -1.6], [-.42, -1.6], [-.42, .45], [-1.05, .45]];
const DOBLE = [[0, 1.9], [1.05, .7], [.42, .7], [.42, -.7], [1.05, -.7], [0, -1.9], [-1.05, -.7], [-.42, -.7], [-.42, .7], [-1.05, .7]];
const plana = (puntos) => new X.ShapeGeometry(new X.Shape(puntos.map((p) => new X.Vector2(...p)))).rotateX(Math.PI / 2);

/** Junta polígonos levantados en una sola malla. */
function levantar(formas) {
  const pos = [], indices = [];
  for (const { p, y0, y1 } of formas) {
    const n = p.length, techo = pos.length / 3;
    for (const [x, z] of p) pos.push(x, y1, z);
    for (const [a, b, c] of X.ShapeUtils.triangulateShape(p.map(([x, z]) => new X.Vector2(x, z)), [])) indices.push(techo + a, techo + c, techo + b, techo + a, techo + b, techo + c);
    if (y1 - y0 > .03) for (let i = 0; i < n; i++) {
      const a = p[i], z = p[(i + 1) % n], v = pos.length / 3;
      pos.push(a[0], y0, a[1], z[0], y0, z[1], z[0], y1, z[1], a[0], y1, a[1]);
      indices.push(v, v + 1, v + 2, v, v + 2, v + 3);
    }
  }
  const g = new X.BufferGeometry();
  g.setAttribute('position', new X.Float32BufferAttribute(pos, 3));
  g.setIndex(indices);
  const suelta = g.toNonIndexed();
  suelta.computeVertexNormals();
  g.dispose();
  return suelta;
}

export function crear(caja, alTocar, alGuarda, alCompleto, alFallar) {
  const raiz = el('div', 'vm');
  const letreros = el('div', 'vm-letreros'), nota = el('div', 'vm-nota'), credito = el('div', 'vm-credito', CREDITO);
  nota.setAttribute('role', 'status');
  nota.hidden = credito.hidden = true;
  let datos, encuadre, foco, quitado = false, R, malla, camara, sol, abierta = null;
  const base = new Map(); // id del sitio → { grupo, x, z, publico }
  let dibujos = 0, turno = 0, tanda = 0;

  const caer = (e) => {
    if (quitado) return;
    if (e) console.warn('La escena no abrió:', e);
    quitar();
    alFallar();
  };

  // ---------- piezas compartidas ----------
  const M = {}, G = {};
  function piezas() {
    for (const k in TINTES) M[k] = new X.MeshStandardMaterial({ color: TINTES[k], roughness: .92 });
    M.publico = new X.MeshStandardMaterial({ color: TINTES.casa, roughness: .92, side: X.DoubleSide });
    M.viaPublica = new X.MeshStandardMaterial({ color: TINTES.via, roughness: .92, side: X.DoubleSide });
    M.verdePublico = new X.MeshStandardMaterial({ color: TINTES.verde, roughness: .92, side: X.DoubleSide });
    M.aguaPublica = new X.MeshStandardMaterial({ color: TINTES.agua, roughness: .92, side: X.DoubleSide });
    G.cubo = new X.BoxGeometry(1, 1, 1);
    G.techo = new X.ConeGeometry(1, 1, 4, 1).rotateY(Math.PI / 4);
    G.arbol = new X.IcosahedronGeometry(1, 2);
    G.cuerpo = new X.CapsuleGeometry(.46, .95, 6, 16);
    G.cabeza = new X.SphereGeometry(.4, 20, 14);
    G.disco = new X.CylinderGeometry(1.15, 1.15, .14, 40);
    G.punto = new X.CircleGeometry(.17, 14).rotateX(-Math.PI / 2);
    G.poste = new X.CylinderGeometry(.035, .05, 2.2, 10);
    G.flecha = plana(FLECHA);
    G.doble = plana(DOBLE);
    const q = 10.6, c = 1.4, s = new X.Shape();
    s.moveTo(-q + c, -q); s.lineTo(q - c, -q); s.quadraticCurveTo(q, -q, q, -q + c); s.lineTo(q, q - c); s.quadraticCurveTo(q, q, q - c, q);
    s.lineTo(-q + c, q); s.quadraticCurveTo(-q, q, -q, q - c); s.lineTo(-q, -q + c); s.quadraticCurveTo(-q, -q, -q + c, -q);
    G.losa = new X.ExtrudeGeometry(s, { depth: .7, bevelEnabled: true, bevelSize: .12, bevelThickness: .12, bevelSegments: 2 }).rotateX(-Math.PI / 2);
  }
  const propio = (color, mas) => Object.assign(new X.MeshStandardMaterial({ color, roughness: .6, ...mas }), { propio: true });
  const liso = (color, mas) => Object.assign(new X.MeshBasicMaterial({ color, side: X.DoubleSide, ...mas }), { propio: true });
  const suya = (g) => Object.assign(g, { propia: true });
  /** Suelta lo que es solo de este grupo; lo compartido se queda. */
  function vaciar(g) {
    g.traverse((o) => { if (o.geometry?.propia) o.geometry.dispose(); if (o.material?.propio) o.material.dispose(); if (o.isInstancedMesh) o.dispose(); });
    g.clear();
  }
  const repetir = (g, forma, material, lugares) => {
    if (!lugares.length) return;
    const m = new X.InstancedMesh(forma, material, lugares.length), T = new X.Matrix4(), Q = new X.Quaternion();
    lugares.forEach(([p, e], i) => m.setMatrixAt(i, T.compose(new X.Vector3(...p), Q, new X.Vector3(...e))));
    m.castShadow = m.receiveShadow = true;
    m.frustumCulled = false;
    g.add(m);
  };

  // ---------- una maqueta ----------
  function deEjemplo(g, { cajas, arboles, marcas }) {
    const por = {}, techos = [];
    for (const [x, z, w, d, alto, material, y = 0] of cajas) {
      (por[material] ??= []).push([[x, SUELO + y + alto / 2, z], [w, alto, d]]);
      if (material === 'casa') techos.push([[x, SUELO + alto + .55, z], [w * .8, 1.1, d * .8]]);
    }
    for (const k in por) repetir(g, G.cubo, M[k], por[k]);
    repetir(g, G.techo, M.techo, techos);
    repetir(g, G.arbol, M.arbol, arboles.map(([x, z], i) => [[x, SUELO + 1.7, z], [.95 + (i % 3) * .12, 1.25 + (i % 4) * .12, .95 + (i % 3) * .12]]));
    repetir(g, G.cubo, M.techo, arboles.map(([x, z]) => [[x, SUELO + .4, z], [.2, .9, .2]]));
    for (const m of marcas) {
      const h = new X.Group();
      h.position.set(m.x, SUELO, m.z);
      h.rotation.y = m.mira;
      if (m.tipo === 'camara') {
        const poste = new X.Mesh(G.poste, M.techo), ojo = new X.Mesh(G.cubo, M.techo);
        poste.position.y = 1.1;
        ojo.position.set(0, 2.2, .12);
        ojo.scale.set(.18, .15, .38);
        ojo.rotation.x = .32;
        poste.castShadow = ojo.castShadow = true;
        h.add(poste, ojo);
        const ve = new X.Mesh(suya(plana(abanico(MAQUETAS[g.name], m))), liso(MARCAS.camara[1], { transparent: true, opacity: .15, depthWrite: false }));
        ve.position.set(m.x, SUELO + .2, m.z);
        ve.visible = false;
        ve.name = 've';
        g.add(ve);
      } else {
        const f = new X.Mesh(m.tipo === 'ambas' ? G.doble : G.flecha, liso(MARCAS[m.tipo][1]));
        f.position.y = .17;
        if (m.tipo === 'salida') f.rotation.y = Math.PI;
        h.add(f);
      }
      g.add(h);
    }
  }

  function circulo(g, s) {
    const r = (s.radio ? Math.min(Math.max(s.radio, 40), 1500) : 40) * porMetro(s);
    const a = new X.Mesh(suya(new X.RingGeometry(r - .22, r, 72).rotateX(-Math.PI / 2)), liso(s.color, { transparent: true, opacity: .7 }));
    a.position.y = SUELO + .16;
    a.name = 'radio';
    g.add(a);
  }

  async function dePublico(b, s) {
    if (b.publico) return;
    b.publico = 'pidiendo';
    const mia = tanda;
    let p;
    try {
      p = await plano({ lat: s.lat, lng: s.lng, u: porMetro(s), m: MEDIA });
    } catch (e) {
      console.warn('Sin edificios:', e);
    }
    if (quitado || mia !== tanda || base.get(s.id) !== b) return; // otra empresa, o el sitio ya no está
    try {
      if (p) {
        const u = porMetro(s), g = b.grupo, poner = (formas, material) => {
          if (!formas.length) return;
          const m = new X.Mesh(suya(levantar(formas)), material);
          m.castShadow = m.receiveShadow = true;
          g.add(m);
        };
        const llano = (alto) => (q) => ({ p: q, y0: SUELO, y1: SUELO + alto });
        poner(p.verdes.map(llano(.03)), M.verdePublico);
        poner(p.aguas.map(llano(.05)), M.aguaPublica);
        poner(p.calles.map(({ a, z, ancho }) => {
          const dx = z[0] - a[0], dz = z[1] - a[1], l = Math.hypot(dx, dz) || 1, w = Math.max(ancho, .22) / 2, nx = (-dz / l) * w, nz = (dx / l) * w;
          return { p: [[a[0] + nx, a[1] + nz], [z[0] + nx, z[1] + nz], [z[0] - nx, z[1] - nz], [a[0] - nx, a[1] - nz]], y0: SUELO, y1: SUELO + .08 };
        }), M.viaPublica);
        poner(p.edificios.map((e) => ({ p: e.p, y0: SUELO + e.desde * u, y1: SUELO + Math.max(e.alto * u * 1.5, .3) })), M.publico);
      }
      b.publico = !p ? 'caido' : p.edificios.length ? 'listo' : 'vacio';
    } catch (e) {
      console.warn('Edificios rotos:', e);
      b.publico = 'caido';
    }
    notas();
    sombra();
  }

  function levantarMaqueta(s) {
    const grupo = new X.Group(), quietos = new X.Group(), gente = new X.Group();
    quietos.name = s.maqueta ?? '';
    const losa = new X.Mesh(G.losa, M.lote);
    losa.receiveShadow = losa.castShadow = true;
    const borde = new X.Mesh(G.losa, propio(s.color));
    borde.scale.set(1.06, .8, 1.06);
    grupo.add(borde, losa, quietos, gente);
    malla.add(grupo);
    const b = { borde, todo: grupo, grupo: quietos, gente, publico: null };
    const m = MAQUETAS[s.maqueta];
    if (m) deEjemplo(quietos, m); else if (s.lat != null) circulo(quietos, s);
    return b;
  }

  // ---------- la gente ----------
  /** Dónde se dibuja cada guarda: en su puesto si la maqueta lo sabe; si no, en la fila de afuera, nunca entre los edificios. */
  function lugares(s) {
    const puestos = MAQUETAS[s.maqueta]?.puestos ?? {}, sueltos = s.guardas.filter((g) => !puestos[g.puesto]);
    const paso = Math.min(3.4, 17.5 / Math.max(1, sueltos.length));
    return s.guardas.map((g) => puestos[g.puesto] ?? [(sueltos.indexOf(g) - (sueltos.length - 1) / 2) * paso, FILA]);
  }

  /** Alto de un guarda en su maqueta: a escala, salvo que a esta distancia no se alcanzara a ver. */
  const altoGuarda = (s) => Math.max(GUARDA_M * porMetro(s), Math.min(GUARDA_PX / ojo.esc, GUARDA_TOPE));
  let escalados = 0;
  function escalar() {
    if (!datos || Math.abs(ojo.esc / escalados - 1) < .02) return;
    escalados = ojo.esc;
    for (const s of datos.sitios) for (const f of base.get(s.id)?.figuras ?? []) f.scale.setScalar(altoGuarda(s) / 2.65);
    R.shadowMap.needsUpdate = true;
  }

  function ponerGente(s, b) {
    vaciar(b.gente);
    b.lugares = lugares(s);
    b.fila = b.lugares.some((l) => l[1] === FILA);
    b.figuras = [];
    if (b.fila) {
      const anden = new X.Mesh(G.cubo, M.lote);
      anden.scale.set(19, .7, 2.6);
      anden.position.set(0, SUELO - .3, FILA);
      anden.castShadow = anden.receiveShadow = true;
      b.gente.add(anden);
    }
    const aqui = datos.elegido === s.id;
    s.guardas.forEach((g, i) => {
      const [x, z] = b.lugares[i], f = new X.Group(), sel = aqui && datos.guarda === g.id;
      const disco = new X.Mesh(G.disco, propio(sel ? '#14171b' : '#ffffff')), cuerpo = new X.Mesh(G.cuerpo, propio(g.color)), cabeza = new X.Mesh(G.cabeza, M.piel);
      disco.scale.set(sel ? 1.7 : 1.3, 1, sel ? 1.7 : 1.3);
      cuerpo.position.y = 1.05;
      cabeza.position.y = 2.25;
      cuerpo.castShadow = cabeza.castShadow = true;
      f.add(disco, cuerpo, cabeza);
      f.position.set(x, SUELO + .12, z);
      b.gente.add(f);
      b.figuras.push(f);
    });
    const camino = aqui ? (datos.recorrido ?? []).map((l) => enBase(s, l)).filter(Boolean) : [];
    if (camino.length) camino.push(b.lugares[s.guardas.findIndex((g) => g.id === datos.guarda)]);
    const puntos = [];
    let falta = .5;
    for (let i = 1; i < camino.length; i++) {
      const [a, c] = camino[i - 1], [d, e] = camino[i], l = Math.hypot(d - a, e - c);
      for (; falta < l; falta += .62) puntos.push([[a + ((d - a) * falta) / l, SUELO + .2, c + ((e - c) * falta) / l], [1, 1, 1]]);
      falta -= l;
    }
    if (puntos.length) {
      const g = s.guardas.find((q) => q.id === datos.guarda);
      repetir(b.gente, G.punto, liso(g.color), puntos);
      b.gente.children.at(-1).castShadow = false;
    }
    // El borde de la base conserva el color aunque su letrero quede detrás de otro.
    b.borde.visible = !!s.tinta;
    b.borde.material.color.set(s.color);
    b.grupo.children.forEach((c) => { if (c.name === 've') c.visible = aqui; if (c.name === 'radio') c.material.color.set(s.color); });
  }

  // ---------- cámara ----------
  const ojo = { x: 0, z: 0, esc: 8, ...TODOS };
  let ideal = 8, arriba = false, vuelo = 0, movido = false;
  const ancho = () => Math.max(1, raiz.clientWidth), alto = () => Math.max(1, raiz.clientHeight);
  const quieto = matchMedia('(prefers-reduced-motion: reduce)');

  function apuntar() {
    const { x, z, esc, az, pol } = ojo, w = ancho() / esc / 2, h = alto() / esc / 2, D = 1000;
    Object.assign(camara, { left: -w, right: w, top: h, bottom: -h, near: 1, far: 2600 });
    camara.position.set(x + Math.sin(az) * Math.sin(pol) * D, Math.cos(pol) * D + SUELO, z + Math.cos(az) * Math.sin(pol) * D);
    camara.up.set(-Math.sin(az) * Math.cos(pol), Math.sin(pol), -Math.cos(az) * Math.cos(pol));
    camara.lookAt(x, SUELO, z);
    camara.updateProjectionMatrix();
    camara.updateMatrixWorld();
  }

  const vistos = () => {
    const uno = datos?.sitios.find((s) => s.id === datos.elegido);
    return uno ? [uno] : datos?.sitios ?? [];
  };
  const altura = (s) => Math.max(3, ...(MAQUETAS[s.maqueta]?.cajas ?? []).map(([, , , , h, , y = 0]) => h + y));

  /** Dónde poner la cámara para que quepa lo que toca, con sus letreros. */
  function meta() {
    const lista = vistos(), { az, pol } = arriba ? DESDE_ARRIBA : lista[0]?.id === datos.elegido ? UNO : TODOS;
    let l = Infinity, r = -Infinity, a = Infinity, t = -Infinity;
    const cx = Math.cos(az), sx = Math.sin(az), cp = Math.cos(pol), sp = Math.sin(pol);
    for (const s of lista) {
      const b = base.get(s.id).todo.position;
      for (const dx of [-10.8, 10.8]) for (const dz of [-10.8, base.get(s.id).fila ? FILA + 1.4 : 10.8]) for (const y of [0, altura(s)]) {
        const x = b.x + dx, z = b.z + dz, u = x * cx - z * sx, v = -(x * sx + z * cx) * cp + y * sp;
        l = Math.min(l, u); r = Math.max(r, u); a = Math.min(a, v); t = Math.max(t, v);
      }
    }
    if (!lista.length) return { x: 0, z: 0, esc: 10, az, pol };
    const pc = ancho() >= 700, m = { l: pc ? 60 : 14, r: pc ? 70 : 14, t: pc ? 80 : 62, a: pc ? 50 : 70 };
    const esc = Math.min((ancho() - m.l - m.r) / (r - l), (alto() - m.t - m.a) / (t - a), CERCA);
    const u = (l + r) / 2 + (m.r - m.l) / 2 / esc, v = (a + t) / 2 + (m.t - m.a) / 2 / esc - SUELO * sp;
    // De la pantalla al suelo: v es lo que sube en la pantalla.
    const w = -v / Math.max(cp, .2);
    return { x: u * cx + w * sx, z: -u * sx + w * cx, esc: Math.max(esc, .5), az, pol };
  }

  function ir(suave = true) {
    const a = { ...ojo }, z = meta(), t0 = performance.now(), mio = ++vuelo;
    ideal = z.esc;
    movido = false;
    z.az = a.az + Math.atan2(Math.sin(z.az - a.az), Math.cos(z.az - a.az));
    if (!suave || quieto.matches) { Object.assign(ojo, z); return pintar(); }
    const paso = (t) => {
      if (mio !== vuelo || quitado) return;
      const k = Math.min(1, Math.max(0, (t - t0) / 800)), e = 1 - (1 - k) ** 4;
      for (const c in z) ojo[c] = a[c] + (z[c] - a[c]) * e;
      pintar();
      if (k < 1) requestAnimationFrame(paso);
    };
    requestAnimationFrame(paso);
  }

  function mover(x, z, esc) {
    vuelo++;
    movido = true;
    const l = vistos().map((s) => base.get(s.id).todo.position), c = (v, a, b) => Math.max(a, Math.min(b, v));
    if (!l.length) return;
    ojo.x = c(x, Math.min(...l.map((p) => p.x)) - 13, Math.max(...l.map((p) => p.x)) + 13);
    ojo.z = c(z, Math.min(...l.map((p) => p.z)) - 13, Math.max(...l.map((p) => p.z)) + 13);
    ojo.esc = c(esc, ideal * .6, Math.max(CERCA, ideal));
    pintar();
  }
  /** El punto del suelo bajo un píxel. */
  function suelo(px, py) {
    apuntar();
    const a = new X.Vector3((px / ancho()) * 2 - 1, 1 - (py / alto()) * 2, -1).unproject(camara);
    const d = new X.Vector3(0, 0, -1).applyQuaternion(camara.quaternion), t = (SUELO - a.y) / d.y;
    return [a.x + d.x * t, a.z + d.z * t];
  }
  const enPantalla = (x, y, z) => {
    const v = new X.Vector3(x, y, z).project(camara);
    return [((v.x + 1) / 2) * ancho(), ((1 - v.y) / 2) * alto()];
  };

  // ---------- dibujar, solo cuando algo cambia ----------
  function pintar() {
    if (turno || quitado || !R) return;
    turno = requestAnimationFrame(() => {
      turno = 0;
      if (quitado) return;
      apuntar();
      escalar();
      R.render(malla, camara);
      raiz.dataset.cuadros = ++dibujos;
      acomodar();
    });
  }
  function sombra() {
    const l = vistos().map((s) => base.get(s.id).todo.position);
    if (!l.length) return pintar();
    const x0 = Math.min(...l.map((p) => p.x)), x1 = Math.max(...l.map((p) => p.x)), z0 = Math.min(...l.map((p) => p.z)), z1 = Math.max(...l.map((p) => p.z));
    const k = Math.max(20, Math.hypot(x1 - x0, z1 - z0) / 2 + 17), q = k / 38, x = (x0 + x1) / 2, z = (z0 + z1) / 2;
    sol.target.position.set(x, 0, z);
    sol.target.updateMatrixWorld();
    sol.position.set(x - 34 * q, 58 * q, z + 22 * q);
    Object.assign(sol.shadow.camera, { left: -k, right: k, top: k, bottom: -k, near: 1, far: 150 * q + 40 });
    sol.shadow.camera.updateProjectionMatrix();
    R.shadowMap.needsUpdate = true;
    pintar();
  }

  // ---------- letreros ----------
  let rotulos = []; // { e, x, y, z, centro, manda }
  function rotular() {
    const antes = document.activeElement?.dataset?.k;
    rotulos = [];
    const poner = (e, k, x, y, z, mas) => { e.dataset.k = k; rotulos.push({ e, x, y, z, ...mas }); };
    const uno = datos.sitios.find((s) => s.id === datos.elegido);
    if (!uno) {
      for (const s of datos.sitios) {
        const p = base.get(s.id).todo.position, e = boton('vm-sitio', null, () => alTocar(s.id));
        e.append(el('b', null, s.nombre), el('span', null, s.estado));
        e.style.setProperty('--color', s.color);
        e.style.setProperty('--tinta', s.tinta);
        e.classList.toggle('vm-lleno', !!s.tinta);
        const n = s.guardas.length;
        e.setAttribute('aria-label', `${s.nombre}. ${s.estado}. ${n === 0 ? 'Nadie de turno' : `${n} de turno`}`);
        poner(e, `s${s.id}`, p.x, SUELO + altura(s) + .6, p.z, { evita: true, pie: [p.x, 0, p.z + (base.get(s.id).fila ? FILA + 1.5 : 11)] });
      }
    } else {
      const b = base.get(uno.id), p = b.todo.position, m = MAQUETAS[uno.maqueta];
      uno.guardas.forEach((g, i) => {
        const e = boton('vm-guarda', null, () => alGuarda(g.id));
        const punto = el('i');
        punto.style.background = g.color;
        const nombre = el('b');
        nombre.append(punto, document.createTextNode(g.nombre));
        e.append(nombre, el('span', null, g.puesto));
        e.setAttribute('aria-label', `${g.nombre}, ${g.puesto}`);
        e.setAttribute('aria-pressed', g.id === datos.guarda);
        poner(e, `g${g.id}`, p.x + b.lugares[i][0], SUELO, p.z + b.lugares[i][1], { evita: true, de: uno });
      });
      if (b.fila) poner(el('div', 'vm-fila', 'De turno. No se sabe en qué punto están'), 'fila', p.x, SUELO - .6, p.z + FILA + 1.3, { debajo: true, evita: true });
      datos.lecturas.forEach((l, i) => {
        const q = enBase(uno, l);
        if (!q) return;
        const e = el('div', 'vm-lectura', l.hora);
        e.style.setProperty('--color', l.color);
        e.setAttribute('role', 'img');
        e.setAttribute('aria-label', l.texto);
        e.title = l.texto;
        poner(e, `l${i}`, p.x + q[0], SUELO + .2, p.z + q[1], { evita: true, lado: true });
      });
      datos.puntos.forEach((q, i) => {
        const c = enBase(uno, q);
        if (!c) return;
        const e = boton('vm-punto', `${i + 1}`, () => { abierta = abierta === `p${i}` ? null : `p${i}`; rotular(); });
        e.setAttribute('aria-label', `Punto de ronda ${i + 1}, ${q.nombre}`);
        poner(e, `p${i}`, p.x + c[0], SUELO + .2, p.z + c[1], { centro: true });
        if (abierta === `p${i}`) globo(q.nombre, 'Punto de ronda', p.x + c[0], SUELO + .2, p.z + c[1]);
      });
      m?.marcas.forEach((c, i) => {
        const camara = c.tipo === 'camara', y = SUELO + (camara ? 2.4 : .3), e = boton(camara ? 'vm-camara' : 'vm-puerta', camara ? null : MARCAS[c.tipo][0], () => { abierta = abierta === `m${i}` ? null : `m${i}`; rotular(); });
        if (camara) e.append(icono('camara')); else e.style.background = MARCAS[c.tipo][1];
        e.setAttribute('aria-label', `${MARCAS[c.tipo][0]}: ${c.nombre}`);
        poner(e, `m${i}`, p.x + c.x, y, p.z + c.z, camara ? { centro: true } : { debajo: true });
        if (abierta === `m${i}`) globo(c.nombre, camara ? 'La app no muestra el video.' : MARCAS[c.tipo][0], p.x + c.x, y, p.z + c.z);
      });
    }
    function globo(titulo, detalle, x, y, z) {
      const e = el('div', 'vm-globo');
      e.append(el('b', null, titulo), el('span', null, detalle));
      poner(e, 'globo', x, y, z, { encima: true });
    }
    letreros.replaceChildren(...rotulos.map((r) => r.e));
    if (antes) rotulos.find((r) => r.e.dataset.k === antes)?.e.focus({ preventScroll: true });
    pintar();
  }

  /** Pone cada letrero sobre lo suyo. Si dos se enciman, queda el que va primero. */
  function acomodar() {
    const W = ancho(), H = alto(), puestos = [], medidas = rotulos.map((r) => [r.e.offsetWidth, r.e.offsetHeight]);
    const mandos = raiz.querySelector('.vm-mandos'), abajo = raiz.querySelector('.vm-abajo');
    for (const c of [mandos, abajo]) if (c) puestos.push([c.offsetLeft, c.offsetTop, c.offsetWidth, c.offsetHeight]);
    const firmes = [...puestos]; // lo que nunca se tapa
    const orden = rotulos.map((_, i) => i).sort((a, b) => !!rotulos[a].evita - !!rotulos[b].evita);
    for (const i of orden) {
      const r = rotulos[i], [w, h] = medidas[i], [px, py] = enPantalla(r.x, r.y + (r.de ? altoGuarda(r.de) * 1.15 : 0), r.z);
      const dentro = ([x, y]) => (r.centro ? [x, y] : [Math.max(6, Math.min(W - w - 6, x)), Math.max(6, Math.min(H - h - 6, y))]);
      const choca = ([x, y], con) => con.some(([a, b, c, d]) => x < a + c + 2 && x + w + 2 > a && y < b + d + 2 && y + h + 2 > b);
      const arriba = [px - w / 2, py - h - (r.encima ? 18 : 4)], lados = [[px + 14, py - h / 2], [px - w - 14, py - h / 2]];
      let sitios = [r.centro ? [px - w / 2, py - h / 2] : r.debajo ? [px - w / 2, py + 8] : r.lado ? lados[0] : arriba];
      if (r.lado) sitios.push(lados[1]);
      if (r.de) sitios.push(...lados.map(([x, y]) => [x, y + 10]), [px - w / 2, py + 34]);
      if (r.pie) { const [qx, qy] = enPantalla(...r.pie); sitios.push([qx - w / 2, qy - h / 2]); }
      sitios = sitios.map(dentro);
      const fuera = px < -20 || px > W + 20 || py < -20 || py > H + 20;
      // Si no hay hueco del todo libre, un nombre puede tapar un número, pero nunca otro nombre.
      const donde = !r.evita ? sitios[0] : sitios.find((p) => !choca(p, puestos)) ?? (r.de ? sitios.find((p) => !choca(p, firmes)) : null);
      const tapa = !donde, [x, y] = donde ?? sitios[0];
      r.e.style.visibility = fuera || tapa ? 'hidden' : 'visible';
      r.e.style.transform = `translate(${Math.round(x)}px, ${Math.round(y)}px)`;
      if (!fuera && !tapa) { puestos.push([x, y, w, h]); if (r.evita) firmes.push([x, y, w, h]); }
    }
  }

  function notas() {
    const s = datos.sitios.find((q) => q.id === datos.elegido), b = s && base.get(s.id);
    const publicos = vistos().filter((q) => ['listo', 'vacio'].includes(base.get(q.id).publico)).length > 0;
    credito.hidden = !publicos;
    nota.textContent = { listo: NOTA_PUBLICO, vacio: NOTA_VACIO, caido: NOTA_CAIDO }[b?.publico] ?? s?.nota ?? (!s && publicos ? NOTA_PUBLICO : '');
    nota.hidden = !nota.textContent;
  }

  // ---------- mandos y gestos ----------
  const mandos = {};
  function ponerMandos() {
    const c = el('div', 'vm-mandos'), abajo = el('div', 'vm-abajo');
    const deIcono = (cual, nombre, hacer) => {
      const b = boton('vm-icono', null, hacer);
      b.append(icono(cual));
      b.setAttribute('aria-label', nombre);
      c.append(b);
      return b;
    };
    const acercar = (k) => () => mover(ojo.x, ojo.z, ojo.esc * k);
    for (const b of [deIcono('mas', 'Acercar', acercar(1.35)), deIcono('menos', 'Alejar', acercar(1 / 1.35))]) b.classList.add('vm-zoom');
    deIcono('centrar', 'Volver a encuadrar', () => ir());
    mandos.completo = deIcono('completo', 'Mapa completo', () => alCompleto(!datos?.completo));
    mandos.plano = boton('vm-plano', 'Ver plano', () => {
      arriba = !arriba;
      mandos.plano.textContent = arriba ? 'Ver en 3D' : 'Ver plano';
      ir();
    });
    abajo.append(mandos.plano);
    raiz.append(c, abajo);
  }

  function gestos() {
    const dedos = new Map();
    let arrastra = false, varios = false, giro = 0, gira = false;
    const en = (e) => { const b = raiz.getBoundingClientRect(); return [e.clientX - b.left, e.clientY - b.top]; };
    const llevar = (a, z) => mover(ojo.x + a[0] - z[0], ojo.z + a[1] - z[1], ojo.esc);
    raiz.addEventListener('pointerdown', (e) => {
      if (e.isPrimary) { dedos.clear(); arrastra = varios = false; }
      if (e.target.closest('.vm-mandos, .vm-abajo') || (e.button && e.button !== 2)) return;
      dedos.set(e.pointerId, [...en(e), ...en(e), e.button]);
      if (dedos.size > 1) { varios = true; giro = 0; gira = false; }
    });
    raiz.addEventListener('pointermove', (e) => {
      const p = dedos.get(e.pointerId);
      if (!p) return;
      const [x, y] = en(e);
      if (!arrastra) {
        if (dedos.size < 2 && Math.hypot(x - p[2], y - p[3]) < 8) return;
        arrastra = true;
        for (const id of dedos.keys()) try { raiz.setPointerCapture(id); } catch { /* el dedo ya se levantó: el gesto sigue sin él */ }
      }
      if (dedos.size === 1) {
        if (p[4] === 2) { if (!arriba) ojo.az -= (x - p[0]) * .008; mover(ojo.x, ojo.z, ojo.esc); } else llevar(suelo(p[0], p[1]), suelo(x, y));
        p[0] = x; p[1] = y;
        return;
      }
      const o = [...dedos.values()].find((q) => q !== p), d0 = Math.hypot(p[0] - o[0], p[1] - o[1]) || 1, d1 = Math.hypot(x - o[0], y - o[1]) || 1;
      const antes = suelo((p[0] + o[0]) / 2, (p[1] + o[1]) / 2);
      let dw = Math.atan2(y - o[1], x - o[0]) - Math.atan2(p[1] - o[1], p[0] - o[0]);
      dw = Math.atan2(Math.sin(dw), Math.cos(dw));
      p[0] = x; p[1] = y;
      if (!arriba) { if (gira) ojo.az += dw; else if (Math.abs(giro += dw) > DEDOS_GIRO) gira = true; }
      mover(ojo.x, ojo.z, (ojo.esc * d1) / d0);
      llevar(antes, suelo((x + o[0]) / 2, (y + o[1]) / 2));
    });
    const soltar = (e) => dedos.delete(e.pointerId);
    raiz.addEventListener('pointerup', soltar);
    raiz.addEventListener('pointercancel', soltar);
    raiz.addEventListener('contextmenu', (e) => e.preventDefault());
    raiz.addEventListener('wheel', (e) => {
      e.preventDefault();
      const a = suelo(...en(e));
      mover(ojo.x, ojo.z, ojo.esc * Math.exp(-Math.max(-120, Math.min(120, e.deltaY)) * .0022));
      llevar(a, suelo(...en(e)));
    }, { passive: false });
    // Un arrastre que empezó sobre un letrero no es un toque.
    raiz.addEventListener('click', (e) => {
      if (arrastra || varios) { arrastra = varios = false; e.stopPropagation(); e.preventDefault(); return; }
      if (!e.target.closest('button')) tocar(...en(e));
    }, true);
  }

  /** Tocar la escena: con un sitio abierto, la figura más cercana al dedo; con todos, la maqueta de ese lugar. */
  function tocar(px, py) {
    if (!datos) return;
    apuntar();
    const uno = datos.sitios.find((s) => s.id === datos.elegido);
    if (uno) {
      const b = base.get(uno.id), p = b.todo.position;
      let mejor = null, cerca = 34;
      uno.guardas.forEach((g, i) => {
        const [x, y] = enPantalla(p.x + b.lugares[i][0], SUELO + altoGuarda(uno) / 2, p.z + b.lugares[i][1]), d = Math.hypot(x - px, y - py);
        if (d < cerca) { cerca = d; mejor = g; }
      });
      if (mejor) alGuarda(mejor.id);
      else if (abierta) { abierta = null; rotular(); }
      return;
    }
    const [x, z] = suelo(px, py), s = datos.sitios.find((q) => { const p = base.get(q.id).todo.position; return Math.abs(x - p.x) < 11 && Math.abs(z - p.z) < 11; });
    if (s) alTocar(s.id);
  }

  // ---------- lo que llega ----------
  function acomodarBases() {
    const n = datos.sitios.length;
    if (!n) return;
    // Las columnas con que las maquetas salen más grandes en este espacio.
    const caben = (c) => Math.min((ancho() - 40) / (c * PASO), (alto() - 130) / (Math.ceil(n / c) * PASO_Z * .6 + 12));
    let col = 1;
    for (let c = 2; c <= n; c++) if (caben(c) > caben(col)) col = c;
    const filas = Math.ceil(n / col);
    datos.sitios.forEach((s, i) => base.get(s.id).todo.position.set(((i % col) - (col - 1) / 2) * PASO, 0, (Math.floor(i / col) - (filas - 1) / 2) * PASO_Z));
  }

  function actualizar() {
    if (!R || !datos) return;
    const nuevo = datos.encuadre !== encuadre, firma = (s) => [s.maqueta, s.lat, s.lng, s.radio].join();
    if (nuevo) tanda++;
    for (const [id, b] of base) {
      const s = datos.sitios.find((q) => q.id === id);
      if (nuevo || !s || b.firma !== firma(s)) { vaciar(b.todo); malla.remove(b.todo); base.delete(id); }
    }
    for (const s of datos.sitios) if (!base.has(s.id)) base.set(s.id, Object.assign(levantarMaqueta(s), { firma: firma(s) }));
    acomodarBases();
    const elegido = datos.sitios.some((s) => s.id === datos.elegido) ? datos.elegido : null;
    const cambio = elegido !== foco;
    if (cambio) abierta = null;
    for (const s of datos.sitios) {
      const b = base.get(s.id);
      ponerGente(s, b);
      b.todo.visible = !elegido || elegido === s.id;
    }
    // Primero el que se mira; los demás, hasta 40.
    const verdaderos = datos.sitios.filter((s) => !s.maqueta && s.lat != null);
    for (const s of elegido ? verdaderos.filter((q) => q.id === elegido) : verdaderos.slice(0, 40)) dePublico(base.get(s.id), s);
    raiz.classList.toggle('vm-completo', datos.completo);
    mandos.completo.setAttribute('aria-label', datos.completo ? 'Salir del mapa completo' : 'Mapa completo');
    mandos.completo.replaceChildren(icono(datos.completo ? 'salir' : 'completo'));
    escalados = 0;
    rotular();
    notas();
    sombra();
    if (nuevo || cambio) ir(!nuevo);
    encuadre = datos.encuadre;
    foco = elegido;
  }

  const medir = new ResizeObserver(() => {
    if (!R || quitado || !raiz.clientWidth || !raiz.clientHeight) return;
    R.setSize(ancho(), alto(), false);
    if (!datos) return;
    acomodarBases();
    if (!movido) ir(false);
    // Aquí mismo: esperar al siguiente cuadro dejaría un parpadeo vacío mientras el panel sube.
    apuntar();
    escalar();
    R.render(malla, camara);
    acomodar();
  });

  function quitar() {
    if (quitado) return;
    quitado = true;
    cancelAnimationFrame(turno);
    medir.disconnect();
    for (const b of base.values()) vaciar(b.todo);
    base.clear();
    for (const x of [...Object.values(M), ...Object.values(G)]) x.dispose();
    R?.dispose();
    R?.forceContextLoss();
    raiz.remove();
  }

  function abrir() {
    const lienzo = document.createElement('canvas');
    const gl = lienzo.getContext('webgl2', { antialias: true, powerPreference: 'low-power' });
    if (!gl) return caer();
    lienzo.setAttribute('aria-hidden', 'true');
    lienzo.addEventListener('webglcontextlost', (e) => { e.preventDefault(); caer('se perdió el 3D'); });
    raiz.append(lienzo, letreros, nota, credito);
    caja.append(raiz);
    R = new X.WebGLRenderer({ canvas: lienzo, context: gl });
    R.setPixelRatio(Math.min(devicePixelRatio || 1, 1.75));
    R.shadowMap.enabled = true;
    R.shadowMap.type = X.PCFSoftShadowMap;
    R.shadowMap.autoUpdate = false;
    piezas();
    malla = new X.Scene();
    malla.background = new X.Color(TINTES.piso);
    camara = new X.OrthographicCamera();
    sol = new X.DirectionalLight('#fff', 2.3);
    sol.castShadow = true;
    sol.shadow.mapSize.set(2048, 2048);
    Object.assign(sol.shadow, { bias: -.0006, normalBias: .05, radius: 4 });
    const piso = new X.Mesh(new X.PlaneGeometry(5000, 5000).rotateX(-Math.PI / 2), M.piso);
    piso.receiveShadow = true;
    malla.add(new X.HemisphereLight('#fff', '#8a96a3', 2.1), sol, sol.target, piso);
    ponerMandos();
    gestos();
    R.setSize(ancho(), alto(), false);
    medir.observe(raiz);
    actualizar();
  }

  queueMicrotask(() => { try { abrir(); } catch (e) { caer(e); } });

  return {
    datos(json) { datos = JSON.parse(json); try { actualizar(); } catch (e) { caer(e); } },
    quitar,
  };
}
