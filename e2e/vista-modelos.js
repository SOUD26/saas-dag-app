// Dos sitios INVENTADOS con su modelo 3D (docs/disenos/vista-sitios-modelados.md), para las pruebas de la vista: un residencial
// grande y unas bodegas. El repositorio es público: aquí nunca va un sitio real, ni sus formas, medidas o nombre.
//
// Medidas en metros; x al este, z al sur.
const { en, guarda, sitio, LUGAR } = require('./vista-falsos');

const red = (v) => Math.round(v * 100) / 100;

/** Villas del Encino. Se arma con una cuenta fija: siempre sale igual. */
function residencial() {
  let azar = 7;
  const al = (a, b) => a + (b - a) * ((azar = (azar * 16807) % 2147483647) / 2147483647);
  const m = {
    version: 1, origen: { x: 0, z: 0, giro: 0 }, centro: [93, 6],
    vista: { escala: .0555, alto: 1.7, sube: .042, persona: 3, giro: [.12, .72], limites: [-300, 480, -330, 390], mira: [[90, 6, 1860, 0], [72, 6, 2070, 1800]] },
    suelo: [], calles: [], afuera: [], redondos: [], arboles: [], casas: [], muros: [], recorridos: {}, zonas: [['Garita', 414, -108, 90, 72]],
  };
  const calle = (ancho, ...camino) => m.calles.push([ancho, camino]);
  // Cada fase: centro, giro, medio ancho, medio fondo y cuántas calles.
  for (const [nombre, cx, cz, g, a, b, n] of [['Fase 1', 102, -162, .16, 186, 132, 5], ['Fase 2', -174, -90, -.22, 102, 150, 6], ['Fase 3', 54, 252, .09, 162, 102, 5]]) {
    const c = Math.cos(g), s = Math.sin(g), p = (x, z) => [red(cx + x * c + z * s), red(cz - x * s + z * c)];
    const borde = [[-a, -b + 30], [-a + 42, -b], [a - 18, -b], [a, -b + 48], [a, b], [-a, b]].map((q) => p(...q));
    m.suelo.push({ borde, material: nombre === 'Fase 2' ? 'lote2' : 'lote', alto: 0 });
    m.muros.push({ camino: [...borde, borde[0]], alto: 2.4, grueso: .9, material: 'muro' });
    const y = (i) => -b + 27 + (i * (2 * b - 54)) / (n - 1);
    for (let i = 0; i < n; i++) {
      calle(7.2, p(-a + 15, y(i)), p(a - 15, y(i)));
      for (const lado of [-1, 1]) for (let x = -a + 18; x < a - 15; x += al(13.8, 19.8)) {
        const z = y(i) + lado * 12.3;
        if (Math.abs(x) < 10.2 || z < -b + 9 || z > b - 7.2 || (i === 2 && lado === 1 && Math.abs(x - 42) < 27) || al(0, 1) < .1) continue;
        const w = red(al(10.2, 14.7)), d = red(al(9, 11.4));
        m.casas.push([...p(x, z), w, d, g]);
      }
    }
    calle(8.4, p(0, y(0)), p(0, y(n - 1)));
    m.redondos.push([...p(42, y(2) + 13), 16, 6, 'verde']);
    for (let i = 0; i < 9; i++) m.arboles.push(p(42 + al(-18, 18), y(2) + al(7.8, 18)));
    const q = [['Entrada', 0, y(n - 1)], ['Esquina sur', a - 24, y(n - 1)], ['Calle este', a - 24, y(2)], ['Parque', 24, y(2)], ['Fondo norte', 0, y(0)], ['Muro oeste', -a + 24, y(0)], ['Calle oeste', -a + 24, y(2)]];
    const paso = (x0, z0, x1, z1) => (z0 === z1 || x0 === x1 ? [[x1, z1]] : [[0, z0], [0, z1], [x1, z1]]), camino = [[0, y(n - 1)]];
    for (let i = 1; i < q.length; i++) camino.push(...paso(q[i - 1][1], q[i - 1][2], q[i][1], q[i][2]));
    m.recorridos[nombre] = { puntos: q.map(([t, x, z]) => [t, ...p(x, z)]), camino: camino.map((v) => p(...v)) };
    m.zonas.push([nombre, cx, cz, 2 * a, 2 * b]);
  }
  calle(9.6, [408, -102], [288, -132]);
  calle(9.6, [-66, -90], [-84, -102]);
  m.puente = { camino: [[72, -30], [70, 60], [66, 138]], ancho: 10.8 };
  m.huecos = [[288, -132, 20], [72, -30, 20], [66, 138, 24]];
  m.piezas = [[403.5, -117, 12.6, 12.6, 6.3, 'pared', 0], [403.5, -117, 16.8, 16.8, 1.5, 'techo', 6.3]];
  m.afuera = [[[450, -570], [438, -270], [444, -102], [426, 120], [468, 360], [450, 600]], [[444, -102], [570, -180], [780, -174]], [[426, 120], [300, 384], [60, 420], [-210, 360], [-450, 396]],
    [[-450, 396], [-384, 60], [-450, -270], [-330, -570]], [[438, -270], [180, -384], [-120, -366], [-450, -270]]].map((l) => [12, l]);
  m.puestos = { Garita: [408, -102], 'Fase 1': [123, -168], 'Fase 2': [-180, -60], 'Fase 3': [66, 258] };
  const fila = (color, mas) => ({ color, tez: '#a56a45', documentos: 'Al día', ...mas });
  m.muestra = {
    supervisor: 'Rosa', ingresos: '12 visitas, 3 adentro',
    puestos: {
      Garita: fila('#a0714f'), 'Fase 1': fila('#0f9db8'), 'Fase 3': fila('#7c5cfc'),
      'Fase 2': fila('#d6409f', { faltas: 1, aviso: { minutos: 7, corto: 'Fuera del puesto, 7 min', titulo: 'Fuera del puesto', detalle: 'Está a 60 m de su puesto.', falta: 'Falta que alguien diga que va o que lo llame.', donde: 'A 60 m de su puesto', en: [-132, 2] } }),
    },
  };
  m.credito = '© Mapa inventado';
  m.fuente = 'Las calles y las casas de este sitio son inventadas.';
  return m;
}

/** Bodega Norte: tres naves, una de costado, y su patio. */
function bodegas() {
  const nave = (x, z, ancho, largo, giro, claros) => ({ x, z, ancho, largo, hombro: 7, punta: 8.5, zocalo: 2, giro, claros });
  const patio = [[-60, -4], [44, -4], [44, 30], [-60, 30]];
  return {
    version: 1, origen: { x: 0, z: 0, giro: .3 }, centro: [0, 0], toque: 'Toque el guarda o un portón',
    vista: { escala: .6, alto: 1, sube: 0, placa: [70.8, 31.8], persona: 1.8, giro: [.4, .5], limites: [-90, 90, -60, 60], cabe: [66, 42] },
    suelo: [{ borde: [[-66, -40], [60, -40], [60, 36], [-66, 36]], material: 'lote', alto: 0 }, { borde: [[48, -40], [60, -40], [60, 36], [48, 36]], material: 'via', alto: .09 }, { borde: patio, material: 'cemento', alto: .1 }],
    naves: [nave(-40, -20, 24, 30, 0, [[1, 4], [-1, -8]]), nave(-14, -20, 24, 30, 0, [[1, -5]]), nave(22, -20, 24, 44, 1.5708, [])],
    muros: [{ camino: [[46, 16], [46, 34], [-64, 34], [-64, -36]], alto: 3, grueso: .3, material: 'block' }],
    portones: [[46, 4, 10, 1.5708], [46, 13, 4.5, 1.5708]],
    piezas: [[-40, -4.8, 5, .3, 4.6, 'orilla', 0], [-14, -4.8, 5, .3, 4.6, 'orilla', 0], [40, -1, 4, 4, .2, 'azul', 2.4]],
    puestos: { Portón: [40, 6] },
    medidas: { datos: [['Naves', '3'], ['Alto', '8.5 m en la punta']], nota: 'Medidas inventadas.' },
    muestra: { ingresos: 'Sin datos todavía', puestos: { Portón: { color: '#7c5cfc', tez: '#a56a45', documentos: 'Al día' } } },
  };
}

/** Lo mínimo que la escena sabe levantar: un pedazo de suelo y una casa. */
function casiVacio() {
  const nada = ['casas', 'naves', 'calles', 'afuera', 'redondos', 'arboles', 'muros', 'huecos', 'portones', 'piezas', 'zonas', 'rutas'];
  return {
    ...Object.fromEntries(nada.map((k) => [k, []])), origen: { x: 0, z: 0, giro: 0 }, centro: [0, 0], puestos: {}, recorridos: {},
    vista: { escala: 1, alto: 1, sube: 0, persona: 2, giro: [0, .5], limites: [-50, 50, -50, 50] },
    suelo: [{ borde: [[-40, -40], [40, -40], [40, 40]], material: 'lote', alto: 0 }], casas: [[0, 0, 8, 8, 0]],
  };
}

const DEMO = 'de300000-0000-4000-8000-000000000001';
/** Metros al este y al sur del pin, a la coordenada que guarda la base. */
const lejos = ({ lat, lng }, este, sur) => ({ lat: lat - sur / 110540, lng: lng + este / (111320 * Math.cos((lat * Math.PI) / 180)) });
/** Dónde cae un punto del modelo con el sitio en ese pin. */
function enElMundo(modelo, [x, z], pin = LUGAR) {
  const { x: ox, z: oz, giro } = modelo.origen, a = x - ox, b = z - oz, c = Math.cos(giro), s = Math.sin(giro);
  return lejos(pin, a * c - b * s, a * s + b * c);
}

/** Una entrada o cámara como la guarda la base, puesta en un lugar del modelo y mirando a tantos grados del norte. */
const marcaFalsa = (modelo, id, kind, name, en, heading, range_m = null) => ({ id, kind, name, ...enElMundo(modelo, en), heading, range_m, active: true });
/** Las de los dos sitios. La garita y el portón de la entrada los ve una cámara; el Puente a Fase 3, ninguna. */
const marcasGrande = (m) => ({ sin_camaras: false, marcas: [
  marcaFalsa(m, 'm1', 'ambas', 'Entrada principal', [438, -102], 270), marcaFalsa(m, 'm2', 'ambas', 'Puente a Fase 3', [69, 60], 180),
  marcaFalsa(m, 'm3', 'camara', 'Cámara garita', [393, -96], 88, 48), marcaFalsa(m, 'm4', 'camara', 'Cámara parque', [114, -192], 159, 54),
  marcaFalsa(m, 'm5', 'camara', 'Cámara Fase 2', [-198, -72], 111, 48), marcaFalsa(m, 'm6', 'camara', 'Cámara Fase 3', [36, 234], 134, 60),
] });
const marcasChico = (m) => ({ sin_camaras: true, marcas: [marcaFalsa(m, 'n1', 'ambas', 'Portón grande', [51, 4], 287), marcaFalsa(m, 'n2', 'salida', 'Salida de visitas', [51, 13], 287)] });

const SIN_RONDAS = { estado: 'encendidas', by_post: true, manages: true, puntos: [], rondas: [], lecturas: [] };
/** Una ronda de esos puntos. `leidos`: minutos después de empezar, uno por punto; null si no lo leyó; un objeto cambia lo que haga falta. */
function rondaFalsa(id, guarda, puesto, puntos, empieza, leidos, mas) {
  const minuto = (m) => en(empieza + m / 60);
  const points = puntos.map(({ post_id, ...p }, i) => {
    const l = leidos[i] ?? null, dado = l && typeof l === 'object' ? l : { at: l };
    return { ...p, by: dado.at == null ? null : guarda, method: dado.at == null ? null : 'qr', late: false, far: false, attempt: null, ...dado, at: dado.at == null ? null : minuto(dado.at) };
  });
  return { id, post_id: puntos[0].post_id, post: puesto, guard_id: guarda, due_at: en(empieza), expires_at: minuto(30), status: 'done', held: false, total: puntos.length, alert_open: null, points, ...mas };
}
/** Las de dos puestos: una a medias y otras que ya terminaron, cada una de una forma. */
function rondasFalsas(puntos) {
  const f1 = puntos.filter((p) => p.post_id === 'p2'), f2 = puntos.filter((p) => p.post_id === 'p3');
  const seguidos = (l, cada = 3) => l.map((_, i) => 2 + i * cada), hasta = (l, n) => seguidos(l).map((m, i) => (i < n ? m : null));
  const rondas = [
    rondaFalsa('a1', 'g2', 'Fase 1', f1, -.2, hasta(f1, 3), { status: 'pending' }),
    rondaFalsa('a2', 'g2', 'Fase 1', f1, -2, seguidos(f1)),
    rondaFalsa('a3', 'g2', 'Fase 1', f1, -4, seguidos(f1).map((m, i) => (i === 1 ? null : m)), { status: 'missed', alert_open: true }),
    rondaFalsa('b1', 'g3', 'Fase 2', f2, -1, seguidos(f2).map((m, i) => (i === 1 ? { at: null, attempt: { at: en(-.9), by: 'g3', why: 'lejos' } } : m)), { status: 'missed', alert_open: false }),
  ];
  return { ...SIN_RONDAS, puntos, rondas, lecturas: rondas[0].points.filter((p) => p.at).map((p) => ({ guard_id: 'g2', name: p.name, scanned_at: p.at, lat: p.lat, lng: p.lng })) };
}

/**
 * Un guarda que camina: una lectura cada 20 s por esa línea del modelo, hasta ahora. `hueco`: entre qué partes de la línea (0 a 1) no hubo.
 * Con esto se arma lo que contestan `guard_place` y `round_path`.
 */
function caminando(modelo, linea, { desde = -.2, hasta = 0, hueco = null } = {}) {
  const largos = linea.slice(1).map((b, i) => Math.hypot(b[0] - linea[i][0], b[1] - linea[i][1])), total = largos.reduce((a, b) => a + b, 0);
  const a = (k) => {
    let falta = total * k, i = 0;
    while (i < largos.length - 1 && falta > largos[i]) falta -= largos[i++];
    const [p, q] = [linea[i], linea[i + 1]], f = largos[i] ? falta / largos[i] : 0;
    return [p[0] + (q[0] - p[0]) * f, p[1] + (q[1] - p[1]) * f];
  };
  const n = Math.round((hasta - desde) * 180), pasos = [];
  let salto = false;
  for (let i = 0; i <= n; i++) {
    const k = i / n;
    if (hueco && k > hueco[0] && k < hueco[1]) { salto = true; continue; }
    pasos.push({ a: en(desde + (hasta - desde) * k), ...enElMundo(modelo, a(k)), margen: 12, floja: false, hueco: salto });
    salto = false;
  }
  return pasos;
}
/** Lo que contesta `guard_place` por alguien que venía por ahí. */
function lugarFalso(pasos, mas = {}) {
  const u = pasos.at(-1);
  return {
    estado: 'ok', ultima: { a: u.a, llego: u.a, tarde: false, falsa: false, ubico: true }, lugar: { a: u.a, lat: u.lat, lng: u.lng, margen: 15, lado: 'dentro', floja: false },
    antes: pasos.slice(-10, -1).filter((_, i) => i % 3 === 0), rumbo: null, hacia: null, internet: { estado: 'con', barras: 3, compania: 'Tigo' }, apagados: [],
    zona: { gps: 'casi_nunca', internet: 'a_veces' }, frase: 'Está dentro del sitio, contando el margen de error.', ...mas,
  };
}

/** Lo que contesta la base simulada: la empresa Demo con los dos sitios, cinco guardas, sus rondas y sus incidentes. */
function demoFalsa({ grande = residencial(), chico = bodegas(), nombres = ['Villas del Encino', 'Bodega Norte'], gente = [['Garita', 'Hugo', 'Berta'], ['Fase 1', 'Noemí', 'Karla'], ['Fase 2', 'Óscar', 'Raúl'], ['Fase 3', 'Delia', 'Saúl'], ['Portón', 'Abner', 'Rufino']], direcciones = ['Km 40, carretera inventada', 'Zona 12, bodega 4'] } = {}) {
  const turno = (dias = 1) => ({ shift: { starts_at: en(-6), ends_at: en(6), block_end: en(6 + 24 * (dias - 1)), block_days: dias } });
  const uno = ([puesto, nombre, relevo], i, dias) => guarda(`g${i + 1}`, nombre, puesto, { post_id: `p${i + 1}`, since: en(-6.1), duty: { ...turno(dias), relief: { name: relevo, starts_at: en(6 + 24 * ((dias ?? 1) - 1)) }, covering: null } });
  const de = gente.map((g, i) => uno(g, i, i === 4 ? 5 : 1));
  const puntos = Object.entries(grande.recorridos).flatMap(([puesto, r], i) => r.puntos.map(([name, x, z], n) => ({ id: `r${i}-${n}`, name, post_id: `p${i + 2}`, ...enElMundo(grande, [x, z]) })));
  const q = (n, mas) => Object.assign([...Array(n)].map((_, i) => mas(i)));
  return {
    empresa: { id: DEMO, name: 'Demo' },
    sitios: [
      sitio('s1', nombres[0], { address: direcciones[0], posts: 4, on_duty: de.slice(0, 4), next_shift: { name: gente[0][2], starts_at: en(6) } }),
      sitio('s2', nombres[1], { address: direcciones[1], posts: 1, on_duty: de.slice(4), next_shift: { name: gente[4][2], starts_at: en(102) } }),
    ],
    lugares: { s1: { radius_m: 600 }, s2: { radius_m: 100 } },
    modelos: { s1: grande, s2: chico },
    'rpc/site_guard_presence': (u, cuerpo) => q(5, (i) => ({ guard_id: `g${i + 1}`, inside_site: true, seen_at: en(-.01), battery: 80 - i * 6, charging: false, distance_m: 40 })).filter((_, i) => (cuerpo.p_site === 's1') === i < 4),
    'rpc/site_rounds': (u, cuerpo) => (cuerpo.p_site === 's1' ? rondasFalsas(puntos) : { ...SIN_RONDAS, estado: 'apagadas' }),
    'rpc/site_marks_view': (u, cuerpo) => ({ puede: true, marca: 'e1', ...(cuerpo.p_site === 's1' ? marcasGrande(grande) : marcasChico(chico)) }),
    site_log: (u) => (u.searchParams.get('site_id') === 'eq.s1' ? [{ id: 'i1', author_id: 'g2', body: 'Portón de una casa abierto, se avisó al dueño', happened_at: en(-2), client_visible: true }] : []),
  };
}

/** La misma empresa, con los recorridos del sitio grande que se pueden cambiar. `base.editor` es lo guardado, y `base.guardados`, cada envío. */
function demoEditable(base = demoFalsa()) {
  const s1 = { p_site: 's1' }, rondas = base['rpc/site_rounds'](null, s1), editor = base.editor = {
    marca: 'm1',
    ajustes: {
      enabled: true, by_zone: true, method: 'qr', every_minutes: 120, window_minutes: 30, schedule_mode: 'fixed', min_rounds_per_shift: null, shift_hours: 12,
      zones: base.sitios[0].on_duty.map((g) => ({ post_id: g.post_id, name: g.post, guard_name: g.name })),
    },
    puntos: rondas.puntos.map((p) => ({ ...p, instructions: null, active: true, code: `codigo-${p.id}`, confirmed: true, radius_m: 30 })),
  };
  base.guardados = [];
  base['rpc/site_rounds'] = (u, { p_site }) => ({ ...SIN_RONDAS, puntos: p_site === 's1' ? editor.puntos.filter((p) => p.active).map(({ id, name, post_id, lat, lng }) => ({ id, name, post_id, lat, lng })) : [] });
  base['rpc/patrol_editor'] = () => editor;
  base['rpc/save_patrol_points'] = (u, { p_points }) => {
    base.guardados.push(p_points);
    const antes = Object.fromEntries(editor.puntos.map((p) => [p.id, p]));
    editor.puntos = p_points.map(({ map_lat, map_lng, ...p }) => ({ code: `codigo-${p.id}`, radius_m: 30, confirmed: false, ...antes[p.id], ...p, ...(map_lat !== undefined && { lat: map_lat, lng: map_lng, confirmed: false }) }));
    editor.marca += 'x';
    return [];
  };
  return base;
}

/** La misma empresa, con las entradas y cámaras de los dos sitios que se pueden cambiar. `base.puestas`: lo guardado de cada uno. */
function demoMarcable(base = demoFalsa()) {
  const lee = base['rpc/site_marks_view'];
  base.puestas = { s1: lee(null, { p_site: 's1' }), s2: lee(null, { p_site: 's2' }) };
  base.marcados = [];
  base['rpc/site_marks_view'] = (u, { p_site }) => base.puestas[p_site];
  base['rpc/save_site_marks'] = (u, { p_site, p_marks, p_no_cameras }) => {
    base.marcados.push(p_marks);
    const van = new Set(p_marks.map((q) => q.id)), antes = base.puestas[p_site];
    base.puestas[p_site] = { ...antes, marca: `${antes.marca}x`, sin_camaras: p_no_cameras, marcas: [...p_marks, ...antes.marcas.filter((q) => !van.has(q.id))] };
    return [];
  };
  return base;
}

/** La misma empresa, con el contorno de cada sitio, que se puede cambiar. `base.contornos`: lo guardado; `base.trazados`, cada envío. */
function demoTrazable(base = demoFalsa()) {
  base.contornos = {};
  base.trazados = [];
  base.fuera = [];
  const de = (id) => base.contornos[id] ??= { puede: true, marca: 'c1', activo: false, esquinas: [] };
  base['rpc/site_outline_view'] = (u, { p_site }) => de(p_site);
  base['rpc/site_outline_outside'] = () => base.fuera;
  base['rpc/save_site_outline'] = (u, { p_site, p_corners, p_active }) => {
    const antes = de(p_site);
    base.trazados.push(p_corners);
    base.contornos[p_site] = { ...antes, marca: `${antes.marca}x`, activo: p_active, esquinas: p_corners ?? antes.esquinas };
    return [];
  };
  return base;
}

module.exports = { caminando, lugarFalso, demoTrazable, demoMarcable, marcaFalsa, demoEditable, SIN_RONDAS, rondaFalsa, rondasFalsas, residencial, bodegas, casiVacio, demoFalsa, enElMundo, lejos };
