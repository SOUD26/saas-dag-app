// Sirve build/vista en local con las MISMAS cabeceras que Cloudflare Pages (`vista_web/_headers`), para que la prueba vea la
// política de seguridad verdadera.
const http = require('http');
const fs = require('fs');
const path = require('path');

const TIPOS = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css',
  '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.ttf': 'font/ttf', '.otf': 'font/otf',
};

function cabeceras(raiz) {
  const r = {};
  // Solo las de toda la página (`/*`, el primer bloque): las de una ruta llegan después de un renglón que empieza con `/`.
  for (const l of fs.readFileSync(path.join(raiz, '_headers'), 'utf8').split(/\n(?=\/)/)[0].split('\n')) {
    const m = l.match(/^\s+([\w-]+):\s*(.+)$/);
    if (m) r[m[1]] = m[2];
  }
  return r;
}

exports.servir = (raiz, puerto = 0) =>
  new Promise((listo) => {
    const comunes = cabeceras(raiz);
    const s = http.createServer((q, r) => {
      const ruta = decodeURIComponent(new URL(q.url, 'http://x').pathname);
      const f = path.join(raiz, ruta === '/' ? 'index.html' : path.normalize(ruta));
      if (!f.startsWith(path.resolve(raiz)) || !fs.existsSync(f) || !fs.statSync(f).isFile()) {
        r.writeHead(404, comunes);
        return r.end();
      }
      r.writeHead(200, { ...comunes, 'Content-Type': TIPOS[path.extname(f)] ?? 'application/octet-stream' });
      fs.createReadStream(f).pipe(r);
    });
    s.listen(puerto, '127.0.0.1', () => listo({ url: `http://127.0.0.1:${s.address().port}/`, cerrar: () => s.close() }));
  });
