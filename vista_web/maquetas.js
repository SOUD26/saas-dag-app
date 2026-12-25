// Maquetas hechas a mano, SOLO de los datos de ejemplo (`lib/vista/ejemplo.dart`). Entradas, cámaras y el lugar de cada puesto
// son parte del dibujo: la base todavía no los guarda, y en un sitio de staging nunca salen.
//
// Medidas: cada base va de -10 a 10; x hacia el este, z hacia el sur. Caja: [x, z, ancho, fondo, alto, material, desde qué altura].

const S = Math.PI, O = -Math.PI / 2; // hacia dónde mira una marca puesta en el borde sur o en el borde este

const casas = [4.9, -2.5, -8.1].flatMap((z) => [-7.4, -4, 4, 7.4].filter((x) => !(z > 4 && x === 4))
  .map((x) => [x, z, 2.5, z < -8 ? 1.9 : 2.4, 1.5, 'casa']));

export const MAQUETAS = {
  // Residencial Ejemplo Las Lomas
  s1: {
    cajas: [
      [0, 2, 2.6, 16, .12, 'via'], [0, 1, 17, 2.2, .12, 'via'], [0, -6, 17, 2.2, .12, 'via'],
      [-9.6, 0, .4, 19.6, 1.2, 'muro'], [9.6, -5.2, .4, 9.2, 1.2, 'muro'], [9.6, 6, .4, 7.6, 1.2, 'muro'], [9.3, 1, 1.6, 2.2, .12, 'via'],
      [0, -9.6, 19.6, .4, 1.2, 'muro'], [-5.8, 9.6, 8, .4, 1.2, 'muro'], [5.8, 9.6, 8, .4, 1.2, 'muro'],
      [4, 7.7, 1.9, 1.9, 2.1, 'pared'], [4, 7.7, 2.7, 2.7, .28, 'techo', 2.1], [.1, 8.9, 2.9, .2, .2, 'techo', 1.05], [1.6, 8.9, .35, .35, 1.3, 'techo'],
      ...casas,
    ],
    arboles: [[-2.2, 5], [2.3, 4.2], [-1.9, -3], [2.1, -3], [8.6, 3], [-8.6, 3.1], [-2, -8.6], [2, -8.4]],
    puestos: { 'Garita principal': [.3, 6.2], 'Ronda norte': [-5.4, 1], 'Garita de salida': [8.2, 1] },
    marcas: [
      { tipo: 'ambas', nombre: 'Entrada principal', x: 0, z: 9.3, mira: S },
      { tipo: 'salida', nombre: 'Portón de servicio', x: 9.2, z: -.6, mira: O },
      { tipo: 'camara', nombre: 'Cámara 1', x: -2.3, z: 9, mira: 2.35 },
      { tipo: 'camara', nombre: 'Cámara 2', x: 9.1, z: -6.6, mira: -1.25 },
    ],
  },
  // Ofibodega Ejemplo Norte
  s2: {
    cajas: [
      [2, 6.6, 15, 5.6, .12, 'via'], [-.4, -3.4, 15, 9.4, 4.4, 'pared'], [-.4, -3.4, 15.5, 9.9, .35, 'techo', 4.4],
      ...[-6, -3, 0, 3, 6].map((x) => [x - .4, -3.4, .35, 9.9, .3, 'pared', 4.75]),
      ...[-5.4, -1.9, 1.6, 5.1].map((x) => [x, 1.4, 2.3, .3, 2.6, 'hueco']),
      [-1.2, 7.8, 4.6, 1.7, 1.8, 'casa2'], [-1.2, 7.8, 4.6, 1.7, 1.8, 'muro', 1.85], [-7.4, 8.2, 1.7, 3, 1.8, 'casa2'],
      [3.2, 4.1, 1.8, 4.2, 2, 'pared', .4], [3.2, 6.9, 1.8, 1.4, 1.7, 'techo', .3], [8.5, 8.2, 1.3, 1.6, 2, 'pared'], [8.5, 8.2, 1.9, 2.2, .25, 'techo', 2],
    ],
    arboles: [[9, -8], [9, -5], [9, -2]],
    puestos: {},
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada de camiones', x: 4.9, z: 9.4, mira: S },
      { tipo: 'salida', nombre: 'Salida de camiones', x: -4.4, z: 9.4, mira: S },
      { tipo: 'camara', nombre: 'Cámara 1', x: 9.2, z: 3, mira: -.75 },
    ],
  },
  // Condominio Ejemplo El Parque
  s3: {
    cajas: [
      [0, 7.6, 19, 2.6, .12, 'via'], [6.6, 1.2, 2.4, 10.4, .12, 'via'],
      ...[[-5.6, -6, 6.6, 4.6, 7], [3.2, -6.4, 6.6, 4.6, 5]].flatMap(([x, z, w, d, h]) => [
        [x, z, w, d, h, 'pared'], [x, z, w + .4, d + .4, .3, 'techo', h],
        ...Array.from({ length: Math.floor((h - .6) / 1.6) }, (_, i) => [x, z, w + .12, d + .12, .7, 'hueco', .9 + i * 1.6]),
      ]),
      [-4.4, 1.4, 7.4, 4.4, .16, 'casa2'], [-4.4, 1.4, 6.6, 3.6, .19, 'agua'], [1.6, 1.2, 3, 3, .14, 'cancha'],
      [3.6, 5, 1.8, 1.8, 2, 'pared'], [3.6, 5, 2.5, 2.5, .26, 'techo', 2],
      ...[-2.6, 0, 2.6].map((z) => [8.8, z, 1.5, 1.2, .7, 'casa2', .1]),
    ],
    arboles: [[-8.8, 4.8], [-6, 5], [-1.6, 5], [-9, -1.4], [.2, -2.2], [1.6, 1.2], [9, -7]],
    puestos: { Garita: [2, 6.2] },
    marcas: [
      { tipo: 'ambas', nombre: 'Entrada principal', x: 6.6, z: 9.3, mira: S },
      { tipo: 'camara', nombre: 'Cámara 1', x: 9.2, z: 6, mira: -2.2 },
    ],
  },
  // Plaza Ejemplo Central
  s4: {
    cajas: [
      [2.4, 1.6, 14, 12.6, .12, 'via'], [2.2, -7, 14.8, 4, 3, 'pared'], [2.2, -7, 15.2, 4.4, .3, 'techo', 3],
      [-7.4, -1, 4, 16, 3, 'pared'], [-7.4, -1, 4.4, 16.4, .3, 'techo', 3],
      ...[-2.6, .2, 3, 5.8, 8.4].map((x) => [x, -4.95, 1.9, .2, 1.8, 'hueco', .1]), ...[-2, 1, 4].map((z) => [-5.35, z, .2, 1.9, 1.8, 'hueco', .1]),
      ...[-3.4, -1, 1.4, 3.8, 6.2, 8.6].map((x) => [x, .6, .1, 3.4, .14, 'linea']),
      ...[[-2.2, .7, 'casa2'], [2.6, .5, 'casa'], [5, .7, 'casa2'], [7.4, .6, 'pared']].map(([x, z, c]) => [x, z, 1.3, 2.4, .8, c, .1]),
      [1.6, 8.6, .35, .35, 4.6, 'techo'], [1.6, 8.6, 2.6, .35, 1.3, 'casa2', 4.4],
    ],
    arboles: [[-8.4, 8.6], [-6, 8.8], [9.2, 4.6]],
    puestos: { Entrada: [3.4, 6.2] },
    marcas: [
      { tipo: 'ambas', nombre: 'Entrada de carros', x: 7, z: 9.3, mira: S },
      { tipo: 'entrada', nombre: 'Entrada peatonal', x: -2.6, z: 9.3, mira: S },
      { tipo: 'salida', nombre: 'Salida de carga', x: 9.3, z: -1.6, mira: O },
      { tipo: 'camara', nombre: 'Cámara 1', x: 9.2, z: 8.8, mira: -2.5, alcance: 11 },
      { tipo: 'camara', nombre: 'Cámara 2', x: -4.7, z: 7.8, mira: 2.2, alcance: 10 },
    ],
  },
  // Torre Ejemplo Sur
  s5: {
    cajas: [
      [0, 8, 19, 2.6, .12, 'via'], [.8, -1.2, 11, 10, 1.8, 'pared'], [.8, -1.2, 6.6, 6.6, 15, 'pared', 1.8],
      ...[0, 1, 2, 3, 4, 5, 6].map((i) => [.8, -1.2, 6.75, 6.75, .9, 'hueco', 3 + i * 2]), [.8, -1.2, 3, 3, 1.2, 'techo', 16.8],
      [0, 4.4, 4.6, 1.6, .25, 'techo', 1.7], [-7.4, -3.4, 3.6, 12, .1, 'via'],
      ...[-8, -5.4, -2.8].map((z) => [-7.4, z, 1.5, 1.9, .8, 'casa2']), [-7.4, -8, 1.2, 1, .5, 'techo', .8],
    ],
    arboles: [[7.8, 4.8], [8.4, -7], [8.4, -3.6], [5, 5.6], [-3.6, 5.6]],
    puestos: { Recepción: [0, 6.6] },
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada peatonal', x: 1, z: 9.2, mira: S },
      { tipo: 'ambas', nombre: 'Rampa del parqueo', x: -7.4, z: 6.4, mira: S },
      { tipo: 'camara', nombre: 'Cámara 1', x: 4.8, z: 8.8, mira: -2.35 },
    ],
  },
  // Colegio Ejemplo
  s6: {
    cajas: [
      [4, 8, 3, 4, .12, 'via'], [0, -7, 17, 4, 3.6, 'pared'], [0, -7, 17.4, 4.4, .3, 'techo', 3.6],
      [-7, 1.2, 4, 12.4, 3.6, 'pared'], [-7, 1.2, 4.4, 12.8, .3, 'techo', 3.6],
      ...[-6, -3, 0, 3, 6].map((x) => [x, -4.9, 1.7, .2, 1.5, 'hueco', 1]), ...[-1, 2, 5].map((z) => [-4.9, z, .2, 1.7, 1.5, 'hueco', 1]),
      [4.4, 1.4, 7.6, 5, .14, 'cancha'], [4.4, 1.4, .15, 5, .16, 'linea'], [4.4, 1.4, 1.4, 1.4, .155, 'linea'],
      [7.6, 7.4, .14, .14, 6, 'techo'], [6.9, 7.4, 1.3, .06, .8, 'casa2', 5.1],
    ],
    arboles: [[-2.4, 6.4], [.6, 6.6], [-1.8, 2.6], [9, -2.6], [-9, 8.4]],
    puestos: { Entrada: [4, 8.2] },
    marcas: [
      { tipo: 'entrada', nombre: 'Entrada de alumnos', x: 4, z: 9.2, mira: S },
      { tipo: 'salida', nombre: 'Salida de buses', x: -2.6, z: 9, mira: S },
    ],
  },
};
