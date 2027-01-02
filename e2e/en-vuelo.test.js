// Prueba de e2e/en-vuelo.js con un navegador de verdad y un servidor local que deja colgado lo que se le pide.
// Uso: node --test en-vuelo.test.js (desde e2e, con Playwright instalado)
const { test, before, after } = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const http = require('http');
const os = require('os');
const path = require('path');
const { chromium } = require('playwright');

const OUT = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'en-vuelo-')), 'capturas');
process.env.E2E_OUT = OUT;
const enVuelo = require('./en-vuelo');

let servidor; let navegador; let base;
before(async () => {
  servidor = http.createServer((q, r) => {
    if (q.url.startsWith('/rest/v1/') && !q.url.includes('rapida')) return; // colgada
    if (q.url === '/nunca') { r.writeHead(204); r.end(); return; } // una navegación que no reemplaza la página
    r.setHeader('content-type', 'text/html'); r.end('<title>x</title>');
  });
  await new Promise((ok) => servidor.listen(0, '127.0.0.1', ok));
  base = `http://127.0.0.1:${servidor.address().port}`;
  navegador = await chromium.launch();
});
after(async () => { await navegador.close(); servidor.closeAllConnections(); servidor.close(); });

async function pagina(role) {
  const page = await (await navegador.newContext()).newPage();
  enVuelo.vigilar({ role, page });
  await page.goto(base);
  return page;
}
const pedir = async (page, n, que = 'panic_events') => {
  await page.evaluate(([k, q]) => { for (let i = 0; i < k; i++) fetch(`/rest/v1/${q}?i=${i}`).catch(() => {}); }, [n, que]);
  await page.waitForTimeout(300);
};
const ultima = (role) => {
  enVuelo.anotar();
  return fs.readFileSync(path.join(OUT, 'consultas-en-vuelo.txt'), 'utf8').trim().split('\n').slice(-20).filter((l) => l.includes(` ${role} `)).pop();
};
const lineas = (role) => fs.readFileSync(path.join(OUT, 'consultas-en-vuelo.txt'), 'utf8').split('\n').filter((l) => l.includes(` ${role} `)).length;

test('cuenta las que esperan y no las que ya contestaron', async () => {
  const p = await pagina('ana');
  await pedir(p, 4); await pedir(p, 3, 'rapida');
  assert.match(ultima('ana'), /esperan 4 .*panic_events×4$/);
});

test('al recargar, las colgadas de antes dejan de contar', async () => {
  const p = await pagina('beto');
  await pedir(p, 5); await p.reload(); await pedir(p, 1);
  assert.match(ultima('beto'), /esperan 1 /);
});

test('cambiar de ruta dentro de la app no suelta nada', async () => {
  const p = await pagina('caro');
  await pedir(p, 2);
  await p.evaluate(() => { location.hash = '#/otra'; history.pushState(null, '', '/mas'); });
  await p.waitForTimeout(200);
  assert.match(ultima('caro'), /esperan 2 /);
});

test('una navegación que no llega a cambiar la página tampoco', async () => {
  const p = await pagina('dani');
  await pedir(p, 2);
  await p.evaluate(() => { location.href = '/nunca'; });
  await p.waitForTimeout(300);
  await p.evaluate(() => { location.hash = '#/otra'; });
  await p.waitForTimeout(200);
  assert.match(ultima('dani'), /esperan 2 /);
});

test('una página cerrada ya no se anota, pero su máximo queda en el resumen', async () => {
  const p = await pagina('eva');
  await pedir(p, 3); ultima('eva');
  await p.close();
  const antes = lineas('eva'); enVuelo.anotar();
  assert.equal(lineas('eva'), antes);
  assert.ok(enVuelo.resumen().some((l) => l.startsWith('eva: hasta 3 a la vez')));
});

test('abandonada es la que pasó de 25 s', () => {
  const f = enVuelo.foto([{ url: 'http://x/rest/v1/rpc/a', desde: 0 }, { url: 'http://x/rest/v1/b', desde: 20000 }], 26000);
  assert.deepEqual(f, { total: 2, abandonadas: 1, vieja: 26, top: 'a×1 b×1' });
});

test('si no se puede escribir el archivo, lo dice y la prueba sigue', () => {
  fs.rmSync(OUT, { recursive: true }); fs.writeFileSync(OUT, ''); // donde iba la carpeta hay un archivo
  assert.doesNotThrow(() => enVuelo.anotar());
  assert.ok(enVuelo.resumen().some((l) => l.includes('no se pudo escribir')));
});
