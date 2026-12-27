// La escena 3D de la vista de prueba (docs/disenos/vista-en-maquetas.md y vista-sitios-modelados.md). Recibe datos ya resueltos por
// `lib/vista/vista_mapa.dart` y devuelve toques: no consulta al servidor ni decide colores, palabras o quién está. Todo texto
// entra con textContent, nunca como HTML.
import * as X from './three/three.module.min.js';
import { SUELO, abanico, construir, loQueVen, miraDe, pasos, preparar, rumboDe, sinModelo, vigilancia } from './modelo.js';
import { plano } from './plano_publico.js';

const MEDIA = 10; // media base
const PLACA = [10.6, 10.6]; // la losa de una base
const INCLINA = .94;
const FILA = 13.1; // delante de la base: ahí se forman los guardas de los que no se sabe el punto
const FIGURA = 2.65; // alto de la figura de un guarda, como está dibujada
const DEDOS_GIRO = .14; // radianes: menos que esto es un temblor, no un giro
const JUNTOS = 40; // de cuántos sitios se piden los edificios al verlos todos; los demás, al abrirlos
const PANEL = 350; // en PC, lo que ocupa la ficha a la derecha: el encuadre cuenta con ella
const VISTA = .4618; // alto que se ve, por cada unidad de distancia

const TINTES = {
  piso: '#d3d9de', lote: '#f1f3f5', via: '#c2c9d0', muro: '#dfe4e8', pared: '#fbfcfd', techo: '#8e99a5', casa: '#ffffff', casa2: '#b7c0c9',
  hueco: '#5b6672', cancha: '#d5dce2', linea: '#ffffff', arbol: '#a9bab1', verde: '#cfdcd3', agua: '#8fc1dc', piel: '#20262c', lote2: '#e4e9ed',
  azul: '#2468d8', azul2: '#174fae', claro: '#7db4ee', lamina: '#e6eaee', block: '#bcc3ca', orilla: '#ffffff', cemento: '#fbfbf9', porton: '#20507f',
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

const FLECHA = [[0, 1.8], [1.05, .45], [.42, .45], [.42, -1.6], [-.42, -1.6], [-.42, .45], [-1.05, .45]];
const RUMBO = [[0, 2.1], [1.5, -.4], [.55, -.4], [.55, -1.9], [-.55, -1.9], [-.55, -.4], [-1.5, -.4]];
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

/** `avisar(qué, valor)`: 'nota' texto, 'sitio' id, 'guarda' id, 'marca' id, 'completo' y 'plano' sí o no, 'ciegos' no, 'zona' número,
 * 'vigila' [id del sitio, % con cámara, % solo ronda, % nada], 'ven' [id del sitio, y por cámara: su id, los puestos y las entradas
 * que ve], 'sinModelo' id del sitio que no se pudo dibujar. Editando, en metros al este y al sur del centro del sitio: 'ponerPunto'
 * [este, sur], 'moverPunto' [id, este, sur], 'punto' id, 'esquina' id; y 'girarMarca' [id, grados desde el norte, hasta cuántos metros ve]. */
export function crear(caja, avisar, alFallar) {
  const raiz = el('div', 'vm');
  const letreros = el('div', 'vm-letreros'), credito = el('div', 'vm-credito', CREDITO);
  const titulo = el('div', 'vm-titulo'), chips = el('div', 'vm-zonas'), leyenda = el('div', 'vm-leyenda');
  leyenda.hidden = true;
  titulo.append(el('strong'), el('span'));
  chips.setAttribute('role', 'group');
  chips.setAttribute('aria-label', 'Ir a');
  chips.hidden = true;
  credito.hidden = true;
  const hoja = el('div', 'vm-hoja'), medidor = el('div', 'vm-medidor');
  medidor.setAttribute('aria-hidden', 'true');
  medidor.inert = true;
  let datos, encuadre, foco, ubicado = false, quitado = false, R, malla, camara, sol, suelo3d, abierta = null;
  const base = new Map(); // id del sitio → { grupo, x, z, publico }
  const modelos = new Map(); // id del sitio → su modelo, ya en unidades de la escena
  let antesDeTrazar = null; // cómo se veía al empezar a dibujar el contorno
  let dibujos = 0, turno = 0, tanda = 0, versiones = 0;
  /** El modelo de un sitio, si tiene. */
  const mod = (s) => (s?.modelo && modelos.get(s.id)) || null;
  /** Lo que se avisa sin que nadie toque: sale después de recibir los datos, no en medio. */
  const contar = (que, valor) => queueMicrotask(() => { if (!quitado) avisar(que, valor); });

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
    G.cuerpo = new X.CapsuleGeometry(.46, .95, 6, 16);
    G.cabeza = new X.SphereGeometry(.4, 20, 14);
    G.disco = new X.CylinderGeometry(1.15, 1.15, .14, 40);
    G.anillo = new X.TorusGeometry(1.35, .2, 12, 48).rotateX(Math.PI / 2);
    G.haz = new X.CylinderGeometry(1.15, 1.15, 1, 40, 1, true).translate(0, .5, 0);
    G.punto = new X.CircleGeometry(1, 14).rotateX(-Math.PI / 2);
    G.poste = new X.CylinderGeometry(.035, .05, 2.2, 10);
    G.flecha = plana(FLECHA);
    G.doble = plana(DOBLE);
    G.rumbo = plana(RUMBO);
    G.losa = placa(...PLACA);
  }
  /** Una base de esquinas redondas: medio ancho y medio fondo. */
  function placa(a, b) {
    const c = 1.4, s = new X.Shape();
    s.moveTo(-a + c, -b); s.lineTo(a - c, -b); s.quadraticCurveTo(a, -b, a, -b + c); s.lineTo(a, b - c); s.quadraticCurveTo(a, b, a - c, b);
    s.lineTo(-a + c, b); s.quadraticCurveTo(-a, b, -a, b - c); s.lineTo(-a, -b + c); s.quadraticCurveTo(-a, -b, -a + c, -b);
    return new X.ExtrudeGeometry(s, { depth: .7, bevelEnabled: true, bevelSize: .12, bevelThickness: .12, bevelSegments: 2 }).rotateX(-Math.PI / 2);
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

  /** Con qué se mide y se dibuja lo que ven las cámaras: su modelo, o la maqueta sin edificios. */
  const lugarDe = (s) => mod(s) ?? sinModelo(porMetro(s));
  let llevada = null; // la marca que se está arrastrando o girando, o la esquina, como va: { id, x, z, mira, alcance }
  /** Las entradas y cámaras del sitio abierto, en la escena. */
  function marcasDe(s) {
    const m = lugarDe(s);
    return datos.marcas.map((q) => {
      const [x, z] = enEscena(s, q.en), c = { id: q.id, tipo: q.tipo, nombre: q.nombre, x, z, mira: miraDe(m, q.rumbo), alcance: q.alcance && q.alcance * m.porMetro };
      return llevada?.id === c.id ? { ...c, ...llevada } : c;
    });
  }
  /** La que está elegida para verla, o para editarla. */
  const marcaElegida = () => (datos.editando?.marcas ? datos.editando.elegido : datos.marca);
  /** A dónde apunta lo que se dibuja: la flecha de una salida va al revés de su puerta. */
  const punta = (c) => (c.tipo === 'salida' ? c.mira + Math.PI : c.mira);

  let contado = ''; // de qué sitio, con qué marcas, es lo último que se contó
  /** Qué ven las cámaras y qué queda sin nadie: otra vez solo si cambió una marca, el sitio o su modelo. */
  function contarLoQueVen(s) {
    const de = s ? JSON.stringify([datos.encuadre, s.id, mod(s)?.version, s.alcance, datos.marcas]) : '', b = s && base.get(s.id);
    if (de === contado && (!s || b.contado === de)) return;
    contado = de;
    if (!s) return;
    b.contado = de;
    const m = lugarDe(s), marcas = marcasDe(s);
    b.vigila = vigilancia(m, marcas);
    if (b.vigila) contar('vigila', [s.id, ...b.vigila.partes]);
    contar('ven', [s.id, ...loQueVen(m, marcas)]);
  }

  /** Entradas y cámaras, con el sitio abierto: entre todos no se leerían. */
  function ponerMarcas(s, b) {
    const m = lugarDe(s), capa = (n, y) => (arriba ? 18 + n : y);
    vaciar(b.marcas);
    b.aEscala = [];
    marcasDe(s).forEach((c) => {
      const h = new X.Group(), sel = marcaElegida() === c.id, camara = c.tipo === 'camara';
      h.position.set(c.x, camara ? SUELO : capa(3, SUELO), c.z);
      h.rotation.y = punta(c);
      if (camara) {
        const poste = new X.Mesh(G.poste, M.techo), lente = new X.Mesh(G.cubo, M.techo), punto = new X.Mesh(G.punto, M.techo);
        poste.position.y = 1.1;
        lente.position.set(0, 2.2, .12);
        lente.scale.set(.18, .15, .38);
        lente.rotation.x = .32;
        poste.castShadow = lente.castShadow = true;
        punto.scale.setScalar(.45);
        punto.position.y = 20;
        h.add(solo(poste, 'lado'), solo(lente, 'lado'), solo(punto, 'plano'));
        const ve = new X.Mesh(suya(plana(abanico(m, c))), liso(MARCAS.camara[1], { transparent: true, opacity: arriba ? (sel ? .45 : .2) : sel ? .34 : .15, depthWrite: false }));
        ve.position.set(c.x, capa(2, SUELO + .2), c.z);
        ve.rotation.y = c.mira;
        b.marcas.add(ve);
      } else {
        const f = new X.Mesh(c.tipo === 'ambas' ? G.doble : G.flecha, liso(MARCAS[c.tipo][1]));
        f.position.y = .17;
        f.scale.setScalar(arriba ? 1 : sel ? 1.35 : c.tipo === 'ambas' ? .85 : 1);
        h.add(f);
        b.aEscala.push(h);
      }
      b.marcas.add(h);
    });
  }
  /** Mientras se lleva una con el dedo se mueve ella sola: lo que ve se cuenta al soltarla. */
  function moverMarca() {
    const s = elegido(), b = base.get(s.id);
    ponerMarcas(s, b);
    ponerContorno(s, b);
    aplanar();
    escalados = 0;
    rotular();
  }

  // ---------- el contorno ----------
  const LINEA = '#14171b', CIRCULO = '#59636e';
  /** Se está dibujando: el mapa va desde arriba y con el norte arriba, y lo demás del sitio solo sirve de guía. */
  const trazando = () => !!datos?.editando?.contorno;
  /** El giro de la cámara en el plano: el de la maqueta, o el del norte. */
  const giroPlano = () => (trazando() && elegido() ? lugarDe(elegido()).giro : 0);
  /** Las esquinas en la escena, con la que se lleva el dedo; la de un lado (m0, m1…) nace ahí. */
  function esquinasDe(s) {
    const l = datos.contorno.esquinas.map((q) => enEscena(s, q)), i = trazando() && llevada ? +llevada.id.slice(1) : -1;
    if (i >= 0) l.splice(llevada.id[0] === 'm' ? i + 1 : i, llevada.id[0] === 'm' ? 0 : 1, [llevada.x, llevada.z]);
    return l;
  }
  /** La línea del contorno, su relleno, y el círculo punteado, que es el que cuenta. */
  function ponerContorno(s, b, d = ojo.d) {
    vaciar(b.contorno);
    b.grueso = Math.round(Math.log2(d) * 2);
    if (!datos.contorno) return;
    const alto = d * VISTA, t = arriba ? alto / 170 : .26 * (mod(s) ? crece(d) : 1), y = (n, lado) => (arriba ? 19 + n : SUELO + lado), l = esquinasDe(s);
    /** Una raya de un punto a otro: el cubo, acostado. */
    const raya = ([ax, az], [bx, bz], ancho, h) => [[(ax + bx) / 2, h, (az + bz) / 2], [Math.hypot(bx - ax, bz - az), .02, ancho], Math.atan2(az - bz, bx - ax)];
    const poner = (forma, color, lugares) => { const m = repetir(b.contorno, forma, liso(color), lugares); if (m) m.castShadow = false; };
    if (datos.contorno.radio) {
      const [x, z] = enEscena(s, [0, 0]), r = datos.contorno.radio * lugarDe(s).porMetro, n = Math.max(24, Math.min(240, Math.round((2 * Math.PI * r) / (t * 9)))), en = (i) => { const a = (i / n) * 2 * Math.PI; return [x + Math.sin(a) * r, z + Math.cos(a) * r]; };
      poner(G.cubo, CIRCULO, Array.from({ length: n }, (_, i) => raya(en(i), en(i + .55), t * .8, y(0, .2))));
    }
    if (datos.contorno.cerrado) {
      const caras = X.ShapeUtils.triangulateShape(l.map((q) => new X.Vector2(...q)), []), g = suya(new X.BufferGeometry());
      g.setAttribute('position', new X.Float32BufferAttribute(caras.flat().flatMap((i) => [l[i][0], y(-.5, .16), l[i][1]]), 3));
      b.contorno.add(new X.Mesh(g, liso(LINEA, { transparent: true, opacity: .1, depthWrite: false })));
    }
    poner(G.cubo, LINEA, l.slice(datos.contorno.cerrado ? 0 : 1).map((q, i) => raya(l.at(datos.contorno.cerrado ? i - 1 : i), q, t, y(1, .24))));
    poner(G.punto, LINEA, l.map(([x, z]) => [[x, y(1, .26), z], [t / 2, 1, t / 2]]));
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

  /** Sus edificios salen del mapa público: no tiene modelo y se sabe dónde está. */
  const delMapa = (s) => !mod(s) && s.lat != null;

  function levantarMaqueta(s) {
    const grupo = new X.Group(), quietos = new X.Group(), gente = new X.Group();
    let m = mod(s);
    if (m) try {
      quietos.add(construir(m, M));
    } catch (e) {
      console.warn('No se pudo dibujar el modelo:', e);
      modelos.delete(s.id);
      m = null;
      contar('sinModelo', s.id);
    }
    const forma = m?.vista.placa ? suya(placa(...m.vista.placa)) : G.losa;
    const losa = new X.Mesh(forma, m && !m.vista.placa ? M.verde : M.lote);
    losa.receiveShadow = losa.castShadow = true;
    const borde = new X.Mesh(G.losa, propio(s.tono));
    borde.scale.set(1.06, .8, 1.06);
    grupo.add(borde, losa, quietos, gente);
    malla.add(grupo);
    const b = { borde, losa, todo: grupo, grupo: quietos, gente, publico: null, altura: m ? m.altura * m.vista.escala * m.vista.alto : 0, media: m?.vista.placa ?? PLACA };
    if (!m && s.lat != null) circulo(quietos, s);
    return b;
  }

  // ---------- la gente ----------
  /** A qué tamaño se dibuja lo de un sitio: el suyo si está abierto; entre todos, reducido. */
  const escala = (s) => { const m = mod(s); return m && s.id !== datos.elegido ? m.vista.escala : 1; };
  /** Dónde va la fila de afuera. */
  const fila = (s) => { const m = mod(s); return !m ? FILA : s.id === datos.elegido ? m.sur + 2.5 : base.get(s.id).media[1] + 2.5; };
  /**
   * Dónde se dibuja cada guarda: donde lo ubicó su teléfono, si es el que se está viendo; si no, en su puesto si el modelo lo tiene; si no, o si reportó afuera, en la fila de afuera, nunca
   * entre los edificios. Dos en el mismo puesto van uno al lado del otro.
   */
  function lugares(s) {
    const m = mod(s), k = escala(s), en = {};
    const sabe = (g) => (m && !g.fuera ? (g.aviso ? m.en(g.aviso.en) : m.puestos[g.puesto]) ?? null : null);
    const r = abiertaDe(s), u = suLugar(s), leyo = (g) => (r && g.id === r.quien ? andado(r).en : u && g.id === u.guarda ? u.c : null);
    const sueltos = s.guardas.filter((g) => !leyo(g) && !sabe(g)), paso = Math.min(3.4, 17.5 / Math.max(1, sueltos.length));
    return s.guardas.map((g) => {
      const ya = leyo(g);
      if (ya) return ya;
      const p = sabe(g);
      if (!p) return [(sueltos.indexOf(g) - (sueltos.length - 1) / 2) * paso, fila(s)];
      const van = g.aviso ? 0 : (en[g.puesto] = (en[g.puesto] ?? -1) + 1);
      return [p[0] * k + van * 1.6, p[1] * k];
    });
  }
  const enFila = (s, l) => l[1] === fila(s);

  /** Cuánto crece una marca para que se lea de lejos. En el plano, según el alto que se ve. */
  const crece = (d = ojo.d) => Math.max(1, arriba ? ((d * VISTA) / 29) * .42 : (d / 62) * .55);
  const altoGuarda = (s) => mod(s)?.vista.persona ?? 1;
  let escalados = 0;
  function escalar() {
    if (!datos || Math.abs(ojo.d / escalados - 1) < .02) return;
    escalados = ojo.d;
    const s = elegido(), b = s && base.get(s.id), k = crece();
    if (b && b.grueso !== Math.round(Math.log2(ojo.d) * 2)) ponerContorno(s, b);
    if (!mod(s)) return;
    for (const h of b.aEscala) h.scale.set(k, 1, k);
    for (const f of b.figuras) if (arriba) f.enPlano.scale.setScalar(k); else f.disco.scale.set(.5 * k, 1, .5 * k);
    const tramo = Math.round(Math.log2(k) * 1.5);
    if (tramo !== b.tramo) ponerRonda(s, b);
    R.shadowMap.needsUpdate = true;
  }
  // ---------- dónde está el guarda elegido ----------
  /** Su última ubicación, ya en la escena. */
  function suLugar(s) {
    const u = s && datos.elegido === s.id ? datos.lugar : null;
    return u && { ...u, c: enEscena(s, u.en), r: u.margen * lugarDe(s).porMetro, antes: u.antes.map((q) => enEscena(s, q)) };
  }
  /** El círculo del margen de error, sus ubicaciones anteriores y la flecha de hacia dónde iba. */
  function ponerLugar(s, b, d) {
    const u = suLugar(s);
    if (!u) return;
    const k = crece(d), tinta = TINTES.piel, y = arriba ? 22 : 1.04;
    const pon = (forma, [x, z], sube, material, e = 1, giro = 0, orden = 0) => {
      const m = new X.Mesh(forma, material);
      m.renderOrder = orden;
      m.position.set(x, y + sube, z);
      m.scale.setScalar(e);
      m.rotation.y = giro;
      b.ronda.add(m);
    };
    pon(suya(new X.CircleGeometry(u.r, 56).rotateX(-Math.PI / 2)), u.c, .01, liso(tinta, { transparent: true, opacity: .14, depthWrite: false }));
    pon(suya(new X.RingGeometry(Math.max(0, u.r - .14 * k), u.r, 64).rotateX(-Math.PI / 2)), u.c, .02, liso(tinta, { transparent: true, opacity: .7, depthWrite: false }));
    for (const q of u.antes) pon(G.punto, q, .03, liso(tinta), .42 * k);
    if (u.rumbo == null) return;
    const giro = miraDe(lugarDe(s), u.rumbo), en = [u.c[0] + Math.sin(giro) * 2.9 * k, u.c[1] + Math.cos(giro) * 2.9 * k];
    // Una casa delante no tapa la flecha: a medias parece otra cosa.
    for (const [color, e, orden] of [['#ffffff', .85, 5], [tinta, .65, 6]]) pon(G.rumbo, en, .05, liso(color, { transparent: true, depthTest: false }), e * k, giro, orden);
  }

  // ---------- la ronda abierta ----------
  const kDesliza = 800; // lo que tarda la figura en ir de un punto al que sigue
  let desliza = null, enCurso = 0; // { t0, desde }: la figura va del largo que llevaba al que lleva ahora
  /**
   * Los puntos de la ronda abierta en la escena, y su línea por tramos: el camino que se guardó, con sus huecos, o uno estimado que
   * une los leídos.
   */
  function abiertaDe(s, r = datos.ronda) {
    if (!s || datos.elegido !== s.id) return null;
    if (!r) return null;
    const puntos = r.puntos.map((p) => ({ ...p, c: enEscena(s, p.en) })), leidos = r.leidos.map((i) => puntos[i]).filter((p) => p.c);
    const tramos = (r.camino ?? r.vias.map((via) => ({ via, hueco: true }))).map((t) => ({ ...t, via: t.via.map((q) => enEscena(s, q)) }));
    return { ...r, puntos, leidos, tramos, largo: tramos.reduce((n, t) => n + largoDe(t.via), 0), ultimo: leidos.at(-1) ?? null };
  }
  const largoDe = (via) => via.slice(1).reduce((t, b, i) => t + Math.hypot(b[0] - via[i][0], b[1] - via[i][1]), 0);
  /** El punto de una línea que está a esa parte de su largo (0 a 1), y lo que lleva andado. */
  function hasta(via, k) {
    let falta = largoDe(via) * k;
    const van = [via[0]];
    for (let i = 1; i < via.length; i++) {
      const a = via[i - 1], b = via[i], d = Math.hypot(b[0] - a[0], b[1] - a[1]);
      if (falta <= d) { const q = d ? falta / d : 1; van.push([a[0] + (b[0] - a[0]) * q, a[1] + (b[1] - a[1]) * q]); break; }
      falta -= d;
      van.push(b);
    }
    return van;
  }
  const avance = () => (desliza ? Math.min(1, Math.max(0, (performance.now() - desliza.t0) / kDesliza)) : 1);
  /** Lo andado hasta ahora, y dónde está la figura. */
  function andado(r) {
    const k = avance(), van = [];
    let falta = k < 1 ? desliza.desde + (r.largo - desliza.desde) * k : Infinity;
    for (const t of r.tramos) {
      const n = largoDe(t.via), corta = falta < n;
      van.push(corta ? { ...t, via: hasta(t.via, falta / n) } : t);
      if (corta) break;
      falta -= n;
    }
    return { van, en: van.at(-1)?.via.at(-1) ?? r.ultimo?.c ?? null };
  }
  function ponerLinea(s, b, d = ojo.d) {
    const r = abiertaDe(s), k = mod(s) ? crece(d) : 1, alto = d * VISTA;
    vaciar(b.ronda);
    if (!r) return;
    // Lo que caminó va seguido; lo estimado y los ratos sin lecturas, en puntos separados.
    const t = arriba ? alto / 260 : .2 * k, cada = (hueco) => (hueco ? (arriba ? alto / 60 : .85 * k) : t);
    const van = andado(r).van.flatMap(({ via, hueco }) => pasos(via, cada(hueco))).map(([x, z]) => [[x, arriba ? 22 : 1.02, z], [t, 1, t]]);
    if (van.length) repetir(b.ronda, G.punto, liso(TINTES.piel), van).castShadow = false;
  }
  /** La figura y su nombre, en el lugar que les toca ahora. */
  function llevarFigura(s, b) {
    const r = abiertaDe(s), i = s.guardas.findIndex((g) => g.id === r?.quien), en = r && andado(r).en;
    if (!en) return;
    const p = b.todo.position;
    if (i >= 0) { b.lugares[i] = en; b.figuras[i].todo.position.x = en[0]; b.figuras[i].todo.position.z = en[1]; }
    const rotulo = rotulos.find((q) => q.e.dataset.k === 'ronda');
    if (rotulo) { rotulo.x = p.x + en[0]; rotulo.z = p.z + en[1]; }
  }
  /** Avanzó la ronda y nada más cambió: no se vuelve a levantar la escena. */
  function pasoDeRonda(antes) {
    const s = elegido(), b = base.get(s.id), r = abiertaDe(s), desde = abiertaDe(s, antes).largo;
    desliza = null;
    // Sin camino, de un punto al que sigue: más de uno a la vez es que alguien movió la barra.
    const sigue = r.camino ? !!antes.camino : r.leidos.length === abiertaDe(s, antes).leidos.length + 1;
    if (sigue && r.largo > desde && !quieto.matches) desliza = { t0: performance.now(), desde };
    if (antes.quien !== datos.ronda.quien || !andado(r).en) ponerGente(s, b), aplanar();
    ponerLinea(s, b);
    aplanar();
    rotular();
    llevarFigura(s, b);
    sombra();
    const mio = ++enCurso, cuadroDe = () => {
      if (mio !== enCurso || quitado || !desliza) return;
      const fin = avance() >= 1;
      if (fin) desliza = null;
      ponerLinea(s, b);
      aplanar();
      llevarFigura(s, b);
      if (fin) sombra(); else { pintar(); requestAnimationFrame(cuadroDe); }
    };
    if (desliza) requestAnimationFrame(cuadroDe);
  }

  /** El recorrido que se edita, o el del puesto del guarda elegido, ya en la escena. */
  function ronda(s) {
    const r = s && datos.elegido === s.id ? datos.recorrido : null;
    return r && { ...r, camino: r.camino.map((q) => enEscena(s, q)), puntos: r.puntos.map((p) => ({ ...p, c: enEscena(s, p.en) })) };
  }
  function ponerRonda(s, b, d = ojo.d) {
    if (datos.ronda) { b.tramo = Math.round(Math.log2(crece(d)) * 1.5); return ponerLinea(s, b, d); }
    const r = ronda(s), k = mod(s) ? crece(d) : 1, alto = d * VISTA;
    vaciar(b.ronda);
    b.tramo = Math.round(Math.log2(k) * 1.5);
    ponerLugar(s, b, d);
    if (!r) return;
    const t = arriba ? alto / 260 : .26 * k, puntos = pasos(r.camino, arriba ? alto / 60 : 1.1 * k).map(([x, z]) => [[x, arriba ? 22 : 1.02, z], [t, 1, t]]);
    if (puntos.length) repetir(b.ronda, G.punto, liso(r.color), puntos).castShadow = false;
  }

  function ponerGente(s, b, d = ojo.d) {
    vaciar(b.gente);
    b.lugares = lugares(s);
    b.fila = b.lugares.some((l) => enFila(s, l));
    b.figuras = [];
    b.aEscala = [];
    b.gente.add(b.ronda = new X.Group(), b.marcas = new X.Group(), b.contorno = new X.Group());
    const m = mod(s), aqui = datos.elegido === s.id, k = m && !aqui ? m.vista.escala : 1, chico = altoGuarda(s) / FIGURA;
    // Desde arriba no hay altos: cada cosa va encima de la anterior, como en un plano.
    const capa = (n, y) => (arriba ? 18 + n : y);
    if (m) {
      const v = m.vista.alto * k;
      b.grupo.scale.set(k, aqui ? 1 : v, k);
      b.grupo.position.y = aqui ? 0 : SUELO * (1 - v) + m.vista.sube;
    }
    if (b.fila) {
      const anden = new X.Mesh(G.cubo, M.lote);
      anden.scale.set(19, .7, 2.6);
      anden.position.set(0, SUELO - .3, fila(s));
      anden.castShadow = anden.receiveShadow = true;
      b.gente.add(anden);
    }
    s.guardas.forEach((g, i) => {
      const [x, z] = b.lugares[i], todo = new X.Group(), f = new X.Group(), plano = new X.Group(), a = g.aviso, tono = a?.tono ?? (m ? PUESTO_OK : '#ffffff');
      const brilla = { emissive: tono, emissiveIntensity: a ? .5 : m ? .15 : 0 };
      const disco = new X.Mesh(G.disco, propio(tono, brilla)), cuerpo = new X.Mesh(G.cuerpo, propio(g.color)), cabeza = new X.Mesh(G.cabeza, M.piel);
      disco.scale.set(a ? 1 : .5, 1, a ? 1 : .5);
      cuerpo.position.y = 1.05;
      cabeza.position.y = 2.25;
      cuerpo.castShadow = cabeza.castShadow = true;
      f.add(cuerpo, cabeza);
      f.scale.setScalar(chico);
      const borde = new X.Mesh(G.disco, liso(tono)), centro = new X.Mesh(G.disco, liso(g.color)), grande = a ? 1.26 : .674, adentro = a ? .826 : .37;
      borde.scale.set(grande, 1, grande);
      centro.scale.set(adentro, 1, adentro);
      centro.position.y = .2;
      plano.add(borde, centro);
      todo.add(solo(disco, 'lado'), solo(f, 'lado'), solo(plano, 'plano'));
      if (a) {
        const anillo = new X.Mesh(G.anillo, disco.material), haz = new X.Mesh(G.haz, liso(tono, { transparent: true, opacity: .3, depthWrite: false }));
        haz.scale.y = aqui ? 5 : 4;
        todo.add(solo(anillo, 'lado'), solo(haz, 'lado'));
      }
      todo.position.set(x, capa(5, SUELO + .12), z);
      b.gente.add(todo);
      b.figuras.push({ todo, disco, enPlano: plano });
    });
    if (aqui) { ponerMarcas(s, b); ponerContorno(s, b, d); }
    if (m && aqui) {
      if (datos.ciegos) repetir(b.gente, G.cubo, liso(TINTES.piel, { transparent: true, opacity: .42, depthWrite: false }), (b.vigila?.ciegos ?? []).map(([x, z, g, l, w]) => [[x, capa(1, SUELO + .18), z], [l, .02, w], g]));
      ponerRonda(s, b, d);
    } else if (aqui) ponerRonda(s, b, d);
    // Sin modelo no hay figura que marque el puesto con el problema: el borde de la base lleva el color, aunque su letrero quede
    // detrás de otro.
    b.borde.visible = !!s.tinta && !m;
    for (const q of [b.borde.material, b.borde.userData.deLado]) q?.color.set(s.tono);
    b.losa.visible = !(m && aqui);
    b.grupo.traverse((c) => { if (c.userData.soloAbierto) c.visible = aqui; if (c.name === 'radio') { c.material.color.set(s.tono); c.visible = !(aqui && datos.contorno); } });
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
  }

  // ---------- cámara ----------
  /** x, z y alto: el punto que se mira. d: cuánto se ve (el alto de la pantalla son `d * VISTA` unidades). */
  const ojo = { x: 0, z: 0, d: 200, alto: 1.5, az: .72, esc: 4 };
  let arriba = false, vuelo = 0, movido = false, clase = null, zona = 0;
  const ancho = () => Math.max(1, raiz.clientWidth), alto = () => Math.max(1, raiz.clientHeight);
  const quieto = matchMedia('(prefers-reduced-motion: reduce)');
  const elegido = () => datos?.sitios.find((s) => s.id === datos.elegido) ?? null;
  const vistos = () => (elegido() ? [elegido()] : datos?.sitios ?? []);

  function apuntar() {
    const { x, z, d } = ojo, h = (d * VISTA) / 2, w = (h * ancho()) / alto(), D = 1300, az = arriba ? giroPlano() : ojo.az, pol = arriba ? 0 : INCLINA;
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
  /** Cuánto hay que alejarse para que quepa un sitio, con sus letreros. */
  const cabe = ([a, b], az) => {
    const s = Math.abs(Math.sin(az)), c = Math.abs(Math.cos(az)), h = Math.max(200, alto()), tapa = datos.pc ? 90 : 86;
    const libre = Math.max(80, datos.pc ? ancho() - 40 : ancho() - 16) / (h - tapa);
    return (Math.max((a * s + b * c) * .59 + 4 * .41, (a * c + b * s) / libre) / .2309) * (h / (h - tapa));
  };

  const BORDE = .7, SEPARA = 8; // lo que sobresale el borde de color de una base; píxeles entre un sitio y otro
  /** Cuánto ocupa un sitio en la pantalla alrededor de su centro, en unidades: a los lados, hacia arriba y hacia abajo. */
  function silueta(s, az) {
    const c = Math.cos(az), n = Math.sin(az), hondo = arriba ? 1 : Math.cos(INCLINA), sube = arriba ? 0 : Math.sin(INCLINA), [a, b] = base.get(s.id).media.map((v) => v + BORDE), h = (b * c + a * n) * hondo;
    const afuera = lugares(s).some((l) => enFila(s, l)) ? (9.5 * n + (fila(s) + 1.4) * c) * hondo : 0;
    return { lado: a * c + b * n, arriba: h + (SUELO + Math.max(base.get(s.id).altura ?? 0, 2.6)) * sube, abajo: Math.max(h, afuera) };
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

  /** La parte del sitio que hay que enseñar: [x, z, ancho, fondo], o [x, z, 0, 0, d]. */
  function parte(s, m) {
    const i = s.guardas.findIndex((q) => q.id === datos.guarda), c = i < 0 ? marcasDe(s).find((q) => q.id === datos.marca) : null, con = (abiertaDe(s) ?? ronda(s))?.puntos.filter((q) => q.c), u = i < 0 || datos.ronda ? null : suLugar(s);
    // Si se sabe dónde está, de cerca: el círculo entero, con la flecha y lo último que caminó.
    if (u) return [...u.c, 0, 0, Math.max(48, (2 * u.r + 8) / Math.min(1, ancho() / alto()) / VISTA)];
    if (con?.length) {
      const xs = con.map((q) => q.c[0]), zs = con.map((q) => q.c[1]), a = Math.min(...xs), b = Math.max(...xs), e = Math.min(...zs), f = Math.max(...zs);
      return [(a + b) / 2, (e + f) / 2, b - a, f - e];
    }
    if (datos.editando) return null; // sin puntos todavía: el sitio entero
    if (i >= 0) return [...lugares(s)[i], 0, 0, 48];
    if (!c) return null;
    const t = c.tipo === 'camara' ? c.alcance : 0;
    return [c.x + (Math.sin(c.mira) * t) / 2, c.z + (Math.cos(c.mira) * t) / 2, 0, 0, 64 + t * 2.8];
  }

  /** Dónde poner la cámara según lo que está elegido. */
  function meta() {
    const s = elegido(), pc = datos.pc, w = ancho(), h = alto(), asp = w / h, util = pc ? w - 20 : w;
    if (!s) return { ...todos };
    const o = base.get(s.id).todo.position, m = mod(s);
    if (trazando()) {
      // El sitio entero, y la línea si se sale de él, medidos como se ven: girados.
      const [x0, x1, z0, z1] = m ? (m.vista.cabe ? [-m.vista.cabe[0], m.vista.cabe[0], -m.vista.cabe[1], m.vista.cabe[1]] : m.vista.limites) : [-MEDIA, MEDIA, -MEDIA, MEDIA];
      const g = giroPlano(), c = Math.cos(g), n = Math.sin(g), l = [[x0, z0], [x1, z0], [x1, z1], [x0, z1], ...esquinasDe(s)].map(([x, z]) => [x * c - z * n, x * n + z * c]);
      const [a, b, e, f] = [Math.min(...l.map((q) => q[0])), Math.max(...l.map((q) => q[0])), Math.min(...l.map((q) => q[1])), Math.max(...l.map((q) => q[1]))], q = (a + b) / 2, r = (e + f) / 2;
      // En el teléfono el título va arriba y los botones abajo: la forma queda entre los dos.
      const alto = Math.max((f - e) / (pc ? .74 : .6), (b - a) / .9 / (util / h)), sur = r + (pc ? 0 : alto * .04);
      return { x: o.x + q * c + sur * n, z: o.z + sur * c - q * n, alto: 0, d: alto / VISTA };
    }
    if (m) {
      const v = m.vista, p = parte(s, m), va = (x, z, d) => ({ x: o.x + x, z: o.z + z, d, alto: 1.5 }), libre = (pc ? w - 80 : w) / h;
      if (zona && !p) {
        const [, x, z, an, fo] = m.zonas[zona - 1];
        return va(x, z, Math.max((an + 14) / asp, arriba ? fo + 36 : fo * .66 + 22) / VISTA);
      }
      if (p?.[4]) return va(p[0], p[1], p[4]);
      if (p) return va(p[0], p[1], Math.max(arriba ? p[3] + (v.cabe ? 14 : 46) : p[3] * .62 + (v.cabe ? 16 : 34), (p[2] + (v.cabe ? 14 : pc ? 34 : 64)) / libre) / VISTA);
      if (v.cabe) {
        const [a, b] = v.cabe;
        return arriba ? va(pc ? 4 : 0, 0, Math.max(2 * b + 9, (2 * a + (pc ? 18 : 8)) / (util / h)) / VISTA) : va(0, 0, cabe(v.cabe, ojo.az) * (pc ? 1.02 : 1.06));
      }
      const [x, z, porAncho, minimo] = v.mira[pc ? 1 : 0], [x0, x1, z0, z1] = v.limites;
      return va(x, z, arriba ? Math.max(z1 - z0 + (pc ? 17 : 82), (x1 - x0 + 11) / (util / h)) / VISTA : Math.max(minimo, porAncho / libre));
    }
    if (arriba) { const n = pc ? 36 : 34; return { x: o.x, z: o.z + (pc ? 4 : 1), // con la fila de guardas y sus nombres
      alto: 0, d: Math.max(n, n / Math.min(1, ((pc ? w + PANEL : w) / h) * (pc ? .62 : 1))) / VISTA }; }
    return { x: o.x, z: o.z + 1, alto: pc || !s.guardas.length ? 1.5 : -3, d: 70 * ajuste() }; // en el teléfono los nombres de la fila van debajo, y la base sube para dejarles lugar
  }
  /** Cuánto falta de ancho para que quepa una base: 1 si sobra. */
  const ajuste = () => Math.max(1, alto() / Math.max(120, datos.pc ? ancho() - 80 : ancho()));
  const topes = () => [13, mod(elegido()) ? 1050 : elegido() ? 130 * ajuste() : todos.d]; // repartidos, no se alejan más: los nombres no se achican y se encimarían

  function ir(suave = true, fin = meta(), azFin = ojo.az) {
    const a = { ...ojo }, z = { ...fin, az: a.az + Math.atan2(Math.sin(azFin - a.az), Math.cos(azFin - a.az)) }, t0 = performance.now(), mio = ++vuelo;
    if (!suave || arriba || quieto.matches) { Object.assign(ojo, z); return sombra(); }
    const paso = (t) => {
      if (mio !== vuelo || quitado) return;
      const k = Math.min(1, Math.max(0, (t - t0) / 950)), e = 1 - (1 - k) ** 4;
      for (const c in z) ojo[c] = a[c] + (z[c] - a[c]) * e;
      pintar();
      if (k < 1) requestAnimationFrame(paso); else sombra();
    };
    requestAnimationFrame(paso);
  }
  /** El giro de cada clase de vista: todos, uno sin modelo, y uno con el suyo. */
  const giroDe = (c) => mod(c === 't' ? null : elegido())?.vista.giro[datos.pc ? 1 : 0] ?? (datos.pc || c !== 't' ? .72 : .2);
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
    const [min, max] = topes(), l = vistos().map((s) => {
      const p = base.get(s.id).todo.position, m = s.id === datos.elegido && mod(s), [a, b] = base.get(s.id).media;
      let [x0, x1, z0, z1] = m ? m.vista.limites : [-a - 2.4, a + 2.4, -b - 3.4, b + 3.4];
      // El terreno puede seguir más allá de lo dibujado: la línea se alcanza entera.
      if (trazando()) for (const [x, z] of esquinasDe(s)) [x0, x1, z0, z1] = [Math.min(x0, x), Math.max(x1, x), Math.min(z0, z), Math.max(z1, z)];
      return [p.x + x0, p.x + x1, p.z + z0, p.z + (m && base.get(s.id).fila ? Math.max(z1, fila(s)) : z1)];
    });
    return {
      x: dentroDe(x, Math.min(...l.map((p) => p[0])), Math.max(...l.map((p) => p[1]))),
      z: dentroDe(z, Math.min(...l.map((p) => p[2])), Math.max(...l.map((p) => p[3]))),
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
    let x = ojo.x, z = ojo.z, k = dentroDe(ojo.d * .36, 26, 190);
    if (!mod(elegido())) {
      const xs = l.map((p) => p.x), zs = l.map((p) => p.z), x0 = Math.min(...xs), x1 = Math.max(...xs), z0 = Math.min(...zs), z1 = Math.max(...zs), b = vistos().map((s) => base.get(s.id));
      k = elegido() ? (b[0].fila ? 23 : 20) : Math.hypot(x1 - x0, z1 - z0) / 2 + Math.max(...b.map((q) => Math.hypot(...q.media))) + 6;
      x = (x0 + x1) / 2;
      z = (z0 + z1) / 2;
    }
    const q = k / 38;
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
  /** Lo mismo, con el modelo del sitio si lo tiene; y de vuelta. */
  const enEscena = (s, en) => en && (mod(s)?.desdePin(en) ?? enBase(s, en));
  const enMetros = (s, c) => (mod(s)?.haciaPin(c) ?? c.map((v) => v / porMetro(s))).map((v) => Math.round(v * 100) / 100);
  let rotulos = []; // { e, x, y, z, como, evita, sube }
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
        poner(e, `s${s.id}`, 'debajo', p.x, 0, p.z, { evita: true, pie: b.pie });
      }
    } else {
      const b = base.get(uno.id), p = b.todo.position, m = mod(uno), r = ronda(uno), ab = datos.ronda && abiertaDe(uno), va = ab && andado(ab).en;
      if (!trazando()) uno.guardas.forEach((g, i) => {
        if ((r && g.id !== datos.guarda) || (va && g.id === ab.quien)) return;
        const e = boton('vm-letrero vm-guarda', null, () => avisar('guarda', g.id));
        if (g.aviso) { e.append(el('b', null, `${g.nombre}, ${g.puesto}`), document.createTextNode(g.aviso.texto)); llenar(e, g.aviso); } else {
          const punto = el('i');
          punto.style.background = g.color;
          e.append(el('b', null, g.puesto), punto, document.createTextNode(g.nombre));
        }
        e.setAttribute('aria-label', `${g.nombre}, ${g.puesto}${g.aviso ? `. ${g.aviso.texto}` : ''}`);
        e.setAttribute('aria-pressed', g.id === datos.guarda);
        poner(e, `g${g.id}`, 'letrero', p.x + b.lugares[i][0], m ? (g.aviso ? 2.6 : 1.9) : SUELO, p.z + b.lugares[i][1], { evita: true, de: m ? null : uno, sube: m ? 10 : 0, primero: g.id === datos.lugar?.guarda });
      });
      if (va) {
        const e = el('div', 'vm-letrero vm-guarda vm-ahora');
        e.append(el('b', null, ab.nombre), document.createTextNode(ab.hora));
        poner(e, 'ronda', 'letrero', p.x + va[0], m ? 1.9 : SUELO, p.z + va[1], { evita: true, primero: true, sube: 18 });
      }
      if (!m && !ab && !datos.editando) datos.lecturas.forEach((l, i) => {
        const q = enBase(uno, l.en);
        if (!q) return;
        const e = el('div', 'vm-lectura', l.hora);
        e.style.setProperty('--color', l.color);
        e.setAttribute('role', 'img');
        e.setAttribute('aria-label', l.texto);
        e.title = l.texto;
        poner(e, `l${i}`, 'lado', p.x + q[0], SUELO + .2, p.z + q[1], { evita: true });
      });
      // Con modelo, los puntos del guarda elegido; sin él, todos los del sitio.
      const edita = datos.editando, guia = edita?.contorno ? new Set(edita.fuera) : null, puntos = guia ? datos.puntos.map((q) => ({ ...q, c: enEscena(uno, q.en) })) : ab ? ab.puntos : r ? r.puntos : m || edita ? [] : datos.puntos.map((q) => ({ nombre: q.nombre, c: enBase(uno, q.en) }));
      puntos.forEach(({ id, nombre, c, estado, detalle }, i) => {
        if (!c) return;
        const e = boton('vm-punto', `${i + 1}`, () => { if (edita) return avisar('punto', id); abierta = abierta === `p${i}` ? null : `p${i}`; rotular(); });
        if (edita) { e.dataset.id = id; e.setAttribute('aria-pressed', id === edita.elegido); }
        if (estado) e.classList.add(`vm-${estado}`);
        e.setAttribute('aria-label', `Punto ${i + 1}, ${nombre}${detalle ? `. ${detalle}` : ''}`);
        e.title = nombre;
        senalar(e, 'punto', id);
        poner(e, `p${i}`, 'centro', p.x + c[0], 1, p.z + c[1]);
        if (abierta === `p${i}`) globo(nombre, detalle ?? 'Punto del recorrido', p.x + c[0], 1, p.z + c[1]);
      });
      if (!edita || edita.marcas || guia) marcasDe(uno).forEach((c, i) => {
        const cam = c.tipo === 'camara', sel = marcaElegida() === c.id;
        if ((r || ab) && !cam) return;
        const e = boton(cam ? 'vm-camara' : 'vm-puerta', cam ? null : c.nombre || MARCAS[c.tipo][0], () => avisar('marca', c.id));
        if (cam) e.append(icono('camara')); else e.style.background = MARCAS[c.tipo][1];
        e.dataset.id = c.id;
        e.setAttribute('aria-label', c.nombre || MARCAS[c.tipo][0]);
        e.setAttribute('aria-pressed', sel);
        senalar(e, cam ? 'camara' : 'entrada', c.id);
        // De lejos solo se leen los puestos.
        const lejos = sel || edita ? Infinity : !cam && i ? 330 : datos.pc ? Infinity : 520;
        poner(e, `m${c.id}`, cam ? 'centro' : 'puerta', p.x + c.x, cam ? 3.1 : .9, p.z + c.z, { lejos });
        if (sel && edita?.mueve) poner(el('div', 'vm-gira'), 'gira', 'centro', p.x + c.x, SUELO, p.z + c.z, { gira: c });
      });
      if (guia) {
        const letrero = (k, texto, [x, z]) => poner(el('div', 'vm-letrero vm-fuera', texto), k, 'letrero', p.x + x, SUELO, p.z + z, { evita: true, primero: true, sube: 12 });
        for (const [nombre, c] of Object.entries(m?.puestos ?? {})) if (guia.has(`puesto ${nombre}`)) letrero(`q${nombre}`, nombre, c);
        if (guia.has(`sitio ${uno.id}`)) letrero('pin', 'Ubicación del sitio', enEscena(uno, [0, 0]));
        const l = esquinasDe(uno), en = (q) => [p.x + q[0], SUELO, p.z + q[1]];
        l.forEach((q, i) => {
          const e = boton('vm-esquina', null, () => avisar('esquina', `e${i}`)), cierra = !i && edita.cierra;
          e.dataset.id = `e${i}`;
          e.setAttribute('aria-label', cierra ? 'Esquina 1. Tóquela para cerrar' : `Esquina ${i + 1}${i === edita.mala ? '. Está mal puesta' : ''}`);
          e.setAttribute('aria-pressed', edita.elegido === `e${i}`);
          e.classList.toggle('vm-mala', i === edita.mala);
          e.classList.toggle('vm-cierra', cierra);
          poner(e, `e${i}`, 'centro', ...en(q));
          if (!datos.contorno.cerrado || llevada || !edita.mueve) return;
          const z = l[(i + 1) % l.length], medio = boton('vm-medio', null, () => avisar('esquina', `m${i}`));
          medio.dataset.id = `m${i}`;
          medio.setAttribute('aria-label', `Agregar una esquina después de la ${i + 1}`);
          poner(medio, `m${i}`, 'centro', ...en([(q[0] + z[0]) / 2, (q[1] + z[1]) / 2]), { entre: [en(q), en(z)] });
        });
      }
      /** Lo que la base encontró fuera del contorno, en rojo. */
      function senalar(e, que, id) {
        if (!guia?.has(`${que} ${id}`)) return;
        e.classList.add('vm-fuera');
        e.setAttribute('aria-label', `${e.getAttribute('aria-label')}. Fuera del contorno`);
      }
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

  /**
   * A qué distancia va el punto blanco que gira una marca: en una cámara, hasta donde ve; y siempre lo bastante lejos para no
   * quedar debajo de ella, se mire desde donde se mire.
   */
  function largoDeGirar(c, x, z) {
    const a = punta(c), [px, py] = enPantalla(x, c.tipo === 'camara' && !arriba ? 3.1 : SUELO, z), paso = 6 / ojo.esc;
    let d = c.tipo === 'camara' ? c.alcance : 0;
    for (let n = 0; n < 60; n++, d += paso) {
      const [qx, qy] = enPantalla(x + Math.sin(a) * d, SUELO, z + Math.cos(a) * d);
      if (Math.hypot(qx - px, qy - py) > 48) break;
    }
    return d;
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
    const conRonda = !!(datos.ronda || ronda(elegido())), numeros = conRonda ? rotulos.filter((r) => r.como === 'centro' && r.e.classList.contains('vm-punto')).map((r) => enPantalla(r.x, r.y, r.z)) : [];
    const gira = rotulos.find((r) => r.gira), dueno = gira && rotulos.find((r) => r.e.dataset.id === gira.gira.id);
    if (dueno) {
      const a = punta(gira.gira), d = largoDeGirar(gira.gira, dueno.x, dueno.z);
      gira.x = dueno.x + Math.sin(a) * d;
      gira.z = dueno.z + Math.cos(a) * d;
    }
    if (rotulos.some((r) => r.evita)) for (const q of ['.vm-mandos', '.vm-abajo', '.vm-cabeza', '.vm-credito', '.vm-leyenda']) { const c = raiz.querySelector(q); if (c && !c.hidden) puestos.push([c.offsetLeft, c.offsetTop, c.offsetWidth, c.offsetHeight]); }
    const maqueta = rotulos.some((r) => r.de) && enLosa(elegido()), portones = [];
    // En la fila ningún nombre tapa la figura de otro, y el del guarda elegido va primero.
    const deFila = rotulos.filter((r) => r.de), pies = deFila.map((r) => { const [x, y] = enPantalla(r.x, SUELO + altoGuarda(r.de) / 2, r.z); return [x - 11, y - 11, 22, 22]; });
    // Con números de ronda a la vista, la cámara que cae encima de uno no sale.
    const cede = (r) => numeros.length > 0 && r.e.classList.contains('vm-camara');
    const turnoDe = (r) => (cede(r) ? 1 : !r.evita ? 0 : r.e.getAttribute('aria-pressed') === 'true' || r.primero ? 1 : 2);
    // En un lado corto no cabe el punto de en medio: taparía las esquinas.
    const junto = ([a, z]) => { const [ax, ay] = enPantalla(...a), [zx, zy] = enPantalla(...z); return Math.hypot(zx - ax, zy - ay) < 70; };
    const orden = rotulos.map((_, i) => i).sort((a, b) => turnoDe(rotulos[a]) - turnoDe(rotulos[b]));
    for (const i of orden) {
      const r = rotulos[i], [w, h] = medidas[i], [px, y0] = enPantalla(r.x, r.y + (r.de && !arriba ? altoGuarda(r.de) * 1.15 : 0), r.z), py = y0 - (r.sube ?? 0);
      const fuera = r.como !== 'debajo' && (px < -6 || px > W + 6 || py < -6 || py > H + 20 || ojo.d > (r.lejos ?? Infinity) || (r.entre && junto(r.entre)));
      const ajusta = ([x, y]) => [dentroDe(x, 8, Math.max(8, W - w - 8)), dentroDe(y, pc ? 66 : 58, H - h - (pc ? 64 : 26))];
      const choca = ([x, y], con) => con.some(([a, b, c, d]) => x < a + c + 2 && x + w + 2 > a && y < b + d + 2 && y + h + 2 > b);
      let sitios;
      if (r.como === 'centro') sitios = [[px - w / 2, py - h / 2]];
      else if (r.como === 'debajo') sitios = [[px - w / 2, py + r.pie * ojo.esc + 4]];
      else if (r.como === 'puerta') {
        // Dos entradas vecinas no se enciman: la segunda baja.
        const x = dentroDe(px - w / 2, 4, W - w - 4);
        let y = py + 10;
        if (!fuera) { while (portones.some(([a, b, c]) => x < a + c + 4 && x + w + 4 > a && y < b + h + 4 && y + h + 4 > b)) y += 4; portones.push([x, y, w]); }
        sitios = [[x, y]];
      }
      else if (r.como === 'lado') sitios = [[px + 20, py - h / 2], [px - w - 20, py - h / 2]].map(ajusta); // al lado del número de su punto
      else {
        let y = py - h;
        // El nombre del guarda no tapa los números de su recorrido.
        for (const o of numeros.length && r.e.classList.contains('vm-guarda') ? [0, -16, -32, -48, -64, -80, -100, h + 34, h + 54, h + 74] : [0]) {
          y = py - h + o;
          if (!numeros.some((q) => Math.abs(q[0] - px) < w / 2 + 15 && q[1] > y - 15 && q[1] < y + h + 15)) break;
        }
        sitios = [[px - w / 2, y]];
        if (r.primero) {
          // Quien leyó el último punto va pegado a él, por el lado que no tape otro número.
          const libre = ([a, b]) => !numeros.some((q) => q[0] > a - 15 && q[0] < a + w + 15 && q[1] > b - 15 && q[1] < b + h + 15);
          const pegado = [[-w / 2, -h], [16 - w, -h], [-16, -h], [20, 0], [-w - 20, 0], [-w / 2, 38]].map(([a, b]) => ajusta([px + a, py + b])).filter(libre);
          sitios.unshift(...pegado);
        }
        if (r.de) sitios.push([px + 14, py - h / 2 + 10], [px - w - 14, py - h / 2 + 10], ...[0, 1, 2].flatMap((n) => [0, w / 2 + 4, -w / 2 - 4].map((a) => [px - w / 2 + a, py + 34 + n * (h + 6)])));
        // Con modelo, junto a su guarda; si ahí hay otro nombre, al lado o debajo; y con dos en el mismo puesto, uno junto al otro.
        else sitios.push(...[[-w / 2, 0], [w / 2, 0], [0, h + 16], [-w / 2, h + 16], [w / 2, h + 16], [-w / 2 - 12, h / 2], [w / 2 + 12, h / 2], [w + 4, 0], [-w - 4, 0]].map(([a, b]) => [px - w / 2 + a, y + b]));
        sitios = sitios.map(ajusta);
        // El nombre de la fila nunca va encima del mapa del sitio: se leería como su lugar. Si no cabe, queda su figura y la lista.
        if (r.de) sitios = sitios.filter((q) => !maqueta(...q, w, h) && !choca(q, pies));
      }
      if (r.como === 'debajo') sitios = sitios.filter(([x, y]) => x >= 0 && y >= 0 && x + w <= W && y + h <= H); // entero o nada: su base se sigue tocando
      const donde = r.evita || cede(r) ? sitios.find((p) => !choca(p, puestos)) : sitios[0];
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
    const suyo = mod(elegido())?.credito;
    credito.hidden = !publicos && !suyo;
    credito.textContent = suyo ?? CREDITO;
    credito.classList.toggle('vm-del-modelo', !!suyo);
    const deTodos = () => [
      publicos && NOTA_PUBLICO,
      caidos && `${CAIDO} de ${caidos} de ${deCalle.length} ${deCalle.length === 1 ? 'sitio' : 'sitios'}. ${OTRA_VEZ}`,
      deCalle.length > JUNTOS && `Los edificios de los demás sitios (${deCalle.length - JUNTOS}) salen al abrir cada uno.`,
    ].filter(Boolean).join(' ');
    const dice = [s ? { listo: NOTA_PUBLICO, vacio: NOTA_VACIO, caido: NOTA_CAIDO }[b.publico] : deTodos(), b?.fila && datos.textoFila].filter(Boolean).join(' ');
    if (dice !== dicho) contar('nota', dicho = dice);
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
  /** Qué quiere decir cada marca de la ronda, y cada línea del contorno. */
  function ponerLeyenda() {
    const r = datos.ronda, c = datos.contorno;
    leyenda.hidden = (!r && !c) || (!datos.pc && trazando()); // en el teléfono taparía las esquinas; la ficha ya dice qué cuenta
    const hay = (e) => r.puntos.some((p) => p.estado === e);
    leyenda.replaceChildren(...[...(!r ? [] : [['leido', 'Leído', true], ['falta', 'Falta', hay('falta')], ['noLoLeyo', r.puntos.every((p) => p.estado !== 'noLoLeyo' || p.detalle === 'No contó') ? 'No contó' : 'No lo leyó', hay('noLoLeyo')], ...(r.camino ? [['camino', 'Camino', true], ['linea', 'Sin lecturas', r.camino.some((t) => t.hueco)]] : [['linea', 'Estimado', true]])]), ['contorno', 'Contorno', c?.esquinas.length], ['circulo', 'Este círculo es el que cuenta hoy', c?.radio]].filter((x) => x[2]).map(([clase, texto]) => {
      const e = el('span');
      e.append(el('i', `vm-${clase}`), document.createTextNode(texto));
      return e;
    }));
  }
  function ponerPlano() {
    mandos.plano.textContent = arriba ? 'Ver en 3D' : 'Ver plano';
    raiz.classList.toggle('vm-desde-arriba', arriba);
  }
  /** En el teléfono, el sitio grande se recorre por zonas. */
  function ponerZonas() {
    const m = mod(elegido()), hay = !datos.pc && !datos.ronda && !trazando() && !!m?.zonas.length, activa = zona && (datos.guarda != null || datos.marca != null || movido) ? -1 : zona;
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
    let punto = null; // el número, la marca o el punto blanco que se está arrastrando
    let arrastra = false, varios = false, giro = 0, gira = false, rueda = 0;
    const en = (e) => { const b = raiz.getBoundingClientRect(); return [e.clientX - b.left, e.clientY - b.top]; };
    const llevar = (a, z) => mover(ojo.x + a[0] - z[0], ojo.z + a[1] - z[1], ojo.d);
    raiz.addEventListener('pointerdown', (e) => {
      if (e.isPrimary) { dedos.clear(); arrastra = varios = false; }
      if (e.target.closest('.vm-mandos, .vm-abajo, .vm-zonas') || (e.button && e.button !== 2)) return;
      dedos.set(e.pointerId, [...en(e), ...en(e), e.button]);
      soltarPunto();
      const numero = datos?.editando?.mueve && !datos.editando.poniendo && dedos.size === 1 && !e.button ? e.target.closest(trazando() ? '.vm-esquina, .vm-medio' : '.vm-punto, .vm-camara, .vm-puerta, .vm-gira') : null;
      if (numero?.classList.contains('vm-gira')) {
        const q = rotulos.find((r) => r.e === numero), o = base.get(datos.elegido).todo.position, c = q.gira;
        punto = { gira: c, x: o.x + c.x, z: o.z + c.z, de: suelo(...en(e)), en: [q.x, q.z], a: null };
      } else if (numero) {
        const q = rotulos.find((r) => r.e === numero);
        punto = { id: numero.dataset.id, x: q.x, z: q.z, de: suelo(...en(e)), a: null };
      }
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
      if (punto?.gira) {
        // A donde apunta el dedo, y en una cámara lo que se aleja o se acerca es lo que cambia su alcance.
        const [a, b] = suelo(x, y), c = punto.gira, dx = punto.en[0] + a - punto.de[0] - punto.x, dz = punto.en[1] + b - punto.de[1] - punto.z, m = lugarDe(elegido());
        const sale = Math.hypot(dx, dz) - Math.hypot(punto.en[0] - punto.x, punto.en[1] - punto.z), [min, max] = datos.editando.alcance;
        punto.a = { id: c.id, mira: Math.atan2(dx, dz) - (punta(c) - c.mira), alcance: c.alcance && dentroDe(c.alcance + sale, min * m.porMetro, max * m.porMetro) };
        llevada = punto.a;
        return moverMarca();
      }
      if (punto) {
        // Se lleva el número, no el mapa. Se busca cada vez: si llegó una actualización, es otro.
        const q = rotulos.find((r) => r.e.dataset.id === punto.id), [a, b] = suelo(x, y);
        punto.a = [punto.x + a - punto.de[0], punto.z + b - punto.de[1]];
        if (q) [q.x, q.z] = punto.a;
        if (datos.editando?.marcas || trazando()) {
          const o = base.get(datos.elegido).todo.position;
          llevada = { id: punto.id, x: punto.a[0] - o.x, z: punto.a[1] - o.z };
          return moverMarca();
        }
        return pintar();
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
    /** Lo que se estaba moviendo queda donde estaba, si no se soltó ahí a propósito. */
    const soltarPunto = () => {
      const iba = punto?.a;
      punto = null;
      if (!iba) return;
      if (llevada) { llevada = null; moverMarca(); } else rotular();
    };
    raiz.addEventListener('pointerup', (e) => {
      if (!punto?.a || !dedos.has(e.pointerId)) return;
      const s = elegido(), o = base.get(s.id).todo.position, { id, a, gira } = punto, m = lugarDe(s);
      punto = llevada = null;
      if (gira) return avisar('girarMarca', [a.id, Math.round(rumboDe(m, a.mira)) % 360, a.alcance && Math.round((a.alcance / m.porMetro) * 10) / 10]);
      avisar('moverPunto', [id, ...enMetros(s, [a[0] - o.x, a[1] - o.z])]);
    });
    raiz.addEventListener('pointercancel', soltarPunto);
    const soltar = (e) => { if (dedos.delete(e.pointerId) && arrastra) { ponerZonas(); if (!dedos.size) sombra(); } };
    raiz.addEventListener('pointerup', soltar);
    raiz.addEventListener('pointercancel', soltar);
    raiz.addEventListener('contextmenu', (e) => e.preventDefault());
    raiz.addEventListener('wheel', (e) => {
      e.preventDefault();
      const a = suelo(...en(e));
      mover(ojo.x, ojo.z, ojo.d * Math.exp(Math.max(-120, Math.min(120, e.deltaY)) * .0022));
      llevar(a, suelo(...en(e)));
      clearTimeout(rueda);
      rueda = setTimeout(() => { if (!quitado) sombra(); }, 180); // la sombra se vuelve a medir cuando la rueda para
    }, { passive: false });
    // Dos toques seguidos acercan.
    raiz.addEventListener('dblclick', (e) => {
      if (e.target.closest('button') || !elegido() || datos.editando?.poniendo) return;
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
      if (datos.editando) {
        const [x, z] = suelo(px, py);
        if (datos.editando.poniendo) avisar('ponerPunto', enMetros(uno, [x - p.x, z - p.z]));
        return;
      }
      let mejor = null, cerca = 34;
      uno.guardas.forEach((g, i) => {
        const [x, y] = enPantalla(p.x + b.lugares[i][0], SUELO + altoGuarda(uno) / 2, p.z + b.lugares[i][1]), d = Math.hypot(x - px, y - py);
        if (d < cerca) { cerca = d; mejor = g; }
      });
      if (mejor) avisar('guarda', mejor.id);
      else if (abierta) { abierta = null; rotular(); }
      return;
    }
    const [x, z] = suelo(px, py), s = datos.sitios.find((q) => { const { todo: { position: p }, media: [a, b] } = base.get(q.id); return Math.abs(x - p.x) < a + .4 && Math.abs(z - p.z) < b + .4; });
    if (s) avisar('sitio', s.id);
  }

  // ---------- lo que llega ----------
  function acomodarBases() {
    if (!datos.sitios.length) return;
    const uno = elegido() && base.get(elegido().id).todo.position, antes = uno?.clone();
    repartir();
    if (uno) { ojo.x += uno.x - antes.x; ojo.z += uno.z - antes.z; } // lo que se está mirando no se mueve de su lugar
  }

  function actualizar() {
    if (!R || !datos) return;
    const nuevo = datos.encuadre !== encuadre, firma = (s) => [mod(s)?.version, s.lat, s.lng, s.radio].join();
    if (nuevo) tanda++;
    raiz.classList.toggle('vm-completo', datos.completo);
    raiz.classList.toggle('vm-pc', datos.pc);
    raiz.classList.toggle('vm-poniendo', !!datos.editando?.poniendo);
    raiz.classList.toggle('vm-trazando', trazando());
    // En el teléfono la ficha monta 18 px sobre la escena. Si sube más de la mitad la tapa, pero no la vuelve a encuadrar.
    raiz.style.height = datos.pc ? '' : `max(100% + 18px, ${datos.fondo + 18}px)`;
    for (const [id, b] of base) {
      const s = datos.sitios.find((q) => q.id === id);
      if (nuevo || !s || b.firma !== firma(s)) { vaciar(b.todo); malla.remove(b.todo); base.delete(id); }
    }
    for (const s of datos.sitios) if (!base.has(s.id)) base.set(s.id, Object.assign(levantarMaqueta(s), { firma: firma(s) }));
    // Dibujar el contorno se hace desde arriba. Al salir, la escena vuelve a como estaba.
    let vuelve = null;
    if (trazando() && !antesDeTrazar) {
      const o = base.get(datos.elegido).todo.position;
      antesDeTrazar = { arriba, movido, zona, encuadre, sitio: datos.elegido, ojo: { ...ojo, x: ojo.x - o.x, z: ojo.z - o.z } };
      if (!arriba) { arriba = true; ponerPlano(); contar('plano', true); }
    } else if (!trazando() && antesDeTrazar) {
      vuelve = antesDeTrazar;
      antesDeTrazar = null;
      if (arriba !== vuelve.arriba) { arriba = vuelve.arriba; ponerPlano(); contar('plano', arriba); }
      if (vuelve.sitio !== datos.elegido || nuevo) vuelve = null;
    }
    acomodarBases();
    const uno = elegido(), hay = uno?.guardas.some((g) => g.id === datos.guarda), mira = uno && `${uno.id}|${hay ? datos.guarda : ''}|${mod(uno) && datos.marca != null ? datos.marca : ''}|${datos.ronda?.id ?? ''}|${datos.editando?.de ?? ''}`;
    const otraClase = !uno ? 't' : mod(uno) ? `m${uno.id}` : 's', cambio = mira !== foco, giro = otraClase !== clase || nuevo ? giroDe(otraClase) : ojo.az;
    if (cambio || nuevo) { abierta = null; desliza = null; seMovio(false); if (hay || datos.marca != null || otraClase !== clase) zona = 0; }
    clase = otraClase;
    const antes = ojo.az;
    ojo.az = giro; // el encuadre se mide ya con su giro
    const fin = datos.sitios.length ? meta() : { x: 0, z: 0, d: 200, alto: 1.5 };
    ojo.az = antes;
    // Su ubicación llega después de abrir la ficha: se encuadra otra vez, si nadie ha movido el mapa.
    const llega = !!datos.lugar && !ubicado && !movido;
    ubicado = !!datos.lugar;
    contarLoQueVen(uno);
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
    ponerLeyenda();
    mandos.ciegos.hidden = !(mod(uno) && datos.ciegos);
    ponerZonas();
    escalados = 0;
    rotular();
    notas();
    sombra();
    if (vuelve) {
      const o = base.get(uno.id).todo.position;
      vuelo++;
      zona = vuelve.zona;
      seMovio(vuelve.movido);
      Object.assign(ojo, vuelve.ojo, { x: vuelve.ojo.x + o.x, z: vuelve.ojo.z + o.z });
      ponerZonas();
      sombra();
    } else if (nuevo || cambio || llega) ir(!nuevo, fin, giro);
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
    if (!movido && !datos.editando) ir(false);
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
    raiz.append(lienzo, letreros, medidor, cabeza, chips, credito, leyenda);
    caja.style.position = 'relative';
    caja.style.overflow = 'clip'; // 'hidden' se deja correr al enfocar un letrero de la orilla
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
    /** El modelo ya aceptado de un sitio, o nulo si dejó de tenerlo. Llega antes que los datos que hablan de él. */
    modelo(id, json) {
      modelos.delete(id);
      if (json) try { modelos.set(id, Object.assign(preparar(JSON.parse(json)), { version: ++versiones })); } catch (e) { console.warn('Modelo que no se pudo preparar:', e); contar('sinModelo', id); }
    },
    datos(json) {
      const antes = datos;
      datos = JSON.parse(json);
      const sin = (d) => JSON.stringify({ ...d, ronda: d?.ronda?.id });
      try {
        // Mientras se reproduce una ronda solo cambia ella.
        if (R && antes?.ronda && datos.ronda && base.size && sin(antes) === sin(datos)) { ponerLeyenda(); pasoDeRonda(antes.ronda); } else actualizar();
      } catch (e) { caer(e); }
    },
    quitar,
  };
}
