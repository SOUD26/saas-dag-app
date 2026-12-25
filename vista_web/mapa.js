// El mapa 3D de la vista de prueba. Recibe datos ya resueltos por `lib/vista/vista_mapa.dart` y devuelve toques: no consulta
// al servidor ni decide colores, palabras o quién está. Todo texto entra con textContent, nunca como HTML.
import * as maplibregl from './maplibre/maplibre-gl.mjs';

const ESTILO = 'https://tiles.openfreemap.org/styles/positron';
const INCLINADO = { pitch: 55, bearing: -18 };
const CERCA = 14; // desde aquí caben los nombres de todos los sitios
const DENTRO = 16.5; // y desde aquí, los de los puntos de ronda

const el = (tipo, clase, texto) => {
  const e = document.createElement(tipo);
  if (clase) e.className = clase;
  if (texto != null) e.textContent = texto;
  return e;
};

/** Anillo del perímetro: un muro bajo alrededor del radio del sitio. */
function anillo({ lat, lng, radio, color }) {
  const r = Math.max(radio || 0, 20);
  const vuelta = (metros) =>
    Array.from({ length: 65 }, (_, i) => {
      const a = (i / 64) * 2 * Math.PI;
      return [lng + (metros * Math.cos(a)) / (111320 * Math.cos((lat * Math.PI) / 180)), lat + (metros * Math.sin(a)) / 110540];
    });
  return { type: 'Feature', properties: { color }, geometry: { type: 'Polygon', coordinates: [vuelta(r + 1.5), vuelta(r).reverse()] } };
}

async function estilo() {
  const r = await fetch(ESTILO);
  if (!r.ok) throw new Error(`estilo ${r.status}`);
  const s = await r.json();
  s.layers = s.layers.filter((l) => l['source-layer'] !== 'building');
  s.sources.perimetros = { type: 'geojson', data: { type: 'FeatureCollection', features: [] } };
  // Los edificios y el perímetro van antes de los rótulos, para que las calles se sigan leyendo.
  const rotulos = s.layers.findIndex((l) => l.type === 'symbol');
  const propias = [
    {
      id: 'edificios', type: 'fill-extrusion', source: 'openmaptiles', 'source-layer': 'building', minzoom: 14,
      paint: {
        'fill-extrusion-color': '#d5dbe3',
        'fill-extrusion-height': ['coalesce', ['get', 'render_height'], 5],
        'fill-extrusion-base': ['coalesce', ['get', 'render_min_height'], 0],
        'fill-extrusion-opacity': 0.85,
      },
    },
    { id: 'perimetros', type: 'fill-extrusion', source: 'perimetros',
      paint: { 'fill-extrusion-color': ['get', 'color'], 'fill-extrusion-height': 4, 'fill-extrusion-opacity': 0.75 } },
  ];
  if (!s.sources.openmaptiles) propias.shift();
  s.layers.splice(rotulos < 0 ? s.layers.length : rotulos, 0, ...propias);
  return s;
}

export function crear(caja, alTocar, alCompleto, alFallar) {
  const raiz = el('div', 'vm');
  const lienzo = el('div');
  lienzo.style.cssText = 'position:absolute;inset:0';
  raiz.append(lienzo);
  caja.append(raiz);

  let mapa, datos, encuadre, elegido, quitado = false, listo = false;
  const sitios = new Map(); // id → {marca, boton, ...}
  let sueltos = [];

  const caer = () => {
    if (quitado) return;
    quitar();
    alFallar();
  };

  function mandos() {
    const c = el('div', 'vm-mandos');
    const boton = (texto, nombre, hacer, clase) => {
      const b = el('button', clase, texto);
      b.type = 'button';
      if (nombre) b.setAttribute('aria-label', nombre);
      b.onclick = hacer;
      c.append(b);
      return b;
    };
    raiz.completo = boton('Mapa completo', null, () => alCompleto(!datos?.completo));
    boton('Ver todos', null, () => todos(true));
    boton('+', 'Acercar', () => mapa.zoomIn(), 'vm-icono vm-zoom');
    boton('−', 'Alejar', () => mapa.zoomOut(), 'vm-icono vm-zoom');
    const norte = boton('', 'Poner el norte arriba', () => mapa.easeTo({ bearing: 0 }), 'vm-icono');
    norte.innerHTML = '<svg width="22" height="22" viewBox="0 0 22 22" aria-hidden="true"><path d="M11 1l5 10H6z" fill="#c62828"/><path d="M11 21L6 11h10z" fill="#8a94a6"/></svg>';
    mapa.on('rotate', () => { norte.firstChild.style.transform = `rotate(${-mapa.getBearing()}deg)`; });
    raiz.append(c);
  }

  function todos(suave) {
    const lista = datos?.sitios ?? [];
    if (!lista.length) return;
    const b = new maplibregl.LngLatBounds();
    for (const s of lista) b.extend([s.lng, s.lat]);
    const chico = raiz.clientWidth < 600;
    mapa.fitBounds(b, { ...INCLINADO, animate: suave, maxZoom: 16.5,
      padding: chico ? { top: 50, bottom: 50, left: 36, right: 70 } : { top: 90, bottom: 90, left: 90, right: 190 } });
  }

  function irA(s) {
    const cabe = Math.min(raiz.clientWidth, raiz.clientHeight) * 0.62;
    const metros = Math.max(s.radio || 0, 45) * 2;
    const zoom = Math.log2((cabe * 156543.03 * Math.cos((s.lat * Math.PI) / 180)) / metros) - 1;
    mapa.flyTo({ center: [s.lng, s.lat], zoom: Math.max(13, Math.min(18, zoom)), ...INCLINADO, duration: 1200 });
  }

  function ponerSitio(s) {
    let x = sitios.get(s.id);
    if (!x) {
      const boton = el('button', 'vm-sitio');
      boton.type = 'button';
      const guardas = el('div', 'vm-guardas'), disco = el('div', 'vm-disco'), rotulo = el('div', 'vm-rotulo');
      boton.append(guardas, disco, rotulo);
      boton.onclick = (e) => { e.stopPropagation(); alTocar(s.id); };
      x = { boton, guardas, disco, rotulo, marca: new maplibregl.Marker({ element: boton, anchor: 'center' }) };
      sitios.set(s.id, x);
      x.marca.setLngLat([s.lng, s.lat]).addTo(mapa);
    }
    x.marca.setLngLat([s.lng, s.lat]);
    x.boton.style.setProperty('--color', s.color);
    x.boton.classList.toggle('vm-elegido', s.id === datos.elegido);
    x.boton.style.zIndex = s.id === datos.elegido ? 3 : '';
    const n = s.guardas.length;
    x.boton.setAttribute('aria-label', `${s.nombre}. ${s.estado}. ${n === 0 ? 'Nadie de turno' : `${n} de turno`}`);
    x.disco.textContent = n;
    x.rotulo.replaceChildren(document.createTextNode(s.nombre), el('span', null, s.estado));
    x.guardas.replaceChildren(...s.guardas.map((g) => el('i', null, g)));
  }

  function pintar() {
    if (!listo || !datos) return;
    const vivos = new Set(datos.sitios.map((s) => s.id));
    for (const [id, x] of sitios) if (!vivos.has(id)) { x.marca.remove(); sitios.delete(id); }
    datos.sitios.forEach(ponerSitio);
    mapa.getSource('perimetros').setData({ type: 'FeatureCollection', features: datos.sitios.map(anillo) });

    sueltos.forEach((m) => m.remove());
    sueltos = datos.puntos.map((p) => {
      const e = el('div', 'vm-punto');
      e.append(el('b'), el('span', null, p.nombre));
      return new maplibregl.Marker({ element: e, anchor: 'top', offset: [0, -7] }).setLngLat([p.lng, p.lat]).addTo(mapa);
    });
    for (const p of datos.lecturas) {
      const e = el('div', 'vm-lectura', p.siglas);
      e.setAttribute('role', 'img');
      e.setAttribute('aria-label', p.texto);
      e.title = p.texto;
      sueltos.push(new maplibregl.Marker({ element: e, anchor: 'bottom', offset: [0, -10] }).setLngLat([p.lng, p.lat]).addTo(mapa));
    }

    raiz.classList.toggle('vm-completo', datos.completo);
    raiz.completo.textContent = datos.completo ? 'Salir del mapa completo' : 'Mapa completo';

    const s = datos.sitios.find((x) => x.id === datos.elegido);
    if (datos.encuadre !== encuadre && datos.sitios.length) {
      encuadre = datos.encuadre;
      if (s) irA(s); else todos(false);
    } else if (datos.elegido !== elegido) {
      if (s) irA(s); else if (!datos.elegido) todos(true);
    }
    elegido = datos.elegido;
  }

  function quitar() {
    if (quitado) return;
    quitado = true;
    mapa?.remove();
    raiz.remove();
  }

  (async () => {
    if (!document.createElement('canvas').getContext('webgl2')) return caer();
    maplibregl.setWorkerUrl(new URL('./maplibre/maplibre-gl-worker.mjs', import.meta.url).href);
    const s = await estilo();
    if (quitado) return;
    mapa = new maplibregl.Map({
      container: lienzo, style: s, center: [-90.5, 14.6], zoom: 11, ...INCLINADO, maxPitch: 70, attributionControl: { compact: true },
      locale: {
        'Map.Title': 'Mapa de sitios', 'Marker.Title': 'Sitio',
        'AttributionControl.ToggleAttribution': 'Ver de quién es el mapa',
      },
    });
    mandos();
    const acercado = () => {
      const z = mapa.getZoom();
      raiz.classList.toggle('vm-cerca', z >= CERCA);
      raiz.classList.toggle('vm-dentro', z >= DENTRO);
    };
    mapa.on('zoom', acercado);
    mapa.on('style.load', () => { listo = true; acercado(); pintar(); });
    mapa.on('webglcontextlost', caer);
  })().catch((e) => { console.warn('El mapa no abrió:', e); caer(); });

  return {
    datos(json) { datos = JSON.parse(json); pintar(); },
    quitar,
  };
}
