// Lo que la prueba de la vista contesta en lugar de internet: una base de pruebas y un mapa público de mentira. Nada sale.

const COORS = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*' };

// ─────────── Mapa público: un cuadro con un edificio y una calle ───────────
const Z = 14, LADO = 2 ** Z;
const varint = (n) => { const b = []; do { b.push((n % 128) | (n > 127 ? 128 : 0)); n = Math.floor(n / 128); } while (n > 0); return b; };
const campo = (n, v) => (typeof v === 'number' ? [...varint(n * 8), ...varint(v)] : [...varint(n * 8 + 2), ...varint(v.length), ...v]);
const letras = (t) => [...Buffer.from(t)];
const zz = (n) => (n < 0 ? -2 * n - 1 : 2 * n);
function forma(tipo, puntos) {
  let [x, y] = [0, 0];
  const pasos = puntos.map(([a, b]) => { const r = [zz(a - x), zz(b - y)]; [x, y] = [a, b]; return r; });
  const g = [9, ...pasos[0], (pasos.length - 1) * 8 + 2, ...pasos.slice(1).flat(), ...(tipo === 3 ? [15] : [])];
  return [...campo(2, [0, 0]), ...campo(3, tipo), ...campo(4, g.flatMap(varint))];
}
const capa = (nombre, clave, valor, formas) =>
  campo(3, [...campo(1, letras(nombre)), ...formas.flatMap((f) => campo(2, f)), ...campo(3, letras(clave)), ...campo(4, valor), ...campo(5, 4096), ...campo(15, 2)]);
/** El centro del cuadro, que es donde va el sitio. */
const LUGAR = (() => {
  const x = 4068, y = 7518;
  return { lng: ((x + .5) / LADO) * 360 - 180, lat: (Math.atan(Math.sinh(Math.PI * (1 - (2 * (y + .5)) / LADO))) * 180) / Math.PI };
})();
const CUADRO = Buffer.from([
  ...capa('building', 'render_height', campo(4, 9), [forma(3, [[2000, 2000], [2090, 2000], [2090, 2090], [2000, 2090]])]),
  ...capa('transportation', 'class', campo(1, letras('minor')), [forma(2, [[1500, 2150], [2600, 2150]])]),
]);

/** `mapa`: 'bien', 'caído', 'basura', 'enorme', 'vacío', o una función que contesta cada cuadro con sus bytes o con uno de esos nombres. */
async function mapaFalso(ctx, mapa = 'bien') {
  await ctx.route('https://tiles.openfreemap.org/**', async (r) => {
    if (mapa === 'caído') return r.abort();
    if (r.request().url().endsWith('/planet')) return r.fulfill({ json: { tiles: ['https://tiles.openfreemap.org/planet/prueba/{z}/{x}/{y}.pbf'] }, headers: COORS });
    const dice = typeof mapa === 'function' ? await mapa() : mapa;
    if (dice === 'caído') return r.abort();
    const body = { bien: CUADRO, basura: Buffer.from('esto no es un cuadro'), enorme: Buffer.alloc(7e6), vacío: Buffer.alloc(0) }[dice] ?? dice;
    return r.fulfill({ body, contentType: 'application/x-protobuf', headers: COORS });
  });
}

// ─────────── Base de pruebas ───────────
const en = (horas) => new Date(Date.now() + horas * 36e5).toISOString();
const guarda = (id, name, post, mas) => ({
  guard_id: id, name, post, since: en(-3),
  duty: { shift: { starts_at: en(-3), ends_at: en(9) }, relief: { name: 'Relevo', starts_at: en(9) }, covering: null }, ...mas,
});
const sitio = (id, name, mas) => ({
  id, name, address: 'Zona 1', posts: 1, on_duty: [], punctuality: null, pending_alerts: 0, pending_red: 0, unanswered: 0,
  unanswered_min: 0, missing_emergency: null, next_shift: null, ...mas,
});

/** Contesta como staging. `que`: { rol, sitios, ...rutas }, y se puede cambiar mientras la prueba corre. */
async function baseFalsa(ctx, que) {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const user = { id: '00000000-0000-0000-0000-000000000001', aud: 'authenticated', app_metadata: {}, user_metadata: {}, created_at: '2026-01-01T00:00:00Z' };
  const contesta = (ruta) => {
    if (ruta in que) return que[ruta];
    switch (ruta) {
      case 'auth/token': return {
        access_token: `${b64({ alg: 'HS256', typ: 'JWT' })}.${b64({ sub: user.id, exp: Math.floor(Date.now() / 1000) + 3600, role: 'authenticated' })}.${b64('x')}`,
        token_type: 'bearer', expires_in: 3600, refresh_token: 'prueba', user,
      };
      case 'auth/user': return user;
      case 'profiles': return [{ role: que.rol ?? 'company_admin', full_name: 'Persona', active: true, company_id: 'e1', companies: { id: 'e1', name: 'Empresa', time_format: '12h', active: true } }];
      case 'rpc/supervisor_overview': return que.sitios;
      case 'sites': return que.sitios.map((s) => ({ id: s.id, company_id: 'e1', radius_m: 100, ...LUGAR }));
      default: return [];
    }
  };
  await ctx.route(/\.supabase\.co\//, (r) => {
    const q = r.request();
    if (q.method() === 'OPTIONS') return r.fulfill({ headers: COORS });
    let v = contesta(new URL(q.url()).pathname.replace('/rest/v1/', '').replace('/auth/v1/', 'auth/').replace('/storage/v1/object/', ''));
    if (Buffer.isBuffer(v)) return r.fulfill({ body: v, contentType: 'image/png', headers: COORS });
    if ((q.headers().accept ?? '').includes('pgrst.object') && Array.isArray(v)) v = v[0];
    return r.fulfill({ json: v, headers: COORS });
  });
}

module.exports = { LUGAR, CUADRO, mapaFalso, baseFalsa, guarda, sitio, en };
