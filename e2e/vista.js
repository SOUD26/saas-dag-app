// Vista de prueba, solo para mirar (docs/disenos/vista-de-prueba.md): lo que solo se puede ver en un navegador de verdad.
// Corre con los datos de ejemplo sobre build/vista (ci/vista.sh), con las mismas cabeceras con que se publica. No usa ninguna
// cuenta ni toca ninguna base. Uso: node e2e/vista.js [carpeta de capturas]
//
// El mapa de verdad sale de internet; aquí se contesta con uno vacío, para que la prueba no dependa de nadie. Con
// VISTA_MAPA_REAL=1 usa el verdadero (para las capturas).
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');
const { servir } = require('./vista-servidor');

const RAIZ = path.resolve(__dirname, '../build/vista');
const CAPTURAS = path.resolve(process.argv[2] || 'capturas-vista');
const MAPA_REAL = process.env.VISTA_MAPA_REAL === '1';
const STAGING = /supabase\.co/;
const SUENA = 'Vista de prueba: solo para mirar y no suena.';
const EJEMPLO = 'Datos de ejemplo: ni los sitios ni las personas existen.';
const SIN_MAPA = 'Este equipo no pudo abrir el mapa. La lista de sitios sigue completa.';
const TELEFONO = { width: 360, height: 780 };
const PC = { width: 1366, height: 768 };

const exigir = (bien, que) => {
  if (!bien) throw new Error(que);
};

(async () => {
  fs.mkdirSync(CAPTURAS, { recursive: true });
  const sitio = await servir(RAIZ);
  const proxy = process.env.HTTPS_PROXY && MAPA_REAL ? { server: process.env.HTTPS_PROXY, bypass: '127.0.0.1' } : undefined;
  const argsGl = ['--use-gl=angle', '--use-angle=swiftshader', '--enable-unsafe-swiftshader'];
  const conMapa = await chromium.launch({ args: argsGl, proxy });
  const fallas = [];

  /** Una página nueva con todo lo que pidió anotado. */
  async function abrir(tamano, { navegador = conMapa, estilo, antes } = {}) {
    const ctx = await navegador.newContext({ viewport: tamano, hasTouch: tamano.width < 700, isMobile: tamano.width < 700, deviceScaleFactor: 2, ignoreHTTPSErrors: MAPA_REAL });
    const p = await ctx.newPage();
    p.pedidas = [];
    p.errores = [];
    p.on('request', (r) => p.pedidas.push(r.url()));
    p.on('pageerror', (e) => p.errores.push(e.message));
    p.on('console', (m) => { if (/Content Security Policy/i.test(m.text())) p.errores.push(m.text()); });
    if (!MAPA_REAL || estilo) {
      await ctx.route('https://tiles.openfreemap.org/**', (r) =>
        estilo === 'caído' ? r.abort()
          : r.fulfill({ json: { version: 8, sources: {}, layers: [{ id: 'fondo', type: 'background', paint: { 'background-color': '#eef1f4' } }] },
              headers: { 'access-control-allow-origin': '*' } }));
    }
    if (antes) await antes(ctx);
    await p.goto(sitio.url);
    await p.getByRole('button', { name: 'Ver con datos de ejemplo' }).waitFor({ timeout: 60000 });
    return p;
  }
  const ejemplo = async (p) => {
    await p.getByRole('button', { name: 'Ver con datos de ejemplo' }).click();
    await p.getByText('Salir del ejemplo').waitFor();
  };
  const enMapa = (p, nombre) => p.locator('.vm-sitio', { has: p.locator('.vm-rotulo', { hasText: nombre }) });
  // En la lista el nombre sigue con un espacio; en el mapa, con un punto.
  const enLista = (p, nombre) => p.getByRole('button', { name: new RegExp(`^${nombre} `) });
  const franjas = async (p, donde) => {
    for (const t of [SUENA, EJEMPLO]) exigir(await p.getByText(t).first().isVisible(), `${donde}: no se lee "${t}"`);
  };
  const foto = (p, nombre) => p.screenshot({ path: path.join(CAPTURAS, `${nombre}.png`) });
  /** El mapa dejó de moverse. */
  const quieto = async (p) => {
    let antes;
    for (let i = 0; i < 40; i++) {
      const ahora = JSON.stringify(await p.locator('.vm-sitio').evaluateAll((l) => l.map((x) => x.style.transform)));
      if (ahora === antes) return ahora;
      antes = ahora;
      await p.waitForTimeout(300);
    }
    throw new Error('el mapa nunca se quedó quieto');
  };

  async function caso(nombre, hacer) {
    try {
      await hacer();
      console.log(`bien  ${nombre}`);
    } catch (e) {
      fallas.push(nombre);
      console.log(`MAL   ${nombre}: ${e.message}`);
      for (const c of conMapa.contexts()) for (const p of c.pages()) await foto(p, `falla-${nombre.split(' ')[0]}`).catch(() => {});
    }
    for (const c of conMapa.contexts()) await c.close();
  }

  await caso('C6 la política bloquea WebSocket y peticiones a otra dirección', async () => {
    const p = await abrir(PC);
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
  });

  for (const [equipo, tamano] of [['telefono', TELEFONO], ['pc', PC]]) {
    await caso(`C33 ejemplo en ${equipo}: cero peticiones a staging y las franjas siempre`, async () => {
      const p = await abrir(tamano);
      await foto(p, `${equipo}-1-portada`);
      await ejemplo(p);
      await p.locator('.vm-sitio').first().waitFor();
      await quieto(p);
      await franjas(p, 'lista');
      await foto(p, `${equipo}-2-lista`);
      await enLista(p, 'Ofibodega Ejemplo Norte').click();
      await p.getByText('Todos los sitios').waitFor();
      await quieto(p);
      await franjas(p, 'ficha');
      await foto(p, `${equipo}-3-ficha`);
      await p.getByRole('button', { name: 'Mapa completo' }).click();
      await p.getByRole('button', { name: 'Ver ficha' }).waitFor();
      await quieto(p);
      await franjas(p, 'mapa completo');
      await foto(p, `${equipo}-4-mapa-completo`);
      const fuera = p.pedidas.filter((u) => !u.startsWith(sitio.url) && !u.startsWith('https://tiles.openfreemap.org/') && !/^(blob|data):/.test(u));
      exigir(!p.pedidas.some((u) => STAGING.test(u)), 'el ejemplo le pidió algo a staging');
      exigir(fuera.length === 0, `pidió algo fuera de su dirección: ${fuera}`);
      exigir(p.errores.length === 0, `errores: ${p.errores.join(' | ')}`);
    });
  }

  await caso('C35 tocar en el mapa o en la lista abre la misma ficha', async () => {
    const p = await abrir(PC);
    await ejemplo(p);
    const ficha = async () => {
      await p.getByText('Todos los sitios').waitFor();
      await p.getByText('Raúl Ejemplo').first().waitFor();
      const dice = await p.locator('flt-semantics-host').evaluate((x) => x.innerText);
      return dice.replace(/\d+:\d\d [AP]M/g, 'hora');
    };
    await enLista(p, 'Condominio Ejemplo El Parque').click();
    const deLista = await ficha();
    await p.getByRole('button', { name: 'Todos los sitios' }).click();
    await enMapa(p, 'Condominio Ejemplo El Parque').waitFor();
    await quieto(p);
    await enMapa(p, 'Condominio Ejemplo El Parque').click();
    const deMapa = await ficha();
    exigir(['Condominio Ejemplo El Parque', 'Fabio Ejemplo', 'Raúl Ejemplo'].every((t) => deLista.includes(t)) && deLista === deMapa, `fichas distintas:\n${deLista}\n---\n${deMapa}`);
  });

  await caso('C36 a 360 px: el dedo sobre el mapa mueve el mapa, y sobre la lista, la lista', async () => {
    const p = await abrir(TELEFONO);
    await ejemplo(p);
    await p.locator('.vm-sitio').first().waitFor();
    const cdp = await p.context().newCDPSession(p);
    const arrastrar = async (x, y, dy) => {
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x, y }] });
      for (let i = 1; i <= 10; i++) await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x, y: y + (dy * i) / 10 }] });
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    };
    const lugarLista = async () => (await enLista(p, 'Condominio Ejemplo El Parque').boundingBox()).y;
    const pagina = () => p.evaluate(() => [scrollX, scrollY, document.scrollingElement.scrollTop].join());

    let mapa = await quieto(p);
    const lista = await lugarLista(), alto = await pagina();
    const caja = await p.locator('.vm').boundingBox();
    await arrastrar(60, caja.y + caja.height - 60, -90);
    const movido = await quieto(p);
    exigir(movido !== mapa, 'arrastrar sobre el mapa no lo movió');
    exigir((await lugarLista()) === lista && (await pagina()) === alto, 'arrastrar el mapa movió la página o la lista');

    mapa = movido;
    await arrastrar(180, 700, -200);
    await p.waitForTimeout(400);
    exigir((await lugarLista()) < lista, 'arrastrar la lista no la movió');
    exigir((await quieto(p)) === mapa && (await pagina()) === alto, 'arrastrar la lista movió el mapa o la página');

    await p.getByRole('button', { name: 'Mapa completo' }).click();
    const salida = p.getByRole('button', { name: 'Salir del mapa completo' });
    await salida.waitFor();
    const b = await salida.boundingBox();
    exigir(b.x >= 0 && b.y >= 0 && b.x + b.width <= TELEFONO.width && b.y + b.height <= TELEFONO.height && b.height >= 44, 'la salida no queda a la vista');
    await salida.click();
    await p.getByRole('button', { name: 'Mapa completo' }).waitFor();
  });

  const sinMapa = async (p) => {
    await p.getByText(SIN_MAPA).waitFor();
    exigir((await p.locator('.vm').count()) === 0, 'quedó un mapa a medias');
    await enLista(p, 'Ofibodega Ejemplo Norte').click();
    await p.getByText('Todos los sitios').waitFor();
    await franjas(p, 'sin mapa');
  };
  await caso('C37 el mapa no carga: aviso, y la lista sirve', async () => {
    const p = await abrir(TELEFONO, { estilo: 'caído' });
    await ejemplo(p);
    await sinMapa(p);
    await foto(p, 'telefono-5-sin-mapa');
  });
  await caso('C37 sin WebGL2: aviso, y la lista sirve', async () => {
    const p = await abrir(TELEFONO, {
      antes: (ctx) => ctx.addInitScript(() => {
        const era = HTMLCanvasElement.prototype.getContext;
        HTMLCanvasElement.prototype.getContext = function (tipo, ...r) { return tipo === 'webgl2' ? null : era.call(this, tipo, ...r); };
      }),
    });
    await ejemplo(p);
    await sinMapa(p);
  });

  await caso('C38 un nombre con etiquetas se lee tal cual', async () => {
    const p = await abrir(PC);
    // El mapa de verdad, con los datos que le mandaría la vista.
    const r = await p.evaluate(async () => {
      const caja = document.createElement('div');
      caja.style.cssText = 'position:fixed;inset:0;z-index:9';
      document.body.append(caja);
      const { crear } = await import(new URL('mapa.js', document.baseURI).href);
      const malo = '<b>Ejemplo</b><img src=x onerror="window.entro=1">';
      const m = crear(caja, () => {}, () => {}, () => { window.cayo = 1; });
      m.datos(JSON.stringify({ encuadre: 'x', elegido: null, completo: false,
        sitios: [{ id: '1', nombre: malo, estado: malo, color: '#c62828', lat: 14.6, lng: -90.5, radio: 80, guardas: ['<i>'] }],
        puntos: [{ nombre: malo, lat: 14.6, lng: -90.5 }], lecturas: [{ siglas: '<b>', texto: malo, lat: 14.6, lng: -90.5 }] }));
      while (!caja.querySelector('.vm-punto') && !window.cayo) await new Promise((l) => setTimeout(l, 100));
      return { texto: caja.querySelector('.vm-rotulo')?.textContent, punto: caja.querySelector('.vm-punto')?.textContent,
        metidos: caja.querySelectorAll('.vm-sitio b, .vm-sitio img, .vm-punto img, .vm-lectura b').length, entro: window.entro };
    });
    exigir(r.texto?.startsWith('<b>Ejemplo</b>') && r.punto?.startsWith('<b>Ejemplo</b>') && r.metidos === 0 && !r.entro, JSON.stringify(r));
  });

  await conMapa.close();
  sitio.cerrar();
  if (fallas.length) {
    console.error(`::error::Vista de prueba: fallaron ${fallas.join('; ')}`);
    process.exit(1);
  }
})().catch((e) => {
  console.error(`::error::Vista de prueba: ${e.message}`);
  process.exit(1);
});
