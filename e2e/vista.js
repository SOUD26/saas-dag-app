// Vista de prueba: lo que solo se puede ver en un navegador de verdad (docs/disenos/vista-de-prueba.md y
// docs/disenos/vista-en-maquetas.md). Corre sobre build/vista (ci/vista.sh) con las mismas cabeceras con que se publica.
// No usa ninguna cuenta ni toca ninguna base: internet lo contesta `vista-falsos.js`, con los sitios inventados de `vista-modelos.js`.
// Uso: node e2e/vista.js [carpeta de capturas] [solo los casos que contengan esto]
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const { servir } = require('./vista-servidor');
const { LUGAR, CUADRO, mapaFalso, baseFalsa, guarda, sitio, en } = require('./vista-falsos');
const { SIN_RONDAS, residencial, bodegas, casiVacio, demoFalsa, demoEditable, demoMarcable, demoTrazable, marcaFalsa, lejos, caminando, lugarFalso } = require('./vista-modelos');

const RAIZ = path.resolve(__dirname, '../build/vista');
const CAPTURAS = path.resolve(process.argv[2] || 'capturas-vista');
const SOLO = process.argv[3];
const A_LA_VEZ = 3;
const SUENA = 'Vista de prueba: no suena.';
const DEMO = 'Vista de prueba, Demo', CORTA = 'No suena. Emergencias: la app de siempre.';
const SIN_MAPA = 'Este equipo no pudo abrir el mapa. La lista de sitios sigue completa.';
const PUBLICO = 'Edificios del mapa público, con alturas aproximadas.';
const TELEFONO = { width: 360, height: 780 };
const PC = { width: 1366, height: 768 };
const VACIA = { encuadre: 'x', carga: 0, elegido: null, guarda: null, marca: null, completo: false, ciegos: false, pc: false, fondo: 0, titulo: 'T', subtitulo: 'S', textoFila: 'Fila.', sitios: [], marcas: [], puntos: [], ronda: null, lecturas: [] };
const deSitio = (id, mas) => ({ id, nombre: `Sitio ${id}`, estado: '1 de turno', tono: '#1f8a4c', tinta: null, radio: 100, alcance: 100, guardas: [], nota: 'Sin ubicación.', ...mas });

const exigir = (bien, que) => {
  if (!bien) throw new Error(que);
};
const cerca = (a, b, x) => Math.abs(a - b) <= x;

(async () => {
  fs.mkdirSync(CAPTURAS, { recursive: true });
  const servido = await servir(RAIZ);
  const navegador = await chromium.launch({ args: ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'] });
  const casos = [], fallas = [];
  const caso = (nombre, hacer) => casos.push([nombre, hacer]);

  /** Una página nueva con todo lo que pidió anotado, y cuántas veces dibujó. */
  async function abrir(ctxs, tamano, { mapa, base = demoFalsa(), sinWebgl, agente } = {}) {
    const tel = tamano.width < 700;
    const ctx = await navegador.newContext({ viewport: tamano, hasTouch: tel, isMobile: tel, deviceScaleFactor: 1, colorScheme: 'dark', ...(agente && { userAgent: agente }) }); // la vista sale en claro igual
    ctxs.push(ctx);
    const p = await ctx.newPage();
    p.pedidas = [];
    p.errores = [];
    p.on('request', (r) => p.pedidas.push(r.url()));
    p.on('pageerror', (e) => p.errores.push(e.message));
    p.on('console', (m) => { if (/Content Security Policy/i.test(m.text())) p.errores.push(m.text()); });
    await mapaFalso(ctx, mapa);
    await baseFalsa(ctx, base);
    await ctx.addInitScript((sinWebgl) => {
      window.dibujos = 0;
      // Los cuadros que la página pidió: `faltan`, los que aún no dibuja, y `pedidos`, cuántos van.
      const faltan = new Set(), pide = window.requestAnimationFrame.bind(window), suelta = window.cancelAnimationFrame.bind(window);
      window.cuadros = { faltan, pedidos: 0 };
      window.requestAnimationFrame = (f) => {
        window.cuadros.pedidos++;
        const n = pide((t) => { faltan.delete(n); f(t); });
        faltan.add(n);
        return n;
      };
      window.cancelAnimationFrame = (n) => { faltan.delete(n); suelta(n); };
      for (const q of ['drawElements', 'drawArrays', 'drawElementsInstanced', 'drawArraysInstanced']) {
        const era = WebGL2RenderingContext.prototype[q];
        WebGL2RenderingContext.prototype[q] = function (...a) { if (this.canvas.closest?.('.vm')) window.dibujos++; return era.apply(this, a); };
      }
      if (!sinWebgl) return;
      const era = HTMLCanvasElement.prototype.getContext;
      HTMLCanvasElement.prototype.getContext = function (tipo, ...r) { return tipo === 'webgl2' ? null : era.call(this, tipo, ...r); };
    }, !!sinWebgl);
    await p.goto(servido.url);
    await p.locator('input').nth(1).waitFor({ timeout: 60000 });
    return p;
  }
  /** Escribe en el campo hasta que quede escrito: mientras Flutter le pasa el teclado, una tecla se puede perder. */
  const escribir = async (p, tipo, texto) => {
    const campo = p.locator(`input${tipo}:focus`);
    for (let i = 0; i < 40; i++) {
      await campo.waitFor();
      await p.keyboard.press('Control+a');
      await p.keyboard.type(texto);
      await p.waitForTimeout(100);
      if ((await campo.count()) && (await campo.inputValue()) === texto) return;
    }
    exigir(false, 'no se pudo escribir en el campo');
  };
  const entrar = async (p) => {
    await p.locator('input').first().click();
    await escribir(p, ':not([type=password])', 'persona@prueba.local');
    await p.keyboard.press('Tab');
    await escribir(p, '[type=password]', 'x');
    await p.keyboard.press('Enter');
    await p.getByText('Toque uno para ver su ficha.').or(p.locator('.vm-sitio').first()).first().waitFor();
  };
  /** La ficha es un dibujo: se baja con la rueda hasta que lo buscado quede entero a la vista. */
  const bajarA = async (p, que, tapado = 0) => { // `tapado`: lo que la línea de tiempo cubre abajo
    const { width } = p.viewportSize(), height = p.viewportSize().height - tapado;
    await p.mouse.move(width - 100, height - 100);
    for (let i = 0; i < 40; i++) {
      const c = await que.boundingBox({ timeout: 300 }).catch(() => null);
      if (c && c.y > 60 && c.y + c.height <= height - 16) return;
      await p.mouse.wheel(0, 120);
      await quieto(p);
    }
    exigir(false, 'no se pudo bajar hasta ahí');
  };
  /** La escena sola, con los datos que le mandaría la vista; `escena.datos` la cambia. */
  const escena = async (p, datos, [ancho, alto] = [360, 560]) => {
    await p.evaluate(async ([datos, ancho, alto]) => {
      document.querySelector('#escena')?.remove();
      window.escena?.quitar();
      const caja = document.createElement('div');
      caja.id = 'escena';
      caja.style.cssText = `position:fixed;left:0;top:0;width:${ancho}px;height:${alto}px;z-index:9;background:#fff`;
      document.body.append(caja);
      window.avisos = [];
      const { crear } = await import(new URL('mapa.js', document.baseURI).href);
      window.escena = crear(caja, (que, v) => window.avisos.push([que, v]), () => { window.cayo = true; });
      window.escena.datos(JSON.stringify(datos));
    }, [datos, ancho, alto]);
    await p.locator('#escena canvas').waitFor();
  };
  const cambiar = (p, datos) => p.evaluate((d) => window.escena.datos(JSON.stringify(d)), datos);

  const enEscena = (p, nombre) => p.locator('.vm-letrero', { hasText: nombre });
  // En la lista el nombre sigue con un espacio; en la escena, con un punto.
  const enLista = (p, nombre) => p.getByRole('button', { name: new RegExp(`^${nombre} `) });
  const foto = (p, nombre) => p.screenshot({ path: path.join(CAPTURAS, `${nombre}.png`) });
  const franjas = async (p, donde) => {
    for (const t of [CORTA, DEMO]) exigir(await p.getByText(t).first().isVisible(), `${donde}: no se lee "${t}"`);
  };
  const lugares = (p) => p.locator('.vm-letreros > *').evaluateAll((l) =>
    Object.fromEntries(l.filter((x) => x.style.visibility !== 'hidden').map((x) => { const r = x.getBoundingClientRect(); return [x.dataset.k, [r.x, r.y, r.width, r.height]]; })));
  /**
   * La escena dejó de moverse: dónde quedó cada letrero. Termina cuando la escena ya dibujó y la página pasa un cuarto de
   * segundo sin pedir ni deber un cuadro. Comparar solo los letreros no basta: en una máquina lenta un cuadro tarda más que la espera, y a medio vuelo parecen quietos.
   */
  const quieto = async (p) => {
    const llego = await p.evaluate(async () => {
      const { cuadros } = window, tope = performance.now() + 60000;
      while (performance.now() < tope) {
        const van = cuadros.pedidos;
        await new Promise((r) => { setTimeout(r, 250); });
        if (window.dibujos > 0 && cuadros.pedidos === van && cuadros.faltan.size === 0) return true;
      }
      return false;
    });
    exigir(llego, 'la escena nunca se quedó quieta');
    return lugares(p);
  };
  /** Lo último que la escena sola pidió decir en la ficha. */
  const nota = (p) => p.evaluate(() => window.avisos.filter(([q]) => q === 'nota').at(-1)?.[1] ?? '');
  /** Dónde queda en la pantalla la base de cada sitio, por el color de su borde: { tono: [x, y, ancho, alto] }. */
  const bases = async (p, tonos) => {
    await p.locator('.vm-letreros, .vm-mandos, .vm-abajo, .vm-cabeza, .vm-credito').evaluateAll((l) => l.forEach((x) => { x.style.opacity = 0; }));
    const png = (await p.locator('#escena').screenshot()).toString('base64');
    await p.locator('.vm-letreros, .vm-mandos, .vm-abajo, .vm-cabeza, .vm-credito').evaluateAll((l) => l.forEach((x) => { x.style.opacity = ''; }));
    return p.evaluate(async ([png, tonos]) => {
      const i = new Image();
      i.src = `data:image/png;base64,${png}`;
      await i.decode();
      const c = document.createElement('canvas'), g = c.getContext('2d');
      [c.width, c.height] = [i.width, i.height];
      g.drawImage(i, 0, 0);
      const d = g.getImageData(0, 0, c.width, c.height).data, cajas = {};
      for (let k = 0; k < d.length; k += 4) {
        const [r, v, a] = [d[k], d[k + 1], d[k + 2]], M = Math.max(r, v, a), m = Math.min(r, v, a);
        if (M - m < 90) continue;
        const h = (60 * (M === r ? (v - a) / (M - m) : M === v ? 2 + (a - r) / (M - m) : 4 + (r - v) / (M - m)) + 360) % 360;
        const t = tonos.find((q) => Math.min(Math.abs(q - h), 360 - Math.abs(q - h)) < 9);
        if (t === undefined) continue;
        const x = (k / 4) % c.width, y = Math.floor(k / 4 / c.width), q = cajas[t] ??= [x, y, x, y];
        cajas[t] = [Math.min(q[0], x), Math.min(q[1], y), Math.max(q[2], x), Math.max(q[3], y)];
      }
      return Object.fromEntries(Object.entries(cajas).map(([t, [a, b, c, d]]) => [t, [a, b, c - a + 1, d - b + 1]]));
    }, [png, tonos]);
  };
  const seTocan = ([x, y, w, h], [a, b, c, d]) => x + 1 < a + c && a + 1 < x + w && y + 1 < b + d && b + 1 < y + h;
  const sinEncimar = (l, [ancho, alto], donde) => {
    const cajas = Object.entries(l);
    for (const [i, [k, [x, y, w, h]]] of cajas.entries()) {
      exigir(x >= -1 && y >= -1 && x + w <= ancho + 1 && y + h <= alto + 1, `${donde}: "${k}" sale cortado`);
      for (const [q, [a, b, c, d]] of cajas.slice(i + 1)) {
        exigir(x + 1 >= a + c || a + 1 >= x + w || y + 1 >= b + d || b + 1 >= y + h, `${donde}: "${k}" encima de "${q}"`);
      }
    }
  };
  /** Dedos por el protocolo del navegador: `desde` y `hasta` son listas de [x, y]. */
  const dedos = async (p, desde, hasta, pasos = 12) => {
    const cdp = p.cdp ??= await p.context().newCDPSession(p);
    const manda = (type, l) => cdp.send('Input.dispatchTouchEvent', { type, touchPoints: l.map(([x, y], id) => ({ x, y, id })) });
    await manda('touchStart', desde);
    for (let i = 1; i <= pasos; i++) {
      await manda('touchMove', typeof hasta === 'function' ? hasta(i / pasos) : desde.map(([x, y], j) => [x + ((hasta[j][0] - x) * i) / pasos, y + ((hasta[j][1] - y) * i) / pasos]));
      await p.waitForTimeout(16);
    }
    await p.waitForTimeout(120); // el dedo se detiene antes de levantarse: no es un empujón
    await manda('touchEnd', []);
  };
  /** Cuántos puntos de la escena tienen este color, sin los letreros. */
  const pintados = async (p, prueba) => {
    await p.addStyleTag({ content: '.vm-letreros { visibility: hidden }' });
    await p.locator('.vm-letreros > *').evaluateAll((l) => l.forEach((x) => { x.style.display = 'none'; }));
    const png = (await p.locator('#escena canvas').screenshot()).toString('base64');
    return p.evaluate(async ([png, prueba]) => {
      const i = new Image();
      i.src = `data:image/png;base64,${png}`;
      await i.decode();
      const c = document.createElement('canvas'), g = c.getContext('2d');
      [c.width, c.height] = [i.width, i.height];
      g.drawImage(i, 0, 0);
      const d = g.getImageData(0, 0, c.width, c.height).data;
      let n = 0;
      for (let k = 0; k < d.length; k += 4) if (prueba === 'rojo' && d[k] > 150 && d[k + 1] < 90 && d[k + 2] < 90) n++;
      return n;
    }, [png, prueba]);
  };

  caso('C6 y C56 la política bloquea WebSocket y peticiones a otra dirección, y no permite más que antes', async (abre) => {
    const p = await abre(PC);
    // Contestaría bien si llegara: lo que se prueba es que no sale.
    await p.context().route('https://ejemplo-inventado.invalid/**', (r) => r.fulfill({ body: 'llegó', headers: { 'access-control-allow-origin': '*' } }));
    const r = await p.evaluate(async () => {
      const bloqueadas = [];
      document.addEventListener('securitypolicyviolation', (e) => bloqueadas.push(`${e.effectiveDirective} ${e.blockedURI}`));
      const pedido = await fetch('https://ejemplo-inventado.invalid/x').then(() => 'pasó', () => 'no');
      const ws = await new Promise((listo) => {
        try {
          const w = new WebSocket('wss://ejemplo-inventado.invalid/x');
          w.onopen = () => listo('pasó');
          w.onerror = () => listo('no');
        } catch { listo('no'); }
      });
      await new Promise((l) => setTimeout(l));
      return { pedido, ws, bloqueadas };
    });
    exigir(r.pedido === 'no' && r.ws === 'no', `salió: ${JSON.stringify(r)}`);
    exigir(r.bloqueadas.filter((b) => b.startsWith('connect-src') && b.includes('ejemplo-inventado')).length === 2,
      `no los bloqueó la política: ${JSON.stringify(r.bloqueadas)}`);
    const politica = Object.fromEntries(fs.readFileSync(path.join(RAIZ, '_headers'), 'utf8').match(/Content-Security-Policy: (.*)/)[1].split('; ').map((x) => [x.split(' ')[0], x.split(' ').slice(1).join(' ')]));
    exigir(politica['default-src'] === "'none'" && politica['script-src'] === "'self' 'wasm-unsafe-eval'" && politica['img-src'] === "'self' data:"
      && politica['connect-src'] === "'self' https://vculwfdymwjfekrhwiwj.supabase.co https://tiles.openfreemap.org" && !politica['worker-src'], `la política cambió: ${JSON.stringify(politica)}`);
  });

  for (const [equipo, tamano] of [['telefono', TELEFONO], ['pc', PC]]) {
    caso(`C33, C40 y M1 los dos sitios con su modelo en ${equipo}: una sola entrada, nada sale de la página salvo a la base, y las franjas siempre`, async (abre) => {
      const p = await abre(tamano);
      exigir((await p.getByRole('button').evaluateAll((l) => l.map((x) => x.getAttribute('aria-label') || x.innerText).filter((t) => /ejemplo/i.test(t)))).length === 0, 'la entrada ofrece un ejemplo');
      await foto(p, `${equipo}-1-entrada`);
      await entrar(p);
      const l = await quieto(p);
      exigir((await p.locator('.vm-sitio').count()) === 2 && (await p.getByText('2 sitios').count()) > 0, 'no salieron los dos sitios');
      exigir(Object.keys(l).length === 2, `se leen ${Object.keys(l).length} letreros de 2`);
      sinEncimar(l, [tamano.width, tamano.height], 'lista');
      await franjas(p, 'lista');
      await foto(p, `${equipo}-2-lista`);
      for (const [n, k, credito] of [['3-sitio-grande', 'ss1', true], ['4-sitio', 'ss2', false]]) {
        await p.locator(`.vm-sitio[data-k=${k}]`).click();
        await p.getByText('Todos los sitios').first().waitFor();
        await quieto(p);
        await franjas(p, n);
        exigir((await p.locator('.vm-credito').isVisible()) === credito, `${n}: el crédito del mapa`);
        await foto(p, `${equipo}-${n}`);
        await p.locator('.vm-plano').click();
        await quieto(p);
        await foto(p, `${equipo}-${n}-plano`);
        await p.locator('.vm-plano').click();
        await quieto(p);
        await p.getByRole('button', { name: 'Todos los sitios' }).click();
        await quieto(p);
      }
      await p.locator('.vm-sitio[data-k=ss1]').click();
      await p.getByText('Todos los sitios').first().waitFor();
      await p.getByRole('button', { name: 'Ver el mapa completo' }).click();
      await p.getByRole('button', { name: 'Salir del mapa completo' }).waitFor();
      await quieto(p);
      await franjas(p, 'mapa completo');
      await foto(p, `${equipo}-5-mapa-completo`);
      // B3: con el mapa completo, tocar a un guarda enseña su ficha sin salir.
      await enEscena(p, 'Noemí').click();
      await p.getByRole('button', { name: 'Villas del Encino', exact: true }).waitFor();
      await quieto(p);
      await franjas(p, 'guarda en el mapa completo');
      await foto(p, `${equipo}-6-guarda`);
      const fuera = p.pedidas.filter((u) => !u.startsWith(servido.url) && !u.startsWith('https://vculwfdymwjfekrhwiwj.supabase.co/') && !/^(blob|data):/.test(u));
      exigir(fuera.length === 0, `con todos los sitios modelados se pidió algo a otra dirección: ${fuera}`);
      exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
    });
  }

  caso('C35 y C43 tocar en la escena o en la lista abre la misma ficha, de sitio y de guarda, y atrás vuelve', async (abre) => {
    const p = await abre(PC);
    await entrar(p);
    const dice = async () => (await p.locator('flt-semantics-host').evaluate((x) => x.innerText)).replace(/hace \d+ (s|min)/, 'hace poco'); // el reloj no se detiene
    const atras = (a) => p.getByRole('button', { name: a, exact: true }).click();
    await enLista(p, 'Villas del Encino').click();
    await p.getByText('Km 40, carretera inventada').waitFor();
    await quieto(p);
    const deLista = await dice();
    exigir(['Hugo', 'Noemí', 'Óscar', 'Delia'].every((t) => deLista.includes(t)), deLista);
    await p.getByRole('button', { name: /Noemí Fase 1/ }).first().click();
    await p.getByText('Última señal').waitFor();
    const guardaLista = await dice();
    await atras('Villas del Encino');
    await atras('Todos los sitios');
    await quieto(p);
    await enEscena(p, 'Villas del Encino').click();
    await p.getByText('Km 40, carretera inventada').waitFor();
    await quieto(p);
    exigir((await dice()) === deLista, `fichas de sitio distintas:\n${deLista}\n---\n${await dice()}`);
    await enEscena(p, 'Noemí').click();
    await p.getByText('Última señal').waitFor();
    exigir((await dice()) === guardaLista, 'fichas de guarda distintas');
    exigir((await p.locator('.vm-punto').count()) === 7, 'no salió su recorrido');
    await atras('Villas del Encino');
    await p.getByText('Km 40, carretera inventada').waitFor();
    await quieto(p);
    exigir((await p.locator('.vm-punto').count()) === 0 && (await p.locator('.vm-guarda').count()) === 4, 'el recorrido se quedó dibujado');
    await p.locator('.vm-camara').first().evaluate((x) => x.click());
    await p.getByText('No conectado').waitFor();
  });

  caso('C36 y C49 a 360 px: un dedo mueve la escena y no la página ni la ficha; dos acercan; girar pide un giro', async (abre) => {
    const p = await abre(TELEFONO);
    await entrar(p);
    const a = await quieto(p), asa = () => p.getByRole('button', { name: 'Subir la ficha' }).boundingBox();
    const ficha = await asa(), pagina = () => p.evaluate(() => [scrollX, scrollY, document.scrollingElement.scrollTop].join()), alto = await pagina();
    await dedos(p, [[90, 440]], [[130, 380]]);
    // Un letrero arrimado a la orilla se queda ahí y no dice cuánto se movió la escena: se mide con uno suelto.
    const suelto = ([x, , w]) => x > 12 && x + w < 348;
    const b = await quieto(p), [k] = Object.keys(a).filter((x) => b[x] && suelto(a[x]) && suelto(b[x]));
    exigir(k, `todos los letreros quedaron en la orilla: ${JSON.stringify([a, b])}`);
    exigir(cerca(b[k][0] - a[k][0], 40, 4) && cerca(b[k][1] - a[k][1], -60, 6), `la escena no siguió al dedo: ${a[k]} → ${b[k]}`);
    exigir((await asa()).y === ficha.y && (await pagina()) === alto, 'arrastrar la escena movió la página o la ficha');
    const centrar = p.getByRole('button', { name: 'Volver a encuadrar' });
    await centrar.click();
    const c = await quieto(p);
    exigir(cerca(c[k][0], a[k][0], 2) && cerca(c[k][1], a[k][1], 2) && !(await centrar.isVisible()), 'volver a encuadrar no volvió');

    // Rumbo y distancia entre dos letreros: el del pie de cada uno no sirve si se acomoda, así que se miden sobre la misma escena sola.
    await escena(p, { ...VACIA, sitios: [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng })], elegido: '1',
      puntos: [{ nombre: 'Norte', en: [0, -55] }, { nombre: 'Sur', en: [0, 55] }] });
    const linea = async () => { const l = await quieto(p), [x, y] = [l.p0[0] - l.p1[0], l.p0[1] - l.p1[1]]; return { largo: Math.hypot(x, y), rumbo: (Math.atan2(y, x) * 180) / Math.PI }; };
    const antes = await linea();
    await dedos(p, [[150, 300], [210, 300]], [[120, 300], [240, 300]]);
    const cercano = await linea();
    exigir(cerca(cercano.largo / antes.largo, 2, .25), `dos dedos no acercaron al doble: ${cercano.largo / antes.largo}`);
    exigir(cerca(cercano.rumbo, antes.rumbo, 1), `acercar giró la escena de ${antes.rumbo} a ${cercano.rumbo}`);
    await dedos(p, [[120, 300], [240, 300]], (t) => { const g = t * 1.2; return [-1, 1].map((q) => [180 + q * 60 * Math.cos(g), 300 + q * 60 * Math.sin(g)]); });
    exigir(Math.abs((await linea()).rumbo - cercano.rumbo) > 15, 'girar los dedos no giró la escena');
  });

  caso('C49 el giro da la vuelta entera', async (abre) => {
    const p = await abre(PC);
    await escena(p, { ...VACIA, pc: true, sitios: [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng })], elegido: '1',
      puntos: [{ nombre: 'Norte', en: [0, -55] }, { nombre: 'Sur', en: [0, 55] }] }, [1000, 700]);
    const a = await quieto(p), vistos = new Set();
    await p.mouse.move(100, 350);
    await p.mouse.down({ button: 'right' });
    const vuelta = (2 * Math.PI) / .008;
    for (let i = 1; i <= 32; i++) {
      await p.mouse.move(100 + (vuelta * i) / 32, 350);
      if (i % 8) continue;
      await p.waitForTimeout(150);
      const l = await lugares(p);
      vistos.add(`${Math.sign(l.p0[0] - l.p1[0])}${Math.sign(l.p0[1] - l.p1[1])}`);
    }
    await p.mouse.up({ button: 'right' });
    const b = await quieto(p);
    exigir(vistos.size >= 3, `no pasó por todos lados: ${[...vistos]}`);
    exigir(cerca(a.p0[0], b.p0[0], 3) && cerca(a.p0[1], b.p0[1], 3), `una vuelta entera no volvió al mismo lugar: ${a.p0} → ${b.p0}`);
  });

  caso('C66 de 1 a 7 sitios, en el teléfono y en PC, en 3D y en plano: cada nombre debajo de su sitio, y nada tapa un sitio ni un nombre', async (abre) => {
    const p = await abre(TELEFONO), NOMBRES = ['Residencial Los Pinos', 'Bodega Norte', 'Colegio Monte Alto', 'Torre Sur', 'Plaza La Ceiba', 'Condominio Vista Hermosa', 'Oficinas Centrales'];
    for (const [caja, van] of [[[392, 566], [1, 3, 7]], [[360, 560], [3, 7]], [[1366, 720], [3, 7]]]) {
      for (const n of van) {
        const tonos = NOMBRES.slice(0, n).map((_, i) => i * 51), pc = caja[0] > 800;
        const sitios = tonos.map((t, i) => deSitio(`${i}`, { nombre: NOMBRES[i], tono: `hsl(${t}, 100%, 45%)`, tinta: '#ffffff', guardas: i % 2 ? [{ id: `g${i}`, nombre: 'Ana', puesto: 'Garita', color: `hsl(${t + 25}, 100%, 45%)` }] : [] }));
        const conGuarda = tonos.filter((_, i) => i % 2).map((t) => t + 25);
        await escena(p, { ...VACIA, pc, fondo: pc ? 0 : 18, titulo: 'Sitios', subtitulo: 'Toque un sitio', sitios }, caja);
        for (const como of ['3D', 'plano']) {
          if (como === 'plano') await p.locator('#escena').getByRole('button', { name: 'Ver plano' }).click();
          const donde = `${n} sitios a ${caja[0]} px en ${como}`, l = await quieto(p), b = await bases(p, tonos);
          exigir(Object.keys(l).length === n && Object.keys(b).length === n, `${donde}: se ven ${Object.keys(l).length} nombres y ${Object.keys(b).length} sitios`);
          const fijos = await p.locator('#escena').locator('.vm-mandos, .vm-abajo, .vm-titulo, .vm-credito').evaluateAll((l) => l.filter((x) => x.checkVisibility()).map((x) => { const r = x.getBoundingClientRect(); return [x.className, [r.x, r.y, r.width, r.height]]; }));
          sinEncimar({ ...l, ...Object.fromEntries(fijos) }, caja, donde);
          const g = await bases(p, conGuarda);
          exigir(Object.keys(g).length === conGuarda.length, `${donde}: se ven los guardas de ${Object.keys(g).length} sitios`);
          for (const [q, c] of [...Object.entries(l), ...fijos]) exigir(!Object.values(g).some((x) => seTocan(x, c)), `${donde}: "${q}" tapa a un guarda`);
          tonos.forEach((t, i) => {
            const k = `s${i}`, [x, y, w, h] = b[t], medio = l[k][0] + l[k][2] / 2;
            exigir(l[k][1] >= y + h - 1 && l[k][1] - y - h < 40 + w * .2 && cerca(medio, x + w / 2, 14), `${donde}: el nombre ${i} no está debajo de su sitio: ${l[k]} y ${b[t]}`);
            for (const [q, c] of [...Object.entries(l), ...fijos]) exigir(!seTocan(b[t], c), `${donde}: "${q}" tapa el sitio ${i}`);
            tonos.slice(i + 1).forEach((u) => exigir(!seTocan(b[t], b[u]), `${donde}: un sitio tapa a otro`));
          });
        }
      }
    }
  });

  caso('C67 con el teléfono en oscuro la vista sale en claro', async (abre) => {
    const p = await abre(TELEFONO);
    await entrar(p);
    await quieto(p);
    const claros = await p.evaluate(async (png) => {
      const i = new Image();
      i.src = `data:image/png;base64,${png}`;
      await i.decode();
      const c = document.createElement('canvas'), g = c.getContext('2d');
      [c.width, c.height] = [i.width, i.height];
      g.drawImage(i, 0, 0);
      return [[3, 120], [180, i.height - 4]].map(([x, y]) => [...g.getImageData(x, y, 1, 1).data].slice(0, 3));
    }, (await p.screenshot()).toString('base64'));
    exigir(await p.evaluate(() => matchMedia('(prefers-color-scheme: dark)').matches), 'el equipo de la prueba no está en oscuro');
    exigir(claros.every((c) => c.every((v) => v > 220)), `la escena y la ficha: ${JSON.stringify(claros)}`);
  });

  caso('C42 seis y treinta sitios: ningún letrero encima de otro ni cortado, los que urgen a la vista y los demás arrastrando', async (abre) => {
    const p = await abre(TELEFONO);
    for (const [n, caja] of [[6, [360, 560]], [30, [360, 560]], [30, [1000, 700]]]) {
      const sitios = Array.from({ length: n }, (_, i) => deSitio(`${i}`, { nombre: `Residencial de nombre largo ${i}`, ...(i < 2 ? { estado: '2 alertas', tono: '#e0222d', tinta: '#ffffff' } : {}) }));
      await escena(p, { ...VACIA, pc: caja[0] > 800, sitios }, caja);
      const l = await quieto(p);
      sinEncimar(l, caja, `${n} sitios a ${caja[0]} px`);
      exigir(l.s0 && l.s1, `${n} sitios: se escondieron los que urgen`);
      if (caja[0] < 800 && !l[`s${n - 1}`]) {
        for (let i = 0; i < 12; i++) await dedos(p, [[180, 430]], [[180, 130]], 6);
        exigir((await quieto(p))[`s${n - 1}`], `${n} sitios: al último no se llega arrastrando`);
      }
      exigir(n > 6 || (await pintados(p, 'rojo')) > 150, `${n} sitios: las bases en rojo no se ven`);
    }
  });

  caso('C42 la letra llega tarde: los letreros se vuelven a acomodar', async (abre) => {
    const p = await abre(TELEFONO), datos = { ...VACIA, sitios: [deSitio('1', { nombre: 'Residencial de nombre largo' })] };
    let soltar;
    const tarde = new Promise((l) => { soltar = l; });
    await p.context().route(/\.ttf$/, async (r) => { await tarde; await r.continue(); });
    await escena(p, datos);
    const antes = await quieto(p);
    soltar();
    await p.evaluate(() => document.fonts.ready);
    const l = await quieto(p);
    await cambiar(p, datos);
    exigir(l.s1[2] !== antes.s1[2], 'la letra no cambió: el caso no prueba nada');
    exigir(JSON.stringify(await quieto(p)) === JSON.stringify(l), 'los letreros quedaron acomodados con la letra anterior');
  });

  caso('C42 y A5 cinco guardas a 360 px: ningún nombre encima de otro y a todos se les puede tocar', async (abre) => {
    const p = await abre(TELEFONO);
    const guardas = Array.from({ length: 5 }, (_, i) => ({ id: `g${i}`, nombre: `Persona de Apellido Largo ${i}`, puesto: `Garita principal ${i}`, color: '#7c5cfc' }));
    const lectura = { hora: 'QR 3:05 PM', texto: 'Ana leyó', color: '#7c5cfc', en: [0, 0] };
    await escena(p, { ...VACIA, elegido: '1', sitios: [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng, guardas })], lecturas: [lectura, lectura] });
    const l = await quieto(p);
    sinEncimar(l, [360, 560], 'cinco guardas');
    exigir((await p.locator('.vm-guarda').count()) === 5, 'cada guarda sale una sola vez');
    exigir((await nota(p)).endsWith('Fila.'), 'no se dice que la fila no es su lugar');
    const tocados = await p.evaluate(() => {
      const r = document.querySelector('#escena .vm');
      for (let y = 100; y < 500; y += 12) for (let x = 10; x < 350; x += 12) r.querySelector('canvas').dispatchEvent(new MouseEvent('click', { bubbles: true, clientX: x, clientY: y }));
      return [...new Set(window.avisos.filter(([q]) => q === 'guarda').map(([, v]) => v))];
    });
    exigir(tocados.length === 5, `solo se pudo tocar a ${tocados}`);
  });

  for (const [equipo, caja] of [['teléfono', [360, 560]], ['PC', [1000, 700]]]) {
    caso(`C61 ${equipo}: la fila y sus nombres quedan fuera de la maqueta, en 3D y en plano`, async (abre) => {
      const p = await abre(caja[0] > 800 ? PC : TELEFONO);
      for (const n of [1, 5, 9]) {
        const guardas = Array.from({ length: n }, (_, i) => ({ id: `g${i}`, nombre: `Persona Apellido ${i}`, puesto: `Garita principal ${i}`, color: '#7c5cfc' }));
        const datos = { ...VACIA, pc: caja[0] > 800, elegido: '1', sitios: [deSitio('1', { guardas })] };
        await escena(p, datos, caja);
        await quieto(p);
        for (const como of ['3D', 'plano']) {
          const donde = `${n} guardas, ${equipo}, ${como}`;
          if (como === 'plano') await p.locator('#escena .vm-plano').click();
          // Cuatro puntos en las esquinas enseñan dónde está la base en la pantalla.
          await cambiar(p, { ...datos, puntos: [[-100, -100], [100, -100], [100, 100], [-100, 100]].map((en, i) => ({ nombre: `Esquina ${i}`, en })) });
          const con = await quieto(p), base = [0, 1, 2, 3].map((i) => { const [x, y, w, h] = con[`p${i}`]; return [x + w / 2, y + h / 2]; });
          await cambiar(p, datos);
          const l = await quieto(p);
          sinEncimar(l, caja, donde);
          // Cuánto se mete un punto en la base: negativo si está fuera.
          const dentro = ([x, y]) => Math.min(...base.map(([a, b], i) => { const [c, d] = base[(i + 1) % 4]; return ((c - a) * (y - b) - (d - b) * (x - a)) / Math.hypot(c - a, d - b); }));
          const nombres = Object.entries(l).filter(([k]) => k.startsWith('g'));
          for (const [k, [x, y, w, h]] of nombres) {
            for (let i = 0; i <= 8; i++) for (let j = 0; j <= 4; j++) exigir(dentro([x + (w * i) / 8, y + (h * j) / 4]) < 0, `${donde}: el nombre ${k} está sobre el mapa del sitio`);
          }
          exigir(nombres.length > 0, `${donde}: no quedó ningún nombre`);
          // Dónde está cada figura: el centro de lo que responde al tocarla, que mide 34 px a cada lado.
          const figuras = await p.evaluate(([ancho, alto]) => {
            const lienzo = document.querySelector('#escena canvas'), son = {};
            for (let y = 0; y < alto; y += 4) for (let x = 0; x < ancho; x += 4) {
              window.avisos.length = 0;
              lienzo.dispatchEvent(new MouseEvent('click', { bubbles: true, clientX: x, clientY: y }));
              for (const [q, v] of window.avisos) if (q === 'guarda') (son[v] ??= []).push([x, y]);
            }
            return Object.entries(son).map(([k, t]) => { const ys = t.map((q) => q[1]); return [k, t.reduce((s, q) => s + q[0], 0) / t.length, (Math.min(...ys) + Math.max(...ys)) / 2]; });
          }, caja);
          exigir(figuras.length === n, `${donde}: se puede tocar a ${figuras.length}`);
          for (const [k, x, y] of figuras) exigir(dentro([x, y]) < -4, `${donde}: ${k} está de pie sobre el mapa del sitio`);
          await foto(p, `fila-${equipo}-${n}-${como}`);
        }
      }
    });
  }

  /** Tapar y volver a la página actualiza sin esperar los 60 s. */
  const volver = async (p) => {
    const n = p.pedidas.filter((u) => u.includes('supervisor_overview')).length;
    await p.evaluate(() => {
      for (const v of ['hidden', 'visible']) {
        Object.defineProperty(document, 'visibilityState', { value: v, configurable: true });
        document.dispatchEvent(new Event('visibilitychange'));
        window.dispatchEvent(new Event(v === 'hidden' ? 'blur' : 'focus'));
      }
    });
    for (let i = 0; i < 40 && p.pedidas.filter((u) => u.includes('supervisor_overview')).length === n; i++) await p.waitForTimeout(100);
  };
  const cuadrosDe = (p) => p.pedidas.filter((u) => u.startsWith('https://tiles.openfreemap.org/'));
  caso('C44, C47 y C18 sitio de staging: edificios con su crédito, el guarda una vez, y actualizar no mueve nada ni pide otra vez el mapa', async (abre) => {
    const base = { sitios: [sitio('a', 'Sitio A', { on_duty: [guarda('g1', 'Ana', 'Garita')] })],
      'rpc/site_rounds': { ...SIN_RONDAS, puntos: [{ id: 'p', name: 'Portón', post_id: null, ...LUGAR }], lecturas: [{ guard_id: 'g1', name: 'Portón', scanned_at: en(-1), ...LUGAR }] } };
    const p = await abre(TELEFONO, { base });
    await entrar(p);
    await p.locator('.vm-sitio').click();
    await p.locator('.vm-lectura', { hasText: 'QR' }).waitFor();
    await p.getByText(PUBLICO).waitFor();
    exigir(await p.getByText('no se sabe en qué punto están').first().isVisible(), 'no se dice que la fila no es su lugar');
    exigir(await p.locator('.vm-credito').isVisible(), 'falta el crédito del mapa');
    // Leyó hace una hora: de 12 a 1 de la madrugada eso fue ayer, y la hora va con su día.
    exigir((await p.locator('.vm-guarda').count()) === 1 && /^Ana leyó Portón, (\d\d\/\d\d )?\d+:\d\d [AP]M$/.test(await p.locator('.vm-lectura').getAttribute('aria-label')), 'el guarda o su lectura');
    exigir((await p.locator('.vm-camara, .vm-puerta').count()) === 0, 'salieron entradas o cámaras que nadie marcó');
    const antes = await quieto(p), pedidos = cuadrosDe(p);
    exigir(pedidos.length >= 2 && pedidos.length <= 10 && pedidos.every((u) => /\/(planet|\d+\/\d+\/\d+\.pbf)$/.test(u)), `cuadros: ${pedidos}`);
    await foto(p, 'telefono-7-staging');

    await enEscena(p, 'Ana').click();
    await p.getByRole('button', { name: 'Sitio A', exact: true }).waitFor();
    await dedos(p, [[180, 420]], [[200, 400]]);
    const abierta = await quieto(p), van = p.pedidas.filter((u) => u.includes('supervisor_overview')).length;
    await volver(p);
    exigir(p.pedidas.filter((u) => u.includes('supervisor_overview')).length > van, 'no se actualizó');
    exigir(JSON.stringify(await quieto(p)) === JSON.stringify(abierta), 'actualizar movió la escena');
    exigir(await p.getByRole('button', { name: 'Sitio A', exact: true }).isVisible(), 'actualizar cerró la ficha');
    exigir(cuadrosDe(p).length === pedidos.length, 'actualizar volvió a pedir el mapa');
    exigir(Object.keys(antes).length > 0 && p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);

    base.sitios = [sitio('a', 'Sitio A')];
    await volver(p);
    await p.getByText('Ya no está de turno en este sitio.').waitFor();
    exigir((await p.locator('.vm-guarda').count()) === 0, 'quien salió sigue dibujado');
  });

  for (const [mapa, dice] of [['caído', 'No se pudieron cargar los edificios de este sitio.'], ['basura', 'No se pudieron cargar los edificios de este sitio.'],
    ['enorme', 'No se pudieron cargar los edificios de este sitio.'], ['vacío', 'El mapa público no tiene edificios dibujados en este lugar.']]) {
    caso(`C48 mapa público ${mapa}: su aviso, y la escena y la ficha siguen`, async (abre) => {
      const p = await abre(TELEFONO, { mapa, base: { sitios: [sitio('a', 'Sitio A', { on_duty: [guarda('g1', 'Ana', 'Garita')] })] } });
      await entrar(p);
      await p.locator('.vm-sitio').click();
      await p.getByText(dice).waitFor();
      await quieto(p);
      await enEscena(p, 'Ana').click();
      await p.getByRole('button', { name: 'Sitio A', exact: true }).waitFor();
      exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
    });
  }

  caso('C63 el mapa público falla y vuelve: se dice en todas partes, se pide solo y los edificios salen', async (abre) => {
    let mapa = 'caído';
    const base = { sitios: [sitio('a', 'Sitio A', { on_duty: [guarda('g1', 'Ana', 'Garita')] }), sitio('b', 'Sitio B')] };
    const p = await abre(TELEFONO, { mapa: () => mapa, base });
    await entrar(p);
    await p.getByText('No se pudieron cargar los edificios de 2 de 2 sitios. Se vuelven a pedir solos cada minuto.').waitFor();
    await foto(p, 'telefono-8-sin-edificios');
    await enEscena(p, 'Sitio A').click();
    await p.getByText('No se pudieron cargar los edificios de este sitio. Se vuelven a pedir solos cada minuto.').waitFor();
    await quieto(p);
    const van = cuadrosDe(p).length;
    await enEscena(p, 'Ana').click();
    await p.getByRole('button', { name: 'Sitio A', exact: true }).waitFor();
    await quieto(p);
    exigir(cuadrosDe(p).length === van, 'cada toque vuelve a pedir el mapa');
    mapa = 'bien';
    await volver(p);
    await p.getByRole('button', { name: 'Sitio A', exact: true }).click();
    await p.getByText(PUBLICO).waitFor();
    exigir(!(await p.getByText('No se pud').count()), 'el aviso se quedó');
    // El otro sitio sigue sin edificios: se piden al volver a verlos todos con el siguiente dato, o al abrirlo.
    await p.getByRole('button', { name: 'Todos los sitios' }).click();
    await p.locator('.vm-sitio').nth(1).waitFor();
    await volver(p);
    await p.getByText('No se pud').waitFor({ state: 'detached' });
    exigir(await p.getByText(PUBLICO).isVisible(), 'se fue también el aviso del mapa público');
    exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
  });

  caso('C63 abrir el sitio vuelve a pedir lo que falló, y con más de 40 sitios se dice cuáles faltan', async (abre) => {
    let mapa = 'caído';
    const p = await abre(TELEFONO, { mapa: () => mapa });
    const llega = async (t) => { for (let i = 0; i < 100 && !(await nota(p)).includes(t); i++) await p.waitForTimeout(100); exigir((await nota(p)).includes(t), `no avisó "${t}": ${await nota(p)}`); };
    const sitios = [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng })], datos = { ...VACIA, sitios };
    await escena(p, datos);
    await llega('edificios de 1 de 1 sitio.');
    mapa = 'bien';
    await cambiar(p, { ...datos, elegido: '1' });
    await llega(PUBLICO);
    await cambiar(p, { ...datos, encuadre: 'y', sitios: Array.from({ length: 43 }, (_, i) => ({ ...sitios[0], id: `${i}` })) });
    await llega('Los edificios de los demás sitios (3) salen al abrir cada uno.');
  });

  caso('C64 un edificio se levanta a la misma escala que el suelo', async (abre) => {
    const p = await abre(PC);
    const [e] = await p.evaluate(async (l) => (await (await import(new URL('plano_publico.js', document.baseURI).href)).plano({ ...l, u: .1, m: 10 })).edificios, LUGAR);
    exigir(cerca(e.y1, .9, 1e-6) && e.y0 === 0, `9 m a 0.1 por metro salen de ${e.y0} a ${e.y1}`);
  });

  for (const rol of ['company_admin', 'supervisor', 'monitoreo']) {
    caso(`C59 una empresa como la Demo, ${rol}: tres sitios sin nadie de turno`, async (abre) => {
      const sitios = ['Bodegas Demo', 'Oficinas Demo', 'Residencial Demo'].map((n, i) => sitio(`d${i}`, n, { next_shift: { name: 'Guarda Demo', starts_at: en(3) } }));
      const p = await abre(rol === 'supervisor' ? TELEFONO : PC, { base: { rol, sitios } });
      await entrar(p);
      const l = await quieto(p);
      exigir(Object.keys(l).length === 3, `se leen ${Object.keys(l).length} letreros de 3`);
      await foto(p, `demo-${rol}`);
      const dice = async () => (await p.locator('flt-semantics-host').evaluate((x) => x.innerText)) + (await p.locator('.vm').innerText());
      exigir(!/a propósito|de turno: \d+ de/.test(await dice()), 'quedó un mensaje viejo');
      await p.locator('.vm-sitio').first().click();
      await p.getByText('Próximo turno: Guarda Demo').waitFor();
      exigir((await p.locator('.vm-guarda').count()) === 0 && /Nadie de turno/.test(await dice()), 'inventó a alguien');
      exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
    });
  }

  caso('foto C14 entrando como monitoreo se ve la foto del guarda, sin pedir su fila de profiles', async (abre) => {
    const ana = '00000000-0000-0000-0000-0000000000a1', archivo = `${ana}/foto.png`;
    const p = await abre(TELEFONO, { base: {
      rol: 'monitoreo', sitios: [sitio('s1', 'Bodega de prueba', { on_duty: [guarda(ana, 'Ana Apellido Largo', 'Garita principal')] })],
      'rpc/person_photos': (_, { p_ids: ids }) => ids.map((id) => ({ id, avatar_path: archivo })),
      [`avatars/${archivo}`]: fs.readFileSync(path.join(RAIZ, 'favicon.png')),
    } });
    await entrar(p);
    await p.locator('.vm-sitio').click();
    await p.getByRole('button', { name: 'Subir la ficha' }).click();
    await p.getByRole('img', { name: 'Foto de Ana Apellido Largo' }).waitFor();
    await p.getByRole('button', { name: /Ana Apellido Largo/ }).first().click();
    await p.getByText('Sin reportes en las últimas 24 horas.').waitFor();
    await p.getByRole('img', { name: 'Foto de Ana Apellido Largo' }).waitFor();
    await quieto(p);
    await foto(p, 'monitoreo-foto-del-guarda');
    exigir(!p.pedidas.some((u) => /profiles\?/.test(u) && u.includes(ana)), 'pidió la fila del guarda en profiles');
    exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
  });

  for (const [equipo, tamano] of [['telefono', TELEFONO], ['pc', PC]]) {
    caso(`F2, F12 y F13 ${equipo}: la foto se ve con la política de la página, y un incidente de 2,000 letras se corta y se abre`, async (abre) => {
      const ana = '00000000-0000-0000-0000-0000000000a1', archivo = `${ana}/foto.png`;
      const largo = `Vidrio roto en la garita. ${'Se revisó la cámara. '.repeat(94)}Fin del parte.`;
      const incidente = (id, body, mas) => ({ id, author_id: ana, body, happened_at: en(-2), client_visible: false, ...mas });
      const p = await abre(tamano, { base: {
        rol: 'company_admin', sitios: [sitio('s1', 'Bodega de prueba', { on_duty: [guarda(ana, 'Ana Apellido Largo', 'Garita principal')] })],
        site_log: [incidente('i1', largo, { client_visible: true }), ...[2, 3, 4, 5, 6].map((n) => incidente(`i${n}`, `Incidente ${n}`))],
        'rpc/person_photos': [{ id: ana, avatar_path: archivo }],
        [`avatars/${archivo}`]: fs.readFileSync(path.join(RAIZ, 'favicon.png')),
      } });
      await entrar(p);
      await p.locator('.vm-sitio').click();
      if (tamano === TELEFONO) await p.getByRole('button', { name: 'Subir la ficha' }).click();
      await p.getByRole('img', { name: 'Foto de Ana Apellido Largo' }).waitFor();
      await quieto(p);
      await foto(p, `${equipo}-9-sitio-con-foto`);
      await p.getByRole('button', { name: /Ana Apellido Largo/ }).first().click();
      await p.getByText('Sin reportes en las últimas 24 horas.').waitFor();
      await p.getByRole('img', { name: 'Foto de Ana Apellido Largo' }).waitFor();
      await quieto(p);
      await foto(p, `${equipo}-9-guarda-con-foto`);
      const parte = p.getByRole('button', { name: /Vidrio roto/ });
      await bajarA(p, parte);
      const antes = (await parte.boundingBox()).height;
      await parte.click({ position: { x: 40, y: 20 } });
      await quieto(p);
      await p.mouse.wheel(0, 300); // solo se mide lo que cabe en la ficha
      await quieto(p);
      const despues = (await parte.boundingBox()).height;
      exigir(antes < 140 && despues > antes + 40 && /Ver menos/.test(await parte.innerText()), `el parte largo mide ${antes} cortado y ${despues} abierto`);
      await foto(p, `${equipo}-9-parte-abierto`);
      await parte.click({ position: { x: 40, y: 20 } });
      const otro = p.getByRole('button', { name: 'Ver el otro' });
      await bajarA(p, otro);
      await otro.click();
      await p.getByText('Incidente 6').waitFor();
      await quieto(p);
      await foto(p, `${equipo}-9-incidentes`);
      exigir(p.pedidas.filter((u) => u.includes('/storage/')).length === 1, 'la foto se pidió más de una vez');
      exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
    });
  }

  caso('C65 atrás del navegador cierra lo abierto, de adentro hacia afuera, sin salir de la página', async (abre) => {
    const p = await abre(TELEFONO);
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    await enEscena(p, 'Delia').click();
    await p.getByRole('button', { name: 'Villas del Encino', exact: true }).waitFor();
    for (const queda of ['Todos los sitios', '2 sitios']) {
      await p.evaluate(() => history.back());
      await p.getByText(queda).first().waitFor();
    }
    exigir(p.url().startsWith(servido.url), `salió de la página: ${p.url()}`);
  });

  caso('C65 en la entrada, sin página de antes, atrás no hace nada y el botón sigue sirviendo', async (abre) => {
    const p = await abre(TELEFONO);
    await p.goto(`${servido.url}NOTICES`);
    await (await p.context().newCDPSession(p)).send('Page.resetNavigationHistory');
    await p.evaluate((u) => location.replace(u), servido.url); // ahora la vista es lo primero del historial, como en una pestaña nueva
    await p.locator('input').nth(1).waitFor();
    for (let i = 0; i < 3; i++) { await p.evaluate(() => history.back()); await p.waitForTimeout(500); }
    exigir((await p.evaluate(() => vistaAtras())) === false, 'en la entrada dice que cerró algo');
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await p.getByRole('button', { name: 'Todos los sitios' }).waitFor();
    await p.evaluate(() => history.back());
    await p.getByText('2 sitios').first().waitFor();
    // La app de Android no usa el historial: le pregunta a la página, y la página contesta si cerró algo.
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await p.getByRole('button', { name: 'Todos los sitios' }).waitFor();
    exigir((await p.evaluate(() => vistaAtras())) === true, 'con un sitio abierto dice que no cerró nada');
    await p.getByText('2 sitios').first().waitFor();
    exigir((await p.evaluate(() => vistaAtras())) === false, 'en la lista de sitios dice que cerró algo');
    exigir((await p.evaluate(() => history.length)) <= 4, 'el historial creció');
  });

  caso('C65 si había una página antes, un solo atrás en la entrada vuelve a ella', async (abre) => {
    const p = await abre(TELEFONO);
    await p.goto(`${servido.url}NOTICES`);
    await p.goto(servido.url);
    await p.locator('input').nth(1).waitFor();
    await p.evaluate(() => history.back());
    await p.waitForURL(/NOTICES/);
  });

  caso('C51 "Ver plano" pone el norte arriba, y vuelve', async (abre) => {
    const p = await abre(PC);
    await escena(p, { ...VACIA, sitios: [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng })], elegido: '1',
      puntos: [{ nombre: 'Norte', en: [0, -55] }, { nombre: 'Sur', en: [0, 55] }] });
    const boton = p.locator('#escena .vm-plano');
    await quieto(p);
    await boton.click();
    const l = await quieto(p);
    exigir(cerca(l.p0[0], l.p1[0], 1) && l.p0[1] < l.p1[1] - 20, `el norte no queda arriba: ${l.p0} ${l.p1}`);
    exigir((await boton.innerText()) === 'Ver en 3D', 'el botón no dice cómo volver');
    await boton.click();
    const v = await quieto(p);
    exigir(!cerca(v.p0[0], v.p1[0], 5), 'no volvió al 3D');
  });

  caso('C52 quieta, la escena no dibuja', async (abre) => {
    const p = await abre(TELEFONO);
    await entrar(p);
    await quieto(p);
    await p.waitForTimeout(500);
    const a = await p.evaluate(() => window.dibujos);
    await p.waitForTimeout(2000);
    const b = await p.evaluate(() => window.dibujos);
    exigir(a > 0 && a === b, `dibujó ${b - a} veces estando quieta`);
  });

  const sinMapa = async (p) => {
    await p.getByText(SIN_MAPA).waitFor();
    exigir((await p.locator('.vm').count()) === 0, 'quedó una escena a medias');
    await enLista(p, 'Bodega Norte').click();
    await p.getByText('Todos los sitios').waitFor();
    await franjas(p, 'sin 3D');
  };
  caso('C37 y C53 sin WebGL2: aviso, y la lista sirve', async (abre) => {
    const p = await abre(TELEFONO, { sinWebgl: true });
    await entrar(p);
    await sinMapa(p);
    await foto(p, 'telefono-8-sin-3d');
  });
  caso('C53 el 3D se cae a medio uso: aviso, y la lista sirve', async (abre) => {
    const p = await abre(TELEFONO);
    await entrar(p);
    await quieto(p);
    await p.locator('.vm canvas').evaluate((c) => c.getContext('webgl2').getExtension('WEBGL_lose_context').loseContext());
    await sinMapa(p);
  });

  caso('C38 y C54 un nombre con etiquetas se lee tal cual', async (abre) => {
    const p = await abre(PC), malo = '<b>Ejemplo</b><img src=x onerror="window.entro=1">';
    const donde = { lat: LUGAR.lat, lng: LUGAR.lng };
    const datos = { ...VACIA, titulo: malo, subtitulo: malo, textoFila: malo, sitios: [deSitio('1', { ...donde, nombre: malo, estado: malo, guardas: [{ id: 'g', nombre: malo, puesto: malo, color: '#7c5cfc' }] })],
      puntos: [{ nombre: malo, en: [0, 0] }], lecturas: [{ hora: malo, texto: malo, color: '#7c5cfc', en: [0, 0] }] };
    const mira = () => p.locator('#escena').evaluate((x) => ({ texto: x.querySelector('.vm-letreros').textContent, metidos: x.querySelectorAll('img, .vm-lectura b, .vm-titulo b, b b').length, entro: window.entro }));
    await escena(p, datos);
    let r = await mira();
    exigir(r.texto.startsWith(malo) && r.metidos === 0 && !r.entro, JSON.stringify(r));
    await cambiar(p, { ...datos, elegido: '1' });
    await p.locator('#escena .vm-punto').click();
    r = await mira();
    exigir(r.texto.split(malo).length > 4 && r.metidos === 0 && !r.entro, JSON.stringify(r));
  });

  caso('C55 otra empresa: no queda nada de la anterior, ni un cuadro que llegue tarde', async (abre) => {
    let soltar;
    const tarde = new Promise((l) => { soltar = l; });
    const p = await abre(TELEFONO, { mapa: () => tarde });
    await escena(p, { ...VACIA, encuadre: 'uno', sitios: [deSitio('1', { lat: LUGAR.lat, lng: LUGAR.lng, nombre: 'De Uno' })] });
    for (let i = 0; i < 50 && !cuadrosDe(p).some((u) => u.endsWith('.pbf')); i++) await p.waitForTimeout(100);
    exigir(cuadrosDe(p).some((u) => u.endsWith('.pbf')), 'no pidió el cuadro');
    await cambiar(p, { ...VACIA, encuadre: 'dos', sitios: [deSitio('1', { nombre: 'De Dos' })] });
    await quieto(p);
    const antes = await p.evaluate(() => window.dibujos);
    soltar(CUADRO);
    await p.waitForTimeout(700);
    exigir((await p.locator('#escena .vm-letreros').innerText()).includes('De Dos') && !(await p.locator('#escena').innerText()).includes('De Uno'), 'quedó la anterior');
    exigir((await p.evaluate(() => window.dibujos)) === antes && !(await p.locator('#escena .vm-credito').isVisible()), 'el cuadro tardío se dibujó en la otra empresa');
    exigir(!(await p.evaluate(() => window.cayo)) && p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
  });

  caso('C60 y M13 cuánto se vigila sale del modelo: suma 100, se puede oscurecer, y sin cámaras no se dice', async (abre) => {
    const p = await abre(PC);
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    const barra = p.getByRole('img', { name: /^Con cámara \d+ %, solo ronda \d+ %, punto ciego \d+ %$/ });
    await quieto(p);
    const lienzo = () => p.locator('.vm canvas').first().screenshot(), antes = await lienzo();
    await bajarA(p, barra);
    const partes = (await barra.getAttribute('aria-label')).match(/\d+/g).map(Number);
    exigir(partes.reduce((a, b) => a + b, 0) === 100 && partes.every((x) => x > 0), `dice ${partes}`);
    const llave = p.getByRole('switch', { name: /Ver puntos ciegos/ });
    await bajarA(p, llave);
    await llave.click();
    await quieto(p);
    exigir(!(await lienzo()).equals(antes), 'los puntos ciegos no se dibujaron');
    await foto(p, 'pc-10-puntos-ciegos');
    await p.evaluate(() => vistaAtras());
    await p.locator('.vm-sitio[data-k=ss2]').click();
    await quieto(p);
    await p.mouse.move(PC.width - 100, PC.height - 100);
    await p.mouse.wheel(0, 3000);
    await quieto(p);
    exigir((await p.locator('flt-semantics-host').innerHTML()).includes('Este sitio no tiene cámaras.'), 'no dice que no tiene cámaras');
    exigir((await barra.count()) === 0, 'a un sitio sin cámaras se le inventó cuánto se vigila');
  });

  caso('C217 y C222 qué ve cada cámara sale de la geometría: frente a un puesto lo ve, con un edificio en medio no, y al girarla tampoco', async (abre) => {
    const p = await abre(PC), nada = casiVacio(); // una casa de 8 m en el centro
    const modelo = { ...nada, vista: { ...nada.vista, cabe: [45, 45] }, puestos: { Garita: [0, 20], Fondo: [0, -20] } };
    const s = deSitio('a', { modelo: true, nota: '', ...LUGAR }), camara = (id, este, sur, rumbo, alcance = 50) => ({ id, tipo: 'camara', nombre: id, en: [este, sur], rumbo, alcance });
    const conModelo = { ...VACIA, elegido: 'a', sitios: [s], marcas: [
      camara('sur', 0, 38, 0), camara('de espaldas', 0, 38, 180), camara('corta', 0, 38, 0, 10), camara('de lado', 20, 20, 270),
      { id: 'reja', tipo: 'entrada', nombre: 'Reja', en: [0, 30], rumbo: 0, alcance: null },
    ] };
    await escena(p, VACIA);
    await p.evaluate(([m, d]) => { window.escena.modelo('a', m); window.escena.datos(JSON.stringify(d)); }, [JSON.stringify(modelo), conModelo]);
    await quieto(p);
    const ven = () => p.evaluate(() => Object.fromEntries(window.avisos.filter(([q]) => q === 'ven').at(-1)[1].slice(1).map(([id, a, b]) => [id, [...a, ...b].join()])));
    const uno = await ven();
    exigir(uno.sur === 'Garita,reja' && uno['de espaldas'] === '' && uno.corta === 'reja' && uno['de lado'] === 'Garita,reja', `con modelo ve: ${JSON.stringify(uno)}`); // Fondo queda detrás de la casa
    await cambiar(p, { ...conModelo, marcas: conModelo.marcas.map((q) => (q.id === 'sur' ? { ...q, rumbo: 90 } : q)) });
    exigir((await ven()).sur === '', 'girada, sigue viendo lo mismo');
    // Sin modelo no se sabe de los puestos ni de lo que tapan los edificios; de las entradas, sí.
    await cambiar(p, { ...conModelo, sitios: [{ ...s, modelo: false }] });
    exigir((await ven()).sur === 'reja', 'sin modelo no contesta por la entrada');
    // Un sitio dibujado con giro: hacia dónde mira cada una se sigue midiendo desde el norte.
    const q = await abre(PC);
    await escena(q, VACIA);
    await q.evaluate(([m, d]) => { window.escena.modelo('a', m); window.escena.datos(JSON.stringify(d)); }, [JSON.stringify({ ...modelo, origen: { x: 0, z: 0, giro: 1.2 }, puestos: {} }), conModelo]);
    await quieto(q);
    const girado = await q.evaluate(() => Object.fromEntries(window.avisos.filter(([k]) => k === 'ven').at(-1)[1].slice(1).map(([id, a, b]) => [id, [...a, ...b].join()])));
    exigir(girado.sur === 'reja' && girado['de espaldas'] === '' && girado.corta === 'reja' && girado['de lado'] === 'reja', `con el modelo girado ve: ${JSON.stringify(girado)}`);
    // La que se pide otra vez igual no se vuelve a contar.
    const cuantas = () => p.evaluate(() => window.avisos.filter(([q]) => q === 'ven').length), n = await cuantas();
    await cambiar(p, { ...conModelo, carga: 1, sitios: [{ ...s, modelo: false }] });
    exigir((await cuantas()) === n, 'se contó otra vez sin que nada cambiara');
  });

  caso('C218 cuánto se vigila cambia al mover una cámara antes de guardar, y vuelve si se sale sin guardar', async (abre) => {
    const base = demoMarcable(), p = await abre(PC, { base });
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    const barra = p.getByRole('img', { name: /^Con cámara \d+ %/ }), dice = async () => { await bajarA(p, barra); return barra.getAttribute('aria-label'); };
    const antes = await dice();
    const boton = p.getByRole('button', { name: 'Entradas y cámaras', exact: true });
    await bajarA(p, boton);
    await boton.click();
    await quieto(p);
    await p.locator('.vm-camara').nth(1).click();
    await quieto(p);
    const quitar = p.getByRole('button', { name: 'Quitar', exact: true });
    await bajarA(p, quitar);
    await quitar.click();
    await quieto(p);
    exigir((await p.locator('.vm-camara').count()) === 3, 'no se quitó del mapa');
    await p.evaluate(() => vistaAtras());
    await p.getByRole('button', { name: 'Seguir editando' }).waitFor();
    await p.getByRole('button', { name: 'Salir sin guardar' }).click();
    await quieto(p);
    exigir((await p.locator('.vm-camara').count()) === 4 && base.marcados.length === 0, 'al salir sin guardar no volvió la cámara, o se guardó');
    exigir((await dice()) === antes, `se vigilaba ${antes} y al salir sin guardar dice ${await dice()}`);

    // Mientras se edita, el panel tapa los porcentajes: se leen de lo que la escena avisa, que es de donde los toma la ficha.
    const q = await abre(PC), nada = casiVacio();
    const modelo = { ...nada, vista: { ...nada.vista, cabe: [45, 45] }, calles: [[6, [[-35, 15], [35, 15]]]] };
    const con = (en, rumbo) => ({ ...VACIA, elegido: 'a', sitios: [deSitio('a', { modelo: true, nota: '', ...LUGAR })],
      editando: { de: 'edita marcas', marcas: true, mueve: true, poniendo: false, elegido: 'c', alcance: [3, 150] },
      marcas: [{ id: 'c', tipo: 'camara', nombre: 'c', en, rumbo, alcance: 25 }] });
    await escena(q, VACIA);
    await q.evaluate(([m, d]) => { window.escena.modelo('a', m); window.escena.datos(JSON.stringify(d)); }, [JSON.stringify(modelo), con([0, 35], 0)]);
    await quieto(q);
    const partes = () => q.evaluate(() => window.avisos.filter(([k]) => k === 'vigila').at(-1)[1].slice(1));
    const uno = await partes();
    await cambiar(q, con([33, 35], 0));
    const orilla = await partes();
    await cambiar(q, con([0, 35], 180));
    exigir(uno[0] > orilla[0] && orilla[0] > 0 && (await partes())[0] === 0, `editando se vigila ${uno} al centro, ${orilla} en la orilla y ${await partes()} de espaldas`);
  });

  caso('C226 una cámara y una entrada a 9 km: las demás contestan, y de esas se lee que no salen', async (abre) => {
    const base = demoMarcable(), p = await abre(PC, { base }), hoja = p.locator('flt-semantics-host');
    const alla = (id, kind, name) => ({ id, kind, name, ...lejos(LUGAR, 0, -9000), heading: 0, range_m: kind === 'camara' ? 25 : null, active: true });
    base.puestas.s1.marcas.push(alla('vieja', 'camara', 'Vieja'), alla('afuera', 'entrada', 'Portón viejo'));
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    exigir((await p.locator('.vm-camara').count()) === 4, 'la que quedó lejos se dibujó, o falta alguna');
    const vieja = p.getByRole('button', { name: /Vieja/ });
    await bajarA(p, vieja);
    exigir(/Vieja[^]*No sale en el mapa/.test(await vieja.innerText()), `la lista dice: ${await vieja.innerText()}`);
    exigir(!(await hoja.innerText()).includes('Calculando'), 'las demás se quedaron calculando');
    await bajarA(p, p.getByRole('img', { name: /^Con cámara \d+ %/ }));
    exigir((await leido(p)).includes('No cuenta Vieja: no sale en el mapa.'), 'los porcentajes callan que falta una');
    await p.mouse.wheel(0, -4000);
    await quieto(p);
    await bajarA(p, vieja);
    await vieja.click();
    await quieto(p);
    const dice = await hoja.innerText();
    exigir(dice.includes('Vieja no sale en el mapa: está a 9.0 km del centro del sitio.') && !dice.includes('Alcanza a ver'), `la ficha dice: ${dice}`);
  });

  // Lo que se lee en la ficha y en la lista, entero aunque haya que bajar.
  const leido = (p) => p.locator('flt-semantics-host').evaluate((x) => [x.innerText, ...[...x.querySelectorAll('[aria-label]')].map((y) => y.getAttribute('aria-label'))].join('\n'));
  const tilesDe = (p) => p.pedidas.filter((u) => u.includes('tiles.openfreemap.org')).length;

  caso('M3 y M4 un modelo que no sirve se dice y ese sitio se ve con el mapa público; el otro sigue con el suyo, sin pedirlo', async (abre) => {
    const bueno = await abre(PC);
    await entrar(bueno);
    await quieto(bueno);
    exigir(tilesDe(bueno) === 0, 'con los dos modelos pidió el mapa público');
    const roto = { ...residencial(), version: 9 };
    const p = await abre(PC, { base: { ...demoFalsa(), modelos: { s1: roto, s2: bodegas() } } });
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await p.getByText('El modelo de este sitio está incompleto. Se ven los edificios del mapa público.').waitFor();
    await quieto(p);
    exigir(tilesDe(p) > 0 && (await p.locator('.vm-camara').count()) === 4, 'no pasó al mapa público, o dejó de mostrar sus cámaras, que no dependen del modelo');
    await p.evaluate(() => vistaAtras());
    await p.locator('.vm-sitio[data-k=ss2]').click();
    await quieto(p);
    exigir(!(await leido(p)).includes('incompleto'), 'el otro sitio también se dio por malo');
  });

  caso('M4b la escena no puede dibujar un modelo: avisa cuál es y dibuja ese sitio con el mapa público', async (abre) => {
    const p = await abre(PC);
    await escena(p, VACIA);
    const s = (id) => deSitio(id, { modelo: true, nota: '', ...LUGAR });
    await p.evaluate(async ([a, b, datos]) => {
      const { InstancedMesh } = await import(new URL('three/three.module.min.js', document.baseURI).href), pone = InstancedMesh.prototype.setMatrixAt;
      InstancedMesh.prototype.setMatrixAt = function (...x) { InstancedMesh.prototype.setMatrixAt = pone; throw new Error('sin memoria'); };
      window.escena.modelo('a', a); // ni siquiera se puede preparar
      window.escena.modelo('b', b); // se prepara, y falla al levantarlo
      window.escena.datos(JSON.stringify(datos));
    }, ['{"origen":{}}', JSON.stringify(casiVacio()), { ...VACIA, sitios: [s('a'), s('b')] }]);
    await quieto(p);
    const avisos = await p.evaluate(() => window.avisos.filter(([q]) => q === 'sinModelo').map(([, id]) => id).sort());
    exigir(avisos.join() === 'a,b' && !(await p.evaluate(() => window.cayo)), `avisó de ${avisos}`);
    exigir(tilesDe(p) > 0, 'no pidió el mapa público');
  });

  caso('M8 el aviso de muestra se lee igual en la lista, el letrero y las dos fichas, y se va si nadie está en ese puesto', async (abre) => {
    const AVISO = 'Fuera del puesto, 7 min (de muestra)';
    const p = await abre(PC);
    await entrar(p);
    await quieto(p);
    exigir(/1 alerta \(de muestra\)/.test(await enEscena(p, 'Villas del Encino').innerText()) && (await leido(p)).includes('1 alerta (de muestra)'), 'en la lista no se dice que es de muestra');
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    exigir((await enEscena(p, 'Óscar').innerText()).includes(AVISO), 'el letrero no lo dice');
    exigir((await leido(p)).includes(AVISO), 'la ficha del sitio no lo dice');
    await enEscena(p, 'Óscar').click();
    await p.getByText('Fuera del puesto (de muestra)').waitFor();
    const base = demoFalsa();
    base.sitios[0].on_duty = base.sitios[0].on_duty.filter((g) => g.name !== 'Óscar');
    const q = await abre(PC, { base });
    await entrar(q);
    await q.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(q);
    exigir(!(await leido(q)).includes(AVISO) && (await enEscena(q, AVISO).count()) === 0, 'sigue el aviso de un puesto sin nadie');
  });

  caso('M10, M10b y M10c puesto que no está en el plano, guarda que reportó afuera y dos en el mismo puesto: se dice, y a todos se les toca', async (abre) => {
    const grande = residencial(), base = demoFalsa({ grande });
    grande.puestos['Fase tres'] = grande.puestos['Fase 3'];
    delete grande.puestos['Fase 3'];
    base.sitios[0].on_duty[2].post = 'Garita'; // Óscar, con Hugo
    const antes = base['rpc/site_guard_presence'];
    base['rpc/site_guard_presence'] = (...a) => antes(...a).map((r) => (r.guard_id === 'g2' ? { ...r, inside_site: false, distance_m: 900 } : r));
    const p = await abre(PC, { base });
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    const dice = await leido(p);
    for (const t of ['Noemí: su teléfono reportó fuera del sitio, se dibuja afuera.', 'El puesto Fase 3 no está marcado en este plano: su guarda se dibuja afuera.']) exigir(dice.includes(t), `no dice: ${t}`);
    await foto(p, 'pc-11-afuera');
    for (const n of ['Hugo', 'Óscar', 'Noemí', 'Delia']) {
      await enEscena(p, n).click();
      await p.getByRole('heading', { name: n, exact: true }).waitFor();
      await p.evaluate(() => vistaAtras());
      await quieto(p);
    }
  });

  caso('M10d el sitio cambia de ubicación: el modelo va con él; los puntos de ronda, las entradas y las cámaras quedan en su coordenada', async (abre) => {
    const abierto = async (lugar, mas) => {
      const base = Object.assign(demoFalsa(), mas);
      Object.assign(base.lugares.s1, lugar);
      const p = await abre(PC, { base });
      await entrar(p);
      await p.locator('.vm-sitio[data-k=ss1]').click();
      await quieto(p);
      return [p, (que) => p.locator(que).evaluateAll((l) => l.map((x) => x.getBoundingClientRect().x))];
    };
    const donde = async (lugar) => {
      // El nombre de un guarda se corre si una cámara le cae encima: el lugar del modelo se mide en un sitio sin marcas.
      const [[, solo], [p, en]] = await Promise.all([abierto(lugar, { 'rpc/site_marks_view': () => ({ puede: true, marca: 'e0', sin_camaras: false, marcas: [] }) }), abierto(lugar)]);
      const suyo = await solo('.vm-guarda'), camaras = await en('.vm-camara');
      await enEscena(p, 'Noemí').click();
      await p.locator('.vm-punto').first().waitFor();
      await quieto(p);
      return [suyo, camaras, (await en('.vm-punto')).map((x, _, l) => x - l[0]), (await en('.vm-punto'))[0] - (await en('.vm-guarda'))[0]];
    };
    const [suyo, cam, ronda, separa] = await donde({}), [suyo2, cam2, ronda2, separa2] = await donde(lejos(LUGAR, 60, 0));
    exigir(suyo.length === 4 && suyo.every((x, i) => cerca(x, suyo2[i], 2)), `el modelo no fue con el sitio: ${suyo} y ${suyo2}`);
    exigir(cam.length === 4 && cam.every((x, i) => Math.abs(x - cam2[i]) > 5), `las cámaras se movieron con el sitio: ${cam} y ${cam2}`);
    exigir(ronda.length === 7 && ronda.every((x, i) => cerca(x, ronda2[i], 2)), `los puntos cambiaron entre sí: ${ronda} y ${ronda2}`);
    exigir(Math.abs(separa - separa2) > 5, `los puntos se movieron con el sitio: ${separa} y ${separa2}`);
  });

  for (const [equipo, tamano] of [['telefono', TELEFONO], ['pc', PC]]) {
    caso(`C19 y C20 ${equipo}: "Ver su ronda" abre la ronda en la escena, se reproduce y al cerrarla todo vuelve`, async (abre) => {
      const p = await abre(tamano), cuenta = (que) => p.locator(que).count();
      const abrirRonda = async (guarda) => {
        await enEscena(p, guarda).click();
        await p.getByRole('heading', { name: guarda, exact: true }).waitFor();
        await quieto(p);
        if (tamano === TELEFONO) await p.getByRole('button', { name: 'Subir la ficha' }).click();
        const boton = p.getByRole('button', { name: 'Ver su ronda' });
        await bajarA(p, boton);
        await boton.click();
        await p.locator('.vm-ahora').waitFor();
        // Una ronda en curso se reproduce sola al abrirla, y entre un paso y otro la escena también está quieta.
        await p.getByRole('button', { name: 'Repetir' }).waitFor({ timeout: 60000 });
        await quieto(p);
      };
      await entrar(p);
      await p.locator('.vm-sitio[data-k=ss1]').click();
      await quieto(p);
      const antes = JSON.stringify(await lugares(p));
      await abrirRonda('Noemí');
      await foto(p, `${equipo}-9-ronda-en-curso`);
      exigir((await cuenta('.vm-punto')) === 7 && (await cuenta('.vm-punto.vm-leido')) === 3, 'la ronda en curso no enseña 3 de 7 leídos');
      exigir((await cuenta('.vm-ahora')) === 1 && /Noemí.*leyó/.test(await p.locator('.vm-ahora').innerText().then((t) => t.replace(/\n/g, ' '))), 'no se dice quién leyó el último punto');
      exigir((await p.locator('.vm-leyenda').innerText()).replace(/\s+/g, ' ') === 'Leído Falta Estimado', 'la leyenda no dice lo que hay');
      sinEncimar(Object.fromEntries(Object.entries(await lugares(p)).filter(([k]) => /^(p|g|ronda)/.test(k))), [tamano.width, tamano.height], 'ronda abierta');
      // La barra va al comienzo, y de ahí se reproduce sola hasta el final.
      const barra = p.getByRole('slider');
      const caja = await barra.boundingBox();
      await p.mouse.click(22, caja.y + caja.height / 2);
      await p.waitForFunction(() => !document.querySelector('.vm-punto.vm-leido'));
      await p.getByRole('button', { name: 'Reproducir' }).click();
      await p.getByRole('button', { name: 'Pausar' }).waitFor();
      await p.getByRole('button', { name: 'Repetir' }).waitFor({ timeout: 60000 });
      exigir((await cuenta('.vm-punto.vm-leido')) === 3, 'al terminar no quedaron los 3 leídos');
      await p.evaluate(() => vistaAtras());
      await p.getByRole('heading', { name: 'Noemí', exact: true }).waitFor();
      await quieto(p);
      exigir((await cuenta('.vm-ahora, .vm-punto.vm-leido')) === 0 && !(await p.locator('.vm-leyenda').isVisible()), 'la ronda se quedó dibujada');
      await p.evaluate(() => vistaAtras());
      await quieto(p);
      if (tamano === TELEFONO) { await p.getByRole('button', { name: 'Bajar la ficha' }).click(); await quieto(p); }
      exigir(JSON.stringify(await lugares(p)) === antes, 'al cerrar la ronda la escena no volvió a como estaba');
      // Un punto que no contó, y otra ronda elegida de la lista.
      await abrirRonda('Óscar');
      await foto(p, `${equipo}-9-ronda-con-falta`);
      exigir((await cuenta('.vm-punto.vm-noLoLeyo')) === 1 && (await p.locator('.vm-leyenda').innerText()).includes('No contó'), 'no se marca el punto que falta');
      exigir(await p.getByText('no contó').first().isVisible(), 'no se dice que ese punto no contó');
      exigir(!p.pedidas.some((u) => /patrol_(points|scans|rounds)/.test(u)), 'leyó las rondas por fuera de su consulta');
    });
  }

  for (const [equipo, tamano] of [['telefono', { width: 392, height: 851 }], ['pc', { width: 1280, height: 720 }]]) {
    caso(`C20 ${equipo}: monitoreo ve la ronda entera, en 3D y en plano, y la línea va por el camino`, async (abre) => {
      const p = await abre(tamano, { base: { ...demoFalsa(), rol: 'monitoreo' } });
      await entrar(p);
      await p.locator('.vm-sitio[data-k=ss1]').click();
      await quieto(p);
      await enEscena(p, 'Noemí').click();
      await p.getByRole('heading', { name: 'Noemí', exact: true }).waitFor();
      await quieto(p);
      if (tamano.width < 700) await p.getByRole('button', { name: 'Subir la ficha' }).click();
      const boton = p.getByRole('button', { name: 'Ver su ronda' });
      await bajarA(p, boton);
      await boton.click();
      await p.getByRole('button', { name: 'Repetir' }).waitFor({ timeout: 60000 });
      for (const como of ['3d', 'plano']) {
        if (como === 'plano') await p.locator('.vm-plano').click();
        await quieto(p);
        const l = Object.fromEntries(Object.entries(await lugares(p)).filter(([k]) => /^(p|g|ronda)/.test(k)));
        sinEncimar(l, [tamano.width, tamano.height], como);
        exigir(Object.keys(l).filter((k) => /^p\d/.test(k)).length === 7 && l.ronda, `${como}: no salen los 7 puntos y quién leyó`);
        await foto(p, `${equipo}-10-ronda-monitoreo-${como}`);
      }
    });
  }

  /** Abre a Noemí en el sitio grande. `conSubir`: la ficha a la mitad, para leerla. */
  const abrirNoemi = async (p) => {
    await entrar(p);
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    await enEscena(p, 'Noemí').click();
    await p.getByRole('heading', { name: 'Noemí', exact: true }).waitFor();
    await quieto(p);
  };
  /** Cuánta tinta oscura (la de la línea, los puntos y la flecha) hay en ese pedazo de la escena. */
  const tinta = async (p, clip) => {
    const url = (await p.screenshot({ clip })).toString('base64');
    return p.evaluate(async (u) => {
      const i = await createImageBitmap(new Blob([Uint8Array.from(atob(u), (q) => q.charCodeAt(0))])), c = new OffscreenCanvas(i.width, i.height).getContext('2d');
      c.drawImage(i, 0, 0);
      const d = c.getImageData(0, 0, i.width, i.height).data;
      let n = 0;
      for (let k = 0; k < d.length; k += 4) if (d[k] < 70 && d[k + 1] < 75 && d[k + 2] < 80) n++;
      return n;
    }, url);
  };

  for (const [equipo, tamano] of [['telefono', { width: 392, height: 851 }], ['pc', { width: 1280, height: 720 }]]) {
    caso(`C537 ${equipo}: la ficha dice dónde está el guarda y la escena lo pone ahí, con su margen y hacia dónde iba; sin dirección, sin flecha`, async (abre) => {
      const grande = residencial(), base = demoFalsa({ grande }), pasos = caminando(grande, grande.recorridos['Fase 1'].camino);
      const como = (mas) => { base['rpc/guard_place'] = (u, { p_guard }) => (p_guard === 'g2' ? lugarFalso(pasos, mas) : { estado: 'apagado' }); };
      como({ rumbo: 90, hacia: 'hacia Parque' });
      const p = await abre(tamano, { base });
      await abrirNoemi(p);
      await foto(p, `${equipo}-11-ubicacion`);
      const centro = async () => { const [x, y, w, h] = (await lugares(p)).gg2; return [x + w / 2, y + h]; };
      const [x, y] = await centro(), pedazo = { x: Math.max(0, x - 70), y: Math.max(0, y - 10), width: Math.min(140, tamano.width - Math.max(0, x - 70)), height: 90 };
      const conFlecha = await tinta(p, pedazo);
      await p.locator('flt-semantics-host [aria-label^="Está dentro del sitio, contando el margen de error."]').waitFor();
      if (tamano.width < 700) await p.getByRole('button', { name: 'Subir la ficha' }).click();
      await bajarA(p, p.getByText('margen de 15 m. Es aproximado.'));
      exigir(await p.getByText('margen de 15 m. Es aproximado.').first().isVisible(), 'no se lee la hora con su margen');
      await foto(p, `${equipo}-11-ubicacion-ficha`);
      if (tamano.width < 700) await p.getByRole('button', { name: 'Bajar la ficha' }).click();
      // La siguiente lectura no dice hacia dónde: la figura sigue ahí y la flecha se va.
      como({});
      await volver(p);
      await p.getByText('Iba hacia Dirección desconocida').waitFor();
      await quieto(p);
      exigir(Math.hypot(...(await centro()).map((v, i) => v - [x, y][i])) < 3, 'al actualizar, el guarda cambió de lugar o el mapa se movió');
      const sinFlecha = await tinta(p, pedazo);
      exigir(sinFlecha < conFlecha - 150, `la flecha no se fue: ${conFlecha} puntos de tinta con ella y ${sinFlecha} después`);
      exigir(!(await p.locator('flt-semantics-host [aria-label*="la flecha, hacia dónde iba"]').count()), 'la ficha explica una flecha que no está');
    });

    caso(`C538 ${equipo}: "Ver su ronda" va por donde caminó, con los ratos sin lecturas aparte; sin camino guardado, une los puntos y lo dice`, async (abre) => {
      const grande = residencial(), base = demoFalsa({ grande });
      const tramo = (hueco) => [{ guarda: 'g2', nombre: 'Noemí', desde: new Date(Date.now() - 6 * 36e5).toISOString(), puntos: caminando(grande, grande.recorridos['Fase 1'].camino, { hueco }) }];
      base['rpc/round_path'] = (u, { p_round }) => (p_round === 'a1' ? tramo([.35, .6]) : []);
      const p = await abre(tamano, { base });
      await abrirNoemi(p);
      if (tamano.width < 700) await p.getByRole('button', { name: 'Subir la ficha' }).click();
      const boton = p.getByRole('button', { name: 'Ver su ronda' });
      await bajarA(p, boton);
      await boton.click();
      await p.getByRole('button', { name: 'Repetir' }).waitFor({ timeout: 60000 });
      await quieto(p);
      await foto(p, `${equipo}-12-camino`);
      exigir((await p.locator('.vm-leyenda').innerText()).replace(/\s+/g, ' ') === 'Leído Falta Camino Sin lecturas', 'la leyenda no dice camino y sin lecturas');
      exigir(/Noemí.*aquí/s.test(await p.locator('.vm-ahora').innerText()), 'no dice a qué hora estaba ahí');
      await p.locator('.vm-plano').click();
      await quieto(p);
      await foto(p, `${equipo}-12-camino-plano`);
      // La ronda de antes no guardó por dónde caminó: une los puntos, y lo dice.
      const otra = p.getByRole('button', { name: /\d [AP]M (?!En curso)\S/ }).first();
      if (tamano.width < 700) await p.getByRole('button', { name: 'Subir la ficha' }).click();
      await bajarA(p, otra, tamano.width < 700 ? 145 : 0);
      await otra.click();
      await quieto(p);
      exigir((await p.locator('.vm-leyenda').innerText()).replace(/\s+/g, ' ') === 'Leído Estimado', `la leyenda dice: ${await p.locator('.vm-leyenda').innerText()}`);
      await bajarA(p, p.getByText('De esta ronda no se guardó por dónde caminó.'), tamano.width < 700 ? 145 : 0);
      await foto(p, `${equipo}-12-sin-camino`);
    });
  }

  /** Lo que dice un QR, leído como lo leería un teléfono: el de la pantalla, tal cual se ve; el de la hoja, con la nitidez del papel. */
  const leerQr = async (p, donde) => {
    const imagen = (await donde.evaluate((e) => e.tagName)) === 'svg'
      ? await donde.evaluate((e) => {
        const c = e.cloneNode(true);
        c.setAttribute('width', 600);
        c.setAttribute('height', 600);
        return `data:image/svg+xml,${encodeURIComponent(new XMLSerializer().serializeToString(c))}`;
      })
      : `data:image/png;base64,${(await donde.screenshot()).toString('base64')}`;
    await p.addScriptTag({ path: require.resolve('jsqr') }).catch(() => p.evaluate(fs.readFileSync(require.resolve('jsqr'), 'utf8')));
    return p.evaluate(async (de) => {
      const i = new Image();
      i.src = de;
      await i.decode();
      const c = document.createElement('canvas'), g = c.getContext('2d');
      [c.width, c.height] = [i.width + 80, i.height + 80];
      g.fillStyle = '#fff';
      g.fillRect(0, 0, c.width, c.height);
      g.drawImage(i, 40, 40);
      return window.jsQR(g.getImageData(0, 0, c.width, c.height).data, c.width, c.height)?.data ?? null;
    }, imagen);
  };
  /** Con el sitio grande abierto, entra a editar el recorrido de ese guarda. */
  const editarDe = async (p, nombre, tel) => {
    await p.locator('.vm-sitio[data-k=ss1]').click();
    await quieto(p);
    await enEscena(p, nombre).click();
    await p.getByRole('heading', { name: nombre, exact: true }).waitFor();
    await quieto(p);
    if (tel) await p.getByRole('button', { name: 'Subir la ficha' }).click();
    const boton = p.getByRole('button', { name: /^(Cambiar el|Crear su) recorrido$/ });
    await bajarA(p, boton);
    await boton.click();
    await p.getByText('El recorrido es del puesto.').or(p.getByText('Toque en el mapa el primer punto.')).first().waitFor();
    await quieto(p);
  };
  /** Abre ese sitio y entra a editar sus entradas y cámaras. */
  const editarMarcas = async (p, k, tel) => {
    await p.locator(`.vm-sitio[data-k=${k}]`).click();
    await quieto(p);
    if (tel) await p.getByRole('button', { name: 'Subir la ficha' }).click();
    const boton = p.getByRole('button', { name: 'Entradas y cámaras', exact: true });
    await bajarA(p, boton);
    await boton.click();
    await p.getByText('Elija qué va a marcar.').first().waitFor();
    await quieto(p);
  };
  /** Un texto de la ficha. Según lo que tenga al lado, Flutter lo pone como texto o como etiqueta. */
  const seLee = (p, t) => p.locator('flt-semantics').getByText(t).or(p.locator(`flt-semantics[aria-label*="${t}"]`)).first();
  const referencia = (p, metros) => seLee(p, `Contorno: solo de referencia. La llegada y las alertas usan el círculo de ${metros} m.`);
  /** Con el sitio ya abierto. */
  const editarContorno = async (p, tel) => {
    if (tel) await p.getByRole('button', { name: 'Subir la ficha' }).click();
    const boton = p.getByRole('button', { name: 'Contorno del sitio', exact: true });
    await bajarA(p, boton);
    await boton.click();
    await p.getByText('Por ahora solo se ve.', { exact: false }).first().waitFor();
    await quieto(p);
  };
  const centro = async (que) => { const c = await que.boundingBox(); return [c.x + c.width / 2, c.y + c.height / 2]; };

  for (const [equipo, tamano] of [['telefono', { width: 392, height: 800 }], ['pc', { width: 1280, height: 800 }]]) {
    const tel = tamano.width < 700;
    caso(`C136 ${equipo}: poner tres puntos tocando el mapa, arrastrar uno y guardar; lo guardado cae donde se tocó`, async (abre) => {
      const base = demoEditable(), p = await abre(tamano, { base }), cuantos = () => p.locator('.vm-punto').count();
      await entrar(p);
      await editarDe(p, 'Hugo', tel); // Garita no tiene recorrido: empieza poniendo puntos
      const toca = tel ? (x, y) => p.touchscreen.tap(x, y) : (x, y) => p.mouse.click(x, y);
      exigir((await cuantos()) === 0, 'hay puntos de otro puesto en el mapa');
      const caja = await p.locator('.vm').first().boundingBox(), alto = tel ? 330 : 500;
      // Mover y acercar el mapa no pone puntos.
      if (tel) {
        await dedos(p, [[100, 300]], [[160, 340]]);
        await dedos(p, [[120, 300], [220, 300]], [[100, 300], [240, 300]]);
      } else {
        await p.mouse.move(400, 400);
        await p.mouse.down();
        await p.mouse.move(460, 430, { steps: 6 });
        await p.mouse.up();
        await p.mouse.wheel(0, -100);
      }
      await quieto(p);
      exigir((await cuantos()) === 0, 'mover o acercar el mapa puso un punto');
      const medio = [caja.x + (tel ? caja.width : caja.width * .55) / 2, tel ? 260 : alto - 120];
      const tocados = [[-70, -40], [60, -10], [-10, 70]].map(([x, y]) => [medio[0] + x, medio[1] + y]);
      for (const [i, [x, y]] of tocados.entries()) {
        await toca(x, y);
        await p.waitForFunction((n) => document.querySelectorAll('.vm-punto').length === n, i + 1);
        await p.waitForTimeout(350); // dos toques seguidos serían otra cosa
      }
      await quieto(p);
      await foto(p, `${equipo}-11-poniendo`);
      await p.getByRole('button', { name: 'Terminar de poner puntos' }).click();
      await quieto(p);
      const uno = p.locator('.vm-punto').nth(1);
      for (const [i, q] of tocados.entries()) {
        const [x, y] = await centro(p.locator('.vm-punto').nth(i));
        // En el teléfono la ficha sube y el mapa se acomoda: ahí se compara entre ellos.
        if (!tel) exigir(cerca(x, q[0], 6) && cerca(y, q[1], 6), `el punto ${i + 1} quedó en ${x}, ${y} y se tocó en ${q}`);
      }
      const [x, y] = await centro(uno), a = [x - 40, y + 30];
      if (tel) await dedos(p, [[x, y]], [a]);
      else { await p.mouse.move(x, y); await p.mouse.down(); await p.mouse.move(...a, { steps: 8 }); await p.mouse.up(); }
      await quieto(p);
      const [x2, y2] = await centro(uno);
      exigir(cerca(x2, a[0], 6) && cerca(y2, a[1], 6), `se soltó en ${a} y quedó en ${x2}, ${y2}`);
      await p.getByRole('textbox', { name: /Nombre del punto/ }).or(p.locator('input')).first().waitFor();
      await foto(p, `${equipo}-11-punto-abierto`);
      const antes = await lugares(p);
      await p.getByRole('button', { name: 'Guardar', exact: true }).click();
      await p.locator('flt-semantics').getByText('Guardado. 3 puntos en Garita.').first().waitFor();
      await quieto(p);
      await foto(p, `${equipo}-11-guardado`);
      const van = base.guardados.at(-1).filter((q) => q.post_id === 'p1');
      exigir(base.guardados.length === 1 && van.length === 3 && van.every((q) => Math.abs(q.map_lat - LUGAR.lat) < .01), 'no se mandaron los tres con su coordenada');
      exigir(base.guardados[0].filter((q) => 'map_lat' in q).length === 3, 'se mandó el lugar de un punto que nadie movió');
      // Lo que volvió de la base se dibuja en el mismo lugar que se dejó.
      const despues = await lugares(p);
      for (const k of ['p0', 'p1', 'p2']) exigir(cerca(antes[k][0], despues[k][0], 3) && cerca(antes[k][1], despues[k][1], 3), `${k} se corrió al guardar`);
      exigir(p.errores.length === 0, `errores: ${p.errores.join('; ')}`);
    });

    caso(`C216 ${equipo}: poner una cámara tocando, arrastrarla, girarla con el punto blanco y con los botones, y guardar; queda y mira donde se dejó`, async (abre) => {
      const base = demoMarcable(), p = await abre(tamano, { base }), cuantas = () => p.locator('.vm-camara').count();
      await entrar(p);
      await editarMarcas(p, 'ss2', tel);
      const llevar = async (de, a) => {
        if (tel) return dedos(p, [de], [a]);
        await p.mouse.move(...de);
        await p.mouse.down();
        await p.mouse.move(...a, { steps: 8 });
        await p.mouse.up();
      };
      exigir((await cuantas()) === 0 && (await p.locator('.vm-puerta').count()) === 2 && (await p.locator('.vm-gira').count()) === 0, 'no empieza con las dos entradas y nada elegido');
      const boton = p.getByRole('button', { name: 'Cámara', exact: true });
      await bajarA(p, boton);
      await boton.click();
      await p.getByText('Toque en el mapa dónde está la cámara.').first().waitFor();
      await quieto(p);
      await foto(p, `${equipo}-12-poniendo-camara`);
      const caja = await p.locator('.vm').first().boundingBox(), medio = [caja.x + (tel ? caja.width : caja.width * .55) / 2, tel ? 260 : 330];
      if (tel) await p.touchscreen.tap(...medio); else await p.mouse.click(...medio);
      await p.locator('.vm-gira').waitFor();
      await quieto(p);
      exigir((await cuantas()) === 1 && (await p.locator('.vm-camara').getAttribute('aria-pressed')) === 'true', 'no quedó puesta y elegida');
      const tam = await p.locator('.vm-gira').boundingBox();
      exigir(tam.width === 44 && tam.height === 44, `el punto blanco mide ${tam.width}`);
      const cam = () => centro(p.locator('.vm-camara')), gira = () => centro(p.locator('.vm-gira'));
      const [x, y] = await cam(), a = [x - 50, y + 25], g0 = await gira();
      await llevar([x, y], a);
      await quieto(p);
      const [x2, y2] = await cam(), g1 = await gira();
      exigir(cerca(x2, a[0], 6) && cerca(y2, a[1], 6), `se soltó en ${a} y quedó en ${x2}, ${y2}`);
      exigir(cerca(g1[0] - x2, g0[0] - x, 6) && cerca(g1[1] - y2, g0[1] - y, 6), 'al moverla cambió a dónde mira');
      const b = [x2 + 70, y2 + 60];
      await llevar(g1, b);
      await quieto(p);
      const g2 = await gira();
      exigir(cerca(g2[0], b[0], 8) && cerca(g2[1], b[1], 8), `el punto blanco se soltó en ${b} y quedó en ${g2}`);
      await foto(p, `${equipo}-12-camara-girada`);
      const dice = async () => { const [, hacia, metros] = (await leido(p)).match(/Cámara\. (Hacia [^.]+)\. Alcanza (\d+) m/); return [hacia, +metros]; };
      const [, metros] = await dice(), derecha = p.getByRole('button', { name: 'Girar a la derecha', exact: true }).last();
      await bajarA(p, derecha);
      for (let i = 0; i < 3; i++) await derecha.click();
      const mas = p.getByRole('button', { name: 'Más alcance' });
      await bajarA(p, mas);
      await mas.click();
      await quieto(p);
      exigir((await dice())[1] === metros + 5, `el botón no cambió el alcance: ${metros} y ${await dice()}`);
      const antes = await lugares(p);
      await p.getByRole('button', { name: 'Guardar', exact: true }).click();
      await p.locator('flt-semantics').getByText('Guardado. 2 entradas y 1 cámara.').first().waitFor();
      await quieto(p);
      await foto(p, `${equipo}-12-guardada`);
      const va = base.marcados.at(-1).filter((q) => q.kind === 'camara');
      exigir(base.marcados.length === 1 && va.length === 1 && Math.abs(va[0].lat - LUGAR.lat) < .001 && cerca(va[0].range_m, metros + 5, 1), `se mandó ${JSON.stringify(va)}`);
      const despues = await lugares(p), suya = Object.keys(antes).find((k) => k === `m${va[0].id}`);
      exigir(suya && [0, 1].every((i) => cerca(antes[suya][i], despues[suya][i], 3)), 'se corrió al guardar');
      exigir(p.errores.length === 0, `errores: ${p.errores.join('; ')}`);
    });

    for (const [cual, modelos] of [['con modelo girado', {}], ['sin modelo', { s2: null }]]) {
      caso(`C317 y C318 ${equipo}, ${cual}: dibujar el contorno tocando, cerrarlo, arrastrar una esquina, sacar otra de un lado y guardar; cae donde se tocó, y al salir la vista vuelve a como estaba`, async (abre) => {
        const base = demoTrazable(), esquinas = () => p.locator('.vm-esquina'), corre = `${equipo}-13-${cual === 'sin modelo' ? 'sin' : 'con'}`;
        Object.assign(base.modelos, modelos);
        const p = await abre(tamano, { base });
        await entrar(p);
        await p.locator('.vm-sitio[data-k=ss2]').click();
        await quieto(p);
        const vista = () => p.locator('.vm-letreros > *').evaluateAll((l) => l.filter((x) => x.dataset.k && x.style.visibility !== 'hidden').map((x) => { const r = x.getBoundingClientRect(); return [x.dataset.k, Math.round(r.x), Math.round(r.y)].join(); }).sort().join(' '));
        const antes = await vista();
        await editarContorno(p, tel);
        const caja = await p.locator('.vm').first().boundingBox(), cx = caja.x + (tel ? caja.width : caja.width * .55) / 2, cy = tel ? 270 : 360;
        const llevar = async (de, a) => {
          if (tel) return dedos(p, [de], [a]);
          await p.mouse.move(...de);
          await p.mouse.down();
          await p.mouse.move(...a, { steps: 8 });
          await p.mouse.up();
        };
        // Mover y acercar el mapa mientras se dibuja no pone esquinas.
        await llevar([cx, cy], [cx + 25, cy + 20]);
        if (tel) await dedos(p, [[120, 300], [220, 300]], [[110, 300], [230, 300]]); else { await p.mouse.move(cx, cy); await p.mouse.wheel(0, -120); }
        await quieto(p);
        exigir((await esquinas().count()) === 0, 'mover el mapa puso una esquina');
        const toques = [[cx - 90, cy - 80], [cx + 90, cy - 70], [cx + 80, cy + 80], [cx - 80, cy + 70]];
        for (const [i, q] of toques.entries()) {
          if (tel) await p.touchscreen.tap(...q); else await p.mouse.click(...q);
          await esquinas().nth(i).waitFor();
          await quieto(p);
        }
        await foto(p, `${corre}-dibujando`);
        for (const [i, q] of toques.entries()) {
          const [x, y] = await centro(esquinas().nth(i));
          exigir(cerca(x, q[0], 6) && cerca(y, q[1], 6), `la esquina ${i + 1} quedó en ${x}, ${y} y se tocó en ${q}`);
        }
        exigir((await p.locator('.vm-medio').count()) === 0, 'salen los puntos de en medio sin cerrar');
        const primera = await centro(esquinas().first());
        if (tel) await p.touchscreen.tap(...primera); else await p.mouse.click(...primera);
        await p.locator('.vm-medio').first().waitFor();
        await quieto(p);
        if (tel) { // al cerrar, la ficha sube a decir cuánto encierra; al arrastrar baja
          await p.getByRole('button', { name: 'Bajar la ficha' }).click();
          await quieto(p);
        }
        const mide = await esquinas().nth(2).boundingBox();
        exigir(mide.width >= 44 && mide.height >= 44, `una esquina se agarra en ${mide.width} px`);
        const deja = async (que, dx, dy) => { // soltarla donde se dejó
          const [x, y] = await centro(que()), a = [x + dx, y + dy];
          await llevar([x, y], a);
          await quieto(p);
          return a;
        };
        const a = await deja(() => esquinas().nth(2), 26, 22), [x2, y2] = await centro(esquinas().nth(2));
        exigir(cerca(x2, a[0], 6) && cerca(y2, a[1], 6), `se soltó en ${a} y quedó en ${x2}, ${y2}`);
        const b = await deja(() => p.locator('.vm-medio').first(), 0, -30);
        exigir((await esquinas().count()) === 5, 'del lado no nació una esquina');
        const [x1, y1] = await centro(esquinas().nth(1));
        exigir(cerca(x1, b[0], 6) && cerca(y1, b[1], 6), `la nueva se soltó en ${b} y quedó en ${x1}, ${y1}`);
        await foto(p, `${corre}-cerrado`);
        const pantalla = [];
        for (let i = 0; i < 5; i++) pantalla.push(await centro(esquinas().nth(i)));
        await p.getByRole('button', { name: 'Guardar', exact: true }).click();
        if (cual === 'sin modelo') {
          await p.getByText('No se revisaron los puestos: su lugar no está marcado en este sitio. Mire que queden adentro.').first().waitFor();
          await quieto(p);
          await foto(p, `${corre}-pregunta`);
          await p.getByRole('button', { name: 'Guardar así', exact: true }).click();
        }
        await seLee(p, 'Contorno guardado.').waitFor();
        await quieto(p);
        await foto(p, `${corre}-guardado`);
        const van = base.trazados.at(-1);
        exigir(base.trazados.length === 1 && van.length === 5, `se mandó ${JSON.stringify(base.trazados)}`);
        // Con el norte arriba, un píxel son los mismos metros hacia cualquier lado y desde cualquier esquina.
        const metros = van.map(([lat, lng]) => [(lng - LUGAR.lng) * 111320 * Math.cos((LUGAR.lat * Math.PI) / 180), (LUGAR.lat - lat) * 110540]);
        const largo = Math.hypot(metros[3][0] - metros[0][0], metros[3][1] - metros[0][1]) / Math.hypot(pantalla[3][0] - pantalla[0][0], pantalla[3][1] - pantalla[0][1]);
        for (let i = 1; i < 5; i++) {
          for (const eje of [0, 1]) exigir(cerca((metros[i][eje] - metros[0][eje]) / largo, pantalla[i][eje] - pantalla[0][eje], 4), `la esquina ${i + 1} se guardó en otro lugar del que se ve`);
        }
        await p.getByRole('button', { name: /Bodega Norte/ }).first().click();
        await bajarA(p, referencia(p, 100));
        if (tel) await p.getByRole('button', { name: 'Bajar la ficha' }).click().catch(() => {});
        await quieto(p);
        await foto(p, `${corre}-ficha`);
        exigir((await vista()) === antes, `al salir la vista no volvió a como estaba:\n${antes}\n${await vista()}`);
        exigir(p.errores.length === 0, `errores: ${p.errores.join('; ')}`);
      });
    }

    caso(`C319 y C320 ${equipo}: lo que queda fuera se ve en rojo y se dice antes de guardar, y se puede guardar igual; monitoreo ve la línea y no la cambia`, async (abre) => {
      const base = demoTrazable(), en = (este, sur) => { const { lat, lng } = lejos(LUGAR, este, sur); return [lat, lng]; };
      base.contornos.s1 = { puede: true, marca: 'c1', activo: true, esquinas: [en(-300, -300), en(300, -300), en(300, 300), en(-300, 300)] };
      base.fuera = [{ que: 'puesto', id: 'Garita' }, { que: 'punto', id: 'r2-0' }, { que: 'punto', id: 'r2-1' }];
      const p = await abre(tamano, { base });
      await entrar(p);
      await p.locator('.vm-sitio[data-k=ss1]').click();
      await quieto(p);
      await editarContorno(p, tel);
      await p.locator('.vm-esquina').first().click();
      await p.getByText('Esquina 1 de 4').first().waitFor();
      const norte = p.getByRole('button', { name: 'Al norte', exact: true });
      await bajarA(p, norte);
      await norte.click();
      await p.getByRole('button', { name: 'Guardar', exact: true }).click();
      await p.getByText('Quedan fuera del contorno: Garita y 2 puntos de ronda.').first().waitFor();
      await quieto(p);
      await foto(p, `${equipo}-14-fuera`);
      exigir((await p.locator('.vm-fuera').count()) === 3 && base.trazados.length === 0, `en rojo hay ${await p.locator('.vm-fuera').count()} y se mandaron ${base.trazados.length}`);
      await p.getByRole('button', { name: 'Guardar así', exact: true }).click();
      await seLee(p, 'Contorno guardado.').waitFor();
      exigir(base.trazados.length === 1, 'no se guardó');

      base.rol = 'monitoreo';
      base.contornos.s1.puede = false;
      const m = await abre(tamano, { base });
      await entrar(m);
      await m.locator('.vm-sitio[data-k=ss1]').click();
      await quieto(m);
      if (tel) await m.getByRole('button', { name: 'Subir la ficha' }).click();
      await bajarA(m, referencia(m, 600));
      await foto(m, `${equipo}-14-monitoreo`);
      exigir((await m.getByRole('button', { name: 'Contorno del sitio' }).count()) === 0 && (await m.locator('.vm-esquina').count()) === 0, 'monitoreo puede cambiarlo');
      exigir([...p.errores, ...m.errores].length === 0, `errores: ${[...p.errores, ...m.errores].join('; ')}`);
    });

    caso(`C137 ${equipo}: cada QR en pantalla y en la hoja da el código de su punto, con el aviso de que son de prueba`, async (abre) => {
      const p = await abre(tamano, { base: demoEditable() }), codigos = [0, 1, 2, 3, 4, 5, 6].map((n) => `DAG1:codigo-r0-${n}`);
      await p.context().addInitScript(() => { window.print = () => { window.impreso = true; }; });
      await entrar(p);
      await editarDe(p, 'Noemí', tel);
      if (tel) await p.getByRole('button', { name: 'Subir la ficha' }).click().catch(() => {});
      const ver = p.getByRole('button', { name: 'Ver los QR para imprimir' });
      await bajarA(p, ver);
      await ver.click();
      await p.getByText('Son de prueba. No los pegue en un sitio real: ahí no sirven.').waitFor();
      await quieto(p);
      await foto(p, `${equipo}-12-qr`);
      const qr = p.getByRole('img', { name: /^QR de / }).first();
      await bajarA(p, qr);
      exigir((await leerQr(p, qr)) === codigos[0], 'el QR de la pantalla no se lee o es de otro punto');
      const imprimir = p.getByRole('button', { name: 'Imprimir', exact: true });
      await p.mouse.wheel(0, -3000);
      await quieto(p);
      const [hoja] = await Promise.all([p.waitForEvent('popup'), imprimir.click()]);
      await hoja.locator('h1').waitFor();
      exigir(await hoja.evaluate(() => window.impreso === true), 'la hoja no se mandó a imprimir');
      const dibujos = hoja.locator('svg');
      exigir((await dibujos.count()) === 7, 'en la hoja no salen los siete');
      exigir((await hoja.getByText('Son de prueba. No los pegue en un sitio real: ahí no sirven.').count()) === 8, 'falta el aviso en la hoja o en algún QR');
      await hoja.screenshot({ path: path.join(CAPTURAS, `${equipo}-12-hoja.png`), fullPage: true });
      for (const i of codigos.keys()) exigir((await leerQr(p, dibujos.nth(i))) === codigos[i], `el QR ${i + 1} de la hoja no se lee o es de otro punto`);
    });
  }

  caso('C137 en el APK no sale Imprimir: dice dónde hacerlo', async (abre) => {
    const p = await abre({ width: 392, height: 800 }, { base: demoEditable(), agente: 'Mozilla/5.0 (Linux; Android 14; Redmi; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/130 Mobile Safari/537.36' });
    await entrar(p);
    await editarDe(p, 'Noemí', true);
    const ver = p.getByRole('button', { name: 'Ver los QR para imprimir' });
    await bajarA(p, ver);
    await ver.click();
    await p.getByText('Para imprimirlos, abra la vista en una computadora.').waitFor();
    exigir((await p.getByRole('button', { name: 'Imprimir', exact: true }).count()) === 0, 'sale un botón que ahí no sirve');
  });

  caso('C138 atrás con cambios sin guardar pregunta; sin cambios, sale', async (abre) => {
    const base = demoEditable(), p = await abre(PC, { base });
    await entrar(p);
    await editarDe(p, 'Noemí', false);
    await p.evaluate(() => vistaAtras());
    await p.getByRole('heading', { name: 'Noemí', exact: true }).waitFor();
    const boton = p.getByRole('button', { name: 'Cambiar el recorrido' });
    await bajarA(p, boton);
    await boton.click();
    await quieto(p);
    await p.locator('.vm-punto').nth(2).click();
    await p.getByRole('button', { name: 'Pasa antes' }).click();
    await p.evaluate(() => vistaAtras()); // cierra el punto
    await p.evaluate(() => vistaAtras());
    // Al salir la pregunta, el lector de pantalla la anuncia: por un momento el texto está dos veces en la página.
    await p.getByText('Tiene cambios sin guardar.').first().waitFor();
    await foto(p, 'pc-13-sin-guardar');
    await p.getByRole('button', { name: 'Seguir editando' }).click();
    await p.getByRole('button', { name: 'Guardar', exact: true }).waitFor();
    await p.evaluate(() => vistaAtras());
    // Hasta que se vea la pregunta, "Salir sin guardar" es el botón de abajo, y en su lugar aparece "Seguir editando".
    await p.getByRole('button', { name: 'Seguir editando' }).waitFor();
    await p.getByRole('button', { name: 'Salir sin guardar' }).click();
    await p.getByRole('heading', { name: 'Noemí', exact: true }).waitFor();
    exigir(base.guardados.length === 0, 'se guardó algo que se descartó');
  });

  // De a tres: cada caso tiene sus propias páginas y no comparte nada.
  const fila = casos.filter(([n]) => !SOLO || n.includes(SOLO));
  exigir(fila.length > 0, 'ningún caso con ese nombre');
  await Promise.all(Array.from({ length: A_LA_VEZ }, async () => {
    for (let c; (c = fila.shift());) {
      const [nombre, hacer] = c, ctxs = [], t0 = Date.now();
      try {
        await hacer((...a) => abrir(ctxs, ...a));
        console.log(`bien  ${nombre} (${Math.round((Date.now() - t0) / 1000)} s)`);
      } catch (e) {
        fallas.push(nombre);
        console.log(`MAL   ${nombre}: ${e.message}`);
        for (const x of ctxs) for (const p of x.pages()) await foto(p, `falla-${nombre.replace(/[^\wáéíóúñ]+/gi, '-').slice(0, 40)}`).catch(() => {});
      }
      for (const x of ctxs) await x.close();
    }
  }));

  await navegador.close();
  servido.cerrar();
  if (fallas.length) {
    console.error(`::error::Vista de prueba: fallaron ${fallas.join('; ')}`);
    process.exit(1);
  }
})().catch((e) => {
  console.error(`::error::Vista de prueba: ${e.message}`);
  process.exit(1);
});
