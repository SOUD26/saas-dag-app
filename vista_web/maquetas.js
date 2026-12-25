// Maquetas hechas a mano, SOLO de los datos de ejemplo (`lib/vista/ejemplo.dart`). Entradas, cámaras y el lugar de cada puesto
// son parte del dibujo: la base todavía no los guarda, y en un sitio de staging nunca salen.
//
// Medidas: cada base va de -10 a 10, a 3 m por unidad; x hacia el este, z hacia el sur. `en`: dónde va cada base entre todas.
// Caja: [x, z, ancho, fondo, alto, material, desde qué altura, giro]. Todos los sitios son inventados: aquí nunca va uno real.

const S = Math.PI, O = -Math.PI / 2; // hacia dónde mira una marca puesta en el borde sur o en el borde este

const casas = [4.9, -2.5, -8.1].flatMap((z) => [-7.4, -4, 4, 7.4].filter((x) => !(z > 4 && x === 4))
  .map((x) => [x, z, 2.5, z < -8 ? 1.9 : 2.4, 1.5, 'casa']));

/** Villas del Encino: un residencial grande, inventado. Sus medidas van a 3 m por unidad y se reducen para caber en la base. */
function grande() {
  const K = .0555, X0 = 31, Z0 = 2, en = ([x, z]) => [(x - X0) * K, (z - Z0) * K];
  let azar = 7;
  const al = (a, b) => a + (b - a) * ((azar = (azar * 16807) % 2147483647) / 2147483647);
  const cajas = [], arboles = [], terrenos = [], ciegos = [];
  const caja = (x, z, w, d, alto, material, y = 0, giro = 0) => { const [a, b] = en([x, z]); cajas.push([a, b, w * K, d * K, alto * K, material, y * K, giro]); };
  const calle = (a, z, w, sola = true) => {
    const l = Math.hypot(z[0] - a[0], z[1] - a[1]), g = -Math.atan2(z[1] - a[1], z[0] - a[0]);
    caja((a[0] + z[0]) / 2, (a[1] + z[1]) / 2, l + w, w, .12, 'via', 0, g);
    const n = Math.max(1, Math.round(l / 6));
    if (sola) for (let i = 0; i < n; i++) { const f = (i + .5) / n, [x, y] = en([a[0] + (z[0] - a[0]) * f, a[1] + (z[1] - a[1]) * f]); ciegos.push([x, y, g, (l / n) * K, w * K]); }
  };
  // Cada fase: centro, giro, medio ancho, medio fondo, calles y qué calles recorre su guarda.
  const fases = [['Fase 1', 34, -54, .16, 62, 44, 5], ['Fase 2', -58, -30, -.22, 34, 50, 6], ['Fase 3', 18, 84, .09, 54, 34, 5]], rondas = {}, zonas = [];
  for (const [nombre, cx, cz, g, a, b, n] of fases) {
    const c = Math.cos(g), s = Math.sin(g), p = (x, z) => [cx + x * c + z * s, cz - x * s + z * c];
    terrenos.push([[-a, -b + 10], [-a + 14, -b], [a - 6, -b], [a, -b + 16], [a, b], [-a, b]].map(([x, z]) => en(p(x, z))));
    const y = (i) => -b + 9 + (i * (2 * b - 18)) / (n - 1);
    for (let i = 0; i < n; i++) {
      calle(p(-a + 5, y(i)), p(a - 5, y(i)), 2.4, i % 2 === 1);
      for (const lado of [-1, 1]) for (let x = -a + 6; x < a - 5; x += al(4.6, 6.6)) {
        const z = y(i) + lado * 4.1;
        if (Math.abs(x) < 3.4 || z < -b + 3 || z > b - 2.4 || (i === 2 && lado === 1 && Math.abs(x - 14) < 9) || al(0, 1) < .1) continue;
        const w = al(3.4, 4.9), d = al(3, 3.8), [hx, hz] = p(x, z);
        caja(hx, hz, w, d, 1.8, 'casa', 0, g);
      }
    }
    calle(p(0, y(0)), p(0, y(n - 1)), 2.8, false);
    for (let i = 0; i < 9; i++) arboles.push(en(p(14 + al(-6, 6), y(2) + al(2.6, 6))));
    const q = [['Entrada', 0, y(n - 1)], ['Esquina sur', a - 8, y(n - 1)], ['Calle este', a - 8, y(2)], ['Parque', 8, y(2)], ['Fondo norte', 0, y(0)], ['Muro oeste', -a + 8, y(0)], ['Calle oeste', -a + 8, y(2)]];
    const paso = (x0, z0, x1, z1) => (z0 === z1 || x0 === x1 ? [[x1, z1]] : [[0, z0], [0, z1], [x1, z1]]), camino = [[0, y(n - 1)]];
    for (let i = 1; i < q.length; i++) camino.push(...paso(q[i - 1][1], q[i - 1][2], q[i][1], q[i][2]));
    rondas[nombre] = { puntos: q.map(([t, x, z]) => [t, ...en(p(x, z))]), camino: camino.map(([x, z]) => en(p(x, z))) };
    zonas.push([nombre, ...en([cx, cz]), 2 * a * K, 2 * b * K]);
  }
  // La calle de entrada, el puente a la Fase 3 y los caminos de afuera.
  for (const [a, z] of [[[136, -34], [96, -44]], [[-22, -30], [-28, -34]], [[24, -10], [22, 46]]]) calle(a, z, 3.2, false);
  caja(134.5, -39, 4.2, 4.2, 2.1, 'pared'); caja(134.5, -39, 5.6, 5.6, .5, 'techo', 2.1);
  const fuera = [[[150, -190], [146, -90], [148, -34], [142, 40], [156, 120], [150, 200]], [[148, -34], [190, -60], [260, -58]], [[142, 40], [100, 128], [20, 140], [-70, 120], [-150, 132]], [[-150, 132], [-128, 20], [-150, -90], [-110, -190]], [[146, -90], [60, -128], [-40, -122], [-150, -90]]].map((l) => l.map(en));
  zonas.unshift(['Garita', ...en([138, -36]), 30 * K, 24 * K]);
  const m = (tipo, nombre, x, z, mira, alcance) => ({ tipo, nombre, x: en([x, z])[0], z: en([x, z])[1], mira, alcance: alcance && alcance * K });
  const [g1, f1, f2, f3, v] = [[136, -34], [41, -56], [-60, -20], [22, 86], [-44, .6]].map(en);
  return {
    en: [-13, 26], grande: K, cajas, arboles, terrenos, fuera, ciegos, rondas, zonas,
    puestos: { Garita: g1, 'Fase 1': f1, 'Fase 2': f2, 'Fase 3': f3 }, fueraDePuesto: { 'Fase 2': v },
    marcas: [
      m('ambas', 'Entrada principal', 146, -34, O), m('ambas', 'Puente a Fase 3', 23, 20, 0),
      m('camara', 'Cámara garita', 131, -32, 1.6, 16), m('camara', 'Cámara parque', 38, -64, .36, 18), m('camara', 'Cámara Fase 2', -66, -24, 1.2, 16), m('camara', 'Cámara Fase 3', 12, 78, .8, 20),
    ],
  };
}

export const MAQUETAS = {
  // Residencial Los Pinos
  pinos: {
    en: [-13, 0],
    cajas: [
      [0, 2, 2.6, 16, .12, 'via'], [0, 1, 17, 2.2, .12, 'via'], [0, -6, 17, 2.2, .12, 'via'],
      [-9.6, 0, .4, 19.6, 1.2, 'muro'], [9.6, -5.2, .4, 9.2, 1.2, 'muro'], [9.6, 6, .4, 7.6, 1.2, 'muro'], [9.3, 1, 1.6, 2.2, .12, 'via'],
      [0, -9.6, 19.6, .4, 1.2, 'muro'], [-5.8, 9.6, 8, .4, 1.2, 'muro'], [5.8, 9.6, 8, .4, 1.2, 'muro'],
      [4, 7.7, 1.9, 1.9, 2.1, 'pared'], [4, 7.7, 2.7, 2.7, .28, 'techo', 2.1], [.1, 8.9, 2.9, .2, .2, 'techo', 1.05], [1.6, 8.9, .35, .35, 1.3, 'techo'],
      ...casas,
    ],
    arboles: [[-2.2, 5], [2.3, 4.2], [-1.9, -3], [2.1, -3], [8.6, 3], [-8.6, 3.1], [-2, -8.6], [2, -8.4]],
    puestos: { Garita: [0.3, 6.2], 'Fase 1': [-5.4, 1], 'Fase 2': [.2, -2.6] },
    pasos: [[-5.4, 1], [-9, 1], [-9, -6], [9, -6], [9, 1], [0, 1], [0, 3.4], [-1.1, 6], [0, 3.6], [0, 1], [-5.4, 1]], // por dónde pasaron las rondas de hoy
    rondas: {
      'Fase 1': {
        puntos: [['Muro oeste', -9, 1], ['Esquina norte', -9, -6], ['Parque', 0, -6], ['Cisterna', 9, -6], ['Portón de servicio', 9, 1], ['Garita', -1.1, 6]],
        camino: [[-9, 1], [-2, -1], [-2, -4], [-9, -6], [0, -6], [9, -6], [2, -4], [2, -1], [9, 1], [-1.1, 6]],
      },
    },
    aro: ['Fase 2', 5.6, -5.4], // su puesto: él camina adentro
    marcas: [
      { tipo: 'ambas', nombre: 'Entrada principal', x: 0, z: 9.3, mira: S },
      { tipo: 'salida', nombre: 'Portón de servicio', x: 9.2, z: 1, mira: O },
      { tipo: 'camara', nombre: 'Cámara 1', x: -2.3, z: 9, mira: 2.35 },
      { tipo: 'camara', nombre: 'Cámara 2', x: 9.1, z: -6.6, mira: -1.25 },
    ],
  },
  // Bodega Norte
  bodega: {
    en: [13, -26],
    cajas: [
      [2, 6.6, 15, 5.6, .12, 'via'], [-.4, -3.4, 15, 9.4, 4.4, 'pared'], [-.4, -3.4, 15.5, 9.9, .35, 'techo', 4.4],
      ...[-6, -3, 0, 3, 6].map((x) => [x - .4, -3.4, .35, 9.9, .3, 'pared', 4.75]),
      ...[-5.4, -1.9, 1.6, 5.1].map((x) => [x, 1.4, 2.3, .3, 2.6, 'hueco']),
      [-1.2, 7.8, 4.6, 1.7, 1.8, 'casa2'], [-1.2, 7.8, 4.6, 1.7, 1.8, 'muro', 1.85], [-7.4, 8.2, 1.7, 3, 1.8, 'casa2'],
      [3.2, 4.1, 1.8, 4.2, 2, 'pared', .4], [3.2, 6.9, 1.8, 1.4, 1.7, 'techo', .3], [8.5, 8.2, 1.3, 1.6, 2, 'pared'], [8.5, 8.2, 1.9, 2.2, .25, 'techo', 2],
    ],
    arboles: [[9, -8], [9, -5], [9, -2]],
    puestos: { Portón: [6.6, 8], Patio: [-5.5, 5.6] },
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada de camiones', x: 4.9, z: 9.4, mira: S },
      { tipo: 'salida', nombre: 'Salida de camiones', x: -4.4, z: 9.4, mira: S },
      { tipo: 'camara', nombre: 'Cámara 1', x: 9.2, z: 3, mira: -.75 },
    ],
  },
  // Plaza La Ceiba
  plaza: {
    en: [13, 26],
    cajas: [
      [2.4, 1.6, 14, 12.6, .12, 'via'], [2.2, -7, 14.8, 4, 3, 'pared'], [2.2, -7, 15.2, 4.4, .3, 'techo', 3],
      [-7.4, -1, 4, 16, 3, 'pared'], [-7.4, -1, 4.4, 16.4, .3, 'techo', 3],
      ...[-2.6, .2, 3, 5.8, 8.4].map((x) => [x, -4.95, 1.9, .2, 1.8, 'hueco', .1]), ...[-2, 1, 4].map((z) => [-5.35, z, .2, 1.9, 1.8, 'hueco', .1]),
      ...[-3.4, -1, 1.4, 3.8, 6.2, 8.6].map((x) => [x, .6, .1, 3.4, .14, 'linea']),
      ...[[-2.2, .7, 'casa2'], [2.6, .5, 'casa'], [5, .7, 'casa2'], [7.4, .6, 'pared']].map(([x, z, c]) => [x, z, 1.3, 2.4, .8, c, .1]),
      [1.6, 8.6, .35, .35, 4.6, 'techo'], [1.6, 8.6, 2.6, .35, 1.3, 'casa2', 4.4],
    ],
    arboles: [[-8.4, 8.6], [-6, 8.8], [9.2, 4.6]],
    puestos: { Parqueo: [3.4, 6.2], Locales: [-3.9, -2.6] },
    pasos: [], // por dónde pasaron las rondas de hoy
    rondas: {
      Locales: {
        puntos: [['Farmacia', -4.9, -4], ['Banco', 7.4, -4], ['Carga y descarga', 9.3, 3], ['Baños', -4.9, 5.5]],
        camino: [[-4.9, -4], [7.4, -4], [9.3, 3], [-4.9, 5.5]],
      },
    },
    marcas: [
      { tipo: 'ambas', nombre: 'Entrada de carros', x: 7, z: 9.3, mira: S },
      { tipo: 'entrada', nombre: 'Entrada peatonal', x: -2.6, z: 9.3, mira: S },
      { tipo: 'salida', nombre: 'Salida de carga', x: 9.3, z: -1.6, mira: O },
      { tipo: 'camara', nombre: 'Cámara 1', x: 9.2, z: 8.8, mira: -2.5, alcance: 11 },
      { tipo: 'camara', nombre: 'Cámara 2', x: -4.7, z: 7.8, mira: 2.2, alcance: 10 },
    ],
  },
  // Torre Sol
  torre: {
    en: [-13, -26],
    cajas: [
      [0, 8, 19, 2.6, .12, 'via'], [.8, -1.2, 11, 10, 1.8, 'pared'], [.8, -1.2, 6.6, 6.6, 15, 'pared', 1.8],
      ...[0, 1, 2, 3, 4, 5, 6].map((i) => [.8, -1.2, 6.75, 6.75, .9, 'hueco', 3 + i * 2]), [.8, -1.2, 3, 3, 1.2, 'techo', 16.8],
      [0, 4.4, 4.6, 1.6, .25, 'techo', 1.7], [-7.4, -3.4, 3.6, 12, .1, 'via'],
      ...[-8, -5.4, -2.8].map((z) => [-7.4, z, 1.5, 1.9, .8, 'casa2']), [-7.4, -8, 1.2, 1, .5, 'techo', .8],
    ],
    arboles: [[7.8, 4.8], [8.4, -7], [8.4, -3.6], [5, 5.6], [-3.6, 5.6]],
    puestos: { Recepción: [0, 6.6], Parqueo: [-7.6, 1] },
    pasos: [[-7.6, 1], [-7.4, -5.6], [-7, 1.2], [-5, 5.6], [-.6, 5.6], [.8, 4], [.8, -1.2], [-1.5, 1], [.8, -1.2], [3, -3.3], [.8, -1.2], [3.2, 1.2]], // por dónde pasaron las rondas de hoy
    rondas: {
      Parqueo: {
        puntos: [['Fondo del parqueo', -7.4, -5.6], ['Recepción', -0.6, 5.6], ['Piso 3', -1.5, 1], ['Piso 6', 3, -3.3], ['Azotea', 3.2, 1.2]],
        camino: [[-7.4, -5.6], [-0.6, 5.6], [-1.5, 1], [3, -3.3], [3.2, 1.2]],
      },
    },
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada peatonal', x: 1, z: 9.2, mira: S },
      { tipo: 'ambas', nombre: 'Rampa del parqueo', x: -7.4, z: 6.4, mira: S },
      { tipo: 'camara', nombre: 'Cámara 1', x: 4.8, z: 8.8, mira: -2.35 },
    ],
  },
  // Colegio Monte Alto
  colegio: {
    en: [13, 0],
    cajas: [
      [4, 8, 3, 4, .12, 'via'], [0, -7, 17, 4, 3.6, 'pared'], [0, -7, 17.4, 4.4, .3, 'techo', 3.6],
      [-7, 1.2, 4, 12.4, 3.6, 'pared'], [-7, 1.2, 4.4, 12.8, .3, 'techo', 3.6],
      ...[-6, -3, 0, 3, 6].map((x) => [x, -4.9, 1.7, .2, 1.5, 'hueco', 1]), ...[-1, 2, 5].map((z) => [-4.9, z, .2, 1.7, 1.5, 'hueco', 1]),
      [4.4, 1.4, 7.6, 5, .14, 'cancha'], [4.4, 1.4, .15, 5, .16, 'linea'], [4.4, 1.4, 1.4, 1.4, .155, 'linea'],
      [7.6, 7.4, .14, .14, 6, 'techo'], [6.9, 7.4, 1.3, .06, .8, 'casa2', 5.1],
    ],
    arboles: [[-2.4, 6.4], [.6, 6.6], [-1.8, 2.6], [9, -2.6], [-9, 8.4]],
    puestos: { Entrada: [4, 8.2], Patio: [1.6, -1] },
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada de alumnos', x: 4, z: 9, mira: S },
      { tipo: 'salida', nombre: 'Salida de buses', x: -2.6, z: 9, mira: S },
    ],
  },
  encino: grande(),
};
