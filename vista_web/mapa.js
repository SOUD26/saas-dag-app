// La escena 3D de la vista de prueba (docs/disenos/vista-en-maquetas.md). Recibe datos ya resueltos por
// `lib/vista/vista_mapa.dart` y devuelve toques: no consulta al servidor ni decide colores, palabras o quién está. Todo texto
// entra con textContent, nunca como HTML.
import * as X from './three/three.module.min.js';
import { MAQUETAS } from './maquetas.js';
import { plano } from './plano_publico.js';

const MEDIA = 10; // media base
const SUELO = .82, INCLINA = .94;
const FILA = 13.1; // delante de la base: ahí se forman los guardas de los que no se sabe el punto
const GUARDA_M = 3, GUARDA_PX = 14; // alto de un guarda: en metros (una persona y su casco no se verían a 1.75) y lo menos que se ve
const DEDOS_GIRO = .14; // radianes: menos que esto es un temblor, no un giro
const GRUESO = 2.6; // de los terrenos del sitio grande, en sus propias unidades
const JUNTOS = 40; // de cuántos sitios se piden los edificios al verlos todos; los demás, al abrirlos
const PANEL = 350; // en PC, lo que ocupa la ficha a la derecha: el encuadre cuenta con ella
const VISTA = .4618; // alto que se ve, por cada unidad de distancia

const TINTES = {
  piso: '#d3d9de', lote: '#f1f3f5', via: '#c2c9d0', muro: '#dfe4e8', pared: '#fbfcfd', techo: '#8e99a5', casa: '#ffffff', casa2: '#b7c0c9',
  hueco: '#5b6672', cancha: '#d5dce2', linea: '#ffffff', arbol: '#a9bab1', verde: '#cfdcd3', agua: '#8fc1dc', piel: '#20262c', lote2: '#e4e9ed',
};
const MARCAS = {
  entrada: ['Entrada', '#1a9a55'], salida: ['Salida', '#e0222d'], ambas: ['Entrada y salida', '#2f6fed'], camara: ['Cámara', '#2b5fb3'],
};
const PUESTO_OK = '#23a45c';
const FONDO = '#d3d9de', FONDO_PLANO = '#e6ebf0';
const CREDITO = '©\u00a0OpenStreetMap, OpenFreeMap';
const NOTA_PUBLICO = 'Edificios del mapa público, con alturas aproximadas. Algunos sitios de prueba están corridos de lugar: pueden no ser los suyos.';
const NOTA_VACIO = 'El mapa público no tiene edificios dibujados en este lugar.';
const CAIDO = 'No se pudieron cargar los edificios', OTRA_VEZ = 'Se vuelven a pedir solos cada minuto.';
const NOTA_CAIDO = `${CAIDO} de este sitio. ${OTRA_VEZ}`;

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
  izquierda: 'M4 12a8 8 0 1 0 3-6M4 4v5h5', derecha: 'M20 12a8 8 0 1 1-3-6M20 4v5h-5',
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

/** Unidades de la maqueta por metro. Cuántos metros alcanza una base, y qué cae dentro, lo decide `vista_mapa.dart`. */
const porMetro = (s) => MEDIA / s.alcance;

/** Lo que tapa la vista de una cámara: casas y edificios, no el muro ni los árboles. */
const tapan = (m) => m.tapan ??= m.cajas.filter(([, , , , alto, material, y = 0]) => (m.grande ? material === 'casa' : alto >= 1.5 && y < 1 && ['casa', 'pared', 'casa2'].includes(material)));
/** Hasta dónde llega la vista desde un punto, en una dirección. */
function alcanza(cajas, x, z, a, tope) {
  let mejor = tope;
  for (const [bx, bz, w, d, , , , giro = 0] of cajas) {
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
const ABRE = .61, ALCANCE = 7; // una cámara: 70 grados y 21 m
function abanico(maqueta, c) {
  const cajas = tapan(maqueta), puntos = [[0, 0]];
  for (let i = 0; i <= 60; i++) {
    const t = (i / 30 - 1) * ABRE, r = alcanza(cajas, c.x, c.z, c.mira + t, c.alcance ?? ALCANCE);
    puntos.push([Math.sin(t) * r, Math.cos(t) * r]);
  }
  return puntos;
}
/** Las calles en pedacitos [x, z, giro, largo, ancho] que no ve ninguna cámara ni pisa ninguna ronda. */
function puntosCiegos(m) {
  if (m.sinVer) return m.sinVer;
  const trozos = m.ciegos ?? m.cajas.filter((c) => c[5] === 'via').flatMap(([x, z, w, d]) => {
    const a = Math.max(1, Math.round(w)), b = Math.max(1, Math.round(d)), l = [];
    for (let i = 0; i < a * b; i++) l.push([x - w / 2 + (((i % a) + .5) * w) / a, z - d / 2 + ((Math.floor(i / a) + .5) * d) / b, 0, w / a, d / b]);
    return l;
  });
  const cajas = tapan(m), cams = m.marcas.filter((c) => c.tipo === 'camara'), cerca = 1.6 * (m.grande ?? 1);
  const ve = (c, x, z) => {
    const dx = x - c.x, dz = z - c.z, d = Math.hypot(dx, dz), a = Math.atan2(dx, dz), t = Math.atan2(Math.sin(a - c.mira), Math.cos(a - c.mira));
    return d < (c.alcance ?? ALCANCE) && Math.abs(t) < ABRE + .01 && alcanza(cajas, c.x, c.z, a, d) > d - .05 * (m.grande ?? 1);
  };
  const pisa = (x, z) => (m.pasos ? [m.pasos] : Object.values(m.rondas ?? {}).map((r) => r.camino)).some((camino) => camino.some(([bx, bz], i) => {
    if (!i) return false;
    const [ax, az] = camino[i - 1], dx = bx - ax, dz = bz - az, q = dx * dx + dz * dz, f = q ? Math.max(0, Math.min(1, ((x - ax) * dx + (z - az) * dz) / q)) : 0;
    return Math.hypot(x - ax - dx * f, z - az - dz * f) < cerca;
  }));
  return (m.sinVer = trozos.filter(([x, z]) => !cams.some((c) => ve(c, x, z)) && !pisa(x, z)));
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

export { puntosCiegos }; // para las pruebas

/** `avisar(qué, valor)`: 'nota' texto, 'sitio' id, 'guarda' id, 'marca' número, 'completo' y 'plano' sí o no, 'ciegos' no, 'zona' número. */
export function crear(caja, avisar, alFallar) {
  const raiz = el('div', 'vm');
  const letreros = el('div', 'vm-letreros'), credito = el('div', 'vm-credito', CREDITO);
  const titulo = el('div', 'vm-titulo'), chips = el('div', 'vm-zonas');
  titulo.append(el('strong'), el('span'));
  chips.setAttribute('role', 'group');
  chips.setAttribute('aria-label', 'Ir a');
  chips.hidden = true;
  credito.hidden = true;
  const hoja = el('div', 'vm-hoja'), medidor = el('div', 'vm-medidor');
  medidor.setAttribute('aria-hidden', 'true');
  medidor.inert = true;
  let datos, encuadre, foco, quitado = false, R, malla, camara, sol, suelo3d, abierta = null;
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
    M.loteDoble = new X.MeshStandardMaterial({ color: TINTES.lote, roughness: .92, side: X.DoubleSide });
    M.lote2Doble = new X.MeshStandardMaterial({ color: TINTES.lote2, roughness: .92, side: X.DoubleSide });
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
    G.anillo = new X.TorusGeometry(1.35, .2, 12, 48).rotateX(Math.PI / 2);
    G.haz = new X.CylinderGeometry(1.15, 1.15, 1, 40, 1, true).translate(0, .5, 0);
    G.aro = new X.RingGeometry(.5, .62, 40).rotateX(-Math.PI / 2);
    G.punto = new X.CircleGeometry(.161, 14).rotateX(-Math.PI / 2);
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
    g.traverse((o) => { if (o.geometry?.propia) o.geometry.dispose(); for (const q of [o.material, o.userData.deLado]) if (q?.propio) q.dispose(); if (o.isInstancedMesh) o.dispose(); });
    g.clear();
  }
  const repetir = (g, forma, material, lugares) => {
    if (!lugares.length) return;
    const m = new X.InstancedMesh(forma, material, lugares.length), T = new X.Matrix4(), Q = new X.Quaternion(), EJE = new X.Vector3(0, 1, 0);
    lugares.forEach(([p, e, giro = 0], i) => m.setMatrixAt(i, T.compose(new X.Vector3(...p), Q.setFromAxisAngle(EJE, giro), new X.Vector3(...e))));
    m.castShadow = m.receiveShadow = true;
    m.frustumCulled = false;
    g.add(m);
    return m;
  };

  // ---------- una maqueta ----------
  /** Lo que solo se ve de lado, o solo desde arriba (`Ver plano`). */
  const solo = (o, donde) => { if (o) o.userData.solo = donde; return o; };

  function deEjemplo(g, m) {
    const { cajas, arboles, grande: k = 1 } = m, por = {}, techos = [], filos = [];
    for (const [x, z, w, d, alto, material, y = 0, giro = 0] of cajas) {
      (por[material] ??= []).push([[x, SUELO + y + alto / 2, z], [w, alto, d], giro]);
      if (material === 'casa' && (alto === 1.5 || m.grande)) techos.push([[x, SUELO + alto + .55 * k, z], [w * .8, 1.1 * k, d * .8], giro]);
      if (material === 'casa' || (material === 'pared' && !m.grande)) filos.push([[x, SUELO + y + alto + .01 * k, z], [w + .12 * k, .01 * k, d + .12 * k], giro]);
    }
    for (const q in por) repetir(g, G.cubo, M[q], por[q]);
    solo(repetir(g, G.techo, M.techo, techos), 'lado');
    solo(repetir(g, G.cubo, M.techo, filos), 'plano');
    solo(repetir(g, G.cubo, M.casa, filos.map(([[x, y, z], [w, h, d], q]) => [[x, y + .02 * k, z], [w - .24 * k, h, d - .24 * k], q])), 'plano');
    solo(repetir(g, G.disco, M.arbol, arboles.map(([x, z]) => [[x, 18, z], [.7 * k, 1, .7 * k]])), 'plano');
    solo(repetir(g, G.arbol, M.arbol, arboles.map(([x, z], i) => [[x, SUELO + 1.7 * k, z], [(.95 + (i % 3) * .12) * k, (1.25 + (i % 4) * .12) * k, (.95 + (i % 3) * .12) * k]])), 'lado');
    repetir(g, G.cubo, M.techo, arboles.map(([x, z]) => [[x, SUELO + .4 * k, z], [.2 * k, .9 * k, .2 * k]]));
    (m.terrenos ?? []).forEach((t, i) => {
      const q = new X.Mesh(suya(levantar([{ p: t, y0: SUELO - GRUESO * k, y1: SUELO + .002 }])), i === 1 ? M.lote2Doble : M.loteDoble);
      q.receiveShadow = true;
      g.add(q);
    });
    if (m.fuera) {
      const l = m.fuera.flatMap((c) => c.slice(1).map((b, i) => {
        const a = c[i], w = 4 * k, largo = Math.hypot(b[0] - a[0], b[1] - a[1]);
        return [[(a[0] + b[0]) / 2, SUELO - GRUESO * k + .01, (a[1] + b[1]) / 2], [largo + w, .02, w], -Math.atan2(b[1] - a[1], b[0] - a[0])];
      }));
      repetir(g, G.cubo, M.via, l).userData.soloAbierto = true;
    }
  }

  /** Entradas y cámaras. En el sitio grande visto entre todos no se dibujan: no se leerían. */
  function ponerMarcas(s, b, aqui, capa) {
    const m = MAQUETAS[s.maqueta];
    if (!m || (m.grande && !aqui)) return;
    m.marcas.forEach((c, i) => {
      const h = new X.Group(), sel = aqui && datos.marca === i;
      h.position.set(c.x, c.tipo === 'camara' ? SUELO : capa(3, SUELO), c.z);
      h.rotation.y = c.mira;
      if (c.tipo === 'camara') {
        const poste = new X.Mesh(G.poste, M.techo), lente = new X.Mesh(G.cubo, M.techo);
        poste.position.y = 1.1;
        lente.position.set(0, 2.2, .12);
        lente.scale.set(.18, .15, .38);
        lente.rotation.x = .32;
        poste.castShadow = lente.castShadow = true;
        h.add(solo(poste, 'lado'), solo(lente, 'lado'));
        const ve = new X.Mesh(suya(plana(abanico(m, c))), liso(MARCAS.camara[1], { transparent: true, opacity: arriba ? (sel ? .45 : .2) : sel ? .34 : .15, depthWrite: false }));
        ve.position.set(c.x, capa(2, SUELO + (m.grande ? .01 : .2)), c.z);
        ve.rotation.y = c.mira;
        b.gente.add(ve);
      } else {
        const f = new X.Mesh(c.tipo === 'ambas' ? G.doble : G.flecha, liso(MARCAS[c.tipo][1]));
        f.position.y = .17;
        if (c.tipo === 'salida') f.rotation.y = Math.PI;
        f.scale.setScalar(arriba ? 1 : sel ? 1.35 : c.tipo === 'ambas' ? .85 : 1);
        h.add(f);
      }
      if (m.grande && c.tipo !== 'camara') b.aEscala.push(h); else if (m.grande) h.scale.setScalar(m.grande);
      b.gente.add(h);
    });
  }

  function circulo(g, s) {
    const r = Math.min(s.radio, s.alcance) * porMetro(s);
    const a = new X.Mesh(suya(new X.RingGeometry(r - .22, r, 72).rotateX(-Math.PI / 2)), liso(s.tono, { transparent: true, opacity: .7 }));
    a.position.y = SUELO + .16;
    a.name = 'radio';
    g.add(a);
  }

  /** Lo del mapa público se pide una vez por sitio. Si falló, otra vez al actualizarse los datos (`carga`) o al abrir el sitio. */
  async function dePublico(b, s, otraVez) {
    if (b.pidiendo || (b.publico && !(b.publico === 'caido' && (otraVez || b.carga !== datos.carga)))) return;
    b.pidiendo = true;
    b.carga = datos.carga;
    const mia = tanda, g = new X.Group();
    let p;
    try {
      p = await plano({ lat: s.lat, lng: s.lng, u: porMetro(s), m: MEDIA });
    } catch (e) {
      console.warn('Sin edificios:', e);
    }
    if (quitado || mia !== tanda || base.get(s.id) !== b) return; // otra empresa, o el sitio ya no está
    b.pidiendo = false;
    try {
      if (p) {
        const poner = (formas, material, sombra = false) => {
          if (!formas.length) return;
          const m = new X.Mesh(suya(levantar(formas)), material);
          m.receiveShadow = true;
          m.castShadow = sombra; // lo plano no da sombra: sobre sí mismo saldría a rayas
          g.add(m);
        };
        const llano = (alto) => (q) => ({ p: q, y0: SUELO, y1: SUELO + alto });
        poner(p.verdes.map(llano(.03)), M.verdePublico);
        poner(p.aguas.map(llano(.05)), M.aguaPublica);
        poner(p.calles.map(({ a, z, ancho }) => {
          const dx = z[0] - a[0], dz = z[1] - a[1], l = Math.hypot(dx, dz) || 1, w = Math.max(ancho, .22) / 2, nx = (-dz / l) * w, nz = (dx / l) * w;
          return { p: [[a[0] + nx, a[1] + nz], [z[0] + nx, z[1] + nz], [z[0] - nx, z[1] - nz], [a[0] - nx, a[1] - nz]], y0: SUELO, y1: SUELO + .08 };
        }), M.viaPublica);
        poner(p.edificios.map((e) => ({ p: e.p, y0: SUELO + e.y0, y1: SUELO + e.y1 })), M.publico, true);
        b.grupo.add(g);
      }
      b.publico = !p ? 'caido' : p.edificios.length ? 'listo' : 'vacio';
      b.altura = Math.max(0, ...(p?.edificios ?? []).map((q) => q.y1));
      if (!elegido() && !movido && todos) recolocar();
    } catch (e) {
      console.warn('Edificios rotos:', e);
      vaciar(g); // a medias no queda nada: el próximo intento empieza limpio
      b.publico = 'caido';
    }
    notas();
    sombra();
  }

  /** Sus edificios salen del mapa público: no es del ejemplo y se sabe dónde está. */
  const delMapa = (s) => !s.maqueta && s.lat != null;

  function levantarMaqueta(s) {
    const grupo = new X.Group(), quietos = new X.Group(), gente = new X.Group(), m = MAQUETAS[s.maqueta];
    const losa = new X.Mesh(G.losa, m?.grande ? M.verde : M.lote);
    losa.receiveShadow = losa.castShadow = true;
    const borde = new X.Mesh(G.losa, propio(s.tono));
    borde.scale.set(1.06, .8, 1.06);
    grupo.add(borde, losa, quietos, gente);
    malla.add(grupo);
    const b = { borde, losa, todo: grupo, grupo: quietos, gente, publico: null, altura: m && altura(s) };
    if (m) deEjemplo(quietos, m); else if (s.lat != null) circulo(quietos, s);
    return b;
  }

  // ---------- la gente ----------
  /** Dónde se dibuja cada guarda: en su puesto si la maqueta lo sabe; si no, en la fila de afuera, nunca entre los edificios. */
  function lugares(s) {
    const m = MAQUETAS[s.maqueta], sabe = (g) => (g.aviso && m?.fueraDePuesto?.[g.puesto]) || m?.puestos[g.puesto], sueltos = s.guardas.filter((g) => !sabe(g));
    const paso = Math.min(3.4, 17.5 / Math.max(1, sueltos.length));
    return s.guardas.map((g) => sabe(g) ?? [(sueltos.indexOf(g) - (sueltos.length - 1) / 2) * paso, FILA]);
  }

  /** Alto de un guarda en su maqueta: a su escala, salvo que a esta distancia no se alcanzara a ver. */
  const altoGuarda = (s) => {
    const m = MAQUETAS[s.maqueta];
    // En la fila de afuera no hay escala que respetar: no es parte del mapa.
    return !m || !m.grande ? 1 : Math.min(1, Math.max(GUARDA_M * m.grande / 3, GUARDA_PX / ojo.esc));
  };
  let escalados = 0;
  function escalar() {
    if (!datos || Math.abs(ojo.esc / escalados - 1) < .02) return;
    escalados = ojo.esc;
    for (const s of datos.sitios) {
      const b = base.get(s.id);
      for (const f of b?.figuras ?? []) f.scale.setScalar(altoGuarda(s) / 2.65);
      const k = MAQUETAS[s.maqueta]?.grande;
      for (const h of b?.aEscala ?? []) h.scale.setScalar(k * Math.max(1, ((ojo.d / k) / 62) * .55));
    }
    R.shadowMap.needsUpdate = true;
  }
  /** El recorrido del puesto del guarda elegido. Solo lo sabe el ejemplo. */
  const ronda = (s) => {
    const g = s && datos.elegido === s.id && s.guardas.find((q) => q.id === datos.guarda);
    return g ? MAQUETAS[s.maqueta]?.rondas?.[g.puesto] && { ...MAQUETAS[s.maqueta].rondas[g.puesto], color: g.color } : null;
  };

  function ponerGente(s, b, d = ojo.d) {
    vaciar(b.gente);
    b.lugares = lugares(s);
    b.fila = b.lugares.some((l) => l[1] === FILA);
    b.figuras = [];
    b.aEscala = [];
    const m = MAQUETAS[s.maqueta], k = m?.grande ?? 1, aqui = datos.elegido === s.id;
    // Desde arriba no hay altos: cada cosa va encima de la anterior, como en un plano.
    const capa = (n, y) => (arriba ? 18 + n : y);
    if (b.fila) {
      const anden = new X.Mesh(G.cubo, M.lote);
      anden.scale.set(19, .7, 2.6);
      anden.position.set(0, SUELO - .3, FILA);
      anden.castShadow = anden.receiveShadow = true;
      b.gente.add(anden);
    }
    s.guardas.forEach((g, i) => {
      const [x, z] = b.lugares[i], f = new X.Group(), a = g.aviso, tono = a?.tono ?? (m ? PUESTO_OK : '#ffffff');
      const brilla = { emissive: tono, emissiveIntensity: a ? .5 : m ? .15 : 0 };
      const disco = new X.Mesh(G.disco, propio(tono, brilla)), cuerpo = new X.Mesh(G.cuerpo, propio(g.color)), cabeza = new X.Mesh(G.cabeza, M.piel);
      disco.scale.set(a ? 2.65 : 1.33, a ? 2.65 : 1, a ? 2.65 : 1.33);
      cuerpo.position.y = 1.05;
      cabeza.position.y = 2.25;
      cuerpo.castShadow = cabeza.castShadow = true;
      const aroPlano = new X.Mesh(G.disco, liso(m ? tono : a ? tono : '#ffffff')), centro = new X.Mesh(G.disco, liso(g.color));
      aroPlano.scale.set(a ? 3.34 : 1.79, 1, a ? 3.34 : 1.79);
      centro.scale.set(a ? 2.19 : .98, 1, a ? 2.19 : .98);
      centro.position.y = .5;
      f.add(solo(disco, 'lado'), solo(cuerpo, 'lado'), solo(cabeza, 'lado'), solo(aroPlano, 'plano'), solo(centro, 'plano'));
      if (a) {
        const anillo = new X.Mesh(G.anillo, disco.material), haz = new X.Mesh(G.haz, liso(tono, { transparent: true, opacity: .3, depthWrite: false }));
        anillo.scale.setScalar(2.65);
        haz.scale.set(2.65, (aqui ? 5 : 12) * 2.65, 2.65);
        f.add(solo(anillo, 'lado'), solo(haz, 'lado'));
      }
      f.position.set(x, capa(5, SUELO + .12 * k), z);
      b.gente.add(f);
      b.figuras.push(f);
    });
    ponerMarcas(s, b, aqui, capa);
    if (aqui && m?.aro) {
      const [puesto, x, z] = m.aro, g = s.guardas.find((q) => q.puesto === puesto);
      if (g) {
        const tinta = (opacity) => liso(g.color, { transparent: true, opacity, depthWrite: false }), a = new X.Group();
        if (arriba) for (let q = 0; q < 5.5; q++) a.add(new X.Mesh(suya(new X.RingGeometry(.53, .71, 8, 1, (q * .7) / .62, .4 / .62).rotateX(-Math.PI / 2)), tinta(.9)));
        else a.add(new X.Mesh(G.aro, tinta(.9)));
        a.position.set(x, capa(2, .97), z);
        if (datos.guarda === g.id) { // el error normal del GPS
          const [px, pz] = b.lugares[s.guardas.indexOf(g)], e = new X.Mesh(suya(new X.CircleGeometry(2.6, 48).rotateX(-Math.PI / 2)), tinta(.2));
          e.position.set(px, capa(1, .97), pz);
          b.gente.add(e);
        }
        b.gente.add(a);
      }
    }
    if (aqui && m && datos.ciegos) repetir(b.gente, G.cubo, liso(TINTES.piel, { transparent: true, opacity: .42, depthWrite: false }), puntosCiegos(m).map(([x, z, g, l, w]) => [[x, capa(1, SUELO + .18 * k), z], [l, .02 * k, w], g])).castShadow = false;
    const r = ronda(s);
    if (r) {
      const lod = Math.max(1, (d / k / 62) * .55), puntos = [], paso = m.grande ? 1.1 * lod * k : .7, t = m.grande ? (.26 / .161) * lod * k : arriba ? .7 : 1;
      let falta = paso;
      for (let i = 1; i < r.camino.length; i++) {
        const [a, c] = r.camino[i - 1], [d, e] = r.camino[i], l = Math.hypot(d - a, e - c);
        for (; falta < l; falta += paso) puntos.push([[a + ((d - a) * falta) / l, capa(4, SUELO + .2 * k), c + ((e - c) * falta) / l], [t, 1, t]]);
        falta -= l;
      }
      if (puntos.length) repetir(b.gente, G.punto, liso(r.color), puntos).castShadow = false;
    }
    // Sin maqueta propia no hay figura que marque el puesto con el problema: el borde de la base lleva el color, aunque su
    // letrero quede detrás de otro.
    b.borde.visible = !!s.tinta && !m;
    for (const q of [b.borde.material, b.borde.userData.deLado]) q?.color.set(s.tono);
    b.losa.visible = !(m?.grande && aqui);
    b.grupo.children.forEach((c) => { if (c.userData.soloAbierto) c.visible = aqui; if (c.name === 'radio') c.material.color.set(s.tono); });
  }

  /** Desde arriba es un plano: colores parejos, sin sombras ni techos. */
  const parejos = new Map();
  function aplanar() {
    malla.background.set(arriba ? FONDO_PLANO : FONDO);
    malla.traverse((o) => {
      if (o.userData.solo) o.visible = (o.userData.solo === 'plano') === arriba;
      if (!o.isMesh || !o.visible || o.material.isMeshBasicMaterial === arriba) return;
      if (arriba) {
        const c = o.material, k = c.uuid;
        if (!parejos.has(k)) parejos.set(k, new X.MeshBasicMaterial({ side: c.side }));
        parejos.get(k).color.copy(c.color);
        o.userData.deLado = c;
        o.material = parejos.get(k);
      } else if (o.userData.deLado) { o.material = o.userData.deLado; delete o.userData.deLado; }
    });
    suelo3d.visible = !arriba;
    suelo3d.position.y = grande() ? SUELO - GRUESO * grande() : 0; // el sitio grande va a ras del suelo, sin su base
  }

  // ---------- cámara ----------
  /** x, z y alto: el punto que se mira. d: cuánto se ve (el alto de la pantalla son `d * VISTA` unidades). */
  const ojo = { x: 0, z: 0, d: 200, alto: 1.5, az: .72, esc: 4 };
  let arriba = false, vuelo = 0, movido = false, clase = null, tope = 420, zona = 0;
  const ancho = () => Math.max(1, raiz.clientWidth), alto = () => Math.max(1, raiz.clientHeight);
  const quieto = matchMedia('(prefers-reduced-motion: reduce)');
  const elegido = () => datos?.sitios.find((s) => s.id === datos.elegido) ?? null;
  const grande = () => MAQUETAS[elegido()?.maqueta]?.grande ?? 0;
  const vistos = () => (elegido() ? [elegido()] : datos?.sitios ?? []);

  function apuntar() {
    const { x, z, d } = ojo, h = (d * VISTA) / 2, w = (h * ancho()) / alto(), D = 1300, az = arriba ? 0 : ojo.az, pol = arriba ? 0 : INCLINA;
    ojo.esc = alto() / (d * VISTA);
    Object.assign(camara, { left: -w, right: w, top: h, bottom: -h, near: 1, far: 2600 });
    camara.position.set(x + Math.sin(az) * Math.sin(pol) * D, Math.cos(pol) * D + ojo.alto, z + Math.cos(az) * Math.sin(pol) * D);
    camara.up.set(-Math.sin(az) * Math.cos(pol), Math.sin(pol), -Math.cos(az) * Math.cos(pol));
    camara.lookAt(x, ojo.alto, z);
    camara.updateProjectionMatrix();
    camara.updateMatrixWorld();
  }

  /** Lo que el título y los mandos dejan libre de la escena, en píxeles desde cada orilla. */
  const orillas = () => (datos.pc ? { arriba: 78, abajo: 68, lado: 70 } : { arriba: 70, abajo: 84, lado: 2 });
  /** En la computadora el ejemplo va como se armó a mano, con cada nombre sobre su sitio. */
  const aMano = () => datos.pc && datos.sitios.every((s) => MAQUETAS[s.maqueta]);
  const CAMPO = [24, 37]; // medio ancho y medio fondo de lo armado a mano
  /** Cuánto hay que alejarse para que quepa lo armado a mano, con sus letreros. */
  const cabe = ([a, b], az) => {
    const s = Math.abs(Math.sin(az)), c = Math.abs(Math.cos(az)), h = Math.max(200, alto()), libre = Math.max(80, ancho() + PANEL - 390) / (h - 90);
    return (Math.max((a * s + b * c) * .59 + 4.5, (a * c + b * s) / libre) / .2309) * (h / (h - 90));
  };

  const BORDE = 11.3, SEPARA = 8; // media base con su borde de color; píxeles entre un sitio y otro
  /** Cuánto ocupa un sitio en la pantalla alrededor de su centro, en unidades: a los lados, hacia arriba y hacia abajo. */
  function silueta(s, az) {
    const c = Math.cos(az), n = Math.sin(az), hondo = arriba ? 1 : Math.cos(INCLINA), sube = arriba ? 0 : Math.sin(INCLINA), m = BORDE * (c + n);
    const fila = lugares(s).some((l) => l[1] === FILA) ? (9.5 * n + (FILA + 1.4) * c) * hondo : 0;
    return { lado: m, arriba: m * hondo + (SUELO + Math.max(base.get(s.id).altura ?? 0, 2.6)) * sube, abajo: Math.max(m * hondo, fila) };
  }
  /**
   * Reparte los sitios en filas de la pantalla, cada uno con su nombre debajo, para que ni un nombre, ni el título, ni un botón
   * tape un sitio u otro nombre. Prueba cuántos van por fila y se queda con lo que los deja más grandes. Si son tantos que saldrían
   * diminutos, no los achica más: los primeros quedan a la vista y los demás se alcanzan arrastrando.
   */
  function repartir() {
    const az = arriba ? 0 : giroDe('t'), o = orillas(), W = ancho() - 2 * o.lado, H = alto() - o.arriba - o.abajo, n = datos.sitios.length;
    const figuras = datos.sitios.map((s) => silueta(s, az)), lado = Math.max(...figuras.map((f) => f.lado));
    medidor.replaceChildren(...datos.sitios.map(letreroDeSitio));
    medidor.classList.add('vm-angosto');
    const palabra = Math.max(...[...medidor.children].map((e) => e.offsetWidth)); // la palabra más larga no se parte
    medidor.classList.remove('vm-angosto');
    const por = (c) => {
      const celda = W / c, filas = [];
      raiz.style.setProperty('--vm-letrero', `${Math.min(220, Math.floor(celda - SEPARA))}px`);
      const altos = [...medidor.children].map((e) => e.offsetHeight);
      for (let i = 0; i < n; i += c) {
        const quienes = figuras.slice(i, i + c);
        filas.push({ desde: i, van: quienes.length, arriba: Math.max(...quienes.map((f) => f.arriba)), abajo: Math.max(...quienes.map((f) => f.abajo)), letrero: Math.max(...altos.slice(i, i + c)) + 4 + SEPARA });
      }
      const fijo = filas.reduce((t, f) => t + f.letrero, 0), suma = filas.reduce((t, f) => t + f.arriba + f.abajo, 0);
      return { c, celda, filas, fijo, suma, e: Math.min((celda - SEPARA) / (2 * lado), (H - fijo) / suma, 16) };
    };
    const MENOR = 48 / (2 * lado), tope = Math.max(1, Math.min(n, Math.floor(W / Math.max(84, palabra + SEPARA))));
    let r = por(1);
    for (let c = 2; c <= tope; c++) { const otro = por(c); if (otro.e > r.e) r = otro; }
    if (r.e < MENOR) { r = por(tope); r.e = MENOR; } else if (r.c !== tope) por(r.c); // el ancho de los letreros es el de lo elegido
    medidor.replaceChildren();
    const { e, celda, filas } = r, cos = Math.cos(az), sen = Math.sin(az), hondo = arriba ? 1 : Math.cos(INCLINA);
    /** De un punto de la pantalla, contado desde el centro de lo libre, a uno del suelo. */
    const suelo = (px, py) => { const a = px / e, b = py / e / hondo; return [a * cos + b * sen, b * cos - a * sen]; };
    let y = Math.max(0, (H - r.fijo - r.suma * e) / 2) - H / 2;
    for (const f of filas) {
      for (let i = 0; i < f.van; i++) {
        const [x, z] = suelo((i - (f.van - 1) / 2) * celda, y + f.arriba * e), s = datos.sitios[f.desde + i], b = base.get(s.id);
        b.todo.position.set(x, 0, z);
        b.pie = figuras[f.desde + i].abajo;
      }
      y += (f.arriba + f.abajo) * e + f.letrero;
    }
    const [x, z] = suelo(0, (o.abajo - o.arriba) / 2);
    todos = { x, z, alto: 0, d: alto() / (e * VISTA) };
  }
  let todos = null; // desde dónde se ven, ya repartidos

  /** La parte del sitio grande que hay que enseñar: [x, z, ancho, fondo], o [x, z, 0, 0, d]. Va en unidades de verdad, sin reducir. */
  function parte(s, m) {
    const g = s.guardas.find((q) => q.id === datos.guarda), k = m.grande, c = g ? null : m.marcas[datos.marca];
    if (g && m.rondas?.[g.puesto]) {
      const l = m.rondas[g.puesto].puntos, xs = l.map((q) => q[1] / k), zs = l.map((q) => q[2] / k);
      const a = Math.min(...xs), b = Math.max(...xs), e = Math.min(...zs), f = Math.max(...zs);
      return [(a + b) / 2, (e + f) / 2, b - a, f - e];
    }
    if (g) { const [x, z] = lugares(s)[s.guardas.indexOf(g)]; return [x / k, z / k, 0, 0, 48]; }
    if (!c) return null;
    const t = c.tipo === 'camara' ? c.alcance / k : 0;
    return [c.x / k + (Math.sin(c.mira) * t) / 2, c.z / k + (Math.cos(c.mira) * t) / 2, 0, 0, 64 + t * 2.8];
  }

  /** Dónde poner la cámara según lo que está elegido. */
  function meta() {
    const s = elegido(), pc = datos.pc, w = ancho(), h = alto(), asp = w / h, util = pc ? w - 20 : w;
    if (!s) {
      if (todos) return { ...todos };
      const d = arriba ? Math.max(CAMPO[1] * 2 + 14, (CAMPO[0] * 2 + 6) / (util / h)) / VISTA : cabe(CAMPO, ojo.az);
      return { x: 0, z: 0, alto: arriba ? 0 : 3.5, d };
    }
    const o = base.get(s.id).todo.position, m = MAQUETAS[s.maqueta], k = m?.grande;
    if (k) {
      const p = parte(s, m), va = (x, z, d) => ({ x: o.x + x * k, z: o.z + z * k, d: d * k, alto: SUELO });
      if (zona && !p) {
        const [, x, z, an, fo] = m.zonas[zona - 1];
        return va(x / k, z / k, Math.max((an / k + 14) / asp, arriba ? fo / k + 36 : (fo / k) * .66 + 22) / VISTA);
      }
      if (!p) return va(pc ? -7 : -1, 0, arriba ? Math.max(pc ? 360 : 425, 268 / (util / h)) / VISTA : pc ? Math.max(600, 690 / ((w - 80) / h)) : 620 / asp);
      if (p[4]) return va(p[0], p[1], p[4]);
      const a = (pc ? w - 80 : w) / h;
      return va(p[0], p[1], Math.max(arriba ? p[3] + 46 : p[3] * .62 + 34, (p[2] + (pc ? 34 : 64)) / a) / VISTA);
    }
    if (arriba) { const n = m ? (pc ? 24 : 29) : pc ? 36 : 34; return { x: o.x, z: o.z + (m ? (pc ? -1 : 0) : pc ? 4 : 1), // sin maqueta: con la fila de guardas y sus nombres
      alto: 0, d: Math.max(n, n / Math.min(1, ((pc ? w + PANEL : w) / h) * (pc ? .62 : 1))) / VISTA }; }
    const i = s.guardas.findIndex((g) => g.id === datos.guarda), g = s.guardas[i], q = g && m ? lugares(s)[i] : null;
    if (q && !m.rondas?.[g.puesto]) return { x: o.x + q[0], z: o.z + q[1], alto: 1.5, d: 34 * ajuste() ** .8 };
    if (!m) return { x: o.x, z: o.z + 1, alto: pc || !s.guardas.length ? 1.5 : -3, d: 70 * ajuste() }; // en el teléfono los nombres de la fila van debajo, y la base sube para dejarles lugar
    return { x: o.x, z: o.z, alto: 1.5, d: 62 * ajuste() };
  }
  /** Cuánto falta de ancho para que quepa una base: 1 si sobra. */
  const ajuste = () => Math.max(1, alto() / Math.max(120, datos.pc ? ancho() - 80 : ancho()));
  const topes = () => { const k = grande(); return k ? [13 * k, 1050 * k] : [13, elegido() ? 130 * ajuste() : tope]; };

  function ir(suave = true, fin = meta(), azFin = ojo.az) {
    const a = { ...ojo }, z = { ...fin, az: a.az + Math.atan2(Math.sin(azFin - a.az), Math.cos(azFin - a.az)) }, t0 = performance.now(), mio = ++vuelo;
    if (!suave || arriba || quieto.matches) { Object.assign(ojo, z); return pintar(); }
    const paso = (t) => {
      if (mio !== vuelo || quitado) return;
      const k = Math.min(1, Math.max(0, (t - t0) / 950)), e = 1 - (1 - k) ** 4;
      for (const c in z) ojo[c] = a[c] + (z[c] - a[c]) * e;
      pintar();
      if (k < 1) requestAnimationFrame(paso);
    };
    requestAnimationFrame(paso);
  }
  /** El giro de cada clase de vista: todos, uno, y el sitio grande. */
  const giroDe = (c) => (datos.pc ? .72 : { t: .2, s: .72, b: .12 }[c]);
  function encuadrar() {
    const antes = ojo.az;
    seMovio(false);
    zona = 0;
    ponerZonas();
    ojo.az = giroDe(clase); // el encuadre se mide ya con su giro
    const fin = meta();
    ojo.az = antes;
    ir(true, fin, giroDe(clase));
  }
  function seMovio(si) { movido = si; if (mandos.centrar) mandos.centrar.hidden = !si; }

  const dentroDe = (v, a, b) => Math.max(a, Math.min(b, v));
  function limitar(x, z, d) {
    const l = vistos().map((s) => base.get(s.id).todo.position), [min, max] = topes();
    return {
      x: dentroDe(x, Math.min(...l.map((p) => p.x)) - 13, Math.max(...l.map((p) => p.x)) + 13),
      z: dentroDe(z, Math.min(...l.map((p) => p.z)) - 14, Math.max(...l.map((p) => p.z)) + 14),
      d: dentroDe(d, min, max),
    };
  }
  function mover(x, z, d) {
    vuelo++;
    if (!vistos().length) return;
    seMovio(true);
    Object.assign(ojo, limitar(x, z, d));
    pintar();
  }
  /** Los botones + y −: con un guarda elegido, + se acerca a él. */
  function acercar(k) {
    if (!vistos().length) return;
    const s = elegido(), i = s?.guardas.findIndex((g) => g.id === datos.guarda) ?? -1;
    let { x, z } = ojo;
    if (k < 1 && i >= 0) { const b = base.get(s.id), q = b.lugares[i]; x = b.todo.position.x + q[0]; z = b.todo.position.z + q[1]; }
    seMovio(true);
    ir(true, { ...limitar(x, z, ojo.d * k), alto: ojo.alto });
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
  function cuadro() {
    apuntar();
    escalar();
    R.render(malla, camara);
    raiz.dataset.cuadros = ++dibujos;
    acomodar();
  }
  function pintar() {
    if (turno || quitado || !R) return;
    turno = requestAnimationFrame(() => { turno = 0; if (!quitado) cuadro(); });
  }
  function sombra() {
    const l = vistos().map((s) => base.get(s.id).todo.position);
    if (!l.length) return pintar();
    const xs = l.map((p) => p.x), zs = l.map((p) => p.z), x0 = Math.min(...xs), x1 = Math.max(...xs), z0 = Math.min(...zs), z1 = Math.max(...zs);
    const k = elegido() ? (base.get(elegido().id).fila ? 23 : 20) : Math.hypot(x1 - x0, z1 - z0) / 2 + 21, q = k / 38, x = (x0 + x1) / 2, z = (z0 + z1) / 2;
    sol.target.position.set(x, 0, z);
    sol.target.updateMatrixWorld();
    sol.position.set(x - 34 * q, 58 * q, z + 22 * q);
    Object.assign(sol.shadow.camera, { left: -k, right: k, top: k, bottom: -k, near: 1, far: 150 * q + 30 });
    sol.shadow.camera.updateProjectionMatrix();
    R.shadowMap.needsUpdate = true;
    pintar();
  }

  // ---------- letreros ----------
  /** De metros desde el centro a la maqueta. Nulo: queda fuera de ella, y la ficha lo dice. */
  const enBase = (s, en) => en && en.map((v) => v * porMetro(s));
  let rotulos = []; // { e, x, y, z, como, evita, sube }
  const altura = (s) => Math.max(3, ...(MAQUETAS[s.maqueta]?.cajas ?? []).map(([, , , , h, , y = 0]) => h + y));
  function letreroDeSitio(s) {
    const e = boton('vm-letrero vm-sitio', null, () => avisar('sitio', s.id));
    e.append(el('b', null, s.nombre), document.createTextNode(s.estado));
    if (s.tinta) llenar(e, s);
    e.setAttribute('aria-label', `${s.nombre}. ${s.estado}`);
    return e;
  }
  const llenar = (e, c) => { e.style.setProperty('--color', c.tono); e.style.setProperty('--tinta', c.tinta); e.classList.add('vm-lleno'); };
  function rotular() {
    const antes = document.activeElement?.dataset?.k;
    rotulos = [];
    const poner = (e, k, como, x, y, z, mas) => { e.dataset.k = k; rotulos.push({ e, como, x, y: arriba && como !== 'debajo' ? SUELO : y, z, ...mas }); };
    const uno = elegido();
    if (!uno) {
      for (const s of datos.sitios) {
        const b = base.get(s.id), p = b.todo.position, e = letreroDeSitio(s);
        if (todos) poner(e, `s${s.id}`, 'debajo', p.x, 0, p.z, { evita: true, pie: b.pie });
        else poner(e, `s${s.id}`, 'letrero', p.x, altura(s) > 12 ? 19 : 6, p.z);
      }
    } else {
      const b = base.get(uno.id), p = b.todo.position, m = MAQUETAS[uno.maqueta], k = m?.grande ?? 1, r = ronda(uno), g3 = (y) => SUELO + (y - SUELO) * k;
      uno.guardas.forEach((g, i) => {
        if (r && g.id !== datos.guarda) return;
        const e = boton('vm-letrero vm-guarda', null, () => avisar('guarda', g.id));
        if (g.aviso) { e.append(el('b', null, `${g.nombre}, ${g.puesto}`), document.createTextNode(g.aviso.texto)); llenar(e, g.aviso); } else {
          const punto = el('i');
          punto.style.background = g.color;
          e.append(el('b', null, g.puesto), punto, document.createTextNode(g.nombre));
        }
        e.setAttribute('aria-label', `${g.nombre}, ${g.puesto}${g.aviso ? `. ${g.aviso.texto}` : ''}`);
        e.setAttribute('aria-pressed', g.id === datos.guarda);
        poner(e, `g${g.id}`, 'letrero', p.x + b.lugares[i][0], g3(m ? (g.aviso ? 2.6 : 1.9) : SUELO), p.z + b.lugares[i][1], { evita: !m, de: m ? null : uno, sube: m?.grande ? 10 : 0 });
      });
      datos.lecturas.forEach((l, i) => {
        const q = enBase(uno, l.en);
        if (!q) return;
        const e = el('div', 'vm-lectura', l.hora);
        e.style.setProperty('--color', l.color);
        e.setAttribute('role', 'img');
        e.setAttribute('aria-label', l.texto);
        e.title = l.texto;
        poner(e, `l${i}`, 'lado', p.x + q[0], SUELO + .2, p.z + q[1], { evita: true });
      });
      // Los puntos del recorrido: los del guarda elegido en el ejemplo; en un sitio de verdad, los que la base tiene del sitio.
      const puntos = r ? r.puntos.map(([nombre, x, z]) => ({ nombre, c: [x, z] })) : datos.puntos.map((q) => ({ nombre: q.nombre, c: enBase(uno, q.en) }));
      puntos.forEach(({ nombre, c }, i) => {
        if (!c) return;
        const e = boton('vm-punto', `${i + 1}`, () => { abierta = abierta === `p${i}` ? null : `p${i}`; rotular(); });
        e.setAttribute('aria-label', `Punto ${i + 1}, ${nombre}`);
        e.title = nombre;
        poner(e, `p${i}`, 'centro', p.x + c[0], g3(1), p.z + c[1]);
        if (abierta === `p${i}`) globo(nombre, 'Punto del recorrido', p.x + c[0], g3(1), p.z + c[1]);
      });
      m?.marcas.forEach((c, i) => {
        const cam = c.tipo === 'camara', sel = datos.marca === i;
        if (r && !cam) return;
        const e = boton(cam ? 'vm-camara' : 'vm-puerta', cam ? null : m.grande ? c.nombre : MARCAS[c.tipo][0], () => avisar('marca', i));
        if (cam) e.append(icono('camara')); else e.style.background = MARCAS[c.tipo][1];
        e.setAttribute('aria-label', c.nombre);
        e.setAttribute('aria-pressed', sel);
        // De lejos, en el sitio grande, solo se leen las fases.
        const lejos = m.grande && !sel ? (!cam && i ? 330 : datos.pc ? Infinity : 520) * m.grande : Infinity;
        poner(e, `m${i}`, cam ? 'centro' : 'puerta', p.x + c.x, g3(cam ? 3.1 : .9), p.z + c.z, { lejos });
      });
    }
    function globo(titulo, detalle, x, y, z) {
      const e = el('div', 'vm-globo');
      e.append(el('b', null, titulo), el('span', null, detalle));
      poner(e, 'globo', 'letrero', x, y, z, { sube: 18 });
    }
    letreros.replaceChildren(...rotulos.map((r) => r.e));
    if (antes) rotulos.find((r) => r.e.dataset.k === antes)?.e.focus({ preventScroll: true });
    pintar();
  }

  /** Dice si un letrero pisaría la base de un sitio, tal como se ve ahora en la pantalla. */
  function enLosa(s) {
    const { x, z } = base.get(s.id).todo.position, m = MEDIA * 1.06;
    const l = [0, SUELO].flatMap((y) => [[-m, -m], [m, -m], [m, m], [-m, m]].map(([a, b]) => enPantalla(x + a, y, z + b)));
    // Dos figuras sin huecos no se tocan si algún lado las separa: los del letrero o los de la base.
    const lados = [[1, 0], [0, 1], ...[1, 3].map((i) => [l[i][1] - l[0][1], l[0][0] - l[i][0]])].map(([a, b]) => {
      const v = l.map((q) => q[0] * a + q[1] * b);
      return [a, b, Math.min(...v), Math.max(...v)];
    });
    return (x, y, w, h) => lados.every(([a, b, min, max]) => {
      const v = [[x, y], [x + w, y], [x, y + h], [x + w, y + h]].map((q) => q[0] * a + q[1] * b);
      return Math.min(...v) < max && Math.max(...v) > min;
    });
  }

  /** Pone cada letrero sobre lo suyo. En un sitio de verdad nadie sabe cuántos se encimarán: queda el que va primero. */
  function acomodar() {
    const W = ancho(), H = alto(), puestos = [], medidas = rotulos.map((r) => [r.e.offsetWidth, r.e.offsetHeight]), pc = datos.pc, chico = H < 130;
    letreros.hidden = titulo.hidden = chico;
    raiz.classList.toggle('vm-chico', chico);
    if (chico) return;
    const conRonda = !!ronda(elegido()), numeros = conRonda ? rotulos.filter((r) => r.como === 'centro' && r.e.className === 'vm-punto').map((r) => enPantalla(r.x, r.y, r.z)) : [];
    if (rotulos.some((r) => r.evita)) for (const q of ['.vm-mandos', '.vm-abajo', '.vm-cabeza', '.vm-credito']) { const c = raiz.querySelector(q); if (c) puestos.push([c.offsetLeft, c.offsetTop, c.offsetWidth, c.offsetHeight]); }
    const maqueta = rotulos.some((r) => r.de) && enLosa(elegido());
    // En la fila ningún nombre tapa la figura de otro, y el del guarda elegido va primero.
    const deFila = rotulos.filter((r) => r.de), pies = deFila.map((r) => { const [x, y] = enPantalla(r.x, SUELO + altoGuarda(r.de) / 2, r.z); return [x - 11, y - 11, 22, 22]; });
    const turnoDe = (r) => (!r.evita ? 0 : r.e.getAttribute('aria-pressed') === 'true' ? 1 : 2);
    const orden = rotulos.map((_, i) => i).sort((a, b) => turnoDe(rotulos[a]) - turnoDe(rotulos[b]));
    for (const i of orden) {
      const r = rotulos[i], [w, h] = medidas[i], [px, y0] = enPantalla(r.x, r.y + (r.de && !arriba ? altoGuarda(r.de) * 1.15 : 0), r.z), py = y0 - (r.sube ?? 0);
      const fuera = r.como !== 'debajo' && (px < -6 || px > W + 6 || py < -6 || py > H + 20 || ojo.d > (r.lejos ?? Infinity));
      const ajusta = ([x, y]) => [dentroDe(x, 8, Math.max(8, W - w - 8)), dentroDe(y, pc ? 66 : 58, H - h - (pc ? 64 : 8))];
      const choca = ([x, y], con) => con.some(([a, b, c, d]) => x < a + c + 2 && x + w + 2 > a && y < b + d + 2 && y + h + 2 > b);
      let sitios;
      if (r.como === 'centro') sitios = [[px - w / 2, py - h / 2]];
      else if (r.como === 'debajo') sitios = [[px - w / 2, py + r.pie * ojo.esc + 4]];
      else if (r.como === 'puerta') sitios = [[dentroDe(px - w / 2, 4, W - w - 4), py + 10]];
      else if (r.como === 'lado') sitios = [[px + 20, py - h / 2], [px - w - 20, py - h / 2]].map(ajusta); // al lado del número de su punto
      else {
        let y = py - h;
        // El nombre del guarda no tapa los números de su recorrido.
        for (const o of numeros.length && r.e.classList.contains('vm-guarda') ? [0, -16, -32, -48, -64, -80, -100, h + 34, h + 54, h + 74] : [0]) {
          y = py - h + o;
          if (!numeros.some((q) => Math.abs(q[0] - px) < w / 2 + 15 && q[1] > y - 15 && q[1] < y + h + 15)) break;
        }
        sitios = [[px - w / 2, y]];
        if (r.de) sitios.push([px + 14, py - h / 2 + 10], [px - w - 14, py - h / 2 + 10], ...[0, 1, 2].flatMap((n) => [0, w / 2 + 4, -w / 2 - 4].map((a) => [px - w / 2 + a, py + 34 + n * (h + 6)])));
        sitios = sitios.map(ajusta);
        // El nombre de la fila nunca va encima del mapa del sitio: se leería como su lugar. Si no cabe, queda su figura y la lista.
        if (r.de) sitios = sitios.filter((q) => !maqueta(...q, w, h) && !choca(q, pies));
      }
      if (r.como === 'debajo') sitios = sitios.filter(([x, y]) => x >= 0 && y >= 0 && x + w <= W && y + h <= H); // entero o nada: su base se sigue tocando
      const donde = r.evita ? sitios.find((p) => !choca(p, puestos)) : sitios[0];
      const [x, y] = donde ?? [px, py];
      r.e.style.visibility = fuera || !donde ? 'hidden' : 'visible';
      r.e.style.transform = `translate(${Math.round(x)}px, ${Math.round(y)}px)`;
      if (!fuera && donde) puestos.push([x, y, w, h]);
    }
  }

  let dicho = '';
  /** Lo que hay que saber del mapa se lee en la ficha: encima de la escena taparía los sitios. */
  function notas() {
    const s = elegido(), b = s && base.get(s.id), deCalle = vistos().filter(delMapa), van = (cual) => deCalle.filter((q) => base.get(q.id).publico === cual).length;
    const caidos = van('caido'), publicos = van('listo') + van('vacio') > 0;
    credito.hidden = !publicos;
    const deTodos = () => [
      publicos && NOTA_PUBLICO,
      caidos && `${CAIDO} de ${caidos} de ${deCalle.length} ${deCalle.length === 1 ? 'sitio' : 'sitios'}. ${OTRA_VEZ}`,
      deCalle.length > JUNTOS && `Los edificios de los demás sitios (${deCalle.length - JUNTOS}) salen al abrir cada uno.`,
    ].filter(Boolean).join(' ');
    const dice = [s ? { listo: NOTA_PUBLICO, vacio: NOTA_VACIO, caido: NOTA_CAIDO }[b.publico] : deTodos(), b?.fila && datos.textoFila].filter(Boolean).join(' ');
    if (dice !== dicho) avisar('nota', dicho = dice);
  }

  /** Vuelve a repartir y a encuadrar todos los sitios, sin vuelo: cambió lo que ocupa uno, la letra o cómo se miran. */
  function recolocar() {
    acomodarBases();
    rotular();
    ir(false);
  }

  // ---------- mandos y gestos ----------
  const mandos = {};
  function ponerMandos() {
    const c = el('div', 'vm-mandos'), abajo = el('div', 'vm-abajo');
    const deIcono = (en, cual, nombre, hacer) => {
      const b = boton('vm-icono', null, hacer);
      b.append(icono(cual));
      b.setAttribute('aria-label', nombre);
      en.append(b);
      return b;
    };
    mandos.centrar = deIcono(c, 'centrar', 'Volver a encuadrar', () => encuadrar());
    mandos.centrar.hidden = true;
    deIcono(c, 'mas', 'Acercar', () => acercar(.6));
    deIcono(c, 'menos', 'Alejar', () => acercar(1.65));
    mandos.completo = deIcono(c, 'completo', 'Ver el mapa completo', () => avisar('completo', !datos?.completo));
    mandos.ciegos = boton('vm-ciegos', null, () => avisar('ciegos', false));
    mandos.ciegos.append(el('i'), document.createTextNode('Punto ciego. Quitar'));
    mandos.plano = boton('vm-plano', 'Ver plano', () => {
      arriba = !arriba;
      avisar('plano', arriba);
      if (!datos) return;
      acomodarBases();
      for (const s of datos.sitios) ponerGente(s, base.get(s.id));
      aplanar();
      ponerPlano();
      escalados = 0;
      rotular();
      sombra();
      if (movido && elegido()) { ojo.alto = arriba ? 0 : meta().alto; pintar(); } else { seMovio(false); ir(false); }
    });
    const giro = (cual, nombre, g) => deIcono(abajo, cual, nombre, () => { if (datos) { seMovio(true); ir(true, { x: ojo.x, z: ojo.z, d: ojo.d, alto: ojo.alto }, ojo.az + g); } });
    const fila = el('div', 'vm-dos');
    fila.append(mandos.plano);
    mandos.giros = [giro('izquierda', 'Girar a la izquierda', .6), giro('derecha', 'Girar a la derecha', -.6)];
    fila.append(...mandos.giros);
    abajo.append(mandos.ciegos, fila);
    raiz.append(c, abajo);
  }
  function ponerPlano() {
    mandos.plano.textContent = arriba ? 'Ver en 3D' : 'Ver plano';
    raiz.classList.toggle('vm-desde-arriba', arriba);
  }
  /** En el teléfono, el sitio grande se recorre por zonas. */
  function ponerZonas() {
    const m = MAQUETAS[elegido()?.maqueta], hay = !datos.pc && !!m?.zonas, activa = zona && (datos.guarda != null || datos.marca != null || movido) ? -1 : zona;
    chips.hidden = !hay;
    raiz.classList.toggle('vm-con-zonas', hay);
    if (!hay) return;
    chips.replaceChildren(...['Todo', ...m.zonas.map((z) => z[0])].map((t, i) => {
      const b = boton('', t, () => {
        zona = i;
        seMovio(false);
        avisar('zona', i); // cierra lo abierto y baja la ficha
        ir();
        ponerZonas();
      });
      b.setAttribute('aria-pressed', i === activa);
      return b;
    }));
  }

  function gestos() {
    const dedos = new Map();
    let arrastra = false, varios = false, giro = 0, gira = false;
    const en = (e) => { const b = raiz.getBoundingClientRect(); return [e.clientX - b.left, e.clientY - b.top]; };
    const llevar = (a, z) => mover(ojo.x + a[0] - z[0], ojo.z + a[1] - z[1], ojo.d);
    raiz.addEventListener('pointerdown', (e) => {
      if (e.isPrimary) { dedos.clear(); arrastra = varios = false; }
      if (e.target.closest('.vm-mandos, .vm-abajo, .vm-zonas') || (e.button && e.button !== 2)) return;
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
        if (p[4] === 2) { if (!arriba) ojo.az -= (x - p[0]) * .008; mover(ojo.x, ojo.z, ojo.d); } else llevar(suelo(p[0], p[1]), suelo(x, y));
        p[0] = x; p[1] = y;
        return;
      }
      const o = [...dedos.values()].find((q) => q !== p), d0 = Math.hypot(p[0] - o[0], p[1] - o[1]) || 1, d1 = Math.hypot(x - o[0], y - o[1]) || 1;
      const antes = suelo((p[0] + o[0]) / 2, (p[1] + o[1]) / 2);
      let dw = Math.atan2(y - o[1], x - o[0]) - Math.atan2(p[1] - o[1], p[0] - o[0]);
      dw = Math.atan2(Math.sin(dw), Math.cos(dw));
      p[0] = x; p[1] = y;
      if (!arriba) { if (gira) ojo.az += dw; else if (Math.abs(giro += dw) > DEDOS_GIRO) gira = true; }
      mover(ojo.x, ojo.z, (ojo.d * d0) / d1);
      llevar(antes, suelo((x + o[0]) / 2, (y + o[1]) / 2));
    });
    const soltar = (e) => { if (dedos.delete(e.pointerId) && arrastra) ponerZonas(); };
    raiz.addEventListener('pointerup', soltar);
    raiz.addEventListener('pointercancel', soltar);
    raiz.addEventListener('contextmenu', (e) => e.preventDefault());
    raiz.addEventListener('wheel', (e) => {
      e.preventDefault();
      const a = suelo(...en(e));
      mover(ojo.x, ojo.z, ojo.d * Math.exp(Math.max(-120, Math.min(120, e.deltaY)) * .0022));
      llevar(a, suelo(...en(e)));
    }, { passive: false });
    // Dos toques seguidos acercan.
    raiz.addEventListener('dblclick', (e) => {
      if (e.target.closest('button') || !elegido()) return;
      const a = suelo(...en(e));
      seMovio(true);
      ir(true, { ...limitar((a[0] + ojo.x) / 2, (a[1] + ojo.z) / 2, ojo.d / 2), alto: ojo.alto });
    });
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
    const uno = elegido();
    if (uno) {
      const b = base.get(uno.id), p = b.todo.position;
      let mejor = null, cerca = 34;
      uno.guardas.forEach((g, i) => {
        const [x, y] = enPantalla(p.x + b.lugares[i][0], SUELO + altoGuarda(uno) / 2, p.z + b.lugares[i][1]), d = Math.hypot(x - px, y - py);
        if (d < cerca) { cerca = d; mejor = g; }
      });
      if (mejor) avisar('guarda', mejor.id);
      else if (abierta) { abierta = null; rotular(); }
      return;
    }
    const [x, z] = suelo(px, py), s = datos.sitios.find((q) => { const p = base.get(q.id).todo.position; return Math.abs(x - p.x) < 11 && Math.abs(z - p.z) < 11; });
    if (s) avisar('sitio', s.id);
  }

  // ---------- lo que llega ----------
  function acomodarBases() {
    if (!datos.sitios.length) return;
    const uno = elegido() && base.get(elegido().id).todo.position, antes = uno?.clone();
    todos = null;
    if (aMano()) for (const s of datos.sitios) { const [x, z] = MAQUETAS[s.maqueta].en; base.get(s.id).todo.position.set(x, 0, z); } else repartir();
    if (uno) { ojo.x += uno.x - antes.x; ojo.z += uno.z - antes.z; } // lo que se está mirando no se mueve de su lugar
    // Repartidos, no se alejan más: los nombres no se achican y se encimarían.
    tope = todos ? todos.d : Math.max(420, cabe(CAMPO, giroDe('t')) * 1.6);
  }

  function actualizar() {
    if (!R || !datos) return;
    const nuevo = datos.encuadre !== encuadre, firma = (s) => [s.maqueta, s.lat, s.lng, s.radio].join();
    if (nuevo) tanda++;
    raiz.classList.toggle('vm-completo', datos.completo);
    raiz.classList.toggle('vm-pc', datos.pc);
    raiz.classList.toggle('vm-a-mano', aMano());
    // En el teléfono la ficha monta 18 px sobre la escena. Si sube más de la mitad la tapa, pero no la vuelve a encuadrar.
    raiz.style.height = datos.pc ? '' : `max(100% + 18px, ${datos.fondo + 18}px)`;
    for (const [id, b] of base) {
      const s = datos.sitios.find((q) => q.id === id);
      if (nuevo || !s || b.firma !== firma(s)) { vaciar(b.todo); malla.remove(b.todo); base.delete(id); }
    }
    for (const s of datos.sitios) if (!base.has(s.id)) base.set(s.id, Object.assign(levantarMaqueta(s), { firma: firma(s) }));
    acomodarBases();
    const uno = elegido(), hay = uno?.guardas.some((g) => g.id === datos.guarda), mira = uno && `${uno.id}|${hay ? datos.guarda : ''}|${grande() && datos.marca != null ? datos.marca : ''}`;
    const otraClase = grande() ? 'b' : uno ? 's' : 't', cambio = mira !== foco, giro = otraClase !== clase || nuevo ? giroDe(otraClase) : ojo.az;
    if (cambio || nuevo) { abierta = null; seMovio(false); if (hay || datos.marca != null || otraClase !== 'b') zona = 0; }
    clase = otraClase;
    const antes = ojo.az;
    ojo.az = giro; // el encuadre se mide ya con su giro
    const fin = datos.sitios.length ? meta() : { x: 0, z: 0, d: 200, alto: 1.5 };
    ojo.az = antes;
    for (const s of datos.sitios) {
      const b = base.get(s.id);
      ponerGente(s, b, fin.d);
      b.todo.visible = !uno || uno === s;
    }
    aplanar();
    for (const s of vistos().filter(delMapa).slice(0, JUNTOS)) dePublico(base.get(s.id), s, uno && !foco?.startsWith(`${uno.id}|`));
    titulo.firstChild.textContent = datos.titulo;
    titulo.lastChild.textContent = datos.subtitulo;
    hoja.classList.toggle('vm-al-lado', datos.pc);
    mandos.completo.setAttribute('aria-label', datos.completo ? 'Salir del mapa completo' : 'Ver el mapa completo');
    mandos.completo.setAttribute('aria-pressed', datos.completo);
    mandos.completo.replaceChildren(icono(datos.completo ? 'salir' : 'completo'));
    mandos.ciegos.hidden = !(uno && MAQUETAS[uno.maqueta] && datos.ciegos);
    ponerZonas();
    escalados = 0;
    rotular();
    notas();
    sombra();
    if (nuevo || cambio) ir(!nuevo, fin, giro);
    encuadre = datos.encuadre;
    foco = mira;
  }

  const letra = () => (datos && !elegido() && !movido ? recolocar() : pintar());
  const medir = new ResizeObserver(() => {
    if (!R || quitado || !raiz.clientWidth || !raiz.clientHeight) return;
    R.setSize(ancho(), alto(), false);
    if (!datos) return;
    acomodarBases();
    rotular();
    if (!movido) ir(false);
    // Aquí mismo: esperar al siguiente cuadro dejaría un parpadeo vacío mientras el panel sube.
    cuadro();
  });

  function quitar() {
    if (quitado) return;
    quitado = true;
    cancelAnimationFrame(turno);
    medir.disconnect();
    document.fonts.removeEventListener('loadingdone', letra);
    for (const b of base.values()) vaciar(b.todo);
    base.clear();
    for (const x of [...Object.values(M), ...Object.values(G), ...parejos.values()]) x.dispose();
    R?.dispose();
    R?.forceContextLoss();
    raiz.remove();
    hoja.remove();
  }

  function abrir() {
    const lienzo = document.createElement('canvas');
    const gl = lienzo.getContext('webgl2', { antialias: true, powerPreference: 'low-power' });
    if (!gl) return caer();
    lienzo.setAttribute('aria-hidden', 'true');
    lienzo.addEventListener('webglcontextlost', (e) => { e.preventDefault(); caer('se perdió el 3D'); });
    const cabeza = el('div', 'vm-cabeza');
    cabeza.append(titulo);
    raiz.append(lienzo, letreros, medidor, cabeza, chips, credito);
    caja.style.position = 'relative';
    caja.style.overflow = 'hidden';
    caja.append(raiz, hoja);
    R = new X.WebGLRenderer({ canvas: lienzo, context: gl });
    R.setPixelRatio(Math.min(devicePixelRatio || 1, 1.75));
    R.shadowMap.enabled = true;
    R.shadowMap.type = X.PCFSoftShadowMap;
    R.shadowMap.autoUpdate = false;
    piezas();
    malla = new X.Scene();
    malla.background = new X.Color(FONDO);
    camara = new X.OrthographicCamera();
    sol = new X.DirectionalLight('#fff', 2.3);
    sol.castShadow = true;
    sol.shadow.mapSize.set(2048, 2048);
    Object.assign(sol.shadow, { bias: -.0006, normalBias: .05, radius: 4 });
    suelo3d = new X.Mesh(new X.PlaneGeometry(5000, 5000).rotateX(-Math.PI / 2), M.piso);
    suelo3d.receiveShadow = true;
    malla.add(new X.HemisphereLight('#fff', '#8a96a3', 2.1), sol, sol.target, suelo3d);
    ponerMandos();
    gestos();
    R.setSize(ancho(), alto(), false);
    medir.observe(raiz);
    document.fonts.addEventListener('loadingdone', letra); // con su letra cada letrero mide otra cosa: se vuelven a acomodar
    actualizar();
  }

  queueMicrotask(() => { try { abrir(); } catch (e) { caer(e); } });

  return {
    datos(json) { datos = JSON.parse(json); try { actualizar(); } catch (e) { caer(e); } },
    quitar,
  };
}
